import Foundation

final class FakePolicy: SleepPolicy {
    var hasMarker = false
    var sleepDisabled: Bool? = false
    var refuseClaim = false
    var failWrite = false
    var failRestore = false
    var events: [String] = []

    func claim() -> Bool {
        guard !refuseClaim, !hasMarker else { return false }
        events.append("claim")
        hasMarker = true
        return true
    }

    func clearClaim() -> Bool {
        events.append("clear")
        hasMarker = false
        return true
    }

    func setDisabled(_ value: Bool) -> Bool {
        events.append(value ? "on" : "off")
        if !value && failRestore { return false }
        sleepDisabled = value
        return !value || !failWrite
    }
}
