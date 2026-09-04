import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Streams the mic live to the backend's `/stream` endpoint — continuous
/// 16kHz mono 16-bit PCM, server-side Silero VAD decides where one
/// utterance ends and the next begins, and Whisper transcribes each
/// utterance the moment a pause is detected.
///
/// This replaces the old fixed 5-second chunk-and-upload approach: a
/// segment boundary now falls wherever the reader actually paused instead
/// of an arbitrary clock tick, so a chunk never cuts a word in half, and a
/// result comes back right after each phrase rather than waiting out a
/// fixed window regardless of how little (or how much) was said.
///
/// It's also a single mic consumer end to end — the same PCM bytes read
/// from the recorder are both streamed to the server and used locally to
/// gauge input level (see `onAmplitude`) for the live "you're speaking"
/// highlight, so nothing else ever competes for the microphone.
///
/// The exact JSON shape of a finalized-segment message hasn't been
/// observed yet — the server's VAD model currently crashes (a CUDA/CPU
/// tensor-device mismatch in the Silero VAD, reproducible on every
/// connection as of this writing) before it can produce one. `ready` and
/// `error` messages were confirmed directly; the "any other `type`"
/// branch below is this service's best guess at the success shape, kept
/// deliberately permissive (`text`/`transcript`/`result`, whichever is
/// present) so it's a small, obvious edit once a real message can be
/// seen.
class RealtimePronunciationService {
  static const _wsUrl = 'wss://raven-prissy-obstinate.ngrok-free.dev/stream';
  static const _sampleRate = 16000;

  final AudioRecorder _recorder = AudioRecorder();

  WebSocketChannel? _channel;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription? _wsSub;

  Future<bool> hasPermission() => _recorder.hasPermission();

  bool get isActive => _channel != null;

  /// Starts streaming mic audio to the server.
  ///
  /// [onSegment] fires with the transcript text every time the server
  /// finalizes one VAD-detected utterance (i.e. the reader paused).
  ///
  /// [onAmplitude] fires often (roughly once per native audio buffer)
  /// with a 0-1 input level, purely for a live "speaking now" visual — it
  /// carries no recognition information of its own.
  ///
  /// [onError] fires for a server-reported error or a connection failure.
  /// The session should be treated as unusable once this fires — call
  /// [stop] and let the reader start a fresh one.
  ///
  /// [onReady] fires once the server's own `ready` message confirms the
  /// stream is genuinely live — the WebSocket handshake completing is not
  /// by itself proof the server is set up and listening yet.
  Future<void> start({
    required ValueChanged<String> onSegment,
    required ValueChanged<double> onAmplitude,
    required ValueChanged<Object> onError,
    VoidCallback? onReady,
  }) async {
    if (_channel != null) return;

    final channel = WebSocketChannel.connect(Uri.parse(_wsUrl));
    await channel.ready;
    _channel = channel;

    _wsSub = channel.stream.listen(
      (message) => _handleMessage(message, onSegment, onError, onReady),
      onError: onError,
      onDone: () => _channel = null,
    );

    final micStream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
      ),
    );

    _micSub = micStream.listen((chunk) {
      onAmplitude(_peakAmplitude(chunk));
      _channel?.sink.add(chunk);
    });
  }

  void _handleMessage(
    dynamic message,
    ValueChanged<String> onSegment,
    ValueChanged<Object> onError,
    VoidCallback? onReady,
  ) {
    if (message is! String) return;

    Map<String, dynamic> data;
    try {
      data = jsonDecode(message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    switch (data['type']) {
      case 'ready':
        onReady?.call();
        break;
      case 'error':
        onError(StateError(data['detail']?.toString() ?? 'Stream error'));
        return;
      case 'vad_start':
        // Informational only — marks where in the stream speech was first
        // detected; the matching result arrives separately as `partial`.
        break;
      case 'partial':
        // Confirmed live: despite the name, the server sends exactly one
        // of these per VAD-detected pause (`reason: "silence"`), carrying
        // that utterance's transcript in `partial_text` — this is the
        // "Whisper runs only after a pause" result from the `ready`
        // message, not an interim/non-final update, so it's graded as
        // soon as it arrives.
        final text = data['partial_text']?.toString();
        if (text != null && text.trim().isNotEmpty) {
          onSegment(text);
        }
    }
  }

  /// Peak sample magnitude in [chunk], normalized to 0-1. Computed
  /// directly from the same PCM bytes being streamed to the server —
  /// nothing else touches the mic to produce this.
  ///
  /// Reads each little-endian int16 sample by hand rather than viewing
  /// [chunk] as an [Int16List] — platform channels hand back a [Uint8List]
  /// whose offset into its underlying [ByteBuffer] isn't guaranteed to be
  /// 2-byte aligned, and `buffer.asInt16List()` throws a [RangeError] the
  /// moment it isn't.
  double _peakAmplitude(Uint8List chunk) {
    var peak = 0;
    for (var i = 0; i + 1 < chunk.length; i += 2) {
      final unsigned = chunk[i] | (chunk[i + 1] << 8);
      final signed = unsigned >= 0x8000 ? unsigned - 0x10000 : unsigned;
      final abs = signed.abs();
      if (abs > peak) peak = abs;
    }

    return peak / 32768;
  }

  /// Sends enough silence to cross the server's pause threshold, so
  /// whatever the reader was still mid-utterance on gets finalized and
  /// graded instead of simply being lost when the connection closes right
  /// after — the streaming equivalent of grading a chunk's leftover audio
  /// on stop rather than discarding it.
  void sendSilencePadding({Duration duration = const Duration(milliseconds: 700)}) {
    final channel = _channel;
    if (channel == null) return;

    final sampleCount = (_sampleRate * duration.inMilliseconds / 1000).round();
    channel.sink.add(Uint8List(sampleCount * 2)); // all-zero = silence
  }

  Future<void> stop() async {
    await _micSub?.cancel();
    _micSub = null;

    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }

    await _wsSub?.cancel();
    _wsSub = null;

    await _channel?.sink.close();
    _channel = null;
  }

  void dispose() {
    unawaited(stop());
    _recorder.dispose();
  }
}
