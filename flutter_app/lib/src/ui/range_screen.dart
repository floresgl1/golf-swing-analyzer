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
  final CameraController camera;
  final SwingAnalyzer analyzer;
  final String initialView;
  final String? focus;
  const RangeScreen(
      {super.key,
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
        hold = ReadyHold(),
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
        if (!active || ended || ready.isCompleted) return;
        final stance =
            poses.length == 1 ? address(poses.first.landmarks) : null;
        final label = stance == null
            ? 'Take your stance · hands together'
            : 'Hold your stance…';
        if (status != label) show(label);
        if (hold.update(stance, watch.elapsedMilliseconds)) {
          ready.complete(true);
        }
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
      try {
        if (camera.value.isStreamingImages) await camera.stopImageStream();
        await pending;
      } finally {
        await detector.close();
      }
    }
  }

  Future<void> run() async {
    if (running) return;
    stop = Completer<void>();
    setState(() {
      running = true;
      saved = review = 0;
      last = '';
    });
    String result = 'Session ended';
    int failures = 0;
    try {
      await WakelockPlus.enable();
      if (voice) {
        try {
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
        for (int i = 3; i > 0 && active; i--) {
          show('Ready · $i');
          await cue('$i');
          await delay(const Duration(seconds: 1));
        }
        if (!active) break;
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
          failures = 0;
        } else {
          review++;
          failures++;
        }
        last = rep.message;
        show('Rep ${saved + review} saved');
        await cue(last, wait: true);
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

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) finish();
      },
      child: Scaffold(
          appBar: AppBar(
              title: const Text('Range mode'),
              automaticallyImplyLeading: !running),
          body: SafeArea(
              child: Column(children: [
            Expanded(
                child: Stack(fit: StackFit.expand, children: [
              Center(child: CameraPreview(camera)),
              Align(
                  alignment: Alignment.topCenter,
                  child: Container(
                      margin: const EdgeInsets.all(12),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(18)),
                      child: Text(status,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color:
                                  recording ? Colors.redAccent : Colors.white,
                              fontSize: 18)))),
            ])),
            Flexible(
                flex: running ? 1 : 2,
                fit: FlexFit.loose,
                child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(children: [
                      Text('$saved reports   ·   $review to review',
                          style: Theme.of(context).textTheme.titleMedium),
                      if (last.isNotEmpty)
                        Text(last, textAlign: TextAlign.center),
                      if (!running) ...[
                        const Text(
                            'Keep your whole body in view. Hold your stance for the countdown. Swing once on cue. Five-second silent recordings repeat until you stop. Clips stay on this phone.'),
                        Wrap(spacing: 22, children: [
                          DropdownButton<String>(
                              value: view,
                              items: [
                                for (final v in ['Face-on', 'Down the line'])
                                  DropdownMenuItem(value: v, child: Text(v))
                              ],
                              onChanged: (v) => setState(() => view = v!)),
                          DropdownButton<String>(
                              value: club,
                              items: [
                                for (final v in clubs)
                                  DropdownMenuItem(value: v, child: Text(v))
                              ],
                              onChanged: (v) => setState(() => club = v!))
                        ]),
                        SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Spoken cues and feedback'),
                            value: voice,
                            onChanged: (v) => setState(() => voice = v))
                      ] else if (!voice)
                        const Text('Voice off · watch for the swing cue')
                    ]))),
            Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                        onPressed: running ? (active ? finish : null) : run,
                        icon: Icon(running ? Icons.stop : Icons.play_arrow),
                        label: Text(
                            running ? 'Stop session' : 'Start range session'))))
          ]))));
}
