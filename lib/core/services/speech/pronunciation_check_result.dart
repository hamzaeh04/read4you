/// Per-word grading returned by the pronunciation-check API, in the same
/// order as the `expected_word` text that was sent.
class PronunciationWordResult {
  const PronunciationWordResult({
    required this.word,
    required this.status,
    required this.score,
  });

  factory PronunciationWordResult.fromJson(Map<String, dynamic> json) {
    return PronunciationWordResult(
      word: json['word'] as String? ?? '',
      status: json['status'] as String? ?? 'incorrect',
      score: (json['score'] as num?)?.toInt() ?? 0,
    );
  }

  final String word;
  final String status;
  final int score;

  bool get isCorrect => status == 'correct';
}

/// Result of POSTing a recorded reading attempt to
/// `/api/v1/pronunciation/check`.
class PronunciationCheckResult {
  const PronunciationCheckResult({
    required this.transcript,
    required this.score,
    required this.correct,
    required this.continueReading,
    required this.words,
  });

  factory PronunciationCheckResult.fromJson(Map<String, dynamic> json) {
    final wordsJson = json['words'] as List<dynamic>? ?? const [];

    return PronunciationCheckResult(
      transcript: json['transcript'] as String? ?? '',
      score: (json['score'] as num?)?.toInt() ?? 0,
      correct: json['correct'] as bool? ?? false,
      continueReading: json['continue_reading'] as bool? ?? false,
      words: wordsJson
          .map((w) =>
              PronunciationWordResult.fromJson(w as Map<String, dynamic>))
          .toList(),
    );
  }

  final String transcript;
  final int score;
  final bool correct;
  final bool continueReading;
  final List<PronunciationWordResult> words;
}
