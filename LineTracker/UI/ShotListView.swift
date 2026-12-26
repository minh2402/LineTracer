import SwiftUI

/// The shots in time order. With room for two panes a tap plays the shot beside the list; otherwise it opens its own screen.
struct ShotListView: View {
    let match: MatchAnalysis
    let shots: [Shot]
    /// Nil on a narrow screen.
    var selection: Binding<UUID?>?
    var remove: (Shot) -> Void

    var body: some View {
        ForEach(shots) { s in
            row(s).swipeActions { Button("Delete", role: .destructive) { remove(s) } }
        }
    }

    @ViewBuilder private func row(_ s: Shot) -> some View {
        if let selection {
            Button { selection.wrappedValue = s.id } label: { ShotRow(shot: s, isIn: match.isIn(s)).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .listRowBackground(selection.wrappedValue == s.id ? Color.accentColor.opacity(0.18) : nil)
                .accessibilityAddTraits(selection.wrappedValue == s.id ? .isSelected : [])
        } else {
            NavigationLink { ShotDetailView(matchID: match.id, shotID: s.id, remove: remove) } label: { ShotRow(shot: s, isIn: match.isIn(s)) }
        }
    }
}

struct ShotRow: View {
    let shot: Shot
    let isIn: Bool?
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: shot.isServe ? "s.circle.fill" : shot.type.symbol)
                .foregroundStyle(shot.type.color).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(shot.isServe ? "Serve · " : "")\(shot.type.label)").font(.subheadline.bold())
                Text("\(timecode(shot.seekTime)) · \(shot.hitter.label) · rally \(shot.rally)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(settings.speed(shot.speedMph)).font(.headline.monospacedDigit())
                HStack(spacing: 4) {
                    if let i = isIn { Text(i ? "in" : "out").foregroundStyle(i ? .green : .red) }
                    if shot.confidence != .high { Text("\(shot.confidence.rawValue) confidence").foregroundStyle(.orange) }
                }
                .font(.caption2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

func timecode(_ t: Double) -> String {
    let s = Int(t)
    return String(format: "%d:%02d", s / 60, s % 60)
}
