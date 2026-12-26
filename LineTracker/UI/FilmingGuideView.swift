import SwiftUI

/// How to film a match so the numbers come out right.
struct FilmingGuideView: View {
    @Environment(\.dismiss) private var dismiss

    private let tips: [(symbol: String, title: String, text: String)] = [
        ("lock.iphone", "Keep the phone still", "Clamp it to the fence or a tripod. If it moves after you mark the court, every number after that is wrong."),
        ("arrow.up.to.line", "Go high", "2.5 to 4 m up, 3 to 8 m behind the near baseline, at one corner. Higher gives better speed and spin."),
        ("viewfinder", "Fit the whole court", "Both baselines and both doubles sidelines, with space above the far baseline for lobs. Hold the phone sideways."),
        ("speedometer", "Use 1080p at 120 fps", "More frames pin down the hit and the bounce better. 4K at 60 fps also works, with a bigger speed error."),
        ("sun.max", "Film in good light", "Daylight or strong floodlights, with the sun behind the phone. The ball needs to look yellow and sharp."),
        ("tennisball", "Use yellow balls", "The built-in detector looks for optic yellow. Clear spare balls off the court."),
    ]

    var body: some View {
        NavigationStack {
            List(tips, id: \.title) { tip in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: tip.symbol).font(.title2).foregroundStyle(.tint).frame(width: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tip.title).font(.headline)
                        Text(tip.text).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            .navigationTitle("Filming guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
