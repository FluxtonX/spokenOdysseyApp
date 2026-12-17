import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/network/network_info.dart';
import '../../domain/entities/glasses_ai_answer.dart';
import '../../domain/entities/glasses_ai_chat.dart';
import '../../domain/repositories/glasses_ai_repository.dart';
import '../../domain/repositories/glasses_ai_speaker.dart';
import '../../domain/repositories/glasses_repository.dart';
import 'glasses_ai_chat_state.dart';

/// Follows AI voice chat sessions started with the glasses' AI button:
/// idle → listening → receiving → ended. The glasses end a session by
/// themselves (~10 s of voice); the recorded question is then answered:
/// preparing → sending → thinking → received (spoken aloud), or internet
/// required / timeout / failed. One press = one question.
///
/// Like the vendor app, the glasses are told what the AI is doing
/// (thinking, speaking, no network) so they can react.
class GlassesAiChatCubit extends Cubit<GlassesAiChatState> {
  final GlassesRepository repository;
  final GlassesAiRepository aiRepository;
  final GlassesAiSpeaker speaker;
  final NetworkInfo networkInfo;
  StreamSubscription<GlassesAiChatEvent>? _subscription;
  Timer? _voiceFileTimer;
  Timer? _stallTimer;
  DateTime _lastDataEmit = DateTime.fromMillisecondsSinceEpoch(0);

  /// Numbers each answer request; results of an older one are dropped.
  int _askId = 0;

  /// Numbers each spoken answer, so stopping and finishing end it only once.
  int _speakId = 0;

  /// A session the glasses started while the previous answer was still on
  /// its way. Its events are ignored so the pending answer isn't lost.
  bool _ignoringSession = false;
  int? _ignoredSessionId;

  /// Upload + speech-to-text + AI + text-to-speech must finish within this.
  static const answerTimeout = Duration(seconds: 30);

  /// The native side saves the recorded voice within about a second.
  static const _voiceFileTimeout = Duration(seconds: 10);

  /// The native side closes stuck sessions itself; this is a last resort.
  static const _stallTimeout = Duration(seconds: 30);

  /// Packets arrive ~50 per second; the counters on screen update at most this often.
  static const _dataEmitInterval = Duration(milliseconds: 100);

  GlassesAiChatCubit({
    required this.repository,
    required this.aiRepository,
    required this.speaker,
    required this.networkInfo,
  }) : super(const GlassesAiChatState()) {
    _subscription = repository.aiChatEvents.listen(_onEvent);
  }

  /// Sends the last recorded question again after it failed.
  void retryAnswer() {
    if (!state.canRetryAnswer) return;
    emit(state.copyWith(notice: ''));
    _ask();
  }

  /// Speaks the answer (again) with the phone's text-to-speech; the glasses
  /// are told "speaking" meanwhile. Heard on the glasses when they are the
  /// phone's Bluetooth audio device.
  Future<void> speakAnswer() async {
    if (state.answer != GlassesAiAnswerStatus.received ||
        state.answerText.isEmpty ||
        state.speakingAnswer) {
      return;
    }
    final id = ++_speakId;
    emit(state.copyWith(speakingAnswer: true));
    _signal(GlassesAiSignal.speaking);
    try {
      await speaker.speak(state.answerText);
    } catch (e) {
      debugPrint('[GlassesAI] answer not spoken: $e');
    }
    _finishSpeaking(id);
  }

  Future<void> stopSpeaking() async {
    if (!state.speakingAnswer) return;
    final id = _speakId;
    await speaker.stop();
    _finishSpeaking(id);
  }

  void _finishSpeaking(int id) {
    if (id != _speakId || !state.speakingAnswer) return;
    _speakId++; // a late completion of the same answer does nothing
    _signal(GlassesAiSignal.speakingDone);
    emit(state.copyWith(speakingAnswer: false));
  }

  void _onEvent(GlassesAiChatEvent event) {
    if (_ignoringSession && event.sessionId == _ignoredSessionId) {
      if (event is GlassesAiChatEnded) {
        _ignoringSession = false;
        _ignoredSessionId = null;
      }
      return;
    }
    switch (event) {
      case final GlassesAiChatStarted e:
        _onStarted(e.sessionId);
      case final GlassesAiChatData e:
        _onData(e);
      case final GlassesAiChatEnded e:
        _onEnded(e);
      case final GlassesAiChatAudioReady e:
        _onAudio(e);
      case final GlassesAiChatText e:
        _onText(e);
      case final GlassesAiChatImage e:
        if (e.path.isNotEmpty) emit(state.copyWith(imagePath: e.path));
    }
  }

  void _onStarted(int? sessionId) {
    if (state.isAnswerBusy) {
      // Keep the pending answer; this press is not a question.
      debugPrint('[GlassesAI] session $sessionId ignored: answer pending');
      _ignoringSession = true;
      _ignoredSessionId = sessionId;
      emit(
        state.copyWith(
          notice:
              'Still preparing the answer to your last question, so the new '
              'button press was ignored. Ask again once the answer is shown.',
        ),
      );
      return;
    }
    _ignoringSession = false;
    _ignoredSessionId = null;
    _voiceFileTimer?.cancel();
    _askId++; // a late answer audio download must not touch the new session
    if (state.speakingAnswer) {
      // A new question interrupts the spoken answer.
      _speakId++;
      speaker.stop();
      _signal(GlassesAiSignal.speakingDone);
    }
    debugPrint('[GlassesAI] session started ($sessionId)');
    emit(
      GlassesAiChatState(
        phase: GlassesAiChatPhase.listening,
        sessionId: sessionId,
        startedAt: DateTime.now(),
        offline: !networkInfo.isOnline,
        sessionCount: state.sessionCount + 1,
      ),
    );
    _armStallTimer();
    _refreshOnline();
  }

  void _onData(GlassesAiChatData e) {
    // Data without a start signal (missed or not sent): open the session now.
    if (!state.isActive) {
      _onStarted(e.sessionId);
      if (!state.isActive) return; // ignored: an answer is pending
    }
    _armStallTimer();
    final now = DateTime.now();
    final firstData = state.phase == GlassesAiChatPhase.listening;
    if (!firstData && now.difference(_lastDataEmit) < _dataEmitInterval) return;
    _lastDataEmit = now;
    emit(
      state.copyWith(
        phase: GlassesAiChatPhase.receiving,
        packetCount: e.packetCount,
        bytes: e.bytes,
      ),
    );
  }

  void _onEnded(GlassesAiChatEnded e) {
    // A stray end signal for a session that is already closed changes nothing.
    if (!state.isActive && state.phase != GlassesAiChatPhase.idle) return;
    _stallTimer?.cancel();
    debugPrint(
      '[GlassesAI] session ended (${e.reason}): ${e.packetCount} packets, '
      '${e.bytes} bytes, ${e.duration.inMilliseconds} ms',
    );
    final hasVoice = e.packetCount > 0;
    emit(
      state.copyWith(
        phase: GlassesAiChatPhase.ended,
        sessionId: e.sessionId,
        packetCount: e.packetCount,
        bytes: e.bytes,
        duration: e.duration,
        endReason: e.reason,
        answer: hasVoice
            ? GlassesAiAnswerStatus.preparing
            : GlassesAiAnswerStatus.noVoice,
      ),
    );
    if (!hasVoice) return;
    if (state.audio != null) {
      _ask();
    } else {
      _armVoiceFileTimer();
    }
  }

  void _onAudio(GlassesAiChatAudioReady e) {
    if (state.sessionId != null &&
        e.sessionId != null &&
        e.sessionId != state.sessionId) {
      return;
    }
    debugPrint('[GlassesAI] session data: ${e.audio.summary}');
    emit(state.copyWith(audio: e.audio));
    // The question is answered as soon as its voice file exists.
    if (state.phase == GlassesAiChatPhase.ended &&
        state.answer == GlassesAiAnswerStatus.preparing) {
      _ask();
    }
  }

  void _onText(GlassesAiChatText e) {
    if (e.text.trim().isEmpty) return;
    emit(
      state.copyWith(
        answer: GlassesAiAnswerStatus.received,
        answerText: state.answerText.isEmpty
            ? e.text
            : '${state.answerText}\n${e.text}',
      ),
    );
  }

  /// Sends the session's recorded question and shows the answer.
  Future<void> _ask() async {
    _voiceFileTimer?.cancel();
    final audio = state.audio;
    if (audio == null || !audio.isPlayable) {
      emit(
        state.copyWith(
          answer: GlassesAiAnswerStatus.failed,
          answerError:
              'Your voice could not be turned into an audio file, so it '
              'can\'t be sent. Press the AI button and ask again.',
        ),
      );
      return;
    }
    final askId = ++_askId;
    bool current() => askId == _askId && !isClosed;

    emit(
      state.copyWith(
        answer: GlassesAiAnswerStatus.sending,
        transcript: '',
        answerText: '',
        answerAudioUrl: '',
        answerAudioPath: '',
        answerError: '',
        answerIsTest: false,
        glassesSignals: const [],
      ),
    );
    // AI answers need the internet (as in the vendor app), so the offline
    // path is the same with the on-phone test reply.
    if (!await networkInfo.checkNow()) {
      if (current()) _emitOffline();
      return;
    }
    if (!current()) return;
    _signal(GlassesAiSignal.thinking);

    try {
      final answer = await aiRepository.askWithVoice(
        voicePath: audio.audioPath,
        timeout: answerTimeout,
        onUploaded: () {
          if (current() && state.answer == GlassesAiAnswerStatus.sending) {
            emit(state.copyWith(answer: GlassesAiAnswerStatus.thinking));
          }
        },
      );
      if (!current()) return;
      debugPrint(
        '[GlassesAI] answer received (${answer.answerText.length} chars, '
        'audio: ${answer.hasAudio}, test: ${answer.isTest})',
      );
      _signal(GlassesAiSignal.thinkingDone);
      emit(
        state.copyWith(
          answer: GlassesAiAnswerStatus.received,
          offline: false,
          transcript: answer.transcript,
          answerText: answer.answerText,
          answerAudioUrl: answer.audioUrl,
          answerIsTest: answer.isTest,
        ),
      );
      if (answer.hasAudio) {
        _saveAnswerAudio(askId, answer.audioUrl, audio.audioPath);
      } else {
        // No audio from the AI: the phone says the answer (hands-free).
        speakAnswer();
      }
    } on GlassesAiAnswerException catch (e) {
      if (!current()) return;
      debugPrint('[GlassesAI] answer failed (${e.kind.name}): ${e.message}');
      _signal(GlassesAiSignal.thinkingDone);
      switch (e.kind) {
        case GlassesAiAnswerErrorKind.offline:
          // Tell "no internet" apart from "server unreachable".
          final online = await networkInfo.checkNow();
          if (!current()) return;
          if (!online) {
            _emitOffline();
          } else {
            _emitFailed(
              'Couldn\'t reach the Spoken Odyssey server (${e.message}). '
              'Please try again.',
            );
          }
        case GlassesAiAnswerErrorKind.timeout:
          emit(state.copyWith(answer: GlassesAiAnswerStatus.timeout));
        case GlassesAiAnswerErrorKind.server:
        case GlassesAiAnswerErrorKind.badResponse:
        case GlassesAiAnswerErrorKind.voiceFile:
          _emitFailed(e.message);
      }
    } catch (e) {
      if (!current()) return;
      debugPrint('[GlassesAI] answer failed: $e');
      _signal(GlassesAiSignal.thinkingDone);
      _emitFailed(e.toString());
    }
  }

  /// Downloads the spoken answer so it plays from a local file. If this
  /// fails, "Play answer" streams [url] instead.
  Future<void> _saveAnswerAudio(int askId, String url, String voicePath) async {
    try {
      final path = await aiRepository.saveAnswerAudio(
        audioUrl: url,
        voicePath: voicePath,
      );
      if (askId != _askId) return;
      emit(state.copyWith(answerAudioPath: path));
    } catch (e) {
      debugPrint('[GlassesAI] answer audio not saved, will stream it: $e');
    }
  }

  void _emitOffline() {
    _signal(GlassesAiSignal.noNetwork);
    emit(
      state.copyWith(
        answer: GlassesAiAnswerStatus.internetRequired,
        offline: true,
      ),
    );
  }

  /// Tells the glasses what the AI is doing; logged, and listed on the card
  /// once sent.
  void _signal(GlassesAiSignal signal) {
    final sessionId = state.sessionId;
    repository.sendAiSignal(signal).then((ok) {
      debugPrint(
        '[GlassesAI] glasses signal ${signal.label} '
        '(0x${signal.code.toRadixString(16)}): ${ok ? 'sent' : 'not sent'}',
      );
      if (!ok || state.sessionId != sessionId) return;
      emit(state.copyWith(glassesSignals: [...state.glassesSignals, signal]));
    });
  }

  void _emitFailed(String message) {
    emit(
      state.copyWith(
        answer: GlassesAiAnswerStatus.failed,
        answerError: message.isEmpty ? 'Something went wrong.' : message,
      ),
    );
  }

  /// Every ended session must reach a final state, even if its voice file
  /// never arrives.
  void _armVoiceFileTimer() {
    _voiceFileTimer?.cancel();
    final sessionId = state.sessionId;
    _voiceFileTimer = Timer(_voiceFileTimeout, () {
      if (state.sessionId != sessionId ||
          state.answer != GlassesAiAnswerStatus.preparing) {
        return;
      }
      _emitFailed(
        'Your voice was not saved, so it could not be sent. Press the AI '
        'button and ask again.',
      );
    });
  }

  void _armStallTimer() {
    _stallTimer?.cancel();
    _stallTimer = Timer(_stallTimeout, () {
      if (!state.isActive) return;
      _onEnded(
        GlassesAiChatEnded(
          sessionId: state.sessionId,
          reason: 'stalled',
          packetCount: state.packetCount,
          bytes: state.bytes,
          duration: state.startedAt == null
              ? Duration.zero
              : DateTime.now().difference(state.startedAt!),
        ),
      );
    });
  }

  Future<void> _refreshOnline() async {
    final online = await networkInfo.checkNow();
    if (state.offline == !online) return;
    emit(state.copyWith(offline: !online));
  }

  @override
  void emit(GlassesAiChatState state) {
    if (isClosed) return;
    super.emit(state);
  }

  @override
  Future<void> close() {
    _subscription?.cancel();
    _voiceFileTimer?.cancel();
    _stallTimer?.cancel();
    speaker.stop();
    return super.close();
  }
}
