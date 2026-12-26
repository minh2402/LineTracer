import AVKit
import SwiftUI

struct ShotDetailView: View {
    let matchID: UUID
    let shotID: UUID
    /// Shown beside the shot list, which owns the title.
    var isPane = false
    var remove: (Shot) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: MatchStore
    @EnvironmentObject var settings: AppSettings
    @State private var player: AVPlayer?
    @State private var showOverlay = true

    private var match: MatchAnalysis? { store.matches.first { $0.id == matchID } }
    private var shot: Shot? { match?.shots.first { $0.id == shotID } }

    var body: some View {
        if let m = match, let s = shot {
            if isPane {
                content(m, s)
            } else {
                content(m, s).navigationTitle("Shot \(s.index)").navigationBarTitleDisplayMode(.inline)
            }
        } else {
            Text("Shot not found.").foregroundStyle(.secondary)
        }
    }

    private func content(_ m: MatchAnalysis, _ s: Shot) -> some View {
        Group {
            if isPane {
                List { video(m, s); facts(m, s) }
            } else {
                AdaptivePanes(ratio: 0.55) {
                    List { video(m, s) }
                } secondary: {
                    List { facts(m, s) }
                } compact: {
                    List { video(m, s); facts(m, s) }
                }
                .background(Color(.systemGroupedBackground))
            }
        }
        .onChange(of: shotID) { replay(m, s, rate: 1) }
        .onAppear {
            if player == nil {
                let p = AVPlayer(url: MatchStore.videoURL(m.videoFileName))
                player = p
                p.seek(to: CMTime(seconds: max(0, s.seekTime - 0.6), preferredTimescale: 600))
            }
        }
        .onDisappear { player?.pause() }
    }

    private func video(_ m: MatchAnalysis, _ s: Shot) -> some View {
        Section {
            ZStack {
                if let p = player {
                    VideoPlayer(player: p)
                } else {
                    Rectangle().fill(.black)
                }
                if showOverlay {
                    GeometryReader { geo in
                        FlightOverlay(shot: s, calibration: m.calibration, viewSize: geo.size)
                    }
                    .allowsHitTesting(false)
                }
            }
            .aspectRatio(m.calibration.imageWidth / m.calibration.imageHeight, contentMode: .fit)
            .listRowInsets(EdgeInsets())
            HStack {
                Button("Replay") { replay(m, s, rate: 1) }
                Spacer()
                Button("Slow ¼×") { replay(m, s, rate: 0.25) }
                Spacer()
                Toggle("Path", isOn: $showOverlay).fixedSize()
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder private func facts(_ m: MatchAnalysis, _ s: Shot) -> some View {
        Section("Shot") {
            row("Type", s.isServe ? "Serve · \(s.type.label)" : s.type.label)
            if s.typeIsManual == true { Text("You set this type by hand.").font(.caption).foregroundStyle(.secondary) }
            Menu("Wrong type? Change it") {
                ForEach(ShotType.allCases) { t in Button(t.label) { setType(m, s, t) } }
            }
            Button("Not a real shot", role: .destructive) {
                remove(s)
                if !isPane { dismiss() }
            }
            row("Speed off the racquet", settings.speed(s.speedMph))
            row("Average speed to the bounce", settings.speed(s.averageMph))
            row("Highest point", String(format: "%.1f m", s.apexM))
            row("Over the net by", s.netClearanceM.map { String(format: "%.2f m", $0) } ?? "–")
            row("Launch angle", String(format: "%.0f°", s.launchDeg))
            row("Spin estimate", spinText(s.liftCoefficient))
            row("Contact height", String(format: "%.1f m", s.contactHeightM))
            if let r = s.reboundDeg { row("Bounce angle (after)", String(format: "%.0f°", r)) }
            if let b = s.bounce {
                row("Landed", String(format: "%@, %.1f m from the net", (m.isIn(s) ?? false) ? "in" : "out", abs(b.y)))
            }
            row("Hitter", s.hitter.label)
            row("Confidence", "\(s.confidence.label) (path fits the video within \(String(format: "%.1f", s.fitErrorPx)) px)")
        }

        Section("On the court") {
            CourtDiagramView(shots: [s], mode: m.courtMode, highlight: s.id).frame(height: 300).listRowInsets(EdgeInsets())
        }

        Section {
            Text("Speed and height come from fitting a ball flight (gravity, air drag and spin lift) to where the ball appears in each frame, with the court corners giving the scale. One fixed camera can't see spin directly: the app infers it from how fast the ball dips (topspin) or floats (slice) compared with gravity alone. Treat numbers as estimates, typically within about 5–15% at 120 fps when the shot has a clear bounce.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func spinText(_ cl: Double) -> String {
        switch cl {
        case 0.25...: return String(format: "heavy topspin (%.2f)", cl)
        case 0.10..<0.25: return String(format: "topspin (%.2f)", cl)
        case -0.05..<0.10: return String(format: "little spin (%.2f)", cl)
        case -0.15 ..< -0.05: return String(format: "backspin (%.2f)", cl)
        default: return String(format: "heavy backspin (%.2f)", cl)
        }
    }

    private func replay(_ m: MatchAnalysis, _ s: Shot, rate: Float) {
        guard let p = player else { return }
        p.seek(to: CMTime(seconds: max(0, s.seekTime - 0.6), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            p.rate = rate
        }
    }

    private func setType(_ m: MatchAnalysis, _ s: Shot, _ t: ShotType) {
        var copy = m
        if let i = copy.shots.firstIndex(where: { $0.id == s.id }) {
            copy.shots[i].type = t
            copy.shots[i].typeIsManual = true
            store.save(copy)
        }
    }
}

/// The fitted flight and the court, drawn over the video.
struct FlightOverlay: View {
    let shot: Shot
    let calibration: CourtCalibration
    let viewSize: CGSize

    var body: some View {
        Canvas { ctx, size in
            let sx = size.width / CGFloat(calibration.imageWidth)
            let sy = size.height / CGFloat(calibration.imageHeight)
            func pt(_ uv: Vec2) -> CGPoint { CGPoint(x: CGFloat(uv.x) * sx, y: CGFloat(uv.y) * sy) }
            var court = Path()
            for (a, b) in CourtKeypoint.lines {
                guard let ua = calibration.imagePoint(court: a), let ub = calibration.imagePoint(court: b) else { continue }
                court.move(to: pt(ua)); court.addLine(to: pt(ub))
            }
            ctx.stroke(court, with: .color(.cyan.opacity(0.5)), lineWidth: 1)
            var flight = Path()
            var started = false
            for p in shot.path {
                let r = calibration.camera.project(p)
                guard r.depth > 0 else { started = false; continue }
                if started { flight.addLine(to: pt(r.uv)) } else { flight.move(to: pt(r.uv)); started = true }
            }
            ctx.stroke(flight, with: .color(shot.type.color), lineWidth: 2.5)
            if let b = shot.bounce, let ub = calibration.imagePoint(court: b) {
                let q = pt(ub)
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - 7, y: q.y - 4, width: 14, height: 8)), with: .color(.yellow), lineWidth: 2)
            }
        }
    }
}
