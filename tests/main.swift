import Cocoa

private var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    guard condition() else { fatalError("Line \(line): \(message)") }
    checks += 1
}

final class TestLease: AwakeLease {
    var available = true
    var held = 0
    func acquire() -> Bool {
        if available { held += 1 }
        return available
    }
    func release() { held -= 1 }
}

final class TestSystem: SystemLease {
    var sessions = 0
    var renewals = 0
    var next: PowerStatus? = .ready
    var report: ((PowerStatus) -> Void)?
    func begin(_ report: @escaping (PowerStatus) -> Void) {
        sessions += 1
        self.report = report
        if let next { report(next) }
    }
    func renew() { renewals += 1 }
    func end(_ confirmed: ((Bool) -> Void)?) {
        report = nil
        sessions -= 1
        confirmed?(true)
    }
}

final class Observer: BLEDelegate {
    var changes: [String] = []
    func updatePresence(presence: Bool, reason: String) { changes.append(reason) }
    func newDevice(device: Device) {}
    func updateDevice(device: Device) {}
    func removeDevice(device: Device) {}
    func updateRSSI(rssi: Int?, active: Bool) {}
    func bluetoothPowerWarn() {}
}

// Never address real hardware for synthetic lid notifications, including smoke.
final class FakeReminderHardware: ReminderHardware {
    var now = 0.0
    var logo = true, pad = true, allowed = true
    var powered = false, connected = false, delayed = false
    var failWrite = 0, failTap = 0
    var reading: BLULogoReading?
    var probes = 0, samples = 0, handoffs = 0
    var writes: [Bool] = []
    var taps: [Double] = []
    var ledOnAtTap: [Bool] = []
    private weak var driver: LidReminder?
    func makeReminder() -> LidReminder {
        let reminder = LidReminder(hardware: self, clock: { [unowned self] in self.now })
        driver = reminder
        return reminder
    }

    func closedAndAwake() -> Bool { allowed }
    func connectPad() -> Bool { connected = pad; return pad }
    func connectLogo() -> Bool { probes += 1; return logo }
    func setLogoLit(_ lit: Bool) -> Bool {
        writes.append(lit)
        powered = lit
        return writes.count != failWrite
    }
    func readLogo() -> BLULogoReading {
        samples += 1
        return reading ?? (powered ? (delayed ? .changing : .lit) : .dark)
    }
    func releaseLogo() {
        if powered { handoffs += 1 }
        powered = false
    }
    func tap() -> Bool {
        guard connected else { fatalError("actuator not connected") }
        ledOnAtTap.append(powered)
        taps.append(now)
        return taps.count != failTap
    }
    func releasePad() { connected = false }

    func advance(_ seconds: Double) {
        let end = now + seconds
        while now < end {
            now = min(end, now + 0.024)
            driver?.tick()
        }
    }
}

func reminderTests() {
    let edges = [true, false, true, false, true, false, true]
    for logo in [false, true] {
        for pad in [false, true] {
            let h = FakeReminderHardware()
            h.logo = logo
            h.pad = pad
            let reminder = h.makeReminder()
            reminder.start()
            check(h.writes == (logo ? [true] : []), "start immediately when already dark")
            h.advance(7)
            check(h.writes == (logo ? edges : []), "only a dedicated logo gets events")
            check(h.ledOnAtTap == (pad ? Array(repeating: logo, count: 3) : []), "independent feedback")
            check(h.powered == logo && !h.connected, "hold without an open actuator")
            if pad && !logo { check(h.taps.first == 0, "no delay without light") }
            let samples = h.samples
            h.advance(35)
            check(h.samples == samples, "no polls in steady state")
            check(h.writes == (logo ? edges : []), "steady state never rewrites light")
            reminder.stop()
            reminder.stop()
            check(!h.powered && h.handoffs == (logo ? 1 : 0), "release exactly once")
        }
    }
    do {
        let h = FakeReminderHardware()
        h.reading = .lit
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(0.10)
        check(h.writes.isEmpty && h.taps.isEmpty, "respect a still-lit logo")
        h.reading = .dark
        h.advance(0.024)
        check(h.writes == [true] && h.taps.isEmpty, "request at first dark sample")
        h.reading = .lit
        h.advance(0.024)
        check(h.taps.first == h.now, "tap on the first rise without a fixed delay")
        reminder.stop()
    }
    do {
        let h = FakeReminderHardware()
        h.delayed = true
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(0.98)
        check(h.taps.isEmpty && h.writes == [true], "tap waits for driver readback")
        h.delayed = false
        h.advance(0.04)
        check(h.taps.count == 1 && h.taps[0] >= 0.98, "tap on first confirmed light")
        h.advance(0.41)
        check(h.writes == [true], "measure flash from confirmed light")
        h.advance(0.08)
        check(h.writes == [true, false], "fade after visible interval")
        h.advance(4)
        h.powered = false
        h.advance(5)
        check(!h.powered && h.writes == edges, "system dimming wins without a fight")
    }
    for failure in 1...7 {
        let h = FakeReminderHardware()
        h.failWrite = failure
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(8)
        check(h.writes == Array(edges.prefix(failure)) && !h.powered, "partial control failure releases logo")
        check(h.taps.count == 3 && !h.connected, "finish remaining taps only")
    }
    for failure in 1...3 {
        let h = FakeReminderHardware()
        h.failTap = failure
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(8)
        check(h.powered && h.writes == edges && h.taps.count == failure, "tap failure leaves light intact")
        reminder.stop()
    }
    for state in [BLULogoReading.changing, .unavailable, .lit] {
        let h = FakeReminderHardware()
        h.reading = state
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(7)
        check(h.taps.count == 3 && h.writes.isEmpty, "no write when initial darkness cannot be verified")
    }
    do {
        let h = FakeReminderHardware()
        h.delayed = true
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(8)
        check(h.writes == [true] && h.handoffs == 1 && h.taps.count == 3, "bounded first rise timeout")
    }
    for t in [0.1, 0.4, 0.6, 1.0, 1.3, 2.1, 2.5, 2.9, 4.0] {
        let h = FakeReminderHardware()
        let reminder = h.makeReminder()
        reminder.start()
        h.advance(t)
        h.allowed = false
        if t >= 2.5 { reminder.stop() }
        let sent = h.taps.count, events = h.writes.count
        h.advance(8)
        check(!h.connected && !h.powered, "cancel on power or lid change")
        check(h.taps.count == sent && h.writes.count == events, "no stale command")
    }
    let h = FakeReminderHardware()
    let system = TestSystem()
    system.next = nil
    var closed = false
    let session = AwakeSession(display: TestLease(), system: system, reminder: h.makeReminder(), setCovered: { _ in })
    session.lidClosed = { closed }
    session.canPresent = { true }
    closed = true
    session.refreshDisplay()
    closed = false
    session.start()
    closed = true
    session.refreshDisplay()
    h.advance(2)
    check(h.probes == 0, "no event until the service confirms")
    system.report?(.ready)
    for _ in 0..<10 { session.refreshDisplay(); h.advance(0.5) }
    session.heartbeat()
    check(h.probes == 1 && h.taps.count == 3 && h.powered, "one sequence despite screen changes")
    session.releaseDisplay()
    session.refreshDisplay()
    check(!h.powered && h.probes == 1, "cannot restart while locked or still closed")
    closed = false
    session.refreshDisplay()
    closed = true
    session.refreshDisplay()
    h.advance(0.5)
    closed = false
    session.refreshDisplay()
    h.advance(3)
    check(h.probes == 2 && h.taps.count == 4 && !h.powered && !h.connected, "early open stops burst")
    closed = true
    session.refreshDisplay()
    h.advance(5)
    system.report?(.reserve)
    h.advance(5)
    check(h.probes == 3 && !h.powered && !session.paused, "low battery ends steady state")
    let stalled = FakeReminderHardware()
    stalled.reading = .changing
    let reminder = stalled.makeReminder()
    reminder.start()
    stalled.now = 12
    reminder.tick()
    check(stalled.taps.isEmpty && stalled.writes.isEmpty && !stalled.connected, "never replay a stale burst")
    let disabled = FakeReminderHardware()
    disabled.allowed = false
    let disarmed = disabled.makeReminder()
    disarmed.start()
    check(disabled.probes == 0 && !disabled.connected, "require actual sleep prevention")
}

func sessionTests() {
    check(AwakeSession.click(.leftMouseUp, control: false) == .toggle, "primary button")
    check(AwakeSession.click(.rightMouseUp, control: false) == .menu, "secondary button")
    check(AwakeSession.click(.leftMouseUp, control: true) == .menu, "control click")
    let lease = TestLease()
    let system = TestSystem()
    var covered = false
    let session = AwakeSession(display: lease, system: system, reminder: FakeReminderHardware().makeReminder(),
                               setCovered: { covered = $0 })
    let ticket = session.generation
    var unlocked = false
    var closed: Bool? = false
    var result = PowerStatus.ready
    session.canPresent = { unlocked }
    session.lidClosed = { closed }
    session.didChange = { result = $0 }
    session.start()
    check(!session.paused && lease.held == 0, "locked display")
    unlocked = true
    lease.available = false
    session.start()
    check(!session.paused && session.accepts(ticket), "acquisition failed safely")
    lease.available = true
    closed = nil
    session.start()
    check(!session.paused && system.sessions == 0, "no lid sensor")
    closed = false
    session.start()
    session.start()
    check(session.active && lease.held == 1 && system.sessions == 1, "single lease")
    check(!covered, "open lid leaves the desktop alone")
    check(!session.accepts(ticket) && !session.accepts(session.generation), "pause gate")
    session.heartbeat()
    check(system.renewals == 1 && session.paused, "renewed")
    closed = true
    session.refreshDisplay()
    check(lease.held == 1 && session.active && system.sessions == 1, "close retains existing idle assertion")
    check(covered, "cover a closed active display")
    for _ in 0..<8 { session.heartbeat() }
    check(covered, "cover persists on renewal")
    check(lease.held == 1 && system.renewals == 9, "renew without changing brightness or display lease")
    closed = false
    session.refreshDisplay()
    check(lease.held == 1 && system.sessions == 1, "reopen keeps the original session")
    check(!covered, "remove the cover on reopen")
    closed = true
    unlocked = false
    session.heartbeat()
    check(lease.held == 0 && session.active, "release on explicit lock while closed")
    unlocked = true
    session.refreshDisplay()
    check(lease.held == 0 && !covered, "do not reacquire or cover with lid closed after release")
    unlocked = false
    closed = false
    session.refreshDisplay()
    check(lease.held == 0 && session.active, "do not light the lock screen")
    unlocked = true
    session.refreshDisplay()
    check(lease.held == 1 && session.active && system.sessions == 1, "open and unlocked")
    closed = true
    session.refreshDisplay()
    check(covered, "second close")
    system.report?(.heat)
    check(!covered, "safety stop removes the cover")
    closed = false
    check(!session.paused && result == .heat && lease.held == 0 && system.sessions == 0, "safety stop")
    for rejection in [PowerStatus.reserve, .busy, .unavailable, .missing] {
        system.next = rejection
        session.start()
        check(!session.paused && result == rejection && lease.held == 0 && system.sessions == 0, "no false success")
    }
    system.next = nil
    session.start()
    check(!session.active && session.paused, "waiting for reply")
    closed = true
    session.refreshDisplay()
    check(!covered, "no cover without service confirmation")
    system.report?(.ready)
    check(covered && session.active, "lid closed while waiting for service")
    closed = nil
    session.refreshDisplay()
    check(!covered && !session.active && result == .unavailable, "remove on sensor loss")
    closed = false
    session.start()
    let old = system.report
    session.stop()
    session.start()
    old?(.ready)
    check(!session.active, "ignore a stale start reply")
    session.heartbeat()
    check(result == .expired && lease.held == 0 && !session.paused, "timeout")
    system.next = .ready
    session.start()
    closed = true
    session.refreshDisplay()
    check(covered, "close before stop")
    session.stop()
    session.refreshDisplay()
    check(!covered && !session.paused, "stop and late lid event leave the screen clear")
    closed = false
    for _ in 0..<100 {
        let old = session.generation
        session.start()
        check(session.active && system.sessions == 1, "repeated click")
        session.stop()
        session.stop()
        check(lease.held == 0 && !session.accepts(old), "stale action discarded")
    }
}

func monitorTests() {
    let id = UUID()
    let ble = BLE(startBluetooth: false)
    let observer = Observer()
    ble.delegate = observer
    ble.signalTimeout = 0.12
    ble.proximityTimeout = 0.03
    ble.latestN = 1
    ble.startMonitor(uuid: id)
    check(!ble.mayUnlock, "no fresh signal")
    ble.updateMonitoredPeripheral(127)
    check(!ble.mayUnlock, "invalid RSSI")
    ble.updateMonitoredPeripheral(-40)
    check(ble.mayUnlock, "near")
    ble.updateMonitoredPeripheral(-95)
    let previous = ble.proximityTimer
    check(previous?.isValid == true, "queued departure")
    ble.suspendMonitoring()
    ble.startScanning()
    ble.updateMonitoredPeripheral(-38)
    check(!ble.scanMode && !ble.mayUnlock && ble.latestRSSIs.isEmpty, "paused")
    check(ble.signalTimer == nil && previous?.isValid == false, "both timeouts cancelled")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.17))
    check(observer.changes == ["close"], "no actions during pause")
    ble.resumeMonitoring()
    check(ble.monitoredUUID == id && !ble.mayUnlock, "same selection, no stale authorization")
    ble.updateMonitoredPeripheral(-72)
    check(!ble.mayUnlock, "hysteresis band requires a nearer reading")
    ble.updateMonitoredPeripheral(-48)
    check(ble.mayUnlock, "reconfirmed")
    ble.requireNewSignal()
    check(!ble.mayUnlock, "signal invalidation")
    ble.updateMonitoredPeripheral(-48)
    ble.updateMonitoredPeripheral(-91)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.07))
    check(observer.changes.last == "away" && !ble.mayUnlock, "departure after resume")
    ble.updateMonitoredPeripheral(-40)
    check(ble.mayUnlock, "came back")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.17))
    check(observer.changes.last == "lost" && !ble.mayUnlock, "signal loss")
    ble.suspendMonitoring()
}

func migrationTests() {
    let suite = "io.github.BLEUnlockAwake.Tests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let device = UUID().uuidString
    prefs.set(-50, forKey: "unlockRSSI")
    let original: [String: Any] = ["device": device, "launchAtLogin": true, "lockRSSI": -85,
        "unlockRSSI": -65, "event": "ignored", "password": "ignored", "paused": true]
    check(migrateSettings(from: original, to: prefs), "startup import")
    check(prefs.string(forKey: "device") == device && prefs.integer(forKey: "lockRSSI") == -85, "selection")
    check(prefs.integer(forKey: "unlockRSSI") == -50, "existing preference")
    check(["event", "password", "paused"].allSatisfy { prefs.object(forKey: $0) == nil }, "allowlist")
    check(!migrateSettings(from: ["device": UUID().uuidString], to: prefs) &&
          prefs.string(forKey: "device") == device, "only migrate once")
}

func powerAssertions() -> [String] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    process.arguments = ["-g", "assertions"]
    let pipe = Pipe()
    process.standardOutput = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    check(process.terminationStatus == 0, "pmset")
    return String(decoding: data, as: UTF8.self).components(separatedBy: "\n").filter {
        $0.contains("pid \(getpid())(") && $0.contains("BLEUnlock Awake")
    }
}

// Supply a local event to the test app only. No event is posted to the desktop.
final class TestApplication: NSApplication {
    var testEvent: NSEvent?
    override var currentEvent: NSEvent? { testEvent ?? super.currentEvent }
}

final class MenuProbe: NSObject, NSMenuDelegate {
    var visits = 0
    func menuWillOpen(_ menu: NSMenu) {
        visits += 1
        DispatchQueue.main.async { menu.cancelTracking() }
    }
}

func verifySecondaryClick(_ app: TestApplication, _ delegate: AppDelegate, _ button: NSStatusBarButton) {
    let probe = MenuProbe()
    let previous = delegate.mainMenu.delegate
    delegate.mainMenu.delegate = probe
    for (kind, flags) in [(NSEvent.EventType.rightMouseUp, NSEvent.ModifierFlags()),
                          (.leftMouseUp, .control)] {
        app.testEvent = NSEvent.mouseEvent(with: kind, location: .zero, modifierFlags: flags,
                                          timestamp: 1, windowNumber: 0, context: nil,
                                          eventNumber: 1, clickCount: 1, pressure: 0)
        check(app.testEvent != nil, "test mouse event")
        delegate.statusClicked(button)
        app.testEvent = nil
        check(delegate.statusItem.menu == nil && !delegate.awake.paused, "menu detaches")
    }
    check(probe.visits == 2, "right and control clicks open the menu")
    delegate.mainMenu.delegate = previous
}

// Check the actual template raster, including the transparent groove, at both display scales.
func verifyTabletMask() {
    for scale in [1, 2] {
        let width = scale * 16
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: 16, height: 16)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        AppDelegate.awakeIcon.draw(in: NSRect(origin: .zero, size: bitmap.size))
        NSGraphicsContext.restoreGraphicsState()
        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            return bitmap.colorAt(x: x * scale, y: y * scale)!.alphaComponent
        }
        check(alpha(0, 0) < 0.05 && alpha(15, 15) < 0.05, "transparent corners")
        check(alpha(4, 8) > 0.95 && alpha(12, 8) > 0.95, "solid tablet")
        check(alpha(8, 4) < 0.05 && alpha(8, 8) < 0.05 && alpha(8, 11) < 0.05, "vertical groove")
        check(alpha(8, 1) > 0.95 && alpha(8, 14) > 0.95, "continuous rim")
        if let png = bitmap.representation(using: .png, properties: [:]) {
            try! png.write(to: URL(fileURLWithPath: "build/awake@\(scale)x.png"))
        }
    }
}

// A dedicated test executable, with Bluetooth disabled and no access to login items or passwords.
func smokeTest() {
    let hardware = FakeReminderHardware()
    let sequence = LidReminder(hardware: hardware)
    sequence.start()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 3.8))
    check(hardware.ledOnAtTap == [true, true, true] && hardware.writes == [true, false, true, false, true, false, true],
          "real timer drives one burst and then holds")
    sequence.stop()
    let app = TestApplication.shared as! TestApplication
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    let system = TestSystem()
    if let closed = LidMonitor.shared.closed {
        print("Real clamshell snapshot: closed =", closed)
    } else {
        print("No lid sensor detected on this machine")
    }
    // Never order a window over the user's desktop for synthetic lid tests.
    if let screen = PanelCover.builtInScreen() {
        let cover = PanelCover(screen: screen)
        check(!cover.isVisible && cover.frame == screen.frame, "cover fits the entire panel")
        check(cover.isOpaque && cover.backgroundColor == .black && !cover.hasShadow, "solid black")
        check(!cover.canBecomeKey && !cover.canBecomeMain && cover.ignoresMouseEvents, "no input or focus")
        check(!cover.isRestorable && cover.animationBehavior == .none, "no restoration or fade")
    }
    var covered = false
    delegate.awake = AwakeSession(system: system, reminder: FakeReminderHardware().makeReminder(), setCovered: { covered = $0 })
    var closed = false
    delegate.awake.lidClosed = { closed }
    delegate.constructMenu()
    let button = delegate.statusItem.button!
    verifySecondaryClick(app, delegate, button)
    // A programmatic performClick would otherwise inherit the prior Control event.
    app.testEvent = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [],
                                      timestamp: 2, windowNumber: 0, context: nil,
                                      eventNumber: 2, clickCount: 1, pressure: 0)
    check(app.currentEvent?.modifierFlags.contains(.control) == false, "control released")
    check(button.target === delegate && button.action == #selector(AppDelegate.statusClicked(_:)),
          "status item still bound after menu dismissal")
    check(powerAssertions().isEmpty, "clean baseline")
    system.next = .unavailable
    button.performClick(nil)
    check(!delegate.awake.paused && !delegate.ble.suspended, "monitoring after failed start")
    check(app.modalWindow == nil && button.toolTip == t("awake_failed"), "no modal on failure")
    check(delegate.mainMenu.items.contains { !$0.isHidden && $0.title == t("awake_failed") },
          "power message in menu")
    system.next = .ready
    button.performClick(nil)
    check(delegate.ble.suspended && !button.appearsDisabled && button.isEnabled, "full contrast and clickable")
    check(button.image === AppDelegate.awakeIcon && button.image?.isTemplate == true, "template tablet")
    check(button.image?.size == NSSize(width: 16, height: 16) && button.title.isEmpty, "icon only")
    check(button.toolTip == t("paused_hint"), "awake tooltip")
    check(!delegate.mainMenu.items.contains { !$0.isHidden && $0.title == t("awake_failed") },
          "next click clears the previous failure")
    verifyTabletMask()
    check(powerAssertions().contains { $0.contains("PreventUserIdleDisplaySleep") }, "real display assertion")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 28))
    let during = powerAssertions()
    print("Assertions after renewal:", during)
    check(during.filter { $0.contains("PreventUserIdleDisplaySleep") }.count == 1, "one display assertion")
    check(!during.contains { $0.contains("UserIsActive") }, "no simulated user activity")
    check(system.renewals == 1, "renewed system lease only")
    closed = true
    delegate.awake.refreshDisplay()
    check(covered, "show on lid notification")
    let closedAssertions = powerAssertions()
    check(closedAssertions.count == 1 && closedAssertions[0].contains("PreventUserIdleDisplaySleep"),
          "close keeps the idle assertion")
    check(delegate.awake.active && delegate.ble.suspended && !delegate.manualLock,
          "lid alone does not request a lock or trigger BLE actions")
    closed = false
    delegate.awake.refreshDisplay()
    check(powerAssertions().count == 1 && !delegate.manualLock && !covered, "ordinary reopening")
    closed = true
    delegate.applicationDidChangeScreenParameters(Notification(name: NSApplication.didChangeScreenParametersNotification))
    check(covered, "refresh cover after display changes")
    delegate.onScreenLock()
    check(powerAssertions().isEmpty && delegate.manualLock && delegate.awake.active,
          "manual lock still wins with lid closed")
    check(!covered, "never cover the lock screen")
    delegate.onUnlock()
    check(powerAssertions().isEmpty, "unlock while closed does not wake panel")
    delegate.onDisplaySleep()
    delegate.onDisplayWake()
    check(powerAssertions().isEmpty && delegate.awake.active, "closed lid even if external display wakes")
    closed = false
    delegate.awake.refreshDisplay()
    check(powerAssertions().count == 1 && delegate.awake.active, "open and visible")
    button.performClick(nil)
    check(!delegate.ble.suspended && !button.appearsDisabled, "second click")
    check(button.image !== AppDelegate.awakeIcon && button.isEnabled, "Bluetooth icon restored")
    check(powerAssertions().isEmpty, "released after resume")
    button.performClick(nil)
    delegate.onScreenLock()
    check(powerAssertions().isEmpty && delegate.manualLock && delegate.awake.active, "lock keeps system awake")
    check(button.image === AppDelegate.awakeIcon, "session persists")
    delegate.onUnlock()
    check(powerAssertions().count == 1, "reacquire on unlock")
    delegate.onScreensaverStart()
    check(powerAssertions().isEmpty && delegate.awake.active, "saver respected")
    delegate.onScreensaverStop()
    check(powerAssertions().count == 1, "saver stopped")
    delegate.onConsoleResign()
    check(!delegate.awake.active && powerAssertions().isEmpty, "user switch ends session")
    delegate.onConsoleActive()
    button.performClick(nil)
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    check(powerAssertions().isEmpty, "released on termination")
    NSStatusBar.system.removeStatusItem(delegate.statusItem)
}

sessionTests()
reminderTests()
monitorTests()
migrationTests()
if CommandLine.arguments.contains("smoke") { smokeTest() }
print("PASS: \(checks) checks")
