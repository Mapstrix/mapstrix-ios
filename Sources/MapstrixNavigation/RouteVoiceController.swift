#if canImport(UIKit)
import AVFoundation
import MapstrixCoreNavigation
import UIKit

/// Speaks voice instructions with the system speech synthesizer, lowering other audio while it talks.
/// Like MapboxNavigation's `RouteVoiceController`: listens to a `NavigationService`'s notifications.
///
/// All speech and audio-session calls run on a private serial queue, never the main thread: on iOS 27,
/// `AVSpeechSynthesizer` and voice lookup can block synchronously on work that needs the main thread,
/// which froze the whole app.
open class RouteVoiceController: NSObject, AVSpeechSynthesizerDelegate {
    public let synthesizer = AVSpeechSynthesizer()
    /// Instruction language; defaults to the route's `speechLocale`.
    public var locale: Locale?
    private weak var service: NavigationService?
    private let queue = DispatchQueue(label: "com.mapstrix.navigation.voice", qos: .userInitiated)
    private var voices: [String: AVSpeechSynthesisVoice] = [:]  // only touched on `queue`

    public init(navigationService: NavigationService) {
        service = navigationService
        super.init()
        Self.live = Self.live.filter { $0.controller != nil } + [Weak(controller: self)]
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(didPassSpokenInstructionPoint(_:)),
                                               name: .routeControllerDidPassSpokenInstructionPoint, object: navigationService)
        NotificationCenter.default.addObserver(self, selector: #selector(didApproachRoadClosure(_:)),
                                               name: .routeControllerDidApproachRoadClosure, object: navigationService)
        NotificationCenter.default.addObserver(self, selector: #selector(willReroute), name: .routeControllerWillReroute, object: navigationService)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private struct Weak { weak var controller: RouteVoiceController? }
    private static var live: [Weak] = []
    /// With the phone and a car showing the same trip, only the first controller speaks.
    private var isSpeaker: Bool { Self.live.first { $0.controller.map { $0.service === service } ?? false }?.controller === self }

    @objc private func didPassSpokenInstructionPoint(_ n: Notification) {
        guard isSpeaker, let instruction = n.userInfo?[RouteControllerNotificationUserInfoKey.spokenInstructionKey] as? SpokenInstruction else { return }
        let progress = n.userInfo?[RouteControllerNotificationUserInfoKey.routeProgressKey] as? RouteProgress
        speak(instruction.text, locale: locale ?? progress?.route.speechLocale)
    }

    @objc private func didApproachRoadClosure(_ n: Notification) {
        let route = (n.userInfo?[RouteControllerNotificationUserInfoKey.routeProgressKey] as? RouteProgress)?.route
        let language = locale ?? route?.speechLocale
        // We have the words in English only; the screen warns in any case.
        guard isSpeaker, (language?.identifier ?? "en").hasPrefix("en") else { return }
        speak("Road reported closed ahead.", locale: language, interrupting: false)
    }

    @objc private func willReroute() {
        stopSpeaking(at: .word)
    }

    /// Stops the current prompt. Safe to call from any thread.
    public func stopSpeaking(at boundary: AVSpeechBoundary = .immediate) {
        queue.async { [synthesizer] in
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: boundary) }
        }
    }

    /// Speaks `text`, interrupting any prompt in progress. Returns at once; speech starts on a background queue.
    open func speak(_ text: String, locale: Locale? = nil) { speak(text, locale: locale, interrupting: true) }

    /// Without `interrupting`, waits for the prompt in progress: a warning must not cut off "turn left".
    private func speak(_ text: String, locale: Locale?, interrupting: Bool) {
        guard !NavigationSettings.shared.voiceMuted, !text.isEmpty else { return }
        let volume = NavigationSettings.shared.voiceVolume
        let tag = (locale ?? Locale(identifier: "en-GB")).identifier.replacingOccurrences(of: "_", with: "-")
        queue.async { [self] in
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try? session.setActive(true)
            if interrupting, synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice(for: tag)
            utterance.volume = volume
            synthesizer.speak(utterance)
        }
    }

    private func voice(for tag: String) -> AVSpeechSynthesisVoice? {
        if let cached = voices[tag] { return cached }
        let voice = AVSpeechSynthesisVoice(language: tag) ?? AVSpeechSynthesisVoice(language: "en-GB")
        voices[tag] = voice
        return voice
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        queue.async { [synthesizer] in
            guard !synthesizer.isSpeaking else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
#endif
