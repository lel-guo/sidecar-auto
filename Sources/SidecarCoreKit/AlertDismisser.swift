import ApplicationServices
import Cocoa
import Foundation

/// Layer-3 fallback: watches `UserNotificationCenter` ONLY during a short post-connect
/// window and silently clicks OK on Sidecar connection-error alerts. Zero idle polling.
public final class AlertDismisser {
    private let log: (String) -> Void
    private let queue = DispatchQueue(label: "dev.sidecarauto.alert-dismisser")
    private var timer: DispatchSourceTimer?
    private var deadline: Date = .distantPast
    private var targetDeviceName: String?
    private var warnedNoAX = false

    public init(log: @escaping (String) -> Void) {
        self.log = log
    }

    public var isTrusted: Bool { AXIsProcessTrusted() }

    public func watchWindow(forDevice name: String, duration: TimeInterval) {
        guard duration > 0 else { return }
        queue.async { [weak self] in
            guard let self else { return }
            guard AXIsProcessTrusted() else {
                if !self.warnedNoAX {
                    self.warnedNoAX = true
                    self.log("layer-3 alert auto-dismiss inactive (Accessibility not granted)")
                }
                return
            }
            self.targetDeviceName = name
            self.deadline = max(self.deadline, Date().addingTimeInterval(duration))
            self.startTimerIfNeeded()
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(200), repeating: .milliseconds(250))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            if Date() > self.deadline {
                self.stopTimer()
                return
            }
            if self.dismissMatchingAlertIfPresent(deviceName: self.targetDeviceName) {
                self.log("dismissed Sidecar error alert for \(self.targetDeviceName ?? "unknown")")
            }
        }
        timer = t
        t.resume()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func dismissMatchingAlertIfPresent(deviceName: String?) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.UserNotificationCenter")
        guard !apps.isEmpty else { return false }
        var dismissed = false
        for app in apps {
            let appEl = AXUIElementCreateApplication(app.processIdentifier)
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let windows = windowsRef as? [AXUIElement] else { continue }
            for win in windows {
                var texts: [String] = []
                collectStaticTexts(from: win, into: &texts, depth: 0)
                guard AlertMatcher.isSidecarErrorAlert(texts: texts, targetDeviceName: deviceName) else { continue }
                if clickDismissButton(in: win) {
                    dismissed = true
                }
            }
        }
        return dismissed
    }

    private func collectStaticTexts(from element: AXUIElement, into out: inout [String], depth: Int) {
        guard depth < 6 else { return }
        var roleRef: CFTypeRef?
        let role = (AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success)
            ? (roleRef as? String) : nil
        if role == (kAXStaticTextRole as String) || role == (kAXWindowRole as String) {
            for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                var valRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attr as CFString, &valRef) == .success,
                   let s = valRef as? String, !s.isEmpty {
                    out.append(s)
                }
            }
        }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                collectStaticTexts(from: child, into: &out, depth: depth + 1)
            }
        }
    }

    private func clickDismissButton(in window: AXUIElement) -> Bool {
        var defaultBtnRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXDefaultButtonAttribute as CFString, &defaultBtnRef) == .success,
           let btn = defaultBtnRef {
            let axBtn = btn as! AXUIElement
            if AXUIElementPerformAction(axBtn, kAXPressAction as CFString) == .success {
                return true
            }
        }
        return findAndPressOKButton(in: window, depth: 0)
    }

    private func findAndPressOKButton(in element: AXUIElement, depth: Int) -> Bool {
        guard depth < 6 else { return false }
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String, role == (kAXButtonRole as String) {
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String, AlertMatcher.isDismissButtonTitle(title) {
                return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
        }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if findAndPressOKButton(in: child, depth: depth + 1) { return true }
            }
        }
        return false
    }
}
