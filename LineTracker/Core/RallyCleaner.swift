import Foundation

/// Removes shots nobody hit. A hit and a bounce are both sudden turns in the ball's path, so noise can make one
/// look like the other, or split one into two. This looks for places that break the rules of a rally (one player
/// hitting twice in a row, two hits with no time for the ball to travel), tries the other readings of the
/// events there, and keeps the one that breaks fewest rules and fits the ball's path best.
struct RallyCleaner {
    /// Values are for real tennis, not tuned to one video.
    struct Limits {
        /// The same player cannot hit twice this close together: the ball has to cross the net and come back.
        /// Further apart, the other player's hit was more likely missed, so both are kept.
        var sameHitterS = 0.9
        /// Even two volleyers need this long between hits.
        var anyHitS = 0.3
        /// The fastest serve on record is about 164 mph.
        var maxMph = 180.0
        /// A fit this many times worse than the rally's typical fit starts to count against a reading.
        var looseFit = 1.5
        /// How far a badly fitting hit may be moved in time. The ball is often hidden around contact.
        var retimeS = 0.10
        /// A hit this soon after a bounce, with no landing of its own, is the bounce seen twice.
        var afterBounceS = 0.10
    }

    var limits = Limits()
    var fps: Double
    var imageWidth: Double
    /// Fits shots to a list of events.
    var build: ([BallEvent]) -> [Shot]
    /// The tracked ball at a frame, if it was seen.
    var ball: (Int) -> Vec2?

    private struct Reading {
        var events: [BallEvent]
        var shots: [Shot]
        var cost: Double
        /// Frames of hits that break a rule.
        var suspects: [Int]
    }

    func clean(_ events: [BallEvent]) -> (events: [BallEvent], shots: [Shot]) {
        let shots = build(events)
        let rms = shots.map(\.fitErrorPx).sorted()
        let typical = max(rms.isEmpty ? 0 : rms[rms.count / 2], imageWidth / 3840)
        var best = judge(events, shots, typical)
        // Each round settles at least one event, so this ends; the limit only guards against surprises.
        for _ in 0..<max(events.count, 1) {
            var better: Reading?
            for option in alternatives(best) {
                let r = judge(option, build(option), typical)
                if r.cost < (better?.cost ?? best.cost - 0.5) { better = r }
            }
            guard let b = better else { break }
            best = b
        }
        return (best.events, best.shots.filter { $0.speedMph <= limits.maxMph })
    }

    /// Other readings of the events around each suspect hit: it was not there, it was a bounce, it came a little
    /// earlier or later, or a bounce next to it was not there.
    private func alternatives(_ r: Reading) -> [[BallEvent]] {
        var out: [[BallEvent]] = []
        for frame in r.suspects {
            guard let k = r.events.firstIndex(where: { $0.frame == frame && $0.kind == .hit }) else { continue }
            var e = r.events
            e.remove(at: k)
            out.append(e)
            e = r.events
            e[k].kind = .bounce
            out.append(e)
            for part in [-1, -0.6, -0.3, 0.3, 0.6, 1] {
                let f = frame + Int((part * limits.retimeS * fps).rounded())
                guard f != frame, k == 0 || r.events[k - 1].frame < f, k + 1 == r.events.count || f < r.events[k + 1].frame,
                      let uv = ball(f) else { continue }
                e = r.events
                e[k].frame = f
                e[k].uv = uv
                out.append(e)
            }
            for n in [k - 1, k + 1] where r.events.indices.contains(n) && r.events[n].kind == .bounce {
                e = r.events
                e.remove(at: n)
                out.append(e)
            }
        }
        return out
    }

    private func judge(_ events: [BallEvent], _ shots: [Shot], _ typical: Double) -> Reading {
        let broken = 6.0
        var cost = 0.0
        var suspects = Set<Int>()
        func blame(_ frames: Int..., cost c: Double) { cost += c; suspects.formUnion(frames) }

        for s in shots {
            if !(s.speedMph <= limits.maxMph) { blame(s.hitFrame, cost: broken) }
            // a poor fit usually means the shot was cut at the wrong place
            let loose = min(s.fitErrorPx / typical - limits.looseFit, 3)
            if loose > 0 { blame(s.hitFrame, cost: loose) }
            if let b = s.bounce, (b.y < 0) == (s.start.y < 0) { blame(s.hitFrame, cost: broken / 2) }
        }
        for (a, b) in zip(shots.dropLast(), shots.dropFirst()) {
            let gap = Double(b.hitFrame - a.hitFrame) / fps
            if gap < limits.anyHitS || (a.hitter == b.hitter && gap < limits.sameHitterS) {
                blame(a.hitFrame, b.hitFrame, cost: broken)
            } else if a.hitter == b.hitter {
                cost += broken / 2      // a hit is missing between them; no reason to doubt these two
            }
        }
        for s in shots where s.bounce == nil {
            if let b = events.last(where: { $0.frame < s.hitFrame }), b.kind == .bounce,
               Double(s.hitFrame - b.frame) < limits.afterBounceS * fps { blame(s.hitFrame, cost: broken / 2) }
        }
        // a hit that gave no shot at all, with another event right after it
        let fitted = Set(shots.map(\.hitFrame))
        for (k, e) in events.enumerated().dropLast() where e.kind == .hit && !fitted.contains(e.frame) {
            blame(e.frame, events[k + 1].frame, cost: broken)
        }
        // Every bounce comes from a hit. Without this, deleting a real hit would look like tidying up.
        let landed = Set(shots.compactMap(\.bounceFrame))
        cost += broken * Double(events.filter { $0.kind == .bounce && !landed.contains($0.frame) }.count)
        return Reading(events: events, shots: shots, cost: cost, suspects: suspects.sorted())
    }
}
