import Foundation
import IOKit

/// Only the installed system service instantiates this type. The recovery
/// directory is empty and in a root-owned parent, independent of user homes.
final class MacSleepPolicy: SleepPolicy {
    private let marker = "/private/var/db/io.github.homekevin001.BLEUnlockAwake.Power.active"

    var hasMarker: Bool { FileManager.default.fileExists(atPath: marker) }

    func claim() -> Bool { mkdir(marker, 0o700) == 0 }
    func clearClaim() -> Bool { rmdir(marker) == 0 || errno == ENOENT }

    /// Read the same CFPreferences domain as pmset. A raw plist may be
    /// seconds behind a committed preference while cfprefsd coalesces writes.
    var sleepDisabled: Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let kernel = IORegistryEntryCreateCFProperty(service, "SleepDisabled" as CFString,
                                                           kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool,
              let settings = CFPreferencesCopyValue("SystemPowerSettings" as CFString,
                                                    "com.apple.PowerManagement" as CFString,
                                                    kCFPreferencesAnyUser, kCFPreferencesCurrentHost) as? [String: Any],
              let preference = settings["SleepDisabled"] as? Bool,
              kernel == preference else { return nil }
        return kernel
    }

    func setDisabled(_ value: Bool) -> Bool {
        guard geteuid() == 0, hasMarker else { return false }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-a", "disablesleep", value ? "1" : "0"]
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let completed = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in completed.signal() }
        do { try task.run() } catch { return false }
        if completed.wait(timeout: .now() + 5) == .timedOut {
            task.terminate()
            return false
        }
        guard task.terminationStatus == 0 else { return false }
        for _ in 0..<30 {
            if sleepDisabled == value { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return sleepDisabled == value
    }
}
