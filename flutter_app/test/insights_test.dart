import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/analysis/tracking.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/comparison.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/review_player.dart';
import 'package:golf_swing_analyzer/src/ui/review_insights.dart';
import 'package:golf_swing_analyzer/src/ui/swing_detail_screen.dart';
import 'motion_test.dart' show sample, FakePlayback;

SwingSession rep(int minute, double tempo,
    {String club = '7i', double tilt = 5}) {
  final r = sample();
  return SwingSession.fromJson({
    ...r.toJson(),
    'timestamp': DateTime(2026, 8, 24, 18, minute).toIso8601String(),
    'tempo_ratio': tempo,
    'pose_coverage': .56,
    'clip_name': 'swing$minute.mp4',
    'faults': {
      'loss_of_posture': {'value': tilt, 'threshold': 12, 'flagged': false}
    },
    'review_v2': {...r.review!, 'club': club}
  });
}

void main() {
  testWidgets(
      'Narrow review keeps best and selected values under the correct headings',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: BestTable(rep(6, 2.9), rep(5, 1.8, tilt: 8)))));
    for (final pair in [
      ('Best', '+8°'),
      ('Selected', '+5°'),
      ('Best', '1.8 : 1'),
      ('Selected', '2.9 : 1')
    ]) {
      expect(tester.getTopRight(find.text(pair.$1)).dx,
          closeTo(tester.getTopRight(find.text(pair.$2)).dx, .01));
    }
    expect(tester.takeException(), isNull);
  });

  test(
      'Uses two consecutive sets of three distinct comparable recordings up to this report',
      () {
    final r = rep(6, 3);
    final history = [
      rep(7, 4),
      r,
      rep(5, 2.9),
      rep(5, 2.9),
      rep(4, 3.1),
      rep(3, 3.5),
      rep(2, 2.5),
      rep(1, 3, club: 'Driver')
    ];
    expect(consistency(r, history), contains('5 of 6'));
    final text = consistency(r, [...history, rep(0, 3)]);
    expect(text, contains('0.20, narrower than'));
    expect(text, contains('1.00'));
    expect(consistency(sample(), history), contains('Tag your club'));
  });
  test('Summary checks camera setup, missing tags, uncertainty and direction',
      () {
    final r = rep(6, 2.9), b = rep(5, 1.8, tilt: 8);
    expect(recap(r, b), contains('3° more forward'));
    expect(recap(r, sample()), contains('2.9 times'));
    expect(nextRep(r, sample()), contains('Edit tags'));
    expect(recap(rep(3, .5), b), contains('unclear'));
  });
  test('Off-center golfer stays centered even near the source boundary', () {
    final r = sample();
    for (final row in r.review!['joints']) {
      for (int j = 0; j < 26; j += 2) {
        row[j] -= 120;
      }
    }
    final fit = Framing(Body.pair([r, r]));
    final box = fit.rect(0, const Size.square(350));
    expect(box.left + fit.bodies.first.anchor.dx * box.height / 640,
        closeTo(175, .01));
  });
  testWidgets(
      'Ring tap explains blue wrist in camera coordinates, advanced settings start closed',
      (tester) async {
    final old = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = FakePlayback();
    addTearDown(() => VideoPlayerPlatform.instance = old);
    final a = rep(0, 2.9), b = rep(1, 3);
    for (final row in b.review!['joints']) {
      row[12] += 70;
    }
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: ReviewPlayer(
                    [(path: 'a', report: a), (path: 'b', report: b)],
                    initialGhost: true)))));
    await tester.pumpAndSettle();
    expect(find.text('Blue opacity'), findsNothing);
    final paint = find
        .byWidgetPredicate((w) => w is CustomPaint && w.painter is Differences);
    final painter = tester.widget<CustomPaint>(paint).painter! as Differences;
    final gap = painter.offsets(tester.getSize(paint)).single;
    expect(gap.direction, 'farther right');
    await tester.tapAt(tester.getTopLeft(paint) + gap.center);
    await tester.pumpAndSettle();
    expect(find.text('Wrist position'), findsOneWidget);
    expect(find.textContaining('farther right'), findsOneWidget);
    await tester.tap(find.text('Back to replay'));
    await tester.pumpAndSettle();
    expect(find.text('Wrist position'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('Review distinguishes the swing window from full clip coverage',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SwingDetailScreen(
            session: rep(6, 2.9), drills: const [], record: (_) {})));
    expect(find.textContaining('Swing tracking · 100%'), findsOneWidget);
    await tester.ensureVisible(find.text('Recording details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recording details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Full clip tracking · 56%'), findsOneWidget);
  });
}
