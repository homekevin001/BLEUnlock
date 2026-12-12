import Foundation

// The real listener, client, and connection identity checks, with a purely
// in-memory implementation of sleep policy. This binary cannot run pmset.
var checks = 0
func waitFor(_ label: String, _ condition: () -> Bool) {
    let timeout = Date(timeIntervalSinceNow: 4)
    while !condition() && timeout > Date() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    guard condition() else { fatalError("XPC test failed: \(label)") }
    checks += 1
}

let policy = FakePolicy()
let server = PowerServer(policy: policy) { PowerSafety(battery: 55, thermal: .nominal) }
func listenerFor(_ requirement: String) -> NSXPCListener {
    let listener = NSXPCListener.anonymous()
    listener.setConnectionCodeSigningRequirement(requirement)
    listener.delegate = server
    listener.resume()
    return listener
}

let listener = listenerFor(CommandLine.arguments[1])
let other = listenerFor("identifier \"io.example.different\"")
func client(_ listener: NSXPCListener) -> PowerConnection {
    PowerConnection { NSXPCConnection(listenerEndpoint: listener.endpoint) }
}
let rejected = client(other)
var status: PowerStatus?
rejected.begin { status = $0 }
waitFor("reject unpaired client") { status == .missing }
rejected.end()
waitFor("unchanged policy") { policy.events.isEmpty }

let first = client(listener)
let second = client(listener)
var a: PowerStatus?, b: PowerStatus?
first.begin { a = $0 }
waitFor("accept paired client") { a == .ready }
second.begin { b = $0 }
waitFor("single owner") { b == .busy }
second.end()
first.renew()
first.end()
waitFor("disconnect restores policy") { server.idleForTest }
waitFor("exactly one on/off") { policy.events == ["claim", "on", "off", "clear"] }

b = nil
second.begin { b = $0 }
waitFor("fresh owner") { b == .ready }
server.shutDownForTest()
waitFor("service interruption reaches client") { b == .missing }
second.end()
waitFor("service restart safe") { server.idleForTest && !policy.hasMarker && policy.sleepDisabled == false }
var confirmed: Bool?
a = nil
first.begin { a = $0 }
waitFor("new owner after interruption") { a == .ready }
first.end { confirmed = $0 }
waitFor("confirmed restore") { confirmed == true && server.idleForTest && !policy.hasMarker }
a = nil
first.begin { a = $0 }
waitFor("start before failure") { a == .ready }
policy.failRestore = true
confirmed = nil
first.end { confirmed = $0 }
waitFor("report failed restore to caller") { confirmed == false && policy.hasMarker }
policy.failRestore = false
waitFor("recovery when setting writable again") { server.shutDown() && !policy.hasMarker }
a = nil
first.begin { a = $0 }
waitFor("no rearm on service exit") { a == .unavailable && !policy.hasMarker }
first.end()
listener.invalidate()
other.invalidate()
print("PASS: \(checks) isolated XPC checks")
