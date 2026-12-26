import CoreGraphics
import CoreVideo
import Foundation

enum DetectorMode: String, Codable, CaseIterable, Identifiable {
    case builtIn, coreML, both
    var id: String { rawValue }
    var label: String {
        switch self {
        case .builtIn: return "Built-in (colour + motion)"
        case .coreML: return "Core ML model"
        case .both: return "Both"
        }
    }
}

/// Runs a whole analysis: decode every frame, find ball candidates, then hand them to MatchAnalyzer.
@MainActor
final class AnalysisJob: ObservableObject {
    enum Stage: Equatable {
        case idle, detecting, analysing, done, failed(String), cancelled
    }

    @Published var stage: Stage = .idle
    @Published var progress: Double = 0
    @Published var framesDone = 0
    @Published var framesTotal = 1
    @Published var result: MatchAnalysis?

    private var task: Task<Void, Never>?

    func start(videoURL: URL, title: String, fps: Double, calibration: CourtCalibration,
               settings: AppSettingsSnapshot) {
        stage = .detecting
        progress = 0
        let job = self      // a main-actor class is safe to hand to other tasks
        task = Task.detached(priority: .userInitiated) {
            do {
                let analysis = try await AnalysisJob.run(videoURL: videoURL, title: title, fps: fps, calibration: calibration,
                                                         settings: settings) { done, total, phase in
                    Task { @MainActor in job.report(done: done, total: total, phase: phase) }
                }
                await job.finish(analysis)
            } catch is CancellationError {
                await job.setStage(.cancelled)
            } catch {
                await job.setStage(.failed(error.localizedDescription))
            }
        }
    }

    private func report(done: Int, total: Int, phase: Int) {
        framesDone = done
        framesTotal = total
        if phase == 1 && stage == .detecting { stage = .analysing }
        let frac = Double(done) / Double(max(total, 1))
        progress = phase == 0 ? 0.9 * frac : 0.9 + 0.1 * frac
    }

    private func finish(_ m: MatchAnalysis) {
        result = m
        progress = 1
        stage = .done
    }

    private func setStage(_ s: Stage) { stage = s }

    func cancel() { task?.cancel() }

    /// progress(done, total, phase): phase 0 = reading frames, 1 = analysing.
    nonisolated static func run(videoURL: URL, title: String, fps: Double, calibration: CourtCalibration,
                                settings: AppSettingsSnapshot,
                                progress: @escaping (Int, Int, Int) -> Void) async throws -> MatchAnalysis {
        let reader = try await VideoFrameReader(url: videoURL)
        let total = reader.estimatedFrameCount
        let roi = ColorMotionDetector.searchArea(calibration: calibration)

        var builtIn: ColorMotionDetector?
        var coreML: CoreMLBallDetector?
        var tiles: [CGRect] = []
        if settings.detector != .coreML {
            builtIn = ColorMotionDetector(settings: settings.colorMotion, roi: roi,
                                          nearBallDiameterPx: ColorMotionDetector.nearBallDiameter(calibration: calibration))
        }
        if settings.detector != .builtIn, let d = CoreMLBallDetector() {
            coreML = d
            tiles = d.tiles(for: roi)
        }
        if builtIn == nil && coreML == nil {
            // asked for Core ML but no model in the app: fall back so the run still works
            builtIn = ColorMotionDetector(settings: settings.colorMotion, roi: roi,
                                          nearBallDiameterPx: ColorMotionDetector.nearBallDiameter(calibration: calibration))
        }

        var detections: [[Vec2]] = []
        detections.reserveCapacity(total)
        var n = 0
        // Time in the file of each entry in `detections`.
        var times: [Double] = []
        while let (pb, time) = try reader.next() {
            // A dropped frame leaves a hole: add empty entries so frame numbers keep matching real time.
            if let last = times.last, reader.nominalFPS > 0 {
                let steps = min(Int(((time - last) * reader.nominalFPS).rounded()), Int(reader.nominalFPS))
                if steps > 1 {
                    for k in 1..<steps {
                        detections.append([])
                        times.append(last + (time - last) * Double(k) / Double(steps))
                    }
                }
            }
            times.append(time)
            if Task.isCancelled { reader.cancel(); throw CancellationError() }
            var cands: [Vec2] = []
            autoreleasepool {
                if let b = builtIn { cands += b.detect(pb) }
                if let m = coreML {
                    let found = m.detect(pb, tiles: tiles)
                    for p in found where !cands.contains(where: { $0.distance(to: p) < 8 }) { cands.append(p) }
                }
            }
            detections.append(cands)
            n += 1
            if n % 30 == 0 { progress(n, max(total, n), 0) }
        }
        progress(n, n, 0)

        let analyzer = MatchAnalyzer(fps: fps, imageWidth: calibration.imageWidth, calibration: calibration,
                                     rules: settings.rules, eventConfig: settings.events)
        let r = analyzer.analyse(detections: detections) { p in progress(Int(p * 100), 100, 1) }
        var name = builtIn != nil ? "Built-in" : ""
        if coreML != nil { name += name.isEmpty ? "Core ML" : " + Core ML" }
        let shots = r.shots.map { s -> Shot in
            var s = s
            if times.indices.contains(s.hitFrame) { s.videoTime = times[s.hitFrame] }
            return s
        }
        return MatchAnalysis(title: title, videoFileName: videoURL.lastPathComponent, fps: fps, frameCount: n,
                             durationS: Double(detections.count) / fps, calibration: calibration, rules: settings.rules,
                             events: r.events, shots: shots, rallies: r.rallies, detectorName: name)
    }
}
