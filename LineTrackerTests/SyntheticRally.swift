import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
@testable import LineTracker

/// Swift port of the rally simulator in Tools/reference/sim.py. It flies balls with more drag than the
/// fitter assumes and with decaying spin, so the fitter is never handed the exact answer.
struct SyntheticRally {
    struct TrueShot {
        var kind: ShotType
        var isServe: Bool
        var speedMph: Double
        var hitTime: Double
        var bounceTime = 0.0
    }

    private(set) var samples: [(t: Double, p: Vec3)] = []
    private(set) var shots: [TrueShot] = []
    var duration: Double { samples.last?.t ?? 0 }

    private static let trueDrag = 0.5 * FlightModel.airDensity * 0.60 * FlightModel.area / FlightModel.ballMass
    private static let dt = 1.0 / 1000

    private static func fly(_ p0: Vec3, _ v0: Vec3, cl: Double, tMax: Double = 4, until stop: (Vec3, Vec3) -> Bool) -> [(t: Double, p: Vec3, v: Vec3)] {
        var p = p0, v = v0, t = 0.0
        var out = [(t: t, p: p, v: v)]
        while t < tMax {
            let s = v.length
            var a = Vec3(0, 0, -FlightModel.g) - v * (trueDrag * s)
            let d = v / max(s, 1e-9)
            let up = Vec3(0, 0, 1) - d * d.z
            if up.length > 1e-9 { a = a - up * (cl * exp(-0.15 * t) * FlightModel.kLift * s * s / up.length) }
            v = v + a * dt
            p = p + v * dt
            t += dt
            out.append((t, p, v))
            if stop(p, v) { break }
        }
        return out
    }

    /// Speed and direction so a ball leaving at this elevation lands on the target.
    private static func launch(from p0: Vec3, to target: Vec2, elevationDeg: Double, cl: Double) -> [(t: Double, p: Vec3, v: Vec3)] {
        let dx = target.x - p0.x, dy = target.y - p0.y
        let range = (dx * dx + dy * dy).squareRoot(), el = elevationDeg * .pi / 180
        var lo = 3.0, hi = 75.0
        var flight: [(t: Double, p: Vec3, v: Vec3)] = []
        for _ in 0..<22 {
            let s = 0.5 * (lo + hi)
            flight = fly(p0, Vec3(cos(el) * dx / range, cos(el) * dy / range, sin(el)) * s, cl: cl) { p, _ in p.z <= 0 }
            let land = flight[flight.count - 1].p
            if Vec2(land.x - p0.x, land.y - p0.y).length < range { lo = s } else { hi = s }
        }
        return flight
    }

    init(kinds: [ShotType], seed: UInt64) {
        var rng = SplitMix(seed: seed)
        func uniform(_ a: Double, _ b: Double) -> Double { a + (b - a) * rng.uniform() }
        var now = 1.0
        var side = -1.0

        // the toss, then the serve
        let toss = (0..<200).map { k -> (t: Double, p: Vec3) in
            let t = Double(k) / 200 * 0.9
            return (now - 0.9 + t, Vec3(0.5, side * (Court.halfLength + 0.2), 1.6 + 5.2 * t - 0.5 * FlightModel.g * t * t))
        }
        samples = toss
        var contact = toss[toss.count - 1].p
        let serve = Self.launch(from: contact, to: Vec2(-uniform(0.8, 2.4), -side * uniform(4.8, 6)), elevationDeg: -6, cl: 0.03)
        append(serve, kind: .flat, isServe: true, cl: 0.03, now: &now, contact: &contact)
        side = -side

        for kind in kinds {
            var (elevation, cl, depth): (Double, Double, Double)
            switch kind {
            case .flat: (elevation, cl, depth) = (3, 0.02, 9)
            case .topspin: (elevation, cl, depth) = (11, 0.22, 8.5)
            case .slice: (elevation, cl, depth) = (4, -0.14, 8)
            case .lob: (elevation, cl, depth) = (32, 0.08, 9.5)
            }
            elevation += uniform(-1.5, 1.5)
            cl *= uniform(0.8, 1.2)
            let target = Vec2(uniform(-3.5, 3.5), -side * depth * uniform(0.85, 1.15))
            let flight = Self.launch(from: contact, to: target, elevationDeg: elevation, cl: cl)
            append(flight, kind: kind, isServe: false, cl: cl, now: &now, contact: &contact)
            side = -side
        }
    }

    private mutating func append(_ flight: [(t: Double, p: Vec3, v: Vec3)], kind: ShotType, isServe: Bool, cl: Double,
                                 now: inout Double, contact: inout Vec3) {
        var shot = TrueShot(kind: kind, isServe: isServe, speedMph: flight[0].v.length * FlightModel.mpsToMph, hitTime: now)
        for s in flight { samples.append((now + s.t, s.p)) }
        let end = flight[flight.count - 1]
        let tb = now + end.t
        shot.bounceTime = tb
        shots.append(shot)
        let ez: Double, eh: Double
        switch kind {
        case .topspin: (ez, eh) = (0.80, 0.78)
        case .slice: (ez, eh) = (0.62, 0.70)
        case .flat: (ez, eh) = (0.72, 0.74)
        case .lob: (ez, eh) = (0.75, 0.70)
        }
        let back = Self.fly(Vec3(end.p.x, end.p.y, 0), Vec3(end.v.x * eh, end.v.y * eh, -end.v.z * ez), cl: cl * 0.3, tMax: 2.5) { p, v in
            (v.z < 0 && p.z < 1) || abs(p.y) > Court.halfLength + 1.5
        }
        for s in back.dropFirst() { samples.append((tb + s.t, s.p)) }
        let last = back[back.count - 1]
        now = tb + last.t
        contact = Vec3(last.p.x, last.p.y, max(last.p.z, 0.4))
    }

    func position(at t: Double) -> Vec3? {
        guard let first = samples.first, let last = samples.last, t >= first.t, t <= last.t else { return nil }
        var lo = 0, hi = samples.count - 1
        while lo + 1 < hi { let m = (lo + hi) / 2; if samples[m].t <= t { lo = m } else { hi = m } }
        let a = samples[lo], b = samples[hi]
        return a.p + (b.p - a.p) * ((t - a.t) / max(b.t - a.t, 1e-9))
    }

    /// Noisy detections per frame: missed frames, random false ones, and the ball mostly hidden around contact.
    func detections(camera: CameraModel, fps: Double, width: Double, height: Double, noisePx: Double,
                    miss: Double = 0.1, falseRate: Double = 0.05, seed: UInt64) -> [[Vec2]] {
        var rng = SplitMix(seed: seed)
        return (0..<Int(duration * fps)).map { i in
            let t = Double(i) / fps
            var out: [Vec2] = []
            let hidden = shots.contains { abs(t - $0.hitTime) < 0.03 }
            if let p = position(at: t) {
                let r = camera.project(p)
                if r.depth > 0, r.uv.x >= 0, r.uv.x < width, r.uv.y >= 0, r.uv.y < height, rng.uniform() > (hidden ? 0.7 : miss) {
                    out.append(Vec2(r.uv.x + rng.normal() * noisePx, r.uv.y + rng.normal() * noisePx))
                }
            }
            if rng.uniform() < falseRate { out.append(Vec2(rng.uniform() * width, rng.uniform() * height)) }
            return out
        }
    }

    /// Films the rally: a court with lines, a net and two players, and an optic-yellow ball with motion blur.
    /// `droppedFrames` are left out of the file, as a busy phone would.
    func writeVideo(to url: URL, camera: CameraModel, fps: Int, width: Int, height: Int, droppedFrames: Set<Int> = []) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 30_000_000, AVVideoExpectedSourceFrameRateKey: fps],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting(), let pool = adaptor.pixelBufferPool else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let background = Self.context(nil, width, height, width * 4)
        Self.drawCourt(background, camera: camera, width: width, height: height)

        for i in 0..<Int(duration * Double(fps)) where !droppedFrames.contains(i) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 500_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(pb, [])
            let base = CVPixelBufferGetBaseAddress(pb)!, bpr = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<height { memcpy(base + y * bpr, background.data! + y * background.bytesPerRow, width * 4) }
            let ctx = Self.context(base, width, height, bpr)
            let t = Double(i) / Double(fps)
            for y in [-12.6, 12.6] {      // players swaying at each end
                let feet = Vec3(1.4 + 0.6 * sin(t * 2 + y), y, 0)
                let a = camera.project(feet).uv, b = camera.project(feet + Vec3(0, 0, 1.75)).uv
                ctx.setStrokeColor(CGColor(red: 0.15, green: 0.18, blue: 0.35, alpha: 1))
                ctx.setLineWidth(CGFloat(a.distance(to: b) * 0.28))
                ctx.strokeLineSegments(between: [CGPoint(x: a.x, y: a.y), CGPoint(x: b.x, y: b.y)])
            }
            if let p0 = position(at: t), let p1 = position(at: min(t + 0.001, duration)) {
                let a = camera.project(p0), b = camera.project(p1)
                if a.depth > 0 {
                    ctx.setStrokeColor(CGColor(red: 0.82, green: 0.93, blue: 0.22, alpha: 1))
                    ctx.setLineCap(.round)
                    ctx.setLineWidth(CGFloat(0.067 * camera.focal / a.depth))
                    ctx.strokeLineSegments(between: [CGPoint(x: a.uv.x, y: a.uv.y), CGPoint(x: b.uv.x + 0.01, y: b.uv.y)])
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let e = writer.error { throw e }
    }

    /// BGRA context with a top-left origin, like the camera model.
    private static func context(_ data: UnsafeMutableRawPointer?, _ w: Int, _ h: Int, _ bpr: Int) -> CGContext {
        let ctx = CGContext(data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    private static func drawCourt(_ ctx: CGContext, camera: CameraModel, width: Int, height: Int) {
        func pt(_ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint {
            let uv = camera.project(Vec3(x, y, z)).uv
            return CGPoint(x: uv.x, y: uv.y)
        }
        func fill(_ corners: [CGPoint], _ c: CGColor) { ctx.addLines(between: corners); ctx.closePath(); ctx.setFillColor(c); ctx.fillPath() }
        ctx.setFillColor(CGColor(red: 0.62, green: 0.72, blue: 0.80, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // everything below the back fence is hard court; the fence hides the horizon
        let fence = pt(0, 18).y
        ctx.setFillColor(CGColor(red: 0.25, green: 0.42, blue: 0.36, alpha: 1))
        ctx.fill(CGRect(x: 0, y: fence, width: CGFloat(width), height: CGFloat(height) - fence))
        ctx.setFillColor(CGColor(red: 0.12, green: 0.22, blue: 0.20, alpha: 1))
        ctx.fill(CGRect(x: 0, y: fence - 70, width: CGFloat(width), height: 70))
        let D = Court.halfWidthDoubles, L = Court.halfLength
        fill([pt(-D, -L), pt(D, -L), pt(D, L), pt(-D, L)], CGColor(red: 0.20, green: 0.38, blue: 0.60, alpha: 1))
        ctx.setStrokeColor(CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1))
        for (a, b) in CourtKeypoint.lines.dropLast() {
            ctx.setLineWidth(3)
            ctx.strokeLineSegments(between: [pt(a.x, a.y), pt(b.x, b.y)])
        }
        let P = Court.postX
        fill([pt(-P, 0), pt(P, 0), pt(P, 0, Court.netHeightPost), pt(0, 0, Court.netHeightCentre), pt(-P, 0, Court.netHeightPost)],
             CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 0.55))
        ctx.strokeLineSegments(between: [pt(-P, 0, Court.netHeightPost), pt(0, 0, Court.netHeightCentre), pt(0, 0, Court.netHeightCentre), pt(P, 0, Court.netHeightPost)])
    }
}
