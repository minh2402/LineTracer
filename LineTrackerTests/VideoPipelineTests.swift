import XCTest
@testable import LineTracker

/// Pixels to shots: films a synthetic rally into a real 1080p 120 fps file, then reads, detects, tracks and fits it.
final class VideoPipelineTests: XCTestCase {
    static func camera() -> CameraModel {
        LineTrackerCoreTests.cornerCamera(width: 1920, height: 1080, pos: Vec3(-7, -20, 4), look: Vec3(1, -3, 0))
    }

    func testAnalysesA120fpsVideo() async throws {
        let cam = Self.camera(), fps = 120
        let rally = SyntheticRally(kinds: [.topspin, .slice, .flat, .lob], seed: 5)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-rally-120.mov")
        try await rally.writeVideo(to: url, camera: cam, fps: fps, width: 1920, height: 1080, droppedFrames: [150, 151, 400])

        let cal = try CourtCalibration.calibrate(taps: LineTrackerCoreTests.taps(cam, noise: 1.5), width: 1920, height: 1080)
        let settings = AppSettingsSnapshot(detector: .builtIn, colorMotion: .init(), rules: .default, events: .init())
        let start = Date()
        let m = try await AnalysisJob.run(videoURL: url, title: "Synthetic", fps: Double(fps), calibration: cal, settings: settings) { _, _, _ in }
        let took = Date().timeIntervalSince(start)

        var s = RallyTests.Score()
        RallyTests.compare(rally.shots, m.shots, fps: Double(fps), into: &s)
        print("VIDEO \(m.frameCount) frames in \(String(format: "%.1f", took)) s: found \(s.found)/\(s.total), right type \(s.typed)/\(s.found), extra \(s.extra), speed error \(String(format: "%.1f", s.meanError * 100))%")
        for t in rally.shots { print("  true \(t.kind) \(Int(t.speedMph)) mph at \(String(format: "%.2f", t.hitTime))") }
        for x in m.shots { print("  shot \(x.type) \(Int(x.speedMph)) mph at \(String(format: "%.2f", x.hitTime)) \(x.hitter) \(x.confidence) serve=\(x.isServe) rms=\(String(format: "%.1f", x.fitErrorPx))") }

        // three frames are missing from the file but the clock must not drift
        XCTAssertEqual(m.durationS, rally.duration, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(s.found, 4)
        XCTAssertEqual(s.extra, 0, "the ball toss must not be listed as a shot")
        XCTAssertEqual(m.serves.count, 1)
        XCTAssertGreaterThanOrEqual(s.typed, s.found - 1)
        XCTAssertLessThan(s.meanError, 0.12)
        for x in m.shots { XCTAssertEqual(try XCTUnwrap(x.videoTime), x.hitTime, accuracy: 0.02) }

        // cut two highlights out of the same video
        let clips = Array(m.highlights(.shots) { "\(Int($0)) mph" }.prefix(2))
        XCTAssertEqual(clips.count, 2)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("highlights-test.mp4")
        try await HighlightExporter.export(video: url, clips: clips, to: out) { _ in }
        let info = try await VideoFrameReader.info(url: out)
        XCTAssertEqual(info.duration, clips.map { min($0.end, rally.duration) - $0.start }.reduce(0, +), accuracy: 0.1)
        XCTAssertEqual(info.size, CGSize(width: 1920, height: 1080))
        // the caption's yellow pill is in the bottom left corner
        let frame = try await VideoFrameReader.still(url: out, at: 0.5)
        let pixel = try XCTUnwrap(frame.cropping(to: CGRect(x: 60, y: 1005, width: 4, height: 4)))
        var rgba = [UInt8](repeating: 0, count: 4)
        CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(rgba[1], 200, "caption missing: \(rgba)")
        XCTAssertLessThan(rgba[2], 110, "caption missing: \(rgba)")
    }
}
