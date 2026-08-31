import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../../../core/services/speech/azure_pronunciation_service.dart';

class BookController extends GetxController {
  BookController(this._azure);

  final AzurePronunciationService _azure;

  bool isListening = false;

  /// Whether the mic has ever been started in this reading session. The
  /// very first tap pays Azure's TLS/auth handshake cost — a few real
  /// seconds — before recognition actually starts; the view uses this to
  /// show a countdown only that first time, since every later tap in the
  /// same session is presumably a warm-enough network (DNS/TLS caches)
  /// that a forced wait would just be friction.
  bool hasListenedBefore = false;

  /// True for the whole span of a [startListening]/[stopListening] call,
  /// from the moment it commits to acting until the native side has
  /// actually finished. A rapid repeat tap (mic, reset, or the "hear it"
  /// dialog's own pause/resume) landing inside that window used to start
  /// tearing down a session the native side hadn't finished setting up
  /// yet, and vice versa — two native sessions briefly fighting over the
  /// mic, which is what was showing up as "Timeout while waiting for
  /// service to stop" and repeated AudioRecord churn. Both methods refuse
  /// to start a new transition while this is true, so at most one native
  /// start/stop is ever in flight at a time. Exposed read-only so the view
  /// can visibly disable its controls for the same window instead of
  /// taps just silently doing nothing.
  bool _transitioning = false;
  bool get isTransitioning => _transitioning;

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

  /// Called when the native side's `sessionStarted` event confirms
  /// recognition is genuinely live — see [AzureStartedEvent]. The view
  /// uses this to know when it's actually safe to let the reader start
  /// talking, instead of guessing with a fixed timer.
  Function()? onStarted;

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
    if (_transitioning || isListening) return;

    if (words.isEmpty) {
      print('No book words loaded.');
      return;
    }

    if (currentWordIndex >= words.length) return;

    _transitioning = true;
    isListening = true;
    hasListenedBefore = true;
    update();

    try {
      await _azure.start(
        referenceText: words.join(' '),
        onEvent: _handleEvent,
      );
    } catch (e) {
      print('Failed to start Azure pronunciation streaming: $e');
      isListening = false;
    } finally {
      _transitioning = false;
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
        _handleStreamingError(event.message);
      case AzureStartedEvent():
        onStarted?.call();
    }
  }

  /// Most streaming errors mean the *current* session has effectively
  /// died — confirmed live: after Azure's own "due to service inactivity,
  /// the client buffer exceeded maximum size" error, a real session
  /// produced zero further results for the rest of it, while
  /// [isListening] stayed stuck true with no way for the reader to tell
  /// anything was wrong (the mic just looked permanently "listening").
  /// So this reactively stops listening — the reader sees the mic
  /// honestly return to idle and can tap it again to start a fresh
  /// session, instead of being stuck watching a button that looks live
  /// but silently isn't doing anything anymore.
  ///
  /// Deliberately excluded: "Timeout while waiting for service to stop",
  /// which is emitted by a *previous*, already-replaced recognizer
  /// finishing its own teardown late — it can arrive well after a new,
  /// perfectly healthy session is already active, and reacting to it
  /// would wrongly kill that new session instead of a dead one.
  void _handleStreamingError(String message) {
    if (!isListening) return;
    if (message.contains('Timeout while waiting for service to stop')) return;
    unawaited(stopListening());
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
  /// that it matched "singing".
  ///
  /// It also means [result.words] can contain extra entries that aren't in
  /// the reference text at all — a hesitation sound like "hmm", a false
  /// start, a quick self-correction — since continuous mode doesn't filter
  /// those out the way single-utterance mode does. Comparing strictly
  /// position-by-position meant one of those threw off every word after
  /// it: the reader's *next* word, read correctly, would land against the
  /// filler's position instead of the expected word's and fail. So instead
  /// of requiring the very next recognized entry to be the expected word,
  /// this searches forward through the rest of this utterance's words for
  /// it — anything found before that match is skipped as noise rather than
  /// graded. This mirrors [_updateTentativeMatch]'s live partial-match
  /// search, so the graded result agrees with what was already shown
  /// highlighted while the reader was still speaking, instead of
  /// disagreeing with it once grading catches up. A word is only marked
  /// wrong when the expected word never turns up anywhere in what's left
  /// of the utterance — a genuine wrong attempt, not just a word the
  /// reader hasn't reached yet (that just waits for the next utterance).
  void _applyResult(AzureFinalResult result) {
    final spoken = result.words;
    var spokenPointer = 0;

    while (currentWordIndex < words.length && spokenPointer < spoken.length) {
      final expected = _cleanWord(words[currentWordIndex]);

      var matchIndex = -1;
      for (var i = spokenPointer; i < spoken.length; i++) {
        if (_cleanWord(spoken[i].word) == expected) {
          matchIndex = i;
          break;
        }
      }

      if (matchIndex == -1) {
        print('Expected "$expected", not found in rest of utterance');
        wrongWords.add(currentWordIndex);
        break;
      }

      final match = spoken[matchIndex];
      spokenPointer = matchIndex + 1;

      print(
        'Expected "$expected", matched "${_cleanWord(match.word)}" '
        '(azureCorrect: ${match.isCorrect})',
      );

      if (match.isCorrect) {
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
    if (_transitioning || !isListening) return;

    _transitioning = true;
    isListening = false;
    tentativeWords.clear();
    update();

    try {
      await _azure.stop();
    } finally {
      _transitioning = false;
      update();
    }
  }

  /// Clears this page's reading progress — every word goes back to
  /// unattempted and [currentWordIndex] returns to the start — without
  /// touching [words] itself, so the reader can read the same page again
  /// from scratch. Stops listening first if it's active, since grading an
  /// in-flight utterance against an index that just changed underneath it
  /// would be nonsense. Refuses to run mid-transition for the same reason
  /// [startListening]/[stopListening] do — see [isTransitioning].
  Future<void> resetPage() async {
    if (_transitioning) return;

    await stopListening();

    currentWordIndex = 0;
    correctWords.clear();
    wrongWords.clear();
    tentativeWords.clear();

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

    currentWordIndex = 0;

    correctWords.clear();
    wrongWords.clear();
    tentativeWords.clear();

    update();

    print('Loaded ${words.length} words');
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
