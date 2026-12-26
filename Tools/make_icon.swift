// Draws the app icon (light, dark and tinted) into Assets.xcassets.
// Run from the project folder: swift Tools/make_icon.swift
import AppKit

enum Style: String, CaseIterable { case light, dark, tinted }
let S = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

func draw(_ style: Style) -> CGImage {
    let c = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: 0, y: S); c.scaleBy(x: 1, y: -1)      // top-left origin
    let (top, bottom, line, ball, seam): (CGColor, CGColor, CGColor, CGColor, CGColor)
    switch style {
    case .light: (top, bottom, line, ball, seam) = (rgb(0.16, 0.42, 0.72), rgb(0.07, 0.23, 0.46), rgb(1, 1, 1), rgb(0.84, 0.95, 0.24), rgb(1, 1, 1))
    case .dark: (top, bottom, line, ball, seam) = (rgb(0.08, 0.16, 0.27), rgb(0.03, 0.06, 0.12), rgb(0.62, 0.74, 0.88), rgb(0.84, 0.95, 0.24), rgb(1, 1, 1))
    case .tinted: (top, bottom, line, ball, seam) = (rgb(0.10, 0.10, 0.10), rgb(0, 0, 0), rgb(0.55, 0.55, 0.55), rgb(1, 1, 1), rgb(0.45, 0.45, 0.45))
    }
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!,
                         start: .zero, end: CGPoint(x: 0, y: S), options: [])

    // the corner of the court, seen from the filming spot
    func quad(_ p: [(Double, Double)]) { c.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); c.closePath(); c.setFillColor(line); c.fillPath() }
    quad([(-20, 842), (-20, 770), (1044, 640), (1044, 690)])      // baseline
    quad([(560, 730), (640, 720), (980, 1044), (850, 1044)])      // sideline

    // the ball's path: down to the bounce, then up to the ball
    let bounce = CGPoint(x: 356, y: 730)
    func dot(_ p: CGPoint, _ r: Double, _ alpha: Double) {
        c.setFillColor(ball.copy(alpha: alpha)!)
        c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
    for (i, u) in [0.0, 0.27, 0.54, 0.8].enumerated() {
        dot(CGPoint(x: 116 + (bounce.x - 116) * u, y: 236 + (bounce.y - 236) * pow(u, 1.7)), 20 + Double(i) * 5, 0.40 + Double(i) * 0.13)
    }
    dot(bounce, 40, 1)
    dot(CGPoint(x: 432, y: 590), 46, 1)

    // the ball
    let centre = CGPoint(x: 668, y: 356), R = 232.0
    let disc = CGRect(x: centre.x - R, y: centre.y - R, width: 2 * R, height: 2 * R)
    c.setFillColor(ball); c.fillEllipse(in: disc)
    c.saveGState()
    c.addEllipse(in: disc); c.clip()
    c.setStrokeColor(seam); c.setLineWidth(34)
    for s in [-1.0, 1.0] {
        let o = CGPoint(x: centre.x + s * 262, y: centre.y + s * 150)
        c.strokeEllipse(in: CGRect(x: o.x - 200, y: o.y - 200, width: 400, height: 400))
    }
    c.restoreGState()
    return c.makeImage()!
}

let assets = URL(fileURLWithPath: "LineTracker/Assets.xcassets")
let icon = assets.appendingPathComponent("AppIcon.appiconset"), accent = assets.appendingPathComponent("AccentColor.colorset")
for d in [icon, accent] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
var images: [String] = []
for s in Style.allCases {
    let name = "AppIcon-\(s.rawValue).png"
    try NSBitmapImageRep(cgImage: draw(s)).representation(using: .png, properties: [:])!.write(to: icon.appendingPathComponent(name))
    let look = s == .light ? "" : "\"appearances\":[{\"appearance\":\"luminosity\",\"value\":\"\(s.rawValue)\"}],"
    images.append("{\(look)\"filename\":\"\(name)\",\"idiom\":\"universal\",\"platform\":\"ios\",\"size\":\"1024x1024\"}")
}
let info = "\"info\":{\"author\":\"xcode\",\"version\":1}"
func write(_ s: String, _ u: URL) throws { try s.write(to: u.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8) }
try write("{\"images\":[\(images.joined(separator: ","))],\(info)}", icon)
try write("{\(info)}", assets)
func colour(_ r: String, _ g: String, _ b: String) -> String { "\"color\":{\"color-space\":\"srgb\",\"components\":{\"alpha\":\"1.000\",\"red\":\"\(r)\",\"green\":\"\(g)\",\"blue\":\"\(b)\"}}" }
try write("{\"colors\":[{\"idiom\":\"universal\",\(colour("0.10", "0.36", "0.68"))},{\"idiom\":\"universal\",\"appearances\":[{\"appearance\":\"luminosity\",\"value\":\"dark\"}],\(colour("0.45", "0.71", "0.98"))}],\(info)}", accent)
