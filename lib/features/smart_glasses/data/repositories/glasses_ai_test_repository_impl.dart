import 'dart:io';
import 'dart:typed_data';

import '../../domain/entities/glasses_ai_answer.dart';
import '../../domain/repositories/glasses_ai_repository.dart';

/// Answers glasses AI questions without any server, so the whole flow can be
/// tested on a device: button → voice → "thinking" → spoken reply on the
/// glasses. It checks the recorded question and replies with a fixed test
/// sentence; there is no speech-to-text or AI here. Replace it with
/// [GlassesAiRepositoryImpl] once the AI service exists.
class GlassesAiTestRepositoryImpl implements GlassesAiRepository {
  /// Pretend upload and processing times, long enough to see and hear the
  /// glasses react to "thinking".
  final Duration uploadDelay;
  final Duration thinkingDelay;

  const GlassesAiTestRepositoryImpl({
    this.uploadDelay = const Duration(milliseconds: 700),
    this.thinkingDelay = const Duration(milliseconds: 1800),
  });

  @override
  Future<GlassesAiAnswer> askWithVoice({
    required String voicePath,
    required Duration timeout,
    void Function()? onUploaded,
  }) async {
    final file = File(voicePath);
    if (voicePath.isEmpty || !await file.exists()) {
      throw const GlassesAiAnswerException(
        GlassesAiAnswerErrorKind.voiceFile,
        'The recorded question was not found on the phone. Press the AI '
        'button and ask again.',
      );
    }
    final seconds = await _wavSeconds(file);
    await Future<void>.delayed(uploadDelay);
    onUploaded?.call();
    await Future<void>.delayed(thinkingDelay);

    final heard = seconds == null
        ? 'I received your question'
        : 'I received ${seconds.toStringAsFixed(1)} seconds of your voice';
    return GlassesAiAnswer(
      transcript: '',
      answerText:
          'This is a test reply. $heard. Once the AI service is connected, '
          'the real answer will be spoken here.',
      isTest: true,
    );
  }

  @override
  Future<String> saveAnswerAudio({
    required String audioUrl,
    required String voicePath,
  }) {
    throw const GlassesAiAnswerException(
      GlassesAiAnswerErrorKind.badResponse,
      'Test replies are spoken by the phone and have no audio file.',
    );
  }

  /// Length of a PCM WAV file from its header (byte rate at offset 28).
  static Future<double?> _wavSeconds(File file) async {
    final raf = await file.open();
    try {
      final header = await raf.read(44);
      if (header.length < 44) return null;
      final byteRate = ByteData.sublistView(
        header,
      ).getUint32(28, Endian.little);
      if (byteRate == 0) return null;
      return ((await file.length()) - 44) / byteRate;
    } finally {
      await raf.close();
    }
  }
}
