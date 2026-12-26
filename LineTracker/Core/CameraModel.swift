import Foundation

/// Pinhole camera with square pixels and the principal point at the image centre.
/// Pixel coordinates: origin top-left, u to the right, v down (same as the video frame).
struct CameraModel: Codable, Equatable {
    var focal: Double
    var cx: Double
    var cy: Double
    var R: Mat3      // world -> camera
    var t: Vec3

    var centre: Vec3 { -(R.transposed * t) }

    /// Image point and depth along the camera axis (depth <= 0 means behind the camera).
    func project(_ X: Vec3) -> (uv: Vec2, depth: Double) {
        let c = R * X + t
        if abs(c.z) < 1e-9 { return (Vec2(.infinity, .infinity), 0) }
        return (Vec2(focal * c.x / c.z + cx, focal * c.y / c.z + cy), c.z)
    }

    /// Where the pixel's viewing ray meets the horizontal plane at height z.
    func rayHitsPlane(_ uv: Vec2, z: Double) -> Vec3? {
        let dCam = Vec3((uv.x - cx) / focal, (uv.y - cy) / focal, 1)
        let d = R.transposed * dCam
        let C = centre
        if abs(d.z) < 1e-9 { return nil }
        let s = (z - C.z) / d.z
        if s <= 0 { return nil }
        return C + d * s
    }

    /// d(u,v)/d(x,y,z) at a world point, by finite differences.
    func jacobian(at X: Vec3) -> [[Double]] {
        let base = project(X).uv
        var J = [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
        for k in 0..<3 {
            var d = Vec3.zero
            d[k] = 1e-3
            let q = project(X + d).uv
            J[0][k] = (q.x - base.x) / 1e-3
            J[1][k] = (q.y - base.y) / 1e-3
        }
        return J
    }

    /// Horizontal field of view in degrees for an image of this width.
    func horizontalFOV(width: Double) -> Double { 2 * atan((width / 2) / focal) * 180 / .pi }
}

/// Court calibration from tapped keypoints: homography -> focal length -> pose -> LM refinement.
struct CourtCalibration: Codable, Equatable {
    var imageWidth: Double
    var imageHeight: Double
    var taps: [String: Vec2]        // keypoint rawValue -> pixel
    var camera: CameraModel
    var homography: Mat3            // court plane (x, y, 1) -> image
    var rmsErrorPx: Double
    var mirrored: Bool              // the taps described the court left-right swapped

    /// Court ground point under a pixel (z = 0).
    func groundPoint(_ uv: Vec2) -> Vec2? {
        guard let p = camera.rayHitsPlane(uv, z: 0) else { return nil }
        return Vec2(p.x, p.y)
    }

    func imagePoint(court p: Vec2, height z: Double = 0) -> Vec2? {
        let r = camera.project(Vec3(p.x, p.y, z))
        return r.depth > 0 ? r.uv : nil
    }

    enum CalibrationError: Error, LocalizedError {
        case notEnoughPoints, degenerate
        var errorDescription: String? {
            switch self {
            case .notEnoughPoints: return "Tap at least the four outer corners of the court."
            case .degenerate: return "Those points don't describe a court. Check the corners are in the right order."
            }
        }
    }

    /// - Parameters:
    ///   - knownHorizontalFOV: degrees, when the recording camera reported it (in-app recordings). Nil = estimate.
    static func calibrate(taps: [CourtKeypoint: Vec2], width: Double, height: Double,
                          knownHorizontalFOV: Double? = nil) throws -> CourtCalibration {
        guard taps.count >= 4 else { throw CalibrationError.notEnoughPoints }
        let keys = taps.keys.sorted { $0.rawValue < $1.rawValue }
        var world = keys.map { $0.world }
        let image = keys.map { taps[$0]! }
        let cx = width / 2, cy = height / 2
        let fKnown = knownHorizontalFOV.map { (width / 2) / tan($0 * .pi / 360) }

        var mirrored = false
        var cam: CameraModel?
        var H = Mat3.identity
        for _ in 0..<2 {
            guard let h = Homography.fit(world: world, image: image) else { throw CalibrationError.degenerate }
            H = h
            let f = fKnown ?? Homography.focalLength(H, cx: cx, cy: cy, width: width) ?? (width / 2) / tan(70 * .pi / 360)
            guard let pose = Homography.pose(H, focal: f, cx: cx, cy: cy) else { throw CalibrationError.degenerate }
            let c = CameraModel(focal: f, cx: cx, cy: cy, R: pose.R, t: pose.t)
            if c.centre.z > 0 { cam = c; break }
            // a left-right mirror image of the court: flip x and try again
            world = world.map { Vec2(-$0.x, $0.y) }
            mirrored.toggle()
        }
        guard let start = cam else { throw CalibrationError.degenerate }
        let refined = refine(start, world: world, image: image, fixFocal: fKnown != nil)
        var sum = 0.0
        for (w, uv) in zip(world, image) {
            sum += pow(refined.project(Vec3(w.x, w.y, 0)).uv.distance(to: uv), 2)
        }
        let rms = (sum / Double(world.count)).squareRoot()
        var tapDict: [String: Vec2] = [:]
        for (k, v) in taps { tapDict[k.rawValue] = v }
        return CourtCalibration(imageWidth: width, imageHeight: height, taps: tapDict, camera: refined,
                                homography: H, rmsErrorPx: rms, mirrored: mirrored)
    }

    static func refine(_ cam: CameraModel, world: [Vec2], image: [Vec2], fixFocal: Bool, iterations: Int = 30) -> CameraModel {
        let w0 = LinAlg.rotationVector(from: cam.R)
        let p0 = [cam.focal, w0.x, w0.y, w0.z, cam.t.x, cam.t.y, cam.t.z]
        let f0 = cam.focal
        func make(_ p: [Double]) -> CameraModel {
            CameraModel(focal: p[0], cx: cam.cx, cy: cam.cy, R: LinAlg.rotation(from: Vec3(p[1], p[2], p[3])), t: Vec3(p[4], p[5], p[6]))
        }
        let free = fixFocal ? Array(1..<7) : Array(0..<7)
        let steps = [max(f0 * 1e-4, 1e-3), 1e-5, 1e-5, 1e-5, 1e-4, 1e-4, 1e-4]
        let p = LevenbergMarquardt.minimize(p0, free: free, steps: steps, iterations: iterations) { p in
            let c = make(p)
            var r: [Double] = []
            r.reserveCapacity(world.count * 2 + 1)
            for (w, uv) in zip(world, image) {
                let q = c.project(Vec3(w.x, w.y, 0)).uv
                r.append(q.x - uv.x); r.append(q.y - uv.y)
            }
            r.append((p[0] - f0) / max(f0, 1) * 2)   // weak prior keeps f sane with 4 points
            return r
        }
        return make(p)
    }
}

enum Homography {
    private static func normaliser(_ pts: [Vec2]) -> Mat3 {
        let n = Double(pts.count)
        let c = pts.reduce(Vec2(0, 0), +) / n
        let d = pts.reduce(0.0) { $0 + $1.distance(to: c) } / n
        let s = 2.0.squareRoot() / max(d, 1e-9)
        return Mat3([s, 0, -s * c.x, 0, s, -s * c.y, 0, 0, 1])
    }

    private static func apply(_ M: Mat3, _ p: Vec2) -> Vec2 {
        let q = M * Vec3(p.x, p.y, 1)
        return Vec2(q.x / q.z, q.y / q.z)
    }

    /// Normalised DLT with h33 = 1; least squares for more than four points. world -> image.
    static func fit(world: [Vec2], image: [Vec2]) -> Mat3? {
        guard world.count >= 4, world.count == image.count else { return nil }
        let Tw = normaliser(world), Ti = normaliser(image)
        var rows: [[Double]] = []
        var rhs: [Double] = []
        for (W, I) in zip(world, image) {
            let p = apply(Tw, W), q = apply(Ti, I)
            rows.append([p.x, p.y, 1, 0, 0, 0, -q.x * p.x, -q.x * p.y]); rhs.append(q.x)
            rows.append([0, 0, 0, p.x, p.y, 1, -q.y * p.x, -q.y * p.y]); rhs.append(q.y)
        }
        guard let h = LinAlg.leastSquares(rows, rhs), let TiInv = Ti.inverse else { return nil }
        let Hn = Mat3([h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], 1])
        let H = TiInv * Hn * Tw
        let s = H[2, 2]
        if abs(s) < 1e-15 { return nil }
        return H * (1 / s)
    }

    static func map(_ H: Mat3, _ p: Vec2) -> Vec2 { apply(H, p) }

    /// Focal length from the two constraints a homography puts on K (orthogonal, equal-length r1 and r2).
    static func focalLength(_ H: Mat3, cx: Double, cy: Double, width: Double) -> Double? {
        let a = (0..<3).map { H[0, $0] - cx * H[2, $0] }
        let b = (0..<3).map { H[1, $0] - cy * H[2, $0] }
        let c = (0..<3).map { H[2, $0] }
        var cands: [(Double, Double)] = []
        let den1 = c[0] * c[1]
        if abs(den1) > 1e-15 {
            let f2 = -(a[0] * a[1] + b[0] * b[1]) / den1
            if f2 > 0 { cands.append((f2.squareRoot(), abs(den1))) }
        }
        let den2 = c[1] * c[1] - c[0] * c[0]
        if abs(den2) > 1e-15 {
            let f2 = (a[0] * a[0] + b[0] * b[0] - a[1] * a[1] - b[1] * b[1]) / den2
            if f2 > 0 { cands.append((f2.squareRoot(), abs(den2))) }
        }
        let fMin = (width / 2) / tan(120 * .pi / 360)
        let fMax = (width / 2) / tan(30 * .pi / 360)
        let good = cands.filter { $0.0 >= fMin && $0.0 <= fMax }
        guard !good.isEmpty else { return nil }
        let wsum = good.reduce(0) { $0 + $1.1 }
        return good.reduce(0) { $0 + $1.0 * $1.1 } / wsum
    }

    static func pose(_ H: Mat3, focal f: Double, cx: Double, cy: Double) -> (R: Mat3, t: Vec3)? {
        let K = Mat3([f, 0, cx, 0, f, cy, 0, 0, 1])
        guard let Ki = K.inverse else { return nil }
        let h1 = Ki * H.column(0), h2 = Ki * H.column(1), h3 = Ki * H.column(2)
        var lam = 2 / (h1.length + h2.length)
        if (h3 * lam).z < 0 { lam = -lam }      // the court must be in front of the camera
        var r1 = h1 * lam, r2 = h2 * lam
        let t = h3 * lam
        r1 = r1.normalized
        r2 = (r2 - r1 * r1.dot(r2)).normalized
        let r3 = r1.cross(r2)
        return (Mat3(columns: r1, r2, r3), t)
    }
}
