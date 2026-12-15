import 'dart:io';

import '../lib/src/services/beta_metrics.dart';

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp();
  try {
    final file = File('${temp.path}/opt');
    final events = <BetaEvent>[];
    final metrics = BetaMetrics((event) async {
      events.add(event);
    });
    await metrics.load(file);
    metrics.count(BetaEvent.started);
    assert(events.isEmpty);
    await metrics.setEnabled(true);
    for (final day in [1, 1, 2, 3]) {
      await metrics.load(file);
      metrics.count(BetaEvent.completed, today: DateTime(2026, 1, day));
    }
    assert(events.where((e) => e == BetaEvent.firstReport).length == 1);
    assert(events.where((e) => e == BetaEvent.returnDay).length == 1);
    await metrics.setEnabled(false);
    await metrics.load(file);
    metrics.count(BetaEvent.failed);
    assert(events.length == 6 && !metrics.enabled);
    print('Consent, restart, first report and return day passed');
  } finally {
    await temp.delete(recursive: true);
  }
}
