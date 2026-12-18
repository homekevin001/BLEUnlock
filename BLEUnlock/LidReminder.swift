import Foundation
import os

protocol ReminderHardware: AnyObject {
    func closedAndAwake() -> Bool
    func connectLogo() -> Bool
    func readLogo() -> BLULogoReading
    func setLogoLit(_ lit: Bool) -> Bool
    func releaseLogo()
    func connectPad() -> Bool
    func tap() -> Bool
    func releasePad()
}

extension BLUReminderHardware: ReminderHardware {}

/// One burst per closure. Only poll while waiting for a lamp transition.
/// Opening, locking or ending the lease synchronously cancels on the main loop.
final class LidReminder {
    private enum Phase { case dark, rising, flashing, taps }
    private let hardware: ReminderHardware
    private let clock: () -> TimeInterval
    private var timer: Timer?
    private var phase = Phase.dark
    private var started = 0.0
    private var due = 0.0
    private var count = 0
    private var pad = false
    private var nextTap = 0.0

    init(hardware: ReminderHardware = BLUReminderHardware(),
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.hardware = hardware
        self.clock = clock
    }

    func start() {
        guard hardware.closedAndAwake() else { return }
        started = clock()
        count = 0
        pad = hardware.connectPad()
        nextTap = started
        due = started
        let logo = hardware.connectLogo()
        guard logo || pad else { stop(); return }
        phase = logo ? .dark : .taps
        if !logo { hardware.releaseLogo() }
        let timer = Timer(timeInterval: 0.024, repeats: true) { [weak self] firing in
            guard let self, self.timer === firing else { return }
            self.tick()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        // Start immediately. Only a real, still-lit logo can delay the first edge.
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        hardware.releasePad()
        hardware.releaseLogo()
    }

    private func tapsOnly() {
        guard pad else { stop(); return }
        hardware.releaseLogo()
        phase = .taps
        due = nextTap
    }

    private func pulse(at time: TimeInterval) {
        count += 1
        nextTap = time + 0.78
        guard pad else { return }
        let accepted = hardware.tap()
        statusLog.notice("Lid reminder tap \(self.count) at \(time - self.started)s accepted: \(accepted)")
        if !accepted || count == 3 {
            hardware.releasePad()
            pad = false
        }
    }

    func tick() {
        guard let timer else { return }
        let now = clock()
        guard now >= due else { return }
        guard hardware.closedAndAwake(), now - started < 9 else { stop(); return }
        switch phase {
        case .dark, .rising:
            // Wait for real darkness before each flash and real light before
            // each tap. Abandon a stalled driver instead of repeating a write.
            let reading = hardware.readLogo()
            guard reading != .unavailable, now - due <= 1.65 else { tapsOnly(); return }
            if phase == .dark {
                guard reading == .dark else { return }
                guard hardware.setLogoLit(true) else { tapsOnly(); return }
                phase = .rising
                due = clock()
                if count == 0 { statusLog.notice("First logo request at \(now - self.started)s") }
            } else if reading == .lit {
                if count == 3 {
                    // The fourth rise stays under macOS automatic brightness.
                    timer.invalidate()
                    self.timer = nil
                    statusLog.notice("Lid reminder steady logo")
                    return
                }
                pulse(at: now)
                phase = .flashing
                due = now + 0.46
            }
        case .flashing:
            guard hardware.setLogoLit(false) else { tapsOnly(); return }
            phase = .dark
            due = clock() + 0.23
        case .taps:
            pulse(at: now)
            if pad { due = nextTap } else { stop(); return }
        }
        // Sleep through fixed intervals. Only a pending edge needs short samples.
        let delay = due - clock()
        if delay > 0 { timer.fireDate = Date(timeIntervalSinceNow: delay) }
    }

    deinit { stop() }
}
