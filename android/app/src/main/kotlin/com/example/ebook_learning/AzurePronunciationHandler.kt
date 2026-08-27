package com.example.ebook_learning

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.microsoft.cognitiveservices.speech.Connection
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
    private var eventSink: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null

    // A recognizer created and connected ahead of time, before the reader
    // has actually tapped the mic. Establishing the TLS/WebSocket
    // connection to the Speech Service is what makes the *first* utterance
    // of a session noticeably slower than the ones that follow it — once
    // the socket is up, recognition itself is fast. Opening that
    // connection early and reusing this exact recognizer in [start] hides
    // that latency behind whatever the reader was doing before they tapped
    // the mic (reading the page, deciding to start, etc).
    private var warmRecognizer: SpeechRecognizer? = null
    private var warmConnection: Connection? = null
    private var warmEndpoint: String? = null
    private var warmApiKey: String? = null

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        eventSink = sink
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "warmUp" -> {
                val endpoint = call.argument<String>("endpoint") ?: ""
                val apiKey = call.argument<String>("apiKey") ?: ""
                warmUp(endpoint, apiKey)
                result.success(null)
            }
            "start" -> {
                val referenceText = call.argument<String>("referenceText") ?: ""
                val endpoint = call.argument<String>("endpoint") ?: ""
                val apiKey = call.argument<String>("apiKey") ?: ""
                start(referenceText, endpoint, apiKey)
                result.success(null)
            }
            "stop" -> {
                stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Creates a recognizer against [endpoint]/[apiKey] and opens its
     * connection immediately, without starting recognition or touching the
     * microphone. Safe to call speculatively (e.g. as soon as a page is
     * loaded, well before the reader taps the mic) — [start] will pick up
     * this exact recognizer if it's still around and still matches.
     */
    private fun warmUp(endpoint: String, apiKey: String) {
        if (warmRecognizer != null && warmEndpoint == endpoint && warmApiKey == apiKey) {
            return
        }

        closeWarm()

        try {
            val reco = SpeechRecognizer(buildSpeechConfig(endpoint, apiKey), "en-US")
            val connection = Connection.fromRecognizer(reco)
            connection.openConnection(true)

            warmRecognizer = reco
            warmConnection = connection
            warmEndpoint = endpoint
            warmApiKey = apiKey
        } catch (_: Exception) {
            // Best-effort — start() falls back to creating its own
            // recognizer if no warm one is available.
            closeWarm()
        }
    }

    private fun closeWarm() {
        warmConnection?.close()
        warmConnection = null

        warmRecognizer?.close()
        warmRecognizer = null

        warmEndpoint = null
        warmApiKey = null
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
            val reusingWarm = warmRecognizer != null && warmEndpoint == endpoint && warmApiKey == apiKey
            val reco = if (reusingWarm) {
                warmRecognizer!!
            } else {
                closeWarm()
                SpeechRecognizer(buildSpeechConfig(endpoint, apiKey), "en-US")
            }
            if (reusingWarm) {
                warmRecognizer = null
                warmConnection = null
                warmEndpoint = null
                warmApiKey = null
            }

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

    private fun stop() {
        val reco = recognizer ?: return
        recognizer = null

        try {
            reco.stopContinuousRecognitionAsync()
        } catch (_: Exception) {
            // Already stopped/disposed — nothing to do.
        }

        try {
            reco.close()
        } catch (_: Exception) {
            // The recognizer can still be mid async-start/stop internally
            // when this runs (e.g. start() was called again quickly, or
            // the previous startContinuousRecognitionAsync() never
            // settled because the mic failed to open) — close() throws in
            // that case, but we've already dropped our own reference to
            // it above, so it's safe to just swallow this rather than
            // crash the method call.
        }

        // Deliberately NOT re-warming a connection here: constructing a new
        // SpeechRecognizer right on top of one that's still mid-teardown
        // can contend with it for the mic/audio session, which showed up
        // as the stop button being slow/unreliable to actually silence the
        // mic. The Dart side calls warmUp() again as its own decoupled
        // follow-up call once this method call has fully returned, instead.
    }

    private fun emit(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    fun dispose() {
        stop()
        closeWarm()
        eventSink = null
    }
}
