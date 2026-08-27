import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../../../core/services/speech/azure_pronunciation_service.dart';

class BookController extends GetxController {
  BookController(this._azure);

  final AzurePronunciationService _azure;

  bool isListening = false;

  // ============================================================
  // READING STATE
  // ============================================================

  /// Index (into sampleBook) of the page currently loaded for reading.
  int currentPageIndex = 0;

  /// All words on the current page.
  List<String> words = [];

  /// Index of the first word that hasn't been confirmed correct yet — the
  /// word the reader needs to get right before anything past it is
  /// checked. A word graded wrong here leaves it in place; the next
  /// recognized utterance is checked against the same word again.
  int currentWordIndex = 0;

  /// Words that were pronounced correctly.
  final Set<int> correctWords = {};

  /// Current word was pronounced incorrectly.
  final Set<int> wrongWords = {};

  /// Called when every word on the page has been read correctly.
  Function()? onPageCompleted;

  /// Words tentatively highlighted, directly on the book text, from
  /// Azure's live partial transcript for the utterance still being
  /// spoken — updates continuously as the reader talks, well before that
  /// utterance is graded. Never authoritative: as soon as the real graded
  /// result for this stretch comes back, those indices move into
  /// [correctWords]/[wrongWords] and this set is cleared and recomputed
  /// from [currentWordIndex] onward for whatever's next.
  ///
  /// Unlike the earlier on-device live-preview attempt, this carries no
  /// mic-conflict risk: the partial text comes from the exact same Azure
  /// recognizer session already recording for real, not a second
  /// competing one.
  final Set<int> tentativeWords = {};

  // ============================================================
  // START / STOP LISTENING
  // ============================================================

  /// Starts real-time streaming recognition for the whole remaining page:
  /// the native Azure Speech SDK records continuously and decides on its
  /// own, from natural pauses in speech, when one utterance ends and the
  /// next begins — there's no fixed-duration chunking on the Dart side at
  /// all. Each completed utterance arrives as an [AzureFinalResult] and is
  /// applied via [_applyResult] the moment it's ready.
  ///
  /// Each result only ever extends or corrects what came before —
  /// [correctWords]/[wrongWords] are never wiped by a later one, so an
  /// earlier line's coloring survives while later lines are still being
  /// read.
  Future<void> startListening() async {
    if (isListening) return;

    if (words.isEmpty) {
      print('No book words loaded.');
      return;
    }

    if (currentWordIndex >= words.length) return;

    isListening = true;
    update();

    try {
      await _azure.start(
        referenceText: words.join(' '),
        onEvent: _handleEvent,
      );
    } catch (e) {
      print('Failed to start Azure pronunciation streaming: $e');
      isListening = false;
      update();
    }
  }

  void _handleEvent(AzureRecognitionEvent event) {
    switch (event) {
      case AzureFinalResult():
        print('Recognized: ${event.text}');
        print(
          'Accuracy: ${event.accuracyScore}, Fluency: ${event.fluencyScore}, '
          'Pronunciation: ${event.pronunciationScore}, '
          'Completeness: ${event.completenessScore}, '
          'Prosody: ${event.prosodyScore}',
        );
        _applyResult(event);
      case AzurePartialResult():
        _updateTentativeMatch(event.text);
      case AzureErrorEvent():
        print('Azure pronunciation streaming error: ${event.message}');
    }
  }

  /// Recomputes [tentativeWords] from [currentWordIndex] onward against
  /// Azure's growing partial transcript for the in-progress utterance — a
  /// consecutive prefix of expected words found, in order, in what's been
  /// heard so far. Purely a live guess: it never touches
  /// [currentWordIndex]/[correctWords]/[wrongWords], only the graded
  /// [AzureFinalResult] does that.
  ///
  /// Partial events can fire many times a second, often without shifting
  /// which words actually match (e.g. the trailing in-progress word
  /// changing shape without crossing a match boundary yet) — rebuilding
  /// the whole page's text on every single one is exactly the kind of
  /// wasted work that was showing up as dropped frames, and the jank from
  /// that was itself making updates feel slower to land on screen. So the
  /// new set is only actually applied — and only then does [update] run —
  /// when it's different from what's already showing.
  void _updateTentativeMatch(String liveText) {
    final matched = <int>{};

    if (currentWordIndex < words.length) {
      final spokenWords = liveText
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((w) => w.trim().isNotEmpty)
          .map(_cleanWord)
          .toList();

      var spokenPointer = 0;
      var wordPointer = currentWordIndex;

      while (wordPointer < words.length && spokenPointer < spokenWords.length) {
        final expected = _cleanWord(words[wordPointer]);
        final matchIndex = spokenWords.indexOf(expected, spokenPointer);

        if (matchIndex == -1) break;

        matched.add(wordPointer);
        spokenPointer = matchIndex + 1;
        wordPointer++;
      }
    }

    if (setEquals(matched, tentativeWords)) return;

    tentativeWords
      ..clear()
      ..addAll(matched);
    update();
  }

  String _cleanWord(String word) =>
      word.toLowerCase().replaceAll(RegExp(r"[^\w']"), '').trim();

  /// Applies one completed utterance's graded words, starting at
  /// [currentWordIndex]: consumes a correct prefix (advancing the pointer
  /// and marking each green), then stops at the first incorrect word —
  /// marking it red without touching anything past it — since that word
  /// must be re-attempted before validation can move on.
  ///
  /// Azure's per-word `errorType` only scores how well *whatever was said*
  /// was pronounced — in continuous recognition mode it does not verify
  /// that word is actually the one expected at this position (Microsoft's
  /// own docs: continuous mode doesn't return Insertion/Omission the way
  /// single-utterance mode does). Trusting position and `errorType` alone
  /// meant saying a completely different word that happened to be spoken
  /// clearly — e.g. "dance" instead of "singing" — got marked correct,
  /// since Azure was only reporting that "dance" was pronounced well, not
  /// that it matched "singing". So each entry is only accepted if the
  /// recognized word text itself matches the expected word *and* Azure
  /// says it was pronounced correctly — either check failing marks it
  /// wrong.
  void _applyResult(AzureFinalResult result) {
    for (final word in result.words) {
      if (currentWordIndex >= words.length) break;

      final expected = _cleanWord(words[currentWordIndex]);
      final spoken = _cleanWord(word.word);
      final textMatches = spoken == expected;

      print(
        'Expected "$expected", heard "$spoken" '
        '(textMatch: $textMatches, azureCorrect: ${word.isCorrect})',
      );

      if (textMatches && word.isCorrect) {
        correctWords.add(currentWordIndex);
        wrongWords.remove(currentWordIndex);
        currentWordIndex++;
      } else {
        wrongWords.add(currentWordIndex);
        break;
      }
    }

    // The real, authoritative result for this stretch just landed — any
    // live guess covering it is stale now, whether it agreed or not.
    tentativeWords.clear();

    update();

    if (currentWordIndex >= words.length) {
      print('🎉 PAGE COMPLETED');
      onPageCompleted?.call();
    }
  }

  Future<void> stopListening() async {
    if (!isListening) return;

    isListening = false;
    tentativeWords.clear();
    update();

    await _azure.stop();

    // Only *after* the previous session has actually finished tearing
    // down: get a fresh connection warming up in the background so the
    // next tap doesn't pay the connection-setup latency again. This is a
    // separate, unawaited call rather than something [_azure.stop] itself
    // does internally — building a new native recognizer on top of one
    // still mid-teardown was contending for the mic/audio session and
    // made the stop button itself feel slow/unreliable.
    unawaited(_azure.warmUp());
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
    tentativeWords.clear();

    update();

    print('Loaded ${words.length} words');

    // Get the Azure connection warming up now, while the reader is still
    // looking at the page — by the time they tap the mic, [startListening]
    // can reuse an already-open connection instead of waiting on one.
    unawaited(_azure.warmUp());
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void onClose() {
    isListening = false;
    _azure.stop();

    super.onClose();
  }
}
