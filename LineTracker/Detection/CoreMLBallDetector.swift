import CoreImage
import CoreML
import CoreVideo
import Foundation
import Vision

/// Optional detector that runs an object-detection model you add to the project as
/// `BallDetector.mlpackage` (see SETUP.md: a YOLO model exported with `nms=True`).
/// The search area is cut into tiles the size of the model's input, because a tennis ball
/// is only a few pixels wide and shrinking a whole 4K frame to the model's input would lose it.
final class CoreMLBallDetector {
    private let model: VNCoreMLModel
    private let inputSize: CGSize
    private let acceptedLabels: Set<String>
    private let singleClass: Bool
    var minConfidence: Float = 0.20

    static var isAvailable: Bool { Bundle.main.url(forResource: "BallDetector", withExtension: "mlmodelc") != nil }

    init?() {
        guard let url = Bundle.main.url(forResource: "BallDetector", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: config),
              let vn = try? VNCoreMLModel(for: ml) else { return nil }
        model = vn
        var size = CGSize(width: 640, height: 640)
        for (_, desc) in ml.modelDescription.inputDescriptionsByName {
            if let c = desc.imageConstraint {
                size = CGSize(width: c.pixelsWide, height: c.pixelsHigh)
                break
            }
        }
        inputSize = size
        let labels = (ml.modelDescription.classLabels as? [String]) ?? []
        singleClass = labels.count <= 1
        acceptedLabels = ["sports ball", "tennis ball", "tennis_ball", "ball", "tennis-ball"]
    }

    /// Tiles covering the search area, each about the model's input size, overlapping a little.
    func tiles(for roi: CGRect) -> [CGRect] {
        let tw = inputSize.width, th = inputSize.height
        let overlap: CGFloat = 0.1
        let nx = max(1, Int(ceil((roi.width - tw * overlap) / (tw * (1 - overlap)))))
        let ny = max(1, Int(ceil((roi.height - th * overlap) / (th * (1 - overlap)))))
        var out: [CGRect] = []
        for j in 0..<ny {
            for i in 0..<nx {
                let x = nx == 1 ? roi.midX - tw / 2 : roi.minX + CGFloat(i) * (roi.width - tw) / CGFloat(nx - 1)
                let y = ny == 1 ? roi.midY - th / 2 : roi.minY + CGFloat(j) * (roi.height - th) / CGFloat(ny - 1)
                out.append(CGRect(x: x, y: y, width: tw, height: th))
            }
        }
        return out
    }

    /// Ball centres (full-resolution pixels, top-left origin) in this frame.
    func detect(_ pb: CVPixelBuffer, tiles: [CGRect]) -> [Vec2] {
        let W = CGFloat(CVPixelBufferGetWidth(pb)), H = CGFloat(CVPixelBufferGetHeight(pb))
        let full = CIImage(cvPixelBuffer: pb)       // Core Image: origin bottom-left
        var out: [(Float, Vec2)] = []
        for t in tiles {
            let tile = t.intersection(CGRect(x: 0, y: 0, width: W, height: H))
            if tile.width < 8 || tile.height < 8 { continue }
            let ciRect = CGRect(x: tile.minX, y: H - tile.maxY, width: tile.width, height: tile.height)
            let img = full.cropped(to: ciRect).transformed(by: CGAffineTransform(translationX: -ciRect.minX, y: -ciRect.minY))
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFit
            let handler = VNImageRequestHandler(ciImage: img, options: [:])
            do { try handler.perform([request]) } catch { continue }
            guard let results = request.results as? [VNRecognizedObjectObservation] else { continue }
            for obs in results {
                guard let top = obs.labels.first else { continue }
                if !singleClass && !acceptedLabels.contains(top.identifier.lowercased()) { continue }
                if top.confidence < minConfidence { continue }
                let b = obs.boundingBox     // normalised to the tile, origin bottom-left
                let cx = tile.minX + b.midX * tile.width
                let cy = tile.minY + (1 - b.midY) * tile.height
                out.append((top.confidence, Vec2(Double(cx), Double(cy))))
            }
        }
        // merge duplicates from overlapping tiles
        out.sort { $0.0 > $1.0 }
        var merged: [Vec2] = []
        for (_, p) in out where !merged.contains(where: { $0.distance(to: p) < 6 }) { merged.append(p) }
        return Array(merged.prefix(8))
    }
}
