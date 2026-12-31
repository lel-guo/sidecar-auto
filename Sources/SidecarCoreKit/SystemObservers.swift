import Cocoa
import Foundation
import IOKit
import IOKit.usb

/// Watches Apple USB attach/detach events via IOKit for immediate wired detection.
public final class AppleUSBWatcher {
    private var notifyPort: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var removedIter: io_iterator_t = 0
    private let onEvent: () -> Void

    public init(onEvent: @escaping () -> Void) {
        self.onEvent = onEvent
    }

    public func start() {
        notifyPort = IONotificationPortCreate(kIOMainPortDefault)
        guard let port = notifyPort else { return }
        let runLoopSource = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            var changed = false
            while case let svc = IOIteratorNext(iterator), svc != 0 {
                changed = true
                IOObjectRelease(svc)
            }
            if changed, let refcon {
                Unmanaged<AppleUSBWatcher>.fromOpaque(refcon).takeUnretainedValue().onEvent()
            }
        }

        func register(_ kind: String, _ iter: inout io_iterator_t) {
            guard let dict = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return }
            dict["idVendor"] = 0x05AC
            if IOServiceAddMatchingNotification(port, kind, dict, callback, selfPtr, &iter) == KERN_SUCCESS {
                while case let svc = IOIteratorNext(iter), svc != 0 {
                    IOObjectRelease(svc)
                }
            }
        }
        register(kIOFirstMatchNotification, &addedIter)
        register(kIOTerminatedNotification, &removedIter)
    }

    deinit {
        if addedIter != 0 { IOObjectRelease(addedIter) }
        if removedIter != 0 { IOObjectRelease(removedIter) }
        if let port = notifyPort { IONotificationPortDestroy(port) }
    }
}

public enum SessionState {
    public static func isScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any],
              let locked = dict["CGSSessionScreenIsLocked"] as? Bool else {
            return false
        }
        return locked
    }
}
