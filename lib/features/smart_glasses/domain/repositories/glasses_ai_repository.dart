import '../entities/glasses_ai_answer.dart';

/// Answers questions asked with the glasses' AI button (speech-to-text, AI
/// answer and text-to-speech all run on the server).
abstract class GlassesAiRepository {
  /// Uploads the recorded question ([voicePath], a WAV file) and returns the
  /// AI's answer. [onUploaded] fires once the upload has finished, while the
  /// server is still working on the answer. Gives up after [timeout].
  ///
  /// Throws [GlassesAiAnswerException].
  Future<GlassesAiAnswer> askWithVoice({
    required String voicePath,
    required Duration timeout,
    void Function()? onUploaded,
  });

  /// Saves the answer audio next to the recorded question and returns the
  /// local file path, so it plays without streaming and can be replayed.
  ///
  /// Throws [GlassesAiAnswerException].
  Future<String> saveAnswerAudio({
    required String audioUrl,
    required String voicePath,
  });
}
