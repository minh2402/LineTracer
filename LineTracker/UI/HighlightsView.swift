import AVKit
import SwiftUI

/// Pick moments, make one captioned clip from them, then watch and share it.
struct HighlightsView: View {
    let match: MatchAnalysis
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var kind: HighlightKind = .serves
    @State private var who: CourtEnd?
    @State private var skipped: Set<String> = []
    @State private var progress: Double?
    @State private var work: Task<Void, Never>?
    @State private var result: URL?
    @State private var player: AVPlayer?
    @State private var error: String?

    private var moments: [Highlight] { match.highlights(kind, by: who, speed: settings.speed) }
    private var chosen: [Highlight] { moments.filter { !skipped.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if let player, let result {
                    Section {
                        VideoPlayer(player: player)
                            .aspectRatio(match.calibration.imageWidth / match.calibration.imageHeight, contentMode: .fit)
                            .listRowInsets(EdgeInsets())
                        ShareLink(item: result) { Label("Share or save the clip", systemImage: "square.and.arrow.up") }
                    }
                }
                Section {
                    Picker("Moments", selection: $kind) { ForEach(HighlightKind.allCases) { Text($0.label).tag($0) } }
                    Picker("Player", selection: $who) {
                        Text("Both").tag(CourtEnd?.none)
                        Text("Near").tag(CourtEnd?.some(.near))
                        Text("Far").tag(CourtEnd?.some(.far))
                    }
                }
                .disabled(progress != nil)
                Section {
                    if moments.isEmpty { Text("Nothing to show for this choice.").foregroundStyle(.secondary) }
                    ForEach(moments) { h in
                        Toggle(isOn: Binding(get: { !skipped.contains(h.id) }, set: { on in if on { skipped.remove(h.id) } else { skipped.insert(h.id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.caption).font(.headline)
                                Text("at \(timecode(h.start)), \(Int(h.duration.rounded())) s").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    if kind != .rallies { Text("Shots that landed out, and speeds the app is unsure of, are left out.") }
                }
                .disabled(progress != nil)
            }
            .safeAreaInset(edge: .bottom) { makeBar }
            .navigationTitle("Highlights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Couldn't make the clip", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .onChange(of: chosen) { clear() }
        .onDisappear { work?.cancel(); player?.pause() }
    }

    @ViewBuilder private var makeBar: some View {
        Group {
            if let p = progress {
                HStack(spacing: 14) {
                    ProgressView(value: p)
                    Button("Stop") { work?.cancel() }
                }
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            } else if result == nil {
                Button { make() } label: {
                    Text(chosen.isEmpty ? "Choose at least one" : "Make clip (\(Int(chosen.map(\.duration).reduce(0, +).rounded())) s)").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(chosen.isEmpty)
            }
        }
        .padding(.horizontal).padding(.bottom, 8)
    }

    /// A clip that no longer matches the choices is misleading, so drop it.
    private func clear() {
        player?.pause()
        player = nil
        result = nil
    }

    private func make() {
        clear()
        progress = 0
        let clips = chosen, video = MatchStore.videoURL(match.videoFileName)
        let name = "\(match.title) \(kind.label.lowercased())".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".mp4")
        work = Task {
            defer { progress = nil }
            do {
                try await HighlightExporter.export(video: video, clips: clips, to: out) { p in if progress != nil { progress = p } }
                result = out
                let p = AVPlayer(url: out)
                player = p
                p.play()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
