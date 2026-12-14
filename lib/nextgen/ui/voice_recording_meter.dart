import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/nextgen_theme.dart';

/// Displays recent microphone levels and the elapsed time while capture is live.
class VoiceRecordingMeter extends StatefulWidget {
  const VoiceRecordingMeter({super.key, required this.levels});

  final Stream<double> levels;

  @override
  State<VoiceRecordingMeter> createState() => _VoiceRecordingMeterState();
}

class _VoiceRecordingMeterState extends State<VoiceRecordingMeter> {
  static const _barCount = 16;
  final _samples = List<double>.filled(_barCount, 0, growable: true);
  final _clock = Stopwatch()..start();
  late final Timer _ticker;
  late final StreamSubscription<double> _levels;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
    _levels = widget.levels.listen((dbfs) {
      if (!dbfs.isFinite) return;
      setState(() {
        _samples.removeAt(0);
        _samples.add(((dbfs + 52) / 52).clamp(0.0, 1.0));
      });
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _ticker.cancel();
    unawaited(_levels.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    final seconds = _clock.elapsed.inSeconds;
    final elapsed =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final transition = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 90);
    return Row(
      children: [
        Expanded(
          child: ExcludeSemantics(
            child: SizedBox(
              key: const ValueKey('ng-voice-waveform'),
              height: 24,
              child: Row(
                spacing: 2,
                children: [
                  for (final (index, sample) in _samples.indexed)
                    Expanded(
                      child: AnimatedContainer(
                        key: ValueKey(index),
                        duration: transition,
                        height: 3 + 21 * sample,
                        decoration: BoxDecoration(
                          color: colors.accent.withValues(
                            alpha: 0.38 + 0.6 * sample,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(elapsed, style: NgType.caption.copyWith(color: colors.text2)),
      ],
    );
  }
}
