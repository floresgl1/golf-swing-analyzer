import 'dart:ui';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'range_session.dart';

enum FramingHint {
  noBody('Step into view',
      'Stand in front of the phone so I can see your whole body.'),
  single('One golfer at a time', 'Keep only one golfer in view.'),
  head('Show your head', 'Step back so your head is in view.'),
  feet('Show both feet', 'Step back so I can see both feet.'),
  hands('Show both hands', 'Bring both hands into view.'),
  back('Step back', 'Step back a little to leave room for your swing.'),
  closer('Step closer', 'Take a small step closer.'),
  left('Move left facing the phone',
      'As you face the phone, move a little to your left.'),
  right('Move right facing the phone',
      'As you face the phone, move a little to your right.'),
  stance('In frame · hands together',
      'You are in frame. Take your stance with your hands together.'),
  ready('In frame · hold still', 'You are in frame. Hold your stance.');

  final String label, speech;
  const FramingHint(this.label, this.speech);
  bool get good => this == stance || this == ready;
  bool get missing => [noBody, single, head, feet, hands].contains(this);
}

typedef FrameCheck = ({FramingHint hint, Stance? stance});

/// Map the streamed pixels into the same central crop as BoxFit.cover.
/// iOS delivers mirrored front-camera pixels and upright video buffers.
Offset previewPoint(Offset p, Size source, Size screen) {
  final scale = (screen.width / source.width > screen.height / source.height)
      ? screen.width / source.width
      : screen.height / source.height;
  return Offset(.5 + (p.dx - source.width / 2) * scale / screen.width,
      .5 + (p.dy - source.height / 2) * scale / screen.height);
}

FrameCheck checkPosition(List<Pose> poses, Size source, Size screen,
    {required bool mirrored}) {
  FrameCheck issue(FramingHint h) => (hint: h, stance: null);
  if (poses.length != 1 || source.isEmpty || screen.isEmpty) {
    return issue(poses.length > 1 ? FramingHint.single : FramingHint.noBody);
  }
  final points = poses.single.landmarks;
  Offset? point(PoseLandmarkType k) {
    final p = points[k];
    if (p == null ||
        !p.likelihood.isFinite ||
        p.likelihood < .65 ||
        !p.x.isFinite ||
        !p.y.isFinite) {
      return null;
    }
    return previewPoint(Offset(p.x, p.y), source, screen);
  }

  final nose = point(PoseLandmarkType.nose);
  final hips = [
    point(PoseLandmarkType.leftHip),
    point(PoseLandmarkType.rightHip)
  ].whereType<Offset>().toList();
  if (hips.isEmpty && nose == null) return issue(FramingHint.noBody);
  if (nose == null || nose.dy < .09) return issue(FramingHint.head);
  final feet = [
    point(PoseLandmarkType.leftAnkle),
    point(PoseLandmarkType.rightAnkle)
  ].whereType<Offset>().toList();
  if (feet.length < 2 || feet.any((p) => p.dy > .92)) {
    return issue(FramingHint.feet);
  }
  final height =
      feet.map((p) => p.dy).reduce((a, b) => a > b ? a : b) - nose.dy;
  if (height > .62 || nose.dy < .16 || feet.any((p) => p.dy > .84)) {
    return issue(FramingHint.back);
  }
  if (height < .31) return issue(FramingHint.closer);
  if (hips.length < 2) return issue(FramingHint.noBody);
  final center = (hips.first.dx + hips.last.dx) / 2;
  final body = [nose, ...hips, ...feet];
  final tooLeft = center < .35 || body.any((p) => p.dx < .10);
  final tooRight = center > .65 || body.any((p) => p.dx > .90);
  if (tooLeft && tooRight) return issue(FramingHint.back);
  if (tooLeft || tooRight) {
    return issue(tooLeft == mirrored ? FramingHint.right : FramingHint.left);
  }
  final hands = [
    point(PoseLandmarkType.leftWrist),
    point(PoseLandmarkType.rightWrist)
  ];
  if (hands.any((p) =>
      p == null || p.dx < .07 || p.dx > .93 || p.dy < .04 || p.dy > .90)) {
    return issue(FramingHint.hands);
  }
  if ([PoseLandmarkType.leftShoulder, PoseLandmarkType.rightShoulder]
      .any((k) => point(k) == null)) {
    return issue(FramingHint.noBody);
  }
  final stance = address(points);
  return (
    hint: stance == null ? FramingHint.stance : FramingHint.ready,
    stance: stance
  );
}

/// The countdown only progresses on fresh, well-framed observations.
class FrameCoach {
  final _hold = ReadyHold();
  FramingHint? _last, _spoken;
  int _since = 0, _lastCue = -10000, _lastFrame = -1;
  int? _countStart;
  int? count;
  bool done = false;
  String? update(FrameCheck check, int ms) {
    final h = check.hint;
    if (_last != h || ms - _lastFrame > 650) {
      _since = ms;
      _last = h;
    }
    _lastFrame = ms;
    final held = _hold.update(check.stance, ms);
    if (!held) {
      _countStart = null;
      count = null;
    }
    if (h == FramingHint.ready && held) {
      if (_countStart == null && ms - _lastCue < 2400) return null;
      _countStart ??= ms;
      final next = 3 - (ms - _countStart!) ~/ 1000;
      if (next <= 0) {
        done = true;
        return null;
      }
      if (next != count) {
        count = next;
        return '$next';
      }
    } else if (ms - _since >= 500 &&
        ms - _lastCue >= (_spoken == h ? 8500 : 3500)) {
      _spoken = h;
      _lastCue = ms;
      return h.speech;
    }
    return null;
  }
}
