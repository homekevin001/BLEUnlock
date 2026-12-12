import Foundation

var tests = 0
func expect(_ value: @autoclosure () -> Bool, _ label: String, line: UInt = #line) {
    guard value() else { fatalError("Power guard test failed on line \(line): \(label)") }
    tests += 1
}

let alice = UUID(), bob = UUID()
let safe = PowerSafety(battery: 65, thermal: .nominal)
let policy = FakePolicy()
var service = PowerGuard(policy)
expect(service.recover() && policy.events.isEmpty, "no changes at clean boot")
policy.sleepDisabled = true
expect(service.begin(alice, at: 0, safety: safe) == .busy, "other utility owns setting")
expect(service.recover() && policy.events.isEmpty && policy.sleepDisabled == true, "do not clear others")
policy.sleepDisabled = nil
expect(service.begin(alice, at: 0, safety: safe) == .unavailable, "unknown initial policy")
policy.sleepDisabled = false
policy.refuseClaim = true
expect(service.begin(alice, at: 0, safety: safe) == .unavailable && policy.events.isEmpty, "marker unavailable")
policy.refuseClaim = false
for unsafe in [PowerSafety(battery: 20, thermal: .nominal),
               PowerSafety(battery: 7, thermal: .fair),
               PowerSafety(battery: 77, thermal: .serious),
               PowerSafety(battery: 100, thermal: .critical),
               PowerSafety(battery: nil, thermal: .nominal)] {
    expect(service.begin(alice, at: 0, safety: unsafe) != .ready && !policy.hasMarker, "reject unsafe start")
    expect(service.begin(alice, at: 0, safety: safe) == .ready, "normal start")
    expect(service.check(at: 5, safety: unsafe) != nil, "safety stop")
    expect(!policy.hasMarker && policy.sleepDisabled == false && service.owner == nil, "safety cleanup")
}
policy.events = []
expect(service.begin(alice, at: 0, safety: safe) == .ready, "start")
expect(service.begin(bob, at: 1, safety: safe) == .busy, "one session")
expect(service.end(bob) && service.owner == alice, "stale close")
expect(service.renew(bob, at: 10, safety: safe) == .expired, "foreign renew")
for t in stride(from: 20, through: 86400, by: 20) {
    guard service.renew(alice, at: Double(t), safety: safe) == .ready else { fatalError("renew") }
}
expect(policy.events == ["claim", "on"], "a day without rewriting preferences")
expect(service.check(at: 86490, safety: safe) == .expired, "unresponsive client")
expect(policy.events == ["claim", "on", "off", "clear"], "restore before removal")
expect(service.renew(alice, at: 86491, safety: safe) == .expired, "late message cannot re-arm")
expect(service.begin(alice, at: 0, safety: safe) == .ready, "before crash")
service = PowerGuard(policy)
expect(service.recover() && !policy.hasMarker && policy.sleepDisabled == false, "crash or reboot")
policy.failWrite = true
expect(service.begin(alice, at: 0, safety: safe) == .unavailable && policy.sleepDisabled == false, "partial apply")
policy.failWrite = false
expect(service.begin(alice, at: 0, safety: safe) == .ready, "start before failed restore")
policy.failRestore = true
expect(!service.end(alice) && policy.hasMarker, "keep marker on failure")
expect(service.begin(bob, at: 0, safety: safe) != .ready, "do not arm during recovery")
policy.failRestore = false
expect(service.recover() && policy.sleepDisabled == false && !policy.hasMarker, "retry restore")
expect(service.begin(alice, at: 0, safety: safe) == .ready, "new session")
policy.sleepDisabled = false
let previous = policy.events
expect(service.check(at: 20, safety: safe) == .expired && policy.events == previous + ["clear"], "external change")
expect(service.begin(bob, at: 0, safety: safe) == .ready, "last session")
expect(service.end(bob) && !policy.hasMarker && policy.sleepDisabled == false, "normal end")
print("PASS: \(tests) power policy checks")
