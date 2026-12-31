import Foundation

/// Controls which transport states are eligible for automatic Sidecar connection.
public enum ConnectionMode: String, Codable, CaseIterable, Equatable {
    /// Connect only when a specific iPad is physically attached over USB (`isWired == true`).
    /// Disconnects cleanly when the USB cable is unplugged so it does not silently stay on wireless.
    case wired

    /// Prefer any USB-wired iPad; fall back to an eligible wireless iPad if none is wired.
    /// Does not force-disconnect on cable unplug so Sidecar can continue seamlessly over Wi-Fi.
    case auto

    /// Connect any eligible wireless-reachable iPad (`isWireless == true`).
    case wireless
}

public struct SidecarAutoConfig: Codable, Equatable {
    /// Connection policy (`wired`, `auto`, or `wireless`).
    public var mode: ConnectionMode
    /// Optional ordered allowlist of iPad names (case/apostrophe-insensitive). Empty means any eligible iPad.
    public var devices: [String]
    /// Seconds to wait after a device becomes newly eligible before connecting.
    public var plugSettleSeconds: TimeInterval
    /// Seconds to wait after wake/unlock before recovering a previously connected session.
    public var wakeSettleSeconds: TimeInterval
    /// Disconnect when the Mac screen locks (useful if you want a fresh session on unlock).
    public var disconnectOnLock: Bool
    /// In `wired` mode, disconnect automatically when the USB cable is removed.
    public var disconnectOnUnplug: Bool
    /// Experimental: pass `SidecarDisplayConfig.transport = wired` instead of letting macOS
    /// natively prefer USB Direct. Keep `false` (default) to avoid macOS `SidecarDisplayAgent`
    /// `RTCP Timeout (-401)` reconnect loops after display sleep/wake.
    public var strictWiredTransport: Bool
    /// Timeout (seconds) for an isolated connect/disconnect call.
    public var operationTimeoutSeconds: TimeInterval
    /// Seconds after initiating connect to watch `UserNotificationCenter` for Sidecar error alerts.
    public var alertDismissWindowSeconds: TimeInterval

    public init(
        mode: ConnectionMode = .wired,
        devices: [String] = [],
        plugSettleSeconds: TimeInterval = 3.0,
        wakeSettleSeconds: TimeInterval = 6.0,
        disconnectOnLock: Bool = false,
        disconnectOnUnplug: Bool = true,
        strictWiredTransport: Bool = false,
        operationTimeoutSeconds: TimeInterval = 30.0,
        alertDismissWindowSeconds: TimeInterval = 15.0
    ) {
        self.mode = mode
        self.devices = devices
        self.plugSettleSeconds = plugSettleSeconds
        self.wakeSettleSeconds = wakeSettleSeconds
        self.disconnectOnLock = disconnectOnLock
        self.disconnectOnUnplug = disconnectOnUnplug
        self.strictWiredTransport = strictWiredTransport
        self.operationTimeoutSeconds = operationTimeoutSeconds
        self.alertDismissWindowSeconds = alertDismissWindowSeconds
    }

    public static func load(from url: URL) -> SidecarAutoConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(SidecarAutoConfig.self, from: data) else {
            return SidecarAutoConfig()
        }
        return decoded
    }

    public func matchesAllowlist(_ deviceName: String) -> Bool {
        guard !devices.isEmpty else { return true }
        let target = Self.normalizeName(deviceName)
        return devices.contains { Self.normalizeName($0) == target }
    }

    public func allowlistPriority(for deviceName: String) -> Int {
        guard !devices.isEmpty else { return Int.max }
        let target = Self.normalizeName(deviceName)
        return devices.firstIndex { Self.normalizeName($0) == target } ?? Int.max
    }

    public static func normalizeName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .lowercased()
    }
}

public struct SidecarDeviceSnapshot: Equatable, Codable {
    public let id: String
    public let name: String
    public let model: String
    public let status: UInt64
    public let isConnected: Bool

    public init(id: String, name: String, model: String, status: UInt64, isConnected: Bool) {
        self.id = id
        self.name = name
        self.model = model
        self.status = status
        self.isConnected = isConnected
    }

    /// Bit 1 (`0x02`) in `SidecarDevice.status`: wireless Sidecar transport reachable.
    public var isWireless: Bool { (status & 0x2) != 0 }

    /// Bit 2 (`0x04`) in `SidecarDevice.status`: USB wired transport active on this specific iPad.
    public var isWired: Bool { (status & 0x4) != 0 }

    public func isEligible(for mode: ConnectionMode) -> Bool {
        switch mode {
        case .wired: return isWired
        case .auto: return isWired || isWireless
        case .wireless: return isWireless
        }
    }
}

public enum DeviceLifecycleState: Equatable {
    case unavailable
    case pendingConnect(firstEligibleAt: Date, settleUntil: Date)
    case connected
    case manualDisconnect
    case failedUntilChange(reason: String, wasWired: Bool)

    public var summary: String {
        switch self {
        case .unavailable: return "unavailable"
        case .pendingConnect: return "pending-connect"
        case .connected: return "connected"
        case .manualDisconnect: return "manual-disconnect"
        case let .failedUntilChange(reason, _): return "failed-silent: \(reason)"
        }
    }
}

public enum DaemonAction: Equatable {
    case connect(deviceID: String, deviceName: String, strictWired: Bool)
    case disconnect(deviceID: String, deviceName: String, reason: String)
}
