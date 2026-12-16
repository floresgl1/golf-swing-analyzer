import 'package:flutter/material.dart';
import '../analysis/tracking.dart';
import '../analysis/swing_history.dart';
import 'tempo_display.dart';

class ProgressCard extends StatefulWidget {
  const ProgressCard(this.history, this.open, {super.key});
  final List<SwingSession> history;
  final ValueChanged<SwingSession> open;
  @override
  State<ProgressCard> createState() => _Progress();
}

class _Progress extends State<ProgressCard> {
  String filter = 'Club';
  @override
  Widget build(BuildContext context) {
    final history = widget.history;
    final usable = history
        .where((r) => r.eligible && !reviewTiming(r.tempoRatio))
        .toList();
    if (usable.isEmpty) {
      return const Card(
          child: ListTile(
              leading: Icon(Icons.show_chart),
              title: Text('Track tempo over time'),
              subtitle: Text('Record or reanalyze a full swing to start.')));
    }
    final options = {'Club', for (final r in usable) r.club};
    final club = options.contains(filter) ? filter : 'Club';
    final filtered =
        usable.where((r) => club == 'Club' || r.club == club).toList();
    final recent = filtered.first;
    final series = filtered.take(8).toList().reversed.toList();
    final ratios = series.map((r) => r.tempoRatio!).toList()..sort();
    final median =
        (ratios[(ratios.length - 1) ~/ 2] + ratios[ratios.length ~/ 2]) / 2;
    final date = DateUtils.dateOnly(recent.timestamp.toLocal());
    final last = filtered
        .where((r) => recent.captureSessionId == null
            ? DateUtils.isSameDay(r.timestamp.toLocal(), date)
            : r.captureSessionId == recent.captureSessionId)
        .toList();
    final coverage =
        last.map((r) => r.review?['coverage']).whereType<num>().toList();
    final counts = <String, int>{};
    for (final r in series) {
      if (r.focusId case final id?) counts[id] = (counts[id] ?? 0) + 1;
    }
    final focus = counts.keys.isEmpty
        ? null
        : counts.keys.reduce((a, b) => counts[a]! >= counts[b]! ? a : b);
    final theme = Theme.of(context);
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text('Tempo history',
                        style: theme.textTheme.titleMedium)),
                DropdownButton<String>(
                    value: club,
                    items: [
                      for (final v in options)
                        DropdownMenuItem(
                            value: v,
                            child: Text(v == 'Club' ? 'All clubs' : v))
                    ],
                    onChanged: (v) => setState(() => filter = v!))
              ]),
              Text(
                  'Median ${median.toStringAsFixed(1)} : 1 · ${series.length} swings'),
              if (series.length > 1) ...[
                const SizedBox(height: 12),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (final r in series)
                    Expanded(
                        child: InkWell(
                            onTap: () => widget.open(r),
                            child: Column(children: [
                              FittedBox(
                                  child:
                                      Text(r.tempoRatio!.toStringAsFixed(1))),
                              Container(
                                  height: r.tempoRatio! * 14,
                                  width: 14,
                                  decoration: BoxDecoration(
                                      color: r == recent
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.secondary,
                                      borderRadius: BorderRadius.circular(6)))
                            ])))
                ]),
                const SizedBox(height: 8),
                const Text('Oldest to newest · Tap a bar to replay')
              ],
              const Divider(height: 26),
              Text(
                  'Latest session · ${MaterialLocalizations.of(context).formatMediumDate(date)}',
                  style: theme.textTheme.titleMedium),
              Text(
                  '${last.length} timed swings${coverage.isEmpty ? "" : " · ${(100 * coverage.reduce((a, b) => a + b) / coverage.length).round()}% average tracking from takeaway to impact"}'),
              if (focus != null)
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.flag_outlined),
                    title: Text('Review ${faultLabels[focus]!.toLowerCase()}'),
                    subtitle: Text(
                        'Flagged in ${counts[focus]} of ${series.where((r) => r.supports(focus)).length} recent swings from this angle. Tap for a drill.'),
                    onTap: () => widget
                        .open(series.lastWhere((r) => r.focusId == focus)))
            ])));
  }
}
