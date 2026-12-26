import Foundation

enum CourtEnd: String, Codable {
    case near, far
    var label: String { self == .near ? "Near player" : "Far player" }
}

enum Confidence: String, Codable {
    case high, medium, low
    var label: String { rawValue.capitalized }
}

struct Shot: Codable, Identifiable, Equatable {
    var id = UUID()
    var index: Int                 // 1-based across the match
    var rally: Int                 // 1-based
    var hitFrame: Int
    var bounceFrame: Int?
    var hitTime: Double            // seconds into the video
    var type: ShotType
    var isServe: Bool
    var hitter: CourtEnd
    var speedMph: Double           // off the racquet
    var averageMph: Double         // hit to bounce
    var apexM: Double
    var netClearanceM: Double?
    var launchDeg: Double
    var liftCoefficient: Double    // + topspin, - slice
    var contactHeightM: Double
    var start: Vec2                // court metres
    var bounce: Vec2?
    var reboundDeg: Double?
    var fitErrorPx: Double
    var confidence: Confidence
    var path: [Vec3]               // fitted flight, for drawing
    /// Where the hit is in the video file. Differs from `hitTime` for slow-motion clips and dropped frames.
    var videoTime: Double? = nil
    /// The user picked the type by hand, so re-applying the rules must not change it.
    var typeIsManual: Bool? = nil

    /// Seconds into the video file, for seeking and for showing in lists.
    var seekTime: Double { videoTime ?? hitTime }

    var speedKmh: Double { speedMph / FlightModel.mpsToMph * FlightModel.mpsToKmh }

    /// Whether it landed in: the service boxes for a serve, otherwise inside these sidelines. Nil if no bounce was seen.
    func isIn(_ mode: CourtMode) -> Bool? {
        guard let b = bounce else { return nil }
        if isServe { return Court.isInServiceBoxes(b, margin: 0.05) }
        return mode == .singles ? Court.isInSingles(b, margin: 0.05) : Court.isInDoubles(b, margin: 0.05)
    }
}

struct TypeSummary: Identifiable {
    var type: ShotType
    var count: Int
    var averageMph: Double
    var topMph: Double
    var id: String { type.rawValue }
}

struct MatchAnalysis: Codable, Identifiable {
    var id = UUID()
    var createdAt = Date()
    var title: String
    var videoFileName: String          // copied into the app's Documents/Videos
    var fps: Double
    var frameCount: Int
    var durationS: Double
    var calibration: CourtCalibration
    var rules: ShotRules
    var events: [BallEvent]
    var shots: [Shot]
    var rallies: Int
    var detectorName: String
    /// Nil in matches saved before this setting existed; those were judged by the doubles lines.
    var mode: CourtMode? = nil
    /// The end the user played from, for the Progress screen. Nil = not said.
    var me: CourtEnd? = nil
    /// Shots the user marked as not real. Kept so they can be put back.
    var removedShots: [Shot]? = nil

    var courtMode: CourtMode { mode ?? .doubles }
    func isIn(_ s: Shot) -> Bool? { s.isIn(courtMode) }
    /// Counted from the shots, so removing every shot of a rally removes the rally.
    var rallyCount: Int { Set(shots.map(\.rally)).count }

    mutating func remove(shot id: UUID) {
        guard let i = shots.firstIndex(where: { $0.id == id }) else { return }
        removedShots = (removedShots ?? []) + [shots.remove(at: i)]
    }

    /// Puts removed shots back in time order: one, or all of them.
    mutating func restore(shot id: UUID? = nil) {
        let back = (removedShots ?? []).filter { id == nil || $0.id == id }
        removedShots?.removeAll { s in back.contains { $0.id == s.id } }
        if removedShots?.isEmpty == true { removedShots = nil }
        shots = (shots + back).sorted { $0.hitFrame < $1.hitFrame }
    }

    var serves: [Shot] { shots.filter { $0.isServe } }

    /// Classify every shot again with new rules, keeping types the user set by hand.
    mutating func reclassify(with newRules: ShotRules) {
        rules = newRules
        func again(_ s: Shot) -> Shot {
            var s = s
            if s.typeIsManual != true {
                s.type = newRules.classify(apexM: s.apexM, launchDeg: s.launchDeg, cl: s.liftCoefficient, netClearanceM: s.netClearanceM)
            }
            return s
        }
        shots = shots.map(again)
        removedShots = removedShots?.map(again)     // right if they are put back later
    }

    func summary(for end: CourtEnd? = nil) -> [TypeSummary] {
        let pool = shots.filter { end == nil || $0.hitter == end! }
        return ShotType.allCases.compactMap { t in
            let s = pool.filter { $0.type == t && !$0.isServe }
            guard !s.isEmpty else { return nil }
            let sp = s.map { $0.speedMph }
            return TypeSummary(type: t, count: s.count, averageMph: sp.reduce(0, +) / Double(sp.count), topMph: sp.max() ?? 0)
        }
    }

    var fastestServeMph: Double? { serves.map { $0.speedMph }.max() }
    var averageServeMph: Double? {
        let s = serves.map { $0.speedMph }
        return s.isEmpty ? nil : s.reduce(0, +) / Double(s.count)
    }
}
