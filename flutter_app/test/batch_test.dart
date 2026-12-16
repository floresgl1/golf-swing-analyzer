import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_swing_analyzer/src/analysis/batch.dart';
import 'package:golf_swing_analyzer/src/analysis/measurement_basis.dart';
import 'package:golf_swing_analyzer/src/analysis/participant.dart';
import 'package:golf_swing_analyzer/src/analysis/reanalysis.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/services/clip_store.dart';
import 'package:golf_swing_analyzer/src/ui/batch_screen.dart';
import 'package:golf_swing_analyzer/src/ui/theme/app_theme.dart';

SwingSession revised(int i) => asRevision(
    SwingSession(
        timestamp: DateTime(2026, 12, 16),
        fps: 30,
        clipName: '$i.mp4',
        faults: const {},
        valueBasis: valueBasis,
        thresholdBasis: thresholdBasis,
        source: const {
          'review_v2': {
            'events': [3, 33, 43, 55]
          }
        }),
    id: 'report$i',
    recorded: DateTime(2026, 8, 24, 12, i),
    startMs: 14000,
    durationMs: 6000);

void main() {
  test(
      '22 videos processed serially with per-item failure isolation and durable resume',
      () async {
    final dir = await Directory.systemTemp.createTemp('rrbatch');
    addTearDown(() => dir.delete(recursive: true));
    final store = revisionStore(dir);
    final all = List.generate(22, (i) => i);
    final q = BatchQueue(all);
    int inflight = 0, peak = 0;
    await q.run((i) async {
      inflight++;
      if (inflight > peak) peak = inflight;
      try {
        if (i == 2) throw const FormatException('No swing');
        if (i == 7) throw StateError('Video unreadable');
        await store.append(revised(i));
      } finally {
        inflight--;
      }
    }, () {});
    expect(peak, 1);
    expect(q.done, 22);
    expect(q.saved, 20);
    expect(q.failures.keys, [2, 7]);
    final history = Revisions((await revisionStore(dir).load()).sessions);
    final remaining = all.where((i) => !alreadyUpdated(history.current(
        SwingSession(
            timestamp: DateTime(2026, 8, 24, 12, i),
            clipName: '$i.mp4',
            faults: const {}))));
    expect(remaining, [2, 7]);
  });
  test('Interrupted item stays pending', () async {
    final q = BatchQueue(List.generate(22, (i) => i));
    await q.run((i) async {
      if (i == 6) q.stopped = true;
      q.check();
    }, () {});
    expect(q.saved, 6);
    expect(q.pending.length, 16);
    expect(q.pending.first, 6);
    expect(q.failures, isEmpty);
  });
  test('Long and short clips, manual ranges and tail coverage', () {
    expect(windowsFor(24000, null).map((e) => e.start), [0, 8000, 12000]);
    expect(
        windowsFor(24000, revised(0)).single, (start: 14000, duration: 6000));
    for (final ms in [500, 12000, 12001, 23000, 60000]) {
      final windows = windowsFor(ms, null).toList();
      expect(windows.first.start, 0);
      expect(windows.last.start + windows.last.duration, ms);
      for (int i = 1; i < windows.length; i++) {
        expect(
            windows[i].start - windows[i - 1].start, lessThanOrEqualTo(8000));
      }
    }
  });
  testWidgets('One action for all 22, with optional skip on a small iPhone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: BatchScreen(
            participant: Participant.generate(),
            drills: const [],
            items: [
              for (int i = 0; i < 22; i++)
                (
                  id: 'report$i',
                  report: i == 0 ? revised(i) : null,
                  time: DateTime(2026),
                  clip: StoredClip(
                      name: '$i.mp4',
                      path: '/$i.mp4',
                      sizeBytes: 10,
                      modified: DateTime(2026))
                )
            ])));
    expect(find.text('22 saved videos'), findsOneWidget);
    expect(find.text('Start · 21 videos'), findsOneWidget);
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.text('Start · 22 videos'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
