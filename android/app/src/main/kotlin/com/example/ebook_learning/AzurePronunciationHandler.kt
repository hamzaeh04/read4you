package com.example.ebook_learning

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.microsoft.cognitiveservices.speech.PronunciationAssessmentConfig
import com.microsoft.cognitiveservices.speech.PronunciationAssessmentGradingSystem
import com.microsoft.cognitiveservices.speech.PronunciationAssessmentGranularity
import com.microsoft.cognitiveservices.speech.PronunciationAssessmentResult
import com.microsoft.cognitiveservices.speech.PropertyId
import com.microsoft.cognitiveservices.speech.SpeechConfig
import com.microsoft.cognitiveservices.speech.SpeechRecognizer
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.URI
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Bridges Flutter to the Azure Cognitive Services Speech SDK for real-time,
 * continuous pronunciation assessment.
 *
 * One [SpeechRecognizer] session runs per [start] call, using the device's
 * default microphone directly — there's no fixed-duration chunking on our
 * side at all. Azure's own silence detection decides when one utterance
 * ends and the next begins, so results stream back to Dart as
 * [EventChannel] events exactly when the service actually has something to
 * report, not on an artificial timer.
 */
class AzurePronunciationHandler(
    private val context: Context,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val mainHandler = Handler(Looper.getMainLooper())

    // Flutter delivers MethodChannel calls on the platform (UI) thread by
    // default. Constructing/closing a SpeechRecognizer is real, sometimes
    // slow native + network work — running it there froze the whole app
    // ("Skipped N frames", the mic button appearing to not respond). This
    // single background thread also serializes every start/stop so two of
    // them can never run concurrently and race for the mic/audio session,
    // which was independently causing overlapping recognizer instances to
    // pile up.
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()

    private var eventSink: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        eventSink = sink
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val referenceText = call.argument<String>("referenceText") ?: ""
                val endpoint = call.argument<String>("endpoint") ?: ""
                val apiKey = call.argument<String>("apiKey") ?: ""
                executor.execute {
                    start(referenceText, endpoint, apiKey)
                    mainHandler.post { result.success(null) }
                }
            }
            "stop" -> {
                executor.execute {
                    stop()
                    mainHandler.post { result.success(null) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun buildSpeechConfig(endpoint: String, apiKey: String): SpeechConfig {
        val speechConfig = SpeechConfig.fromEndpoint(URI(endpoint), apiKey)
        speechConfig.speechRecognitionLanguage = "en-US"

        // Pronunciation assessment is aimed at readers with natural
        // pauses between phrases — extend the silence timeout used to
        // decide an utterance has finished well beyond plain STT's
        // short default, so a brief pause mid-sentence doesn't cut the
        // utterance early.
        speechConfig.setProperty(PropertyId.SpeechServiceConnection_EndSilenceTimeoutMs, "3000")
        return speechConfig
    }

    // Runs on [executor]. Always constructs a fresh recognizer — there was
    // previously a "warm" recognizer pre-built ahead of time to hide
    // connection-setup latency, but building a SpeechRecognizer turns out
    // to open the AudioRecord handle on the mic immediately, well before
    // recognition actually starts. Pre-building one ahead of the reader
    // tapping the mic meant a second live audio-session claim sitting
    // around contending with whatever session was already active, which
    // is what produced the stuck-mic/ANR behaviour. Simplicity and
    // reliability win here over shaving latency off the first utterance.
    private fun start(referenceText: String, endpoint: String, apiKey: String) {
        stop()

        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            emit(
                mapOf(
                    "type" to "error",
                    "message" to "Microphone permission not granted",
                ),
            )
            return
        }

        try {
            val reco = SpeechRecognizer(buildSpeechConfig(endpoint, apiKey), "en-US")

            val pronunciationConfig = PronunciationAssessmentConfig(
                referenceText,
                PronunciationAssessmentGradingSystem.HundredMark,
                PronunciationAssessmentGranularity.Phoneme,
                true,
            )
            pronunciationConfig.enableProsodyAssessment()
            pronunciationConfig.applyTo(reco)

            reco.recognizing.addEventListener { _, e ->
                emit(
                    mapOf(
                        "type" to "partial",
                        "text" to e.result.text,
                    ),
                )
            }

            reco.recognized.addEventListener { _, e ->
                val pronResult = PronunciationAssessmentResult.fromResult(e.result)
                val words = pronResult.words.map { w ->
                    mapOf(
                        "word" to w.word,
                        "errorType" to w.errorType,
                        "accuracyScore" to w.accuracyScore,
                    )
                }
                emit(
                    mapOf(
                        "type" to "final",
                        "text" to e.result.text,
                        "words" to words,
                        "accuracyScore" to pronResult.accuracyScore,
                        "fluencyScore" to pronResult.fluencyScore,
                        "pronunciationScore" to pronResult.pronunciationScore,
                        "completenessScore" to pronResult.completenessScore,
                        "prosodyScore" to pronResult.prosodyScore,
                    ),
                )
            }

            reco.canceled.addEventListener { _, e ->
                emit(
                    mapOf(
                        "type" to "error",
                        "message" to e.errorDetails,
                    ),
                )
            }

            // Fires once the session with the service has genuinely begun
            // — the real signal that recognition is live, as opposed to a
            // guess at how long connecting takes. The Dart/UI side uses
            // this instead of a fixed timer to know when it's actually
            // safe to let the reader start talking.
            reco.sessionStarted.addEventListener { _, _ ->
                emit(mapOf("type" to "started"))
            }

            recognizer = reco
            reco.startContinuousRecognitionAsync()
        } catch (e: Exception) {
            emit(
                mapOf(
                    "type" to "error",
                    "message" to (e.message ?: "Unknown error starting recognizer"),
                ),
            )
        }
    }

    // Runs on [executor]. Waits for the SDK to actually acknowledge the
    // stop before closing — closing while stopContinuousRecognitionAsync()
    // is still in flight is what produced the SDK's own "Timeout while
    // waiting for service to stop" error and left the mic/audio session in
    // a bad state for whatever recognizer came next. Bounded so a stop
    // that never acknowledges can't hang the mic button forever.
    private fun stop() {
        val reco = recognizer ?: return
        recognizer = null

        try {
            reco.stopContinuousRecognitionAsync().get(5, TimeUnit.SECONDS)
        } catch (_: Exception) {
            // Didn't settle cleanly in time — still proceed to close below
            // so the recognizer isn't leaked forever.
        }

        try {
            reco.close()
        } catch (_: Exception) {
            // Already stopped/disposed, or close() itself hit an internal
            // race — we've already dropped our own reference above, so
            // it's safe to just swallow this rather than crash the method
            // call.
        }
    }

    private fun emit(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    fun dispose() {
        executor.execute { stop() }
        eventSink = null
    }
}
