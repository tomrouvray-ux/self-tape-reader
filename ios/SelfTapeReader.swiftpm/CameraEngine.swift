import UIKit
import AVFoundation
import Photos

/// Shows the camera behind the page and records takes, which are saved to Photos.
/// Its microphone audio also feeds speech recognition while it runs, so there is only ever one microphone user.
final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let emit: ([String: Any]) -> Void
    private let previewView: PreviewView
    private weak var speech: SpeechEngine?

    private let session = AVCaptureSession()
    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "camera")

    // Touched only on `queue`.
    private var recording = false
    private var writer: AVAssetWriter?
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var firstTime = CMTime.invalid
    private var lastTime = CMTime.invalid
    private var fileURL: URL?

    private var front = true
    private var mirror = true

    init(previewView: PreviewView, speech: SpeechEngine, emit: @escaping ([String: Any]) -> Void) {
        self.previewView = previewView
        self.speech = speech
        self.emit = emit
        super.init()
        previewView.previewLayer.session = session
        previewView.previewLayer.videoGravity = .resizeAspectFill
    }

    func start(front: Bool, mirror: Bool) {
        self.front = front
        self.mirror = mirror
        AVCaptureDevice.requestAccess(for: .video) { videoOK in
            AVCaptureDevice.requestAccess(for: .audio) { audioOK in
                guard videoOK else {
                    self.emit(["type": "camError", "message": "Camera access is off. Turn it on in Settings, Self-Tape Reader, Camera."])
                    return
                }
                self.queue.async {
                    self.configure(withAudio: audioOK)
                    if !self.session.isRunning { self.session.startRunning() }
                    DispatchQueue.main.async {
                        self.previewView.isHidden = false
                        self.speech?.usesCameraAudio = audioOK
                        self.updateOrientation()
                        self.setMirror(mirror)
                        self.emit(["type": "camReady"])
                    }
                }
            }
        }
    }

    func stop() {
        queue.async {
            if self.recording { self.finishRecording() }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async {
                self.previewView.isHidden = true
                self.speech?.usesCameraAudio = false
            }
        }
    }

    func setMirror(_ on: Bool) {
        mirror = on
        guard let c = previewView.previewLayer.connection, c.isVideoMirroringSupported else { return }
        c.automaticallyAdjustsVideoMirroring = false
        c.isVideoMirrored = on && front
    }

    /// Keeps the preview and the recording the right way up as the phone turns.
    func updateOrientation() {
        guard let o = currentVideoOrientation() else { return }
        if let c = previewView.previewLayer.connection, c.isVideoOrientationSupported { c.videoOrientation = o }
        queue.async {
            if !self.recording, let c = self.videoOut.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = o }
        }
    }

    func startRecording() {
        updateOrientation()
        queue.async {
            guard !self.recording else { return }
            self.writer = nil
            self.firstTime = .invalid
            self.lastTime = .invalid
            self.recording = true
        }
    }

    func stopRecording() {
        queue.async { if self.recording { self.finishRecording() } }
    }

    // MARK: Capture

    private func configure(withAudio: Bool) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Keep the app's own audio set-up, so the reader still plays through the loudspeaker.
        session.automaticallyConfiguresApplicationAudioSession = false
        session.usesApplicationAudioSession = true
        session.inputs.forEach { session.removeInput($0) }

        let position: AVCaptureDevice.Position = front ? .front : .back
        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
           let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
            session.addInput(input)
        }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        else if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

        if withAudio, let mic = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
            session.addInput(input)
        }
        if !session.outputs.contains(videoOut), session.canAddOutput(videoOut) {
            videoOut.alwaysDiscardsLateVideoFrames = false
            videoOut.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(videoOut)
        }
        if withAudio, !session.outputs.contains(audioOut), session.canAddOutput(audioOut) {
            audioOut.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(audioOut)
        }
        // The take itself is never mirrored, whatever the preview shows.
        if let c = videoOut.connection(with: .video), c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = false
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut { speech?.append(sampleBuffer) }
        guard recording else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        if writer == nil {
            // Start the file on the first picture, sized to match it.
            guard output === videoOut, let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
            let dims = CMVideoFormatDescriptionGetDimensions(format)
            guard makeWriter(width: Int(dims.width), height: Int(dims.height)), let writer else { recording = false; return }
            writer.startWriting()
            writer.startSession(atSourceTime: time)
            firstTime = time
        }
        guard let writer, writer.status == .writing else { return }

        if output === videoOut {
            if let videoIn, videoIn.isReadyForMoreMediaData, videoIn.append(sampleBuffer) { lastTime = time }
        } else if output === audioOut, CMTimeCompare(time, firstTime) >= 0 {
            if let audioIn, audioIn.isReadyForMoreMediaData { audioIn.append(sampleBuffer) }
        }
    }

    private func makeWriter(width: Int, height: Int) -> Bool {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: url)
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000]
        ])
        video.expectsMediaDataInRealTime = true
        guard w.canAdd(video) else { return false }
        w.add(video)
        let audioSettings = audioOut.recommendedAudioSettingsForAssetWriter(writingTo: .mp4) ?? [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 44_100, AVEncoderBitRateKey: 128_000
        ]
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audio.expectsMediaDataInRealTime = true
        if w.canAdd(audio) { w.add(audio); audioIn = audio } else { audioIn = nil }
        writer = w
        videoIn = video
        fileURL = url
        return true
    }

    // Runs on `queue`.
    private func finishRecording() {
        recording = false
        guard let writer, writer.status == .writing, let url = fileURL else {
            self.writer = nil
            emit(["type": "recSaved", "ok": false, "message": "Nothing was recorded. Try again."])
            return
        }
        let seconds = CMTimeGetSeconds(CMTimeSubtract(lastTime, firstTime))
        videoIn?.markAsFinished()
        audioIn?.markAsFinished()
        self.writer = nil
        writer.finishWriting { [weak self] in
            guard let self else { return }
            guard writer.status == .completed else {
                self.emit(["type": "recSaved", "ok": false, "message": "The take could not be written (\(writer.error?.localizedDescription ?? "unknown error"))."])
                return
            }
            self.saveToPhotos(url, seconds: seconds.isFinite ? seconds : 0)
        }
    }

    private func saveToPhotos(_ url: URL, seconds: Double) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.emit(["type": "recSaved", "ok": false, "message": "Photos access is off, so the take could not be saved. Turn it on in Settings, Self-Tape Reader, Photos."])
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { ok, error in
                try? FileManager.default.removeItem(at: url)
                self.emit(["type": "recSaved", "ok": ok, "dur": seconds,
                           "message": ok ? "" : "The take could not be saved to Photos (\(error?.localizedDescription ?? "unknown error"))."])
            }
        }
    }

    private func currentVideoOrientation() -> AVCaptureVideoOrientation? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.interfaceOrientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return nil
        }
    }
}

/// A view whose layer is the camera preview.
final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    override init(frame: CGRect) { super.init(frame: frame); isHidden = true; backgroundColor = .black }
    required init?(coder: NSCoder) { super.init(coder: coder); isHidden = true }
}
