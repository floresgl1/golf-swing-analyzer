import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:golf_swing_analyzer/src/analysis/edits.dart';
import 'package:golf_swing_analyzer/src/analysis/measurement_basis.dart';
import 'package:golf_swing_analyzer/src/analysis/reanalysis.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/analysis/tracking.dart';
import 'package:golf_swing_analyzer/src/models/frame_features.dart';
import 'package:golf_swing_analyzer/src/services/retry_notes.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/review_player.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/pose_lines.dart';
import 'package:golf_swing_analyzer/src/ui/theme/app_theme.dart';
import 'package:golf_swing_analyzer/src/ui/progress.dart';
import 'package:golf_swing_analyzer/src/ui/video_export.dart';

class FakePlayback extends VideoPlayerPlatform {
  int id = 0;
  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource source) async => id++;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 12),
      size: const Size(360, 640)));
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.grey);
}

SwingSession sample() {
  final frames = List.generate(
      80,
      (i) => FrameFeatures(
          eyeX: 20,
          eyeY: 40,
          shoulderX: 15,
          shoulderY: 80,
          hipX: 20,
          hipY: i.toDouble() + 150,
          torso: 100,
          wristY: i == 40 ? 20 : 130));
  final joints = List.generate(
      80,
      (i) => [
            130,
            180,
            190,
            180,
            140,
            300,
            190,
            300,
            i == 5 ? 355 : 125,
            210,
            200,
            210,
            130,
            270,
            195,
            270,
            140,
            430,
            185,
            430,
            130,
            565,
            200,
            565,
            150,
            100
          ]);
  return SwingSession(
      timestamp: DateTime(2026, 8, 24),
      clipName: 'demo.mp4',
      fps: 30,
      frameCount: 80,
      frames: FrameSeries.fromFeatures(frames),
      faults: const {},
      valueBasis: valueBasis,
      thresholdBasis: thresholdBasis,
      tempoRatio: 3,
      source: {
        'review_v2': {
          'events': [10, 40, 50, 70],
          'view': 'Down the line',
          'source_start_ms': 5000,
          'source_duration_ms': 2600,
          'width': 360,
          'height': 640,
          'joints': joints,
          'coverage': 1.0
        }
      });
}

void main() {
  test('Correction recomputes measurements with the source offset intact', () {
    final a = sample();
    final b = edited(a, events: [10, 40, 52, 70]);
    expect(b.tempoRatio, 2.5);
    expect(eventMs(b, 2), 6733);
    expect(b.faults.length, 4);
    expect(b.faults['early_extension']!.value, closeTo(-.47, .01));
    expect(a.marks, [10, 40, 50, 70]);
    expect(() => edited(a, events: [10, 52, 40, 70]), throwsFormatException);
    final c = edited(b, club: '7i', view: 'Face-on');
    expect(c.club, '7i');
    expect(c.tempoRatio, b.tempoRatio);
    expect(c.marks, b.marks);
    expect(c.sourceStartMs, 5000);
    expect(Revisions([b, c]).current(a).club, '7i');
  });
  test('Suppress isolated joint jumps, preserve anchor geometry', () {
    final r = sample();
    expect(joint(r, 5, 4), isNull);
    expect(joint(r, 6, 4), isNotNull);
    expect(setupOf(r)!.height, 465);
    expect(setupOf(r)!.hips, const Offset(165, 300));
  });
  test('Local retry note survives restart and clears on success', () async {
    final dir = await Directory.systemTemp.createTemp('retry');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/notes.json');
    await RetryNotes(file).set('clip', 'timing');
    expect((await RetryNotes(file).read())['clip'], 'timing');
    await RetryNotes(file).set('clip', null);
    expect(await RetryNotes(file).read(), isEmpty);
  });
  test('Animated export maps timestamped overlay and excludes source audio',
      () {
    final e = (path: 'clip.mp4', report: sample(), start: 5500);
    final args =
        exportArgs([e, e], 1800, 'overlay-%d.png', 'video.mp4', animated: true);
    expect(args, containsAll(['-an', '-framerate', 'overlay-%d.png']));
    expect(args.join(' '), contains('[2:v]overlay=0:0'));
  });
  testWidgets('Untagged swings contribute to history', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: Scaffold(body: ProgressCard([sample(), sample()], (_) {}))));
    expect(find.text('Tempo history'), findsOneWidget);
    expect(find.textContaining('2 timed swings'), findsOneWidget);
  });
  testWidgets('Compare in ghost and landscape modes, then adjust a marker',
      (tester) async {
    final old = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = FakePlayback();
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() async {
      VideoPlayerPlatform.instance = old;
      await tester.binding.setSurfaceSize(null);
    });
    final clip = (path: 'demo.mp4', report: sample());
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: Scaffold(
            body: SingleChildScrollView(child: ReviewPlayer([clip, clip])))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ghost'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Full screen'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byTooltip("Close"), findsNothing);
    SwingSession? saved;
    await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        theme: appTheme,
        home: Scaffold(
            body: SingleChildScrollView(
                child: ReviewPlayer([clip], onEdit: (r) async {
          saved = r;
        })))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Adjust swing positions'));
    await tester.tap(find.text('Adjust swing positions'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save & recalculate'));
    await tester.tap(find.text('Save & recalculate'));
    await tester.pumpAndSettle();
    expect(saved?.tempoRatio, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
