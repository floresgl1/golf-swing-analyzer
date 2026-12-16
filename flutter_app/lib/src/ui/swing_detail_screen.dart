import 'review_insights.dart';
export 'review_insights.dart' show reading;
import 'best_swing.dart';
import 'tags.dart';
import 'package:flutter/material.dart';
import '../analysis/drill_recommender.dart';
import '../analysis/swing_history.dart';
import '../analysis/tracking.dart';
import '../models/drill.dart';
import '../models/key_frame.dart';
import 'widgets/phase_montage.dart';
import 'widgets/review_player.dart';
import 'tempo_display.dart';

const explanations = {
  'head_sway':
      'Sideways movement of your head from setup to impact. In a face-on clip, watch where your head ends up relative to the setup line. Some movement is normal.',
  'reverse_pivot':
      'Head movement relative to your hips at the top. Positive is toward the target inferred from hip movement at the finish. That direction can be wrong, especially on a still finish.',
  'early_extension':
      'Vertical change in hip height from setup to impact. Positive means higher. One camera cannot infer movement toward the ball from height alone.',
  'loss_of_posture':
      'Change in the shoulder-to-hip angle from setup to impact. Positive means more upright. Check a down-the-line replay before changing posture.'
};

class SwingDetailScreen extends StatefulWidget {
  const SwingDetailScreen(
      {super.key,
      required this.session,
      required this.drills,
      required this.record,
      this.path,
      this.reference,
      this.fresh = false,
      this.history = const [],
      this.reanalyze,
      this.onSaved,
      this.readOnly = false,
      this.original,
      this.failed = false,
      this.stills,
      this.previous});
  final SwingSession session;
  final SwingSession? previous;
  final List<Drill> drills;
  final ValueChanged<String?> record;
  final String? path;
  final ReplaySource? reference;
  final bool fresh;
  final List<SwingSession> history;
  final VoidCallback? reanalyze;
  final ValueChanged<SwingSession>? onSaved;
  final bool readOnly;
  final SwingSession? original;
  final bool failed;
  final List<KeyFrame>? stills;
  @override
  State<SwingDetailScreen> createState() => _Detail();
}

class _Detail extends State<SwingDetailScreen> {
  ReplaySource? best;
  bool overlay = true;
  late List<SwingSession> history = widget.history;
  @override
  void initState() {
    super.initState();
    best = widget.reference;
    if (widget.fresh && current.eligible) {
      BestSwing.forNew(current).then((v) {
        if (mounted) {
          setState(() {
            history = v.history;
            best = v.best;
            if (best != null) player = GlobalKey<ReviewPlayerState>();
          });
        }
      });
    }
  }

  var player = GlobalKey<ReviewPlayerState>();
  late SwingSession current = widget.session;
  Future<void> save(SwingSession r) async {
    await saveRevision(r);
    if (!mounted) return;
    widget.onSaved?.call(r);
    setState(() {
      current = r;
      player = GlobalKey<ReviewPlayerState>();
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Positions saved and measurements recalculated.')));
  }

  void record(String? id) {
    final action = widget.record;
    Navigator.of(context).popUntil((route) => route.isFirst);
    action(id);
  }

  @override
  Widget build(BuildContext context) {
    final r = current, theme = Theme.of(context), c = theme.colorScheme;
    final focus = r.focusId;
    final paired =
        best != null && widget.path != null && canPair(best!.report, r);
    final reference = paired && overlay ? best!.report : null;
    final drill =
        focus == null ? null : drillsForFault(focus, widget.drills).firstOrNull;
    final coverage = r.review?['coverage'] as num?;
    final when = r.timestamp.toLocal(), prev = widget.previous;
    return Scaffold(
        appBar: AppBar(title: const Text('Swing review')),
        body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      '${MaterialLocalizations.of(context).formatMediumDate(when)}  ·  ${TimeOfDay.fromDateTime(when).format(context)}   ${r.setup}',
                      style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  if (widget.failed)
                    Text('Report could not be saved. Review it before leaving.',
                        style: TextStyle(color: c.error)),
                  if (!r.checked)
                    const Card(
                        child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(
                                'Earlier analysis · Tracking at key positions was not verified.'))),
                  if (widget.reanalyze != null || widget.original != null)
                    Wrap(spacing: 8, children: [
                      if (widget.reanalyze != null)
                        OutlinedButton.icon(
                            onPressed: widget.reanalyze,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Reanalyze')),
                      if (widget.original != null)
                        TextButton(
                            onPressed: () {
                              player.currentState?.pause();
                              Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                      builder: (_) => SwingDetailScreen(
                                          session: widget.original!,
                                          readOnly: true,
                                          path: widget.path,
                                          drills: widget.drills,
                                          record: widget.record)));
                            },
                            child: const Text('View original report'))
                    ]),
                  if (paired)
                    SwitchListTile(
                        title: const Text('Compare with best swing'),
                        subtitle: Text(overlay
                            ? 'Switch off to edit this swing. Check club and angle.'
                            : 'Show the saved reference in Ghost Mode.'),
                        value: overlay,
                        onChanged: (v) => setState(() {
                              overlay = v;
                              player = GlobalKey<ReviewPlayerState>();
                            })),
                  if (paired && overlay)
                    ReviewPlayer([best!, (path: widget.path!, report: r)],
                        key: player, best: true, initialGhost: true)
                  else if (widget.path != null)
                    ReviewPlayer([(path: widget.path!, report: r)],
                        key: player,
                        onEdit: widget.readOnly ||
                                widget.failed ||
                                r.clipName == null
                            ? null
                            : save)
                  else
                    const Text(
                        'Original video unavailable. Reanalysis requires the saved clip.'),
                  if (r.review?['manual'] == true)
                    const Text('Manually marked positions'),
                  if (widget.stills?.isNotEmpty == true &&
                      r.review?['manual'] != true)
                    ExpansionTile(
                        title: const Text('Key positions'),
                        children: [PhaseMontage(keyFrames: widget.stills!)]),
                  const SizedBox(height: 12),
                  Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                          color: c.primary,
                          borderRadius: BorderRadius.circular(20)),
                      child: DefaultTextStyle(
                          style: theme.textTheme.bodyMedium!
                              .copyWith(color: c.onPrimary),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (coverage != null)
                                  Text(
                                      'Swing tracking · ${(coverage * 100).round()}% of frames from takeaway to impact'),
                                Text('Tempo   ${tempoLabel(r.tempoRatio)}',
                                    style: theme.textTheme.headlineSmall!
                                        .copyWith(
                                            color: c.onPrimary,
                                            fontWeight: FontWeight.bold)),
                                if (r.eligible)
                                  Text(recap(r, reference))
                                else
                                  Text(reviewTiming(r.tempoRatio)
                                      ? 'Timing looks uncertain. Try filming one full swing.'
                                      : 'Backswing time divided by downswing time.'),
                                if (prev != null && comparable(prev, r))
                                  Text(
                                      'Previous swing   ${tempoLabel(prev.tempoRatio)}')
                              ]))),
                  if (reference != null) BestTable(r, reference),
                  const SizedBox(height: 16),
                  if (r.eligible) ...[
                    Text('Next rep', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 5),
                    Text(nextRep(r, reference)),
                  ] else
                    Text(r.swingKind == SwingKind.calibration
                        ? 'Calibration swing'
                        : 'Reanalyze the clip to see updated feedback.'),
                  if (drill != null)
                    Card(
                        child: ExpansionTile(
                            leading: const Icon(Icons.flag_outlined),
                            title: Text(drill.name),
                            subtitle:
                                Text('Try this drill · ${drill.difficulty}'),
                            childrenPadding: const EdgeInsets.all(16),
                            children: [
                          Text(drill.equipment),
                          Text(drill.description),
                          FilledButton(
                              onPressed: () => record(focus),
                              child: const Text('Film another rep'))
                        ])),
                  const SizedBox(height: 16),
                  if (r.eligible) ...[
                    Text('Tempo consistency',
                        style: theme.textTheme.titleMedium),
                    Text(consistency(r, history)),
                    const SizedBox(height: 16),
                  ],
                  Text('Measurements', style: theme.textTheme.titleLarge),
                  const Text(
                      'Distances are percentages of your torso length at setup. Tap a measurement for details.'),
                  if (r.checked)
                    Text(switch (r.view) {
                      'Down the line' =>
                        'Film face-on to measure head movement.',
                      'Face-on' =>
                        'Film down the line for hip rise and torso tilt.',
                      _ =>
                        'Choose a camera angle in Library → Edit tags to see movement estimates.'
                    }),
                  for (final id in faultIds)
                    if (r.faults.containsKey(id) &&
                        (!r.checked || r.supports(id)))
                      Card(
                          child: ExpansionTile(
                              title: Text(faultLabels[id]!),
                              subtitle: Text(reading(r, id),
                                  style: theme.textTheme.titleMedium
                                      ?.copyWith(color: c.primary)),
                              childrenPadding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 14),
                              children: [
                            Text(explanations[id]!),
                            if (r.checked &&
                                r.supports(id) &&
                                widget.path != null)
                              TextButton(
                                  onPressed: () {
                                    final state = player.currentState;
                                    if (state != null) {
                                      state
                                          .phase(id == 'reverse_pivot' ? 1 : 2);
                                      Scrollable.ensureVisible(state.context,
                                          duration: const Duration(
                                              milliseconds: 300));
                                    }
                                  },
                                  child: Text(id == 'reverse_pivot'
                                      ? 'Watch the top'
                                      : 'Watch impact')),
                            if (r.eligible &&
                                r.supports(id) &&
                                id != 'early_extension' &&
                                id != 'reverse_pivot' &&
                                r.faults[id]?.flagged == true)
                              for (final d
                                  in drillsForFault(id, widget.drills).take(1))
                                Text('${d.name} · ${d.description}')
                          ])),
                  FilledButton.icon(
                      onPressed: () => record(focus),
                      icon: const Icon(Icons.videocam),
                      label: const Text('Record another swing')),
                  ExpansionTile(
                      title: const Text('Recording details'),
                      children: [
                        Text([
                          if (r.fps != null) '${r.fps!.toStringAsFixed(1)} fps',
                          if (r.frameCount != null) '${r.frameCount} frames',
                          if (r.poseCoverageFraction != null)
                            'Full clip tracking · ${(100 * r.poseCoverageFraction!).round()}% of all frames, including time before and after the swing',
                          if (r.handedness != null) r.handedness!.name,
                          if (r.appVersion != null)
                            'Analyzed with ${r.appVersion}',
                          if (r.clipName != null) r.clipName!
                        ].join(' · '))
                      ])
                ])));
  }
}
