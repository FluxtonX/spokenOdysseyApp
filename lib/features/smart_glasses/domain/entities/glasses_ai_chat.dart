import 'dart:typed_data';

/// AI voice chat started with the glasses' AI button.
///
/// The native side reports a session as: started → voice data (one event per
/// packet) → ended → audio ready (what the data turned out to be, plus a
/// playable file). `text` / `image` arrive only if the SDK provides them.
enum GlassesAiChatPhase {
  /// No session seen yet.
  idle,

  /// The glasses opened an AI session; no voice data yet.
  listening,

  /// Voice data is arriving from the glasses.
  receiving,

  /// The session is over.
  ended,
}

/// Where the AI answer to a session stands. Every path ends in [received],
/// [internetRequired], [timeout], [failed] or [noVoice].
enum GlassesAiAnswerStatus {
  /// The session is still running.
  none,

  /// The session ended; the recorded voice is being saved as a file.
  preparing,

  /// The recorded question is being uploaded.
  sending,

  /// Uploaded; the server is working on the answer.
  thinking,

  /// The answer arrived.
  received,

  /// The phone has no internet connection, so the question wasn't answered.
  internetRequired,

  /// No answer within the time limit.
  timeout,

  /// The server or the phone reported an error (see the state's message).
  failed,

  /// The session carried no voice data, so there is nothing to answer.
  noVoice,
}

/// What the app tells the glasses the AI is doing, so they can react (tone,
/// light, "no network" prompt). Vendor SDK: Android `aiVoicePlay`, iOS
/// `setAISpeekModel` (QGAISpeakMode); both send BLE command 0x48.
enum GlassesAiSignal {
  speaking(0x01, 'Speaking'),
  speakingDone(0x03, 'Done speaking'),
  thinking(0x04, 'Thinking'),
  thinkingDone(0x06, 'Done thinking'),
  noNetwork(0xF1, 'No network');

  /// The QGAISpeakMode value sent to the glasses.
  final int code;
  final String label;

  const GlassesAiSignal(this.code, this.label);
}

/// A session's voice data after the native side analysed and saved it.
class GlassesAiChatAudio {
  /// `opus` (decoded Opus packets), `pcm16k` (16 kHz / 16-bit / mono PCM),
  /// `opusUndecoded` (Opus structure, decoding failed) or `unknown`.
  final String format;

  /// Human-readable analysis (packet sizes, Opus/PCM checks, file names).
  final String summary;

  /// Playable WAV file, or empty when nothing playable could be made.
  final String audioPath;
  final int audioDurationMs;

  /// Android only: the raw data bytes, and the same bytes wrapped as
  /// 16 kHz PCM (plays as speech only if the data really is PCM).
  final String rawPath;
  final String rawAsPcmPath;

  const GlassesAiChatAudio({
    required this.format,
    this.summary = '',
    this.audioPath = '',
    this.audioDurationMs = 0,
    this.rawPath = '',
    this.rawAsPcmPath = '',
  });

  bool get isPlayable => audioPath.isNotEmpty;

  String get formatLabel => switch (format) {
    'opus' => 'Opus voice, decoded',
    'pcm16k' => 'PCM 16 kHz voice',
    'opusUndecoded' => 'Opus voice (couldn\'t decode)',
    _ => 'Unknown data format',
  };
}

/// Typed AI chat events from the glasses.
sealed class GlassesAiChatEvent {
  /// Native session id (start time in ms); null when the native side had none.
  final int? sessionId;

  const GlassesAiChatEvent(this.sessionId);
}

final class GlassesAiChatStarted extends GlassesAiChatEvent {
  /// True when the session was inferred from its first data (no start signal).
  final bool implicit;

  const GlassesAiChatStarted({required int? sessionId, this.implicit = false})
    : super(sessionId);
}

final class GlassesAiChatData extends GlassesAiChatEvent {
  /// Android: the raw BLE frame (`AiChatResponse.subData`, 6-byte header +
  /// data). iOS: a PCM chunk the SDK decoded.
  final Uint8List data;

  /// Packets (Android) / chunks (iOS) received so far in this session.
  final int packetCount;

  /// Voice data bytes received so far (without frame headers).
  final int bytes;

  const GlassesAiChatData({
    required int? sessionId,
    required this.data,
    required this.packetCount,
    required this.bytes,
  }) : super(sessionId);
}

final class GlassesAiChatEnded extends GlassesAiChatEvent {
  /// `glasses` (end signal), `timeout`, `noData`, `silence`, `maxDuration`,
  /// `disconnected` or `restarted`.
  final String reason;
  final int packetCount;
  final int bytes;
  final Duration duration;

  const GlassesAiChatEnded({
    required int? sessionId,
    required this.reason,
    required this.packetCount,
    required this.bytes,
    required this.duration,
  }) : super(sessionId);
}

final class GlassesAiChatAudioReady extends GlassesAiChatEvent {
  final GlassesAiChatAudio audio;

  const GlassesAiChatAudioReady({required int? sessionId, required this.audio})
    : super(sessionId);
}

final class GlassesAiChatText extends GlassesAiChatEvent {
  final String text;

  const GlassesAiChatText({required int? sessionId, required this.text})
    : super(sessionId);
}

final class GlassesAiChatImage extends GlassesAiChatEvent {
  final String path;
  final int bytes;

  const GlassesAiChatImage({
    required int? sessionId,
    required this.path,
    required this.bytes,
  }) : super(sessionId);
}
