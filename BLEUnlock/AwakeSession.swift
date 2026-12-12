import AppKit
import IOKit.pwr_mgt

/// Keep this request local to one process. Never change persistent energy preferences.
protocol AwakeLease: AnyObject {
    func acquire() -> Bool
    func renew() -> Bool
    func release()
}

final class DisplayLease: AwakeLease {
    private var display: IOPMAssertionID = 0
    private var activity: IOPMAssertionID = 0
    private let reason = "BLEUnlock Awake" as CFString

    func acquire() -> Bool {
        guard display == 0 else { return true }
        // A display assertion also prevents system idle sleep. Manual sleep takes priority.
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          reason, &display) == kIOReturnSuccess else { return false }
        guard renew() else {
            release()
            return false
        }
        return true
    }

    func renew() -> Bool {
        // Postpone idle screen saver activation without synthesizing mouse or keyboard events.
        return display != 0 &&
            IOPMAssertionDeclareUserActivity(reason, kIOPMUserActiveLocal, &activity) == kIOReturnSuccess
    }

    func release() {
        if activity != 0 {
            IOPMAssertionRelease(activity)
            activity = 0
        }
        if display != 0 {
            IOPMAssertionRelease(display)
            display = 0
        }
    }

    deinit { release() }
}

/// Accessed only on the main run loop. Generations invalidate callbacks even across
/// a pause and a resume within the same half second.
final class AwakeSession {
    enum Click { case menu, toggle }
    static func click(_ type: NSEvent.EventType?, control: Bool) -> Click {
        return control || type == .rightMouseUp || type == .rightMouseDown ? .menu : .toggle
    }

    private let lease: AwakeLease
    private(set) var paused = false
    private(set) var generation: UInt64 = 0
    private var timer: Timer?
    var canKeepAwake: () -> Bool = { false }
    var didExpire: () -> Void = {}

    init(lease: AwakeLease = DisplayLease()) { self.lease = lease }

    func accepts(_ ticket: UInt64) -> Bool { !paused && ticket == generation }

    func invalidatePendingActions() { generation &+= 1 }

    @discardableResult
    func start() -> Bool {
        if paused { return true }
        guard canKeepAwake(), lease.acquire() else { return false }
        invalidatePendingActions()
        paused = true
        let pulse = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.heartbeat() }
        pulse.tolerance = 2
        RunLoop.main.add(pulse, forMode: .common)
        timer = pulse
        return true
    }

    func heartbeat() {
        guard paused else { return }
        if !canKeepAwake() || !lease.renew() {
            stop()
            didExpire()
        }
    }

    func stop() {
        guard paused else { return }
        invalidatePendingActions()
        paused = false
        timer?.invalidate()
        timer = nil
        lease.release()
    }

    deinit { stop() }
}
