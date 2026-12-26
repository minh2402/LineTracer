import Foundation

/// Which sidelines count.
enum CourtMode: String, Codable, CaseIterable, Identifiable {
    case singles, doubles
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Court geometry in metres. Origin is the centre of the net on the ground,
/// x runs across the court, y along it (negative = the end nearer the camera), z up.
enum Court {
    static let halfLength = 11.885
    static let halfWidthDoubles = 5.485
    static let halfWidthSingles = 4.115
    static let serviceLineY = 6.40
    static let netHeightCentre = 0.914
    static let netHeightPost = 1.07
    static let postX = 6.40

    static func netHeight(atX x: Double) -> Double {
        netHeightCentre + (netHeightPost - netHeightCentre) * min(abs(x) / postX, 1)
    }

    static func isInServiceBoxes(_ p: Vec2, margin: Double = 0) -> Bool {
        abs(p.x) <= halfWidthSingles + margin && abs(p.y) <= serviceLineY + margin
    }

    static func isInSingles(_ p: Vec2, margin: Double = 0) -> Bool {
        abs(p.x) <= halfWidthSingles + margin && abs(p.y) <= halfLength + margin
    }

    static func isInDoubles(_ p: Vec2, margin: Double = 0) -> Bool {
        abs(p.x) <= halfWidthDoubles + margin && abs(p.y) <= halfLength + margin
    }
}

/// Points on the court the user can tap during calibration.
enum CourtKeypoint: String, CaseIterable, Codable, Identifiable {
    case nearLeftDoubles, nearRightDoubles, farRightDoubles, farLeftDoubles
    case nearLeftSingles, nearRightSingles, farRightSingles, farLeftSingles
    case nearServiceLeft, nearServiceT, nearServiceRight
    case farServiceLeft, farServiceT, farServiceRight
    case netPostLeft, netPostRight

    var id: String { rawValue }

    /// The four corners every calibration needs, in the order the app asks for them.
    static let required: [CourtKeypoint] = [.nearLeftDoubles, .nearRightDoubles, .farRightDoubles, .farLeftDoubles]
    static let optional: [CourtKeypoint] = [.netPostLeft, .netPostRight, .nearServiceT, .farServiceT, .nearLeftSingles, .nearRightSingles,
                                            .farRightSingles, .farLeftSingles, .nearServiceLeft, .nearServiceRight,
                                            .farServiceLeft, .farServiceRight]

    var world: Vec2 {
        let L = Court.halfLength, D = Court.halfWidthDoubles, S = Court.halfWidthSingles, V = Court.serviceLineY
        switch self {
        case .nearLeftDoubles: return Vec2(-D, -L)
        case .nearRightDoubles: return Vec2(D, -L)
        case .farRightDoubles: return Vec2(D, L)
        case .farLeftDoubles: return Vec2(-D, L)
        case .nearLeftSingles: return Vec2(-S, -L)
        case .nearRightSingles: return Vec2(S, -L)
        case .farRightSingles: return Vec2(S, L)
        case .farLeftSingles: return Vec2(-S, L)
        case .nearServiceLeft: return Vec2(-S, -V)
        case .nearServiceT: return Vec2(0, -V)
        case .nearServiceRight: return Vec2(S, -V)
        case .farServiceLeft: return Vec2(-S, V)
        case .farServiceT: return Vec2(0, V)
        case .farServiceRight: return Vec2(S, V)
        case .netPostLeft: return Vec2(-Court.postX, 0)
        case .netPostRight: return Vec2(Court.postX, 0)
        }
    }

    /// What the app says when it asks for this point. "Near" = the baseline closest to the phone.
    var instruction: String {
        switch self {
        case .nearLeftDoubles: return "Near baseline, left doubles corner"
        case .nearRightDoubles: return "Near baseline, right doubles corner"
        case .farRightDoubles: return "Far baseline, right doubles corner"
        case .farLeftDoubles: return "Far baseline, left doubles corner"
        case .nearLeftSingles: return "Near baseline, left singles corner"
        case .nearRightSingles: return "Near baseline, right singles corner"
        case .farRightSingles: return "Far baseline, right singles corner"
        case .farLeftSingles: return "Far baseline, left singles corner"
        case .nearServiceLeft: return "Near service line, left end"
        case .nearServiceT: return "Near service line, centre T"
        case .nearServiceRight: return "Near service line, right end"
        case .farServiceLeft: return "Far service line, left end"
        case .farServiceT: return "Far service line, centre T"
        case .farServiceRight: return "Far service line, right end"
        case .netPostLeft: return "Left net post, where it meets the ground"
        case .netPostRight: return "Right net post, where it meets the ground"
        }
    }

    var shortName: String {
        switch self {
        case .nearLeftDoubles: return "NL"
        case .nearRightDoubles: return "NR"
        case .farRightDoubles: return "FR"
        case .farLeftDoubles: return "FL"
        case .nearServiceT: return "nT"
        case .farServiceT: return "fT"
        case .netPostLeft: return "PL"
        case .netPostRight: return "PR"
        default: return "•"
        }
    }

    /// Court lines as world segments, for drawing the court over the video and in charts.
    static let lines: [(Vec2, Vec2)] = {
        let L = Court.halfLength, D = Court.halfWidthDoubles, S = Court.halfWidthSingles, V = Court.serviceLineY
        return [
            (Vec2(-D, -L), Vec2(D, -L)), (Vec2(-D, L), Vec2(D, L)),
            (Vec2(-D, -L), Vec2(-D, L)), (Vec2(D, -L), Vec2(D, L)),
            (Vec2(-S, -L), Vec2(-S, L)), (Vec2(S, -L), Vec2(S, L)),
            (Vec2(-S, -V), Vec2(S, -V)), (Vec2(-S, V), Vec2(S, V)),
            (Vec2(0, -V), Vec2(0, V)), (Vec2(-D - 0.9, 0), Vec2(D + 0.9, 0)),
        ]
    }()
}
