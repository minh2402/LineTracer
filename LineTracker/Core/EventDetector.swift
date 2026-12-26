import Foundation

enum EventKind: String, Codable { case hit, bounce }

struct BallEvent: Codable, Equatable {
    var frame: Int
    var kind: EventKind
    var uv: Vec2                 // image position at the event
    var score: Double            // how clear the kink is (noise units)
    var vBefore: Vec2            // image velocity just before, px/s
    var vAfter: Vec2             // image velocity just after, px/s
    var bounceResidual: Double   // 0 = looks exactly like a bounce
}

/// Tunable values for finding hits and bounces. Mirrors EventConfig and the bounce constants in the reference.
struct EventConfig: Codable, Equatable {
    var windowS = 0.12              // points used on each side of a candidate event
    var minSidePoints = 3
    var maxSideGapS = 0.10          // an event may sit inside a detection gap this long
    var chi2Threshold = 30.0        // how much better a kink fits than a smooth curve, in noise units
    var minTurn = 0.35              // velocity change relative to speed
    var suppressS = 0.10            // keep only the strongest event inside this span
    var doubleBounceS = 0.8         // two bounces on one side closer than this can't both be bounces
    var hiddenHitFactor = 0.15      // a hidden hit between bounces on both sides may be this much weaker
    var bounceKeepHorizontal = 0.75 // typical share of horizontal speed kept through a bounce
    var bounceKeepVertical = 0.72   // typical share of vertical speed kept through a bounce
    var bounceMaxResidual = 0.25
    var bounceMaxResidualFalling = 0.35
}

enum EventDetector {
    private struct Hinge {
        var gain: Double
        var rh: Double
        var dof: Int
        var vl: Vec2
        var vr: Vec2
        var uv: Vec2
    }

    private static let noBoundLow = -1
    private static let noBoundHigh = Int.max / 4

    /// RSS of a plain quadratic vs a "hinge" (velocity and acceleration may jump at t = 0,
    /// position stays continuous). Returns hinge coefficients [c0, c1, c2, d1, d2] for u and v.
    private static func hingeRSS(_ ts: [Double], _ us: [Double], _ vs: [Double]) -> (rq: Double, rh: Double, cu: [Double], cv: [Double])? {
        let rowsQ = ts.map { [1, $0, $0 * $0] }
        let rowsH = ts.map { t -> [Double] in let tp = max(t, 0); return [1, t, t * t, tp, tp * tp] }
        var rq = 0.0, rh = 0.0
        var coefs: [[Double]] = []
        for ys in [us, vs] {
            guard let cq = LinAlg.leastSquares(rowsQ, ys, ridge: 1e-9),
                  let ch = LinAlg.leastSquares(rowsH, ys, ridge: 1e-9) else { return nil }
            for (row, y) in zip(rowsQ, ys) {
                let e = y - (row[0] * cq[0] + row[1] * cq[1] + row[2] * cq[2])
                rq += e * e
            }
            for (row, y) in zip(rowsH, ys) {
                var p = 0.0
                for k in 0..<5 { p += row[k] * ch[k] }
                rh += (y - p) * (y - p)
            }
            coefs.append(ch)
        }
        return (rq, rh, coefs[0], coefs[1])
    }

    private static func lowerBound(_ a: [Int], _ x: Int) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if a[m] < x { lo = m + 1 } else { hi = m } }
        return lo
    }

    private static func upperBound(_ a: [Int], _ x: Int) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if a[m] <= x { lo = m + 1 } else { hi = m } }
        return lo
    }

    private static func window(_ idx: [Int], from a: Int, to b: Int, lo: Int, hi: Int) -> [Int] {
        let s = lowerBound(idx, a), e = upperBound(idx, b)
        if s >= e { return [] }
        return idx[s..<e].filter { ($0 > lo || lo < 0) && ($0 < hi || hi >= noBoundHigh) }
    }

    private static func stats(_ pts: [Vec2?], _ idx: [Int], _ i: Int, _ fps: Double, _ W: Int,
                              _ lo: Int, _ hi: Int, _ cfg: EventConfig) -> Hinge? {
        let win = window(idx, from: max(i - W, lo), to: min(i + W, hi), lo: lo, hi: hi)
        let left = win.filter { $0 < i }, right = win.filter { $0 > i }
        let here = pts[i] != nil ? 1 : 0
        if left.count + here < cfg.minSidePoints || right.count + here < cfg.minSidePoints { return nil }
        guard let lmax = left.last, let rmin = right.first else { return nil }
        let gapLimit = cfg.maxSideGapS * fps + 1
        if Double(i - lmax) > gapLimit || Double(rmin - i) > gapLimit { return nil }
        let ts = win.map { Double($0 - i) / fps }
        guard let r = hingeRSS(ts, win.map { pts[$0]!.x }, win.map { pts[$0]!.y }) else { return nil }
        let vl = Vec2(r.cu[1], r.cv[1])
        let vr = vl + Vec2(r.cu[3], r.cv[3])
        return Hinge(gain: r.rq - r.rh, rh: r.rh, dof: max(win.count * 2 - 10, 1), vl: vl, vr: vr, uv: Vec2(r.cu[0], r.cv[0]))
    }

    /// Slide the kink across one fixed set of points and keep the best-fitting place.
    private static func localise(_ pts: [Vec2?], _ idx: [Int], _ i: Int, _ fps: Double, _ W: Int,
                                 _ lo: Int, _ hi: Int, _ cfg: EventConfig) -> Int {
        let win = window(idx, from: max(i - W, lo + 1), to: min(i + W, hi - 1), lo: noBoundLow, hi: noBoundHigh)
        if win.count < 2 * cfg.minSidePoints { return i }
        var best = i
        var bestRSS = Double.infinity
        let half = max(2, W / 2)
        for k in (i - half)...(i + half) {
            guard k >= 0 && k < pts.count else { continue }
            let nl = win.filter { $0 < k }.count + (pts[k] != nil ? 1 : 0)
            let nr = win.filter { $0 > k }.count
            if nl < cfg.minSidePoints || nr < cfg.minSidePoints { continue }
            guard let r = hingeRSS(win.map { Double($0 - k) / fps }, win.map { pts[$0]!.x }, win.map { pts[$0]!.y }) else { continue }
            if r.rh < bestRSS { bestRSS = r.rh; best = k }
        }
        return best
    }

    /// How well the image velocities fit a bounce at the ground point under uv:
    /// one world velocity v before, and (kh vx, kh vy, -kv vz) after.
    static func bounceConsistency(uv: Vec2, vl: Vec2, vr: Vec2, camera: CameraModel, cfg: EventConfig) -> (residual: Double, vz: Double, ground: Vec3)? {
        guard let G = camera.rayHitsPlane(uv, z: 0) else { return nil }
        let J = camera.jacobian(at: Vec3(G.x, G.y, 0))
        let d = [cfg.bounceKeepHorizontal, cfg.bounceKeepHorizontal, -cfg.bounceKeepVertical]
        let rows: [[Double]] = [J[0], J[1], (0..<3).map { J[0][$0] * d[$0] }, (0..<3).map { J[1][$0] * d[$0] }]
        let rhs = [vl.x, vl.y, vr.x, vr.y]
        guard let v = LinAlg.leastSquares(rows, rhs, ridge: 1e-9) else { return nil }
        var e2 = 0.0
        for (row, y) in zip(rows, rhs) {
            let p = row[0] * v[0] + row[1] * v[1] + row[2] * v[2]
            e2 += (p - y) * (p - y)
        }
        let res = e2.squareRoot() / (vl.length + vr.length + 1e-6)
        return (res, v[2], G)
    }

    static func classify(uv: Vec2, vl: Vec2, vr: Vec2, camera: CameraModel, cfg: EventConfig) -> (EventKind, Double) {
        guard let bc = bounceConsistency(uv: uv, vl: vl, vr: vr, camera: camera, cfg: cfg) else { return (.hit, 9) }
        let inCourt = abs(bc.ground.x) <= Court.halfWidthDoubles + 1.5 && abs(bc.ground.y) <= Court.halfLength + 2.0
        if inCourt && (bc.residual <= cfg.bounceMaxResidual || (bc.residual <= cfg.bounceMaxResidualFalling && bc.vz < 0)) {
            return (.bounce, bc.residual)
        }
        return (.hit, bc.residual)
    }

    static func courtSide(_ uv: Vec2, camera: CameraModel) -> Int? {
        guard let G = camera.rayHitsPlane(uv, z: 0) else { return nil }
        return G.y >= 0 ? 1 : -1
    }

    /// Find hits and bounces as kinks in the image path, strongest first. Each new event limits the
    /// windows of its neighbours, so a bounce and the return just after it are both found.
    static func detect(points pts: [Vec2?], fps: Double, camera: CameraModel, config cfg: EventConfig = EventConfig()) -> [BallEvent] {
        let W = max(4, Int((cfg.windowS * fps).rounded()))
        let idx = pts.indices.filter { pts[$0] != nil }
        if idx.count < 2 * cfg.minSidePoints { return [] }
        var candSet = Set(idx)
        let maxGap = Int(cfg.maxSideGapS * fps)
        for (a, b) in zip(idx.dropLast(), idx.dropFirst()) where b - a > 1 && b - a <= maxGap {
            for k in (a + 1)..<b { candSet.insert(k) }
        }
        let cands = candSet.sorted()
        let sup = max(2, Int((cfg.suppressS * fps).rounded()))
        var found: [Int] = []

        func bounds(_ i: Int) -> (Int, Int) {
            let lo = found.filter { $0 < i }.max() ?? noBoundLow
            let hi = found.filter { $0 > i }.min() ?? noBoundHigh
            return (lo, hi)
        }

        var st: [Int: Hinge] = [:]
        for i in cands { if let h = stats(pts, idx, i, fps, W, noBoundLow, noBoundHigh, cfg) { st[i] = h } }
        let rs = st.values.map { $0.rh / Double($0.dof) }
        if rs.isEmpty { return [] }
        let sig2 = max(LinAlg.median(rs), 0.25)

        func score(_ h: Hinge?) -> Double {
            guard let h = h else { return -1 }
            let turn = (h.vr - h.vl).length / (0.5 * (h.vl.length + h.vr.length) + 1e-6)
            if turn < cfg.minTurn { return -1 }
            return h.gain / sig2
        }

        var sc: [Int: Double] = [:]
        for i in cands { sc[i] = score(st[i]) }

        while true {
            var best: Int?
            var bestScore = -Double.infinity
            for i in cands {
                let s = sc[i] ?? -1
                if s <= bestScore { continue }
                if found.contains(where: { abs(i - $0) <= sup }) { continue }
                best = i; bestScore = s
            }
            guard let picked = best, bestScore >= cfg.chi2Threshold else { break }
            let (lo0, hi0) = bounds(picked)
            let b = localise(pts, idx, picked, fps, W, lo0, hi0, cfg)
            if found.contains(where: { abs(b - $0) <= 1 }) { sc[b] = -1; sc[picked] = -1; continue }
            found.append(b)
            let (lo1, hi1) = bounds(b)
            if let h = stats(pts, idx, b, fps, W, lo1, hi1, cfg) { st[b] = h } else { st[b] = nil }
            if st[b] == nil { found.removeAll { $0 == b }; sc[b] = -1; sc[picked] = -1; continue }
            for i in cands where abs(i - b) <= W + sup && i != b {
                let (lo, hi) = bounds(i)
                st[i] = stats(pts, idx, i, fps, W, lo, hi, cfg)
                sc[i] = score(st[i])
            }
            // a localised event that is not itself a candidate still needs a score entry
            if sc[b] == nil { sc[b] = bestScore }
        }

        var out: [BallEvent] = []
        for i in found.sorted() {
            guard let h = st[i] else { continue }
            let (kind, res) = classify(uv: h.uv, vl: h.vl, vr: h.vr, camera: camera, cfg: cfg)
            out.append(BallEvent(frame: i, kind: kind, uv: h.uv, score: sc[i] ?? 0, vBefore: h.vl, vAfter: h.vr, bounceResidual: res))
        }

        // two bounces on the same side close together: the worse-fitting one was a low hit
        if out.count >= 2 {
            for k in 0..<(out.count - 1) {
                let a = out[k], b = out[k + 1]
                if a.kind == .bounce && b.kind == .bounce && Double(b.frame - a.frame) < cfg.doubleBounceS * fps,
                   courtSide(a.uv, camera: camera) == courtSide(b.uv, camera: camera) {
                    if a.bounceResidual > b.bounceResidual { out[k].kind = .hit } else { out[k + 1].kind = .hit }
                }
            }
        }

        // bounces on both sides with nothing between: the hit was hidden (racquet, body, far court).
        // Put it at the strongest kink between them.
        var k = 0
        while k + 1 < out.count {
            let a = out[k], b = out[k + 1]
            if a.kind == .bounce && b.kind == .bounce,
               let sa = courtSide(a.uv, camera: camera), let sb = courtSide(b.uv, camera: camera), sa != sb {
                var bestHit: (Double, Int, Hinge)?
                for i in cands where i > a.frame + sup && i < b.frame - sup {
                    guard let h = stats(pts, idx, i, fps, W, a.frame, b.frame, cfg) else { continue }
                    let s = score(h)
                    if s > cfg.chi2Threshold * cfg.hiddenHitFactor && (bestHit == nil || s > bestHit!.0) { bestHit = (s, i, h) }
                }
                if let bh = bestHit {
                    out.insert(BallEvent(frame: bh.1, kind: .hit, uv: bh.2.uv, score: bh.0, vBefore: bh.2.vl,
                                         vAfter: bh.2.vr, bounceResidual: 9), at: k + 1)
                }
            }
            k += 1
        }
        return out
    }
}
