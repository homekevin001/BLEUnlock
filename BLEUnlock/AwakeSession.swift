import AppKit
import IOKit.pwr_mgt

/// This is an idle-sleep assertion, independent of the panel backlight.
protocol AwakeLease: AnyObject {
    func acquire() -> Bool
    func release()
}

final class DisplayLease: AwakeLease {
    private var display: IOPMAssertionID = 0
    private let reason = "BLEUnlock Awake" as CFString

    func acquire() -> Bool {
        guard display == 0 else { return true }
        // The display assertion alone cannot override lid sleep.
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          reason, &display) == kIOReturnSuccess else { return false }
        return true
    }

    func release() {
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

    private let display: AwakeLease
    private let system: SystemLease
    private(set) var paused = false
    private(set) var active = false
    private(set) var generation: UInt64 = 0
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var holdingDisplay = false
    var canPresent: () -> Bool = { false }
    var lidClosed: () -> Bool? = { LidMonitor.shared.closed }
    var didChange: (PowerStatus) -> Void = { _ in }

    init(display: AwakeLease = DisplayLease(), system: SystemLease = PowerConnection()) {
        self.display = display
        self.system = system
    }

    func accepts(_ ticket: UInt64) -> Bool { !paused && ticket == generation }

    func invalidatePendingActions() { generation &+= 1 }

    func start() {
        guard !paused else { return }
        guard canPresent(), lidClosed() == false, display.acquire() else {
            didChange(.unavailable)
            return
        }
        holdingDisplay = true
        invalidatePendingActions()
        paused = true
        // Prevent App Nap from coalescing the client watchdog when the Mac
        // is locked. No user-activity pulses or simulated input are needed.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                        reason: "Confirm active BLEUnlock Awake session")
        let timer = Timer(timeInterval: 25, repeats: true) { [weak self] _ in self?.heartbeat() }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Use the timer's identity to ignore a late reply after stop/restart.
        system.begin { [weak self, weak timer] result in
            guard let self, let timer, self.timer === timer else { return }
            if result == .ready {
                self.active = true
                self.didChange(.ready)
            } else {
                self.fail(result == .missing && self.active ? .expired : result)
            }
        }
    }

    private func fail(_ result: PowerStatus) {
        stop()
        didChange(result)
    }

    func heartbeat() {
        guard paused else { return }
        guard active else { fail(.expired); return }
        refreshDisplay()
        if active { system.renew() }
    }

    func refreshDisplay() {
        guard paused else { return }
        guard let closed = lidClosed() else { fail(.unavailable); return }
        // macOS handles panel blanking on lid close. Keep the existing
        // assertion through that event. Never request display sleep or wake
        // a closed, sleeping or locked display to resume the session.
        if !canPresent() {
            releaseDisplay()
        } else if !closed && !holdingDisplay {
            guard display.acquire() else { fail(.unavailable); return }
            holdingDisplay = true
        }
    }

    func releaseDisplay() {
        if holdingDisplay { display.release(); holdingDisplay = false }
    }

    func stop(confirmed: ((Bool) -> Void)? = nil) {
        guard paused else { return }
        invalidatePendingActions()
        let wasActive = active
        paused = false
        active = false
        timer?.invalidate()
        timer = nil
        releaseDisplay()
        system.end(wasActive ? confirmed : nil)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    deinit { stop() }
}
