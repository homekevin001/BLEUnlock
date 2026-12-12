import Foundation

/// One connection for one user-initiated session. Never re-arm after an
/// interruption. The system service also releases the policy on client death.
protocol SystemLease: AnyObject {
    func begin(_ report: @escaping (PowerStatus) -> Void)
    func renew()
    func end(_ confirmed: ((Bool) -> Void)?)
}

final class PowerConnection: SystemLease {
    private let connect: () -> NSXPCConnection
    private var current: NSXPCConnection?
    private var report: ((PowerStatus) -> Void)?
    private var awaitingReply = false

    init(connect: @escaping () -> NSXPCConnection = {
        let connection = NSXPCConnection(machServiceName: powerServiceName, options: .privileged)
        connection.setCodeSigningRequirement("identifier \"\(powerServiceName)\"")
        return connection
    }) {
        self.connect = connect
    }

    func begin(_ report: @escaping (PowerStatus) -> Void) {
        let connection = connect()
        current = connection
        self.report = report
        connection.remoteObjectInterface = NSXPCInterface(with: PowerProtocol.self)
        let lost: () -> Void = { [weak self, weak connection] in
            DispatchQueue.main.async {
                guard let self, let connection, self.current === connection else { return }
                self.report?(.missing)
            }
        }
        connection.interruptionHandler = lost
        connection.invalidationHandler = lost
        connection.resume()
        request(connection, start: true)
    }

    private func request(_ connection: NSXPCConnection, start: Bool) {
        guard !awaitingReply else { report?(.expired); return }
        awaitingReply = true
        let received: (Int) -> Void = { [weak self, weak connection] raw in
            DispatchQueue.main.async {
                guard let self, let connection, self.current === connection else { return }
                self.awaitingReply = false
                let status = PowerStatus(rawValue: raw) ?? .unavailable
                if start || status != .ready { self.report?(status) }
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in received(PowerStatus.missing.rawValue) }
        guard let service = proxy as? PowerProtocol else { received(PowerStatus.missing.rawValue); return }
        if start { service.begin(reply: received) } else { service.renew(reply: received) }
    }

    func renew() {
        if let connection = current { request(connection, start: false) }
    }

    func end(_ confirmed: ((Bool) -> Void)? = nil) {
        guard let connection = current else { confirmed?(false); return }
        report = nil
        current = nil
        awaitingReply = false
        // Termination and cancellation use the same cleanup as client death.
        guard let confirmed else { connection.invalidate(); return }
        // A normal click requests a verified readback. Invalidate even if the
        // daemon stops replying, and ignore late replies after the timeout.
        var completed = false
        let finish: (Bool) -> Void = { restored in
            DispatchQueue.main.async {
                guard !completed else { return }
                completed = true
                connection.invalidate()
                confirmed(restored)
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in finish(false) }
        guard let service = proxy as? PowerProtocol else { finish(false); return }
        service.end(reply: finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { finish(false) }
    }

    deinit { end() }
}
