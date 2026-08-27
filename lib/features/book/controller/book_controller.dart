import 'dart:async';

import 'package:get/get.dart';

import '../../../core/services/speech/pronunciation_check_result.dart';
import '../../../core/services/speech/pronunciation_check_service.dart';

class BookController extends GetxController {
  BookController(this._pronunciationCheck);

  final PronunciationCheckService _pronunciationCheck;

  static const _chunkDuration = Duration(seconds: 5);

  /// Extra time given only to the very first chunk of a listening session.
  /// Tapping the mic and actually starting to read isn't instant — between
  /// reaction time and the recorder's own warm-up, the first word often
  /// wasn't fully captured before a plain 5-second window closed, so it
  /// came back wrong through no fault of the reader.
  static const _firstChunkGrace = Duration(seconds: 2);

  bool isListening = false;

  /// True while a just-recorded chunk is being uploaded and graded.
  bool isChecking = false;

  // ============================================================
  // READING STATE
  // ============================================================

  /// Index (into sampleBook) of the page currently loaded for reading.
  int currentPageIndex = 0;

  /// All words on the current page.
  List<String> words = [];

  /// Index of the first word that hasn't been confirmed correct yet — the
  /// word the reader needs to get right before anything past it is
  /// checked. A chunk graded wrong at this word leaves it here; the next
  /// chunk is graded against the same word again.
  int currentWordIndex = 0;

  /// Words that were pronounced correctly.
  final Set<int> correctWords = {};

  /// Current word was pronounced incorrectly.
  final Set<int> wrongWords = {};

  /// Called when the API reports every word has been read correctly.
  Function()? onPageCompleted;

  Completer<void>? _chunkWaitCompleter;

  // ============================================================
  // START / STOP LISTENING
  // ============================================================

  /// Starts a continuous loop of 5-second recording chunks: record, grade
  /// against whatever text is still expected from [currentWordIndex]
  /// onward, and repeat — until [stopListening] is called or the page is
  /// completed.
  ///
  /// Each chunk's result only ever extends or corrects what came before —
  /// [correctWords]/[wrongWords] are never wiped by a later response, so an
  /// earlier line's coloring survives while later lines are still being
  /// read.
  Future<void> startListening() async {
    if (isListening) return;

    if (words.isEmpty) {
      print('No book words loaded.');
      return;
    }

    if (currentWordIndex >= words.length) return;

    if (!await _pronunciationCheck.hasPermission()) {
      print('Microphone permission not granted');
      return;
    }

    isListening = true;
    update();

    // Burns the recorder's encoder/writer setup latency on a throwaway
    // clip before the real first chunk starts — see
    // [PronunciationCheckService.warmUp]. Must finish before
    // _runChunkLoop's first startChunk(), since both use the same
    // recorder.
    await _pronunciationCheck.warmUp();
    if (!isListening) return;

    unawaited(_runChunkLoop());
  }

  Future<void> _runChunkLoop() async {
    var isFirstChunk = true;

    while (isListening && currentWordIndex < words.length) {
      // Start capturing audio before anything else — not even the
      // WebSocket connection. checkPronunciation() connects lazily the
      // first time a chunk is actually ready to grade (several seconds
      // from now), so it never delays when recording actually begins. It
      // used to be awaited right here, which meant the mic didn't start
      // until the connection handshake finished.
      await _pronunciationCheck.startChunk();
      await _waitForChunkWindow(
        isFirstChunk ? _chunkDuration + _firstChunkGrace : _chunkDuration,
      );
      isFirstChunk = false;

      if (!isListening) {
        await _pronunciationCheck.cancelChunk();
        break;
      }

      final path = await _pronunciationCheck.stopChunk();
      if (path == null) continue;

      isChecking = true;
      update();

      try {
        final expectedText = words.sublist(currentWordIndex).join(' ');
        final result = await _pronunciationCheck.checkPronunciation(
          expectedText: expectedText,
          audioFilePath: path,
        );
        _applyResult(result);
      } catch (e) {
        print('Pronunciation check failed: $e');
      } finally {
        isChecking = false;
        update();
      }
    }

    await _pronunciationCheck.disconnect();

    isListening = false;
    update();
  }

  /// Waits out one chunk's recording window, or returns immediately if
  /// [stopListening] completes it early.
  Future<void> _waitForChunkWindow(Duration duration) async {
    final completer = Completer<void>();
    _chunkWaitCompleter = completer;

    Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });

    await completer.future;
    _chunkWaitCompleter = null;
  }

  /// Applies one chunk's graded words, starting at [currentWordIndex]:
  /// consumes a correct prefix (advancing the pointer and marking each
  /// green), then stops at the first incorrect word — marking it red
  /// without touching anything past it — since that word must be
  /// re-attempted before validation can move on.
  void _applyResult(PronunciationCheckResult result) {
    print('Transcript: ${result.transcript}');

    for (final word in result.words) {
      if (currentWordIndex >= words.length) break;

      if (word.isCorrect) {
        correctWords.add(currentWordIndex);
        wrongWords.remove(currentWordIndex);
        currentWordIndex++;
      } else {
        wrongWords.add(currentWordIndex);
        break;
      }
    }

    update();

    if (currentWordIndex >= words.length) {
      print('🎉 PAGE COMPLETED');
      onPageCompleted?.call();
    }
  }

  /// Ends the chunk loop — immediately if it's mid-wait, otherwise after
  /// the in-flight chunk finishes grading — without discarding any
  /// progress already recorded in [correctWords]/[wrongWords].
  Future<void> stopListening() async {
    if (!isListening) return;

    isListening = false;
    _endChunkWait();

    update();
  }

  void _endChunkWait() {
    final waiter = _chunkWaitCompleter;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete();
    }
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

    currentWordIndex = 0;

    correctWords.clear();
    wrongWords.clear();

    update();

    print('Loaded ${words.length} words');
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void onClose() {
    isListening = false;
    _endChunkWait();

    _pronunciationCheck.cancelChunk();
    _pronunciationCheck.dispose();

    super.onClose();
  }
}
