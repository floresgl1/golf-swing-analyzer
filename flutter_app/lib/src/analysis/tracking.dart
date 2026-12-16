import '../models/frame_features.dart';
import 'swing_phases.dart';
import 'swing_history.dart';
import 'measurement_basis.dart';

FrameFeatures usable(FrameFeatures f) =>
    f.detected && f.torso > 0 && f.poseConfidence.isFinite
        ? f
        : const FrameFeatures.missing();

// Beta screening rules, not estimates of accuracy. Ignore time spent setting
// up the phone. Require actual observations at each event, even in long clips.
String? trackingIssue(List<FrameFeatures> frames, SwingPhases p, double fps) {
  if (!fps.isFinite || fps < 15 || fps > 480) {
    return 'the video timing is unsupported';
  }
  final a = p.takeaway, t = p.top, i = p.impact, b = p.finish;
  if (a < 0 || b >= frames.length || b <= i || t <= a || i <= t) {
    return 'film through the finish';
  }
  if (i - t < 3 ||
      (i - t) / fps < .08 ||
      (i - t) / fps > .85 ||
      (t - a) / (i - t) > 5 ||
      (t - a) / fps < .2) {
    return 'swing timing was unclear';
  }
  bool good(int n) => usable(frames[n]).detected;
  for (final n in [a, t, i, b]) {
    if (!good(n)) return 'tracking dropped at a key position';
    final radius = (fps * .067).round();
    final start = (n - radius).clamp(0, n);
    final end = (n + radius).clamp(n, frames.length - 1);
    if ([
          for (int j = start; j <= end; j++)
            if (good(j)) j
        ].length <
        (end - start + 1) * .6) {
      return 'tracking was sparse near a key position';
    }
  }
  int missed = 0, gap = 0;
  for (int n = a; n <= i; n++) {
    if (good(n)) {
      gap = 0;
    } else {
      missed++;
      gap++;
    }
    if (gap > fps * .1) return 'the golfer went out of view';
  }
  if (missed > (i - a + 1) * .15) return 'too few swing frames were clear';
  if ((frames[a].wristY - frames[t].wristY) < frames[a].torso * .45 ||
      (frames[i].wristY - frames[t].wristY) < frames[a].torso * .45) {
    return 'the full wrist movement was unclear';
  }
  return null;
}

extension ReviewData on SwingSession {
  Map<String, dynamic>? get review => reviewMetadata;
  List<int> get marks =>
      (review?['events'] as List? ?? const []).whereType<int>().toList();
  bool get checked =>
      valueBasis == currentBasis && marks.length == 4 && (fps ?? 0) > 0;
  bool get eligible =>
      checked &&
      swingKind != SwingKind.calibration &&
      thresholdBasis == currentThresholds;
  String get view => review?['view'] ?? 'Unknown';
  String get club => review?['club'] ?? 'Club';
  String get setup =>
      checked ? '$view · ${club == 'Club' ? 'No club tag' : club}' : '';
  bool supports(String id) => view == 'Face-on'
      ? ['head_sway', 'reverse_pivot'].contains(id)
      : view == 'Down the line' &&
          ['early_extension', 'loss_of_posture'].contains(id);
  String? get focusId {
    if (!eligible) return null;
    // Hip height and inferred target direction are descriptive proxies only.
    for (final id in [targeting, 'head_sway', 'loss_of_posture']) {
      if (id != null &&
          supports(id) &&
          (id == 'head_sway' || id == 'loss_of_posture') &&
          faults[id]?.flagged == true &&
          faults[id]?.value?.isFinite == true) {
        return id;
      }
    }
    return null;
  }
}

String get currentBasis => valueBasis;
String get currentThresholds => thresholdBasis;

bool comparable(SwingSession a, SwingSession b) =>
    a.eligible &&
    b.eligible &&
    a.club != 'Club' &&
    a.club == b.club &&
    a.view != 'Unknown' &&
    a.view == b.view &&
    a.handedness == b.handedness;
const clubs = [
  'Club',
  'Driver',
  'Wood',
  'Hybrid',
  '2i',
  '3i',
  '4i',
  '5i',
  '6i',
  '7i',
  '8i',
  '9i',
  'PW',
  'GW',
  'SW',
  'LW'
];
const views = ['Unknown', 'Face-on', 'Down the line'];
