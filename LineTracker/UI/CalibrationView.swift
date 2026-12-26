import SwiftUI

/// Tap the court corners on a still frame. The app then knows where the camera is and
/// how pixels map to metres on the court.
struct CalibrationView: View {
    let videoURL: URL
    @EnvironmentObject var router: Router
    @EnvironmentObject var settings: AppSettings

    @State private var image: CGImage?
    @State private var imageSize = CGSize(width: 1920, height: 1080)
    @State private var duration = 1.0
    @State private var frameTime = 1.0
    @State private var detectedFPS = 60.0
    @State private var fps = 60.0
    @State private var title = ""
    @State private var taps: [CourtKeypoint: Vec2] = [:]
    @State private var target: CourtKeypoint? = CourtKeypoint.required.first
    @State private var dragging: CourtKeypoint?
    @State private var calibration: CourtCalibration?
    @State private var error: String?
    @State private var recordingInfo: RecordingInfo?
    @State private var loadError: String?

    /// Remembered, because most people play the same kind of match.
    @AppStorage("court.mode") private var mode: CourtMode = .singles
    private let fpsChoices: [Double] = [30, 60, 120, 240]

    var body: some View {
        AdaptivePanes(ratio: 0.62) {
            VStack(spacing: 10) {
                instructions.frame(maxWidth: .infinity, alignment: .leading)
                courtFrame
                scrubber
                Spacer(minLength: 0)
            }
            .padding()
        } secondary: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { controls }.padding()
            }
        } compact: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    instructions
                    courtFrame
                    scrubber
                    controls
                }
                .padding()
            }
        }
        .navigationTitle("Mark the court")
        .navigationBarTitleDisplayMode(.inline)
        .task { await setup() }
        .alert("Couldn't open the video", isPresented: Binding(get: { loadError != nil }, set: { if !$0 { loadError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(loadError ?? "") }
    }

    private var defaultTitle: String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return "Match \(f.string(from: Date()))"
    }

    // MARK: pieces

    private var courtFrame: some View {
        frameView
            .aspectRatio(imageSize.width / imageSize.height, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var scrubber: some View {
        if duration > 2 {
            HStack {
                Image(systemName: "film")
                Slider(value: $frameTime, in: 0...max(duration - 0.1, 0.1), onEditingChanged: { editing in
                    if !editing { Task { await loadFrame() } }
                })
                .accessibilityLabel("Video position")
            }
            .font(.caption)
        }
    }

    @ViewBuilder private var controls: some View {
        pointsList
        Divider()
        details
        if let e = error { Text(e).font(.callout).foregroundStyle(.red) }
        if let c = calibration { calibrationSummary(c) }
        Button {
            guard let c = calibration else { return }
            router.startAnalysis(AnalysisRequest(videoURL: videoURL, title: title.isEmpty ? defaultTitle : title, fps: fps, calibration: c, mode: mode))
        } label: {
            Label("Analyse match", systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(calibration == nil)
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = target {
                Text("Tap: \(t.instruction)").font(.headline)
                Text("\"Near\" is the baseline closest to the phone. Left and right are as you look from the phone. Drag a dot to fine-tune it; a magnifier appears while you drag.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Check the blue lines sit on the court lines.").font(.headline)
                Text("Add net posts or service-line points if they don't. More points give a better fit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var frameView: some View {
        GeometryReader { geo in
            let s = geo.size.width / imageSize.width
            ZStack(alignment: .topLeading) {
                if let img = image {
                    Image(decorative: img, scale: 1).resizable().frame(width: geo.size.width, height: geo.size.height)
                } else {
                    Rectangle().fill(.gray.opacity(0.3)).overlay(ProgressView())
                }
                if let c = calibration {
                    CourtOverlay(calibration: c, scale: s).stroke(.cyan, lineWidth: 1.5)
                }
                ForEach(Array(taps.keys), id: \.self) { k in
                    let p = taps[k]!
                    handle(k, at: CGPoint(x: CGFloat(p.x) * s, y: CGFloat(p.y) * s), scale: s)
                }
                if let d = dragging, let p = taps[d], let img = image {
                    Loupe(image: img, imageSize: imageSize, point: p, displayScale: s)
                        .position(x: CGFloat(p.x) * s < geo.size.width / 2 ? geo.size.width - 70 : 70, y: 70)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { loc in
                guard let t = target else { return }
                taps[t] = Vec2(Double(loc.x / s), Double(loc.y / s))
                advanceTarget()
                recalibrate()
            }
        }
    }

    private func handle(_ k: CourtKeypoint, at pt: CGPoint, scale s: CGFloat) -> some View {
        ZStack {
            Circle().stroke(.yellow, lineWidth: 2).frame(width: 22, height: 22)
            Circle().fill(.yellow).frame(width: 4, height: 4)
            Text(k.shortName).font(.system(size: 9, weight: .bold)).foregroundStyle(.yellow).offset(y: -18)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .position(pt)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { v in
                    dragging = k
                    // move relative to where the finger started, so the finger does not hide the dot
                    let start = taps[k] ?? Vec2(Double(pt.x / s), Double(pt.y / s))
                    let base = dragStart[k] ?? start
                    if dragStart[k] == nil { dragStart[k] = start }
                    let dx = Double(v.translation.width / s) * 0.5, dy = Double(v.translation.height / s) * 0.5
                    let maxX = Double(imageSize.width), maxY = Double(imageSize.height)
                    taps[k] = Vec2(min(max(base.x + dx, 0.0), maxX), min(max(base.y + dy, 0.0), maxY))
                }
                .onEnded { _ in
                    dragging = nil
                    dragStart[k] = nil
                    recalibrate()
                }
        )
    }

    @State private var dragStart: [CourtKeypoint: Vec2] = [:]

    private var pointsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Points: \(taps.count)").font(.subheadline.bold())
                Spacer()
                Menu("Add a point") {
                    ForEach(CourtKeypoint.optional.filter { taps[$0] == nil }) { k in
                        Button(k.instruction) { target = k }
                    }
                }
                .disabled(taps.count < 4)
                Button("Start over", role: .destructive) {
                    taps = [:]; calibration = nil; target = CourtKeypoint.required.first; error = nil
                }
            }
            .font(.caption)
            if taps.count >= 4 {
                Text("Tap a point's name to place it again.").font(.caption2).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(CourtKeypoint.allCases.filter { taps[$0] != nil }) { k in
                            Button(k.instruction) { target = k }
                                .font(.caption2).buttonStyle(.bordered)
                                .tint(target == k ? .yellow : .gray)
                        }
                    }
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Title (optional)", text: $title).textFieldStyle(.roundedBorder)
            HStack {
                Text("Match")
                Picker("Match", selection: $mode) { ForEach(CourtMode.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented)
            }
            HStack {
                Text("Filmed at (fps)")
                Picker("Frame rate", selection: $fps) {
                    ForEach(fpsChoices, id: \.self) { Text("\(Int($0))").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Text("The file says \(Int(detectedFPS.rounded())) fps. Slow-motion clips exported from Photos can report a lower rate than they were filmed at; pick the rate you filmed at, or every speed will be wrong.")
                .font(.caption2).foregroundStyle(.secondary)
            if let info = recordingInfo, let fov = info.horizontalFOV {
                Text(String(format: "Recorded in LineTracker with the %@ lens (%.0f° field of view). That value is used for calibration.", info.lens == "wide" ? "1×" : "0.5×", fov))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func calibrationSummary(_ c: CourtCalibration) -> some View {
        let fov = c.camera.horizontalFOV(width: c.imageWidth)
        let C = c.camera.centre
        let rel = c.rmsErrorPx / c.imageWidth
        return VStack(alignment: .leading, spacing: 4) {
            Label(rel < 0.003 ? "Good fit" : (rel < 0.008 ? "Fair fit: check the corners" : "Poor fit: the points don't match a court"),
                  systemImage: rel < 0.003 ? "checkmark.seal" : "exclamationmark.triangle")
                .foregroundStyle(rel < 0.003 ? .green : .orange).font(.subheadline.bold())
            Text(String(format: "Camera about %.1f m high, %.1f m behind the near baseline, %.1f m to the side. Lens %.0f°. Point error %.1f px.",
                        C.z, -Court.halfLength - C.y, abs(C.x), fov, c.rmsErrorPx))
                .font(.caption).foregroundStyle(.secondary)
            if C.z < 1.5 {
                Text("The phone looks low. Higher (2.5–4 m) makes speed and height more accurate.").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    // MARK: logic

    private func advanceTarget() {
        target = CourtKeypoint.required.first { taps[$0] == nil }
    }

    private func recalibrate() {
        guard taps.count >= 4, CourtKeypoint.required.allSatisfy({ taps[$0] != nil }) else { calibration = nil; return }
        do {
            let fov = recordingInfo?.horizontalFOV
            calibration = try CourtCalibration.calibrate(taps: taps, width: imageSize.width, height: imageSize.height, knownHorizontalFOV: fov)
            error = nil
        } catch {
            calibration = nil
            self.error = error.localizedDescription
        }
    }

    private func setup() async {
        do {
            let info = try await VideoFrameReader.info(url: videoURL)
            imageSize = info.size
            duration = info.duration
            detectedFPS = info.fps
            recordingInfo = MatchStore.recordingInfo(for: videoURL)
            let guess = recordingInfo?.fps ?? info.fps
            fps = fpsChoices.min { abs($0 - guess) < abs($1 - guess) } ?? 60
            frameTime = min(1, duration / 2)
            // a recorded FOV only applies if the frame size matches what was recorded
            if let r = recordingInfo, abs(r.width - info.size.width) > 1 { recordingInfo?.horizontalFOV = nil }
            await loadFrame()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadFrame() async {
        do { image = try await VideoFrameReader.still(url: videoURL, at: frameTime) } catch { loadError = error.localizedDescription }
    }
}

/// Court lines projected into the frame (display coordinates).
struct CourtOverlay: Shape {
    let calibration: CourtCalibration
    let scale: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        for (a, b) in CourtKeypoint.lines {
            // sample along the line so parts outside the view are still drawn sensibly
            var started = false
            for k in 0...20 {
                let t = Double(k) / 20
                let w = Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
                guard let uv = calibration.imagePoint(court: w) else { started = false; continue }
                let pt = CGPoint(x: CGFloat(uv.x) * scale, y: CGFloat(uv.y) * scale)
                if started { p.addLine(to: pt) } else { p.move(to: pt); started = true }
            }
        }
        return p
    }
}

/// Magnified view of the frame around a point, with a crosshair.
struct Loupe: View {
    let image: CGImage
    let imageSize: CGSize
    let point: Vec2
    let displayScale: CGFloat
    var zoom: CGFloat = 4
    var size: CGFloat = 120

    var body: some View {
        let s = displayScale * zoom
        ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1).resizable()
                .frame(width: imageSize.width * s, height: imageSize.height * s)
                .offset(x: size / 2 - CGFloat(point.x) * s, y: size / 2 - CGFloat(point.y) * s)
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white, lineWidth: 2))
        .overlay(
            ZStack {
                Rectangle().fill(.red).frame(width: 1, height: 16)
                Rectangle().fill(.red).frame(width: 16, height: 1)
            }
        )
        .shadow(radius: 4)
        .allowsHitTesting(false)
    }
}
