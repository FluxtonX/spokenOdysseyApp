/// The AI's answer to one question asked with the glasses' AI button.
class GlassesAiAnswer {
  /// What the user said (speech-to-text of the recorded question).
  final String transcript;

  /// The AI's answer as text.
  final String answerText;

  /// The answer as speech (absolute URL), or empty when the server sent none.
  /// Without it the phone speaks [answerText] itself.
  final String audioUrl;

  /// A placeholder reply from the on-phone test responder, not an AI answer.
  final bool isTest;

  const GlassesAiAnswer({
    required this.transcript,
    required this.answerText,
    this.audioUrl = '',
    this.isTest = false,
  });

  bool get hasAudio => audioUrl.isNotEmpty;
}

enum GlassesAiAnswerErrorKind {
  /// The request never reached the server (no internet, DNS, connection).
  offline,

  /// No answer within the time limit.
  timeout,

  /// The server answered with an error.
  server,

  /// The server answered, but without a usable answer.
  badResponse,

  /// The recorded question could not be read from the phone.
  voiceFile,
}

/// Why asking the AI failed. [message] is safe to show to the user.
class GlassesAiAnswerException implements Exception {
  final GlassesAiAnswerErrorKind kind;
  final String message;
  final int? statusCode;

  const GlassesAiAnswerException(this.kind, this.message, {this.statusCode});

  @override
  String toString() => message;
}
