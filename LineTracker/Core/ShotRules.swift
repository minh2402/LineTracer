import Foundation

enum ShotType: String, Codable, CaseIterable, Identifiable {
    case topspin, flat, slice, lob
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .topspin: return "arrow.down.forward.circle"
        case .flat: return "arrow.right.circle"
        case .slice: return "arrow.up.forward.circle"
        case .lob: return "arrow.up.and.down.circle"
        }
    }
}

/// Every threshold that turns a fitted flight into a shot type, in one place.
/// Edit these in the app (Settings > Shot rules) or change the defaults here.
struct ShotRules: Codable, Equatable {
    /// A lob goes this high (metres)...
    var lobApexM = 4.5
    /// ...or at least this high when it also leaves the racquet steeply.
    var lobApexWithAngleM = 3.5
    var lobLaunchDeg = 15.0
    /// Fitted lift coefficient at or above this = topspin (the ball dips faster than gravity alone).
    var topspinCL = 0.10
    /// Fitted lift coefficient at or below this = slice (backspin holds the ball up).
    var sliceCL = -0.05
    /// A high arc over the net with some topspin also counts as topspin.
    var topspinClearanceM = 1.2
    var topspinClearanceCL = 0.04

    static let `default` = ShotRules()

    func classify(apexM: Double, launchDeg: Double, cl: Double, netClearanceM: Double?) -> ShotType {
        if apexM >= lobApexM || (launchDeg >= lobLaunchDeg && apexM >= lobApexWithAngleM) { return .lob }
        if cl >= topspinCL { return .topspin }
        if let c = netClearanceM, c >= topspinClearanceM && cl >= topspinClearanceCL { return .topspin }
        if cl <= sliceCL { return .slice }
        return .flat
    }
}
