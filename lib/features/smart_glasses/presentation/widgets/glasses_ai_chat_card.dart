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
  String? _playingPath;
  bool _showDetails = false;

  @override
  void initState() {
    super.initState();
    _playerSub = _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed && mounted) {
        setState(() => _playingPath = null);
      }
    });
  }

  @override
  void dispose() {
    _playerSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay(String path) async {
    if (_playingPath == path) {
      await _player.stop();
      if (mounted) setState(() => _playingPath = null);
      return;
    }
    try {
      await _player.stop();
      await _player.setFilePath(path);
      if (mounted) setState(() => _playingPath = path);
      await _player.play();
    } catch (_) {
      if (!mounted) return;
      setState(() => _playingPath = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            'This recording can\'t be played.',
            style: GoogleFonts.outfit(),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = context.select<GlassesCubit, bool>(
      (c) => c.state.isConnected,
    );
    return BlocConsumer<GlassesAiChatCubit, GlassesAiChatState>(
      listenWhen: (a, b) => a.sessionId != b.sessionId,
      listener: (context, state) {
        // A new session replaces the old recording.
        if (_playingPath != null) {
          _player.stop();
          setState(() => _playingPath = null);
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
                    if (state.phase != GlassesAiChatPhase.idle) ...[
                      const SizedBox(height: 14),
                      _Stats(state: state),
                    ],
                    if (state.phase == GlassesAiChatPhase.ended) ...[
                      const SizedBox(height: 12),
                      _AnswerStatus(state: state),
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
                playing: _playingPath == audio.audioPath,
                onTap: () => _togglePlay(audio.audioPath),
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
                  playing: _playingPath == audio.rawAsPcmPath,
                  onTap: () => _togglePlay(audio.rawAsPcmPath),
                ),
              ],
            ),
          ],
        ],
      ],
    );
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
        'Press the AI button on your glasses',
        'Then speak. The voice data the glasses send shows up here.',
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

class _AnswerStatus extends StatelessWidget {
  final GlassesAiChatState state;

  const _AnswerStatus({required this.state});

  @override
  Widget build(BuildContext context) {
    final (icon, color, text) = switch (state.answer) {
      GlassesAiAnswerStatus.waiting => (
        Icons.hourglass_top_rounded,
        AppColors.primary,
        'Waiting for the AI answer…',
      ),
      GlassesAiAnswerStatus.received => (
        Icons.smart_toy_outlined,
        AppColors.success,
        state.answerText,
      ),
      GlassesAiAnswerStatus.internetRequired => (
        Icons.wifi_off_rounded,
        AppColors.error,
        'Internet required. Your phone is offline, so the AI can\'t answer. '
            'Connect to the internet and press the AI button again.',
      ),
      GlassesAiAnswerStatus.noAnswer => (
        Icons.info_outline_rounded,
        AppColors.warning,
        'No AI answer received. AI answers need an internet connection — '
            'check it and press the AI button again.',
      ),
      GlassesAiAnswerStatus.noVoice => (
        Icons.mic_off_rounded,
        AppColors.warning,
        'No voice data reached the app. Press the AI button and speak again.',
      ),
      GlassesAiAnswerStatus.none => (
        Icons.info_outline_rounded,
        AppColors.textSecondary,
        '',
      ),
    };
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
