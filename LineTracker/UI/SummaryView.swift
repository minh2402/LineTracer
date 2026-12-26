import SwiftUI

/// Counts and speeds per shot type, for one player or both. Rows for a List.
struct SummaryView: View {
    let match: MatchAnalysis
    let who: CourtEnd?
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let shots = match.shots.filter { who == nil || $0.hitter == who! }
        let serves = shots.filter(\.isServe).map(\.speedMph)
        Section {
            HStack {
                stat("Shots", "\(shots.count)")
                stat("Rallies", "\(match.rallyCount)")
                stat("Top serve", serves.max().map(settings.speed) ?? "–")
                stat("Avg serve", serves.isEmpty ? "–" : settings.speed(serves.reduce(0, +) / Double(serves.count)))
            }
        }
        let calls = shots.compactMap { match.isIn($0) }
        if !calls.isEmpty {
            LabeledContent("Landed in", value: "\(calls.filter { $0 }.count) of \(calls.count)")
        }
        Section {
            ForEach(match.summary(for: who)) { t in
                HStack {
                    Label(t.type.label, systemImage: t.type.symbol).foregroundStyle(t.type.color).font(.headline)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(t.count) \(t.count == 1 ? "shot" : "shots")").font(.subheadline)
                        Text("average \(settings.speed(t.averageMph)), top \(settings.speed(t.topMph))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        } header: { Text("By shot type") } footer: {
            Text("Serves are not counted here. Speeds are estimates from one camera, and spin is worked out from the ball's path, not seen. Near is the end closest to the phone; players swap ends at changeovers.")
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
