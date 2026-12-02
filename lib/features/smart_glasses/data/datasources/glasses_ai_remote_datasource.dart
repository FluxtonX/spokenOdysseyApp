import 'package:dio/dio.dart';

import '../../../../core/constants/api_endpoints.dart';
import '../../../../core/error/exceptions.dart';
import '../../../../core/network/api_client.dart';

abstract class GlassesAiRemoteDataSource {
  /// Uploads the recorded question (WAV) and returns the response body.
  Future<Map<String, dynamic>> sendVoiceQuestion({
    required String voicePath,
    required Duration timeout,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
  });

  /// Downloads the answer audio to [savePath] and returns its Content-Type
  /// (empty when the server sent none).
  Future<String> downloadAnswerAudio({
    required String url,
    required String savePath,
  });
}

class GlassesAiRemoteDataSourceImpl implements GlassesAiRemoteDataSource {
  final ApiClient apiClient;

  /// For answer audio on other hosts (S3, a CDN): they must not get the
  /// app's Bearer token, which signed storage URLs reject.
  final Dio _plainDio;

  GlassesAiRemoteDataSourceImpl({required this.apiClient, Dio? plainDio})
    : _plainDio =
          plainDio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  @override
  Future<Map<String, dynamic>> sendVoiceQuestion({
    required String voicePath,
    required Duration timeout,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
  }) async {
    final formData = FormData.fromMap({
      'audio': await MultipartFile.fromFile(
        voicePath,
        filename: voicePath.split('/').last,
        contentType: DioMediaType('audio', 'wav'),
      ),
    });
    final response = await apiClient.post(
      ApiEndpoints.glassesVoiceChat,
      data: formData,
      // Speech-to-text + AI + text-to-speech takes longer than the default
      // 15 s receive limit.
      options: Options(sendTimeout: timeout, receiveTimeout: timeout),
      cancelToken: cancelToken,
      onSendProgress: onSendProgress,
    );
    final data = response.data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw ServerException(
      'The server sent an unexpected response.',
      statusCode: response.statusCode,
    );
  }

  @override
  Future<String> downloadAnswerAudio({
    required String url,
    required String savePath,
  }) async {
    final ownServer =
        Uri.parse(url).host == Uri.parse(ApiEndpoints.baseUrl).host;
    final dio = ownServer ? apiClient.dio : _plainDio;
    final response = await dio.download(
      url,
      savePath,
      options: Options(receiveTimeout: const Duration(seconds: 30)),
    );
    return response.headers.value(Headers.contentTypeHeader) ?? '';
  }
}
