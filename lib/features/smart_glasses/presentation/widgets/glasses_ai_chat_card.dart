import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:just_audio/just_audio.dart';

import '../../../../core/constants/app_colors.dart';
import '../../domain/entities/glasses_ai_chat.dart';
import '../cubit/glasses_ai_chat_cubit.dart';
import '../cubit/glasses_ai_chat_state.dart';
import '../cubit/glasses_cubit.dart';
import 'glasses_visuals.dart';

/// Shows the glasses' AI voice chat session: its status, the packets/bytes
/// that reached the app, the answer status and the recorded voice.
class GlassesAiChatCard extends StatefulWidget {
  const GlassesAiChatCard({super.key});

  @override
  State<GlassesAiChatCard> createState() => _GlassesAiChatCardState();
}

class _GlassesAiChatCardState extends State<GlassesAiChatCard> {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _playerSub;

  /// What is playing: a file path, or [_answerKey] for the spoken answer.
  String? _playingKey;
  bool _showDetails = false;

  static const _answerKey = 'answer';

  @override
  void initState() {
    super.initState();
    _playerSub = _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed && mounted) {
        setState(() => _playingKey = null);
      }
    });
  }

  @override
  void dispose() {
    _playerSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay(
    String key, {
    String? filePath,
    String? url,
    String error = 'This recording can\'t be played.',
  }) async {
    if (_playingKey == key) {
      await _player.stop();
      if (mounted) setState(() => _playingKey = null);
      return;
    }
    try {
      context.read<GlassesAiChatCubit>().stopSpeaking();
      await _player.stop();
      if (filePath != null && filePath.isNotEmpty) {
        await _player.setFilePath(filePath);
      } else {
        await _player.setUrl(url!);
      }
      if (mounted) setState(() => _playingKey = key);
      await _player.play();
    } catch (_) {
      if (!mounted) return;
      setState(() => _playingKey = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(error, style: GoogleFonts.outfit()),
        ),
      );
    }
  }

  /// Plays the answer: its audio file (or URL while downloading), or the
  /// phone's text-to-speech when the answer came without audio. Whether it is
  /// heard on the glasses or the phone follows the system audio route
  /// (glasses speaker when they are the connected Bluetooth audio device).
  void _playAnswer(GlassesAiChatState state) {
    if (!state.hasAnswerAudio) {
      final cubit = context.read<GlassesAiChatCubit>();
      state.speakingAnswer ? cubit.stopSpeaking() : cubit.speakAnswer();
      return;
    }
    _togglePlay(
      _answerKey,
      filePath: state.answerAudioPath,
      url: state.answerAudioUrl,
      error: 'The answer audio can\'t be played.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = context.select<GlassesCubit, bool>(
      (c) => c.state.isConnected,
    );
    return BlocConsumer<GlassesAiChatCubit, GlassesAiChatState>(
      listenWhen: (a, b) =>
          a.sessionId != b.sessionId || (!a.speakingAnswer && b.speakingAnswer),
      listener: (context, state) {
        // A new session replaces the old recording and answer, and the
        // spoken answer doesn't play over a recording.
        if (_playingKey != null) {
          _player.stop();
          setState(() => _playingKey = null);
        }
      },
      builder: (context, state) {
        if (!connected && state.phase == GlassesAiChatPhase.idle) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const GlassesSectionHeader(title: 'AI Voice Chat'),
              GlassesCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Header(state: state),
                    if (state.notice.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _StatusBanner(
                        icon: Icons.info_outline_rounded,
                        color: AppColors.warning,
                        text: state.notice,
                      ),
                    ],
                    if (state.phase != GlassesAiChatPhase.idle) ...[
                      const SizedBox(height: 14),
                      _Stats(state: state),
                    ],
                    if (state.phase == GlassesAiChatPhase.ended) ...[
                      const SizedBox(height: 12),
                      _answerSection(state),
                      if (state.glassesSignals.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Sent to glasses: '
                          '${state.glassesSignals.map((s) => s.label).join(' → ')}',
                          style: GoogleFonts.outfit(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                    if (state.audio != null) ...[
                      const SizedBox(height: 12),
                      _audioSection(state.audio!),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _audioSection(GlassesAiChatAudio audio) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                audio.isPlayable
                    ? '${audio.formatLabel} · '
                          '${(audio.audioDurationMs / 1000).toStringAsFixed(1)} s'
                    : audio.formatLabel,
                style: GoogleFonts.outfit(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            if (audio.isPlayable)
              _PlayButton(
                label: 'Play voice',
                playing: _playingKey == audio.audioPath,
                onTap: () =>
                    _togglePlay(audio.audioPath, filePath: audio.audioPath),
              ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _showDetails = !_showDetails),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primary,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
            ),
            child: Text(
              _showDetails ? 'Hide data details' : 'Data details',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (_showDetails) ...[
          SelectableText(
            audio.summary.isEmpty ? 'No details.' : audio.summary,
            style: GoogleFonts.robotoMono(
              fontSize: 11,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          if (audio.rawAsPcmPath.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Raw bytes played as 16 kHz PCM (speech = PCM, noise = not PCM)',
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                _PlayButton(
                  label: 'Play raw',
                  playing: _playingKey == audio.rawAsPcmPath,
                  onTap: () => _togglePlay(
                    audio.rawAsPcmPath,
                    filePath: audio.rawAsPcmPath,
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  Widget _answerSection(GlassesAiChatState state) {
    final retry = state.canRetryAnswer
        ? context.read<GlassesAiChatCubit>().retryAnswer
        : null;
    switch (state.answer) {
      case GlassesAiAnswerStatus.none:
        return const SizedBox.shrink();
      case GlassesAiAnswerStatus.preparing:
        return const _StatusBanner(
          icon: Icons.hourglass_top_rounded,
          color: AppColors.primary,
          text: 'Preparing your voice…',
          busy: true,
        );
      case GlassesAiAnswerStatus.sending:
        return const _StatusBanner(
          icon: Icons.cloud_upload_outlined,
          color: AppColors.primary,
          text: 'Sending your voice…',
          busy: true,
        );
      case GlassesAiAnswerStatus.thinking:
        return const _StatusBanner(
          icon: Icons.psychology_outlined,
          color: AppColors.primary,
          text: 'Thinking…',
          busy: true,
        );
      case GlassesAiAnswerStatus.received:
        return _AnswerView(
          state: state,
          playing: _playingKey == _answerKey || state.speakingAnswer,
          onPlay: () => _playAnswer(state),
        );
      case GlassesAiAnswerStatus.internetRequired:
        return _StatusBanner(
          icon: Icons.wifi_off_rounded,
          color: AppColors.error,
          text:
              'Internet required. Your phone is offline, so your question '
              'can\'t be answered. Your recorded voice is kept below — '
              'connect to the internet and tap Try again.',
          onRetry: retry,
        );
      case GlassesAiAnswerStatus.timeout:
        return _StatusBanner(
          icon: Icons.timer_off_outlined,
          color: AppColors.warning,
          text: 'Answer took too long, try again.',
          onRetry: retry,
        );
      case GlassesAiAnswerStatus.failed:
        return _StatusBanner(
          icon: Icons.error_outline_rounded,
          color: AppColors.error,
          text: state.answerError,
          onRetry: retry,
        );
      case GlassesAiAnswerStatus.noVoice:
        return const _StatusBanner(
          icon: Icons.mic_off_rounded,
          color: AppColors.warning,
          text:
              'No voice data reached the app. Press the AI button and speak '
              'again.',
        );
    }
  }
}

class _Header extends StatelessWidget {
  final GlassesAiChatState state;

  const _Header({required this.state});

  @override
  Widget build(BuildContext context) {
    final (icon, color, title, body) = switch (state.phase) {
      GlassesAiChatPhase.idle => (
        Icons.mic_none_rounded,
        AppColors.primary,
        'Ask the AI with your glasses',
        'Press the AI button on your glasses and ask one question. Recording '
            'stops by itself after about 10 seconds — your answer is prepared '
            'after that.',
      ),
      GlassesAiChatPhase.listening => (
        Icons.hearing_rounded,
        AppColors.primary,
        'Listening…',
        'AI session started on the glasses. Waiting for voice data.',
      ),
      GlassesAiChatPhase.receiving => (
        Icons.graphic_eq_rounded,
        AppColors.success,
        'Receiving your voice…',
        'Voice data is arriving from the glasses.',
      ),
      GlassesAiChatPhase.ended => (
        Icons.check_circle_outline_rounded,
        state.packetCount > 0 ? AppColors.success : AppColors.warning,
        'AI session ended',
        _endText(state),
      ),
    };
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
          ),
          child: state.phase == GlassesAiChatPhase.listening
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: AppColors.primary,
                  ),
                )
              : Icon(icon, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _endText(GlassesAiChatState s) {
    final reason = switch (s.endReason) {
      'glasses' => 'Ended by the glasses',
      'silence' => 'Voice stopped',
      'timeout' => 'No end signal from the glasses',
      'maxDuration' => 'Time limit reached',
      'noData' => 'No voice data arrived',
      'disconnected' => 'Glasses disconnected',
      'stalled' => 'The glasses stopped sending',
      'restarted' => 'A new session started',
      _ => 'Session closed',
    };
    return '$reason after ${(s.duration.inMilliseconds / 1000).toStringAsFixed(1)} s.';
  }
}

class _Stats extends StatelessWidget {
  final GlassesAiChatState state;

  const _Stats({required this.state});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _Stat(label: 'Packets', value: '${state.packetCount}'),
        const SizedBox(width: 8),
        _Stat(label: 'Data', value: formatGlassesBytes(state.bytes)),
        const SizedBox(width: 8),
        _Stat(label: 'Session', value: '#${state.sessionCount}'),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;

  const _Stat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borderLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: GoogleFonts.outfit(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              label,
              style: GoogleFonts.outfit(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One answer status line: icon (or spinner), text, optional Try again.
class _StatusBanner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  final bool busy;
  final VoidCallback? onRetry;

  const _StatusBanner({
    required this.icon,
    required this.color,
    required this.text,
    this.busy = false,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (busy)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: color,
                    ),
                  ),
                )
              else
                Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    color: AppColors.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (onRetry != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  minimumSize: const Size(0, 34),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(
                  'Try again',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The question as the server understood it, the AI's answer, and Play answer.
class _AnswerView extends StatelessWidget {
  final GlassesAiChatState state;
  final bool playing;
  final VoidCallback? onPlay;

  const _AnswerView({required this.state, required this.playing, this.onPlay});

  @override
  Widget build(BuildContext context) {
    final body = GoogleFonts.outfit(
      fontSize: 13,
      color: AppColors.textPrimary,
      height: 1.4,
    );
    final label = body.copyWith(fontWeight: FontWeight.w700);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.smart_toy_outlined,
                color: AppColors.success,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  state.answerIsTest
                      ? 'Test reply received (no AI yet)'
                      : 'Answer received',
                  style: label.copyWith(color: AppColors.success),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (state.transcript.isNotEmpty || state.answerIsTest) ...[
            SelectableText.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'You asked: ', style: label),
                  TextSpan(
                    text: state.transcript.isNotEmpty
                        ? state.transcript
                        : 'your recorded question (tap Play voice below). '
                              'Speech-to-text comes with the AI service.',
                    style: body,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          SelectableText.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: state.answerIsTest ? 'Test reply: ' : 'AI answer: ',
                  style: label,
                ),
                TextSpan(text: state.answerText, style: body),
              ],
            ),
          ),
          if (onPlay != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: _PlayButton(
                label: 'Play answer',
                playing: playing,
                onTap: onPlay!,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  final String label;
  final bool playing;
  final VoidCallback onTap;

  const _PlayButton({
    required this.label,
    required this.playing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: FilledButton.icon(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: Icon(
          playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
          size: 20,
        ),
        label: Text(
          playing ? 'Stop' : label,
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
