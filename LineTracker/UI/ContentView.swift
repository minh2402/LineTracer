import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video picked from Photos, copied into the app.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = try MatchStore.importVideo(from: received.file)
            return PickedMovie(url: copy)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: MatchStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var router: Router
    @State private var showRecorder = false
    @State private var showSettings = false
    @State private var showGuide = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false
    @State private var importError: String?
    @State private var matchToDelete: MatchAnalysis?
    @State private var videoToDelete: PendingVideo?

    var body: some View {
        NavigationStack(path: $router.path) {
            AdaptivePanes(ratio: 0.45) {
                List { captureSection }
            } secondary: {
                List { pendingSection; matchesSection }
            } compact: {
                List { captureSection; pendingSection; matchesSection }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("LineTracker")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .calibrate(let url): CalibrationView(videoURL: url)
                case .analyse(let id): AnalysisRunView(requestID: id)
                case .match(let id): MatchView(matchID: id)
                case .progress: ProgressScreen()
                }
            }
            .alert("Couldn't import the video", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(importError ?? "") }
        }
        .fullScreenCover(isPresented: $showRecorder) {
            RecordView { url in
                showRecorder = false
                if let url { router.path.append(.calibrate(url)) }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showGuide) { FilmingGuideView() }
        .confirmationDialog("Delete this match and its video?", isPresented: Binding(get: { matchToDelete != nil }, set: { if !$0 { matchToDelete = nil } }),
                            titleVisibility: .visible, presenting: matchToDelete) { m in
            Button("Delete", role: .destructive) { store.delete(m, deleteVideo: true) }
        }
        .confirmationDialog("Delete this video?", isPresented: Binding(get: { videoToDelete != nil }, set: { if !$0 { videoToDelete = nil } }),
                            titleVisibility: .visible, presenting: videoToDelete) { v in
            Button("Delete", role: .destructive) { store.deletePending(v) }
        }
        .onChange(of: router.path) { _, path in if path.isEmpty { store.refreshPending() } }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            importing = true
            Task {
                defer { importing = false; pickerItem = nil }
                do {
                    if let movie = try await item.loadTransferable(type: PickedMovie.self) {
                        router.path.append(.calibrate(movie.url))
                    }
                } catch {
                    importError = error.localizedDescription
                }
            }
        }
    }

    @ViewBuilder private var captureSection: some View {
        Section {
            Button { showRecorder = true } label: { RecordCard() }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets())
            PhotosPicker(selection: $pickerItem, matching: .videos, preferredItemEncoding: .current) {
                Label(importing ? "Importing…" : "Analyse a video from Photos", systemImage: "photo.on.rectangle")
            }
            .disabled(importing)
            Button { showGuide = true } label: { Label("Filming guide", systemImage: "questionmark.circle") }
        } footer: {
            Text("Put the phone high on a back corner, sideways, with the whole court and some space above it in view.")
        }
    }

    @ViewBuilder private var pendingSection: some View {
        if !store.pending.isEmpty {
            Section("Not analysed yet") {
                ForEach(store.pending) { v in
                    NavigationLink(value: Route.calibrate(v.url)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(v.isRecording ? "Recorded video" : "Imported video").font(.headline)
                            Text("\(v.date.formatted(date: .abbreviated, time: .shortened)) · \(v.bytes.formatted(.byteCount(style: .file)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions { Button("Delete") { videoToDelete = v }.tint(.red) }
                }
            }
        }
    }

    private var matchesSection: some View {
        Section("Your matches") {
            if store.matches.isEmpty {
                Text("No matches yet. Record one, or pick a video you already have.").foregroundStyle(.secondary)
            }
            if !store.matches.isEmpty {
                NavigationLink(value: Route.progress) { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
            }
            ForEach(store.matches) { m in
                NavigationLink(value: Route.match(m.id)) { MatchRow(match: m) }
                    .swipeActions { Button("Delete") { matchToDelete = m }.tint(.red) }
            }
        }
    }
}

/// The main action on the home screen: a court seen from the filming corner.
private struct RecordCard: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.court
            CourtGuide().stroke(.white.opacity(0.4), lineWidth: 1.5)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .offset(y: 14)
            Label("Record a match", systemImage: "video.fill")
                .font(.title3.bold()).foregroundStyle(.black)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.ball, in: Capsule())
                .padding(16)
        }
        .frame(height: 170)
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension Color {
    /// Hard-court blue and optic yellow, the two colours of the app icon.
    static let court = Color(red: 0.10, green: 0.29, blue: 0.53)
    static let ball = Color(red: 0.84, green: 0.95, blue: 0.24)
}

struct MatchRow: View {
    let match: MatchAnalysis
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(match.title).font(.headline)
            HStack(spacing: 12) {
                Text(match.createdAt, style: .date)
                Text("\(match.shots.count) shots")
                if let s = match.fastestServeMph { Text("serve \(settings.speed(s))") }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}
