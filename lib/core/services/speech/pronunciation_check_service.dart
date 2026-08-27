import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'pronunciation_check_result.dart';

/// Records short audio chunks and grades each one in real time over the
/// pronunciation-check WebSocket, replacing on-device speech recognition
/// entirely — recognition and word-level scoring both happen server-side
/// (Whisper).
///
/// One connection is kept open for a whole reading session: [connect] opens
/// it, each [checkPronunciation] call sends one chunk and waits for its
/// matching `result` message, and [disconnect] closes it. Chunk boundaries
/// themselves are [startChunk]/[stopChunk]/[cancelChunk], driven by
/// [BookController]'s 5-second loop.
class PronunciationCheckService {
  static const _wsUrl =
      'wss://raven-prissy-obstinate.ngrok-free.dev/ws/v1/pronunciation/check';

  final AudioRecorder _recorder = AudioRecorder();

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Completer<PronunciationCheckResult>? _pendingResult;

  bool _isRecording = false;

  Future<bool> hasPermission() => _recorder.hasPermission();

  bool get isRecording => _isRecording;

  // ============================================================
  // WEBSOCKET CONNECTION
  // ============================================================

  /// Opens the WebSocket connection. Safe to call repeatedly — a no-op once
  /// already connected.
  Future<void> connect() async {
    if (_channel != null) return;

    final channel = WebSocketChannel.connect(Uri.parse(_wsUrl));
    await channel.ready;

    _channel = channel;
    _subscription = channel.stream.listen(
      _handleMessage,
      onDone: () => _channel = null,
      onError: (Object _) => _channel = null,
    );
  }

  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;

    await _channel?.sink.close();
    _channel = null;

    _pendingResult?.completeError(StateError('Connection closed'));
    _pendingResult = null;
  }

  void _handleMessage(dynamic message) {
    final data = jsonDecode(message as String) as Map<String, dynamic>;

    switch (data['type']) {
      case 'result':
        _pendingResult?.complete(PronunciationCheckResult.fromJson(data));
        _pendingResult = null;
      case 'error':
        _pendingResult?.completeError(
          StateError(data['message']?.toString() ?? 'Unknown server error'),
        );
        _pendingResult = null;
      // 'ready', 'status', 'pong' carry no data this service needs to act on.
    }
  }

  // ============================================================
  // AUDIO CHUNK RECORDING
  // ============================================================

  /// Records and immediately discards a very short throwaway clip.
  ///
  /// The first `start()` in a session has real setup latency below the
  /// point where our Dart code can see it: the native AAC encoder and
  /// MP4 writer both initialize *after* AudioRecord itself reports
  /// running, and audio that arrives before that setup finishes doesn't
  /// make it into the file. In practice this ate the reader's first
  /// couple of words no matter how early they started talking. Burning
  /// that setup cost on a disposable clip here means the real first
  /// chunk is always the recorder's *second* start(), which doesn't have
  /// this delay.
  ///
  /// Must be awaited before the first real [startChunk] — it uses the same
  /// recorder, so the two can't run concurrently.
  Future<void> warmUp() async {
    if (!await hasPermission()) return;

    try {
      final dir = await getTemporaryDirectory();
      final path = p.join(
        dir.path,
        'warmup_${DateTime.now().microsecondsSinceEpoch}.m4a',
      );

      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
      await Future.delayed(const Duration(milliseconds: 600));
      await _recorder.stop();

      unawaited(_deleteQuietly(path));
    } catch (_) {
      // If warm-up itself fails, just proceed — the real first chunk still
      // gets attempted as normal, only without this head start.
    }
  }

  /// Starts capturing mic audio to a temp `.m4a` file. Safe to call only
  /// when not already recording.
  Future<void> startChunk() async {
    if (_isRecording) return;
    if (!await hasPermission()) return;

    final dir = await getTemporaryDirectory();
    final path = p.join(
      dir.path,
      'chunk_${DateTime.now().microsecondsSinceEpoch}.m4a',
    );

    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    _isRecording = true;
  }

  /// Stops the current chunk and returns its file path, or `null` if
  /// nothing was recording.
  Future<String?> stopChunk() async {
    if (!_isRecording) return null;
    _isRecording = false;
    return _recorder.stop();
  }

  /// Stops and discards the current chunk without uploading it.
  Future<void> cancelChunk() async {
    if (!_isRecording) return;
    _isRecording = false;
    await _recorder.cancel();
  }

  // ============================================================
  // GRADING
  // ============================================================

  /// Sends [audioFilePath] (base64-encoded, per the WebSocket protocol) for
  /// grading against [expectedText] and waits for the matching `result`
  /// message. The local audio file is deleted afterward either way.
  ///
  /// Requests are sent one at a time by [BookController] — the next chunk
  /// isn't recorded until this resolves — so there's never more than one
  /// pending result to track.
  Future<PronunciationCheckResult> checkPronunciation({
    required String expectedText,
    required String audioFilePath,
  }) async {
    try {
      await connect();

      final bytes = await File(audioFilePath).readAsBytes();
      final completer = Completer<PronunciationCheckResult>();
      _pendingResult = completer;

      _channel!.sink.add(jsonEncode({
        'expected_word': expectedText,
        'filename': p.basename(audioFilePath),
        'audio_base64': base64Encode(bytes),
      }));

      return await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      unawaited(_deleteQuietly(audioFilePath));
    }
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  void dispose() {
    _recorder.dispose();
    disconnect();
  }
}
