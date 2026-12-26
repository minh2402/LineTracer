import Foundation

/// Which moments to put in a highlight clip.
enum HighlightKind: String, CaseIterable, Identifiable {
    case serves, shots, rallies
    var id: String { rawValue }
    var label: String {
        switch self {
        case .serves: return "Fastest serves"
        case .shots: return "Fastest shots"
        case .rallies: return "Longest rallies"
        }
    }
}

/// One moment to cut out of the match video. Times are seconds into the file.
struct Highlight: Identifiable, Equatable {
    var id: String
    var caption: String
    var start: Double
    var end: Double
    var duration: Double { end - start }
}

extension MatchAnalysis {
    /// Seconds of file per real second: 1 normally, 4 for a 120 fps slow-motion file that plays at 30.
    var fileSecondsPerSecond: Double {
        let timed = shots.filter { $0.videoTime != nil }
        guard let a = timed.first, let b = timed.last else { return 1 }
        let r = b.hitTime - a.hitTime > 0.5 ? (b.seekTime - a.seekTime) / (b.hitTime - a.hitTime)
            : (a.hitTime > 0.1 ? a.seekTime / a.hitTime : 1)
        return r.isFinite && r > 0 ? r : 1
    }

    /// The best moments first. Speeds the app is unsure of and shots that landed out are left out of the "fastest" lists.
    func highlights(_ kind: HighlightKind, by end: CourtEnd? = nil, limit: Int = 5, speed: (Double) -> String) -> [Highlight] {
        let scale = fileSecondsPerSecond
        func finish(_ s: Shot) -> Double {
            let flight = s.bounceFrame.map { Double($0 - s.hitFrame) / fps } ?? 0.8
            return s.seekTime + (flight + 0.8) * scale
        }
        switch kind {
        case .serves, .shots:
            return shots
                .filter { $0.isServe == (kind == .serves) && $0.confidence != .low && isIn($0) != false && (end == nil || $0.hitter == end!) }
                .sorted { $0.speedMph > $1.speedMph }
                .prefix(limit)
                .map { s in
                    Highlight(id: s.id.uuidString, caption: "\(speed(s.speedMph)) \(s.isServe ? "serve" : s.type.label.lowercased())",
                              start: max(0, s.seekTime - scale), end: finish(s))
                }
        case .rallies:
            var rallies: [[Shot]] = Dictionary(grouping: shots, by: \.rally).values.map { r in r.sorted { $0.hitFrame < $1.hitFrame } }
            rallies.removeAll { r in r.count < 2 || (end != nil && !r.contains { $0.hitter == end! }) }
            // longest first, earliest first among equals
            rallies.sort { a, b in a.count != b.count ? a.count > b.count : a[0].hitFrame < b[0].hitFrame }
            return rallies.prefix(limit).map { r in
                Highlight(id: "rally-\(r[0].rally)", caption: "\(r.count)-shot rally", start: max(0, r[0].seekTime - scale), end: finish(r[r.count - 1]))
            }
        }
    }
}
