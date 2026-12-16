import 'dart:convert';
import 'package:path_provider/path_provider.dart';
import '../analysis/swing_history.dart';
import '../services/framing.dart';
import 'best_swing.dart';
import 'practice.dart';
import 'tempo_display.dart';
import '../services/clip_store.dart';
import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../analysis/tracking.dart';
import '../services/range_session.dart';
import '../services/swing_analyzer.dart';

class RangeScreen extends StatefulWidget {
  final List<CameraDescription> cameras;
  final double initialZoom;
  final void Function(double, double)? onZoom;
  final CameraController camera;
  final SwingAnalyzer analyzer;
  final String initialView;
  final String? focus;
  const RangeScreen(
      {super.key,
      this.cameras = const [],
      this.initialZoom = 1,
      this.onZoom,
      required this.camera,
      required this.analyzer,
      required this.initialView,
      this.focus});
  @override
  State<RangeScreen> createState() => _RangeState();
}

class _RangeState extends State<RangeScreen> with WidgetsBindingObserver {
  late String view = widget.initialView;
  String club = 'Club', status = 'Set up your phone', last = '';
  int saved = 0, review = 0;
  bool running = false, voice = true, recording = false;
  final reports = <SwingSession>[];
  int? count;
  FramingHint? hint;
  double volume = 1, maxZoom = 1;
  late double zoom = widget.initialZoom;
  int interval = 1;
  bool configuring = false;
  final speaker = FlutterTts();
  Completer<void>? stop;
  CameraController get camera => widget.camera;
  bool get active => mounted && stop != null && !stop!.isCompleted;
  void show(String s) {
    if (mounted) setState(() => status = s);
  }

  Future<void> delay(Duration d) =>
      Future.any([Future<void>.delayed(d), stop!.future]);
  void finish() {
    if (!active) return;
    stop!.complete();
    show('Stopping range session…');
    speaker.stop().catchError((_) => 0);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.cameras.isNotEmpty) unawaited(restore());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) finish();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (active) stop!.complete();
    speaker.stop().catchError((_) => 0);
    widget.analyzer.dispose();
    super.dispose();
  }

  Future<void> cue(String message, {bool wait = false}) async {
    if (!active || !voice) return;
    try {
      await speaker.awaitSpeakCompletion(wait);
      if (active) {
        await Future.any([
          speaker.speak(message).timeout(const Duration(seconds: 10)),
          stop!.future
        ]);
      }
    } catch (_) {
      if (mounted) setState(() => voice = false);
      await SystemSound.play(SystemSoundType.click);
    }
  }

  Future<bool> waitForAddress() async {
    final detector = PoseDetector(
        options: PoseDetectorOptions(mode: PoseDetectionMode.stream));
    final ready = Completer<bool>(),
        coach = FrameCoach(),
        watch = Stopwatch()..start();
    bool checking = false, ended = false;
    int lastFrame = -250;
    Future<void>? pending;
    Future<void> inspect(CameraImage image) async {
      checking = true;
      try {
        if (image.format.group != ImageFormatGroup.bgra8888 ||
            image.planes.length != 1) {
          throw const FormatException();
        }
        final plane = image.planes.single;
        final poses = await detector.processImage(InputImage.fromBytes(
            bytes: plane.bytes,
            metadata: InputImageMetadata(
                size: Size(image.width.toDouble(), image.height.toDouble()),
                rotation: InputImageRotation.rotation0deg,
                format: InputImageFormat.bgra8888,
                bytesPerRow: plane.bytesPerRow)));
        if (!mounted || !active || ended || ready.isCompleted) return;
        final check = checkPosition(
            poses,
            Size(image.width.toDouble(), image.height.toDouble()),
            MediaQuery.sizeOf(context),
            mirrored:
                camera.description.lensDirection == CameraLensDirection.front);
        final prompt = coach.update(check, watch.elapsedMilliseconds);
        if (hint != check.hint || count != coach.count) {
          setState(() {
            hint = check.hint;
            count = coach.count;
            status = check.hint.label;
          });
        }
        if (prompt != null) unawaited(cue(prompt));
        if (coach.done) ready.complete(true);
      } catch (_) {
        if (!ended && !ready.isCompleted) ready.complete(false);
      } finally {
        checking = false;
      }
    }

    final timeout = Timer(const Duration(seconds: 90), () {
      if (!ready.isCompleted) ready.complete(false);
    });
    try {
      show('Step into frame');
      await camera.startImageStream((image) {
        if (!active ||
            ended ||
            checking ||
            ready.isCompleted ||
            watch.elapsedMilliseconds - lastFrame < 180) {
          return;
        }
        lastFrame = watch.elapsedMilliseconds;
        pending = inspect(image);
      });
      return await Future.any([
        ready.future,
        stop!.future.then((_) => false),
      ]);
    } finally {
      timeout.cancel();
      ended = true;
      if (mounted) {
        setState(() {
          hint = null;
          count = null;
        });
      }
      try {
        if (camera.value.isStreamingImages) await camera.stopImageStream();
        await pending;
      } finally {
        await detector.close();
      }
    }
  }

  Future<void> run() async {
    if (running || configuring) return;
    stop = Completer<void>();
    setState(() {
      running = true;
      reports.clear();
      saved = review = 0;
      last = '';
    });
    String result = 'Session ended';
    int failures = 0;
    try {
      await WakelockPlus.enable();
      if (voice) {
        try {
          await speaker.setVolume(volume);
          await speaker.setLanguage('en-US');
          await speaker.setIosAudioCategory(
              IosTextToSpeechAudioCategory.playback,
              [IosTextToSpeechAudioCategoryOptions.mixWithOthers]);
        } catch (_) {
          voice = false;
        }
      }
      await cue('Take your stance. Wait for the swing cue.', wait: true);
      while (active) {
        final found = await waitForAddress();
        if (!active) break;
        if (!found) {
          result =
              'No steady stance detected. Check your framing and try again.';
          break;
        }
        await camera.startVideoRecording();
        recording = true;
        if (active) {
          show('Recording · hold your stance');
          await delay(const Duration(seconds: 1));
        }
        if (active) {
          show('Swing now');
          HapticFeedback.heavyImpact();
          await cue('Swing');
          await delay(const Duration(seconds: 4));
        }
        final raw = File((await camera.stopVideoRecording()).path);
        recording = false;
        if (!active) {
          // Keep the partial recording accessible for manual review.
          await (await ClipStore.forApp()).retain(raw.path);
          review++;
          break;
        }
        show('Analyzing · wait for the next cue');
        final rep =
            await saveRangeRep(raw, widget.analyzer, view, club, widget.focus);
        if (!mounted) break;
        if (rep.ok) {
          saved++;
          reports.add(rep.report!);
          failures = 0;
        } else {
          review++;
          failures++;
        }
        last = rep.message;
        show('Rep ${saved + review} saved');
        if (!rep.ok || (interval > 0 && saved % interval == 0)) {
          await cue(last, wait: true);
        }
        if (failures >= 2) {
          result = 'Paused after two unclear swings. Open Library to review.';
          break;
        }
        if (active) await delay(Duration(seconds: voice ? 2 : 4));
      }
    } catch (_) {
      result =
          'Session paused. Check camera access, storage and saved clips in Library.';
    } finally {
      if (camera.value.isStreamingImages) {
        try {
          await camera.stopImageStream();
        } catch (_) {}
      }
      if (camera.value.isRecordingVideo) {
        try {
          await camera.stopVideoRecording();
        } catch (_) {}
      }
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      stop = null;
      if (mounted) {
        setState(() {
          recording = false;
          running = false;
          status = result;
        });
      }
    }
  }

  Future<File> prefs() async => File(
      '${(await getApplicationDocumentsDirectory()).path}/range-settings.json');
  Future<void> remember() async {
    if (widget.cameras.isEmpty) return;
    final data = jsonEncode({
      'lens': camera.description.lensDirection.name,
      'zoom': zoom,
      'view': view,
      'volume': volume,
      'voice': voice,
      'interval': interval
    });
    try {
      await (await prefs()).writeAsString(data);
    } catch (_) {/* Optional local preferences. */}
  }

  Future<void> restore() async {
    configuring = true;
    var lens = camera.description;
    var level = zoom;
    try {
      final p = jsonDecode(await (await prefs()).readAsString()) as Map;
      lens = widget.cameras
              .where((c) => c.lensDirection.name == p['lens'])
              .firstOrNull ??
          lens;
      if (p['zoom'] is num) level = (p['zoom'] as num).toDouble();
      if (p['volume'] is num) {
        volume = (p['volume'] as num).clamp(.1, 1).toDouble();
      }
      if (p['voice'] is bool) voice = p['voice'];
      if (p['interval'] is int && [0, 1, 3, 5].contains(p['interval'])) {
        interval = p['interval'];
      }
      if (widget.focus == null &&
          ['Face-on', 'Down the line'].contains(p['view'])) {
        view = p['view'];
      }
    } catch (_) {/* First launch or unreadable settings. */}
    if (mounted) await configure(lens, level);
  }

  Future<void> configure(CameraDescription lens, double level) async {
    if (running) return;
    setState(() => configuring = true);
    final old = camera.description;
    try {
      if (old != lens) {
        try {
          await camera.setDescription(lens);
        } catch (_) {
          await camera.setDescription(old);
          show('Could not switch camera');
        }
        zoom = 1;
      }
      maxZoom = (await camera.getMaxZoomLevel()).clamp(1, 5).toDouble();
      level = level.clamp(1, maxZoom).toDouble();
      await camera.setZoomLevel(level);
      zoom = level;
      await remember();
    } catch (_) {
      show('Camera adjustment unavailable');
    } finally {
      if (mounted) {
        widget.onZoom?.call(zoom, maxZoom);
        setState(() => configuring = false);
      }
    }
  }

  Future<void> audio() async {
    await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        builder: (context) => StatefulBuilder(
            builder: (context, refresh) => SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SwitchListTile(
                      title: const Text('Spoken cues and feedback'),
                      value: voice,
                      onChanged: (v) => refresh(() => voice = v)),
                  Text('Volume · ${(100 * volume).round()}%'),
                  Slider(
                      value: volume,
                      min: .1,
                      divisions: 9,
                      onChanged:
                          voice ? (v) => refresh(() => volume = v) : null),
                  DropdownButton<int>(
                      value: interval,
                      isExpanded: true,
                      items: [
                        for (final n in [1, 3, 5, 0])
                          DropdownMenuItem(
                              value: n,
                              child: Text(n == 0
                                  ? 'Guidance and alerts only'
                                  : n == 1
                                      ? 'Feedback after every swing'
                                      : 'Feedback every $n swings'))
                      ],
                      onChanged:
                          voice ? (n) => refresh(() => interval = n!) : null),
                  FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Done'))
                ]))));
    if (mounted) {
      setState(() {});
      await remember();
    }
  }

  List<double> get tempos => [
        for (final r in reports)
          if (!reviewTiming(r.tempoRatio)) r.tempoRatio!
      ];
  String get stats {
    final t = tempos;
    return '$saved reports · $review to review${t.isEmpty ? "" : " · Avg ${tempoLabel(t.reduce((a, b) => a + b) / t.length)}"}';
  }

  Future<void> summary() async {
    final t = tempos;
    final plan = practicePlan(reports.reversed, widget.analyzer.drills);
    await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
            child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Session summary',
                          style: Theme.of(ctx).textTheme.headlineSmall),
                      Text(stats),
                      if (t.length > 1)
                        Text(
                            'First to last timed swing · ${tempoLabel(t.first)} → ${tempoLabel(t.last)}'),
                      if (review > 0)
                        const Text('Open Library to review unclear clips.'),
                      const Divider(height: 32),
                      if (plan != null) ...[
                        Text(plan.drill.name,
                            style: Theme.of(ctx).textTheme.titleLarge),
                        Text(plan.reason),
                        Text(plan.drill.description)
                      ],
                      if (reports.isNotEmpty) ...[
                        const Divider(height: 32),
                        const Text(
                            'Choose your best swing to replace your comparison reference.'),
                        for (final (i, r) in reports.indexed)
                          ListTile(
                              title: Text(
                                  'Report ${i + 1} · ${tempoLabel(r.tempoRatio)}'),
                              subtitle: Text(benchmarkReady(r)
                                  ? 'Set as best swing'
                                  : 'Review in Library'),
                              trailing: benchmarkReady(r)
                                  ? const Icon(Icons.emoji_events_outlined)
                                  : null,
                              onTap: !benchmarkReady(r)
                                  ? null
                                  : () async {
                                      final yes = await showDialog<bool>(
                                          context: ctx,
                                          builder: (c) => AlertDialog(
                                                  title: Text(
                                                      'Use report ${i + 1} as your best swing?'),
                                                  actions: [
                                                    TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                                c, false),
                                                        child: const Text(
                                                            'Cancel')),
                                                    FilledButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                                c, true),
                                                        child: const Text(
                                                            'Set best swing'))
                                                  ]));
                                      if (yes != true || !ctx.mounted) return;
                                      try {
                                        await BestSwing(
                                                await getApplicationDocumentsDirectory())
                                            .set(BestSwing.key(r));
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        show('Best swing saved');
                                      } catch (_) {
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        show('Could not save best swing');
                                      }
                                    })
                      ],
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Close'))
                    ]))));
  }

  @override
  Widget build(BuildContext context) {
    final aspect = MediaQuery.orientationOf(context) == Orientation.landscape
        ? camera.value.aspectRatio
        : 1 / camera.value.aspectRatio;
    final other = widget.cameras
        .where((c) =>
            c.lensDirection != camera.description.lensDirection &&
            c.lensDirection != CameraLensDirection.external)
        .firstOrNull;
    final color = hint == null
        ? Colors.white
        : hint!.good
            ? Colors.lightGreenAccent
            : hint!.missing
                ? Colors.redAccent.shade100
                : Colors.amber;
    return PopScope(
        canPop: !running && !configuring,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) finish();
        },
        child: Scaffold(
            body: Stack(fit: StackFit.expand, children: [
          if (camera.value.isInitialized)
            ClipRect(
                child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                        width: 1000 * aspect,
                        height: 1000,
                        child: CameraPreview(camera)))),
          const DecoratedBox(
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                Colors.black87,
                Colors.transparent,
                Colors.transparent,
                Colors.black87
              ],
                      stops: [
                0,
                .25,
                .65,
                1
              ]))),
          if (!running || hint != null)
            CustomPaint(painter: _RangeGuide(color)),
          Center(
              child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: count == null
                      ? const SizedBox.shrink()
                      : Text('$count',
                          key: ValueKey(count),
                          style: const TextStyle(
                              color: Colors.lightGreenAccent,
                              fontSize: 116,
                              fontWeight: FontWeight.w900,
                              shadows: [Shadow(blurRadius: 15)])))),
          SafeArea(
              child: Column(children: [
            Row(children: [
              if (!running)
                BackButton(
                    onPressed: configuring
                        ? () {}
                        : () => Navigator.maybePop(context)),
              const Expanded(
                  child: Center(
                      child: Text('Range mode',
                          style: TextStyle(
                              fontSize: 18,
                              color: Colors.white,
                              fontWeight: FontWeight.bold)))),
              IconButton(
                  tooltip: 'Voice settings',
                  onPressed: running || configuring ? null : audio,
                  icon: Icon(voice ? Icons.volume_up : Icons.volume_off))
            ]),
            Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(20)),
                child: Text(status,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: recording ? Colors.amber : color))),
            Expanded(
                child: Align(
                    alignment: Alignment.centerRight,
                    child: !running && !configuring
                        ? Card(
                            color: Colors.black87,
                            child: SingleChildScrollView(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  if (other != null)
                                    IconButton(
                                        tooltip: 'Switch camera',
                                        icon: const Icon(Icons.cameraswitch),
                                        onPressed: () => configure(other, 1)),
                                  if (maxZoom > 1) ...[
                                    IconButton(
                                        tooltip: 'Zoom in',
                                        icon: const Icon(Icons.add),
                                        onPressed: zoom < maxZoom
                                            ? () => configure(
                                                camera.description, zoom + .5)
                                            : null),
                                    Text('${zoom.toStringAsFixed(1)}×'),
                                    IconButton(
                                        tooltip: 'Zoom out',
                                        icon: const Icon(Icons.remove),
                                        onPressed: zoom > 1
                                            ? () => configure(
                                                camera.description, zoom - .5)
                                            : null)
                                  ]
                                ])))
                        : null)),
            ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .32),
                child: SingleChildScrollView(
                    child: Container(
                        width: double.infinity,
                        color: Colors.black54,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          if (running || saved + review > 0)
                            Text(stats, textAlign: TextAlign.center),
                          if (running && last.isNotEmpty)
                            Text(last, textAlign: TextAlign.center),
                          if (!running) ...[
                            if (saved + review > 0)
                              TextButton(
                                  onPressed: summary,
                                  child: const Text('Session summary')),
                            const Text(
                                'Leave room for your swing. Hold still and swing on cue. Silent 5s clips repeat until you stop.',
                                textAlign: TextAlign.center),
                            Wrap(spacing: 22, children: [
                              DropdownButton<String>(
                                  value: view,
                                  items: [
                                    for (final v in [
                                      'Face-on',
                                      'Down the line'
                                    ])
                                      DropdownMenuItem(value: v, child: Text(v))
                                  ],
                                  onChanged: configuring
                                      ? null
                                      : (v) {
                                          setState(() => view = v!);
                                          unawaited(remember());
                                        }),
                              DropdownButton<String>(
                                  value: club,
                                  items: [
                                    for (final v in clubs)
                                      DropdownMenuItem(value: v, child: Text(v))
                                  ],
                                  onChanged: (v) => setState(() => club = v!))
                            ])
                          ] else if (!voice)
                            const Text('Voice off · watch for the swing cue')
                        ])))),
            Padding(
                padding: const EdgeInsets.all(10),
                child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                        onPressed: configuring
                            ? null
                            : running
                                ? (active ? finish : null)
                                : run,
                        icon: Icon(running ? Icons.stop : Icons.play_arrow),
                        label: Text(
                            running ? 'Stop session' : 'Start range session'))))
          ]))
        ])));
  }
}

class _RangeGuide extends CustomPainter {
  final Color color;
  _RangeGuide(this.color);
  @override
  void paint(Canvas c, Size s) {
    final h = s.height, w = (h * .44).clamp(0, s.width * .82);
    Offset p(double x, double y) => Offset(s.width / 2 + w * x, h * y);
    final pen = Paint()
      ..color = color.withValues(alpha: .62)
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    c.drawOval(
        Rect.fromCenter(center: p(0, .23), width: w * .17, height: h * .093),
        pen);
    final shape = Path()..moveTo(p(0, .28).dx, h * .28);
    for (final sign in [1, -1]) {
      shape.moveTo(p(0, .28).dx, h * .28);
      for (final pt in [
        p(.21 * sign, .31),
        p(.19 * sign, .42),
        p(.12 * sign, .51),
        p(.24 * sign, .76),
        p(.31 * sign, .79),
        p(.16 * sign, .79),
        p(0, .55),
        p(.21 * sign, .35)
      ]) {
        shape.lineTo(pt.dx, pt.dy);
      }
    }
    c.drawPath(shape, pen);
  }

  @override
  bool shouldRepaint(_RangeGuide oldDelegate) => oldDelegate.color != color;
}
