import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Units") {
                    Picker("Speed", selection: $settings.unit) {
                        ForEach(SpeedUnit.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Picker("Ball detector", selection: $settings.detector) {
                        ForEach(DetectorMode.allCases) { Text($0.label).tag($0) }
                    }
                } header: { Text("Ball detection") } footer: {
                    Text(CoreMLBallDetector.isAvailable
                         ? "A BallDetector model is in the app. Core ML finds the ball against busy backgrounds better but is much slower on long videos."
                         : "No BallDetector model in the app, so the built-in detector is used. SETUP.md shows how to add one.")
                }

                Section {
                    numberRow("Lob: highest point at least", $settings.rules.lobApexM, 2...8, 0.1, "m")
                    numberRow("…or this high when hit steeply", $settings.rules.lobApexWithAngleM, 2...8, 0.1, "m")
                    numberRow("Steep means launch angle over", $settings.rules.lobLaunchDeg, 5...40, 1, "°")
                    numberRow("Topspin: lift coefficient at least", $settings.rules.topspinCL, 0...0.4, 0.01, "")
                    numberRow("Slice: lift coefficient at most", $settings.rules.sliceCL, -0.4...0, 0.01, "")
                    numberRow("Topspin if net clearance over", $settings.rules.topspinClearanceM, 0.3...3, 0.1, "m")
                    numberRow("…and lift coefficient at least", $settings.rules.topspinClearanceCL, 0...0.3, 0.01, "")
                    Button("Reset shot rules") { settings.resetRules() }
                } header: { Text("Shot rules") } footer: {
                    Text("Lift coefficient is the app's spin estimate: above 0 the ball dips faster than gravity alone (topspin), below 0 it floats (backspin). After changing rules, open a match and choose Re-apply shot rules.")
                }

                Section {
                    intRow("Ball yellowness at least", $settings.colorMotion.minYellow, 10...120)
                    intRow("Ball brightness (green) at least", $settings.colorMotion.minGreen, 20...200)
                    intRow("New-yellow change at least", $settings.colorMotion.minAppear, 5...100)
                    numberRow("Hit/bounce sensitivity (lower finds more)", $settings.events.chi2Threshold, 10...120, 1, "")
                    Button("Reset detection") { settings.resetDetection() }
                } header: { Text("Detection tuning") } footer: {
                    Text("Lower the yellowness values in dull light or shade. Raise them if yellow clothing or a yellow fence confuses the tracker. These apply to the next analysis.")
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func numberRow(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ unit: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(label).font(.callout)
                Spacer()
                Text(step < 0.1 ? String(format: "%.2f%@", value.wrappedValue, unit) : String(format: "%.1f%@", value.wrappedValue, unit))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private func intRow(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range, step: 5) {
            HStack {
                Text(label).font(.callout)
                Spacer()
                Text("\(value.wrappedValue)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
