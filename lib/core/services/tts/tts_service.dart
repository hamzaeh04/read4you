import 'package:flutter_tts/flutter_tts.dart';

/// Reads a single word aloud — backs the "hear it" control shown on a
/// mispronounced word so the reader has a model pronunciation to retry
/// against.
class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _awaitCompletionSet = false;

  Future<void> speak(String text) async {
    // Without this, `speak()`'s future resolves as soon as playback is
    // queued, not when it actually finishes — callers that need to know
    // when the speaker has gone quiet again (e.g. to safely resume mic
    // listening) would otherwise get no signal to wait for.
    if (!_awaitCompletionSet) {
      await _tts.awaitSpeakCompletion(true);
      _awaitCompletionSet = true;
    }

    await _tts.stop();
    await _tts.speak(text);
  }

  void dispose() {
    _tts.stop();
  }
}
