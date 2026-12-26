import SwiftUI

struct AnalysisRunView: View {
    let requestID: UUID
    @EnvironmentObject var router: Router
    @EnvironmentObject var store: MatchStore
    @EnvironmentObject var settings: AppSettings
    @StateObject private var job = AnalysisJob()
    @State private var started = Date()

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            switch job.stage {
            case .failed(let msg):
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text(msg).multilineTextAlignment(.center)
            case .cancelled:
                Text("Stopped.")
            default:
                ProgressView(value: job.progress).progressViewStyle(.linear).padding(.horizontal, 40)
                Text(job.stage == .analysing ? "Finding hits and bounces, fitting each shot…" :
                        "Looking for the ball: frame \(job.framesDone) of about \(job.framesTotal)")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let left = timeLeft { Text(left).font(.callout.monospacedDigit()) }
                Text("Keep the app open. A one-hour match takes a while; plug the phone in.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Stop", role: .destructive) { job.cancel() }
            }
            Spacer()
        }
        .padding()
        .navigationTitle("Analysing")
        .navigationBarBackButtonHidden(job.stage == .detecting || job.stage == .analysing)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            guard job.stage == .idle, let r = router.requests[requestID] else { return }
            started = Date()
            job.start(videoURL: r.videoURL, title: r.title, fps: r.fps, calibration: r.calibration, settings: settings.snapshot)
        }
        .onDisappear { job.cancel(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: job.stage) { _, s in
            if s == .done, var m = job.result {
                m.mode = router.requests[requestID]?.mode
                store.save(m)
                router.requests[requestID] = nil
                router.showMatch(m.id)
            }
        }
    }

    private var timeLeft: String? {
        let spent = Date().timeIntervalSince(started)
        guard job.stage == .detecting, spent > 5, job.progress > 0.01 else { return nil }
        let left = spent * (1 - job.progress) / job.progress
        return left < 60 ? "Less than a minute left" : "About \(Int((left / 60).rounded(.up))) min left"
    }
}
