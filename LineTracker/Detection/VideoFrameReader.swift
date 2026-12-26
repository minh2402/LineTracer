import AVFoundation
import CoreGraphics
import CoreVideo

/// Reads a video frame by frame as BGRA pixel buffers in display orientation
/// (the same orientation as the still frame used for court calibration).
final class VideoFrameReader {
    let asset: AVURLAsset
    let nominalFPS: Double
    let displaySize: CGSize
    let duration: Double
    private let reader: AVAssetReader
    private let output: AVAssetReaderOutput

    enum ReaderError: LocalizedError {
        case noVideoTrack, cannotRead(String)
        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "This file has no video track."
            case .cannotRead(let s): return "Couldn't read the video: \(s)"
            }
        }
    }

    init(url: URL) async throws {
        let a = AVURLAsset(url: url)
        guard let track = try await a.loadTracks(withMediaType: .video).first else { throw ReaderError.noVideoTrack }
        let (fps, natural, transform) = try await track.load(.nominalFrameRate, .naturalSize, .preferredTransform)
        let dur = try await a.load(.duration)
        let rect = CGRect(origin: .zero, size: natural).applying(transform)

        let r = try AVAssetReader(asset: a)
        let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let out: AVAssetReaderOutput
        if transform.isIdentity {
            let o = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            o.alwaysCopiesSampleData = false
            out = o
        } else {
            // rotated recordings: let a video composition apply the rotation so frames match the calibration still
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: settings)
            o.videoComposition = try await AVVideoComposition.videoComposition(withPropertiesOf: a)
            o.alwaysCopiesSampleData = false
            out = o
        }
        guard r.canAdd(out) else { throw ReaderError.cannotRead("reader output rejected") }
        r.add(out)
        guard r.startReading() else { throw ReaderError.cannotRead(r.error?.localizedDescription ?? "unknown") }

        asset = a
        nominalFPS = Double(fps)
        duration = dur.seconds
        displaySize = CGSize(width: abs(rect.width).rounded(), height: abs(rect.height).rounded())
        reader = r
        output = out
    }

    /// Next frame and its time in the file (s), or nil at the end.
    /// Throws if reading broke off early (for example the app went to the background), so a
    /// half-read video is never mistaken for a finished one.
    func next() throws -> (buffer: CVPixelBuffer, time: Double)? {
        while reader.status == .reading {
            guard let sb = output.copyNextSampleBuffer() else { break }
            if let pb = CMSampleBufferGetImageBuffer(sb) {
                return (pb, CMSampleBufferGetPresentationTimeStamp(sb).seconds)
            }
        }
        if reader.status == .failed {
            throw ReaderError.cannotRead((reader.error?.localizedDescription ?? "unknown error") + " Keep the app open and try again.")
        }
        return nil
    }

    func cancel() { reader.cancelReading() }

    var estimatedFrameCount: Int { max(1, Int(duration * nominalFPS)) }

    /// A still frame in display orientation, for calibration.
    static func still(url: URL, at seconds: Double) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
        let (image, _) = try await gen.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        return image
    }

    static func info(url: URL) async throws -> (fps: Double, size: CGSize, duration: Double) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ReaderError.noVideoTrack }
        let (fps, natural, transform) = try await track.load(.nominalFrameRate, .naturalSize, .preferredTransform)
        let dur = try await asset.load(.duration)
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        return (Double(fps), CGSize(width: abs(rect.width).rounded(), height: abs(rect.height).rounded()), dur.seconds)
    }
}
