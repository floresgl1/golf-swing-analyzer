import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:golf_swing_analyzer/src/services/framing.dart';

FrameCheck frame(
    {double shift = 0,
    double nose = 200,
    double ankle = 760,
    bool front = true,
    bool wrists = true}) {
  final positions = {
    PoseLandmarkType.nose: Offset(250, nose),
    PoseLandmarkType.leftHip: const Offset(220, 480),
    PoseLandmarkType.rightHip: const Offset(280, 480),
    PoseLandmarkType.leftShoulder: const Offset(190, 290),
    PoseLandmarkType.rightShoulder: const Offset(310, 290),
    if (wrists) PoseLandmarkType.leftWrist: const Offset(245, 550),
    PoseLandmarkType.rightWrist: const Offset(255, 550),
    PoseLandmarkType.leftAnkle: Offset(170, ankle),
    PoseLandmarkType.rightAnkle: Offset(330, ankle),
  };
  const size = Size(500, 1000);
  return checkPosition([
    Pose(landmarks: {
      for (final e in positions.entries)
        e.key: PoseLandmark(
            type: e.key,
            x: e.value.dx + shift,
            y: e.value.dy,
            z: 0,
            likelihood: .95)
    })
  ], size, size, mirrored: front);
}

void main() {
  test('Placement accounts for visible crop', () {
    expect(
        previewPoint(const Offset(250, 500), const Size(1000, 1000),
            const Size(500, 1000)),
        const Offset(0, .5));
  });
  test('Front and rear give golfer-relative directions', () {
    expect(frame(shift: -100).hint, FramingHint.right);
    expect(frame(shift: -100, front: false).hint, FramingHint.left);
    expect(frame(shift: 100).hint, FramingHint.left);
  });
  test('Missing landmarks and swing margins prevent recording', () {
    expect(frame(nose: 50).hint, FramingHint.head);
    expect(frame(ankle: 950).hint, FramingHint.feet);
    expect(frame(wrists: false).hint, FramingHint.hands);
    expect(frame(nose: 140).hint, FramingHint.back);
    expect(frame(nose: 390, ankle: 660).hint, FramingHint.closer);
    expect(frame().hint, FramingHint.ready);
  });
  test('Countdown cancels on lost framing or stale frames and restarts', () {
    final coach = FrameCoach();
    for (int i = 0; i <= 3600; i += 200) {
      coach.update(frame(), i);
    }
    expect(coach.count, 3);
    coach.update(frame(wrists: false), 3800);
    expect(coach.count, isNull);
    for (int i = 4000; i <= 5600; i += 200) {
      coach.update(frame(), i);
    }
    expect(coach.count, 3);
    coach.update(frame(), 7000);
    expect(coach.count, isNull);
    expect(coach.done, isFalse);
    final cues = [
      for (int i = 7200; i <= 13000; i += 200) coach.update(frame(), i)
    ];
    expect(cues.whereType<String>(), ['3', '2', '1']);
    expect(coach.done, isTrue);
  });
  test('Voice waits for a steady correction and limits repetition', () {
    final coach = FrameCoach();
    final cues = [
      for (int i = 0; i < 9000; i += 200) coach.update(frame(nose: 140), i)
    ];
    expect(cues.whereType<String>(), [FramingHint.back.speech]);
  });
}
