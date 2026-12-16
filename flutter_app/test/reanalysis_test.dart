import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_swing_analyzer/src/analysis/reanalysis.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history_store.dart';
import 'package:golf_swing_analyzer/src/analysis/measurement_basis.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/review_player.dart';
import 'package:golf_swing_analyzer/src/ui/swing_detail_screen.dart';

void main() {
  const name = 'swing_20260824_184949.mp4';
  final time = DateTime(2026, 8, 24, 18, 50);
  final original = SwingSession(
      timestamp: time, clipName: name, tempoRatio: 1.8, faults: const {});
  final id = historyId(original, 0);
  SwingSession revision(double tempo, {String? key, int start = 12000}) =>
      asRevision(
          SwingSession(
              timestamp: DateTime(2026, 12, 16),
              clipName: name,
              tempoRatio: tempo,
              faults: const {},
              fps: 30,
              valueBasis: valueBasis,
              source: const {
                'review_v2': {
                  'events': [15, 45, 55, 70],
                  'view': 'Face-on',
                  'club': '7i'
                }
              }),
          id: key ?? id,
          recorded: time,
          startMs: start,
          durationMs: 5000);
  test('Repeated analysis keeps one row and does not alter capture or video',
      () async {
    final dir = await Directory.systemTemp.createTemp('reanalysis');
    addTearDown(() => dir.delete(recursive: true));
    final video = File('${dir.path}/$name')..writeAsBytesSync([5, 8, 2]);
    final history = SwingHistoryStore(File('${dir.path}/swing_history.jsonl'));
    await history.append(original);
    final prior = await history.file.readAsBytes();
    final store = revisionStore(dir);
    await store.append(revision(2.2));
    await store.append(revision(2.7));
    final revisions = Revisions((await store.load()).sessions);
    final first = (await history.load()).sessions.single;
    expect(first.tempoRatio, 1.8);
    expect(historyId(first, 0), id);
    final current = revisions.current(first);
    expect(current.tempoRatio, 2.7);
    expect(current.timestamp, time);
    expect(current.sourceStartMs, 12000);
    expect(eventMs(current, 0), 12500);
    expect(eventMs(current, 2), 13833);
    expect(revisions.videos, isEmpty);
    expect(await history.file.readAsBytes(), prior);
    expect(await video.readAsBytes(), [5, 8, 2]);
  });
  test('Video-only clips keep their identity and unrelated reports stay intact',
      () {
    final index = Revisions([revision(2.0, key: name), revision(3, key: name)]);
    expect(index.videos.values.single.tempoRatio, 3);
    expect(index.current(original), same(original));
    expect(() => revision(2, start: -1), throwsArgumentError);
  });
  testWidgets('A retained report can be reopened without a video',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SwingDetailScreen(
            session: revision(2),
            original: original,
            drills: const [],
            record: (_) {})));
    expect(find.text('Reanalyze'), findsNothing);
    await tester.tap(find.text('View original report'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Earlier analysis'), findsOneWidget);
    expect(find.textContaining('Original video unavailable'), findsOneWidget);
  });
}
