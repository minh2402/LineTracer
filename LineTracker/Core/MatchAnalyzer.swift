import Foundation

/// Remembers fitted shots within one rally, so trying other readings only re-fits what changed.
final class FitCache {
    struct Key: Hashable {
        var hit: Int, bounce: Int?, bounceX: Double?, bounceY: Double?
        var end: Int, next: Bool
        var startX: Double?, startY: Double?, startZ: Double?
        var serve: Bool
    }
    var found: [Key: (shot: Shot?, nextStart: Vec3?)] = [:]
}

/// Everything after ball detection: track -> rallies -> hits and bounces -> fitted shots.
/// Pure Swift (no Apple frameworks) so it can be unit-tested. Mirrors analyse/build_shots in the reference.
struct MatchAnalyzer {
    var fps: Double
    var imageWidth: Double
    var calibration: CourtCalibration
    var rules: ShotRules = .default
    var eventConfig = EventConfig()
    /// A gap this long with no ball ends a rally.
    var rallyGapS = 1.5
    var minRallyS = 0.6
    /// Turn off only to compare: see RallyCleaner.
    var removesImpossibleShots = true

    struct Result {
        var points: [Vec2?]
        var events: [BallEvent]
        var shots: [Shot]
        var rallies: Int
    }

    func analyse(detections: [[Vec2]], progress: ((Double) -> Void)? = nil) -> Result {
        let cfg = TrackerConfig(fps: fps, width: imageWidth)
        var pts = BallTracker.track(detections, config: cfg)
        pts = BallTracker.removeOutliers(pts, fps: fps, thresholdPx: cfg.outlierPx)

        let segments = rallySegments(pts)
        var events: [BallEvent] = []
        var shots: [Shot] = []
        var rallyNumber = 0
        for (n, seg) in segments.enumerated() {
            let sub = Array(pts[seg])
            let ev = EventDetector.detect(points: sub, fps: fps, camera: calibration.camera, config: eventConfig)
            let fits = FitCache()
            let build = { (e: [BallEvent]) in buildShots(points: sub, events: e, rally: rallyNumber + 1, fits: fits) }
            let real = withoutTosses(ev)
            let clean = removesImpossibleShots
                ? RallyCleaner(fps: fps, imageWidth: imageWidth, build: build, ball: { sub.indices.contains($0) ? sub[$0] : nil }).clean(real)
                : (events: real, shots: build(real))
            let shifted = clean.events.map { e -> BallEvent in var e = e; e.frame += seg.lowerBound; return e }
            let segShots = clean.shots.enumerated().map { k, s -> Shot in
                var s = s
                s.index = shots.count + 1 + k
                s.hitFrame += seg.lowerBound
                s.bounceFrame = s.bounceFrame.map { $0 + seg.lowerBound }
                s.hitTime = Double(s.hitFrame) / fps
                return s
            }
            if !segShots.isEmpty { rallyNumber += 1 }
            events += shifted
            shots += segShots
            progress?(Double(n + 1) / Double(max(segments.count, 1)))
        }
        return Result(points: pts, events: events, shots: shots, rallies: rallyNumber)
    }

    /// Frame ranges where the ball was followed with no long gap.
    func rallySegments(_ pts: [Vec2?]) -> [Range<Int>] {
        let gap = Int(rallyGapS * fps)
        var out: [Range<Int>] = []
        var start: Int?
        var last = -1
        for (i, p) in pts.enumerated() where p != nil {
            if let s = start, i - last > gap {
                if Double(last - s) >= minRallyS * fps { out.append(s..<(last + 1)) }
                start = i
            } else if start == nil {
                start = i
            }
            last = i
        }
        if let s = start, Double(last - s) >= minRallyS * fps { out.append(s..<(last + 1)) }
        return out
    }

    /// The ball toss before a serve looks like a hit (the ball leaves the hand). Drop it, or it is listed as a
    /// shot and the real serve is no longer the first hit of the rally.
    func withoutTosses(_ events: [BallEvent]) -> [BallEvent] {
        let hits = events.indices.filter { events[$0].kind == .hit }
        var tosses = Set<Int>()
        var last: Int?
        for (a, k) in hits.enumerated() {
            let afterPause = last.map { Double(events[k].frame - events[$0].frame) > 3 * fps } ?? true
            if afterPause, a + 1 < hits.count, isToss(from: k, to: hits[a + 1], events: events) { tosses.insert(k) } else { last = k }
        }
        return events.indices.filter { !tosses.contains($0) }.map { events[$0] }
    }

    /// A toss: no bounce, under 1.2 s, and the ball is struck behind a baseline within about 3 m of where it left the hand.
    private func isToss(from k: Int, to next: Int, events: [BallEvent]) -> Bool {
        let a = events[k], b = events[next], cam = calibration.camera
        guard Double(b.frame - a.frame) < 1.2 * fps, !events[k..<next].contains(where: { $0.kind == .bounce }),
              let contact = cam.rayHitsPlane(b.uv, z: 2.6), abs(contact.y) > Court.halfLength - 1.5 else { return false }
        let pxPerMetre = cam.focal / max(cam.project(contact).depth, 1)
        return a.uv.distance(to: b.uv) < 3 * pxPerMetre
    }

    /// Shots are fitted in order. The flight after each bounce is fitted too, and where it reaches
    /// the next hit gives that shot a start point, which pins down how far away the hitter is.
    /// Frames and times count from the first point given.
    func buildShots(points pts: [Vec2?], events: [BallEvent], rally: Int, fits: FitCache = FitCache()) -> [Shot] {
        let cam = calibration.camera
        var shots: [Shot] = []
        let hits = events.indices.filter { events[$0].kind == .hit }
        var startPrior: Vec3?
        for (a, k) in hits.enumerated() {
            let e = events[k]
            let endFrame = a + 1 < hits.count ? events[hits[a + 1]].frame : pts.count
            let bounce = events[(k + 1)...].first { $0.kind == .bounce && $0.frame < endFrame }
            let last = bounce?.frame ?? (endFrame - 1)
            var frames = (e.frame + 1)...max(e.frame + 1, last)
            if frames.upperBound >= pts.count { frames = (e.frame + 1)...max(e.frame + 1, pts.count - 1) }
            var useFrames = frames.filter { $0 < pts.count && pts[$0] != nil }
            if bounce == nil { useFrames = useFrames.filter { $0 < endFrame - 2 } }
            let prior = startPrior
            startPrior = nil
            if useFrames.count < 5 { continue }

            let t0 = Double(e.frame) / fps
            let obs = useFrames.map { Observation(t: Double($0) / fps - t0, uv: pts[$0]!) }
            let tb = bounce.map { Double($0.frame) / fps - t0 }
            var priorH = 1.0
            let G = cam.rayHitsPlane(e.uv, z: 2.6)
            let longPause = a == 0 || Double(e.frame - events[hits[a - 1]].frame) > 3 * fps
            let isServe = prior == nil && G != nil && abs(G!.y) > Court.halfLength - 1.5 && longPause
            if isServe { priorH = 2.6 }

            let key = FitCache.Key(hit: e.frame, bounce: bounce?.frame, bounceX: bounce?.uv.x, bounceY: bounce?.uv.y, end: endFrame,
                                   next: a + 1 < hits.count, startX: prior?.x, startY: prior?.y, startZ: prior?.z, serve: isServe)
            if let known = fits.found[key] {
                startPrior = known.nextStart
                if var s = known.shot { s.id = UUID(); s.index = shots.count + 1; shots.append(s) }
                continue
            }
            guard let fit = ShotFitter.fitShot(camera: cam, obs: obs, tBounce: tb, uvBounce: bounce?.uv,
                                               hitHeightPrior: priorH, startPrior: prior) else {
                fits.found[key] = (nil, nil)
                continue
            }
            let f = ShotFitter.features(fit)

            var reboundDeg: Double?
            if let b = bounce {
                let tbb = Double(b.frame) / fps
                let rFrames = ((b.frame + 1)..<max(b.frame + 1, endFrame - 1)).filter { $0 < pts.count && pts[$0] != nil }
                let robs = rFrames.map { Observation(t: Double($0) / fps - tbb, uv: pts[$0]!) }
                if let rb = ShotFitter.fitRebound(camera: cam, obs: robs, bounce: f.bounce) {
                    reboundDeg = rb.angleDeg
                    if a + 1 < hits.count {
                        let tNext = Double(events[hits[a + 1]].frame) / fps - tbb
                        if tNext > 0 && tNext < 2.5 {
                            startPrior = FlightModel.integrate(p0: rb.bounce, v0: rb.v, cl: rb.cl, times: [tNext])[0].p
                        }
                    }
                }
            }

            let type = rules.classify(apexM: f.apexM, launchDeg: f.launchDeg, cl: f.cl, netClearanceM: f.netClearanceM)
            let confidence: Confidence
            let flight = obs.last!.t - obs.first!.t
            if fit.rmsPx < 3 * (imageWidth / 3840) + 1.5 && fit.hasBounce && flight > 0.2 { confidence = .high }
            else if fit.rmsPx < 8 * (imageWidth / 3840) + 2 { confidence = .medium }
            else { confidence = .low }

            shots.append(Shot(index: shots.count + 1, rally: rally,
                              hitFrame: e.frame, bounceFrame: bounce.map(\.frame),
                              hitTime: Double(e.frame) / fps, type: type, isServe: isServe,
                              hitter: f.start.y < 0 ? .near : .far,
                              speedMph: f.speedMph, averageMph: f.averageMph, apexM: f.apexM,
                              netClearanceM: f.netClearanceM, launchDeg: f.launchDeg, liftCoefficient: f.cl,
                              contactHeightM: f.contactHeightM, start: f.start, bounce: fit.hasBounce ? f.bounce : nil,
                              reboundDeg: reboundDeg, fitErrorPx: fit.rmsPx, confidence: confidence, path: f.path))
            fits.found[key] = (shots.last, startPrior)
        }
        return shots
    }
}
