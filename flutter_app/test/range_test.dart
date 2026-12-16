import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:golf_swing_analyzer/src/analysis/drill_recommender.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/analysis/tracking.dart';
import 'package:golf_swing_analyzer/src/services/range_session.dart';
import 'package:golf_swing_analyzer/src/ui/practice.dart';
import 'motion_test.dart' show sample;
import 'insights_test.dart' show rep;

void main() {
  final drills = parseDrillLibrary(
      jsonDecode(File('assets/drills.json').readAsStringSync()));
  test('Stance needs a full body and both hands down together', () {
    const positions = {
      PoseLandmarkType.nose: Offset(200, 100),
      PoseLandmarkType.leftShoulder: Offset(150, 150),
      PoseLandmarkType.rightShoulder: Offset(250, 150),
      PoseLandmarkType.leftHip: Offset(165, 300),
      PoseLandmarkType.rightHip: Offset(235, 300),
      PoseLandmarkType.leftWrist: Offset(190, 335),
      PoseLandmarkType.rightWrist: Offset(210, 335),
      PoseLandmarkType.leftAnkle: Offset(145, 540),
      PoseLandmarkType.rightAnkle: Offset(255, 540)
    };
    final pose = {
      for (final e in positions.entries)
        e.key: PoseLandmark(
            type: e.key, x: e.value.dx, y: e.value.dy, z: 0, likelihood: .95)
    };
    expect(address(pose), isNotNull);
    expect(address({...pose}..remove(PoseLandmarkType.leftAnkle)), isNull);
    pose[PoseLandmarkType.leftWrist] = PoseLandmark(
        type: PoseLandmarkType.leftWrist, x: 100, y: 100, z: 0, likelihood: 1);
    expect(address(pose), isNull);
  });
  test('A brief detection or large movement cannot trigger recording', () {
    final gate = ReadyHold();
    const s = (hips: Offset(100, 200), hands: Offset(120, 250), height: 400.0);
    expect(gate.update(s, 0), isFalse);
    expect(gate.update(s, 500), isFalse);
    expect(gate.update(null, 700), isFalse);
    expect(gate.update(s, 1000), isFalse);
    expect(gate.update(s, 1700), isFalse);
    expect(gate.update(s, 2200), isFalse);
    expect(gate.update(s, 2750), isTrue);
    expect(
        gate.update((hips: s.hips, hands: Offset.zero, height: s.height), 2920),
        isFalse);
  });
  test('Trimming shifts every marker and overlay by the same number of frames',
      () {
    final r = sample();
    final a = SwingSession.fromJson({
      ...r.toJson(),
      'review_v2': {
        ...r.review!,
        'events': [24, 40, 50, 58],
        'source_start_ms': 0
      }
    });
    final cut = swingCut(a)!;
    expect(cut, (first: 7, end: 76));
    final b = linkCapture(a, 'trimmed.mp4', cut);
    expect(b.marks, [17, 33, 43, 51]);
    expect(b.frameCount, 69);
    expect(b.frames!.frameCount, 69);
    expect(b.review!['joints'].length, 69);
    expect(b.frames!.hipY[0], a.frames!.hipY[7]);
    expect(b.clipName, 'trimmed.mp4');
    expect(b.tempoRatio, a.tempoRatio);
    expect(swingCut(r), isNull);
    expect(trimCommand('a', 'b', cut, 30), contains('-an'));
  });
  test('Spoken cue avoids guessing at uncertain timing', () {
    expect(feedback(rep(1, .3)), contains('Check'));
    expect(feedback(rep(1, 2.9)), contains('2.9 to one'));
    expect(feedback(rep(1, 2.9)), contains('5 degrees'));
  });
  test('Drill log can undo and rolls over by local day', () async {
    final dir = await Directory.systemTemp.createTemp('practice-day');
    addTearDown(() => dir.delete(recursive: true));
    final log = DrillLog(File('${dir.path}/days.json'));
    final d = DateTime(2026, 12, 16);
    await log.save(d, {'chair'});
    expect(await log.read(d), {'chair'});
    expect(await log.read(DateTime(2026, 12, 17)), isEmpty);
    await log.save(d, {});
    expect(await log.read(d), isEmpty);
  });
  test('Recent focus drives Home and Practice', () {
    final r = rep(1, 2.9, tilt: 14);
    final s =
        SwingSession.fromJson({...r.toJson(), 'targeting': 'loss_of_posture'});
    expect(practicePlan([s], drills)!.drill.fault, 'loss_of_posture');
    expect(practicePlan([s], drills)!.reason,
        contains('focused on torso tilt change'));
    expect(practicePlan([], []), isNull);
  });
  testWidgets('Illustrations render for every drill on a compact phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 610));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final d in drills) {
      await tester.pumpWidget(MaterialApp(
          home: Center(
              child: CustomPaint(
                  size: const Size(200, 115), painter: DrillGuide(d)))));
      expect(tester.takeException(), isNull);
    }
  });
}
