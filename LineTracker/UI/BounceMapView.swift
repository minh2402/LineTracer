import SwiftUI

/// Where the shots landed, seen from above, filtered by type.
struct BounceMapView: View {
    let shots: [Shot]
    let mode: CourtMode
    @Binding var typeFilter: ShotType?
    var highlight: UUID?

    var body: some View {
        let landed = shots.filter { $0.bounce != nil && (typeFilter == nil || $0.type == typeFilter!) }
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    chip(nil, "All")
                    ForEach(ShotType.allCases) { chip($0, $0.label) }
                }
                .padding(.horizontal)
            }
            CourtDiagramView(shots: landed, mode: mode, highlight: landed.contains { $0.id == highlight } ? highlight : nil)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal)
            Text("\(landed.filter { $0.isIn(mode) == true }.count) in, \(landed.filter { $0.isIn(mode) == false }.count) out. \(mode.label) lines count, service boxes for serves.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }

    private func chip(_ t: ShotType?, _ label: String) -> some View {
        Button(label) { typeFilter = t }
            .buttonStyle(.bordered)
            .tint(typeFilter == t ? (t?.color ?? .accentColor) : .gray)
            .font(.subheadline)
            .accessibilityAddTraits(typeFilter == t ? .isSelected : [])
    }
}
