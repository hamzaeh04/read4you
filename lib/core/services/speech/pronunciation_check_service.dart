import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'pronunciation_check_result.dart';

/// Records a whole reading attempt to an audio file and sends it to the
/// custom pronunciation-check backend for grading, replacing on-device
/// speech recognition entirely — recognition and word-level scoring both
/// happen server-side (Whisper).
///
/// Unlike a live streaming recognizer there is no incremental feedback:
/// [stopRecordingAndCheck] only resolves once the whole page has been
/// recorded, uploaded, and graded.
class PronunciationCheckService {
  static const _baseUrl = 'https://raven-prissy-obstinate.ngrok-free.dev';
  static const _checkPath = '/api/v1/pronunciation/check';

  final AudioRecorder _recorder = AudioRecorder();

  bool _isRecording = false;

  Future<bool> hasPermission() => _recorder.hasPermission();

  bool get isRecording => _isRecording;

  /// Starts capturing mic audio to a temp `.m4a` file. Safe to call only
  /// when not already recording.
  Future<void> startRecording() async {
    if (_isRecording) return;
    if (!await hasPermission()) return;

    final dir = await getTemporaryDirectory();
    final path = p.join(
      dir.path,
      'reading_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );

    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    _isRecording = true;
  }

  /// Stops recording and uploads the captured audio for grading against
  /// [expectedText]. Returns `null` if nothing was recorded.
  Future<PronunciationCheckResult?> stopRecordingAndCheck({
    required String expectedText,
  }) async {
    if (!_isRecording) return null;
    _isRecording = false;

    final path = await _recorder.stop();
    if (path == null) return null;

    try {
      return await _checkPronunciation(
        expectedText: expectedText,
        audioFilePath: path,
      );
    } finally {
      unawaited(_deleteQuietly(path));
    }
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  /// Discards the in-progress recording without uploading it.
  Future<void> cancelRecording() async {
    if (!_isRecording) return;
    _isRecording = false;

    await _recorder.cancel();
  }

  Future<PronunciationCheckResult> _checkPronunciation({
    required String expectedText,
    required String audioFilePath,
  }) async {
    final uri = Uri.parse('$_baseUrl$_checkPath').replace(
      queryParameters: {'expected_word': expectedText},
    );

    final request = http.MultipartRequest('POST', uri)
      ..headers['accept'] = 'application/json'
      ..files.add(
        await http.MultipartFile.fromPath(
          'audio',
          audioFilePath,
          contentType: MediaType('audio', 'x-m4a'),
        ),
      );

    final streamedResponse = await request.send();
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode != 200) {
      throw StateError(
        'Pronunciation check failed: HTTP ${response.statusCode} '
        '${response.body}',
      );
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return PronunciationCheckResult.fromJson(json);
  }

  void dispose() {
    _recorder.dispose();
  }
}
