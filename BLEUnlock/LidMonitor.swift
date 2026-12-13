import IOKit
import Foundation

/// Listen to the documented root-domain clamshell message on the main
/// queue. A new session also takes a fresh snapshot before arming.
final class LidMonitor {
    static let shared = LidMonitor()
    private let domain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var notification: io_object_t = 0
    var changed: (() -> Void)?

    private init() {
        guard domain != 0, let port else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        let result = IOServiceAddInterestNotification(port, domain, kIOGeneralInterest, { _, _, type, _ in
            if type == lidStateMessage() { LidMonitor.shared.changed?() }
        }, nil, &notification)
        if result != kIOReturnSuccess { notification = 0 }
    }

    var closed: Bool? {
        guard notification != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(domain, "AppleClamshellState" as CFString,
                                               kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
        if domain != 0 { IOObjectRelease(domain) }
    }
}
