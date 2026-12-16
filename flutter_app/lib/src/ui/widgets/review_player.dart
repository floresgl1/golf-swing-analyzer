import 'pose_lines.dart';
import 'phase_editor.dart';
import 'dart:io';
import '../../analysis/reanalysis.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../../analysis/swing_history.dart';
import '../../analysis/tracking.dart';
import '../video_export.dart';

typedef ReplaySource = ({SwingSession report, String path});

int eventMs(SwingSession r, int event) =>
    r.checked ? r.sourceStartMs + (r.marks[event] * 1000 / r.fps!).round() : 0;

class ReviewPlayer extends StatefulWidget {
  const ReviewPlayer(this.clips,
      {super.key,
      this.onEdit,
      this.fullscreen = false,
      this.initialMs,
      this.initialGhost = false});
  final bool fullscreen, initialGhost;
  final int? initialMs;
  final Future<void> Function(SwingSession)? onEdit;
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
    ghost = widget.initialGhost;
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
      await seek(widget.initialMs ??
          (aligned ? eventMs(widget.clips.first.report, 0) : 0));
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

  late final setups = widget.clips.map((e) => setupOf(e.report)).toList();
  late final canAlign = players.length == 2 && setups.every((s) => s != null);
  bool centered = true, ghost = false, editing = false, controls = true;
  Offset shift = Offset.zero, baseShift = Offset.zero;
  double zoom = 1, baseZoom = 1;
  int frame(int n) {
    final r = widget.clips[n].report;
    return ((position + offset(n) - r.sourceStartMs) * r.fps! / 1000).round();
  }

  Widget film(int n, {bool overlay = false}) {
    final v = players[n], r = widget.clips[n].report;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final aspect = v.value.aspectRatio;
      final setup = setups[n];
      var width = math.min(size.width, size.height * aspect);
      var origin =
          Offset((size.width - width) / 2, (size.height - width / aspect) / 2);
      if (canAlign && centered && setup != null) {
        final scale = size.height * .64 / setup.height;
        width = (r.review!["width"] as int).toDouble() * scale;
        origin = Offset(size.width * .5, size.height * .5) - setup.hips * scale;
      }
      if (n == 1) {
        final center = size.center(Offset.zero);
        origin = center +
            (origin - center) * zoom +
            Offset(shift.dx * size.width, shift.dy * size.height);
        width *= zoom;
      }
      final pane = ClipRect(
          child: Stack(fit: StackFit.expand, children: [
        Positioned(
            left: origin.dx,
            top: origin.dy,
            width: width,
            height: width / aspect,
            child: Stack(fit: StackFit.expand, children: [
              if (!overlay) VideoPlayer(v),
              if (r.checked && r.review?['joints'] != null)
                CustomPaint(
                    painter: PoseLines(
                        r, frame(n), showPose || overlay, guide && !overlay,
                        color: n == 0 ? lime : blue)),
            ]))
      ]));
      if (n != 1) return pane;
      return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onScaleStart: (d) {
            baseShift = d.localFocalPoint -
                Offset(shift.dx * size.width, shift.dy * size.height);
            baseZoom = zoom;
          },
          onScaleUpdate: (d) {
            final delta = d.localFocalPoint - baseShift;
            setState(() {
              zoom = (baseZoom * d.scale).clamp(.6, 2.5);
              shift = Offset((delta.dx / size.width).clamp(-.7, .7),
                  (delta.dy / size.height).clamp(-.7, .7));
            });
          },
          child: pane);
    });
  }

  Widget get stage => ColoredBox(
      color: Colors.black,
      child: ghost
          ? Stack(
              fit: StackFit.expand, children: [film(0), film(1, overlay: true)])
          : Row(children: [
              for (int i = 0; i < players.length; i++) Expanded(child: film(i))
            ]));

  Widget modes() =>
      Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
        if (canAlign) ...[
          FilterChip(
              selected: centered,
              label: const Text('Align'),
              onSelected: (v) => setState(() {
                    centered = v;
                    shift = Offset.zero;
                    zoom = 1;
                  })),
          FilterChip(
              selected: ghost,
              label: const Text('Ghost'),
              onSelected: (v) => setState(() {
                    ghost = v;
                    if (v) {
                      centered = true;
                      showPose = true;
                    }
                  })),
        ],
        if (players.length == 2)
          IconButton(
              tooltip: 'Reset right video',
              onPressed: () => setState(() {
                    zoom = 1;
                    shift = Offset.zero;
                  }),
              icon: const Icon(Icons.center_focus_strong)),
        if (!widget.fullscreen)
          IconButton(
              tooltip: 'Full screen',
              onPressed: () async {
                await pause();
                if (!mounted) return;
                await Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                        builder: (ctx) => Scaffold(
                            backgroundColor: Colors.black,
                            body: SafeArea(
                                child: RotatedBox(
                                    quarterTurns:
                                        MediaQuery.orientationOf(ctx) ==
                                                Orientation.portrait
                                            ? 1
                                            : 0,
                                    child: ReviewPlayer(widget.clips,
                                        fullscreen: true,
                                        initialMs: position,
                                        initialGhost: ghost))))));
              },
              icon: const Icon(Icons.fullscreen))
      ]);

  Widget landscape(int step) => Stack(fit: StackFit.expand, children: [
        GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => controls = !controls),
            child: stage),
        if (controls) ...[
          Align(
              alignment: Alignment.topLeft,
              child: IconButton.filled(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close))),
          Align(alignment: Alignment.topRight, child: modes()),
          Align(
              alignment: Alignment.bottomCenter,
              child: ColoredBox(
                  color: Colors.black54,
                  child: Row(children: [
                    IconButton(
                        onPressed: () => seek(position - step),
                        icon: const Icon(Icons.skip_previous)),
                    IconButton(
                        onPressed: toggle,
                        icon: Icon(players.first.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow)),
                    IconButton(
                        onPressed: () => seek(position + step),
                        icon: const Icon(Icons.skip_next)),
                    Expanded(child: SizedBox(height: 48, child: timeline())),
                    if (aligned)
                      IconButton(
                          tooltip: 'Impact',
                          onPressed: () => phase(2),
                          icon: const Icon(Icons.golf_course)),
                  ])))
        ]
      ]);
  Widget timeline() => Slider(
      min: start.toDouble(),
      max: end.toDouble(),
      value: position.toDouble(),
      onChanged: (v) => setState(() => position = v.round()),
      onChangeStart: (_) => pause(),
      onChangeEnd: (v) => seek(v.round()));
  @override
  Widget build(BuildContext context) {
    if (failed && widget.fullscreen) {
      return Center(
          child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Playback unavailable · Go back')));
    }
    if (failed) {
      return const Text(
          'Replay unavailable. You can still review the measurements below.');
    }
    if (!ready) return const Center(child: LinearProgressIndicator());
    final r = widget.clips.first.report;
    final step = (1000 / (r.fps ?? 30).clamp(1, 480)).round();
    if (widget.fullscreen) return landscape(step);
    return Column(children: [
      ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .40, child: stage)),
      if (players.length == 2)
        Text(
            aligned
                ? 'Lime · earlier   /   Blue · later\nAligned at impact markers. Phase buttons follow lime.'
                : 'Synced from clip start · no shared impact marker',
            textAlign: TextAlign.center),
      if (!editing) modes(),
      if (players.length == 2)
        const Text('Drag or pinch the blue side to adjust.'),
      timeline(),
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
                onPressed: editing ? null : toggle,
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
      if (aligned && !editing)
        Wrap(alignment: WrapAlignment.center, children: [
          for (final (i, label) in phaseNames.indexed)
            TextButton(
                onPressed: eventMs(r, i) < start || eventMs(r, i) > end
                    ? null
                    : () => phase(i),
                child: Text(label))
        ]),
      if (!editing &&
          widget.clips.any((e) => e.report.review?['joints'] != null))
        Wrap(spacing: 8, children: [
          FilterChip(
              selected: showPose,
              label: const Text('Skeleton'),
              onSelected: ghost ? null : (v) => setState(() => showPose = v)),
          FilterChip(
              selected: guide,
              label: const Text('Setup lines'),
              onSelected: (v) => setState(() => guide = v))
        ]),
      if (widget.onEdit != null && r.checked && r.frames != null) ...[
        TextButton.icon(
            icon: const Icon(Icons.edit_calendar),
            label: Text(editing ? 'Cancel edits' : 'Adjust swing positions'),
            onPressed: () async {
              await pause();
              if (!editing) await phase(2);
              if (mounted) {
                setState(() => editing = !editing);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && editing) Scrollable.ensureVisible(context);
                });
              }
            }),
        if (editing)
          PhaseEditor(
              r: r,
              currentFrame: frame(0).clamp(0, r.frames!.frameCount - 1),
              jump: (f) => seek(r.sourceStartMs + (f * 1000 / r.fps!).round()),
              save: widget.onEdit!),
      ],
      if (ghost)
        const Text('Export uses side-by-side video with both skeletons.'),
      if (aligned && !editing)
        const Text('Impact is estimated unless manually marked.',
            textAlign: TextAlign.center),
      if (aligned && !editing)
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
                          ], b - a, area, () => mounted,
                              bones: showPose, lines: guide);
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
                    : (showPose
                        ? 'Share video with skeleton'
                        : 'Share video with tempo')))),
    ]);
  }
}
