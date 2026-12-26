import Foundation

/// What the Progress screen can chart, one at a time.
enum ProgressMetric: String, CaseIterable, Identifiable {
    case averageServe, topServe, averageShot, landedIn
    var id: String { rawValue }
    var label: String {
        switch self {
        case .averageServe: return "Average serve"
        case .topServe: return "Top serve"
        case .averageShot: return "Average shot speed"
        case .landedIn: return "Shots landing in"
        }
    }
    var isSpeed: Bool { self != .landedIn }
}

struct ProgressPoint: Identifiable, Equatable {
    var id: UUID          // the match
    var date: Date
    var title: String
    var value: Double     // mph, or percent
    var count: Int        // how many shots it is based on
}

extension Array where Element == MatchAnalysis {
    /// One point per match where the user said which end they played, oldest first.
    /// Matches with no shots to measure are skipped rather than drawn as zero.
    func progress(_ metric: ProgressMetric) -> [ProgressPoint] {
        compactMap { m in
            guard let me = m.me else { return nil }
            let mine = m.shots.filter { $0.hitter == me }
            let value: Double, count: Int
            switch metric {
            case .averageServe, .topServe, .averageShot:
                let v = mine.filter { $0.isServe == (metric != .averageShot) && $0.confidence != .low }.map(\.speedMph)
                guard let top = v.max() else { return nil }
                value = metric == .topServe ? top : v.reduce(0, +) / Double(v.count)
                count = v.count
            case .landedIn:
                let calls = mine.compactMap { m.isIn($0) }
                guard !calls.isEmpty else { return nil }
                value = 100 * Double(calls.filter { $0 }.count) / Double(calls.count)
                count = calls.count
            }
            return ProgressPoint(id: m.id, date: m.createdAt, title: m.title, value: value, count: count)
        }
        .sorted { $0.date < $1.date }
    }
}
