import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_swing_analyzer/src/analysis/drill_recommender.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/ui/drill_demo.dart';
import 'package:golf_swing_analyzer/src/ui/practice.dart';
import 'package:golf_swing_analyzer/src/ui/theme/app_theme.dart';
import 'insights_test.dart' show rep;

void main() {
  final drills = parseDrillLibrary(
      jsonDecode(File('assets/drills.json').readAsStringSync()));
  test('All twelve lessons have distinct instructions and a miss', () {
    expect(drills.length, 12);
    expect(lessons.keys, unorderedEquals(drills.map((d) => d.id)));
    expect(lessons.values.map((l) => l.miss).toSet(), hasLength(12));
  });
  test('Monday resets weekly goal but preserves yesterday’s streak', () {
    final days = {'2026-12-12', '2026-12-13'};
    expect(practiceStats(days, DateTime(2026, 12, 14)), (week: 0, streak: 2));
    expect(practiceStats(days, DateTime(2026, 12, 15)), (week: 0, streak: 0));
  });
  test(
      'Comparison isolates first three unique matching reports after rehearsal',
      () {
    const focus = 'loss_of_posture';
    SwingSession swing(int i, {String club = '7i'}) => SwingSession.fromJson({
          ...rep(i, 2.9, club: club, tilt: i.toDouble()).toJson(),
          'targeting': focus
        });
    final start = DateTime(2026, 8, 24, 18, 4);
    final items = [
      swing(1),
      swing(2),
      swing(3),
      swing(4),
      swing(4),
      swing(5, club: 'Driver'),
      rep(6, 3),
      swing(7),
      swing(8),
      swing(9)
    ];
    final r = PracticeResult(items.reversed, start, focus);
    expect(r.ready, isTrue);
    expect(r.median(r.before, focus), 2);
    expect(r.median(r.after, focus), 7);
    expect(PracticeResult(items, start, focus, end: swing(8).timestamp).ready,
        isFalse);
    expect(PracticeResult(items, start, 'head_sway').after, isEmpty);
  });
  testWidgets(
      'Compact guided practice supports filters, playback, a miss and rep undo',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        theme: appTheme, home: PracticeScreen(drills: drills, record: (_) {})));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Home'), 150,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Home'))
            .selected,
        isTrue);
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start guided practice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start guided practice'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    await tester.tap(find.text('1×'));
    await tester.pump();
    await tester.ensureVisible(find.text('Common miss'));
    await tester.tap(find.text('Common miss'));
    await tester.pumpAndSettle();
    expect(find.text('0.5×'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -850));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add rep'));
    await tester.pump();
    expect(find.text('1 / 10 reps'), findsOneWidget);
    await tester.tap(find.byTooltip('Undo rep'));
    await tester.pump();
    expect(find.text('0 / 10 reps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
