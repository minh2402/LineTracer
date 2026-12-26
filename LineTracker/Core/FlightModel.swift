import Foundation

/// Ball flight with gravity, air drag and Magnus lift. Mirrors ball_accel / integrate in the reference.
enum FlightModel {
    static let g = 9.81
    static let airDensity = 1.20
    static let ballRadius = 0.0335
    static let ballMass = 0.0577
    static let dragCoefficient = 0.55
    static var area: Double { Double.pi * ballRadius * ballRadius }
    /// drag acceleration = kDrag * |v| * v
    static var kDrag: Double { 0.5 * airDensity * dragCoefficient * area / ballMass }
    /// lift acceleration = CL * kLift * |v|^2
    static var kLift: Double { 0.5 * airDensity * area / ballMass }
    static let mpsToMph = 2.236936
    static let mpsToKmh = 3.6

    /// cl > 0 is topspin (pushes the ball down), cl < 0 is backspin/slice (holds it up).
    static func acceleration(_ v: Vec3, cl: Double) -> Vec3 {
        let s = v.length
        var a = Vec3(0, 0, -g) - v * (kDrag * s)
        if s > 1e-6 {
            let d = v / s
            let up = Vec3(0, 0, 1) - d * d.z
            let nu = up.length
            if nu > 1e-9 { a = a - up * (cl * kLift * s * s / nu) }
        }
        return a
    }

    /// RK4 from t = 0. `times` must be sorted and >= 0. Returns positions and velocities at those times.
    static func integrate(p0: Vec3, v0: Vec3, cl: Double, times: [Double], dt: Double = 1.0 / 480) -> [(p: Vec3, v: Vec3)] {
        var p = p0, v = v0, t = 0.0
        var out: [(p: Vec3, v: Vec3)] = []
        out.reserveCapacity(times.count)
        for T in times {
            while t < T - 1e-12 {
                let h = min(dt, T - t)
                let k1v = acceleration(v, cl: cl), k1p = v
                let k2v = acceleration(v + k1v * (0.5 * h), cl: cl), k2p = v + k1v * (0.5 * h)
                let k3v = acceleration(v + k2v * (0.5 * h), cl: cl), k3p = v + k2v * (0.5 * h)
                let k4v = acceleration(v + k3v * h, cl: cl), k4p = v + k3v * h
                p = p + (k1p + k2p * 2 + k3p * 2 + k4p) * (h / 6)
                v = v + (k1v + k2v * 2 + k3v * 2 + k4v) * (h / 6)
                t += h
            }
            out.append((p, v))
        }
        return out
    }
}
