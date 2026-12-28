import AVFoundation
import CaptureCore
import Foundation
import UIKit

/// How a prompt reaches somebody who does not look at the screen. The sentences come from the signed catalog only. Never
/// blocks, because it is called between two frames.
protocol Prompter: AnyObject, Sendable {
    /// Gets the voice ready, and reads the volume and the audio route again.
    func refresh()
    /// Cuts off what is being spoken. `onEnd` is called once if the answer is `started`, from any thread.
    func speak(_ sentence: LocalizedText, onEnd: @escaping @Sendable () -> Void) -> Prompting.Speech
    func vibrate()
    /// Stops speaking.
    func close()
    /// Nil until it was read, and for outputs that the event log has no name for.
    var route: AudioRoute? { get }
}

/// The voice settings of this phone. They hold for every account on it.
enum VoiceSettings {
    static let isOnKey = "voice-guidance"
    static let volumeKey = "voice-volume"

    static var isOn: Bool { UserDefaults.standard.object(forKey: isOnKey) as? Bool ?? true }
    /// From 0 to 1, on top of the volume of the phone.
    static var volume: Float { Float(UserDefaults.standard.object(forKey: volumeKey) as? Double ?? 1) }
}

final class PhonePrompter: NSObject, Prompter, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private struct State {
        /// By language. Missing until it was looked up; nil when the phone has none.
        var voices: [AppLanguage: AVSpeechSynthesisVoice?] = [:]
        var isMuted = false
        var route: AudioRoute?
        var ends: [ObjectIdentifier: @Sendable () -> Void] = [:]
    }

    /// The speech calls may wait for the system, so they never run on the queue of the recorder.
    private let queue = DispatchQueue(label: "capture.voice")
    private let lock = NSLock()
    private var state = State()
    private let speaker = AVSpeechSynthesizer()

    override init() {
        super.init()
        // iOS then lowers other sound while a prompt is spoken, and the recorder's own audio session stays as it is.
        speaker.usesApplicationAudioSession = false
        speaker.delegate = self
    }

    var route: AudioRoute? { lock.withLock { state.route } }

    func refresh() {
        queue.async { [self] in
            let session = AVAudioSession.sharedInstance()
            let isMuted = session.outputVolume == 0, route = Self.route(session.currentRoute)
            let known = lock.withLock { state.voices.count }
            // Voices on the phone work without a network, and nothing of a task goes to a speech service.
            let voices: [(AppLanguage, AVSpeechSynthesisVoice?)] = known > 0 ? [] : [
                (.en, AVSpeechSynthesisVoice(language: "en-US")), (.id, AVSpeechSynthesisVoice(language: "id-ID")),
            ]
            lock.withLock {
                state.isMuted = isMuted
                state.route = route
                for (language, voice) in voices { state.voices.updateValue(voice, forKey: language) }
            }
        }
    }

    func speak(_ sentence: LocalizedText, onEnd: @escaping @Sendable () -> Void) -> Prompting.Speech {
        let language = AppLanguage.saved
        guard VoiceSettings.isOn, let known = lock.withLock({ state.isMuted ? nil : state.voices[language] }) else { return .silent }
        guard let voice = known else { return .noVoice }
        let utterance = AVSpeechUtterance(string: sentence.text(language.rawValue))
        utterance.voice = voice
        utterance.volume = VoiceSettings.volume
        lock.withLock { state.ends[ObjectIdentifier(utterance)] = onEnd }
        queue.async { [self] in
            if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }
            speaker.speak(utterance)
        }
        return .started
    }

    func vibrate() {
        Task { @MainActor in UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    func close() {
        queue.async { [self] in
            speaker.stopSpeaking(at: .immediate)
            let ends = lock.withLock {
                defer { state.ends = [:] }
                return state.ends
            }
            ends.values.forEach { $0() }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { end(utterance) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { end(utterance) }

    private func end(_ utterance: AVSpeechUtterance) { lock.withLock { state.ends.removeValue(forKey: ObjectIdentifier(utterance)) }?() }

    private static func route(_ route: AVAudioSessionRouteDescription) -> AudioRoute? {
        guard let output = route.outputs.first else { return AudioRoute.none }
        return switch output.portType {
        case .builtInSpeaker, .builtInReceiver: .builtIn
        case .headphones, .usbAudio, .lineOut: .wired
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: .bluetooth
        default: nil
        }
    }
}
