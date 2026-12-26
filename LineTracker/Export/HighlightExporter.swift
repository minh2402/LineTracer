import AVFoundation
import CoreImage
import UIKit

/// Cuts moments out of a match video and joins them into one captioned clip.
enum HighlightExporter {
    enum ExportError: LocalizedError {
        case noVideo, nothingToExport, failed(String)
        var errorDescription: String? {
            switch self {
            case .noVideo: return "The match video is missing or can't be read."
            case .nothingToExport: return "Those moments are outside the video."
            case .failed(let s): return "Couldn't make the clip: \(s)"
            }
        }
    }

    static func export(video: URL, clips: [Highlight], to out: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let asset = AVURLAsset(url: video)
        guard let source = try? await asset.loadTracks(withMediaType: .video).first else { throw ExportError.noVideo }
        let (range, transform, rate) = try await source.load(.timeRange, .preferredTransform, .nominalFrameRate)
        let sound = try await asset.loadTracks(withMediaType: .audio).first

        let joined = AVMutableComposition()
        guard let picture = joined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ExportError.noVideo }
        picture.preferredTransform = transform
        let audio = sound == nil ? nil : joined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)

        // where each clip starts in the joined video, for its caption
        var cuts: [(from: CMTime, caption: String)] = []
        for c in clips {
            let wanted = CMTimeRange(start: CMTime(seconds: c.start, preferredTimescale: 600), end: CMTime(seconds: c.end, preferredTimescale: 600))
            let r = wanted.intersection(range)
            guard r.duration.seconds > 0.1 else { continue }
            let at = joined.duration
            try picture.insertTimeRange(r, of: source, at: at)
            if let audio, let sound { try? audio.insertTimeRange(r, of: sound, at: at) }
            cuts.append((at, c.caption))
        }
        guard !cuts.isEmpty else { throw ExportError.nothingToExport }

        let size = try await source.load(.naturalSize).applying(transform)
        let height = abs(size.height)
        let captions = cuts.map { (from: $0.from, image: caption($0.caption, videoHeight: height)) }
        let styled = try await AVMutableVideoComposition.videoComposition(with: joined, applyingCIFiltersWithHandler: { request in
            let now = request.compositionTime
            guard let c = captions.last(where: { $0.from <= now })?.image else { return request.finish(with: request.sourceImage, context: nil) }
            let margin = height * 0.04
            let placed = c.transformed(by: CGAffineTransform(translationX: margin, y: margin))
            request.finish(with: placed.composited(over: request.sourceImage).cropped(to: request.sourceImage.extent), context: nil)
        })
        // 60 fps plays everywhere and halves a 120 fps file
        if rate > 60 { styled.frameDuration = CMTime(value: 1, timescale: 60) }

        guard let session = AVAssetExportSession(asset: joined, presetName: AVAssetExportPresetHighestQuality) else { throw ExportError.failed("not supported") }
        try? FileManager.default.removeItem(at: out)
        session.outputURL = out
        session.outputFileType = .mp4
        session.videoComposition = styled
        session.shouldOptimizeForNetworkUse = true

        let ticker = Task {
            while !Task.isCancelled {
                await progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        defer { ticker.cancel() }
        await withTaskCancellationHandler { await session.export() } onCancel: { session.cancelExport() }
        switch session.status {
        case .completed: return
        case .cancelled: throw CancellationError()
        default: throw ExportError.failed(session.error?.localizedDescription ?? "unknown error")
        }
    }

    /// Black text on an optic-yellow pill, sized to the video.
    private static func caption(_ text: String, videoHeight: CGFloat) -> CIImage? {
        let font = UIFont.systemFont(ofSize: videoHeight * 0.05, weight: .bold)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black])
        let pad = videoHeight * 0.022
        let t = string.size()
        let box = CGSize(width: ceil(t.width + pad * 3), height: ceil(t.height + pad))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: box, format: format).image { _ in
            UIColor(red: 0.84, green: 0.95, blue: 0.24, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: box.height / 2).fill()
            string.draw(at: CGPoint(x: pad * 1.5, y: pad / 2))
        }
        return image.cgImage.map { CIImage(cgImage: $0) }
    }
}
