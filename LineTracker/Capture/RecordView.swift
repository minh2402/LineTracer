import SwiftUI

struct RecordView: View {
    /// Called with the recorded file, or nil if the user closed the recorder.
    let onDone: (URL?) -> Void

    @StateObject private var recorder = CameraRecorder()
    @State private var hasFold = false
    @AppStorage("record.lens") private var lens: CameraRecorder.Lens = .wide
    @AppStorage("record.mode") private var mode: CameraRecorder.Mode = .hd120
    @AppStorage("record.sound") private var sound = false
    @AppStorage("record.lockExposure") private var lockExposure = true

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            if #available(iOS 27.1, *), hasFold {
                // iPhone Duo: a big picture when flat; picture and controls either side of the fold when half open.
                ArrangementView {
                    preview(showGuide: wide).splitArrangementLayoutRatio(idealHorizontal: 0.82, idealVertical: 0.75)
                } secondary: {
                    GeometryReader { pane in
                        controls(vertical: pane.size.height > pane.size.width).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .arrangementViewStyle(.split)
            } else if wide {
                HStack(spacing: 0) { preview(showGuide: true); controls(vertical: true).frame(width: 150) }
            } else {
                VStack(spacing: 0) { preview(showGuide: false); controls(vertical: false) }
            }
        }
        .detectFold($hasFold)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            recorder.requestAndConfigure(lens: lens, mode: mode)
            if sound { recorder.setSound(true) }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            recorder.stopSession()
        }
        .onChange(of: lens) { _, l in recorder.configure(lens: l, mode: mode) }
        .onChange(of: mode) { _, m in recorder.configure(lens: lens, mode: m) }
        .onChange(of: sound) { _, on in recorder.setSound(on) }
        .onChange(of: recorder.finishedRecording) { _, url in
            if let url { recorder.stopSession(); onDone(url) }
        }
        .statusBarHidden()
    }

    /// The guide only fits a sideways picture.
    private func preview(showGuide: Bool) -> some View {
        ZStack {
            CameraPreview(recorder: recorder)
            if showGuide {
                // the guide sits on the picture itself, which is 16:9 inside this space
                CourtGuide().stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let m = recorder.message {
                Text(m).font(.callout).multilineTextAlignment(.center).padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)).padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func controls(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 14))
        return VStack(spacing: 10) {
            layout {
                Button { recorder.stopSession(); onDone(nil) } label: {
                    Image(systemName: "xmark").font(.title3.bold()).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
                .disabled(recorder.isRecording)
                Spacer(minLength: 0)
                recordButton
                Spacer(minLength: 0)
                options
            }
            if recorder.isRecording {
                Text(timeString(recorder.elapsed)).font(.headline.monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 4).background(.red, in: Capsule())
            } else {
                Text(hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
    }

    private var hint: String {
        let base = "Phone sideways and still, whole court in view."
        guard let m = CameraRecorder.minutesLeft(mode) else { return base }
        return base + (m >= 120 ? " Room for about \(m / 60) h." : " Room for about \(m) min.")
    }

    private var recordButton: some View {
        Button {
            recorder.isRecording ? recorder.stopRecording() : recorder.startRecording(lockExposure: lockExposure)
        } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 74, height: 74)
                RoundedRectangle(cornerRadius: recorder.isRecording ? 6 : 30)
                    .fill(.red).frame(width: recorder.isRecording ? 30 : 60, height: recorder.isRecording ? 30 : 60)
            }
            .opacity(recorder.isConfigured ? 1 : 0.4)
        }
        .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Start recording")
        .disabled(!recorder.isConfigured)
    }

    private var options: some View {
        Menu {
            Picker("Lens", selection: $lens) { ForEach(CameraRecorder.Lens.allCases) { Text($0.label).tag($0) } }
            Picker("Frame rate", selection: $mode) { ForEach(CameraRecorder.Mode.allCases) { Text($0.label).tag($0) } }
            Toggle("Lock exposure while recording", isOn: $lockExposure)
            Toggle("Record sound", isOn: $sound)
        } label: {
            VStack(spacing: 2) {
                Text(lens.label).font(.subheadline.bold())
                Text(mode.label).font(.caption2)
            }
            .padding(.horizontal, 12).padding(.vertical, 8).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .disabled(recorder.isRecording)
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

/// The court as it looks from a good filming spot: 4 m up, 8 m behind the left corner.
/// Helps line up the phone; not used for measuring.
struct CourtGuide: Shape {
    private static let camera: CameraModel = {
        let pos = Vec3(-7, -20, 4), look = Vec3(1, -3, 0)
        let z = (look - pos).normalized, x = z.cross(Vec3(0, 0, 1)).normalized
        let R = Mat3(rows: x, z.cross(x), z)
        return CameraModel(focal: 0.5 / tan(39 * .pi / 180), cx: 0.5, cy: 0.5 * 9 / 16, R: R, t: -(R * pos))
    }()

    func path(in r: CGRect) -> Path {
        var p = Path()
        // the picture is one unit wide; centre it on the rect
        func pt(_ w: Vec2) -> CGPoint {
            let uv = Self.camera.project(Vec3(w.x, w.y, 0)).uv
            return CGPoint(x: r.minX + uv.x * r.width, y: r.midY + (uv.y - 0.5 * 9 / 16) * r.width)
        }
        for (a, b) in CourtKeypoint.lines { p.move(to: pt(a)); p.addLine(to: pt(b)) }
        return p
    }
}
