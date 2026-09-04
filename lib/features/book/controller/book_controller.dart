import 'dart:async';

import 'package:get/get.dart';

import '../../../core/services/speech/realtime_pronunciation_service.dart';

class BookController extends GetxController {
  BookController(this._speech);

  final RealtimePronunciationService _speech;

  /// How many trailing "expected" words a single utterance is compared
  /// against — bounds [_looksLikeGenuineAttempt]'s comparison window so a
  /// short unrelated sentence can't pass just by coincidentally sharing a
  /// couple of common words with the *entire rest of the page*.
  static const _maxWordsPerSegment = 20;

  /// How many extra heard words [_applySegment] will look past a
  /// mismatch before giving up on the current expected word — tolerates a
  /// stray filler word or false start in the transcript without treating
  /// it as a mispronunciation of the next real word.
  static const _matchLookahead = 2;

  /// Input level (0-1 peak) above which the mic is treated as picking up
  /// the reader's voice rather than background silence/noise, for
  /// [tentativeWords] pacing. Tune if it fires too eagerly/rarely on a
  /// given device's mic gain.
  static const _speechThreshold = 0.04;

  /// Roughly how long one spoken word takes — used only to pace
  /// [tentativeWords]. Not derived from anything the reader actually
  /// said, just a plausible reading cadence.
  static const _tentativeWordPace = Duration(milliseconds: 350);

  bool isListening = false;

  /// True only for the brief window after [stopListening] while a final,
  /// still-in-flight utterance is being flushed and graded. Streaming
  /// grading otherwise happens continuously in the background with
  /// nothing analogous to the old per-chunk upload wait.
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
  /// checked. A segment graded wrong at this word leaves it here; the
  /// next segment is graded against the same word again.
  int currentWordIndex = 0;

  /// Words that were pronounced correctly.
  final Set<int> correctWords = {};

  /// Current word was pronounced incorrectly.
  final Set<int> wrongWords = {};

  /// How many words past [currentWordIndex] are currently shown as
  /// tentative — provisionally "you're around here", not a verdict. Paced
  /// purely by how long the reader has been audibly speaking since the
  /// last real result (see [_handleAmplitude]), with no idea whether
  /// what's being said is actually right. Always reset to 0 the moment a
  /// real segment result arrives, since that result is the actual verdict
  /// for this stretch of words.
  int _tentativeCount = 0;

  /// Words `[currentWordIndex, currentWordIndex + _tentativeCount)`.
  Set<int> get tentativeWords => {
        for (var i = currentWordIndex;
            i < (currentWordIndex + _tentativeCount).clamp(0, words.length);
            i++)
          i,
      };

  Duration _voicedSinceLastTentativeWord = Duration.zero;
  DateTime? _lastAmplitudeAt;

  /// Called when the server reports every word has been read correctly.
  Function()? onPageCompleted;

  /// Called once per [startListening] the moment the stream connection is
  /// genuinely live (the server's own `ready` message), not just once the
  /// WebSocket handshake completes — lets a caller show a "connecting"
  /// state for exactly that gap instead of a button that looks broken.
  Function()? onStreamReady;

  // ============================================================
  // START / STOP LISTENING
  // ============================================================

  /// Opens a live mic stream to the backend and starts grading each
  /// utterance as the reader pauses — until [stopListening] is called or
  /// the page is completed.
  ///
  /// Each segment's result only ever extends or corrects what came
  /// before — [correctWords]/[wrongWords] are never wiped by a later
  /// response, so an earlier line's coloring survives while later lines
  /// are still being read.
  Future<void> startListening() async {
    if (isListening) return;

    if (words.isEmpty) {
      print('No book words loaded.');
      return;
    }

    if (currentWordIndex >= words.length) return;

    // Flips the button on immediately rather than after the connection
    // below actually finishes — that's a real network round-trip (WebSocket
    // handshake over the tunnel), not something that resolves instantly,
    // and a button that stays visually inert for a second-plus after being
    // tapped reads as broken. It only reverts if something actually fails.
    isListening = true;
    update();

    if (!await _speech.hasPermission()) {
      print('Microphone permission not granted');
      isListening = false;
      update();
      return;
    }

    _tentativeCount = 0;
    _voicedSinceLastTentativeWord = Duration.zero;
    _lastAmplitudeAt = null;

    try {
      await _speech.start(
        onSegment: _applySegment,
        onAmplitude: _handleAmplitude,
        onError: _handleStreamError,
        onReady: () => onStreamReady?.call(),
      );
    } catch (e) {
      print('Failed to start realtime stream: $e');
      isListening = false;
      update();
    }
  }

  void _handleStreamError(Object error) {
    print('Realtime stream error: $error');
    if (!isListening) return;

    isListening = false;
    isChecking = false;
    update();
    unawaited(_speech.stop());
  }

  /// Advances [_tentativeCount] roughly once per [_tentativeWordPace] of
  /// time spent audibly speaking (input above [_speechThreshold]) — a
  /// rough, no-idea-if-it's-right pacer, not real recognition, filling the
  /// gap between "the reader started talking" and the next finalized
  /// segment actually confirming what was said.
  void _handleAmplitude(double level) {
    final now = DateTime.now();
    final elapsed = _lastAmplitudeAt == null
        ? Duration.zero
        : now.difference(_lastAmplitudeAt!);
    _lastAmplitudeAt = now;

    if (level <= _speechThreshold) return;

    final remaining = words.length - currentWordIndex - _tentativeCount;
    if (remaining <= 0) return;

    _voicedSinceLastTentativeWord += elapsed;
    if (_voicedSinceLastTentativeWord < _tentativeWordPace) return;

    _voicedSinceLastTentativeWord -= _tentativeWordPace;
    _tentativeCount++;
    update();
  }

  /// Applies one finalized utterance, starting at [currentWordIndex]:
  /// consumes a correct prefix (advancing the pointer and marking each
  /// green), then stops at the first incorrect word — marking it red
  /// without touching anything past it — since that word must be
  /// re-attempted before validation can move on.
  ///
  /// First checks whether [transcript] looks like a genuine attempt at
  /// the expected text at all — background noise or unrelated speech the
  /// VAD still packages into an utterance gets transcribed as *something*,
  /// and comparing that against the expected words head-on would mark the
  /// next word wrong for no fault of the reader's own pronunciation. If it
  /// doesn't look genuine, the segment is dropped entirely.
  void _applySegment(String transcript) {
    print('Segment: $transcript');

    _tentativeCount = 0;
    _voicedSinceLastTentativeWord = Duration.zero;

    final expectedText = words.sublist(currentWordIndex).join(' ');
    if (!_looksLikeGenuineAttempt(transcript, expectedText)) {
      print('Ignoring unrelated audio: "$transcript"');
      update();
      return;
    }

    final heard = _normalizedWords(transcript);
    var h = 0;
    var w = currentWordIndex;

    while (w < words.length && h < heard.length) {
      final expectedWordParts = _normalizedWords(words[w]);
      final expectedWord = expectedWordParts.isEmpty ? '' : expectedWordParts.first;

      var matchOffset = -1;
      for (var k = 0; k <= _matchLookahead && h + k < heard.length; k++) {
        if (heard[h + k] == expectedWord) {
          matchOffset = k;
          break;
        }
      }

      if (matchOffset == -1) {
        wrongWords.add(w);
        break;
      }

      correctWords.add(w);
      wrongWords.remove(w);
      w++;
      h += matchOffset + 1;
    }

    currentWordIndex = w;
    update();

    if (currentWordIndex >= words.length) {
      print('🎉 PAGE COMPLETED');
      onPageCompleted?.call();
    }
  }

  /// Below this many matched words, a segment is rejected outright
  /// regardless of ratio. Whisper reliably hallucinates short filler text
  /// ("the", "you", "thank you") from silence or background noise once a
  /// VAD false-triggers on it; a single coincidentally-matching word is
  /// nowhere near enough evidence that the reader actually said anything,
  /// no matter how short the heard transcript is.
  static const _minMatchedWords = 2;

  /// True if enough of [transcript] plausibly belongs to the *start* of
  /// [expectedText] — in roughly the same order — to treat this as the
  /// reader actually attempting those words, rather than background noise,
  /// silence, or unrelated speech the mic happened to pick up. Deliberately
  /// lenient about which words match (a single badly mispronounced word
  /// among an otherwise on-topic sentence still passes easily), but
  /// strict about order and about only comparing against the next
  /// handful of words — not the whole remaining page — so a coincidental
  /// shared word doesn't make unrelated speech look genuine.
  bool _looksLikeGenuineAttempt(String transcript, String expectedText) {
    final heard = _normalizedWords(transcript);
    if (heard.isEmpty) return false;

    final expectedWindow =
        _normalizedWords(expectedText).take(_maxWordsPerSegment).toList();

    final matched = _longestCommonSubsequenceLength(heard, expectedWindow);
    if (matched < _minMatchedWords) return false;

    return matched / heard.length >= 0.5;
  }

  /// Standard O(n*m) longest-common-subsequence length, order-preserving
  /// (unlike a set-based overlap count, "b a" against "a b" scores 1, not
  /// 2) so words matching only because they're scattered throughout a
  /// long expected passage don't count as attempting it in sequence.
  int _longestCommonSubsequenceLength(List<String> a, List<String> b) {
    final dp = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));

    for (var i = 1; i <= a.length; i++) {
      for (var j = 1; j <= b.length; j++) {
        dp[i][j] = a[i - 1] == b[j - 1]
            ? dp[i - 1][j - 1] + 1
            : (dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1]);
      }
    }

    return dp[a.length][b.length];
  }

  List<String> _normalizedWords(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r"[^\w\s']"), '')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();

  /// Sends a burst of silence so the server's VAD finalizes whatever the
  /// reader was still mid-utterance on, waits briefly for that last
  /// result, then tears the stream down — without discarding any progress
  /// already recorded in [correctWords]/[wrongWords].
  ///
  /// Doesn't return until that flush has actually finished, so a caller
  /// that immediately calls [startListening] again is guaranteed to start
  /// a fresh session only after the old one is completely gone, never
  /// running the two side by side.
  Future<void> stopListening() async {
    if (!isListening) return;

    isListening = false;
    isChecking = true;
    update();

    _speech.sendSilencePadding();
    await Future<void>.delayed(const Duration(milliseconds: 1500));

    await _speech.stop();

    isChecking = false;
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
    _tentativeCount = 0;
    _voicedSinceLastTentativeWord = Duration.zero;

    update();

    print('Loaded ${words.length} words');
  }

  /// Clears all reading progress on the current page — every word goes
  /// back to unattempted — without reloading its text. Stops listening
  /// first if a session is active, so a segment already in flight can't
  /// land right after and immediately repopulate what was just cleared.
  Future<void> resetPage() async {
    await stopListening();

    currentWordIndex = 0;
    correctWords.clear();
    wrongWords.clear();
    _tentativeCount = 0;
    _voicedSinceLastTentativeWord = Duration.zero;

    update();
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void onClose() {
    isListening = false;
    _speech.dispose();

    super.onClose();
  }
}
