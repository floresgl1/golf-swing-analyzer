import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../services/practice_counter.dart';
import '../models/drill.dart';
import 'drill_demo.dart';

class PracticeAlong extends StatefulWidget {
  const PracticeAlong(
      {super.key,
      required this.drill,
      required this.left,
      required this.start,
      required this.goal,
      this.camera});
  final Drill drill;
  final bool left;
  final int start, goal;
  final CameraDescription? camera;
  @override
  State<PracticeAlong> createState() => _AlongState();
}

class _AlongState extends State<PracticeAlong>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final cycle =
      AnimationController(vsync: this, duration: const Duration(seconds: 7));
  final voice = FlutterTts();
  final counter = PracticeCounter();
  final clock = Stopwatch()..start();
  late int reps = widget.start;
  bool speaking = true, running = false, starting = false, closing = false;
  bool get detected => widget.camera != null;
  bool get done => reps >= widget.goal;
  int generation = 0, lastFrame = -300, segment = -1;
  String cue = 'Ready when you are';
  CameraController? camera;
  PoseDetector? detector;
  Future<void>? frame, opening, releasing;
  bool live(int token) => mounted && !closing && running && generation == token;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cycle.addListener(tick);
    cycle.addStatusListener((status) {
      if (status == AnimationStatus.completed && running) unawaited(advance());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && running) pause();
  }

  Future<void> say(String text, int token, {bool wait = false}) async {
    if (!live(token)) return;
    setState(() => cue = text);
    if (!speaking) return;
    try {
      await voice.awaitSpeakCompletion(wait);
      if (live(token)) {
        await voice.speak(text).timeout(const Duration(seconds: 14));
      }
    } catch (_) {
      if (live(token)) setState(() => speaking = false);
    }
  }

  void tick() {
    if (!running || starting || detected || cycle.isCompleted) return;
    final feet = widget.drill.id == 'feet_together_swings' ||
        widget.drill.id == 'belt_line_stays_covered';
    final next = cycle.value < .4
        ? 0
        : cycle.value < .56
            ? 1
            : 2;
    if (next == segment) return;
    segment = next;
    final move = switch (widget.drill.id) {
      'squat_and_rotate' => 'Soften and turn.',
      'load_into_trail_heel' => 'Feel your trail heel.',
      'chair_glute_touch' ||
      'butt_on_wall_posture' =>
        'Turn with light contact.',
      _ => 'Turn back slowly.'
    };
    unawaited(say(
        [
          move,
          feet ? 'Swing through.' : 'Hold.',
          feet ? 'Balance.' : 'Return to setup.'
        ][next],
        generation));
  }

  Future<void> advance() async {
    final token = generation;
    if (!live(token) || done) return;
    setState(() {
      reps++;
      starting = true;
    });
    await say(
        done
            ? 'Set complete. $reps reps.'
            : '$reps. ${widget.goal - reps} left.',
        token,
        wait: true);
    if (!live(token)) return;
    if (done) {
      pause();
      return;
    }
    setState(() => starting = false);
    if (detected) {
      counter.reset();
      setState(() => cue = 'Set up with hands together');
    } else {
      segment = -1;
      cycle.forward(from: 0);
    }
  }

  void pause() {
    generation++;
    if (detected) {
      releasing ??= release().whenComplete(() {
        releasing = null;
      });
    }
    cycle.stop();
    counter.reset();
    setState(() {
      running = false;
      starting = false;
      cue = done ? 'Set complete' : 'Paused · restart from setup';
    });
    unawaited(voice.stop().catchError((_) => 0));
    unawaited(WakelockPlus.disable().catchError((_) {}));
  }

  Future<void> start() async {
    if (running || done || closing || opening != null) return;
    final token = ++generation;
    setState(() {
      running = true;
      starting = true;
      cue = 'Get ready';
    });
    try {
      await releasing;
      if (!live(token)) return;
      await WakelockPlus.enable().catchError((_) {});
      if (!live(token)) return;
      if (speaking) {
        try {
          await voice.setLanguage('en-US');
          await voice.setIosAudioCategory(IosTextToSpeechAudioCategory.playback,
              [IosTextToSpeechAudioCategoryOptions.mixWithOthers]);
        } catch (_) {
          speaking = false;
        }
      }
      if (!live(token)) return;
      if (detected && camera == null) {
        opening = openCamera();
        await opening;
        opening = null;
        if (!live(token)) return;
      }
      final lesson = lessons[widget.drill.id];
      await say(
          '${widget.goal - reps} reps. ${lesson?.setup ?? widget.drill.description}',
          token,
          wait: true);
      if (!live(token)) return;
      if (lesson != null) {
        await say(lesson.move, token, wait: true);
        await say(lesson.check, token, wait: true);
      }
      if (!live(token)) return;
      await say(
          detected
              ? 'Face the phone. Hold your setup, then swing slowly through.'
              : 'Get ready. Three, two, one.',
          token,
          wait: true);
      if (!live(token)) return;
      setState(() {
        starting = false;
        cue = 'Hold your setup';
      });
      if (!detected) {
        segment = -1;
        cycle.forward(from: 0);
      }
    } catch (_) {
      opening = null;
      if (mounted && !closing) {
        pause();
        setState(() => cue = 'Camera unavailable. Go back for timed reps.');
      }
    }
  }

  Future<void> openCamera() async {
    final c = CameraController(widget.camera!, ResolutionPreset.high,
        enableAudio: false, imageFormatGroup: ImageFormatGroup.bgra8888);
    try {
      await c.initialize();
      if (!mounted || closing) {
        await c.dispose();
        return;
      }
      detector = PoseDetector(
          options: PoseDetectorOptions(mode: PoseDetectionMode.stream));
      await c.startImageStream((image) {
        if (!running ||
            closing ||
            starting ||
            frame != null ||
            clock.elapsedMilliseconds - lastFrame < 105) {
          return;
        }
        lastFrame = clock.elapsedMilliseconds;
        frame = inspect(image, generation).whenComplete(() => frame = null);
      });
      camera = c;
      if (mounted && !closing) setState(() {});
    } catch (_) {
      await c.dispose();
      await detector?.close();
      detector = null;
      rethrow;
    }
  }

  Future<void> inspect(CameraImage image, int token) async {
    try {
      final p = image.planes.single;
      final poses = await detector!.processImage(InputImage.fromBytes(
          bytes: p.bytes,
          metadata: InputImageMetadata(
              size: Size(image.width.toDouble(), image.height.toDouble()),
              rotation: InputImageRotation.rotation0deg,
              format: InputImageFormat.bgra8888,
              bytesPerRow: p.bytesPerRow)));
      if (!live(token) || starting) return;
      final x = wristTravel(poses);
      if (counter.update(x, clock.elapsedMilliseconds)) {
        unawaited(advance());
        return;
      }
      final text = x == null
          ? 'Show both hands, hips and feet'
          : switch (counter.step) {
              RepStep.setup => 'Hold your setup',
              RepStep.turn => 'Turn back slowly',
              RepStep.finish => 'Swing through and balance'
            };
      if (text != cue) {
        if (counter.step == RepStep.turn) {
          unawaited(say(text, token));
        } else {
          setState(() => cue = text);
        }
      }
    } catch (_) {
      if (live(token)) {
        pause();
        setState(() => cue = 'Tracking unavailable. Try timed reps.');
      }
    }
  }

  Future<void> release() async {
    try {
      if (opening != null) await opening;
    } catch (_) {}
    final c = camera;
    camera = null;
    try {
      if (c != null && c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    await frame;
    try {
      await detector?.close();
      detector = null;
    } catch (_) {}
    try {
      await c?.dispose();
    } catch (_) {}
  }

  Future<void> leave() async {
    if (closing) return;
    pause();
    setState(() => closing = true);
    await releasing;
    if (mounted) Navigator.pop(context, reps);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    generation++;
    running = false;
    if (!closing) {
      closing = true;
      releasing ??= release();
      unawaited(voice.stop().catchError((_) => 0));
      unawaited(WakelockPlus.disable().catchError((_) {}));
    }
    cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: false,
      onPopInvokedWithResult: (pop, _) {
        if (!pop) unawaited(leave());
      },
      child: Scaffold(
          appBar: AppBar(
              leading: BackButton(onPressed: leave),
              title: const Text('Practice Along'),
              actions: [
                IconButton(
                    tooltip: 'Spoken instructions',
                    onPressed: running
                        ? null
                        : () => setState(() => speaking = !speaking),
                    icon: Icon(speaking ? Icons.volume_up : Icons.volume_off))
              ]),
          body: SafeArea(
              child: ListView(padding: const EdgeInsets.all(16), children: [
            Text(widget.drill.name,
                style: Theme.of(context).textTheme.titleLarge),
            Text(detected
                ? 'Camera count · Face-on · No video saved'
                : 'Timed reps · Follow the pace and adjust your count afterward.'),
            const SizedBox(height: 16),
            ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: AspectRatio(
                    aspectRatio: 1.22,
                    child: detected && camera != null && !closing
                        ? ColoredBox(
                            color: Colors.black,
                            child: Center(child: CameraPreview(camera!)))
                        : AnimatedBuilder(
                            animation: cycle,
                            builder: (_, child) => CustomPaint(
                                painter: DrillGuide(widget.drill,
                                    phase: cycle.value, left: widget.left))))),
            Text('$reps / ${widget.goal}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.displayMedium),
            LinearProgressIndicator(value: reps / widget.goal),
            const SizedBox(height: 20),
            Semantics(
                liveRegion: !speaking,
                child: Text(cue,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge)),
            const SizedBox(height: 18),
            if (!done)
              FilledButton(
                  onPressed: closing
                      ? null
                      : running
                          ? pause
                          : start,
                  child: Text(running
                      ? 'Pause'
                      : generation == 0
                          ? 'Start set'
                          : 'Resume set')),
            TextButton(
                onPressed: closing ? null : leave,
                child: Text(done ? 'Review reps' : 'End set and review'))
          ]))));
}
