import '../../domain/entities/glasses_ai_chat.dart';

/// The current (or last) AI voice chat session with the glasses.
class GlassesAiChatState {
  final GlassesAiChatPhase phase;
  final int? sessionId;

  /// Packets (Android) / PCM chunks (iOS) received in this session.
  final int packetCount;

  /// Voice data bytes received in this session.
  final int bytes;
  final DateTime? startedAt;
  final Duration duration;

  /// Why the session ended (see [GlassesAiChatEnded.reason]).
  final String endReason;
  final GlassesAiAnswerStatus answer;
  final String answerText;
  final String imagePath;

  /// The session's voice data once analysed and saved (null until then).
  final GlassesAiChatAudio? audio;

  /// The phone had no internet connection at the last check.
  final bool offline;

  /// Sessions seen since the app started.
  final int sessionCount;

  const GlassesAiChatState({
    this.phase = GlassesAiChatPhase.idle,
    this.sessionId,
    this.packetCount = 0,
    this.bytes = 0,
    this.startedAt,
    this.duration = Duration.zero,
    this.endReason = '',
    this.answer = GlassesAiAnswerStatus.none,
    this.answerText = '',
    this.imagePath = '',
    this.audio,
    this.offline = false,
    this.sessionCount = 0,
  });

  bool get isActive =>
      phase == GlassesAiChatPhase.listening ||
      phase == GlassesAiChatPhase.receiving;

  GlassesAiChatState copyWith({
    GlassesAiChatPhase? phase,
    int? sessionId,
    int? packetCount,
    int? bytes,
    DateTime? startedAt,
    Duration? duration,
    String? endReason,
    GlassesAiAnswerStatus? answer,
    String? answerText,
    String? imagePath,
    GlassesAiChatAudio? audio,
    bool? offline,
    int? sessionCount,
  }) {
    return GlassesAiChatState(
      phase: phase ?? this.phase,
      sessionId: sessionId ?? this.sessionId,
      packetCount: packetCount ?? this.packetCount,
      bytes: bytes ?? this.bytes,
      startedAt: startedAt ?? this.startedAt,
      duration: duration ?? this.duration,
      endReason: endReason ?? this.endReason,
      answer: answer ?? this.answer,
      answerText: answerText ?? this.answerText,
      imagePath: imagePath ?? this.imagePath,
      audio: audio ?? this.audio,
      offline: offline ?? this.offline,
      sessionCount: sessionCount ?? this.sessionCount,
    );
  }
}
