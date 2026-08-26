import 'package:get/get.dart';

import '../../../core/services/speech/pronunciation_check_result.dart';
import '../../../core/services/speech/pronunciation_check_service.dart';

class BookController extends GetxController {
  BookController(this._pronunciationCheck);

  final PronunciationCheckService _pronunciationCheck;

  bool isListening = false;

  /// True while a finished recording is being uploaded and graded.
  bool isChecking = false;

  // ============================================================
  // READING STATE
  // ============================================================

  /// Index (into sampleBook) of the page currently loaded for reading.
  int currentPageIndex = 0;

  /// All words on the current page.
  List<String> words = [];

  /// Words that were pronounced correctly.
  final Set<int> correctWords = {};

  /// Current word was pronounced incorrectly.
  final Set<int> wrongWords = {};

  /// Last full result returned by the pronunciation-check API.
  PronunciationCheckResult? lastResult;

  /// Called when the API reports the page can be considered read.
  Function()? onPageCompleted;

  // ============================================================
  // START READING
  // ============================================================

  Future<void> startListening() async {
    if (isListening) return;

    if (words.isEmpty) {
      print('No book words loaded.');
      return;
    }

    if (!await _pronunciationCheck.hasPermission()) {
      print('Microphone permission not granted');
      return;
    }

    correctWords.clear();
    wrongWords.clear();

    await _pronunciationCheck.startRecording();

    isListening = true;
    update();
  }

  // ============================================================
  // LOAD PAGE
  // ============================================================

  void loadPage(String text, {int pageIndex = 0}) {
    currentPageIndex = pageIndex;

    words = text
        .split(RegExp(r'\s+'))
        .where((word) => word.trim().isNotEmpty)
        .toList();

    correctWords.clear();
    wrongWords.clear();
    lastResult = null;

    update();

    print('Loaded ${words.length} words');
  }

  // ============================================================
  // STOP READING & GRADE
  // ============================================================

  /// Stops recording, uploads the whole reading attempt for grading, and
  /// colors every word by the API's per-word verdict. Unlike a streaming
  /// recognizer this only resolves once the graded result is back — there
  /// is no incremental feedback while recording.
  Future<void> stopListening() async {
    if (!isListening) return;

    isListening = false;
    isChecking = true;
    update();

    try {
      final result = await _pronunciationCheck.stopRecordingAndCheck(
        expectedText: words.join(' '),
      );

      if (result != null) {
        _applyResult(result);
      }
    } catch (e) {
      print('Pronunciation check failed: $e');
    } finally {
      isChecking = false;
      update();
    }
  }

  /// Stops and discards an in-progress recording without grading it — for
  /// leaving the reading screen mid-attempt, where uploading would be an
  /// unwanted side effect.
  Future<void> cancelListening() async {
    if (!isListening) return;

    isListening = false;
    await _pronunciationCheck.cancelRecording();

    update();
  }

  void _applyResult(PronunciationCheckResult result) {
    lastResult = result;

    print('Transcript: ${result.transcript}');
    print('Score: ${result.score}');

    correctWords.clear();
    wrongWords.clear();

    // The API grades one entry per expected word, in the same order the
    // words were sent in, so index i here always lines up with words[i].
    for (var i = 0; i < result.words.length && i < words.length; i++) {
      if (result.words[i].isCorrect) {
        correctWords.add(i);
      } else {
        wrongWords.add(i);
      }
    }

    if (result.continueReading) {
      print('🎉 PAGE COMPLETED');
      onPageCompleted?.call();
    }
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void onClose() {
    _pronunciationCheck.cancelRecording();
    _pronunciationCheck.dispose();

    super.onClose();
  }
}
