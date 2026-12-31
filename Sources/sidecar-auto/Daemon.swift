import Cocoa
import Foundation
import SidecarCoreKit

public struct SubprocessResult {
    public let exitCode: Int32
    public let output: String
    public let timedOut: Bool
}

public func runSelfSubprocess(arguments: [String], timeout: TimeInterval) -> SubprocessResult {
    let exePath = CommandLine.arguments[0]
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: exePath)
    proc.arguments = arguments

    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = pipe

    let sem = DispatchSemaphore(value: 0)
    proc.terminationHandler = { _ in sem.signal() }

    do {
        try proc.run()
    } catch {
        return SubprocessResult(exitCode: -1, output: error.localizedDescription, timedOut: false)
    }

    var timedOut = false
    if sem.wait(timeout: .now() + timeout) == .timedOut {
        timedOut = true
        proc.terminate()
        _ = sem.wait(timeout: .now() + 2.0)
    }

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return SubprocessResult(exitCode: proc.terminationStatus, output: text, timedOut: timedOut)
}

public final class SidecarDaemon {
    public static let version = "1.0.0"

    private let config: SidecarAutoConfig
    private let stateDir: URL
    private let logURL: URL
    private let pausedURL: URL
    private let statusURL: URL

    private let bridge = SidecarBridge()
    private let engine: PolicyEngine
    private lazy var dismisser = AlertDismisser { [weak self] msg in self?.log(msg) }
    private var usbWatcher: AppleUSBWatcher?
    private let workQueue = DispatchQueue(label: "dev.sidecarauto.work")
    private var isBusy = false
    private var lastAction = "idle"
    private var pollTimer: Timer?

    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    public init(config: SidecarAutoConfig, stateDir: URL, logURL: URL) {
        self.config = config
        self.stateDir = stateDir
        self.logURL = logURL
        self.pausedURL = stateDir.appendingPathComponent("paused")
        self.statusURL = stateDir.appendingPathComponent("status.json")
        self.engine = PolicyEngine(config: config)
    }

    public func log(_ message: String) {
        let line = "\(dateFormatter.string(from: Date())) \(message)\n"
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: logURL.path),
           let fh = try? FileHandle(forWritingTo: logURL) {
            _ = try? fh.seekToEnd()
            fh.write(Data(line.utf8))
            try? fh.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }

    private func isPaused() -> Bool {
        FileManager.default.fileExists(atPath: pausedURL.path)
    }

    public func start() {
        log("SidecarAuto \(Self.version) started (mode=\(config.mode.rawValue), strictWired=\(config.strictWiredTransport), axTrusted=\(dismisser.isTrusted))")

        if SessionState.isScreenLocked() {
            _ = engine.handleScreenLocked(snapshots: bridge.fetchSnapshots())
        }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.onLockOrSleep(label: "session locked")
        }
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.onUnlockOrWake(label: "session unlocked")
        }

        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.onLockOrSleep(label: "system will sleep")
        }
        wsnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !SessionState.isScreenLocked() else { return }
            self.onUnlockOrWake(label: "system woke")
        }
        wsnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !SessionState.isScreenLocked() else { return }
            self.onUnlockOrWake(label: "screens woke")
        }

        usbWatcher = AppleUSBWatcher { [weak self] in
            self?.log("Apple USB topology changed")
            self?.scheduleTick(delay: 1.5)
        }
        usbWatcher?.start()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        scheduleTick(delay: 0.5)
    }

    private func onLockOrSleep(label: String) {
        log(label)
        let snaps = bridge.fetchSnapshots()
        let actions = engine.handleScreenLocked(snapshots: snaps)
        writeStatus(snapshots: snaps)
        execute(actions: actions)
    }

    private func onUnlockOrWake(label: String) {
        log(label)
        let snaps = bridge.fetchSnapshots()
        engine.handleScreenUnlockedOrWake(now: Date(), snapshots: snaps)
        scheduleTick(delay: 1.0)
    }

    private func scheduleTick(delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.tick()
        }
    }

    private func tick() {
        let lockedNow = SessionState.isScreenLocked()
        let snaps = bridge.fetchSnapshots()
        if lockedNow && !engine.isScreenLocked {
            let lockActions = engine.handleScreenLocked(snapshots: snaps)
            execute(actions: lockActions)
        } else if !lockedNow && engine.isScreenLocked {
            engine.handleScreenUnlockedOrWake(now: Date(), snapshots: snaps)
        }

        let actions = engine.reconcile(snapshots: snaps, now: Date(), paused: isPaused(), isBusy: isBusy)
        writeStatus(snapshots: snaps)
        execute(actions: actions)
    }

    private func execute(actions: [DaemonAction]) {
        guard !actions.isEmpty, !isBusy else { return }
        isBusy = true

        workQueue.async { [weak self] in
            guard let self else { return }
            for action in actions {
                switch action {
                case let .disconnect(_, name, reason):
                    self.log("disconnecting \(name) (reason=\(reason))")
                    let res = runSelfSubprocess(arguments: ["disconnect", name], timeout: 15.0)
                    self.log("disconnect \(name) exit=\(res.exitCode) \(res.output)")
                    self.lastAction = "disconnected \(name) (\(reason))"

                case let .connect(id, name, strictWired):
                    guard let fresh = self.bridge.fetchSnapshots().first(where: { $0.id == id }),
                          fresh.isEligible(for: self.config.mode),
                          !fresh.isConnected else {
                        self.log("skip connect \(name): eligibility changed")
                        continue
                    }

                    let transportTag = fresh.isWired ? "wired" : "wireless"
                    self.log("connecting \(name) (\(transportTag), strictWired=\(strictWired), status=0x\(String(fresh.status, radix: 16)))")
                    self.dismisser.watchWindow(forDevice: name, duration: self.config.alertDismissWindowSeconds)

                    var args = ["connect", name]
                    if strictWired { args.append("--strict-wired") }
                    let res = runSelfSubprocess(arguments: args, timeout: self.config.operationTimeoutSeconds)
                    let ok = (res.exitCode == 0 && !res.timedOut)
                    let summary = res.timedOut ? "timeout" : res.output

                    DispatchQueue.main.sync {
                        self.engine.recordConnectResult(
                            deviceID: id,
                            wasWired: fresh.isWired,
                            success: ok,
                            errorSummary: ok ? nil : summary
                        )
                    }

                    if ok {
                        self.log("connected \(name)")
                        self.lastAction = "connected \(name) (\(transportTag))"
                    } else {
                        self.log("connect \(name) failed (silent until state change): \(summary)")
                        self.lastAction = "failed \(name) (silent)"
                    }
                }
            }

            DispatchQueue.main.async {
                self.isBusy = false
                self.writeStatus(snapshots: self.bridge.fetchSnapshots())
            }
        }
    }

    private func writeStatus(snapshots: [SidecarDeviceSnapshot]) {
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        let devicesJSON: [[String: Any]] = snapshots.map { snap in
            [
                "id": snap.id,
                "name": snap.name,
                "model": snap.model,
                "wired": snap.isWired,
                "wireless": snap.isWireless,
                "connected": snap.isConnected,
                "statusHex": String(format: "0x%llx", snap.status),
                "state": (engine.states[snap.id] ?? .unavailable).summary
            ]
        }
        let payload: [String: Any] = [
            "version": Self.version,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "mode": config.mode.rawValue,
            "strictWiredTransport": config.strictWiredTransport,
            "paused": isPaused(),
            "screenLocked": engine.isScreenLocked,
            "axTrusted": dismisser.isTrusted,
            "lastAction": lastAction,
            "updatedAt": dateFormatter.string(from: Date()),
            "devices": devicesJSON
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: statusURL, options: .atomic)
        }
    }
}
