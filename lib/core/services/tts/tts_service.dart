import 'package:flutter_tts/flutter_tts.dart';

/// Reads a single word aloud — backs the "hear it" control shown on a
/// mispronounced word so the reader has a model pronunciation to retry
/// against.
class TtsService {
  final FlutterTts _tts = FlutterTts();

  Future<void> speak(String text) async {
    await _tts.stop();
    await _tts.speak(text);
  }

  void dispose() {
    _tts.stop();
  }
}
