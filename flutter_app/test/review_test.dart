import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_swing_analyzer/src/analysis/measurement_basis.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_history.dart';
import 'package:golf_swing_analyzer/src/analysis/swing_phases.dart';
import 'package:golf_swing_analyzer/src/analysis/tracking.dart';
import 'package:golf_swing_analyzer/src/models/frame_features.dart';
import 'package:golf_swing_analyzer/src/ui/swing_detail_screen.dart';
import 'package:golf_swing_analyzer/src/ui/theme/app_theme.dart';
import 'package:golf_swing_analyzer/src/ui/progress.dart';
import 'package:golf_swing_analyzer/src/ui/widgets/review_player.dart';
import 'package:golf_swing_analyzer/src/ui/swings_screen.dart';
import 'package:golf_swing_analyzer/src/ui/video_export.dart';

SwingSession session(
        {String angle = 'Face-on',
        String club = '7i',
        bool old = false,
        SwingKind kind = SwingKind.natural}) =>
    SwingSession(
        timestamp: DateTime(2026, 8, 24),
        fps: 30,
        frameCount: 65,
        tempoRatio: 3,
        handedness: Handedness.right,
        swingKind: kind,
        valueBasis: old ? null : valueBasis,
        thresholdBasis: thresholdBasis,
        faults: {
          for (final id in faultIds)
            id: const FaultResult(value: .2, flagged: true, threshold: .13)
        },
        source: old
            ? {}
            : {
                'review_v2': {
                  'view': angle,
                  'club': club,
                  'events': [10, 40, 50, 60],
                  'coverage': .99
                }
              });
void main() {
  test('No report for known negative device captures', () {
    final labels = jsonDecode(File('../validation/device_corpus/labels.json')
        .readAsStringSync())['swings'] as List;
    final negatives = labels
        .where((e) => e['no_swing'] == true)
        .map((e) => e['timestamp'])
        .toSet();
    final seen = <String>{};
    int located = 0, coarse = 0;
    final passed = <String>[];
    for (final file in Directory('../tests/fixtures')
        .listSync()
        .whereType<File>()
        .where((e) => e.path.contains('device_corpus_'))) {
      for (final line
          in file.readAsLinesSync().where((l) => l.trim().isNotEmpty)) {
        final row = jsonDecode(line);
        if (row['frames'] == null) continue;
        final t = row['timestamp'] as String;
        if (!seen.add(t)) continue;
        final f = FrameSeries.fromJson(row['frames'])
            .toFeatures()
            .map(usable)
            .toList();
        final fps = (row['fps'] as num).toDouble();
        final p = detectPhases([for (final a in f) a.wristY],
            fps: fps,
            torso: [for (final a in f) a.torso],
            hipX: [for (final a in f) a.hipX]);
        final reason = implausibleSwing(p) ?? trackingIssue(f, p!, fps);
        if (reason == null) passed.add(t);
        final label = labels.where((x) => x['timestamp'] == t).firstOrNull;
        final start = label?['swing_start_s'] as num?;
        if (start != null) {
          coarse++;
          if (reason == null &&
              (p!.takeaway / fps - start).abs() <= 2 &&
              (p.top / fps - start).abs() <= 2) {
            located++;
          } else {
            debugPrint(
                'Miss $t · $reason · ${p?.takeaway} ${p?.top} ${p?.impact}');
          }
        }
      }
    }
    expect(seen, containsAll(negatives));
    debugPrint(
        'Coarse timing within 2 seconds: $located/$coarse, accepted ${passed.length}/${seen.length}');
    expect(located, greaterThanOrEqualTo(11));
    expect(passed.where(negatives.contains), isEmpty);
  });
  test('Missing camera pose at top blocks otherwise plausible swing', () {
    const p = SwingPhases(takeaway: 10, top: 40, impact: 50, finish: 60);
    final f = List.generate(
        65,
        (n) => FrameFeatures(
            eyeX: 1,
            eyeY: 2,
            shoulderX: 2,
            shoulderY: 2,
            hipX: 4,
            hipY: 6,
            torso: 50,
            wristY: n == 40 ? 30 : 90,
            poseConfidence: n < 5 ? 0 : 1));
    expect(trackingIssue(f, p, 30), isNull);
    expect(usable(f.first).wristY.isNaN, isTrue);
    f[40] = f.first;
    expect(trackingIssue(f, p, 30), isNotNull);
  });
  test('Recommendations respect capture angle, calibration and history version',
      () {
    final a = SwingSession.fromJson(jsonDecode(jsonEncode(session().toJson())));
    expect(a.focusId, 'head_sway');
    expect(session(angle: 'Down the line').focusId, 'loss_of_posture');
    expect(session(angle: 'Unknown').focusId, isNull);
    expect(session(old: true).focusId, isNull);
    expect(session(kind: SwingKind.calibration).focusId, isNull);
    expect(comparable(a, session()), isTrue);
    expect(comparable(a, session(club: '8i')), isFalse);
    expect(comparable(a, session(angle: 'Down the line')), isFalse);
    expect(eventMs(a, 2), 1667);
    expect(reading(a, 'head_sway'), '20.0%');
  });
  test('Only silent, metadata stripped video enters share sheet', () {
    final clip = (path: 'my file.mov', report: session(), start: 100);
    final args = exportArgs([clip, clip], 1700, 'overlay.png', 'share.mp4');
    expect(args, containsAll(['-an', '-map_metadata', '-1', 'my file.mov']));
    expect(args.join(' '), contains('hstack'));
  });
  testWidgets('Earlier reports, progress and comparison fit a compact phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final a = session(old: true);
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: SwingDetailScreen(session: a, drills: const [], record: (_) {})));
    expect(find.textContaining('Earlier analysis'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: Scaffold(body: ProgressCard([session(), session()], (_) {}))));
    expect(find.text('Tempo history'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: Compare([
          for (int i = 0; i < 2; i++)
            (time: a.timestamp, id: '$i', report: a, clip: null)
        ])));
    expect(tester.takeException(), isNull);
  });
}
