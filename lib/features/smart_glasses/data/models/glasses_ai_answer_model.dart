import '../../domain/entities/glasses_ai_answer.dart';

/// Parses the response of `POST /ai/glasses/voice-chat`:
/// `{ "success": true, "transcript": "...", "answerText": "...", "audioUrl": "..." }`.
/// The fields may also sit under `data`, as some other endpoints return them.
class GlassesAiAnswerModel extends GlassesAiAnswer {
  const GlassesAiAnswerModel({
    required super.transcript,
    required super.answerText,
    super.audioUrl,
  });

  factory GlassesAiAnswerModel.fromJson(Map<String, dynamic> json) {
    final nested = json['data'];
    final body = nested is Map ? {...json, ...nested} : json;

    String textOf(List<String> keys) {
      for (final key in keys) {
        final value = body[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return '';
    }

    return GlassesAiAnswerModel(
      transcript: textOf(const ['transcript']),
      answerText: textOf(const ['answerText', 'answer']),
      audioUrl: textOf(const ['audioUrl']),
    );
  }
}
