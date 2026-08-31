import Flutter
import MicrosoftCognitiveServicesSpeech

/// Bridges Flutter to the Azure Cognitive Services Speech SDK for real-time,
/// continuous pronunciation assessment — the iOS counterpart to the
/// Android Kotlin `AzurePronunciationHandler`.
///
/// One `SPXSpeechRecognizer` session runs per `start` call, using the
/// device's default microphone directly — there's no fixed-duration
/// chunking on our side at all. Azure's own silence detection decides when
/// one utterance ends and the next begins, so results stream back to Dart
/// as event-channel events exactly when the service actually has something
/// to report, not on an artificial timer.
class AzurePronunciationHandler: NSObject, FlutterStreamHandler {
    private var eventSink: FlutterEventSink?
    private var recognizer: SPXSpeechRecognizer?

    // Flutter delivers method calls on the main thread by default.
    // Constructing/stopping a SPXSpeechRecognizer is real, sometimes slow
    // native + network work — running it there would freeze the app's UI.
    // This serial queue also ensures a start and a stop can never run
    // concurrently and race for the mic/audio session.
    private let queue = DispatchQueue(label: "azure-pronunciation-handler")

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        self.eventSink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        self.eventSink = nil
        return nil
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "start":
            let args = call.arguments as? [String: Any]
            let referenceText = args?["referenceText"] as? String ?? ""
            let endpoint = args?["endpoint"] as? String ?? ""
            let apiKey = args?["apiKey"] as? String ?? ""
            queue.async { [weak self] in
                self?.start(referenceText: referenceText, endpoint: endpoint, apiKey: apiKey)
                DispatchQueue.main.async { result(nil) }
            }
        case "stop":
            queue.async { [weak self] in
                self?.stop()
                DispatchQueue.main.async { result(nil) }
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func buildSpeechConfig(endpoint: String, apiKey: String) -> SPXSpeechConfiguration? {
        guard let speechConfig = try? SPXSpeechConfiguration(endpoint: endpoint, subscription: apiKey) else {
            return nil
        }
        speechConfig.speechRecognitionLanguage = "en-US"

        // Pronunciation assessment is aimed at readers with natural pauses
        // between phrases — extend the silence timeout used to decide an
        // utterance has finished well beyond plain STT's short default, so
        // a brief pause mid-sentence doesn't cut the utterance early.
        speechConfig.setPropertyTo("3000", by: SPXPropertyId.speechServiceConnectionEndSilenceTimeoutMs)
        return speechConfig
    }

    // Runs on [queue]. Always constructs a fresh recognizer — there was
    // previously a "warm" recognizer pre-built ahead of time to hide
    // connection-setup latency, but building a SPXSpeechRecognizer turns
    // out to claim the audio session immediately, well before recognition
    // actually starts. Pre-building one ahead of the reader tapping the
    // mic meant a second live audio-session claim sitting around
    // contending with whatever session was already active, which produced
    // stuck-mic/hang behaviour. Simplicity and reliability win here over
    // shaving latency off the first utterance.
    private func start(referenceText: String, endpoint: String, apiKey: String) {
        stop()

        guard let speechConfig = buildSpeechConfig(endpoint: endpoint, apiKey: apiKey) else {
            emit(["type": "error", "message": "Failed to create speech config"])
            return
        }
        guard let reco = try? SPXSpeechRecognizer(speechConfiguration: speechConfig, language: "en-US") else {
            emit(["type": "error", "message": "Failed to create recognizer"])
            return
        }

        guard let pronunciationConfig = try? SPXPronunciationAssessmentConfiguration(
            referenceText,
            gradingSystem: .hundredMark,
            granularity: .phoneme,
            enableMiscue: true
        ) else {
            emit(["type": "error", "message": "Failed to create pronunciation assessment config"])
            return
        }
        pronunciationConfig.enableProsodyAssessment()
        try? pronunciationConfig.apply(to: reco)

        reco.addRecognizingEventHandler { [weak self] _, evt in
            self?.emit(["type": "partial", "text": evt.result.text ?? ""])
        }

        reco.addRecognizedEventHandler { [weak self] _, evt in
            guard let pronResult = SPXPronunciationAssessmentResult(evt.result) else { return }
            let words = (pronResult.words ?? []).map { w -> [String: Any?] in
                [
                    "word": w.word,
                    "errorType": w.errorType,
                    "accuracyScore": w.accuracyScore,
                ]
            }
            self?.emit([
                "type": "final",
                "text": evt.result.text ?? "",
                "words": words,
                "accuracyScore": pronResult.accuracyScore,
                "fluencyScore": pronResult.fluencyScore,
                "pronunciationScore": pronResult.pronunciationScore,
                "completenessScore": pronResult.completenessScore,
                "prosodyScore": pronResult.prosodyScore,
            ])
        }

        reco.addCanceledEventHandler { [weak self] _, evt in
            self?.emit(["type": "error", "message": evt.errorDetails ?? "Recognition canceled"])
        }

        // Fires once the session with the service has genuinely begun —
        // the real signal that recognition is live, as opposed to a guess
        // at how long connecting takes. The Dart/UI side uses this instead
        // of a fixed timer to know when it's actually safe to let the
        // reader start talking.
        reco.addSessionStartedEventHandler { [weak self] _, _ in
            self?.emit(["type": "started"])
        }

        recognizer = reco
        try? reco.startContinuousRecognition()
    }

    // Runs on [queue]. `stopContinuousRecognition()` is already the
    // blocking/synchronous variant, so it waits for the service to
    // acknowledge the stop before returning — unlike the Android SDK,
    // there's no separate close() call racing it afterward.
    private func stop() {
        guard let reco = recognizer else { return }
        recognizer = nil
        try? reco.stopContinuousRecognition()
    }

    private func emit(_ payload: [String: Any?]) {
        DispatchQueue.main.async { [weak self] in
            self?.eventSink?(payload)
        }
    }

    func dispose() {
        queue.async { [weak self] in self?.stop() }
        eventSink = nil
    }
}
