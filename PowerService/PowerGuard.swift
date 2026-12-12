import Foundation

/// The only settings a session can change. A marker means both readings
/// were off when we started. It survives a service crash or a reboot.
protocol SleepPolicy {
    var hasMarker: Bool { get }
    var sleepDisabled: Bool? { get }
    func claim() -> Bool
    func clearClaim() -> Bool
    func setDisabled(_ value: Bool) -> Bool
}

/// All callers are serialized on the helper's serial queue. A connection gets
/// its own ID so a late disconnect can never release somebody else's session.
final class PowerGuard {
    private let policy: SleepPolicy
    private(set) var owner: UUID?
    private var deadline: TimeInterval = 0
    private let maximumSilence: TimeInterval = 90

    init(_ policy: SleepPolicy) { self.policy = policy }

    @discardableResult
    func recover() -> Bool {
        guard owner == nil else { return false }
        guard policy.hasMarker else { return true }
        guard policy.sleepDisabled == false || policy.setDisabled(false) else { return false }
        return policy.sleepDisabled == false && policy.clearClaim()
    }

    func begin(_ id: UUID, at now: TimeInterval, safety: PowerSafety) -> PowerStatus {
        if let failure = unsafe(safety) { return failure }
        guard owner == nil, recover() else { return .busy }
        guard let disabled = policy.sleepDisabled else { return .unavailable }
        guard !disabled else { return .busy }
        guard policy.claim() else { return .unavailable }
        guard policy.setDisabled(true), policy.sleepDisabled == true else {
            recover()
            return .unavailable
        }
        owner = id
        deadline = now + maximumSilence
        return .ready
    }

    func renew(_ id: UUID, at now: TimeInterval, safety: PowerSafety) -> PowerStatus {
        guard owner == id else { return .expired }
        if let failure = check(at: now, safety: safety) { return failure }
        deadline = now + maximumSilence
        return .ready
    }

    @discardableResult
    func end(_ id: UUID) -> Bool {
        guard id == owner else { return true }
        owner = nil
        return recover()
    }

    /// Do not fight another power manager by repeatedly writing the setting.
    func check(at now: TimeInterval, safety: PowerSafety) -> PowerStatus? {
        guard let id = owner else { return nil }
        if let failure = unsafe(safety) {
            end(id)
            return failure
        }
        guard now < deadline, policy.sleepDisabled == true else {
            end(id)
            return .expired
        }
        return nil
    }

    private func unsafe(_ safety: PowerSafety) -> PowerStatus? {
        switch safety.failure {
        case .heat: return .heat
        case .reserve: return .reserve
        case .unavailable: return .unavailable
        case nil: return nil
        }
    }
}
