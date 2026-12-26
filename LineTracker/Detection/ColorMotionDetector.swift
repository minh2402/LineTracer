import CoreGraphics
import CoreVideo
import Foundation

/// Built-in ball detector: finds small optic-yellow spots that were not there a few frames ago.
/// Works because the phone does not move: the court, net and fences are still, the ball is not.
/// No model needed. Runs on a coarse grid inside the court area to stay fast on 4K video.
final class ColorMotionDetector {
    struct Settings: Codable, Equatable {
        var minYellow = 45        // min(R, G) - B for a ball pixel (0...255)
        var minGreen = 70         // the ball is bright in green even in shade
        var minAppear = 30        // how much yellower than `lagFrames` ago
        var lagFrames = 3
        var gridStep = 2          // sample every Nth pixel (2 = half resolution)
        var maxCandidates = 8
    }

    let settings: Settings
    let roi: CGRect               // pixels, top-left origin
    private let gw: Int
    private let gh: Int
    private let x0: Int
    private let y0: Int
    private let maxArea: Int
    private var history: [[UInt8]] = []
    private var current: [UInt8]
    private var mask: [Bool]
    private var stack: [Int] = []

    /// - Parameters:
    ///   - roi: area to search (from the calibration), in full-resolution pixels.
    ///   - nearBallDiameterPx: how big the ball looks at the near baseline; bigger blobs are ignored.
    init(settings: Settings, roi: CGRect, nearBallDiameterPx: Double) {
        let r = roi.integral
        let w = max(1, Int(r.width) / settings.gridStep)
        let h = max(1, Int(r.height) / settings.gridStep)
        let d = nearBallDiameterPx / Double(settings.gridStep)
        self.settings = settings
        self.roi = r
        x0 = Int(r.minX)
        y0 = Int(r.minY)
        gw = w
        gh = h
        maxArea = Int(max(9, (d * 2.2) * (d * 2.2)))
        current = [UInt8](repeating: 0, count: w * h)
        mask = [Bool](repeating: false, count: w * h)
    }

    /// Candidate ball centres (full-resolution pixels) in this BGRA frame.
    func detect(_ pb: CVPixelBuffer) -> [Vec2] {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return [] }
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let step = settings.gridStep
        let minG = settings.minGreen, minY = settings.minYellow

        // 1. yellowness on the grid
        current.withUnsafeMutableBufferPointer { cur in
            for gy in 0..<gh {
                let y = y0 + gy * step
                if y < 0 || y >= H { for gx in 0..<gw { cur[gy * gw + gx] = 0 }; continue }
                let row = ptr + y * bpr
                for gx in 0..<gw {
                    let x = x0 + gx * step
                    if x < 0 || x >= W { cur[gy * gw + gx] = 0; continue }
                    let p = row + x * 4
                    let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                    var yel = 0
                    if g >= minG { yel = min(r, g) - b }
                    cur[gy * gw + gx] = UInt8(clamping: max(0, yel))
                }
            }
        }

        var out: [Vec2] = []
        if history.count >= settings.lagFrames {
            let prev = history[history.count - settings.lagFrames]
            // 2. pixels that are yellow now and were not before
            var any = false
            for i in 0..<(gw * gh) {
                let c = Int(current[i])
                let m = c >= minY && c - Int(prev[i]) >= settings.minAppear
                mask[i] = m
                if m { any = true }
            }
            if any { out = blobs() }
        }
        history.append(current)
        if history.count > settings.lagFrames { history.removeFirst() }
        return out
    }

    /// Connected yellow spots -> weighted centres, strongest first.
    private func blobs() -> [Vec2] {
        var found: [(strength: Double, c: Vec2)] = []
        let step = Double(settings.gridStep)
        for start in 0..<(gw * gh) where mask[start] {
            mask[start] = false
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            var area = 0
            var sw = 0.0, sx = 0.0, sy = 0.0
            while let i = stack.popLast() {
                area += 1
                let gx = i % gw, gy = i / gw
                let w = Double(current[i])
                sw += w; sx += w * Double(gx); sy += w * Double(gy)
                if gx > 0, mask[i - 1] { mask[i - 1] = false; stack.append(i - 1) }
                if gx + 1 < gw, mask[i + 1] { mask[i + 1] = false; stack.append(i + 1) }
                if gy > 0, mask[i - gw] { mask[i - gw] = false; stack.append(i - gw) }
                if gy + 1 < gh, mask[i + gw] { mask[i + gw] = false; stack.append(i + gw) }
            }
            if area > maxArea || sw <= 0 { continue }
            let c = Vec2(Double(x0) + (sx / sw) * step, Double(y0) + (sy / sw) * step)
            found.append((sw, c))
        }
        found.sort { $0.strength > $1.strength }
        return found.prefix(settings.maxCandidates).map { $0.c }
    }

    /// The area worth searching: the court plus room around it and above it for lobs.
    static func searchArea(calibration cal: CourtCalibration) -> CGRect {
        var xs: [Double] = [], ys: [Double] = []
        let X = Court.halfWidthDoubles + 3, Y = Court.halfLength + 4
        for x in [-X, X] { for y in [-Y, 0, Y] { for z in [0.0, 3.0, 8.0] {
            let r = cal.camera.project(Vec3(x, y, z))
            if r.depth > 0 { xs.append(r.uv.x); ys.append(r.uv.y) }
        } } }
        let W = cal.imageWidth, H = cal.imageHeight
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return CGRect(x: 0, y: 0, width: W, height: H)
        }
        let r = CGRect(x: max(0, minX), y: max(0, minY), width: min(W, maxX) - max(0, minX), height: min(H, maxY) - max(0, minY))
        return r.width > 10 && r.height > 10 ? r : CGRect(x: 0, y: 0, width: W, height: H)
    }

    /// How many pixels across the ball is at the centre of the near baseline.
    static func nearBallDiameter(calibration cal: CourtCalibration) -> Double {
        let P = Vec3(0, -Court.halfLength, 1)
        let C = cal.camera.centre
        let d = (P - C).length
        return 0.067 * cal.camera.focal / max(d, 1)
    }
}
