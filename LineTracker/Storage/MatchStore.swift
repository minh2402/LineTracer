import Foundation
import SwiftUI

/// Saved analyses (JSON) and the videos they came from, in the app's Documents folder.
/// Documents is visible in the Files app (On My iPhone > LineTracker), so videos can be copied off.
@MainActor
final class MatchStore: ObservableObject {
    @Published private(set) var matches: [MatchAnalysis] = []
    /// Videos in the app with no analysis yet, for example when calibration was left half way.
    @Published var lastRemoval: Removal?
    @Published private(set) var pending: [PendingVideo] = []

    nonisolated static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    nonisolated static var videosFolder: URL { documents.appendingPathComponent("Videos", isDirectory: true) }
    nonisolated static var analysesFolder: URL { documents.appendingPathComponent("Analyses", isDirectory: true) }

    init() {
        for f in [Self.videosFolder, Self.analysesFolder] {
            try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        }
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.analysesFolder, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        matches = files.filter { $0.pathExtension == "json" }
            .compactMap { try? dec.decode(MatchAnalysis.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
        refreshPending()
    }

    func refreshPending() {
        let used = Set(matches.map(\.videoFileName))
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.videosFolder, includingPropertiesForKeys: keys)) ?? []
        pending = files.filter { $0.pathExtension != "json" && !$0.lastPathComponent.hasPrefix(".") && !used.contains($0.lastPathComponent) }
            .map { url in
                let v = try? url.resourceValues(forKeys: Set(keys))
                return PendingVideo(url: url, date: v?.creationDate ?? .distantPast, bytes: v?.fileSize ?? 0)
            }
            .sorted { $0.date > $1.date }
    }

    /// The shot just marked as not real, for the Undo bar.
    struct Removal: Equatable { var match: UUID; var shot: UUID }

    func remove(shot: UUID, from match: UUID) {
        guard var m = matches.first(where: { $0.id == match }) else { return }
        m.remove(shot: shot)
        save(m)
        lastRemoval = Removal(match: match, shot: shot)
    }

    /// Puts back one removed shot, or all of a match's removed shots.
    func restore(shot: UUID? = nil, in match: UUID) {
        guard var m = matches.first(where: { $0.id == match }) else { return }
        m.restore(shot: shot)
        save(m)
        lastRemoval = nil
    }

    func deletePending(_ v: PendingVideo) {
        try? FileManager.default.removeItem(at: v.url)
        try? FileManager.default.removeItem(at: Self.recordingInfoURL(v.url.lastPathComponent))
        refreshPending()
    }

    func save(_ m: MatchAnalysis) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(m) {
            try? data.write(to: Self.analysesFolder.appendingPathComponent("\(m.id.uuidString).json"), options: .atomic)
        }
        if let i = matches.firstIndex(where: { $0.id == m.id }) { matches[i] = m } else { matches.insert(m, at: 0) }
        refreshPending()
    }

    func delete(_ m: MatchAnalysis, deleteVideo: Bool) {
        try? FileManager.default.removeItem(at: Self.analysesFolder.appendingPathComponent("\(m.id.uuidString).json"))
        if deleteVideo && !matches.contains(where: { $0.id != m.id && $0.videoFileName == m.videoFileName }) {
            try? FileManager.default.removeItem(at: Self.videoURL(m.videoFileName))
            try? FileManager.default.removeItem(at: Self.recordingInfoURL(m.videoFileName))
        }
        matches.removeAll { $0.id == m.id }
        refreshPending()
    }

    nonisolated static func videoURL(_ name: String) -> URL { videosFolder.appendingPathComponent(name) }

    /// Copy an imported video into the app so the analysis can replay it later.
    nonisolated static func importVideo(from url: URL) throws -> URL {
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let dest = videosFolder.appendingPathComponent("import-\(f.string(from: Date())).\(ext)")
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }

    // MARK: recording info (written by the in-app recorder next to the video)

    nonisolated static func recordingInfoURL(_ videoName: String) -> URL {
        videosFolder.appendingPathComponent((videoName as NSString).deletingPathExtension + ".json")
    }

    nonisolated static func recordingInfo(for videoURL: URL) -> RecordingInfo? {
        guard let data = try? Data(contentsOf: recordingInfoURL(videoURL.lastPathComponent)) else { return nil }
        return try? JSONDecoder().decode(RecordingInfo.self, from: data)
    }

    /// Shots as CSV, for a spreadsheet.
    nonisolated static func csv(_ m: MatchAnalysis) -> URL {
        var s = "shot,rally,time_s,hitter,serve,type,speed_mph,avg_mph,apex_m,net_clearance_m,launch_deg,lift_coefficient,contact_height_m,bounce_x_m,bounce_y_m,bounce_in,confidence\n"
        for x in m.shots {
            let cells: [String] = [
                "\(x.index)", "\(x.rally)", String(format: "%.2f", x.seekTime), x.hitter.rawValue, x.isServe ? "yes" : "no",
                x.type.rawValue, String(format: "%.1f", x.speedMph), String(format: "%.1f", x.averageMph),
                String(format: "%.2f", x.apexM), x.netClearanceM.map { String(format: "%.2f", $0) } ?? "",
                String(format: "%.1f", x.launchDeg), String(format: "%.3f", x.liftCoefficient),
                String(format: "%.2f", x.contactHeightM), x.bounce.map { String(format: "%.2f", $0.x) } ?? "",
                x.bounce.map { String(format: "%.2f", $0.y) } ?? "", m.isIn(x).map { $0 ? "in" : "out" } ?? "",
                x.confidence.rawValue,
            ]
            s += cells.joined(separator: ",") + "\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(m.title.replacingOccurrences(of: "/", with: "-")) shots.csv")
        try? s.data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }
}

struct PendingVideo: Identifiable, Hashable {
    var url: URL
    var date: Date
    var bytes: Int
    var id: String { url.lastPathComponent }
    var isRecording: Bool { url.lastPathComponent.hasPrefix("match-") }
}

/// Written by the in-app recorder so calibration can use the lens's real field of view.
struct RecordingInfo: Codable {
    var fps: Double
    var width: Double
    var height: Double
    var lens: String
    var horizontalFOV: Double?
}
