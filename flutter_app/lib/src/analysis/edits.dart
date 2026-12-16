import 'faults.dart';
import 'measurement_basis.dart';
import 'reanalysis.dart';
import 'swing_history.dart';
import 'swing_phases.dart';
import 'tracking.dart';

/// Keep the original source identity and video time base on every edit.
/// Newly analyzed sessions may still have milliseconds before persistence.
SwingSession edited(SwingSession r,
    {String? view, String? club, List<int>? events}) {
  final data = r.toJson();
  final m = <String, dynamic>{...?r.review};
  if (r.clipName == null) throw const FormatException('No linked recording');
  m['source_id'] = r.sourceId ?? 'edit-${r.clipName}';
  m['recorded_us'] ??= DateTime.parse(data['timestamp']).microsecondsSinceEpoch;
  m['view'] = view ?? r.view;
  m['club'] = club ?? r.club;
  m['edited_at'] = DateTime.now().toUtc().toIso8601String();
  if (events != null) {
    if (!r.checked || r.frames == null || events.length != 4) {
      throw const FormatException('Reanalyze this video first.');
    }
    final f = r.frames!.toFeatures().map(usable).toList();
    final fps = r.fps!;
    final p = SwingPhases(
        takeaway: events[0],
        top: events[1],
        impact: events[2],
        finish: events[3]);
    if (p.takeaway < 0 ||
        p.finish >= f.length ||
        p.takeaway >= p.top ||
        p.top >= p.impact ||
        p.impact >= p.finish) {
      throw const FormatException(
          'Keep address, top, impact and finish in that order.');
    }
    final reason = implausibleSwing(p) ?? trackingIssue(f, p, fps);
    if (reason != null) {
      throw FormatException('Check the marked frames. $reason.');
    }
    final x = [for (final v in f) v.eyeX],
        y = [for (final v in f) v.eyeY],
        hx = [for (final v in f) v.hipX],
        hy = [for (final v in f) v.hipY],
        torso = [for (final v in f) v.torso];
    final updated = buildSession(
        head: detectHeadMovement(x, y, torso, p, fps: fps),
        pivot: detectReversePivot(x, hx, torso, p, fps: fps),
        extension: detectEarlyExtension(hy, torso, p, fps: fps),
        posture: detectLossOfPosture([
          for (final v in f) v.shoulderX
        ], [
          for (final v in f) v.shoulderY
        ], hx, hy, p, fps: fps),
        tempo: swingTempo(p, fps));
    data['faults'] = updated.toJson()['faults'];
    data['tempo_ratio'] = updated.tempoRatio;
    data['threshold_basis'] = thresholdBasis;
    m['automatic_events'] ??= r.marks;
    m['events'] = List<int>.of(events);
    m['manual'] = true;
    m['coverage'] = poseCoverage(f.sublist(p.takeaway, p.impact + 1));
  }
  data['review_v2'] = m;
  return SwingSession.fromJson(data);
}
