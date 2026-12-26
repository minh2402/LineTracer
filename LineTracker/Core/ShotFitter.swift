import Foundation

/// One image observation of the ball: time (s, relative to the hit or bounce) and pixel position.
struct Observation {
    var t: Double
    var uv: Vec2
}

struct ShotFit {
    var p0: Vec3          // ball position at the hit (m)
    var v0: Vec3          // ball velocity just after the hit (m/s)
    var cl: Double        // fitted lift coefficient: + topspin, - slice
    var rmsPx: Double     // how far the fitted flight sits from the tracked ball, in pixels
    var tBounce: Double   // time from hit to bounce (or to the last point if no bounce)
    var hasBounce: Bool
}

struct ReboundFit {
    var bounce: Vec3
    var v: Vec3
    var cl: Double
    var angleDeg: Double
}

/// Fits a physical flight (drag + Magnus) to the 2D track of one shot.
/// Mirrors fit_shot / fit_rebound / shot_features in the reference.
enum ShotFitter {
    static func fitShot(camera cam: CameraModel, obs: [Observation], tBounce: Double?, uvBounce: Vec2?,
                        hitHeightPrior: Double = 1.0, startPrior: Vec3? = nil, startSigma: Double = 0.3,
                        sigmaPx: Double = 2.0, iterations: Int = 25) -> ShotFit? {
        guard obs.count >= 5 else { return nil }
        var P0 = cam.rayHitsPlane(obs[0].uv, z: hitHeightPrior)
        if let sp = startPrior { P0 = sp }
        if P0 == nil { P0 = cam.rayHitsPlane(obs[0].uv, z: 0) }
        guard let start = P0 else { return nil }
        let t0 = obs[0].t
        let tb = tBounce ?? obs[obs.count - 1].t
        var B: Vec3?
        if let ub = uvBounce { B = cam.rayHitsPlane(ub, z: 0) }
        if B == nil { B = cam.rayHitsPlane(obs[obs.count - 1].uv, z: 0.3) }
        guard let end = B else { return nil }
        let dur = max(tb - t0, 1e-3)
        let vhx = (end.x - start.x) / dur * 1.12   // drag makes the start faster than the average
        let vhy = (end.y - start.y) / dur * 1.12
        let vz = tBounce != nil ? (-start.z + 0.5 * FlightModel.g * dur * dur) / dur : 0
        let pStart = Vec3(start.x - vhx * t0, start.y - vhy * t0, start.z - vz * t0)
        let params = [pStart.x, pStart.y, pStart.z, vhx, vhy, vz, 0]

        var times = obs.map { $0.t }
        if tBounce != nil { times.append(tb) }
        let allTimes = Array(Set(times)).sorted()
        var index: [Double: Int] = [:]
        for (k, t) in allTimes.enumerated() { index[t] = k }

        func residuals(_ p: [Double]) -> [Double] {
            let states = FlightModel.integrate(p0: Vec3(p[0], p[1], p[2]), v0: Vec3(p[3], p[4], p[5]), cl: p[6], times: allTimes)
            var r: [Double] = []
            r.reserveCapacity(obs.count * 2 + 6)
            for o in obs {
                let P = states[index[o.t]!].p
                let pr = cam.project(P)
                if pr.depth <= 0.1 { r.append(1e3); r.append(1e3); continue }
                r.append((pr.uv.x - o.uv.x) / sigmaPx)
                r.append((pr.uv.y - o.uv.y) / sigmaPx)
            }
            if tBounce != nil { r.append(states[index[tb]!].p.z / 0.03) }
            if let sp = startPrior {
                r.append((p[0] - sp.x) / startSigma)
                r.append((p[1] - sp.y) / startSigma)
                r.append((p[2] - sp.z) / startSigma)
            } else {
                r.append((p[2] - hitHeightPrior) / 1.2)   // weak prior on contact height
            }
            r.append(p[6] / 0.6)                            // weak prior: spin is not extreme
            return r
        }

        let steps = [1e-3, 1e-3, 1e-3, 1e-3, 1e-3, 1e-3, 1e-4]
        let p = LevenbergMarquardt.minimize(params, free: Array(0..<7), steps: steps, iterations: iterations, residuals: residuals)
        let r = residuals(p)
        var s2 = 0.0
        for k in 0..<(2 * obs.count) { s2 += (r[k] * sigmaPx) * (r[k] * sigmaPx) }
        let rms = (s2 / Double(2 * obs.count)).squareRoot()
        return ShotFit(p0: Vec3(p[0], p[1], p[2]), v0: Vec3(p[3], p[4], p[5]), cl: p[6], rmsPx: rms, tBounce: tb, hasBounce: tBounce != nil)
    }

    /// After the bounce the start is fixed on the ground at the bounce point; fit velocity and spin.
    static func fitRebound(camera cam: CameraModel, obs: [Observation], bounce: Vec2, sigmaPx: Double = 2.0, iterations: Int = 20) -> ReboundFit? {
        guard obs.count >= 4 else { return nil }
        let B = Vec3(bounce.x, bounce.y, 0)
        guard let P1 = cam.rayHitsPlane(obs[obs.count - 1].uv, z: 0.8) else { return nil }
        let T = max(obs[obs.count - 1].t, 1e-3)
        let guess = [(P1.x - B.x) / T, (P1.y - B.y) / T, (0.8 + 0.5 * FlightModel.g * T * T) / T, 0]
        let times = obs.map { $0.t }
        func residuals(_ p: [Double]) -> [Double] {
            let states = FlightModel.integrate(p0: B, v0: Vec3(p[0], p[1], p[2]), cl: p[3], times: times)
            var r: [Double] = []
            for (o, s) in zip(obs, states) {
                let pr = cam.project(s.p)
                if pr.depth <= 0.1 { r.append(1e3); r.append(1e3); continue }
                r.append((pr.uv.x - o.uv.x) / sigmaPx)
                r.append((pr.uv.y - o.uv.y) / sigmaPx)
            }
            r.append(p[3] / 0.5)
            return r
        }
        let p = LevenbergMarquardt.minimize(guess, free: [0, 1, 2, 3], steps: [1e-3, 1e-3, 1e-3, 1e-4], iterations: iterations, residuals: residuals)
        let v = Vec3(p[0], p[1], p[2])
        let angle = atan2(v.z, (v.x * v.x + v.y * v.y).squareRoot()) * 180 / .pi
        return ReboundFit(bounce: B, v: v, cl: p[3], angleDeg: angle)
    }

    struct Features {
        var speedMph: Double
        var averageMph: Double
        var apexM: Double
        var netClearanceM: Double?
        var launchDeg: Double
        var cl: Double
        var contactHeightM: Double
        var start: Vec2
        var bounce: Vec2
        var path: [Vec3]
    }

    static func features(_ fit: ShotFit) -> Features {
        let tb = fit.tBounce
        let n = max(10, Int(tb * 240))
        let ts = (0...n).map { tb * Double($0) / Double(n) }
        let ps = FlightModel.integrate(p0: fit.p0, v0: fit.v0, cl: fit.cl, times: ts).map { $0.p }
        let apex = ps.map { $0.z }.max() ?? fit.p0.z
        var clearance: Double?
        var path = 0.0
        for (a, b) in zip(ps.dropLast(), ps.dropFirst()) {
            path += (b - a).length
            if clearance == nil, a.y != b.y, (a.y <= 0 && b.y > 0) || (a.y >= 0 && b.y < 0) {
                let s = a.y / (a.y - b.y)
                let x = a.x + s * (b.x - a.x)
                let z = a.z + s * (b.z - a.z)
                clearance = z - Court.netHeight(atX: x)
            }
        }
        let vh = (fit.v0.x * fit.v0.x + fit.v0.y * fit.v0.y).squareRoot()
        let last = ps[ps.count - 1]
        let stride = max(1, ps.count / 40)
        var sampled = Swift.stride(from: 0, to: ps.count, by: stride).map { ps[$0] }
        if sampled.last != last { sampled.append(last) }
        return Features(speedMph: fit.v0.length * FlightModel.mpsToMph,
                        averageMph: path / max(tb, 1e-3) * FlightModel.mpsToMph,
                        apexM: apex,
                        netClearanceM: clearance,
                        launchDeg: atan2(fit.v0.z, vh) * 180 / .pi,
                        cl: fit.cl,
                        contactHeightM: fit.p0.z,
                        start: Vec2(fit.p0.x, fit.p0.y),
                        bounce: Vec2(last.x, last.y),
                        path: sampled)
    }
}
