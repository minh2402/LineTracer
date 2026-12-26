import XCTest
@testable import LineTracker

/// Singles and doubles calls, removing shots, highlights and progress.
final class MatchEditingTests: XCTestCase {
    private func shot(_ n: Int, rally: Int = 1, type: ShotType = .flat, serve: Bool = false, by hitter: CourtEnd = .near, mph: Double = 60,
                      bounce: Vec2? = Vec2(0, 8), confidence: Confidence = .high) -> Shot {
        Shot(index: n, rally: rally, hitFrame: n * 120, bounceFrame: n * 120 + 60, hitTime: Double(n), type: type, isServe: serve, hitter: hitter,
             speedMph: mph, averageMph: mph * 0.8, apexM: 2, launchDeg: 5, liftCoefficient: 0, contactHeightM: 1, start: Vec2(0, -11),
             bounce: bounce, fitErrorPx: 1, confidence: confidence, path: [])
    }

    private func match(_ shots: [Shot]) throws -> MatchAnalysis {
        let cam = LineTrackerCoreTests.cornerCamera()
        let cal = try CourtCalibration.calibrate(taps: LineTrackerCoreTests.taps(cam), width: 3840, height: 2160)
        return MatchAnalysis(title: "t", videoFileName: "v.mov", fps: 120, frameCount: 1, durationS: 1, calibration: cal, rules: .default,
                             events: [], shots: shots, rallies: 1, detectorName: "")
    }

    func testAlleyIsOutInSinglesAndInInDoubles() throws {
        let alley = shot(1, bounce: Vec2(4.8, 9)), wide = shot(2, bounce: Vec2(6, 9)), serve = shot(3, serve: true, bounce: Vec2(2, 5))
        XCTAssertEqual(alley.isIn(.singles), false)
        XCTAssertEqual(alley.isIn(.doubles), true)
        XCTAssertEqual(wide.isIn(.doubles), false)
        XCTAssertEqual(serve.isIn(.singles), true)
        XCTAssertNil(shot(4, bounce: nil).isIn(.singles))
        // matches saved before the setting keep their old doubles calls
        XCTAssertEqual(try match([alley]).isIn(alley), true)
    }

    func testRemoveAndRestoreShots() throws {
        let all = [shot(1, rally: 1, mph: 50), shot(2, rally: 1, mph: 100), shot(3, rally: 2, mph: 60)]
        var m = try match(all)
        m.remove(shot: all[1].id)
        m.remove(shot: all[2].id)
        XCTAssertEqual(m.shots, [all[0]])
        XCTAssertEqual(m.rallyCount, 1)
        XCTAssertEqual(m.summary().first?.topMph, 50)
        XCTAssertEqual(m.removedShots?.count, 2)
        // survives saving
        m = try JSONDecoder().decode(MatchAnalysis.self, from: JSONEncoder().encode(m))
        m.restore(shot: all[1].id)
        XCTAssertEqual(m.shots, [all[0], all[1]])
        m.restore()
        XCTAssertEqual(m.shots, all)
        XCTAssertNil(m.removedShots)
    }

    func testHighlightsPickTheBestMoments() throws {
        let m = try match([shot(1, serve: true, mph: 90, bounce: Vec2(1, 5)), shot(2, by: .far, mph: 70), shot(3, mph: 80),
                           shot(10, rally: 2, serve: true, mph: 110, bounce: Vec2(1, 9)),              // long
                           shot(20, rally: 3, serve: true, mph: 100, bounce: Vec2(1, 5)), shot(21, rally: 3, by: .far, mph: 170, confidence: .low)])
        let name = { (v: Double) in "\(Int(v))" }
        XCTAssertEqual(m.highlights(.serves, speed: name).map(\.caption), ["100 serve", "90 serve"])
        XCTAssertEqual(m.highlights(.shots, speed: name).map(\.caption), ["80 flat", "70 flat"])
        XCTAssertEqual(m.highlights(.shots, by: .far, speed: name).map(\.caption), ["70 flat"])
        let rallies = m.highlights(.rallies, speed: name)
        XCTAssertEqual(rallies.map(\.caption), ["3-shot rally", "2-shot rally"])
        XCTAssertEqual(rallies[0].start, 0, accuracy: 1e-9)
        XCTAssertEqual(rallies[0].end, 3 + 0.5 + 0.8, accuracy: 1e-9)
    }

    func testHighlightsFollowSlowMotionFiles() throws {
        // filmed at 120, plays at 30: everything in the file takes four times as long
        var a = shot(2), b = shot(6)
        a.videoTime = 8
        b.videoTime = 24
        let m = try match([a, b])
        XCTAssertEqual(m.fileSecondsPerSecond, 4, accuracy: 1e-9)
        let h = try XCTUnwrap(m.highlights(.rallies) { _ in "" }.first)
        XCTAssertEqual(h.start, 4, accuracy: 1e-9)
        XCTAssertEqual(h.end, 24 + 4 * 1.3, accuracy: 1e-9)
    }

    func testProgressUsesOnlyTheUsersShots() throws {
        var old = try match([shot(1, serve: true, mph: 80, bounce: Vec2(0, 5)), shot(2, by: .far, mph: 95), shot(3, mph: 60, bounce: Vec2(0, 13))])
        var new = try match([shot(1, serve: true, by: .far, mph: 90, bounce: Vec2(0, -5)), shot(2, serve: true, by: .far, mph: 100, bounce: Vec2(0, -5))])
        old.createdAt = Date(timeIntervalSince1970: 1000)
        new.createdAt = Date(timeIntervalSince1970: 2000)
        XCTAssertTrue([new, old].progress(.averageServe).isEmpty, "no end set, so nothing to chart")
        old.me = .near
        new.me = .far
        let all = [new, old]
        XCTAssertEqual(all.progress(.averageServe).map(\.value), [80, 95])
        XCTAssertEqual(all.progress(.topServe).map(\.value), [80, 100])
        XCTAssertEqual(all.progress(.landedIn).map(\.value), [50, 100])
        XCTAssertEqual(all.progress(.averageShot).map(\.value), [60])
    }
}
