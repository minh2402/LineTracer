import Foundation
import SwiftUI

enum SpeedUnit: String, Codable, CaseIterable, Identifiable {
    case mph, kmh
    var id: String { rawValue }
    var label: String { self == .mph ? "mph" : "km/h" }
}

/// Plain copy of the settings, safe to hand to a background analysis.
struct AppSettingsSnapshot: Codable {
    var detector: DetectorMode
    var colorMotion: ColorMotionDetector.Settings
    var rules: ShotRules
    var events: EventConfig
}

@MainActor
final class AppSettings: ObservableObject {
    @Published var detector: DetectorMode { didSet { save() } }
    @Published var colorMotion: ColorMotionDetector.Settings { didSet { save() } }
    @Published var rules: ShotRules { didSet { save() } }
    @Published var events: EventConfig { didSet { save() } }
    @Published var unit: SpeedUnit { didSet { save() } }

    private static let key = "LineTracker.settings.v1"

    private struct Stored: Codable {
        var detector: DetectorMode
        var colorMotion: ColorMotionDetector.Settings
        var rules: ShotRules
        var events: EventConfig
        var unit: SpeedUnit
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let s = try? JSONDecoder().decode(Stored.self, from: data) {
            detector = s.detector; colorMotion = s.colorMotion; rules = s.rules; events = s.events; unit = s.unit
        } else {
            detector = .builtIn; colorMotion = .init(); rules = .default; events = .init(); unit = .mph
        }
    }

    var snapshot: AppSettingsSnapshot {
        AppSettingsSnapshot(detector: detector, colorMotion: colorMotion, rules: rules, events: events)
    }

    func resetRules() { rules = .default }
    func resetDetection() { colorMotion = .init(); events = .init() }

    private func save() {
        let s = Stored(detector: detector, colorMotion: colorMotion, rules: rules, events: events, unit: unit)
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func speed(_ mph: Double) -> String {
        unit == .mph ? String(format: "%.0f mph", mph) : String(format: "%.0f km/h", mph * 1.609344)
    }

    func speedValue(_ mph: Double) -> Double { unit == .mph ? mph : mph * 1.609344 }
}
