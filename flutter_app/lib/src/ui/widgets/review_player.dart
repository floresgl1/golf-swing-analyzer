import 'dart:io';
import '../../analysis/reanalysis.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../../analysis/swing_history.dart';
import '../../analysis/tracking.dart';
import '../video_export.dart';

typedef ReplaySource = ({SwingSession report, String path});
const phaseNames = ['Address', 'Top', 'Impact', 'Finish'];

int eventMs(SwingSession r, int event) =>
    r.checked ? r.sourceStartMs + (r.marks[event] * 1000 / r.fps!).round() : 0;

class ReviewPlayer extends StatefulWidget {
  const ReviewPlayer(this.clips, {super.key});
  final List<ReplaySource> clips;
  @override
  State<ReviewPlayer> createState() => ReviewPlayerState();
}

class ReviewPlayerState extends State<ReviewPlayer> {
  late final players = widget.clips
      .map((e) => VideoPlayerController.file(File(e.path)))
      .toList();
  bool ready = false,
      failed = false,
      showPose = true,
      guide = true,
      exporting = false,
      busy = false;
  double speed = .5;
  int start = 0, end = 1, position = 0;
  late final aligned = widget.clips.every((e) => e.report.checked);
  int offset(int n) => aligned && players.length == 2
      ? eventMs(widget.clips[n].report, 2) -
          eventMs(widget.clips.first.report, 2)
      : 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      await Future.wait(players.map((v) => v.initialize()));
      if (!mounted) return;
      end = players.first.value.duration.inMilliseconds;
      for (final (n, v) in players.indexed) {
        final report = widget.clips[n].report;
        final duration = v.value.duration.inMilliseconds;
        final first = aligned ? report.sourceStartMs : 0;
        final last = aligned
            ? math.min(duration, first + (report.sourceDurationMs ?? duration))
            : duration;
        start = math.max(start, first - offset(n));
        end = math.min(end, last - offset(n));
        await v.setVolume(0);
        await v.setPlaybackSpeed(speed);
      }
      if (!mounted) return;
      if (end <= start) throw StateError('No overlap');
      await seek(aligned ? eventMs(widget.clips.first.report, 0) : 0);
      if (!mounted) return;
      players.first.addListener(tick);
      setState(() => ready = true);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  bool correcting = false;
  void tick() {
    if (!mounted || busy) return;
    final v = players.first.value;
    final ms = v.position.inMilliseconds.clamp(start, end);
    if (ms >= end && players.any((p) => p.value.isPlaying)) {
      pause();
    }
    if (players.length == 2 &&
        v.isPlaying &&
        !correcting &&
        !v.isBuffering &&
        ms < end) {
      final other = players.last;
      final target = ms + offset(1);
      if ((other.value.position.inMilliseconds - target).abs() > 140) {
        correcting = true;
        other
            .seekTo(Duration(milliseconds: target))
            .whenComplete(() => correcting = false);
      }
    }
    setState(() => position = ms);
  }

  Future<void> pause() async {
    await Future.wait(players.map((v) => v.pause()));
  }

  Future<void> phase(int i) async {
    if (!aligned || !ready) return;
    await seek(eventMs(widget.clips.first.report, i));
  }

  Future<void> seek(int ms) async {
    if (busy) return;
    busy = true;
    try {
      await pause();
      position = ms.clamp(start, end);
      await Future.wait([
        for (final (n, v) in players.indexed)
          v.seekTo(Duration(milliseconds: position + offset(n)))
      ]);
    } finally {
      busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> toggle() async {
    if (busy) return;
    if (players.first.value.isPlaying) {
      await pause();
      return;
    }
    await seek(position >= end - 10 ? start : position);
    if (mounted) await Future.wait(players.map((v) => v.play()));
  }

  @override
  void dispose() {
    players.first.removeListener(tick);
    for (final v in players) {
      v.dispose();
    }
    super.dispose();
  }

  Widget film(int n) {
    final v = players[n], r = widget.clips[n].report;
    return Expanded(
        child: Center(
            child: AspectRatio(
                aspectRatio: v.value.aspectRatio,
                child: Stack(fit: StackFit.expand, children: [
                  VideoPlayer(v),
                  if (r.checked && r.review?['joints'] != null)
                    CustomPaint(
                        painter: PoseLines(
                            r,
                            ((position + offset(n) - r.sourceStartMs) *
                                    r.fps! /
                                    1000)
                                .round(),
                            showPose,
                            guide)),
                ]))));
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return const Text(
          'Replay unavailable. You can still review the measurements below.');
    }
    if (!ready) return const Center(child: LinearProgressIndicator());
    final r = widget.clips.first.report;
    final step = (1000 / (r.fps ?? 30).clamp(1, 480)).round();
    return Column(children: [
      ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ColoredBox(
              color: Colors.black,
              child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * .40,
                  child: Row(children: [
                    for (int i = 0; i < players.length; i++) film(i)
                  ])))),
      if (players.length > 1)
        Text(aligned
            ? 'Synced at estimated impact · phase buttons follow left video'
            : 'Synced from clip start · no shared impact marker'),
      Slider(
          min: start.toDouble(),
          max: end.toDouble(),
          value: position.toDouble(),
          onChanged: (v) => setState(() => position = v.round()),
          onChangeStart: (_) => pause(),
          onChangeEnd: (v) => seek(v.round())),
      Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.center,
          children: [
            IconButton(
                tooltip: 'Previous frame',
                onPressed: () => seek(position - step),
                icon: const Icon(Icons.skip_previous)),
            IconButton.filled(
                tooltip: 'Play or pause',
                onPressed: toggle,
                icon: Icon(players.first.value.isPlaying
                    ? Icons.pause
                    : Icons.play_arrow)),
            IconButton(
                tooltip: 'Next frame',
                onPressed: () => seek(position + step),
                icon: const Icon(Icons.skip_next)),
            DropdownButton<double>(
                value: speed,
                items: [
                  for (final x in [.25, .5, 1.0])
                    DropdownMenuItem(value: x, child: Text('$x×'))
                ],
                onChanged: (v) {
                  if (v == null) return;
                  for (final p in players) {
                    p.setPlaybackSpeed(v);
                  }
                  setState(() => speed = v);
                }),
            Text('  ${(position / 1000).toStringAsFixed(2)} s')
          ]),
      if (aligned)
        Wrap(alignment: WrapAlignment.center, children: [
          for (final (i, label) in phaseNames.indexed)
            TextButton(
                onPressed: eventMs(r, i) < start || eventMs(r, i) > end
                    ? null
                    : () => phase(i),
                child: Text(label))
        ]),
      if (widget.clips.any((e) => e.report.review?['joints'] != null))
        Wrap(spacing: 8, children: [
          FilterChip(
              selected: showPose,
              label: const Text('Skeleton'),
              onSelected: (v) => setState(() => showPose = v)),
          FilterChip(
              selected: guide,
              label: const Text('Setup lines'),
              onSelected: (v) => setState(() => guide = v))
        ]),
      if (aligned)
        Builder(
            builder: (ctx) => TextButton.icon(
                onPressed: exporting
                    ? null
                    : () async {
                        final box = ctx.findRenderObject() as RenderBox;
                        final area = box.localToGlobal(Offset.zero) & box.size;
                        setState(() => exporting = true);
                        try {
                          await pause();
                          final a = math.max(
                              start,
                              [
                                    for (final (i, e) in widget.clips.indexed)
                                      eventMs(e.report, 0) - offset(i)
                                  ].reduce(math.min) -
                                  350);
                          final b = math.min(
                              end,
                              [
                                    for (final (i, e) in widget.clips.indexed)
                                      eventMs(e.report, 3) - offset(i)
                                  ].reduce(math.max) +
                                  350);
                          await exportReview([
                            for (final (i, e) in widget.clips.indexed)
                              (
                                path: e.path,
                                report: e.report,
                                start: a + offset(i)
                              )
                          ], b - a, area, () => mounted);
                        } catch (_) {
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                                const SnackBar(
                                    content: Text(
                                        'Could not prepare the video. Try again.')));
                          }
                        } finally {
                          if (mounted) setState(() => exporting = false);
                        }
                      },
                icon: const Icon(Icons.ios_share),
                label: Text(exporting
                    ? 'Preparing video…'
                    : 'Share silent video with tempo'))),
    ]);
  }
}

class PoseLines extends CustomPainter {
  PoseLines(this.r, this.frame, this.bones, this.lines);
  final SwingSession r;
  final int frame;
  final bool bones, lines;
  @override
  void paint(Canvas canvas, Size size) {
    final m = r.review!, data = m['joints'] as List;
    final w = m['width'] as int, h = m['height'] as int;
    if (((w / h) / (size.width / size.height) - 1).abs() > .05) return;
    Offset? point(int t, int j) {
      if (t < 0 || t >= data.length || data[t] == null) return null;
      final xy = data[t] as List;
      final x = xy[2 * j] as num, y = xy[2 * j + 1] as num;
      if (x < 0 || y < 0 || x > w || y > h) return null;
      return Offset(x * size.width / w, y * size.height / h);
    }

    final paint = Paint()
      ..color = const Color(0xffdcff78)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    if (lines) {
      final nose = point(r.marks.first, 12),
          hip = point(r.marks.first, 2),
          other = point(r.marks.first, 3);
      final ref = Paint()
        ..color = Colors.white70
        ..strokeWidth = 1.5;
      if (nose != null) {
        canvas.drawLine(Offset(nose.dx, 0), Offset(nose.dx, size.height), ref);
      }
      if (hip != null && other != null) {
        final y = (hip.dy + other.dy) / 2;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), ref);
      }
    }
    if (!bones) return;
    for (final edge in const [
      (0, 1),
      (0, 2),
      (1, 3),
      (2, 3),
      (0, 4),
      (1, 5),
      (4, 6),
      (5, 7),
      (2, 8),
      (3, 9),
      (8, 10),
      (9, 11),
      (0, 12),
      (1, 12)
    ]) {
      final a = point(frame, edge.$1), b = point(frame, edge.$2);
      if (a != null && b != null) {
        canvas.drawLine(a, b, paint);
        canvas.drawCircle(b, 3, paint);
      }
    }
  }

  @override
  bool shouldRepaint(PoseLines old) =>
      frame != old.frame ||
      bones != old.bones ||
      lines != old.lines ||
      r != old.r;
}
