import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../domain/repositories/glasses_ai_speaker.dart';

/// Text-to-speech with the phone's built-in engine (works offline). The app's
/// audio session is left as it is, so the glasses keep their audio route.
class GlassesAiSpeakerImpl implements GlassesAiSpeaker {
  final FlutterTts _tts;
  Future<void>? _setup;

  GlassesAiSpeakerImpl({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  Future<void> _ensureSetUp() => _setup ??= () async {
    await _tts.awaitSpeakCompletion(true);
    await _tts.setSpeechRate(Platform.isIOS ? 0.5 : 0.48);
    if (Platform.isIOS) {
      // Speak through the app's own audio session (Bluetooth enabled) and
      // keep it active afterwards.
      await _tts.setSharedInstance(true);
      await _tts.autoStopSharedSession(false);
    }
  }();

  @override
  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await _ensureSetUp();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('[GlassesAI] text-to-speech failed: $e');
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
