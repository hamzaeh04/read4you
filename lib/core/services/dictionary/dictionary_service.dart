import 'dart:convert';

import 'package:http/http.dart' as http;

/// Looks up a plain-English definition for a single word — backs the
/// meaning shown alongside a mispronounced word's "hear it" pronunciation
/// in the reading dialog.
///
/// Uses the free, keyless dictionaryapi.dev API. Best-effort: returns null
/// on any failure (word not found, network error, timeout) so callers can
/// simply omit the meaning rather than show an error in what's meant to be
/// a lightweight reading aid.
class DictionaryService {
  static const _baseUrl = 'https://api.dictionaryapi.dev/api/v2/entries/en';

  Future<String?> getMeaning(String word) async {
    final cleaned = word.toLowerCase().replaceAll(RegExp(r"[^a-z']"), '');
    if (cleaned.isEmpty) return null;

    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/$cleaned'))
          .timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) return null;

      final entries = jsonDecode(response.body) as List<dynamic>;
      for (final entry in entries) {
        final meanings = (entry as Map<String, dynamic>)['meanings'] as List<dynamic>?;
        if (meanings == null) continue;

        for (final meaning in meanings) {
          final definitions =
              (meaning as Map<String, dynamic>)['definitions'] as List<dynamic>?;
          if (definitions == null || definitions.isEmpty) continue;

          final definition =
              (definitions.first as Map<String, dynamic>)['definition'] as String?;
          if (definition != null && definition.trim().isNotEmpty) {
            return definition.trim();
          }
        }
      }

      return null;
    } catch (_) {
      return null;
    }
  }
}
