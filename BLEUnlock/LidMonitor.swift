import IOKit
import CoreGraphics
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

    /// The global sleep switch can leave the panel lit on some Macs.
    /// displaysleepnow affects *all* monitors, so leave docked Macs alone.
    static func sleepUndockedDisplay() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return false }
        if count == 0 { return true }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        guard displays.prefix(Int(count)).allSatisfy({ CGDisplayIsBuiltin($0) != 0 }) else { return true }
        guard shared.closed == true else { return true }
        do {
            try Process.run(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["displaysleepnow"])
            return true
        } catch { return false }
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
        if domain != 0 { IOObjectRelease(domain) }
    }
}
