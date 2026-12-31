import Foundation

/// Pure, deterministic state machine governing automatic Sidecar connections across
/// `wired`, `auto`, and `wireless` modes with strict zero-spam guarantees.
public final class PolicyEngine {
    public let config: SidecarAutoConfig

    public private(set) var states: [String: DeviceLifecycleState] = [:]
    public private(set) var connectedBeforeLock: Set<String> = []
    public private(set) var isScreenLocked: Bool = false

    public init(config: SidecarAutoConfig = SidecarAutoConfig()) {
        self.config = config
    }

    public func handleScreenLocked(snapshots: [SidecarDeviceSnapshot]) -> [DaemonAction] {
        isScreenLocked = true
        var actions: [DaemonAction] = []

        for snap in snapshots where snap.isConnected {
            connectedBeforeLock.insert(snap.id)
            if config.disconnectOnLock || (config.strictWiredTransport && snap.isWired) {
                actions.append(.disconnect(deviceID: snap.id, deviceName: snap.name, reason: "screen-locked"))
            }
        }

        // Cancel any pending connects while screen is locked.
        for (id, st) in states {
            if case .pendingConnect = st {
                states[id] = .unavailable
            }
        }
        return actions
    }

    public func handleScreenUnlockedOrWake(now: Date, snapshots: [SidecarDeviceSnapshot]) {
        isScreenLocked = false
        let byID = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })

        // Recover ONLY devices that were actively connected before lock/sleep.
        // Never retry devices in `.failedUntilChange` or `.manualDisconnect`.
        for id in connectedBeforeLock {
            guard let snap = byID[id],
                  config.matchesAllowlist(snap.name),
                  snap.isEligible(for: config.mode) else { continue }
            if snap.isConnected {
                states[id] = .connected
            } else {
                states[id] = .pendingConnect(
                    firstEligibleAt: now,
                    settleUntil: now.addingTimeInterval(config.wakeSettleSeconds)
                )
            }
        }
        connectedBeforeLock.removeAll()
    }

    public func recordConnectResult(deviceID: String, wasWired: Bool, success: Bool, errorSummary: String?) {
        if success {
            states[deviceID] = .connected
        } else {
            states[deviceID] = .failedUntilChange(reason: errorSummary ?? "connect failed", wasWired: wasWired)
        }
    }

    public func resetFailures() {
        for (id, st) in states {
            if case .failedUntilChange = st {
                states[id] = .unavailable
            }
        }
    }

    public func reconcile(
        snapshots: [SidecarDeviceSnapshot],
        now: Date,
        paused: Bool,
        isBusy: Bool
    ) -> [DaemonAction] {
        var actions: [DaemonAction] = []
        let byID = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
        let trackedIDs = Set(states.keys).union(byID.keys)

        // 1. Update per-device lifecycle states and clean up unplugged wired sessions.
        for id in trackedIDs.sorted() {
            let prev = states[id] ?? .unavailable
            guard let snap = byID[id] else {
                states[id] = .unavailable
                continue
            }

            let allowed = config.matchesAllowlist(snap.name)
            let eligible = allowed && snap.isEligible(for: config.mode)

            if !eligible {
                // In `wired` mode, unplugging the cable makes the device ineligible; disconnect
                // stale or wireless-fallback sessions if `disconnectOnUnplug` is enabled.
                if config.mode == .wired && config.disconnectOnUnplug && snap.isConnected && !isBusy {
                    actions.append(.disconnect(deviceID: id, deviceName: snap.name, reason: "cable-unplugged"))
                }
                states[id] = .unavailable
                continue
            }

            if snap.isConnected {
                states[id] = .connected
                continue
            }

            // Device is eligible and NOT currently connected.
            switch prev {
            case .connected:
                if !isScreenLocked {
                    states[id] = .manualDisconnect
                }

            case .manualDisconnect:
                // Stay silent until device leaves eligibility (e.g. unplugged) and returns.
                break

            case let .failedUntilChange(_, wasWired):
                // In `auto` mode, if a device previously failed over wireless and is now plugged
                // into USB (`!wasWired && snap.isWired`), allow ONE fresh wired attempt.
                if config.mode == .auto && !wasWired && snap.isWired && !isScreenLocked && !paused {
                    states[id] = .pendingConnect(
                        firstEligibleAt: now,
                        settleUntil: now.addingTimeInterval(config.plugSettleSeconds)
                    )
                }

            case .unavailable:
                if !isScreenLocked && !paused {
                    states[id] = .pendingConnect(
                        firstEligibleAt: now,
                        settleUntil: now.addingTimeInterval(config.plugSettleSeconds)
                    )
                }

            case .pendingConnect:
                if isScreenLocked || paused {
                    states[id] = .unavailable
                }
            }
        }

        // 2. Never initiate a new connection while paused, locked, busy, or when any Sidecar display is already active.
        let anyConnected = snapshots.contains(where: { $0.isConnected })
        guard !paused, !isScreenLocked, !isBusy, !anyConnected else {
            return actions
        }

        // 3. Pick highest-priority ready candidate:
        //    wired > wireless (in `auto` mode) > allowlist order > earliest eligible > name.
        let candidates: [(snap: SidecarDeviceSnapshot, firstEligibleAt: Date)] = snapshots.compactMap { snap in
            guard config.matchesAllowlist(snap.name),
                  snap.isEligible(for: config.mode),
                  !snap.isConnected else { return nil }
            guard case let .pendingConnect(firstEligibleAt, settleUntil) = states[snap.id],
                  now >= settleUntil else { return nil }
            return (snap, firstEligibleAt)
        }.sorted { lhs, rhs in
            if lhs.snap.isWired != rhs.snap.isWired { return lhs.snap.isWired && !rhs.snap.isWired }
            let lp = config.allowlistPriority(for: lhs.snap.name)
            let rp = config.allowlistPriority(for: rhs.snap.name)
            if lp != rp { return lp < rp }
            if lhs.firstEligibleAt != rhs.firstEligibleAt { return lhs.firstEligibleAt < rhs.firstEligibleAt }
            return lhs.snap.name < rhs.snap.name
        }

        if let chosen = candidates.first {
            let useStrictWired = config.strictWiredTransport && chosen.snap.isWired
            actions.append(.connect(deviceID: chosen.snap.id, deviceName: chosen.snap.name, strictWired: useStrictWired))
        }

        return actions
    }
}
