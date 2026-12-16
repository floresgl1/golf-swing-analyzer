import 'package:flutter/material.dart';
import '../analysis/swing_history.dart';
import '../analysis/tracking.dart';
import 'tempo_display.dart';
import 'widgets/pose_lines.dart' show blue, lime;

double? measure(SwingSession r, String id) {
  final x = r.faults[id]?.value;
  return x != null && x.isFinite && r.supports(id) ? x : null;
}

/// Only use the selected swing and earlier recordings. Edits replace their
/// original clip and cannot count as another repetition.
String consistency(SwingSession current, Iterable<SwingSession> history) {
  if (!comparable(current, current)) {
    return 'Tag your club and camera angle to track tempo consistency.';
  }
  if (reviewTiming(current.tempoRatio)) {
    return 'Check the timing markers before comparing tempo.';
  }
  final prior = history
      .where((r) =>
          r.timestamp.isBefore(current.timestamp) &&
          comparable(current, r) &&
          !reviewTiming(r.tempoRatio))
      .toList()
    ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  final seen = <String>{};
  final ratios = [current, ...prior]
      .where((r) => seen.add(r.clipName ?? r.timestamp.toIso8601String()))
      .take(6)
      .map((r) => r.tempoRatio!)
      .toList();
  if (ratios.length < 6) {
    return '${ratios.length} of 6 timed swings with this club and angle. After six, you can compare two sets of three.';
  }
  int spread(int i) {
    final values = ratios.sublist(i, i + 3)..sort();
    return ((values.last - values.first) * 100).round();
  }

  final now = spread(0), before = spread(3);
  final change = now < before
      ? 'narrower than'
      : now > before
          ? 'wider than'
          : 'the same as';
  return 'Your last three tempo ratios had a spread of ${(now / 100).toStringAsFixed(2)}, $change the previous three (${(before / 100).toStringAsFixed(2)}). Smaller spreads mean more consistent timing.';
}

String recap(SwingSession r, SwingSession? best) {
  if (reviewTiming(r.tempoRatio)) {
    return 'The timing is unclear. Check the top and impact frames.';
  }
  final ratio = r.tempoRatio!.toStringAsFixed(1);
  if (best != null && comparable(r, best) && !reviewTiming(best.tempoRatio)) {
    final change =
        (r.tempoRatio! * 10).round() - (best.tempoRatio! * 10).round();
    final tempo = change == 0
        ? 'Your tempo matches your best swing to one decimal place.'
        : 'Your backswing took a ${change > 0 ? "larger" : "smaller"} share of the time from takeaway to impact than in your best recording.';
    final x = measure(r, 'loss_of_posture'),
        y = measure(best, 'loss_of_posture');
    if (x != null && y != null && x.round() != y.round()) {
      final d = x.round() - y.round();
      return '$tempo Your change in torso tilt was ${d.abs()}° more ${d > 0 ? "upright" : "forward"} relative to setup.';
    }
    final a = measure(r, 'head_sway'), b = measure(best, 'head_sway');
    if (a != null && b != null && (a * 1000).round() != (b * 1000).round()) {
      return '$tempo Your head shifted ${a > b ? "more" : "less"} sideways from setup to impact.';
    }
    return tempo;
  }
  final tilt = measure(r, 'loss_of_posture');
  final movement = tilt == null || tilt.round() == 0
      ? ''
      : ' At estimated impact, your torso was ${tilt.round().abs()}° more ${tilt > 0 ? "upright" : "tilted forward"} than at setup.';
  return 'Your backswing lasted $ratio times as long as your downswing.$movement';
}

String nextRep(SwingSession r, SwingSession? best) {
  if (reviewTiming(r.tempoRatio)) {
    return 'Check the phase markers, then film one full swing with your hands and feet in view.';
  }
  if (r.view == 'Unknown') {
    return 'Choose the camera angle in Library → Edit tags before reviewing movement.';
  }
  if (best != null && !comparable(r, best)) {
    return 'Check that both clips use the same club and angle. Add missing tags in Library → Edit tags.';
  }
  if (r.focusId != null) {
    return 'Review ${faultLabels[r.focusId]!.toLowerCase()} in the replay. Compare the same position again on the next rep before changing technique.';
  }
  if (best != null && !reviewTiming(best.tempoRatio)) {
    return 'Play both swings from address to impact. Repeat your best swing’s rhythm for three reps with the same club.';
  }
  return 'Keep the same camera position and club. Film three swings with a steady rhythm and compare their tempo ratios.';
}

class BestTable extends StatelessWidget {
  final SwingSession selected, best;
  const BestTable(this.selected, this.best, {super.key});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    Widget row(String name, String a, String b) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(flex: 4, child: Text(name)),
          Expanded(
              flex: 3,
              child: Text(a,
                  textAlign: TextAlign.right,
                  style: theme.titleSmall?.copyWith(color: lime))),
          Expanded(
              flex: 3,
              child: Text(b,
                  textAlign: TextAlign.right,
                  style: theme.titleSmall?.copyWith(color: blue)))
        ]));
    return Card(
        margin: const EdgeInsets.only(top: 12),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              row('Measure', 'Best', 'Selected'),
              const Divider(),
              row('Tempo', tempoLabel(best.tempoRatio),
                  tempoLabel(selected.tempoRatio)),
              for (final id in faultIds)
                if (selected.supports(id) &&
                    best.supports(id) &&
                    (measure(selected, id) != null ||
                        measure(best, id) != null))
                  row(faultLabels[id]!, reading(best, id),
                      reading(selected, id)),
              if (!comparable(selected, best))
                const Text(
                    'Club or angle unconfirmed. Treat these as individual readings.'),
            ])));
  }
}

String reading(SwingSession r, String id) {
  if (r.checked && !r.supports(id)) {
    return id == 'head_sway' || id == 'reverse_pivot'
        ? 'Needs face-on'
        : 'Needs down the line';
  }
  final x = r.faults[id]?.value;
  if (x == null || !x.isFinite) return 'Unavailable';
  final sign = x > 0 && id != 'head_sway' ? '+' : '';
  return id == 'loss_of_posture'
      ? '$sign${x.round()}°'
      : '$sign${(x * 100).toStringAsFixed(1)}%';
}
