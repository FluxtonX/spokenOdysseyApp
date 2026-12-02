import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/network/network_info.dart';
import '../../domain/entities/glasses_ai_chat.dart';
import '../../domain/repositories/glasses_repository.dart';
import 'glasses_ai_chat_state.dart';

/// Follows AI voice chat sessions started with the glasses' AI button:
/// idle → listening → receiving → ended, then waits for the AI answer and
/// reports "internet required" instead of waiting forever when none comes.
class GlassesAiChatCubit extends Cubit<GlassesAiChatState> {
  final GlassesRepository repository;
  final NetworkInfo networkInfo;
  StreamSubscription<GlassesAiChatEvent>? _subscription;
  Timer? _answerTimer;
  Timer? _stallTimer;
  DateTime _lastDataEmit = DateTime.fromMillisecondsSinceEpoch(0);

  /// How long to wait for an AI answer after the session ended.
  static const _answerTimeout = Duration(seconds: 15);

  /// The native side closes stuck sessions itself; this is a last resort.
  static const _stallTimeout = Duration(seconds: 30);

  /// Packets arrive ~50 per second; the counters on screen update at most this often.
  static const _dataEmitInterval = Duration(milliseconds: 100);

  GlassesAiChatCubit({required this.repository, required this.networkInfo})
    : super(const GlassesAiChatState()) {
    _subscription = repository.aiChatEvents.listen(_onEvent);
  }

  void _onEvent(GlassesAiChatEvent event) {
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
    _answerTimer?.cancel();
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
    if (!state.isActive) _onStarted(e.sessionId);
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
            ? GlassesAiAnswerStatus.waiting
            : GlassesAiAnswerStatus.noVoice,
      ),
    );
    if (hasVoice) _waitForAnswer();
  }

  void _onAudio(GlassesAiChatAudioReady e) {
    if (state.sessionId != null &&
        e.sessionId != null &&
        e.sessionId != state.sessionId) {
      return;
    }
    debugPrint('[GlassesAI] session data: ${e.audio.summary}');
    emit(state.copyWith(audio: e.audio));
  }

  void _onText(GlassesAiChatText e) {
    if (e.text.trim().isEmpty) return;
    _answerTimer?.cancel();
    emit(
      state.copyWith(
        answer: GlassesAiAnswerStatus.received,
        answerText: state.answerText.isEmpty
            ? e.text
            : '${state.answerText}\n${e.text}',
      ),
    );
  }

  /// Waits for an answer; without one, tells whether the phone is offline.
  Future<void> _waitForAnswer() async {
    _answerTimer?.cancel();
    final online = await networkInfo.checkNow();
    if (state.answer != GlassesAiAnswerStatus.waiting) return;
    if (!online) {
      emit(
        state.copyWith(
          answer: GlassesAiAnswerStatus.internetRequired,
          offline: true,
        ),
      );
      return;
    }
    emit(state.copyWith(offline: false));
    final sessionId = state.sessionId;
    _answerTimer = Timer(_answerTimeout, () async {
      if (state.sessionId != sessionId ||
          state.answer != GlassesAiAnswerStatus.waiting) {
        return;
      }
      final stillOnline = await networkInfo.checkNow();
      if (state.sessionId != sessionId ||
          state.answer != GlassesAiAnswerStatus.waiting) {
        return;
      }
      emit(
        state.copyWith(
          answer: stillOnline
              ? GlassesAiAnswerStatus.noAnswer
              : GlassesAiAnswerStatus.internetRequired,
          offline: !stillOnline,
        ),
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
    _answerTimer?.cancel();
    _stallTimer?.cancel();
    return super.close();
  }
}
