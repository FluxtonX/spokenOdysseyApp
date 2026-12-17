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

  /// What the user asked (speech-to-text on the server).
  final String transcript;
  final String answerText;

  /// The spoken answer: its URL, and the local copy once downloaded.
  final String answerAudioUrl;
  final String answerAudioPath;

  /// Shown for [GlassesAiAnswerStatus.failed].
  final String answerError;

  /// The answer is a placeholder from the on-phone test responder.
  final bool answerIsTest;

  /// The phone is speaking the answer (text-to-speech).
  final bool speakingAnswer;

  /// AI states sent to the glasses for this question, in order.
  final List<GlassesAiSignal> glassesSignals;

  /// One-off status line, e.g. a button press that was ignored.
  final String notice;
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
    this.transcript = '',
    this.answerText = '',
    this.answerAudioUrl = '',
    this.answerAudioPath = '',
    this.answerError = '',
    this.answerIsTest = false,
    this.speakingAnswer = false,
    this.glassesSignals = const [],
    this.notice = '',
    this.imagePath = '',
    this.audio,
    this.offline = false,
    this.sessionCount = 0,
  });

  bool get isActive =>
      phase == GlassesAiChatPhase.listening ||
      phase == GlassesAiChatPhase.receiving;

  /// The answer to the last session is still on its way.
  bool get isAnswerBusy =>
      answer == GlassesAiAnswerStatus.preparing ||
      answer == GlassesAiAnswerStatus.sending ||
      answer == GlassesAiAnswerStatus.thinking;

  /// The answer has its own audio file/URL (otherwise the phone speaks it).
  bool get hasAnswerAudio =>
      answerAudioPath.isNotEmpty || answerAudioUrl.isNotEmpty;

  /// The last question can be sent again (it failed and its voice is saved).
  bool get canRetryAnswer =>
      phase == GlassesAiChatPhase.ended &&
      (answer == GlassesAiAnswerStatus.internetRequired ||
          answer == GlassesAiAnswerStatus.timeout ||
          answer == GlassesAiAnswerStatus.failed) &&
      (audio?.isPlayable ?? false);

  GlassesAiChatState copyWith({
    GlassesAiChatPhase? phase,
    int? sessionId,
    int? packetCount,
    int? bytes,
    DateTime? startedAt,
    Duration? duration,
    String? endReason,
    GlassesAiAnswerStatus? answer,
    String? transcript,
    String? answerText,
    String? answerAudioUrl,
    String? answerAudioPath,
    String? answerError,
    bool? answerIsTest,
    bool? speakingAnswer,
    List<GlassesAiSignal>? glassesSignals,
    String? notice,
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
      transcript: transcript ?? this.transcript,
      answerText: answerText ?? this.answerText,
      answerAudioUrl: answerAudioUrl ?? this.answerAudioUrl,
      answerAudioPath: answerAudioPath ?? this.answerAudioPath,
      answerError: answerError ?? this.answerError,
      answerIsTest: answerIsTest ?? this.answerIsTest,
      speakingAnswer: speakingAnswer ?? this.speakingAnswer,
      glassesSignals: glassesSignals ?? this.glassesSignals,
      notice: notice ?? this.notice,
      imagePath: imagePath ?? this.imagePath,
      audio: audio ?? this.audio,
      offline: offline ?? this.offline,
      sessionCount: sessionCount ?? this.sessionCount,
    );
  }
}
