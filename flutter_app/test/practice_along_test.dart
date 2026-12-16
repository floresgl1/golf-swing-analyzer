import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:golf_swing_analyzer/src/services/practice_counter.dart';
import 'package:golf_swing_analyzer/src/models/drill.dart';
import 'package:golf_swing_analyzer/src/ui/drill_demo.dart';
import 'package:golf_swing_analyzer/src/ui/practice_along.dart';
import 'range_lifecycle_test.dart' show LockStub;

const drill = Drill(
    id: 'chair_glute_touch',
    name: 'Chair Contact Drill',
    fault: 'early_extension',
    description: 'Chair',
    difficulty: 'beginner',
    equipment: 'Chair');
void main() {
  test('Wrist travel scales relative to torso and rejects hidden feet', () {
    Pose pose(double x, double confidence) => Pose(landmarks: {
          for (final (type, dx, dy) in [
            (PoseLandmarkType.leftShoulder, 150.0, 150.0),
            (PoseLandmarkType.rightShoulder, 250.0, 150.0),
            (PoseLandmarkType.leftHip, 175.0, 300.0),
            (PoseLandmarkType.rightHip, 225.0, 300.0),
            (PoseLandmarkType.leftWrist, x, 320.0),
            (PoseLandmarkType.rightWrist, x, 320.0),
            (PoseLandmarkType.leftAnkle, 190.0, 500.0),
            (PoseLandmarkType.rightAnkle, 210.0, 500.0)
          ])
            type: PoseLandmark(
                type: type,
                x: dx,
                y: dy,
                z: 0,
                likelihood: type == PoseLandmarkType.leftAnkle ? confidence : 1)
        });
    expect(wristTravel([pose(200, 1)]), 0);
    expect(wristTravel([pose(350, 1)]), 1);
    expect(wristTravel([pose(350, .4)]), isNull);
    expect(wristTravel([pose(350, 1), pose(150, 1)]), isNull);
  });
  test('Camera count needs setup, turn and opposite finish in either direction',
      () {
    for (final sign in [1.0, -1.0]) {
      final c = PracticeCounter();
      expect(c.update(sign, 0), false);
      expect(c.update(-sign, 250), false);
      c.update(0, 500);
      c.update(0, 1000);
      expect(c.update(sign, 1300), false);
      expect(c.update(sign, 1530), false);
      expect(c.update(-sign, 1900), true);
      expect(c.update(-sign, 2140), false);
    }
  });
  test('Occlusions, stale poses and a return to address do not count', () {
    for (final lost in [null, 0.0, double.nan]) {
      final c = PracticeCounter();
      c.update(0, 0);
      c.update(0, 500);
      c.update(.8, 750);
      expect(c.update(lost, 950), false);
      expect(c.update(-.8, 1600), false);
    }
  });
  testWidgets('Playback loops, compares both motions and mirrors for lefties',
      (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: DrillDemo(drill, left: true)))));
    await t.tap(find.byTooltip('Play'));
    await t.pump();
    await t.pump(const Duration(seconds: 5));
    expect(find.byTooltip('Pause'), findsOneWidget);
    await t.tap(find.byTooltip('Pause'));
    await t.pump();
    await t.tap(find.text('Common miss'));
    await t.pumpAndSettle();
    final guides = t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<DrillGuide>()
        .toList();
    expect(guides.map((g) => g.miss), [false, true]);
    expect(guides.every((g) => g.left && g.phase == .5), true);
  });
  testWidgets(
      'Timed instructions pause in background and return only completed reps',
      (t) async {
    final old = wakelockPlusPlatformInstance;
    final lock = LockStub();
    wakelockPlusPlatformInstance = lock;
    const channel = MethodChannel('flutter_tts');
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'speak') calls.add(call.arguments.toString());
      return 1;
    });
    addTearDown(() async {
      wakelockPlusPlatformInstance = old;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      await t.binding.setSurfaceSize(null);
    });
    await t.binding.setSurfaceSize(const Size(390, 800));
    int? result;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () async {
                      result = await Navigator.push<int>(
                          ctx,
                          MaterialPageRoute(
                              builder: (_) => const PracticeAlong(
                                  drill: drill,
                                  left: false,
                                  start: 0,
                                  goal: 2)));
                    },
                    child: const Text('Launch'))))));
    await t.tap(find.text('Launch'));
    await t.pumpAndSettle();
    await t.tap(find.text('Start set'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(lock.on, true);
    expect(calls.any((s) => s.contains('stable chair')), true);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(lock.on, false);
    expect(find.text('0 / 2'), findsOneWidget);
    await t.tap(find.text('Resume set'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(seconds: 7));
    await t.pump();
    expect(find.text('1 / 2'), findsOneWidget);
    await t.tap(find.text('End set and review'));
    await t.pumpAndSettle();
    expect(result, 1);
    expect(lock.on, false);
  });
}
