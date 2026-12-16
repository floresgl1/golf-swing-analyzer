import 'package:flutter/material.dart';
import '../analysis/tracking.dart';
import '../analysis/swing_history.dart';
import 'tempo_display.dart';

class ProgressCard extends StatelessWidget {
  const ProgressCard(this.history, this.open, {super.key});
  final List<SwingSession> history;
  final ValueChanged<SwingSession> open;
  @override
  Widget build(BuildContext context) {
    final recent = history
        .where((r) => comparable(r, r) && !reviewTiming(r.tempoRatio))
        .firstOrNull;
    if (recent == null) {
      return const Card(
          child: ListTile(
              leading: Icon(Icons.show_chart),
              title: Text('Track tempo over time'),
              subtitle: Text(
                  'Tag the club and angle on two new swings to compare them here.')));
    }
    final series = history
        .where((r) => comparable(r, recent) && !reviewTiming(r.tempoRatio))
        .take(8)
        .toList()
        .reversed
        .toList();
    final theme = Theme.of(context);
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Tempo history', style: theme.textTheme.titleMedium),
              Text('${recent.setup} · oldest to newest'),
              if (series.length == 1)
                const Text('Film another swing with this setup to see a trend.')
              else ...[
                const SizedBox(height: 12),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (final r in series)
                    Expanded(
                        child: InkWell(
                            onTap: () => open(r),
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
                const Text(
                    'Backswing ÷ downswing. Tap a bar to review that swing.')
              ]
            ])));
  }
}
