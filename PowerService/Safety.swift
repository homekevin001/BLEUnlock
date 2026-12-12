import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// Use the battery's own percentage. Power-source labels can lag an unplug.
struct PowerSafety {
    enum Failure: Equatable { case heat, reserve, unavailable }
    let battery: Int?
    let thermal: ProcessInfo.ThermalState

    var failure: Failure? {
        guard thermal == .nominal || thermal == .fair else { return .heat }
        guard let battery, (0...100).contains(battery) else { return .unavailable }
        return battery <= 20 ? .reserve : nil
    }

    static func current() -> Self {
        Self(battery: percent(), thermal: ProcessInfo.processInfo.thermalState)
    }

    private static func percent() -> Int? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let now = desc[kIOPSCurrentCapacityKey] as? Int,
                  let full = desc[kIOPSMaxCapacityKey] as? Int,
                  full > 0, (0...full).contains(now) else { continue }
            return Int(100.0 * Double(now) / Double(full))
        }
        return nil
    }
}
