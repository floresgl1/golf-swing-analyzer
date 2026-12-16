import '../services/retry_notes.dart';
import 'dart:io';
import '../analysis/reanalysis.dart';
import '../services/swing_analyzer.dart';
import '../analysis/tracking.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../analysis/swing_history.dart';
import '../models/drill.dart';
import 'analyzing_screen.dart';
import 'theme/app_theme.dart';

typedef SavedSwing = ({
  String id,
  String name,
  DateTime recorded,
  SwingSession? previous
});

/// Quick preview of the recorded clip before committing to analysis.
///
/// Shows the video so the golfer can confirm the framing was right before
/// waiting 10–15 seconds for the pipeline. If it's a bad take they tap
/// "Record again" and skip the wait entirely.
///
/// A one-to-twelve-second selection narrows the phase search. Imports are
/// transcoded to a fresh temporary file before the clip store takes ownership.
class SwingPreviewScreen extends StatefulWidget {
  final String initialView;
  final SavedSwing? saved;
  final ValueChanged<String?> record;
  const SwingPreviewScreen({
    super.key,
    required this.videoPath,
    this.imported = false,
    this.saved,
    required this.initialView,
    required this.record,
    required this.drills,
    required this.handedness,
    required this.participantId,
    required this.captureSessionId,
    this.targeting,
    this.swingKind = SwingKind.natural,
    this.calibrationFault,
  });

  final String videoPath;
  final bool imported;
  final List<Drill> drills;
  final Handedness handedness;
  final String participantId;
  final String captureSessionId;
  final String? targeting;
  final SwingKind swingKind;
  final String? calibrationFault;

  @override
  State<SwingPreviewScreen> createState() => _SwingPreviewScreenState();
}

class _SwingPreviewScreenState extends State<SwingPreviewScreen> {
  late final VideoPlayerController _controller;
  late String view = widget.initialView;
  late String club = widget.saved?.previous?.club ?? 'Club';
  late Handedness hand = widget.handedness;
  String progress = 'Preparing clip…';
  bool _initialized = false;
  bool _error = false;
  bool _working = false;
  RangeValues? _window;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.videoPath));
    _controller.initialize().then((_) {
      if (!mounted) return;
      final ms = _controller.value.duration.inMilliseconds.toDouble();
      if (ms > 1000) {
        final prior = widget.saved?.previous;
        final start =
            (prior?.sourceStartMs ?? 0).clamp(0, ms - 1000).toDouble();
        _window = RangeValues(
            start,
            (start + (prior?.sourceDurationMs ?? 12000))
                .clamp(start + 1000, ms)
                .toDouble());
        if (start > 0) {
          _controller.seekTo(Duration(milliseconds: start.round()));
        }
      }
      _controller.setLooping(true);
      _controller.play();
      setState(() => _initialized = true);
    }).catchError((_) {
      if (!mounted) return;
      setState(() => _error = true);
    });
    _controller.addListener(_onPlayback);
  }

  bool _loopSeeking = false;
  void _onPlayback() {
    if (!mounted) return;
    final w = _window;
    if (w != null &&
        !_loopSeeking &&
        _controller.value.isPlaying &&
        (_controller.value.position.inMilliseconds >= w.end ||
            _controller.value.position.inMilliseconds < w.start - 100)) {
      _loopSeeking = true;
      _controller
          .seekTo(Duration(milliseconds: w.start.round()))
          .whenComplete(() => _loopSeeking = false);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onPlayback);
    _controller.dispose();
    super.dispose();
  }

  void _togglePlayPause() {
    if (_controller.value.isPlaying) {
      _controller.pause();
    } else {
      final w = _window;
      if (w != null) {
        _controller.seekTo(Duration(milliseconds: w.start.round()));
      }
      _controller.play();
    }
  }

  Future<void> _runSaved(SavedSwing saved) async {
    final prior = saved.previous;
    final analyzer = SwingAnalyzer(
        drills: widget.drills,
        handedness: hand,
        participantId: prior?.participantId ?? widget.participantId,
        captureSessionId: prior?.captureSessionId);
    final start = _window?.start.round() ?? 0;
    final length =
        (_window?.end.round() ?? _controller.value.duration.inMilliseconds) -
            start;
    void problem(String text) {
      if (!mounted) return;
      setState(() => _working = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$text Your saved swing is unchanged.')));
    }

    try {
      await _controller.pause();
      final result = await analyzer.analyze(widget.videoPath,
          startMs: start,
          durationMs: length,
          clipName: saved.name,
          view: view,
          club: club,
          targeting: prior?.targeting,
          swingKind: prior?.swingKind ?? SwingKind.natural,
          calibrationFault: prior?.calibrationFault,
          onProgress: (stage, fraction) {
        if (mounted) {
          setState(() => progress = switch (stage) {
                AnalysisStage.extractingFrames => 'Reading saved video…',
                AnalysisStage.detectingPose =>
                  'Tracking · ${(fraction * 100).round()}%',
                AnalysisStage.computingReport => 'Building report…'
              });
        }
      });
      if (!mounted) return;
      final revision = asRevision(result.session,
          id: saved.id,
          recorded: saved.recorded,
          startMs: start,
          durationMs: length);
      await revisionStore(await getApplicationDocumentsDirectory())
          .append(revision);
      try {
        await (await RetryNotes.local()).set(saved.name, null);
      } catch (_) {}
      if (mounted) Navigator.pop(context, revision);
    } on SwingAnalysisException catch (e) {
      problem(
          'Try adjusting the selection. ${e.reason ?? "Tracking was unclear"}.');
    } catch (_) {
      problem('Could not complete reanalysis. Check storage and try again.');
    } finally {
      await analyzer.dispose();
    }
  }

  Future<void> _analyze() async {
    if (_working) return;
    setState(() => _working = true);
    final saved = widget.saved;
    if (saved != null) {
      await _runSaved(saved);
      return;
    }
    String path = widget.videoPath;
    final w = _window;
    if (widget.imported ||
        (w != null &&
            (w.start > 0 ||
                w.end < _controller.value.duration.inMilliseconds))) {
      try {
        await _controller.pause();
        final dir = await getTemporaryDirectory();
        final output = File(
            '${dir.path}/swing-${DateTime.now().microsecondsSinceEpoch}.mp4');
        final job = await FFmpegKit.executeWithArguments([
          '-ss',
          '${(w?.start ?? 0) / 1000}',
          '-i',
          path,
          '-t',
          '${w == null ? 12 : (w.end - w.start) / 1000}',
          '-map',
          '0:v:0',
          '-an',
          '-vf',
          'scale=trunc(iw/2)*2:trunc(ih/2)*2',
          '-c:v',
          'mpeg4',
          '-q:v',
          '3',
          '-pix_fmt',
          'yuv420p',
          output.path
        ]);
        if (!ReturnCode.isSuccess(await job.getReturnCode())) {
          throw StateError('trim');
        }
        path = output.path;
      } catch (_) {
        if (mounted) {
          setState(() => _working = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content:
                  Text('Could not prepare this clip. Try a shorter video.')));
        }
        return;
      }
    }
    if (!mounted) return;
    // Pause playback and dispose before navigating — the analyzer will read
    // the same file.
    _controller.pause();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => AnalyzingScreen(
          videoPath: path,
          view: view,
          club: club,
          record: widget.record,
          drills: widget.drills,
          handedness: widget.handedness,
          targeting: widget.targeting,
          participantId: widget.participantId,
          captureSessionId: widget.captureSessionId,
          swingKind: widget.swingKind,
          calibrationFault: widget.calibrationFault,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sc = SwingColors.of(context);

    return PopScope(
        canPop: !_working || widget.saved == null,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Video preview — fills the screen.
              if (_initialized)
                GestureDetector(
                  onTap: _working ? null : _togglePlayPause,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: _controller.value.aspectRatio,
                      child: VideoPlayer(_controller),
                    ),
                  ),
                )
              else if (_error)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline,
                          size: 48, color: Theme.of(context).colorScheme.error),
                      Gap.md,
                      Text(
                        'Couldn\'t load the preview.',
                        style: TextStyle(color: sc.onScrim),
                      ),
                    ],
                  ),
                )
              else
                const Center(child: CircularProgressIndicator()),

              // Playback state overlay — shows a play icon when paused.
              if (_initialized && !_controller.value.isPlaying)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: sc.scrim.withValues(alpha: 0.7),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 36,
                        color: sc.onScrim,
                      ),
                    ),
                  ),
                ),

              // Top bar — "Record again" button.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      children: [
                        TextButton.icon(
                          onPressed: _working
                              ? null
                              : () => Navigator.of(context).pop(),
                          icon: Icon(Icons.arrow_back,
                              color: sc.onScrim, size: 20),
                          label: Text(
                            'Back',
                            style: TextStyle(color: sc.onScrim),
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: sc.scrim,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            widget.saved == null
                                ? 'Check your clip'
                                : 'Reanalyze · Original kept',
                            style: TextStyle(
                              color: sc.onScrim.withValues(alpha: 0.8),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Bottom — "Analyze" button, always visible.
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, sc.scrim],
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                            color: sc.scrim,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Wrap(spacing: 14, children: [
                              if (widget.saved != null)
                                DropdownButton<Handedness>(
                                    value: hand,
                                    items: [
                                      for (final h in Handedness.values)
                                        DropdownMenuItem(
                                            value: h,
                                            child: Text(h == Handedness.right
                                                ? 'Right'
                                                : 'Left'))
                                    ],
                                    onChanged: _working
                                        ? null
                                        : (h) => setState(() => hand = h!)),
                              for (final values in [views, clubs])
                                DropdownButton<String>(
                                    value: values == views ? view : club,
                                    items: [
                                      for (final v in values)
                                        DropdownMenuItem(
                                            value: v,
                                            child: Text(v == 'Unknown'
                                                ? 'Camera angle'
                                                : v))
                                    ],
                                    onChanged: _working
                                        ? null
                                        : (v) => setState(() {
                                              if (values == views) {
                                                view = v!;
                                              } else {
                                                club = v!;
                                              }
                                            }))
                            ])),
                        if (widget.saved != null &&
                            _initialized &&
                            _controller.value.duration.inSeconds >= 12)
                          Container(
                              color: sc.scrim,
                              padding: const EdgeInsets.all(6),
                              child: const Text(
                                  'Drag the right handle to reach later footage. Include setup through finish.')),
                        if (_window case final w?) ...[
                          Text(
                              'Select one swing · ${(w.start / 1000).toStringAsFixed(1)}–${(w.end / 1000).toStringAsFixed(1)} s',
                              style: TextStyle(color: sc.onScrim)),
                          RangeSlider(
                              values: w,
                              max: _controller.value.duration.inMilliseconds
                                  .toDouble(),
                              onChanged: _working
                                  ? null
                                  : (v) {
                                      final duration = _controller
                                          .value.duration.inMilliseconds
                                          .toDouble();
                                      final startMoved = v.start != w.start;
                                      final start = startMoved
                                          ? v.start
                                              .clamp(0.0, duration - 1000)
                                              .toDouble()
                                          : (v.end - 12000)
                                              .clamp(w.start, duration)
                                              .toDouble();
                                      final end = (startMoved ? w.end : v.end)
                                          .clamp(start + 1000, start + 12000)
                                          .toDouble()
                                          .clamp(0.0, duration)
                                          .toDouble();
                                      setState(() =>
                                          _window = RangeValues(start, end));
                                      _controller.pause();
                                      _controller.seekTo(Duration(
                                          milliseconds:
                                              (startMoved ? start : end - 1)
                                                  .round()));
                                    })
                        ],
                        // Progress bar.
                        if (_initialized)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: _MiniProgress(controller: _controller),
                          ),
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: FilledButton.icon(
                            onPressed: !_working &&
                                    (_initialized ||
                                        (_error &&
                                            !widget.imported &&
                                            widget.saved == null))
                                ? _analyze
                                : null,
                            icon: const Icon(Icons.analytics_outlined),
                            label: Text(_working
                                ? progress
                                : widget.saved != null
                                    ? 'Reanalyze swing'
                                    : 'Analyze this swing'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ));
  }
}

/// Thin progress bar showing how far through the video the playback is.
class _MiniProgress extends StatelessWidget {
  const _MiniProgress({required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final sc = SwingColors.of(context);
    final duration = controller.value.duration;
    final position = controller.value.position;
    final fraction = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: fraction,
        minHeight: 3,
        color: sc.focus,
        backgroundColor: sc.onScrim.withValues(alpha: 0.2),
      ),
    );
  }
}
