import SwiftUI

@main
struct LineTrackerApp: App {
    @StateObject private var store = MatchStore()
    @StateObject private var settings = AppSettings()
    @StateObject private var router = Router()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(settings)
                .environmentObject(router)
        }
    }
}

/// Screens pushed on the main navigation stack.
enum Route: Hashable {
    case calibrate(URL)
    case analyse(UUID)
    case match(UUID)
    case progress
}

struct AnalysisRequest {
    var id = UUID()
    var videoURL: URL
    var title: String
    var fps: Double
    var calibration: CourtCalibration
    var mode: CourtMode
}

@MainActor
final class Router: ObservableObject {
    @Published var path: [Route] = []
    var requests: [UUID: AnalysisRequest] = [:]

    func startAnalysis(_ r: AnalysisRequest) {
        requests[r.id] = r
        path.append(.analyse(r.id))
    }

    func showMatch(_ id: UUID) {
        path = [.match(id)]
    }
}
