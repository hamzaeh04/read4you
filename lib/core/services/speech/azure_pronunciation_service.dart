import 'dart:async';

import 'package:flutter/services.dart';

import '../../config/azure_speech_secrets.dart';

/// One word's pronunciation verdict from Azure, as part of an
/// [AzureFinalResult].
class AzureWordResult {
  const AzureWordResult({
    required this.word,
    required this.errorType,
    required this.accuracyScore,
  });

  factory AzureWordResult.fromMap(Map<dynamic, dynamic> map) {
    return AzureWordResult(
      word: map['word'] as String? ?? '',
      errorType: map['errorType'] as String? ?? 'Mispronunciation',
      accuracyScore: (map['accuracyScore'] as num?)?.toDouble() ?? 0,
    );
  }

  final String word;

  /// One of Azure's error types: "None" (correct), "Mispronunciation",
  /// "Omission", "Insertion", "UnexpectedBreak", "MissingBreak", "Monotone".
  final String errorType;
  final double accuracyScore;

  bool get isCorrect => errorType == 'None';
}

/// One event from the native streaming recognizer.
sealed class AzureRecognitionEvent {
  const AzureRecognitionEvent();
}

/// The recognizer's in-progress guess for the utterance still being
/// spoken — not yet graded, purely a live preview.
class AzurePartialResult extends AzureRecognitionEvent {
  const AzurePartialResult(this.text);
  final String text;
}

/// A completed, graded utterance — Azure's own silence detection decided
/// the reader paused, so this covers exactly what was said since the
/// previous final result, nothing padded with trailing silence.
///
/// The utterance-level scores are Azure's aggregate for *this* utterance
/// specifically, not a running total for the whole reading session — and
/// per Microsoft's own docs, [completenessScore] in particular is only
/// meaningful once the recognizer has settled on a final answer for the
/// utterance, not while it's still being formed.
class AzureFinalResult extends AzureRecognitionEvent {
  const AzureFinalResult({
    required this.text,
    required this.words,
    required this.accuracyScore,
    required this.fluencyScore,
    required this.pronunciationScore,
    required this.completenessScore,
    required this.prosodyScore,
  });

  factory AzureFinalResult.fromMap(Map<dynamic, dynamic> map) {
    final wordsRaw = map['words'] as List<dynamic>? ?? const [];

    return AzureFinalResult(
      text: map['text'] as String? ?? '',
      words:
          wordsRaw.map((w) => AzureWordResult.fromMap(w as Map)).toList(),
      accuracyScore: (map['accuracyScore'] as num?)?.toDouble() ?? 0,
      fluencyScore: (map['fluencyScore'] as num?)?.toDouble() ?? 0,
      pronunciationScore:
          (map['pronunciationScore'] as num?)?.toDouble() ?? 0,
      completenessScore:
          (map['completenessScore'] as num?)?.toDouble() ?? 0,
      prosodyScore: (map['prosodyScore'] as num?)?.toDouble() ?? 0,
    );
  }

  final String text;
  final List<AzureWordResult> words;
  final double accuracyScore;
  final double fluencyScore;
  final double pronunciationScore;
  final double completenessScore;
  final double prosodyScore;
}

class AzureErrorEvent extends AzureRecognitionEvent {
  const AzureErrorEvent(this.message);
  final String message;
}

/// The native session with the service has genuinely begun — recognition
/// is actually live, not just requested. Fires from the SDK's own
/// `sessionStarted` event, which lands only once the connection/handshake
/// has really completed, unlike a fixed timer guessing at how long that
/// takes.
class AzureStartedEvent extends AzureRecognitionEvent {
  const AzureStartedEvent();
}

/// Streams real-time pronunciation assessment results from Azure AI
/// Speech via native platform code — see
/// `android/.../AzurePronunciationHandler.kt` and
/// `ios/.../AzurePronunciationHandler.swift`.
///
/// There is no chunking on the Dart side at all: recording, silence-based
/// utterance segmentation, and grading all happen natively and
/// continuously for as long as [start] is running. [referenceText] is set
/// once for the whole session; each [AzureFinalResult] covers only the
/// words actually spoken in the utterance Azure just detected.
class AzurePronunciationService {
  static const _methodChannel =
      MethodChannel('ebook_learning/azure_pronunciation');
  static const _eventChannel =
      EventChannel('ebook_learning/azure_pronunciation/events');

  StreamSubscription? _subscription;

  Future<void> start({
    required String referenceText,
    required void Function(AzureRecognitionEvent event) onEvent,
  }) async {
    await stop();

    _subscription = _eventChannel.receiveBroadcastStream().listen((raw) {
      final map = raw as Map<dynamic, dynamic>;

      switch (map['type']) {
        case 'partial':
          onEvent(AzurePartialResult(map['text'] as String? ?? ''));
        case 'final':
          onEvent(AzureFinalResult.fromMap(map));
        case 'error':
          onEvent(AzureErrorEvent(
            map['message'] as String? ?? 'Unknown error',
          ));
        case 'started':
          onEvent(const AzureStartedEvent());
      }
    });

    await _methodChannel.invokeMethod('start', {
      'referenceText': referenceText,
      'endpoint': AzureSpeechSecrets.endpoint,
      'apiKey': AzureSpeechSecrets.apiKey,
    });
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;

    try {
      await _methodChannel.invokeMethod('stop');
    } on MissingPluginException {
      // No-op if start() was never called on this platform.
    }
  }
}
