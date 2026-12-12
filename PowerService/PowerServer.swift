import Foundation
import SystemConfiguration
import os

/// One serialized owner of the shared power preference. No UI privileges,
/// BLE access or Keychain API is needed in this process.
final class PowerServer: NSObject, NSXPCListenerDelegate {
    fileprivate let queue = DispatchQueue(label: powerServiceName)
    fileprivate let guardState: PowerGuard
    fileprivate let sample: () -> PowerSafety
    fileprivate var active: PowerPeer?
    fileprivate let log = Logger(subsystem: powerServiceName, category: "Policy")
    private var timer: DispatchSourceTimer?
    private var stopping = false

    init(policy: SleepPolicy, sample: @escaping () -> PowerSafety = PowerSafety.current) {
        self.guardState = PowerGuard(policy)
        self.sample = sample
        super.init()
        queue.sync { retryRecovery() }
    }

    private func retryRecovery() {
        if guardState.recover() {
            timer?.cancel()
            timer = nil
        } else {
            log.error("Could not restore the sleep policy yet")
            monitor()
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        var consoleUID: uid_t = 0
        guard SCDynamicStoreCopyConsoleUser(nil, &consoleUID, nil) != nil,
              consoleUID != 0, connection.effectiveUserIdentifier == consoleUID else { return false }
        let peer = PowerPeer(self, connection)
        connection.exportedInterface = NSXPCInterface(with: PowerProtocol.self)
        connection.exportedObject = peer
        connection.invalidationHandler = { [weak self] in
            self?.queue.async { peer.close() }
        }
        connection.resume()
        return true
    }

    fileprivate func begin(_ peer: PowerPeer) -> PowerStatus {
        guard !stopping else { return .unavailable }
        let state = guardState.begin(peer.id, at: ProcessInfo.processInfo.systemUptime, safety: sample())
        if state == .ready {
            active = peer
            log.notice("Temporary lid session started")
        }
        if state == .ready || state == .unavailable { monitor() }
        return state
    }

    private func monitor() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard let client = self.active else { self.retryRecovery(); return }
            if self.guardState.check(at: ProcessInfo.processInfo.systemUptime, safety: self.sample()) != nil {
                self.log.notice("Automatic safety stop or client timeout")
                client.close()
                client.connection?.invalidate()
            }
        }
        timer.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(1))
        timer.resume()
        self.timer = timer
    }

    fileprivate func release(_ peer: PowerPeer) -> Bool {
        if active === peer { active = nil }
        guard guardState.end(peer.id) else {
            monitor()
            return false
        }
        if active == nil { retryRecovery() }
        return true
    }

    func shutDown() -> Bool {
        queue.sync {
            stopping = true
            if let client = active { client.close() }
            return guardState.recover()
        }
    }
}

private final class PowerPeer: NSObject, PowerProtocol {
    let id = UUID()
    weak var connection: NSXPCConnection?
    private let server: PowerServer
    private var closed = false
    private var restored = false

    init(_ server: PowerServer, _ connection: NSXPCConnection) {
        self.server = server
        self.connection = connection
    }

    func begin(reply: @escaping (Int) -> Void) {
        server.queue.async { [self] in
            guard !closed else { reply(PowerStatus.expired.rawValue); return }
            let state = server.begin(self)
            reply(state.rawValue)
        }
    }

    func renew(reply: @escaping (Int) -> Void) {
        server.queue.async { [self] in
            let state = server.guardState.renew(id, at: ProcessInfo.processInfo.systemUptime, safety: server.sample())
            if state != .ready { close() }
            reply(state.rawValue)
        }
    }

    func end(reply: @escaping (Bool) -> Void) {
        server.queue.async { [self] in reply(close()) }
    }

    @discardableResult
    func close() -> Bool {
        if !closed {
            closed = true
            restored = server.release(self)
        }
        return restored
    }
}

#if POWER_TESTS
extension PowerServer {
    var idleForTest: Bool {
        queue.sync { active == nil && guardState.owner == nil }
    }

    func shutDownForTest() {
        queue.sync { active?.connection?.invalidate() }
    }
}
#endif
