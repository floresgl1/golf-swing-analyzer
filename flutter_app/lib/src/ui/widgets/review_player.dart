import 'dart:async';
import 'comparison.dart';
export 'comparison.dart' show eventMs;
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

class ReviewPlayer extends StatefulWidget {
  const ReviewPlayer(this.clips,
      {super.key,
      this.onEdit,
      this.fullscreen = false,
      this.initialMs,
      this.initialGhost = false,
      this.best = false,
      this.settings,
      this.onClose});
  final ValueChanged<ReviewPlayerState>? onClose;
  final bool fullscreen, initialGhost, best;
  final ({
    bool dual,
    bool sync,
    bool centered,
    bool rings,
    double opacity,
    Offset shift,
    double zoom,
    double speed,
    bool guide,
    bool bones
  })? settings;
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
  late final map =
      PhaseMap(widget.clips.first.report, widget.clips.last.report);
  late final canSync = players.length == 2 && aligned && map.valid;
  bool sync = false, dual = false, rings = true;
  double opacity = .55;
  Timer? hide;
  void scheduleHide() {
    hide?.cancel();
    if (widget.fullscreen && controls) {
      hide = Timer(const Duration(seconds: 2), () {
        if (mounted && players.first.value.isPlaying) {
          setState(() => controls = false);
        }
      });
    }
  }

  int targetAt(int n, int ms) => sync && n == 1 ? map.at(ms) : ms + offset(n);
  void bounds() {
    start = 0;
    end = players.first.value.duration.inMilliseconds;
    for (final (n, v) in players.indexed) {
      final r = widget.clips[n].report;
      final first = aligned ? r.sourceStartMs : 0;
      final duration = v.value.duration.inMilliseconds;
      final last = aligned
          ? math.min(duration, first + (r.sourceDurationMs ?? duration))
          : duration;
      if (sync && n == 1) {
        final inverse = PhaseMap(r, widget.clips.first.report);
        start = math.max(start, inverse.at(first));
        end = math.min(end, inverse.at(last));
      } else {
        start = math.max(start, first - offset(n));
        end = math.min(end, last - offset(n));
      }
    }
  }

  double get otherSpeed =>
      (speed * (sync ? map.rate(position) : 1)).clamp(.1, 4);
  @override
  void initState() {
    super.initState();
    ghost = widget.initialGhost && canAlign;
    final opts = widget.settings;
    sync = opts?.sync ?? canSync;
    if (opts != null) {
      dual = opts.dual;
      centered = opts.centered;
      rings = opts.rings;
      opacity = opts.opacity;
      shift = opts.shift;
      zoom = opts.zoom;
      speed = opts.speed;
      guide = opts.guide;
      showPose = opts.bones;
    }
    load();
  }

  Future<void> load() async {
    try {
      await Future.wait(players.map((v) => v.initialize()));
      if (!mounted) return;
      bounds();
      for (final v in players) {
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
    } else if (ms >= end && !controls) {
      controls = true;
    }
    if (players.length == 2 &&
        v.isPlaying &&
        !correcting &&
        !v.isBuffering &&
        ms < end) {
      final other = players.last;
      final target = targetAt(1, ms);
      final rate = (speed * (sync ? map.rate(ms) : 1)).clamp(.1, 4.0);
      if (other.value.playbackSpeed != rate) other.setPlaybackSpeed(rate);
      if ((other.value.position.inMilliseconds - target).abs() > 65) {
        correcting = true;
        other
            .seekTo(Duration(milliseconds: target))
            .whenComplete(() => correcting = false);
      }
    }
    setState(() => position = ms);
  }

  Future<void> pause() async {
    hide?.cancel();
    if (mounted && !controls) setState(() => controls = true);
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
          v.seekTo(Duration(milliseconds: targetAt(n, position)))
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
    if (!mounted) return;
    if (players.length == 2) await players.last.setPlaybackSpeed(otherSpeed);
    if (!mounted) return;
    await Future.wait(players.map((v) => v.play()));
    if (mounted) scheduleHide();
  }

  @override
  void dispose() {
    hide?.cancel();
    players.first.removeListener(tick);
    for (final v in players) {
      v.dispose();
    }
    super.dispose();
  }

  late final bodies = Body.pair(reports);
  late final canAlign = players.length == 2 && bodies.length == 2;
  late final fit = Framing(bodies);
  late final reports = widget.clips.map((c) => c.report).toList();
  bool get confident =>
      canAlign &&
      sync &&
      centered &&
      shift == Offset.zero &&
      zoom == 1 &&
      compatible(reports.first, reports.last) &&
      reports.first.view != 'Unknown' &&
      reports.first.view == reports.last.view &&
      reports.every((r) => (r.review?['coverage'] as num? ?? 0) >= .85);
  bool centered = true, ghost = false, editing = false, controls = true;
  Offset shift = Offset.zero, baseShift = Offset.zero;
  double zoom = 1, baseZoom = 1;
  int frame(int n) {
    final r = widget.clips[n].report;
    return ((targetAt(n, position) - r.sourceStartMs) * r.fps! / 1000).round();
  }

  Widget film(int n, {bool overlay = false}) {
    final v = players[n], r = widget.clips[n].report;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final aspect = v.value.aspectRatio;

      var width = math.min(size.width, size.height * aspect);
      var origin =
          Offset((size.width - width) / 2, (size.height - width / aspect) / 2);
      if (canAlign && centered) {
        final box = fit.rect(n, size);
        origin = box.topLeft;
        width = box.width;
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
              if (overlay && dual)
                Opacity(opacity: opacity, child: VideoPlayer(v)),
              if (r.checked && r.review?['joints'] != null)
                CustomPaint(
                    painter: PoseLines(
                        r, frame(n), showPose || overlay, guide && !overlay,
                        color: n == 0
                            ? lime
                            : blue.withValues(alpha: overlay ? opacity : 1))),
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

  Future<void> explain(JointOffset gap) async {
    await pause();
    if (!mounted) return;
    await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (ctx) => SafeArea(
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(children: [
                        const Icon(Icons.radio_button_unchecked,
                            color: Colors.amber),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text('${gap.name} position',
                                style: Theme.of(ctx).textTheme.titleLarge))
                      ]),
                      const SizedBox(height: 12),
                      Text(gap.explanation),
                      const SizedBox(height: 12),
                      Text(widget.best
                          ? 'Lime is your best swing. Blue is the selected swing.'
                          : 'Lime is the earlier swing. Blue is the later swing.'),
                      Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Back to replay')))
                    ]))));
  }

  Widget get stage => LayoutBuilder(builder: (context, box) {
        final marks = ghost && confident && rings
            ? Differences(reports, [frame(0), frame(1)], fit)
            : null;
        return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (tap) {
              if (marks != null) {
                final gaps = marks.offsets(box.biggest);
                double distance(JointOffset g) =>
                    (g.center - tap.localPosition).distance;
                gaps.sort((a, b) => distance(a).compareTo(distance(b)));
                if (gaps.isNotEmpty && distance(gaps.first) <= 24) {
                  explain(gaps.first);
                  return;
                }
              }
              if (widget.fullscreen) {
                setState(() => controls = !controls);
                scheduleHide();
              }
            },
            child: ColoredBox(
                color: ghost ? const Color(0xff0a1b17) : Colors.black,
                child: ghost
                    ? Stack(fit: StackFit.expand, children: [
                        film(0),
                        film(1, overlay: true),
                        if (marks != null)
                          IgnorePointer(child: CustomPaint(painter: marks))
                      ])
                    : Row(children: [
                        for (int i = 0; i < players.length; i++)
                          Expanded(child: film(i))
                      ])));
      });

  Widget modes() =>
      Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
        if (canAlign) ...[
          FilterChip(
              selected: centered,
              label: const Text('Align'),
              onSelected: (v) => setState(() {
                    centered = v;
                    if (!v) ghost = false;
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
                                        fullscreen: true, onClose: (state) {
                                      if (!mounted) return;
                                      setState(() {
                                        shift = state.shift;
                                        zoom = state.zoom;
                                        ghost = state.ghost;
                                        centered = state.centered;
                                        showPose = state.showPose;
                                      });
                                      seek(state.position);
                                    },
                                        initialMs: position,
                                        initialGhost: ghost,
                                        best: widget.best,
                                        settings: (
                                          dual: dual,
                                          sync: sync,
                                          centered: centered,
                                          rings: rings,
                                          opacity: opacity,
                                          shift: shift,
                                          zoom: zoom,
                                          speed: speed,
                                          guide: guide,
                                          bones: showPose
                                        )))))));
              },
              icon: const Icon(Icons.fullscreen))
      ]);

  Widget landscape(int step) => Stack(fit: StackFit.expand, children: [
        stage,
        if (controls) ...[
          Align(
              alignment: Alignment.topLeft,
              child: IconButton.filled(
                  tooltip: 'Close',
                  onPressed: () {
                    widget.onClose?.call(this);
                    Navigator.pop(context);
                  },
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
              height: MediaQuery.sizeOf(context).height * .40,
              child: ghost
                  ? Center(child: AspectRatio(aspectRatio: 1, child: stage))
                  : stage)),
      if (players.length == 2)
        Text(
            aligned
                ? (widget.best
                    ? 'Lime · best swing   /   Blue · selected'
                    : 'Lime · earlier   /   Blue · later')
                : 'Synced from clip start · no shared impact marker',
            textAlign: TextAlign.center),
      if (!editing) modes(),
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
      if (ghost && confident && rings)
        const Text('Tap an amber ring to see what changed.'),
      if (!editing &&
          (players.length == 2 ||
              widget.clips.any((c) => c.report.review?['joints'] != null)))
        ExpansionTile(
            title: const Text('Replay settings'),
            leading: const Icon(Icons.tune),
            childrenPadding: const EdgeInsets.only(bottom: 10),
            children: [
              if (players.length == 2)
                const Text('Drag or pinch blue to adjust.'),
              if (canSync)
                FilterChip(
                    label: Text(sync ? 'Phase sync' : 'Impact only'),
                    selected: sync,
                    onSelected: (v) async {
                      if (busy) return;
                      await pause();
                      if (!mounted) return;
                      setState(() {
                        sync = v;
                        bounds();
                      });
                      await seek(position);
                    }),
              if (canSync)
                Text(
                    sync
                        ? 'Both swings follow the lime phase markers.'
                        : 'Original timing, aligned at impact.',
                    textAlign: TextAlign.center),
              if (ghost) ...[
                Row(children: [
                  const Text('Blue opacity'),
                  Expanded(
                      child: Slider(
                          min: .1,
                          max: 1,
                          value: opacity,
                          onChanged: (x) => setState(() => opacity = x)))
                ]),
                Wrap(spacing: 8, children: [
                  FilterChip(
                      label: const Text('Both videos'),
                      selected: dual,
                      onSelected: (v) => setState(() => dual = v)),
                  if (confident)
                    FilterChip(
                        label: const Text('Differences'),
                        selected: rings,
                        onSelected: (v) => setState(() => rings = v)),
                ]),
              ],
              if (!editing &&
                  widget.clips.any((e) => e.report.review?['joints'] != null))
                Wrap(spacing: 8, children: [
                  FilterChip(
                      selected: showPose,
                      label: const Text('Skeleton'),
                      onSelected:
                          ghost ? null : (v) => setState(() => showPose = v)),
                  FilterChip(
                      selected: guide,
                      label: const Text('Setup lines'),
                      onSelected: (v) => setState(() => guide = v))
                ]),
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
      if (aligned && !editing)
        const Text('Impact is estimated unless manually marked.',
            textAlign: TextAlign.center),
      if (ghost && dual)
        const Text('The shared video will include both recordings.',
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
                              sync
                                  ? map.a.first - 350
                                  : [
                                        for (final (i, e)
                                            in widget.clips.indexed)
                                          eventMs(e.report, 0) - offset(i)
                                      ].reduce(math.min) -
                                      350);
                          final b = math.min(
                              end,
                              sync
                                  ? map.a.last + 350
                                  : [
                                        for (final (i, e)
                                            in widget.clips.indexed)
                                          eventMs(e.report, 3) - offset(i)
                                      ].reduce(math.max) +
                                      350);
                          await exportReview([
                            for (final (i, e) in widget.clips.indexed)
                              (
                                path: e.path,
                                report: e.report,
                                start: targetAt(i, a)
                              )
                          ], b - a, area, () => mounted,
                              bones: showPose,
                              lines: guide,
                              phase: sync ? map : null,
                              ghost: ghost
                                  ? GhostExport(fit, shift, zoom, opacity, dual,
                                      confident && rings)
                                  : null);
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
                    : ghost
                        ? 'Share ghost video'
                        : (showPose
                            ? 'Share video with skeleton'
                            : 'Share video with tempo')))),
    ]);
  }
}
