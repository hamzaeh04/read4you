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

    // A recognizer created and connected ahead of time, before the reader
    // has actually tapped the mic. Establishing the TLS/WebSocket
    // connection to the Speech Service is what makes the *first* utterance
    // of a session noticeably slower than the ones that follow it — once
    // the socket is up, recognition itself is fast. Opening that
    // connection early and reusing this exact recognizer in `start` hides
    // that latency behind whatever the reader was doing before they tapped
    // the mic (reading the page, deciding to start, etc).
    private var warmRecognizer: SPXSpeechRecognizer?
    private var warmConnection: SPXConnection?
    private var warmEndpoint: String?
    private var warmApiKey: String?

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
        case "warmUp":
            let args = call.arguments as? [String: Any]
            let endpoint = args?["endpoint"] as? String ?? ""
            let apiKey = args?["apiKey"] as? String ?? ""
            warmUp(endpoint: endpoint, apiKey: apiKey)
            result(nil)
        case "start":
            let args = call.arguments as? [String: Any]
            let referenceText = args?["referenceText"] as? String ?? ""
            let endpoint = args?["endpoint"] as? String ?? ""
            let apiKey = args?["apiKey"] as? String ?? ""
            start(referenceText: referenceText, endpoint: endpoint, apiKey: apiKey)
            result(nil)
        case "stop":
            stop()
            result(nil)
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

    /// Creates a recognizer against `endpoint`/`apiKey` and opens its
    /// connection immediately, without starting recognition or touching the
    /// microphone. Safe to call speculatively (e.g. as soon as a page is
    /// loaded, well before the reader taps the mic) — `start` will pick up
    /// this exact recognizer if it's still around and still matches.
    private func warmUp(endpoint: String, apiKey: String) {
        if warmRecognizer != nil, warmEndpoint == endpoint, warmApiKey == apiKey {
            return
        }

        closeWarm()

        guard let speechConfig = buildSpeechConfig(endpoint: endpoint, apiKey: apiKey),
              let reco = try? SPXSpeechRecognizer(speechConfiguration: speechConfig, language: "en-US"),
              let connection = try? SPXConnection(from: reco) else {
            closeWarm()
            return
        }

        connection.open(true)

        warmRecognizer = reco
        warmConnection = connection
        warmEndpoint = endpoint
        warmApiKey = apiKey
    }

    private func closeWarm() {
        warmConnection?.close()
        warmConnection = nil
        warmRecognizer = nil
        warmEndpoint = nil
        warmApiKey = nil
    }

    private func start(referenceText: String, endpoint: String, apiKey: String) {
        stop()

        let reusingWarm = warmRecognizer != nil && warmEndpoint == endpoint && warmApiKey == apiKey

        let reco: SPXSpeechRecognizer
        if reusingWarm, let warmReco = warmRecognizer {
            reco = warmReco
            warmRecognizer = nil
            warmConnection = nil
            warmEndpoint = nil
            warmApiKey = nil
        } else {
            closeWarm()
            guard let speechConfig = buildSpeechConfig(endpoint: endpoint, apiKey: apiKey) else {
                emit(["type": "error", "message": "Failed to create speech config"])
                return
            }
            guard let freshReco = try? SPXSpeechRecognizer(speechConfiguration: speechConfig, language: "en-US") else {
                emit(["type": "error", "message": "Failed to create recognizer"])
                return
            }
            reco = freshReco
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

        recognizer = reco
        try? reco.startContinuousRecognition()
    }

    private func stop() {
        guard let reco = recognizer else { return }
        recognizer = nil
        try? reco.stopContinuousRecognition()

        // Deliberately NOT re-warming a connection here: constructing a new
        // recognizer right on top of one that's still mid-teardown can
        // contend with it for the mic/audio session, which showed up as
        // the stop button being slow/unreliable to actually silence the
        // mic. The Dart side calls warmUp() again as its own decoupled
        // follow-up call once this method call has fully returned, instead.
    }

    private func emit(_ payload: [String: Any?]) {
        DispatchQueue.main.async { [weak self] in
            self?.eventSink?(payload)
        }
    }

    func dispose() {
        stop()
        closeWarm()
        eventSink = nil
    }
}
