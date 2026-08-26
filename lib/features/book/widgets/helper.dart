import '../model/reading_word.dart';

List<ReadingWord> convertToWords(String text) {
  return text
      .split(RegExp(r'\s+'))
      .map(
        (word) => ReadingWord(
      word: word,
    ),
  )
      .toList();
}
