import SwiftUI

extension ShotType {
    var color: Color {
        switch self {
        case .topspin: return .orange
        case .flat: return .blue
        case .slice: return .purple
        case .lob: return .green
        }
    }
}

/// Results for one match: shots, summary and bounce map. With room, the selected shot's video plays alongside.
struct MatchView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case shots = "Shots", summary = "Summary", map = "Bounce map"
        var id: String { rawValue }
    }

    let matchID: UUID
    @EnvironmentObject var store: MatchStore
    @EnvironmentObject var settings: AppSettings
    @State private var tab: Tab = .shots
    @State private var who: CourtEnd? = nil
    @State private var typeFilter: ShotType? = nil
    @State private var selected: UUID?
    @State private var confirmDelete = false
    @State private var showHighlights = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let m = store.matches.first(where: { $0.id == matchID }) {
            content(m)
        } else {
            ContentUnavailableView("This match was deleted", systemImage: "trash")
        }
    }

    private func content(_ m: MatchAnalysis) -> some View {
        AdaptivePanes(ratio: 0.52) {
            if let id = current(m) {
                ShotDetailView(matchID: m.id, shotID: id, isPane: true) { remove($0, from: m) }
            } else {
                noShots(m)
            }
        } secondary: {
            results(m, selection: Binding(get: { current(m) }, set: { selected = $0 }))
        } compact: {
            results(m, selection: nil)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(m.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showHighlights = true } label: { Label("Make a highlight clip", systemImage: "film.stack") }
                        .disabled(m.shots.isEmpty)
                    Picker(selection: change(m, \.mode, default: .doubles)) {
                        ForEach(CourtMode.allCases) { Text($0.label).tag($0) }
                    } label: { Label("Lines: \(m.courtMode.label)", systemImage: "sportscourt") }
                        .pickerStyle(.menu)
                    Picker(selection: Binding(get: { m.me }, set: { v in var c = m; c.me = v; store.save(c) })) {
                        Text("Not set").tag(CourtEnd?.none)
                        Text("Near end").tag(CourtEnd?.some(.near))
                        Text("Far end").tag(CourtEnd?.some(.far))
                    } label: { Label("You played: \(m.me == nil ? "not set" : m.me == .near ? "near end" : "far end")", systemImage: "person") }
                        .pickerStyle(.menu)
                    if let n = m.removedShots?.count, n > 0 {
                        Button { store.restore(in: m.id) } label: { Label("Put back \(n) removed \(n == 1 ? "shot" : "shots")", systemImage: "arrow.uturn.backward") }
                    }
                    Divider()
                    ShareLink(item: MatchStore.csv(m)) { Label("Export shots (CSV)", systemImage: "tablecells") }
                    Button { reclassify(m) } label: { Label("Re-apply shot rules", systemImage: "arrow.triangle.2.circlepath") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete match", systemImage: "trash") }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $showHighlights) { HighlightsView(match: m) }
        .confirmationDialog("Delete this match and its video?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.delete(m, deleteVideo: true); dismiss() }
        }
    }

    private func change<T>(_ m: MatchAnalysis, _ key: WritableKeyPath<MatchAnalysis, T?>, default d: T) -> Binding<T> {
        Binding(get: { m[keyPath: key] ?? d }, set: { v in var c = m; c[keyPath: key] = v; store.save(c) })
    }

    /// The shot shown beside the list.
    private func current(_ m: MatchAnalysis) -> UUID? {
        m.shots.contains { $0.id == selected } ? selected : m.shots.first?.id
    }

    private func remove(_ s: Shot, from m: MatchAnalysis) {
        // keep the place in the list: move on to the next shot
        if current(m) == s.id, let i = m.shots.firstIndex(where: { $0.id == s.id }) {
            selected = m.shots.indices.contains(i + 1) ? m.shots[i + 1].id : (i > 0 ? m.shots[i - 1].id : nil)
        }
        store.remove(shot: s.id, from: m.id)
    }

    @ViewBuilder private func undoBar(_ m: MatchAnalysis) -> some View {
        if let gone = store.lastRemoval, gone.match == m.id {
            HStack {
                Text("Shot removed")
                Spacer()
                Button("Undo") { store.restore(shot: gone.shot, in: m.id); selected = gone.shot }.bold()
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 6, y: 2)
            .frame(maxWidth: 420)
            .padding(.horizontal).padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: gone) {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled, store.lastRemoval == gone { store.lastRemoval = nil }
            }
        }
    }

    private func results(_ m: MatchAnalysis, selection: Binding<UUID?>?) -> some View {
        let shots = m.shots.filter { who == nil || $0.hitter == who! }
        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                Picker("View", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Player", selection: $who) {
                    Text("Both players").tag(CourtEnd?.none)
                    Text("Near").tag(CourtEnd?.some(.near))
                    Text("Far").tag(CourtEnd?.some(.far))
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.vertical, 8)

            if m.shots.isEmpty {
                noShots(m)
            } else {
                switch tab {
                case .shots: List { ShotListView(match: m, shots: shots, selection: selection) { remove($0, from: m) } }
                case .summary: List { SummaryView(match: m, who: who) }
                case .map: BounceMapView(shots: shots, mode: m.courtMode, typeFilter: $typeFilter, highlight: selection?.wrappedValue)
                }
            }
        }
        // in this pane rather than across both, so it never lands on the fold
        .safeAreaInset(edge: .bottom) { undoBar(m) }
        .animation(.default, value: store.lastRemoval)
    }

    @ViewBuilder private func noShots(_ m: MatchAnalysis) -> some View {
        if m.removedShots != nil {
            ContentUnavailableView {
                Label("You removed every shot", systemImage: "tennisball")
            } actions: {
                Button("Put them back") { store.restore(in: m.id) }.buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView("No shots found", systemImage: "tennisball",
                                   description: Text("Check the court lines matched when you marked the corners, and that the ball looks yellow in the video. In dull light, lower Ball yellowness in Settings and analyse again."))
        }
    }

    /// Use the current Settings > Shot rules on this match without re-reading the video.
    private func reclassify(_ m: MatchAnalysis) {
        var copy = m
        copy.reclassify(with: settings.rules)
        store.save(copy)
    }
}
