import AVFoundation
import SwiftUI
import UIKit

/// Records the match with settings that suit ball tracking: high frame rate, no stabilisation
/// (stabilisation crops and moves the picture, which breaks the court calibration), and a short
/// maximum shutter time so the ball is a small spot instead of a long streak.
final class CameraRecorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    enum Mode: String, CaseIterable, Identifiable {
        case hd120, hd240, uhd60, hd60
        var id: String { rawValue }
        var label: String {
            switch self {
            case .uhd60: return "4K · 60 fps"
            case .hd60: return "1080p · 60 fps"
            case .hd120: return "1080p · 120 fps"
            case .hd240: return "1080p · 240 fps"
            }
        }
        var size: (Int32, Int32) { self == .uhd60 ? (3840, 2160) : (1920, 1080) }
        var fps: Double {
            switch self {
            case .hd120: return 120
            case .hd240: return 240
            case .uhd60, .hd60: return 60
            }
        }
        /// Rough HEVC file size, to estimate how long the free space lasts.
        var megabytesPerMinute: Double {
            switch self {
            case .hd60: return 90
            case .hd120: return 170
            case .uhd60: return 400
            case .hd240: return 480
            }
        }
    }

    enum Lens: String, CaseIterable, Identifiable {
        case wide, ultraWide
        var id: String { rawValue }
        var label: String { self == .wide ? "1×" : "0.5×" }
        var deviceType: AVCaptureDevice.DeviceType { self == .wide ? .builtInWideAngleCamera : .builtInUltraWideCamera }
    }

    @Published var isConfigured = false
    @Published var isRecording = false
    @Published var supportedModes: [Mode] = []
    @Published var message: String?
    @Published var elapsed: TimeInterval = 0
    @Published var finishedRecording: URL?

    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "LineTracker.camera")
    private var device: AVCaptureDevice?
    private var currentMode: Mode = .hd120
    private var currentLens: Lens = .wide
    private var timer: Timer?
    private var startDate: Date?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    weak var previewLayer: AVCaptureVideoPreviewLayer? { didSet { attachRotation() } }

    /// Minutes of video that fit in the free space, or nil if unknown.
    static func minutesLeft(_ mode: Mode) -> Int? {
        let v = try? MatchStore.documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = v?.volumeAvailableCapacityForImportantUsage, bytes > 0 else { return nil }
        return Int(Double(bytes) / 1e6 / mode.megabytesPerMinute)
    }

    /// Adds or removes the microphone. Off by default: sound is not used for tracking.
    func setSound(_ on: Bool) {
        guard on else {
            queue.async {
                self.session.beginConfiguration()
                self.session.inputs.filter { ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true }.forEach { self.session.removeInput($0) }
                self.session.commitConfiguration()
            }
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            guard ok else {
                DispatchQueue.main.async { self.message = "Microphone access is off, so the video will have no sound." }
                return
            }
            self.queue.async {
                let hasMic = self.session.inputs.contains { ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true }
                guard !hasMic, let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic) else { return }
                self.session.beginConfiguration()
                if self.session.canAddInput(input) { self.session.addInput(input) }
                self.session.commitConfiguration()
            }
        }
    }

    /// Holds focus, exposure and white balance steady while recording, so the ball keeps the same colour
    /// and the lens does not hunt when a player walks past. Called on `queue`.
    private func setLocked(_ locked: Bool, exposure: Bool) {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        let focus: AVCaptureDevice.FocusMode = locked ? .locked : .continuousAutoFocus
        if d.isFocusModeSupported(focus) { d.focusMode = focus }
        guard exposure || !locked else { return }
        let exposureMode: AVCaptureDevice.ExposureMode = locked ? .locked : .continuousAutoExposure
        if d.isExposureModeSupported(exposureMode) { d.exposureMode = exposureMode }
        let balance: AVCaptureDevice.WhiteBalanceMode = locked ? .locked : .continuousAutoWhiteBalance
        if d.isWhiteBalanceModeSupported(balance) { d.whiteBalanceMode = balance }
    }

    func requestAndConfigure(lens: Lens, mode: Mode) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure(lens: lens, mode: mode)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    if ok { self.configure(lens: lens, mode: mode) } else { self.message = "Camera access is off. Turn it on in Settings > LineTracker." }
                }
            }
        default:
            message = "Camera access is off. Turn it on in Settings > LineTracker."
        }
    }

    private func bestFormat(_ d: AVCaptureDevice, _ mode: Mode) -> AVCaptureDevice.Format? {
        let (w, h) = mode.size
        return d.formats.filter { f in
            let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return dims.width == w && dims.height == h &&
                f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= mode.fps - 0.5 }
        }.max { a, b in a.videoFieldOfView < b.videoFieldOfView }   // widest view of the court
    }

    func configure(lens: Lens, mode: Mode) {
        queue.async {
            self.session.beginConfiguration()
            defer { self.session.commitConfiguration() }
            self.session.inputs.filter { ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.video) == true }.forEach { self.session.removeInput($0) }
            guard let d = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back) else {
                DispatchQueue.main.async { self.message = "This iPhone has no \(lens.label) camera." }
                return
            }
            let modes = Mode.allCases.filter { self.bestFormat(d, $0) != nil }
            let useMode = modes.contains(mode) ? mode : (modes.first ?? mode)
            do {
                let input = try AVCaptureDeviceInput(device: d)
                guard self.session.canAddInput(input) else { throw NSError(domain: "camera", code: 1) }
                self.session.addInput(input)
                if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) {
                    self.session.addOutput(self.output)
                }
                self.session.sessionPreset = .inputPriority
                if let f = self.bestFormat(d, useMode) {
                    try d.lockForConfiguration()
                    d.activeFormat = f
                    let dur = CMTime(value: 1, timescale: CMTimeScale(useMode.fps))
                    d.activeVideoMinFrameDuration = dur
                    d.activeVideoMaxFrameDuration = dur
                    // ask auto-exposure to keep the shutter at 1/1000 s or faster when it can
                    let fast = CMTime(value: 1, timescale: 1000)
                    let minDur = f.minExposureDuration
                    let maxDur = f.maxExposureDuration
                    if CMTimeCompare(fast, minDur) >= 0 && CMTimeCompare(fast, maxDur) <= 0 {
                        d.activeMaxExposureDuration = fast
                    }
                    if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                    d.unlockForConfiguration()
                }
                if let c = self.output.connection(with: .video) {
                    if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .off }
                }
                self.device = d
                self.currentMode = useMode
                self.currentLens = lens
                DispatchQueue.main.async {
                    self.supportedModes = modes
                    self.isConfigured = true
                    self.message = useMode == mode ? nil : "\(mode.label) isn't available on this camera; using \(useMode.label)."
                    self.attachRotation()
                }
            } catch {
                DispatchQueue.main.async { self.message = "Couldn't start the camera: \(error.localizedDescription)" }
            }
        }
        queue.async { if !self.session.isRunning { self.session.startRunning() } }
    }

    private func attachRotation() {
        guard let d = device, let layer = previewLayer else { return }
        let coord = AVCaptureDevice.RotationCoordinator(device: d, previewLayer: layer)
        rotation = coord
        layer.connection?.videoRotationAngle = coord.videoRotationAngleForHorizonLevelPreview
        rotationObservation = coord.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak layer] c, _ in
            DispatchQueue.main.async { layer?.connection?.videoRotationAngle = c.videoRotationAngleForHorizonLevelPreview }
        }
    }

    func stopSession() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func startRecording(lockExposure: Bool) {
        guard !output.isRecording else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = MatchStore.videosFolder.appendingPathComponent("match-\(f.string(from: Date())).mov")
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 0
        let mode = currentMode, lens = currentLens
        queue.async {
            if let c = self.output.connection(with: .video) {
                if c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
                if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .off }
            }
            // write the lens field of view next to the video for calibration
            if let d = self.device {
                let dims = CMVideoFormatDescriptionGetDimensions(d.activeFormat.formatDescription)
                let landscape = Int(angle) % 180 == 0
                let w = Double(landscape ? dims.width : dims.height), h = Double(landscape ? dims.height : dims.width)
                let fov = Double(d.activeFormat.videoFieldOfView)
                // videoFieldOfView is across the sensor's long side; in portrait that is the frame's height
                let hfov: Double? = landscape ? fov : nil
                let info = RecordingInfo(fps: mode.fps, width: w, height: h, lens: lens.rawValue, horizontalFOV: hfov)
                if let data = try? JSONEncoder().encode(info) {
                    try? data.write(to: MatchStore.recordingInfoURL(url.lastPathComponent))
                }
            }
            self.setLocked(true, exposure: lockExposure)
            self.output.startRecording(to: url, recordingDelegate: self)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isRecording = true
            self.startDate = Date()
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, let s = self.startDate else { return }
                self.elapsed = Date().timeIntervalSince(s)
            }
        }
    }

    func stopRecording() {
        queue.async { if self.output.isRecording { self.output.stopRecording() } }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async { self.setLocked(false, exposure: true) }
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.isRecording = false
            self.elapsed = 0
            if let e = error as NSError?, (e.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) != true {
                self.message = "Recording stopped: \(e.localizedDescription)"
                return
            }
            self.finishedRecording = outputFileURL
        }
    }
}

/// UIKit preview layer wrapped for SwiftUI.
struct CameraPreview: UIViewRepresentable {
    let recorder: CameraRecorder

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = recorder.session
        v.previewLayer.videoGravity = .resizeAspect
        recorder.previewLayer = v.previewLayer
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
