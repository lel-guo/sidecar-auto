import Foundation
import ObjectiveC

public enum SidecarBridgeError: Error, CustomStringConvertible {
    case frameworkUnavailable
    case managerUnavailable
    case deviceNotFound(String)
    case operationFailed(String)

    public var description: String {
        switch self {
        case .frameworkUnavailable: return "SidecarCore.framework could not be loaded"
        case .managerUnavailable: return "SidecarDisplayManager.sharedManager unavailable"
        case let .deviceNotFound(name): return "Sidecar device not found: \(name)"
        case let .operationFailed(msg): return msg
        }
    }
}

/// Self-contained dynamic wrapper over macOS's private `SidecarCore.framework`.
/// Requires zero third-party binaries or special entitlements.
public final class SidecarBridge {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore"
    private let manager: NSObject?

    public init() {
        _ = dlopen(Self.frameworkPath, RTLD_LAZY)
        if let cls = NSClassFromString("SidecarDisplayManager") as? NSObject.Type {
            self.manager = cls.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject
        } else {
            self.manager = nil
        }
    }

    public func fetchSnapshots() -> [SidecarDeviceSnapshot] {
        guard let mgr = manager else { return [] }
        let devices = (mgr.perform(NSSelectorFromString("devices"))?.takeUnretainedValue() as? [NSObject]) ?? []
        let connected = (mgr.perform(NSSelectorFromString("connectedDevices"))?.takeUnretainedValue() as? [NSObject]) ?? []
        let connectedIDs = Set(connected.compactMap { ($0.value(forKey: "identifier") as? UUID)?.uuidString })

        return devices.compactMap { dev in
            guard let name = dev.value(forKey: "name") as? String,
                  let uuid = dev.value(forKey: "identifier") as? UUID else { return nil }
            let id = uuid.uuidString
            let model = (dev.value(forKey: "model") as? String) ?? ""
            let status = (dev.value(forKey: "status") as? UInt64) ?? 0
            return SidecarDeviceSnapshot(
                id: id,
                name: name,
                model: model,
                status: status,
                isConnected: connectedIDs.contains(id)
            )
        }
    }

    /// Connects to a device synchronously (intended to run in an isolated child process).
    /// When `strictWired == false` (recommended), macOS automatically selects USB Direct when
    /// cabled while avoiding the experimental forced-wired `RTCP Timeout` sleep/wake bug.
    public func connect(deviceName: String, strictWired: Bool = false) throws {
        guard let mgr = manager else { throw SidecarBridgeError.managerUnavailable }
        guard let device = findDevice(named: deviceName, in: mgr) else {
            throw SidecarBridgeError.deviceNotFound(deviceName)
        }

        let sem = DispatchSemaphore(value: 0)
        var capturedError: NSError?
        let completion: @convention(block) (NSError?) -> Void = { err in
            capturedError = err
            sem.signal()
        }

        if strictWired,
           let cfgCls = NSClassFromString("SidecarDisplayConfig") as? NSObject.Type {
            let cfg = cfgCls.init()
            cfg.setValue(2, forKey: "transport")
            let sel = NSSelectorFromString("connectToDevice:withConfig:completion:")
            typealias Fn = @convention(c) (NSObject, Selector, NSObject, NSObject, @convention(block) (NSError?) -> Void) -> Void
            let imp = mgr.method(for: sel)
            unsafeBitCast(imp, to: Fn.self)(mgr, sel, device, cfg, completion)
        } else {
            let sel = NSSelectorFromString("connectToDevice:completion:")
            typealias Fn = @convention(c) (NSObject, Selector, NSObject, @convention(block) (NSError?) -> Void) -> Void
            let imp = mgr.method(for: sel)
            unsafeBitCast(imp, to: Fn.self)(mgr, sel, device, completion)
        }

        sem.wait()
        if let err = capturedError {
            throw SidecarBridgeError.operationFailed("\(err.domain) Code=\(err.code) \"\(err.localizedDescription)\"")
        }
    }

    /// Disconnects a device synchronously (intended to run in an isolated child process).
    public func disconnect(deviceName: String) throws {
        guard let mgr = manager else { throw SidecarBridgeError.managerUnavailable }
        guard let device = findDevice(named: deviceName, in: mgr) else {
            throw SidecarBridgeError.deviceNotFound(deviceName)
        }

        let sem = DispatchSemaphore(value: 0)
        var capturedError: NSError?
        let completion: @convention(block) (NSError?) -> Void = { err in
            capturedError = err
            sem.signal()
        }

        let sel = NSSelectorFromString("disconnectFromDevice:completion:")
        typealias Fn = @convention(c) (NSObject, Selector, NSObject, @convention(block) (NSError?) -> Void) -> Void
        let imp = mgr.method(for: sel)
        unsafeBitCast(imp, to: Fn.self)(mgr, sel, device, completion)

        sem.wait()
        if let err = capturedError {
            throw SidecarBridgeError.operationFailed("\(err.domain) Code=\(err.code) \"\(err.localizedDescription)\"")
        }
    }

    private func findDevice(named name: String, in mgr: NSObject) -> NSObject? {
        let target = SidecarAutoConfig.normalizeName(name)
        let all = ((mgr.perform(NSSelectorFromString("devices"))?.takeUnretainedValue() as? [NSObject]) ?? [])
            + ((mgr.perform(NSSelectorFromString("connectedDevices"))?.takeUnretainedValue() as? [NSObject]) ?? [])
        return all.first { dev in
            guard let devName = dev.value(forKey: "name") as? String else { return false }
            return SidecarAutoConfig.normalizeName(devName) == target
        }
    }
}
