import 'dart:typed_data';

import '../../domain/entities/glasses_ai_chat.dart';

/// Parses the AI chat events of the glasses event channel (same names and
/// fields on Android and iOS). Returns null for every other event.
class GlassesAiChatEventModel {
  const GlassesAiChatEventModel._();

  static GlassesAiChatEvent? fromEvent(Map<String, dynamic> event) {
    final sessionId = (event['sessionId'] as num?)?.toInt();
    int intOf(String key) => (event[key] as num?)?.toInt() ?? 0;
    String textOf(String key) => event[key] as String? ?? '';

    switch (event['event'] as String?) {
      case 'aiChatSessionStarted':
        return GlassesAiChatStarted(
          sessionId: sessionId,
          implicit: event['implicit'] == true,
        );
      case 'aiChatData':
        final raw = event['data'];
        return GlassesAiChatData(
          sessionId: sessionId,
          data: raw is Uint8List ? raw : Uint8List(0),
          packetCount: intOf('packetCount'),
          bytes: intOf('bytes'),
        );
      case 'aiChatSessionEnded':
        return GlassesAiChatEnded(
          sessionId: sessionId,
          reason: textOf('reason'),
          packetCount: intOf('packetCount'),
          bytes: intOf('bytes'),
          duration: Duration(milliseconds: intOf('durationMs')),
        );
      case 'aiChatAudioReady':
        return GlassesAiChatAudioReady(
          sessionId: sessionId,
          audio: GlassesAiChatAudio(
            format: textOf('format'),
            summary: textOf('summary'),
            audioPath: textOf('audioPath'),
            audioDurationMs: intOf('audioDurationMs'),
            rawPath: textOf('rawPath'),
            rawAsPcmPath: textOf('rawAsPcmPath'),
          ),
        );
      case 'aiChatText':
        return GlassesAiChatText(sessionId: sessionId, text: textOf('text'));
      case 'aiChatImage':
        return GlassesAiChatImage(
          sessionId: sessionId,
          path: textOf('path'),
          bytes: intOf('bytes'),
        );
    }
    return null;
  }
}
