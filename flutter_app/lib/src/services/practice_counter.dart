import 'dart:ui';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

/// Horizontal wrist travel in torso lengths. Camera mirroring and handedness
/// change the sign, so accept either direction followed by its opposite.
double? wristTravel(List<Pose> poses) {
  if (poses.length != 1) return null;
  final points = poses.single.landmarks;
  Offset? mid(PoseLandmarkType a, PoseLandmarkType b) {
    final x = points[a], y = points[b];
    if (x == null || y == null || !(x.likelihood >= .7 && y.likelihood >= .7)) {
      return null;
    }
    final p = Offset((x.x + y.x) / 2, (x.y + y.y) / 2);
    return p.isFinite ? p : null;
  }

  final wrists = mid(PoseLandmarkType.leftWrist, PoseLandmarkType.rightWrist);
  final hips = mid(PoseLandmarkType.leftHip, PoseLandmarkType.rightHip);
  final shoulders =
      mid(PoseLandmarkType.leftShoulder, PoseLandmarkType.rightShoulder);
  final feet = mid(PoseLandmarkType.leftAnkle, PoseLandmarkType.rightAnkle);
  if (wrists == null || hips == null || shoulders == null || feet == null) {
    return null;
  }
  final height = hips.dy - shoulders.dy;
  if (height < 55 || feet.dy - hips.dy < height * .65) return null;
  final x = (wrists.dx - hips.dx) / height;
  if (x.abs() < .28 && wrists.dy < hips.dy - height * .25) return null;
  return x;
}

enum RepStep { setup, turn, finish }

class PracticeCounter {
  RepStep step = RepStep.setup;
  int? _since, _last;
  int _direction = 0;
  void reset() {
    step = RepStep.setup;
    _since = null;
    _direction = 0;
  }

  bool update(double? x, int ms) {
    if (_last != null && ms - _last! > 550) reset();
    _last = ms;
    if (x == null || !x.isFinite) {
      reset();
      return false;
    }
    if (step == RepStep.setup) {
      if (x.abs() > .28) {
        _since = null;
        return false;
      }
      _since ??= ms;
      if (ms - _since! >= 450) {
        step = RepStep.turn;
        _since = ms;
      }
      return false;
    }
    if (ms - _since! > 7000) {
      reset();
      return false;
    }
    if (step == RepStep.turn) {
      if (x.abs() >= .60) {
        _direction = x.sign.toInt();
        step = RepStep.finish;
        _since = ms;
      }
      return false;
    }
    if (x * _direction <= -.6 && ms - _since! >= 220) {
      reset();
      return true;
    }
    return false;
  }
}
