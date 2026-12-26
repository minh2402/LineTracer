import XCTest
@testable import LineTracker

/// The whole pipeline after detection, on simulated rallies with missed frames and false detections.
final class RallyTests: XCTestCase {
    struct Score {
        var total = 0, found = 0, typed = 0, extra = 0, serves = 0, rallies = 0
        var errors: [Double] = []
        var meanError: Double { errors.reduce(0, +) / Double(max(errors.count, 1)) }
    }

    static func compare(_ truth: [SyntheticRally.TrueShot], _ shots: [Shot], fps: Double, into s: inout Score) {
        var used = Set<UUID>()
        for t in truth {
            s.total += 1
            guard let m = shots.first(where: { abs($0.hitTime - t.hitTime) <= 0.10 && !used.contains($0.id) }) else { continue }
            used.insert(m.id)
            s.found += 1
            s.errors.append(abs(m.speedMph - t.speedMph) / t.speedMph)
            if m.type == t.kind { s.typed += 1 }
            if t.isServe && m.isServe { s.serves += 1 }
        }
        s.extra += shots.count - used.count
    }

    /// Plays random rallies through the analyzer, several at a time. One score for all of them.
    private func run(fps: Double, seeds: Range<UInt64>, cleaning: Bool = true, verbose: Bool = false) throws -> Score {
        let cam = LineTrackerCoreTests.cornerCamera()
        let lock = NSLock()
        var score = Score()
        DispatchQueue.concurrentPerform(iterations: seeds.count) { n in
            let seed = seeds.lowerBound + UInt64(n)
            var rng = SplitMix(seed: seed &* 7919)
            let kinds = (0..<5).map { _ -> ShotType in      // the mix used in Tools/reference/evalrun.py
                let u = rng.uniform()
                return u < 0.25 ? .flat : u < 0.60 ? .topspin : u < 0.85 ? .slice : .lob
            }
            guard let cal = try? CourtCalibration.calibrate(taps: LineTrackerCoreTests.taps(cam, noise: 4, seed: seed), width: 3840, height: 2160) else { return }
            let rally = SyntheticRally(kinds: kinds, seed: seed)
            let det = rally.detections(camera: cam, fps: fps, width: 3840, height: 2160, noisePx: 2, seed: seed)
            var analyzer = MatchAnalyzer(fps: fps, imageWidth: 3840, calibration: cal)
            analyzer.removesImpossibleShots = cleaning
            let r = analyzer.analyse(detections: det)
            lock.lock()
            defer { lock.unlock() }
            Self.compare(rally.shots, r.shots, fps: fps, into: &score)
            score.rallies += 1
            if verbose {
                func f(_ x: Double) -> String { String(format: "%.2f", x) }
                print("CASE \(seed) true " + rally.shots.map { "\(f($0.hitTime))/\(f($0.bounceTime))" }.joined(separator: " "))
                print("CASE \(seed) got  " + r.shots.map { "\(f($0.hitTime))/\($0.bounceFrame.map { f(Double($0) / fps) } ?? "-")\($0.hitter == .near ? "N" : "F")r\(f($0.fitErrorPx))" }.joined(separator: " "))
                print("CASE \(seed) ev   " + r.events.map { "\($0.kind == .hit ? "H" : "b")\(f(Double($0.frame) / fps))s\(Int($0.score))" }.joined(separator: " "))
            }
        }
        print("RALLY \(Int(fps)) fps, \(score.rallies) rallies from seed \(seeds.lowerBound), \(cleaning ? "cleaned" : "not cleaned"): found \(score.found)/\(score.total), right type \(score.typed)/\(score.found), extra \(score.extra), serves \(score.serves)/\(score.rallies), speed error \(String(format: "%.1f", score.meanError * 100))%")
        return score
    }

    /// 40 rallies the cleaner was not tuned on. It must remove most fake shots without losing real ones.
    func testCleaningRemovesFakeShotsAndKeepsRealOnes() throws {
        for fps in [120.0, 60] {
            let before = try run(fps: fps, seeds: 2000..<2040, cleaning: false)
            let after = try run(fps: fps, seeds: 2000..<2040)
            XCTAssertGreaterThanOrEqual(after.found, before.found)
            XCTAssertLessThanOrEqual(Double(after.extra), Double(before.extra) * (fps == 120 ? 0.25 : 0.65))
        }
    }

    func testRalliesAt120fps() throws {
        let s = try run(fps: 120, seeds: 100..<104)
        XCTAssertGreaterThanOrEqual(Double(s.found) / Double(s.total), 0.75)
        XCTAssertGreaterThanOrEqual(Double(s.typed) / Double(s.found), 0.85)
        XCTAssertLessThan(s.meanError, 0.10)
        XCTAssertGreaterThanOrEqual(s.serves, 3)     // of 4 rallies
    }

    func testRalliesAt60fps() throws {
        let s = try run(fps: 60, seeds: 100..<104)
        XCTAssertGreaterThanOrEqual(Double(s.found) / Double(s.total), 0.65)
        XCTAssertGreaterThanOrEqual(Double(s.typed) / Double(s.found), 0.75)
        XCTAssertLessThan(s.meanError, 0.18)
    }

    /// Milestone 1 of the spec: a perfect set of taps solves back to under half a pixel.
    func testExactTapsReprojectWithinHalfAPixel() throws {
        let cam = LineTrackerCoreTests.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: LineTrackerCoreTests.taps(cam), width: 3840, height: 2160)
        XCTAssertLessThan(cal.rmsErrorPx, 0.5)
        for k in CourtKeypoint.allCases {
            let uv = try XCTUnwrap(cal.imagePoint(court: k.world))
            XCTAssertLessThan(uv.distance(to: cam.project(Vec3(k.world.x, k.world.y, 0)).uv), 0.5, k.rawValue)
        }
    }

    func testReapplyingRulesKeepsManualTypes() throws {
        let cam = LineTrackerCoreTests.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: LineTrackerCoreTests.taps(cam), width: 3840, height: 2160)
        let shot = Shot(index: 1, rally: 1, hitFrame: 0, hitTime: 0, type: .slice, isServe: false, hitter: .near, speedMph: 60, averageMph: 50,
                        apexM: 2, launchDeg: 5, liftCoefficient: 0.3, contactHeightM: 1, start: Vec2(0, -11), fitErrorPx: 1, confidence: .high, path: [])
        // a ball 9 m from the net is in during a rally but long as a serve
        var deep = shot
        deep.bounce = Vec2(1, 9)
        XCTAssertEqual(deep.isIn(.singles), true)
        deep.isServe = true
        XCTAssertEqual(deep.isIn(.singles), false)

        var manual = shot
        manual.typeIsManual = true
        var m = MatchAnalysis(title: "t", videoFileName: "v.mov", fps: 120, frameCount: 1, durationS: 1, calibration: cal, rules: .default,
                              events: [], shots: [shot, manual], rallies: 1, detectorName: "")
        m.reclassify(with: .default)
        XCTAssertEqual(m.shots.map(\.type), [.topspin, .slice])
        // and an analysis saved to disk reads back the same
        XCTAssertEqual(try JSONDecoder().decode(MatchAnalysis.self, from: JSONEncoder().encode(m)).shots, m.shots)
    }
}
