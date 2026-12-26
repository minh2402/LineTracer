import SwiftUI

/// Top-down court with each shot's path and bounce. The end closest to the phone is labelled "Near";
/// it is at the bottom, or on the left when the space is wider than it is tall.
struct CourtDiagramView: View {
    let shots: [Shot]
    var mode: CourtMode = .doubles
    var highlight: UUID? = nil

    var body: some View {
        Canvas { ctx, size in
            let margin = 3.0, L = Court.halfLength + margin, D = Court.halfWidthDoubles + margin
            let w = Double(size.width), h = Double(size.height)
            let sideways = w > h * 1.15
            let s = sideways ? min(w / (2 * L), h / (2 * D)) : min(w / (2 * D), h / (2 * L))
            func pt(_ p: Vec2) -> CGPoint {
                sideways ? CGPoint(x: w / 2 + p.y * s, y: h / 2 + p.x * s) : CGPoint(x: w / 2 + p.x * s, y: h / 2 - p.y * s)
            }

            // Dark neutral court, so all four shot colours stand out on it.
            let a = pt(Vec2(-Court.halfWidthDoubles, -Court.halfLength)), b = pt(Vec2(Court.halfWidthDoubles, Court.halfLength))
            let surface = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            ctx.fill(Path(surface), with: .color(Color(red: 0.15, green: 0.19, blue: 0.25)))
            if mode == .singles {       // the alleys are out
                for side in [-1.0, 1.0] {
                    let a = pt(Vec2(side * Court.halfWidthSingles, -Court.halfLength)), b = pt(Vec2(side * Court.halfWidthDoubles, Court.halfLength))
                    let alley = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                    ctx.fill(Path(alley), with: .color(.black.opacity(0.35)))
                }
            }
            var lines = Path()
            for (a, b) in CourtKeypoint.lines { lines.move(to: pt(a)); lines.addLine(to: pt(b)) }
            ctx.stroke(lines, with: .color(.white.opacity(0.75)), lineWidth: 1.2)
            for (name, y) in [("Near", -1.0), ("Far", 1.0)] {
                ctx.draw(Text(name).font(.caption2.bold()).foregroundStyle(.white.opacity(0.7)), at: pt(Vec2(0, y * (Court.halfLength + margin / 2))))
            }

            // the highlighted shot goes on top
            for shot in shots.sorted(by: { a, _ in a.id != highlight }) {
                let isHi = highlight == nil || highlight == shot.id
                var path = Path()
                for (k, p) in shot.path.enumerated() {
                    let q = pt(Vec2(p.x, p.y))
                    if k == 0 { path.move(to: q) } else { path.addLine(to: q) }
                }
                let color = shot.type.mapColor
                ctx.stroke(path, with: .color(color.opacity(isHi ? 0.8 : 0.2)), lineWidth: isHi && highlight != nil ? 2.5 : 1)
                if let b = shot.bounce {
                    let q = pt(b)
                    let r: CGFloat = highlight == shot.id ? 7 : 5
                    let dot = Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
                    ctx.fill(dot, with: .color(color))
                    if highlight == shot.id { ctx.stroke(dot, with: .color(.white), lineWidth: 2) }
                }
            }
        }
        .background(Color(red: 0.09, green: 0.12, blue: 0.16))
        .accessibilityElement()
        .accessibilityLabel("Court from above with \(shots.count) shots, \(shots.filter { $0.isIn(mode) == true }.count) landed in")
    }
}

extension ShotType {
    /// Brighter versions of `color` for the dark court.
    var mapColor: Color {
        switch self {
        case .topspin: return Color(red: 1.00, green: 0.62, blue: 0.20)
        case .flat: return Color(red: 0.38, green: 0.72, blue: 1.00)
        case .slice: return Color(red: 0.86, green: 0.50, blue: 1.00)
        case .lob: return Color(red: 0.36, green: 0.88, blue: 0.48)
        }
    }
}
