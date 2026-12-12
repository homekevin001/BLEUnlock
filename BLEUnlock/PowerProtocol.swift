import Foundation

let powerServiceName = "io.github.homekevin001.BLEUnlockAwake.Power"

enum PowerStatus: Int {
    case ready, missing, busy, reserve, heat, unavailable, expired
}

/// No commands, paths, identifiers, or policy parameters come from the client.
@objc(BLEUnlockPowerProtocol)
protocol PowerProtocol {
    func begin(reply: @escaping (Int) -> Void)
    func renew(reply: @escaping (Int) -> Void)
    func end(reply: @escaping (Bool) -> Void)
}
