import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Reads a single word aloud — backs the "hear it" control shown on a
/// mispronounced word so the reader has a model pronunciation to retry
/// against.
class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  VoidCallback? _onStart;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;

    // Without this, `speak()`'s future resolves as soon as playback is
    // queued, not when it actually finishes — callers that need to know
    // when the speaker has gone quiet again (e.g. to safely resume mic
    // listening) would otherwise get no signal to wait for.
    await _tts.awaitSpeakCompletion(true);

    // The engine can spend real time getting ready — spinning up and
    // loading a voice, especially on the very first call — before any
    // sound actually plays. This fires from the engine's own start
    // callback once audio genuinely begins, not a guess, so callers can
    // show a "preparing" state for exactly that gap instead of the button
    // looking unresponsive.
    _tts.setStartHandler(() => _onStart?.call());
  }

  Future<void> speak(String text, {VoidCallback? onStart}) async {
    await _ensureInitialized();
    _onStart = onStart;

    await _tts.stop();
    await _tts.speak(text);
  }

  void dispose() {
    _tts.stop();
  }
}
