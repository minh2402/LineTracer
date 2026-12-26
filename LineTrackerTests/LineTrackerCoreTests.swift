import XCTest
@testable import LineTracker

/// Tests for the pure-Swift core on synthetic data: a known camera at a back corner,
/// a ball flown with the same physics, projected into the image with noise.
/// The same checks, on many more rallies, are in Tools/reference (Python).
final class LineTrackerCoreTests: XCTestCase {

    // MARK: helpers

    /// Camera like a phone on a fence: behind and left of the near baseline, 4 m up, 78° lens, 4K.
    static func cornerCamera(width: Double = 3840, height: Double = 2160, hfov: Double = 78,
                             pos: Vec3 = Vec3(-7, -19, 4), look: Vec3 = Vec3(0, 0, 0)) -> CameraModel {
        let f = (width / 2) / tan(hfov * .pi / 360)
        let zc = (look - pos).normalized
        let xc = zc.cross(Vec3(0, 0, 1)).normalized   // image right
        let yc = zc.cross(xc)                          // image down
        let R = Mat3(rows: xc, yc, zc)
        return CameraModel(focal: f, cx: width / 2, cy: height / 2, R: R, t: -(R * pos))
    }

    static func taps(_ cam: CameraModel, noise: Double = 0, seed: UInt64 = 1) -> [CourtKeypoint: Vec2] {
        var rng = SplitMix(seed: seed)
        var out: [CourtKeypoint: Vec2] = [:]
        for k in CourtKeypoint.required {
            let uv = cam.project(Vec3(k.world.x, k.world.y, 0)).uv
            out[k] = Vec2(uv.x + rng.normal() * noise, uv.y + rng.normal() * noise)
        }
        return out
    }

    // MARK: calibration

    func testCalibrationRecoversCamera() throws {
        let cam = Self.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: Self.taps(cam, noise: 3), width: 3840, height: 2160)
        XCTAssertEqual(cal.camera.focal, cam.focal, accuracy: cam.focal * 0.04)
        XCTAssertEqual(cal.camera.centre.x, -7, accuracy: 0.4)
        XCTAssertEqual(cal.camera.centre.y, -19, accuracy: 0.6)
        XCTAssertEqual(cal.camera.centre.z, 4, accuracy: 0.3)
        XCTAssertLessThan(cal.rmsErrorPx, 6)
        XCTAssertFalse(cal.mirrored)
    }

    func testCalibrationWithKnownFOV() throws {
        let cam = Self.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: Self.taps(cam, noise: 2), width: 3840, height: 2160, knownHorizontalFOV: 78)
        XCTAssertEqual(cal.camera.focal, cam.focal, accuracy: 0.5)
        XCTAssertEqual(cal.camera.centre.z, 4, accuracy: 0.2)
    }

    func testGroundPointRoundTrip() throws {
        let cam = Self.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: Self.taps(cam), width: 3840, height: 2160)
        let p = Vec2(2.0, 5.0)
        let uv = try XCTUnwrap(cal.imagePoint(court: p))
        let back = try XCTUnwrap(cal.groundPoint(uv))
        XCTAssertEqual(back.x, p.x, accuracy: 0.01)
        XCTAssertEqual(back.y, p.y, accuracy: 0.01)
    }

    func testRotationVectorRoundTrip() {
        let w = Vec3(0.3, -1.1, 0.7)
        let back = LinAlg.rotationVector(from: LinAlg.rotation(from: w))
        XCTAssertEqual(back.x, w.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, w.y, accuracy: 1e-9)
        XCTAssertEqual(back.z, w.z, accuracy: 1e-9)
    }

    // MARK: flight model and fitter

    func testDropUnderGravity() {
        // Dropped from 2 m. With quadratic drag the fall is exactly ln(cosh(t * sqrt(g k))) / k,
        // about 2.6 cm less than in a vacuum after 0.64 s.
        let t = 0.6386, k = FlightModel.kDrag
        let fall = log(cosh(t * (FlightModel.g * k).squareRoot())) / k
        let s = FlightModel.integrate(p0: Vec3(0, 0, 2), v0: .zero, cl: 0, times: [t])
        XCTAssertEqual(s[0].p.z, 2 - fall, accuracy: 1e-6)
    }

    func testTopspinDipsFasterThanFlat() {
        let v = Vec3(0, 30, 3)
        let flat = FlightModel.integrate(p0: Vec3(0, -11, 1), v0: v, cl: 0, times: [0.6])[0].p.z
        let top = FlightModel.integrate(p0: Vec3(0, -11, 1), v0: v, cl: 0.25, times: [0.6])[0].p.z
        let slice = FlightModel.integrate(p0: Vec3(0, -11, 1), v0: v, cl: -0.15, times: [0.6])[0].p.z
        XCTAssertLessThan(top, flat)
        XCTAssertGreaterThan(slice, flat)
    }

    /// Fly one shot, project it, fit it, and check speed, spin sign and type.
    private func fitSynthetic(v0: Vec3, cl: Double, p0: Vec3 = Vec3(1, -12, 1), fps: Double = 120, noise: Double = 1.5) throws -> (ShotFit, ShotFitter.Features, Double) {
        let cam = Self.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: Self.taps(cam, noise: 2), width: 3840, height: 2160)
        // find the bounce time
        var tb = 0.0
        while tb < 3 {
            tb += 1 / 960
            if FlightModel.integrate(p0: p0, v0: v0, cl: cl, times: [tb])[0].p.z <= 0 { break }
        }
        var rng = SplitMix(seed: 7)
        let frames = Int(tb * fps)
        let times = (1...frames).map { Double($0) / fps }
        let states = FlightModel.integrate(p0: p0, v0: v0, cl: cl, times: times)
        let obs = zip(times, states).map { t, s -> Observation in
            let uv = cam.project(s.p).uv
            return Observation(t: t, uv: Vec2(uv.x + rng.normal() * noise, uv.y + rng.normal() * noise))
        }
        let bounceUV = cam.project(FlightModel.integrate(p0: p0, v0: v0, cl: cl, times: [tb])[0].p).uv
        let fit = try XCTUnwrap(ShotFitter.fitShot(camera: cal.camera, obs: obs, tBounce: tb, uvBounce: bounceUV, hitHeightPrior: 1.0))
        return (fit, ShotFitter.features(fit), v0.length * FlightModel.mpsToMph)
    }

    func testFitTopspinForehand() throws {
        let (fit, f, trueMph) = try fitSynthetic(v0: Vec3(-1, 29, 5.5), cl: 0.22)
        XCTAssertEqual(f.speedMph, trueMph, accuracy: trueMph * 0.10)
        XCTAssertGreaterThan(fit.cl, 0.1)
        XCTAssertEqual(ShotRules.default.classify(apexM: f.apexM, launchDeg: f.launchDeg, cl: f.cl, netClearanceM: f.netClearanceM), .topspin)
    }

    func testFitSlice() throws {
        let (fit, f, trueMph) = try fitSynthetic(v0: Vec3(0.5, 26, 1.8), cl: -0.14)
        XCTAssertEqual(f.speedMph, trueMph, accuracy: trueMph * 0.10)
        XCTAssertLessThan(fit.cl, -0.05)
        XCTAssertEqual(ShotRules.default.classify(apexM: f.apexM, launchDeg: f.launchDeg, cl: f.cl, netClearanceM: f.netClearanceM), .slice)
    }

    func testFitLob() throws {
        let (_, f, _) = try fitSynthetic(v0: Vec3(0, 14, 11), cl: 0.05)
        XCTAssertGreaterThan(f.apexM, 4.5)
        XCTAssertEqual(ShotRules.default.classify(apexM: f.apexM, launchDeg: f.launchDeg, cl: f.cl, netClearanceM: f.netClearanceM), .lob)
    }

    func testFitFlatDrive() throws {
        let (_, f, trueMph) = try fitSynthetic(v0: Vec3(0, 38, 2.4), cl: 0.02)
        XCTAssertEqual(f.speedMph, trueMph, accuracy: trueMph * 0.10)
        XCTAssertEqual(ShotRules.default.classify(apexM: f.apexM, launchDeg: f.launchDeg, cl: f.cl, netClearanceM: f.netClearanceM), .flat)
    }

    // MARK: tracking and events

    func testTrackerIgnoresRandomFalseDetections() {
        var rng = SplitMix(seed: 3)
        var det: [[Vec2]] = []
        for i in 0..<120 {
            var c = [Vec2(1000 + Double(i) * 12, 900 - Double(i) * 3)]
            if i % 7 == 0 { c.append(Vec2(rng.uniform() * 3840, rng.uniform() * 2160)) }
            det.append(c)
        }
        let pts = BallTracker.track(det, config: TrackerConfig(fps: 60, width: 3840))
        let tracked = pts.compactMap { $0 }
        XCTAssertGreaterThan(tracked.count, 110)
        for (i, p) in pts.enumerated() {
            if let p { XCTAssertEqual(p.x, 1000 + Double(i) * 12, accuracy: 0.001) }
        }
    }

    func testFindsBounceAndHit() throws {
        let cam = Self.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: Self.taps(cam), width: 3840, height: 2160)
        let fps = 120.0
        // near player hits, bounces deep on the far side, far player hits it back
        let p0 = Vec3(0.5, -12, 1), v0 = Vec3(-0.5, 27, 5), cl = 0.2
        var path: [Vec3] = []
        var t = 0.0
        var p = p0, v = v0
        var bounceFrame = 0, hitFrame = 0
        var phase = 0
        var frame = 0
        while frame < 400 {
            let s = FlightModel.integrate(p0: p, v0: v, cl: phase == 2 ? 0.1 : cl, times: [1 / fps])[0]
            p = s.p; v = s.v; t += 1 / fps; frame += 1
            if phase == 0 && p.z <= 0 { p.z = 0; v = Vec3(v.x * 0.75, v.y * 0.75, -v.z * 0.72); phase = 1; bounceFrame = frame }
            if phase == 1 && v.z < 0 && p.z < 1.0 { v = Vec3(0.5, -26, 4); phase = 2; hitFrame = frame }
            if phase == 2 && p.z <= 0 { break }
            path.append(p)
        }
        var rng = SplitMix(seed: 11)
        let pts: [Vec2?] = path.map { q in
            let uv = cam.project(q).uv
            return Vec2(uv.x + rng.normal() * 1.5, uv.y + rng.normal() * 1.5)
        }
        let ev = EventDetector.detect(points: [nil] + pts, fps: fps, camera: cal.camera)
        let bounce = ev.first { $0.kind == .bounce }
        let hit = ev.first { $0.kind == .hit }
        XCTAssertNotNil(bounce)
        XCTAssertNotNil(hit)
        if let b = bounce { XCTAssertEqual(Double(b.frame), Double(bounceFrame), accuracy: 3) }
        if let h = hit { XCTAssertEqual(Double(h.frame), Double(hitFrame), accuracy: 3) }
    }
}

/// Small deterministic random numbers for tests.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func normal() -> Double {
        let u1 = max(uniform(), 1e-12), u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}
