import Foundation
import Speech
import AVFoundation

/// Apple's speech recognition, kept running for as long as the page wants it.
/// It listens through its own microphone tap, or, while the camera is on, through the camera's
/// audio so the two never fight over the microphone.
final class SpeechEngine {
    private let emit: ([String: Any]) -> Void
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()

    private var currentId = 0
    private var index = 0
    private var wanted = false
    private var engineRunning = false
    private var language = "en-GB"
    /// Words of the line the actor is about to say, so recognition expects them.
    private var hints: [String] = []
    /// Quick failures with no words (usually no internet): after two, stay on the iPhone's own model.
    private var quickFailures = 0

    /// Set by the camera while it is running: audio then arrives through `append(_:)`.
    var usesCameraAudio = false {
        didSet {
            if usesCameraAudio { stopEngine() } else if wanted { startEngine() }
        }
    }

    init(emit: @escaping ([String: Any]) -> Void) { self.emit = emit }

    func start(id: Int, language: String) {
        endTask()
        hints = []
        quickFailures = 0
        currentId = id
        self.language = language
        index = 0
        wanted = true
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else { return self.fail(id, "not-allowed") }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard granted else { return self.fail(id, "not-allowed") }
                        guard self.wanted, self.currentId == id else { return }
                        self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
                            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-GB"))
                        self.beginTask()
                        if !self.usesCameraAudio { self.startEngine() }
                        self.emit(["type": "srStart", "id": id])
                    }
                }
            }
        }
    }

    /// The page says which line comes next: prime recognition with its words and start a fresh
    /// recognition for it, so an earlier mishearing can't spill into this line.
    func context(id: Int, text: String) {
        guard id == currentId else { return }
        var seen = Set<String>(), words: [String] = []
        for w in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }) {
            let s = String(w)
            if s.count > 1, seen.insert(s).inserted { words.append(s) }
        }
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = phrase.split(separator: " ").suffix(4).joined(separator: " ")
        hints = Array(([phrase, tail] + words).filter { !$0.isEmpty }.prefix(100))
        guard wanted, recognizer != nil else { return }
        let oldReq: SFSpeechAudioBufferRecognitionRequest?
        lock.lock(); oldReq = request; lock.unlock()
        let oldTask = task
        index += 1
        beginTask()          // the new request takes the audio from here on
        oldReq?.endAudio()
        oldTask?.cancel()
    }

    func stop(id: Int) {
        guard id == currentId else { return }
        wanted = false
        endTask()
        stopEngine()
        emit(["type": "srEnd", "id": id])
    }

    func resumeAfterInterruption() {
        guard wanted else { return }
        if !usesCameraAudio { stopEngine(); startEngine() }
    }

    /// Audio from the camera's microphone while it is running.
    func append(_ sampleBuffer: CMSampleBuffer) {
        lock.lock(); let req = request; lock.unlock()
        req?.appendAudioSampleBuffer(sampleBuffer)
    }

    // MARK: Private

    private func fail(_ id: Int, _ error: String) {
        wanted = false
        emit(["type": "srError", "id": id, "error": error])
        emit(["type": "srEnd", "id": id])
    }

    private func beginTask() {
        guard wanted, let recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        // Let iOS use Apple's servers when online: they hear names and quick speech better than the
        // on-device model. Each recognition is restarted per line, so the one-minute limit doesn't bite.
        req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition && quickFailures >= 2
        req.addsPunctuation = false
        req.contextualStrings = hints
        lock.lock(); request = req; lock.unlock()

        let myId = currentId, myIndex = index, began = Date()
        var heardAny = false
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.wanted, self.currentId == myId, self.index == myIndex else { return }
                if let result {
                    heardAny = true
                    self.emit(["type": "srResult", "id": myId, "i": myIndex,
                               "text": result.bestTranscription.formattedString, "final": result.isFinal])
                    if result.isFinal { self.next(after: 0) }
                } else if error != nil {
                    if !heardAny && Date().timeIntervalSince(began) < 2 { self.quickFailures += 1 }
                    // Recognition gave up (silence, time limit, a hiccup): start a fresh one and carry on.
                    self.next(after: 0.25)
                }
            }
        }
    }

    private func next(after delay: Double) {
        index += 1
        endTask()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.beginTask() }
    }

    private func endTask() {
        lock.lock(); let req = request; request = nil; lock.unlock()
        req?.endAudio()
        task?.cancel()
        task = nil
    }

    private func startEngine() {
        guard !engineRunning else { return }
        AudioSetup.configure()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock(); let req = self.request; self.lock.unlock()
            req?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
            engineRunning = true
        } catch {
            input.removeTap(onBus: 0)
            emit(["type": "srError", "id": currentId, "error": "audio-capture"])
        }
    }

    private func stopEngine() {
        guard engineRunning else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        engineRunning = false
    }
}
