import Foundation

/// Tunable values for following the ball from frame to frame. Pixel values scale with the video width.
struct TrackerConfig {
    var fps: Double
    var gatePx: Double          // how far from the prediction a detection may be
    var maxMissed: Int          // frames the tracker coasts before giving up
    var maxInitStepPx: Double   // largest per-frame move when starting a track
    var outlierPx: Double       // point removed if both one-sided fits miss it by more than this
    var tripletTolPx: Double    // tolerance for a three-frame run to start a track

    init(fps: Double, width: Double) {
        let s = width / 1920
        self.fps = fps
        gatePx = (60 * (60 / fps) + 25) * s
        maxMissed = max(3, Int((0.12 * fps).rounded()))
        maxInitStepPx = (120 * (60 / fps) + 20) * s
        outlierPx = (6 + 240 / fps) * s
        tripletTolPx = (8 + 300 / fps) * s
    }
}

/// Turns per-frame ball candidates into one ball path. Mirrors track/remove_outliers in the reference.
enum BallTracker {
    /// A candidate at frame i that starts three roughly evenly spaced detections. Random false
    /// detections almost never line up like this.
    private static func triplet(_ det: [[Vec2]], _ i: Int, _ cfg: TrackerConfig) -> (Vec2, Vec2)? {
        var best: (err: Double, c: Vec2, v: Vec2)?
        let n = det.count
        for c in det[i] {
            for a in 1...2 where i + a < n {
                for p in det[i + a] {
                    let d1 = p - c
                    let step = d1.length / Double(a)
                    if step < 0.5 || step > cfg.maxInitStepPx { continue }
                    let v = d1 / Double(a)
                    for b in 1...2 where i + a + b < n {
                        let pred = p + v * Double(b)
                        for q in det[i + a + b] {
                            let err = q.distance(to: pred)
                            if err <= cfg.tripletTolPx * Double(b), best == nil || err < best!.err {
                                best = (err, c, v)
                            }
                        }
                    }
                }
            }
        }
        if let b = best { return (b.c, b.v) }
        return nil
    }

    /// detections: per frame, the candidate ball centres in pixels. Returns one point (or nil) per frame.
    static func track(_ detections: [[Vec2]], config cfg: TrackerConfig) -> [Vec2?] {
        var out = [Vec2?](repeating: nil, count: detections.count)
        var pos: Vec2?
        var vel = Vec2(0, 0)
        var missed = 0
        for (i, cands) in detections.enumerated() {
            if let p = pos {
                let pred = p + vel * Double(missed + 1)
                var best: Vec2?
                var bd = Double.infinity
                for c in cands {
                    let d = c.distance(to: pred)
                    if d < bd { bd = d; best = c }
                }
                let gate = cfg.gatePx * (1 + 0.5 * Double(missed))
                if let b = best, bd <= gate {
                    let newV = (b - p) / Double(missed + 1)
                    vel = bd < gate * 0.5 ? (vel * 0.5 + newV * 0.5) : newV
                    pos = b
                    missed = 0
                    out[i] = b
                    continue
                }
                missed += 1
                if missed > cfg.maxMissed { pos = nil }
            }
            if !cands.isEmpty, let start = triplet(detections, i, cfg) {
                let c = start.0
                pos = c
                vel = start.1
                missed = 0
                out[i] = c
            }
        }
        return out
    }

    /// Drop isolated points that disagree with local quadratic fits on BOTH sides (keeps real kinks).
    static func removeOutliers(_ points: [Vec2?], fps: Double, thresholdPx: Double) -> [Vec2?] {
        let n = points.count
        let W = max(3, Int((0.06 * fps).rounded()))
        var out = points
        for i in 0..<n {
            guard let pi = points[i] else { continue }
            var left: [Int] = [], right: [Int] = []
            for j in max(0, i - W)...min(n - 1, i + W) where j != i && points[j] != nil {
                if j < i { left.append(j) } else { right.append(j) }
            }
            if left.count < 2 || right.count < 2 { continue }
            var sideErr: [Double] = []
            for sideIn in [left, right] {
                let side = sideIn.count < 3 ? left + right : sideIn
                let ts = side.map { Double($0 - i) }
                let deg = side.count >= 3 ? 2 : 1
                var e = 0.0
                for k in 0..<2 {
                    let ys = side.map { k == 0 ? points[$0]!.x : points[$0]!.y }
                    guard let c = LinAlg.polyFit(ts, ys, degree: deg) else { e = 0; break }
                    let target = k == 0 ? pi.x : pi.y
                    e = max(e, abs(LinAlg.polyEval(c, 0) - target))
                }
                sideErr.append(e)
            }
            if min(sideErr[0], sideErr[1]) > thresholdPx { out[i] = nil }
        }
        return out
    }
}
