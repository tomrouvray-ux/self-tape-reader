import Foundation
import AVFoundation

/// The reader's voice: Apple's voices (including any Enhanced or Premium ones downloaded in Settings),
/// and ElevenLabs clips handed over by the page.
final class VoiceEngine: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private let emit: ([String: Any]) -> Void
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var utteranceIds: [ObjectIdentifier: Int] = [:]
    private var clipId = 0

    init(emit: @escaping ([String: Any]) -> Void) {
        self.emit = emit
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }

    func voiceList() -> [[String: Any]] {
        AVSpeechSynthesisVoice.speechVoices().map { v in
            let quality: String
            switch v.quality {
            case .premium: quality = " (Premium)"
            case .enhanced: quality = " (Enhanced)"
            default: quality = ""
            }
            return ["name": v.name + quality, "lang": v.language, "voiceURI": v.identifier]
        }
    }

    func speak(id: Int, text: String, voiceId: String, language: String, rate: Double, volume: Double) {
        AudioSetup.configure()
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(identifier: voiceId) ?? AVSpeechSynthesisVoice(language: language)
        // The page's pace runs from 0.7 to 1.3, with 1 as normal speech.
        u.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate,
                     AVSpeechUtteranceDefaultSpeechRate * Float(rate)))
        u.volume = Float(volume)
        u.postUtteranceDelay = 0
        utteranceIds[ObjectIdentifier(u)] = id
        synth.speak(u)
    }

    func playClip(id: Int, base64: String, rate: Double, volume: Double) {
        AudioSetup.configure()
        player?.stop()
        guard let data = Data(base64Encoded: base64), let p = try? AVAudioPlayer(data: data) else {
            emit(["type": "clipDone", "id": id]); return
        }
        clipId = id
        p.delegate = self
        p.enableRate = true
        p.rate = Float(rate)
        p.volume = Float(volume)
        player = p
        if !p.play() { emit(["type": "clipDone", "id": id]) }
    }

    func stop() {
        utteranceIds.removeAll()
        synth.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if let id = utteranceIds.removeValue(forKey: ObjectIdentifier(utterance)) {
            emit(["type": "spoke", "id": id])
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        utteranceIds.removeValue(forKey: ObjectIdentifier(utterance))
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if player === self.player { emit(["type": "clipDone", "id": clipId]) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if player === self.player { emit(["type": "clipDone", "id": clipId]) }
    }
}
