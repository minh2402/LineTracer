import Charts
import SwiftUI

/// How the user's own numbers change from match to match.
struct ProgressScreen: View {
    @EnvironmentObject var store: MatchStore
    @EnvironmentObject var settings: AppSettings
    @State private var metric: ProgressMetric = .averageServe
    /// Where the user last tapped the chart.
    @State private var picked: Date?

    private var unset: [MatchAnalysis] { store.matches.filter { $0.me == nil } }

    var body: some View {
        let points = store.matches.progress(metric)
        AdaptivePanes(ratio: 0.58) {
            List { chartSection(points) }
        } secondary: {
            List { askSection; tableSection(points) }
        } compact: {
            List { chartSection(points); askSection; tableSection(points) }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chartSection(_ points: [ProgressPoint]) -> some View {
        Section {
            Picker("Show", selection: $metric) { ForEach(ProgressMetric.allCases) { Text($0.label).tag($0) } }
            if points.isEmpty {
                ContentUnavailableView(store.matches.allSatisfy { $0.me == nil } ? "Which end did you play?" : "Nothing to show yet",
                                       systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text(store.matches.allSatisfy { $0.me == nil } ? "Set your end for each match to start your chart."
                                                         : "None of your matches have this kind of shot."))
            } else {
                headline(points)
                chart(points)
            }
        } footer: {
            Text("Based on the end you set for each match. If you changed ends, some of your opponent's shots are mixed in. Dates are when the match was analysed.")
        }
    }

    private func headline(_ points: [ProgressPoint]) -> some View {
        let shown = nearest(points) ?? points[points.count - 1]
        return VStack(alignment: .leading, spacing: 2) {
            Text(format(shown.value)).font(.largeTitle.bold().monospacedDigit())
            Text("\(shown.id == points.last?.id ? "Latest match, " : "")\(shown.date.formatted(date: .abbreviated, time: .omitted)), from \(count(shown))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func chart(_ points: [ProgressPoint]) -> some View {
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Date", p.date), y: .value(metric.label, axis(p.value)))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                PointMark(x: .value("Date", p.date), y: .value(metric.label, axis(p.value)))
                    .symbolSize(70)
            }
            if let t = nearest(points) {
                RuleMark(x: .value("Date", t.date)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Date", t.date), y: .value(metric.label, axis(t.value))).symbolSize(160)
            }
        }
        .foregroundStyle(Color.accentColor)
        .chartYScale(domain: domain(points))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                AxisValueLabel { if let x = v.as(Double.self) { Text(metric.isSpeed ? "\(Int(x))" : "\(Int(x))%") } }
            }
        }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
        .chartXScale(domain: dates(points))
        .chartXSelection(value: $picked)
        // a plain tap: the built-in gesture needs a press and hold inside a list
        .chartGesture { chart in SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) } }
        .onChange(of: metric) { picked = nil }
        .frame(height: 230)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var askSection: some View {
        if !unset.isEmpty {
            Section("Which end did you play?") {
                ForEach(unset) { m in
                    HStack {
                        Text(m.title).lineLimit(2)
                        Spacer()
                        ForEach([CourtEnd.near, .far], id: \.self) { end in
                            Button(end == .near ? "Near" : "Far") { var c = m; c.me = end; store.save(c) }.buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tableSection(_ points: [ProgressPoint]) -> some View {
        if !points.isEmpty {
            Section("Match by match") {
                ForEach(points.reversed()) { p in
                    NavigationLink(value: Route.match(p.id)) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).font(.subheadline.bold())
                                Text(count(p)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(format(p.value)).font(.headline.monospacedDigit())
                        }
                    }
                }
            }
        }
    }

    // MARK: numbers

    private func count(_ p: ProgressPoint) -> String {
        let noun = metric == .averageServe || metric == .topServe ? "serve" : "shot"
        return "\(p.count) \(noun)\(p.count == 1 ? "" : "s")"
    }
    private func format(_ v: Double) -> String { metric.isSpeed ? settings.speed(v) : "\(Int(v.rounded()))%" }
    private func axis(_ v: Double) -> Double { metric.isSpeed ? settings.speedValue(v) : v }

    private func nearest(_ points: [ProgressPoint]) -> ProgressPoint? {
        picked.flatMap { t in points.min { abs($0.date.timeIntervalSince(t)) < abs($1.date.timeIntervalSince(t)) } }
    }

    /// Percentages use the whole scale. Speeds use round numbers around the data, so small changes are not exaggerated.
    private func domain(_ points: [ProgressPoint]) -> ClosedRange<Double> {
        guard metric.isSpeed else { return 0...100 }
        let v = points.map { axis($0.value) }
        return max(0, ((v.min() ?? 0) / 20 - 1).rounded(.down) * 20)...(((v.max() ?? 100) / 20 + 0.5).rounded(.up) * 20)
    }

    private func dates(_ points: [ProgressPoint]) -> ClosedRange<Date> {
        let a = points[0].date, b = points[points.count - 1].date
        let pad = max(b.timeIntervalSince(a) * 0.06, 43_200)
        return a.addingTimeInterval(-pad)...b.addingTimeInterval(pad)
    }
}
