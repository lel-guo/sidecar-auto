import Foundation
import SidecarCoreKit

private var passed = 0
private var failed = 0

private func expect(_ condition: Bool, _ msg: String, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [line \(line)]: \(msg)\n", stderr)
    }
}

private func dev(
    id: String,
    name: String,
    wired: Bool,
    wireless: Bool = true,
    connected: Bool = false
) -> SidecarDeviceSnapshot {
    var status: UInt64 = 0x880300
    if wireless { status |= 0x2 }
    if wired { status |= 0x4 }
    return SidecarDeviceSnapshot(id: id, name: name, model: "iPad", status: status, isConnected: connected)
}

let t0 = Date(timeIntervalSince1970: 1_700_000_000)

// 1. Wired mode: multi-iPad isolation — connects whichever iPad is wired, never touches wireless-only iPad,
//    and defaults to native transport (strictWired == false) to avoid RTCP Timeout loops.
do {
    let engine = PolicyEngine(config: SidecarAutoConfig(mode: .wired, plugSettleSeconds: 3, wakeSettleSeconds: 6))
    let snaps = [
        dev(id: "pro", name: "iPad Pro", wired: false, wireless: true),
        dev(id: "mini", name: "iPad mini", wired: true, wireless: true)
    ]
    expect(engine.reconcile(snapshots: snaps, now: t0, paused: false, isBusy: false).isEmpty, "Waits plugSettleSeconds")
    let actions = engine.reconcile(snapshots: snaps, now: t0.addingTimeInterval(3.1), paused: false, isBusy: false)
    expect(actions == [.connect(deviceID: "mini", deviceName: "iPad mini", strictWired: false)],
           "Wired mode connects wired iPad mini with strictWired=false, got \(actions)")
}

// 2. Wired mode: unplugging cable disconnects cleanly so it doesn't stay on wireless fallback.
do {
    let engine = PolicyEngine(config: SidecarAutoConfig(mode: .wired, disconnectOnUnplug: true))
    let plugged = [dev(id: "mini", name: "iPad mini", wired: true, connected: true)]
    _ = engine.reconcile(snapshots: plugged, now: t0, paused: false, isBusy: false)

    let unplugged = [dev(id: "mini", name: "iPad mini", wired: false, connected: true)]
    let actions = engine.reconcile(snapshots: unplugged, now: t0.addingTimeInterval(5), paused: false, isBusy: false)
    expect(actions == [.disconnect(deviceID: "mini", deviceName: "iPad mini", reason: "cable-unplugged")],
           "Unplug in wired mode disconnects cleanly, got \(actions)")
}

// 3. Auto mode: prefers wired over wireless; falls back to wireless if none wired; unplug does NOT force-disconnect.
do {
    let engine = PolicyEngine(config: SidecarAutoConfig(mode: .auto, plugSettleSeconds: 2))
    let both = [
        dev(id: "pro", name: "iPad Pro", wired: false, wireless: true),
        dev(id: "mini", name: "iPad mini", wired: true, wireless: true)
    ]
    _ = engine.reconcile(snapshots: both, now: t0, paused: false, isBusy: false)
    let a1 = engine.reconcile(snapshots: both, now: t0.addingTimeInterval(2.5), paused: false, isBusy: false)
    expect(a1 == [.connect(deviceID: "mini", deviceName: "iPad mini", strictWired: false)],
           "Auto mode must prefer wired iPad over wireless iPad, got \(a1)")

    // When mini is connected and cable is unplugged, auto mode keeps session alive over Wi-Fi.
    let miniUnplugged = [dev(id: "mini", name: "iPad mini", wired: false, wireless: true, connected: true)]
    let a2 = engine.reconcile(snapshots: miniUnplugged, now: t0.addingTimeInterval(10), paused: false, isBusy: false)
    expect(a2.isEmpty, "Auto mode must not force-disconnect on cable unplug")
}

// 4. Auto mode: wireless failure stops retrying, BUT plugging USB cable upgrades to one fresh wired attempt!
do {
    let engine = PolicyEngine(config: SidecarAutoConfig(mode: .auto, plugSettleSeconds: 2))
    let wirelessOnly = [dev(id: "pro", name: "iPad Pro", wired: false, wireless: true)]
    _ = engine.reconcile(snapshots: wirelessOnly, now: t0, paused: false, isBusy: false)
    let first = engine.reconcile(snapshots: wirelessOnly, now: t0.addingTimeInterval(3), paused: false, isBusy: false)
    expect(first.count == 1, "Initial wireless attempt fires once")

    engine.recordConnectResult(deviceID: "pro", wasWired: false, success: false, errorSummary: "Code=-200")
    expect(engine.reconcile(snapshots: wirelessOnly, now: t0.addingTimeInterval(600), paused: false, isBusy: false).isEmpty,
           "Failed wireless device must not spam retries")

    // User plugs USB cable into iPad Pro -> allow one fresh attempt!
    let nowWired = [dev(id: "pro", name: "iPad Pro", wired: true, wireless: true)]
    _ = engine.reconcile(snapshots: nowWired, now: t0.addingTimeInterval(610), paused: false, isBusy: false)
    let wiredAttempt = engine.reconcile(snapshots: nowWired, now: t0.addingTimeInterval(613), paused: false, isBusy: false)
    expect(wiredAttempt == [.connect(deviceID: "pro", deviceName: "iPad Pro", strictWired: false)],
           "Plugging cable after wireless failure triggers one fresh attempt, got \(wiredAttempt)")
}

// 5. Wireless mode: respects allowlist priority & apostrophe normalization.
do {
    let cfg = SidecarAutoConfig(mode: .wireless, devices: ["Gary's iPad", "iPad mini"], plugSettleSeconds: 1)
    let engine = PolicyEngine(config: cfg)
    let snaps = [
        dev(id: "mini", name: "iPad mini", wired: false, wireless: true),
        dev(id: "gary", name: "Gary’s iPad", wired: false, wireless: true),
        dev(id: "guest", name: "Guest iPad", wired: false, wireless: true)
    ]
    _ = engine.reconcile(snapshots: snaps, now: t0, paused: false, isBusy: false)
    let actions = engine.reconcile(snapshots: snaps, now: t0.addingTimeInterval(2), paused: false, isBusy: false)
    expect(actions == [.connect(deviceID: "gary", deviceName: "Gary’s iPad", strictWired: false)],
           "Allowlist priority and curly-apostrophe matching, got \(actions)")
}

// 6. Failure NEVER retries across time or lock/unlock until cable replugged.
do {
    let engine = PolicyEngine(config: SidecarAutoConfig(mode: .wired, plugSettleSeconds: 2, wakeSettleSeconds: 5))
    let plugged = [dev(id: "mini", name: "iPad mini", wired: true)]
    _ = engine.reconcile(snapshots: plugged, now: t0, paused: false, isBusy: false)
    _ = engine.reconcile(snapshots: plugged, now: t0.addingTimeInterval(3), paused: false, isBusy: false)
    engine.recordConnectResult(deviceID: "mini", wasWired: true, success: false, errorSummary: "locked")

    for dt in [10.0, 300.0, 3600.0] {
        expect(engine.reconcile(snapshots: plugged, now: t0.addingTimeInterval(dt), paused: false, isBusy: false).isEmpty,
               "Never retries failed wired device at dt=\(dt)")
    }
    _ = engine.handleScreenLocked(snapshots: plugged)
    engine.handleScreenUnlockedOrWake(now: t0.addingTimeInterval(3700), snapshots: plugged)
    expect(engine.reconcile(snapshots: plugged, now: t0.addingTimeInterval(3710), paused: false, isBusy: false).isEmpty,
           "Never retries failed device after unlock")

    // Replug resets cleanly.
    _ = engine.reconcile(snapshots: [dev(id: "mini", name: "iPad mini", wired: false)], now: t0.addingTimeInterval(3720), paused: false, isBusy: false)
    _ = engine.reconcile(snapshots: plugged, now: t0.addingTimeInterval(3725), paused: false, isBusy: false)
    let afterReplug = engine.reconcile(snapshots: plugged, now: t0.addingTimeInterval(3728), paused: false, isBusy: false)
    expect(afterReplug.count == 1, "Replug allows one fresh attempt")
}

// 7. Manual disconnect while unlocked is respected; lock->unlock recovers previously connected device once.
do {
    let engine = PolicyEngine(config: SidecarAutoConfig(mode: .wired, plugSettleSeconds: 2, wakeSettleSeconds: 5))
    let connected = [dev(id: "pro", name: "iPad Pro", wired: true, connected: true)]
    _ = engine.reconcile(snapshots: connected, now: t0, paused: false, isBusy: false)

    // User disconnects manually while unlocked:
    let disconnected = [dev(id: "pro", name: "iPad Pro", wired: true, connected: false)]
    expect(engine.reconcile(snapshots: disconnected, now: t0.addingTimeInterval(5), paused: false, isBusy: false).isEmpty,
           "Manual disconnect is respected")
    expect(engine.states["pro"] == .manualDisconnect, "Enters manualDisconnect")

    // Now test lock -> unlock recovery from connected state:
    let engine2 = PolicyEngine(config: SidecarAutoConfig(mode: .wired, plugSettleSeconds: 2, wakeSettleSeconds: 5))
    _ = engine2.reconcile(snapshots: connected, now: t0, paused: false, isBusy: false)
    let lockActions = engine2.handleScreenLocked(snapshots: connected)
    expect(lockActions.isEmpty, "Default disconnectOnLock=false does not force disconnect on lock")

    engine2.handleScreenUnlockedOrWake(now: t0.addingTimeInterval(60), snapshots: disconnected)
    expect(engine2.reconcile(snapshots: disconnected, now: t0.addingTimeInterval(63), paused: false, isBusy: false).isEmpty,
           "Waits wakeSettleSeconds")
    let recovered = engine2.reconcile(snapshots: disconnected, now: t0.addingTimeInterval(66), paused: false, isBusy: false)
    expect(recovered == [.connect(deviceID: "pro", deviceName: "iPad Pro", strictWired: false)],
           "Recovers previously connected device once after unlock")
}

// 8. Experimental strictWiredTransport auto-disconnects on lock to prevent RTCP Timeout loops.
do {
    let cfg = SidecarAutoConfig(mode: .wired, strictWiredTransport: true)
    let engine = PolicyEngine(config: cfg)
    let connected = [dev(id: "pro", name: "iPad Pro", wired: true, connected: true)]
    _ = engine.reconcile(snapshots: connected, now: t0, paused: false, isBusy: false)
    let lockActions = engine.handleScreenLocked(snapshots: connected)
    expect(lockActions == [.disconnect(deviceID: "pro", deviceName: "iPad Pro", reason: "screen-locked")],
           "strictWiredTransport disconnects cleanly on lock, got \(lockActions)")
}

// 9. AlertMatcher precision (CN + EN + negative safety).
do {
    expect(AlertMatcher.isSidecarErrorAlert(texts: ["无法连接“iPad Pro”", "找不到设备。"], targetDeviceName: "iPad Pro"), "Matches Chinese Sidecar alert")
    expect(AlertMatcher.isSidecarErrorAlert(texts: ["Unable to Connect to iPad mini", "The device timed out."], targetDeviceName: "iPad mini"), "Matches English Sidecar alert")
    expect(!AlertMatcher.isSidecarErrorAlert(texts: ["无法连接服务器", "请检查网络"], targetDeviceName: "iPad Pro"), "Never matches unrelated server alert")
    expect(!AlertMatcher.isSidecarErrorAlert(texts: ["Disk Not Ejected Properly", "External SSD"], targetDeviceName: "iPad Pro"), "Never matches disk alert")
    expect(AlertMatcher.isDismissButtonTitle("好"), "Matches Chinese OK")
    expect(AlertMatcher.isDismissButtonTitle("OK"), "Matches English OK")
    expect(!AlertMatcher.isDismissButtonTitle("Cancel"), "Never matches Cancel")
}

print("SidecarCoreKitTests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
