import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/analysis/tracking.dart';
import 'package:golf_swing_analyzer/src/ui/best_swing.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/comparison.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/pose_lines.dart';
import 'package:golf_swing_analyzer/src/ui/video_export.dart';
import 'package:golf_swing_analyzer/src/ui/swing_detail_screen.dart';
import 'motion_test.dart' show FakePlayback, sample;

SwingSession other({String view = 'Down the line'}) {
  final r = sample();
  return SwingSession.fromJson({
    ...r.toJson(),
    'clip_name': 'later.mp4',
    'review_v2': {
      ...r.review!,
      'view': view,
      'events': [12, 36, 51, 72],
      'source_start_ms': 4300
    }
  });
}

void main() {
  test('All markers coincide, pre-roll and finish padding keep natural speed',
      () {
    final a = sample(), b = other(), map = PhaseMap(a, b);
    expect(map.valid, isTrue);
    for (int i = 0; i < 4; i++) {
      expect(map.at(eventMs(a, i)), eventMs(b, i));
    }
    expect(map.at(map.a.first - 250), map.b.first - 250);
    expect(map.at(map.a.last + 200), map.b.last + 200);
    final inverse = PhaseMap(b, a);
    for (int t = 5000; t <= 7600; t += 9) {
      expect(inverse.at(map.at(t)), closeTo(t, 1));
      expect(map.at(t + 1), greaterThanOrEqualTo(map.at(t)));
    }
  });
  test(
      'Framing preserves hands at the edge and shares a pivot with one ankle missing',
      () {
    final a = sample(), b = other();
    for (final row in b.review!['joints']) {
      row[20] = -1;
      row[12] = 2;
    }
    final bodies = Body.pair([a, b]);
    expect(bodies[0].anchor, setupOf(a)!.hips);
    final f = Framing(bodies);
    for (final size in [
      const Size(375, 340),
      const Size(740, 320),
      const Size(155, 370)
    ]) {
      final rect = f.rect(1, size);
      final hand = rect.topLeft + joint(b, 40, 6)! * (rect.height / 640);
      expect((Offset.zero & size).contains(hand), isTrue);
      expect(rect, f.rect(0, size));
    }
  });
  test(
      'Local best survives reopening, excludes itself and mismatches, clears independently',
      () async {
    final dir = await Directory.systemTemp.createTemp('best');
    addTearDown(() => dir.delete(recursive: true));
    final best = BestSwing(dir), a = sample();
    await best.set(BestSwing.key(a));
    expect(await BestSwing(dir).read(), BestSwing.key(a));
    expect(canPair(a, a), isFalse);
    expect(canPair(a, other()), isTrue);
    expect(canPair(a, other(view: 'Face-on')), isFalse);
    await best.set(null);
    expect(await best.read(), isNull);
  });
  testWidgets(
      'Opening a compatible report starts in Ghost, allows dual footage and solo editing',
      (tester) async {
    final old = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = FakePlayback();
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() async {
      VideoPlayerPlatform.instance = old;
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: SwingDetailScreen(
            session: other(),
            reference: (path: 'demo.mp4', report: sample()),
            path: 'later.mp4',
            drills: const [],
            record: (_) {})));
    await tester.pumpAndSettle();
    expect(find.text('Share ghost video'), findsOneWidget);
    await tester.ensureVisible(find.text('Replay settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replay settings'));
    await tester.pumpAndSettle();
    expect(find.text('Phase sync'), findsOneWidget);
    for (final label in [
      'Both videos',
      'Phase sync',
      'Compare with best swing'
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      if (label == 'Both videos') {
        expect(
            tester
                .widget<FilterChip>(find.widgetWithText(FilterChip, label))
                .selected,
            isTrue);
      }
      if (label == 'Phase sync') {
        expect(find.text('Impact only'), findsOneWidget);
      }
    }
    expect(find.text('Adjust swing positions'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test(
      'Ghost export maps second clip to reference clock and preserves dual opacity',
      () {
    final a = sample(), b = other(), map = PhaseMap(a, b);
    final args = exportArgs([
      (path: 'a.mov', report: a, start: 5100),
      (path: 'b.mov', report: b, start: map.at(5100))
    ], 2400, 'overlay-%d.png', 'out.mp4',
        animated: true,
        phase: map,
        ghost: GhostExport(
            Framing(Body.pair([a, b])), Offset.zero, 1, .45, true, true));
    expect(args.join(' '), contains('colorchannelmixer=aa=0.45'));
    expect(args.join(' '), contains('setpts=\'if('));
    expect(args, contains('-an'));
    expect(args.join(' '), isNot(contains('hstack')));
  });
}
