import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../../../core/constants/api_endpoints.dart';
import '../../../../core/error/exceptions.dart';
import '../../domain/entities/glasses_ai_answer.dart';
import '../../domain/repositories/glasses_ai_repository.dart';
import '../datasources/glasses_ai_remote_datasource.dart';
import '../models/glasses_ai_answer_model.dart';

class GlassesAiRepositoryImpl implements GlassesAiRepository {
  final GlassesAiRemoteDataSource remoteDataSource;

  GlassesAiRepositoryImpl({required this.remoteDataSource});

  /// Express's default "Cannot POST …" page is HTML, which [ApiClient] turns
  /// into this generic message.
  static const _genericServerMessage = 'An unexpected server error occurred';

  @override
  Future<GlassesAiAnswer> askWithVoice({
    required String voicePath,
    required Duration timeout,
    void Function()? onUploaded,
  }) async {
    if (voicePath.isEmpty || !await File(voicePath).exists()) {
      throw const GlassesAiAnswerException(
        GlassesAiAnswerErrorKind.voiceFile,
        'The recorded question was not found on the phone, so it could not '
        'be sent. Press the AI button and ask again.',
      );
    }

    final cancelToken = CancelToken();
    var timedOut = false;
    final deadline = Timer(timeout, () {
      timedOut = true;
      cancelToken.cancel('No answer within ${timeout.inSeconds} s');
    });
    var uploaded = false;

    try {
      final json = await remoteDataSource.sendVoiceQuestion(
        voicePath: voicePath,
        // Dio's own limits sit past the deadline, so the deadline decides.
        timeout: timeout + const Duration(seconds: 5),
        cancelToken: cancelToken,
        onSendProgress: (sent, total) {
          if (uploaded || total <= 0 || sent < total) return;
          uploaded = true;
          onUploaded?.call();
        },
      );
      if (json['success'] == false) {
        throw GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.server,
          (json['message'] ?? json['error'] ?? 'The server could not answer.')
              .toString(),
        );
      }
      final answer = GlassesAiAnswerModel.fromJson(json);
      if (answer.answerText.isEmpty) {
        throw const GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.badResponse,
          'The server replied without an answer. Please try again.',
        );
      }
      return GlassesAiAnswer(
        transcript: answer.transcript,
        answerText: answer.answerText,
        audioUrl: _absoluteUrl(answer.audioUrl),
      );
    } catch (e) {
      if (timedOut) {
        throw const GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.timeout,
          'Answer took too long, try again.',
        );
      }
      if (e is GlassesAiAnswerException) rethrow;
      if (ErrorParser.isNetworkError(e)) {
        throw GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.offline,
          ErrorParser.extractMessage(e),
        );
      }
      if (e is ServerException) {
        throw GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.server,
          _serverMessage(e),
          statusCode: e.statusCode,
        );
      }
      if (e is FileSystemException) {
        throw GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.voiceFile,
          'The recorded question could not be read: ${e.message}',
        );
      }
      throw GlassesAiAnswerException(
        GlassesAiAnswerErrorKind.server,
        ErrorParser.extractMessage(e),
      );
    } finally {
      deadline.cancel();
    }
  }

  @override
  Future<String> saveAnswerAudio({
    required String audioUrl,
    required String voicePath,
  }) async {
    // Next to the question (`ai-<id>.wav` → `ai-<id>-answer.mp3`), so the
    // native side prunes it together with its session.
    final voice = File(voicePath);
    final name = voice.uri.pathSegments.last.replaceFirst(
      RegExp(r'\.wav$', caseSensitive: false),
      '',
    );
    final base = '${voice.parent.path}/$name-answer';
    final download = File('$base.download');
    try {
      final contentType = await remoteDataSource.downloadAnswerAudio(
        url: audioUrl,
        savePath: download.path,
      );
      if (!await download.exists() || await download.length() == 0) {
        throw const GlassesAiAnswerException(
          GlassesAiAnswerErrorKind.badResponse,
          'The answer audio was empty.',
        );
      }
      // The players pick the decoder from the file extension.
      final saved = await download.rename(
        '$base.${_audioExtension(audioUrl, contentType)}',
      );
      return saved.path;
    } catch (e) {
      if (await download.exists()) await download.delete();
      if (e is GlassesAiAnswerException) rethrow;
      throw GlassesAiAnswerException(
        ErrorParser.isNetworkError(e)
            ? GlassesAiAnswerErrorKind.offline
            : GlassesAiAnswerErrorKind.badResponse,
        'The answer audio could not be downloaded: '
        '${ErrorParser.extractMessage(e)}',
      );
    }
  }

  static String _serverMessage(ServerException e) {
    final code = e.statusCode;
    if (code == 404 && e.message == _genericServerMessage) {
      return 'AI answers are not available on the server yet '
          '(POST /api/ai/glasses/voice-chat returned 404).';
    }
    return code == null ? e.message : '${e.message} (HTTP $code)';
  }

  /// The server may return a path such as `/uploads/answer.mp3`.
  static String _absoluteUrl(String url) {
    if (url.isEmpty) return '';
    final uri = Uri.tryParse(url);
    if (uri == null) return '';
    if (uri.hasScheme) return url;
    return Uri.parse(ApiEndpoints.baseUrl).resolveUri(uri).toString();
  }

  static String _audioExtension(String url, String contentType) {
    const known = ['mp3', 'wav', 'm4a', 'aac', 'ogg', 'opus'];
    final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
    for (final ext in known) {
      if (path.endsWith('.$ext')) return ext;
    }
    final type = contentType.toLowerCase();
    if (type.contains('wav')) return 'wav';
    if (type.contains('mp4') || type.contains('m4a')) return 'm4a';
    if (type.contains('aac')) return 'aac';
    if (type.contains('opus')) return 'opus';
    if (type.contains('ogg')) return 'ogg';
    return 'mp3'; // audio/mpeg, and the usual text-to-speech default
  }
}
