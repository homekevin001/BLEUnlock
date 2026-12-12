import Cocoa

private var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    guard condition() else { fatalError("Line \(line): \(message)") }
    checks += 1
}

final class TestLease: AwakeLease {
    var available = true
    var held = 0
    var renewals = 0
    func acquire() -> Bool {
        if available { held += 1 }
        return available
    }
    func renew() -> Bool { renewals += 1; return available }
    func release() { held -= 1 }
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

func sessionTests() {
    check(AwakeSession.click(.leftMouseUp, control: false) == .toggle, "primary button")
    check(AwakeSession.click(.rightMouseUp, control: false) == .menu, "secondary button")
    check(AwakeSession.click(.leftMouseUp, control: true) == .menu, "control click")
    let lease = TestLease()
    let session = AwakeSession(lease: lease)
    let ticket = session.generation
    var unlocked = false
    var ended = 0
    session.canKeepAwake = { unlocked }
    session.didExpire = { ended += 1 }
    check(!session.start() && lease.held == 0, "locked display")
    unlocked = true
    lease.available = false
    check(!session.start() && session.accepts(ticket), "acquisition failed safely")
    lease.available = true
    check(session.start() && session.start() && lease.held == 1, "single lease")
    check(!session.accepts(ticket) && !session.accepts(session.generation), "pause gate")
    session.heartbeat()
    check(lease.renewals == 1 && session.paused, "renewed")
    unlocked = false
    session.heartbeat()
    check(ended == 1 && lease.held == 0 && !session.paused, "manual lock")
    unlocked = true
    check(session.start(), "restart")
    lease.available = false
    session.heartbeat()
    check(ended == 2 && !session.paused && lease.held == 0, "renewal failed")
    lease.available = true
    for _ in 0..<100 {
        let old = session.generation
        check(session.start(), "repeated click")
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
    let app = TestApplication.shared as! TestApplication
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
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
    button.performClick(nil)
    check(delegate.ble.suspended && !button.appearsDisabled && button.isEnabled, "full contrast and clickable")
    check(button.image === AppDelegate.awakeIcon && button.image?.isTemplate == true, "template tablet")
    check(button.image?.size == NSSize(width: 16, height: 16) && button.title.isEmpty, "icon only")
    check(button.toolTip == t("paused_hint"), "awake tooltip")
    verifyTabletMask()
    check(powerAssertions().contains { $0.contains("PreventUserIdleDisplaySleep") }, "real display assertion")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 23))
    let during = powerAssertions()
    print("Assertions after renewal:", during)
    check(during.filter { $0.contains("PreventUserIdleDisplaySleep") }.count == 1, "one display assertion")
    check(during.filter { $0.contains("UserIsActive") }.count == 1, "one user activity assertion")
    button.performClick(nil)
    check(!delegate.ble.suspended && !button.appearsDisabled, "second click")
    check(button.image !== AppDelegate.awakeIcon && button.isEnabled, "Bluetooth icon restored")
    check(powerAssertions().isEmpty, "released after resume")
    button.performClick(nil)
    delegate.onScreenLock()
    check(powerAssertions().isEmpty && delegate.manualLock && !delegate.awake.paused, "lock overrides session")
    check(button.image !== AppDelegate.awakeIcon, "manual lock clears awake indicator")
    button.performClick(nil)
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    check(powerAssertions().isEmpty, "released on termination")
    NSStatusBar.system.removeStatusItem(delegate.statusItem)
}

sessionTests()
monitorTests()
migrationTests()
if CommandLine.arguments.contains("smoke") { smokeTest() }
print("PASS: \(checks) checks")
