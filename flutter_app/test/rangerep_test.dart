import 'package:golf_swing_analyzer/src/ui/home_shell.dart';
import 'package:golf_swing_analyzer/src/analysis/participant.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golf_swing_analyzer/src/ui/tempo_display.dart';
import 'package:golf_swing_analyzer/src/ui/swings_screen.dart';
import 'package:golf_swing_analyzer/src/ui/theme/app_theme.dart';
import 'package:golf_swing_analyzer/src/models/drill.dart';
import 'package:golf_swing_analyzer/src/services/corpus_export.dart';

void main() {
  test('Uncertain historical readings are not interpreted as good swings', () {
    for (final v in [null, double.nan, double.infinity, 0.0, 0.1, 0.2, 5.6]) {
      expect(tempoLabel(v), 'Check timing');
    }
    expect(tempoLabel(1.8), '1.8 : 1');
    expect(mimeTypeForCorpusFile('export.zip'), 'application/zip');
  });
  testWidgets('Practice carries the selected focus into recording',
      (tester) async {
    String? target;
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: PracticeScreen(drills: const [
          Drill(
              id: 'demo',
              name: 'My drill',
              fault: 'head_sway',
              description: 'Instructions',
              difficulty: 'beginner',
              equipment: 'None')
        ], record: (id) => target = id)));
    await tester.tap(find.text('Start guided practice'));
    await tester.pumpAndSettle();
    expect(find.text('My drill'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -1000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record with this focus'));
    await tester.pumpAndSettle();
    expect(target, 'head_sway');
  });

  testWidgets('Five tabs and gallery fallback fit a compact phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: HomeShell(
            drills: const [],
            cameras: const [],
            participant: Participant.generate().copyWith(onboardingShown: true),
            participantStore: null,
            captureSession: CaptureSession.start())));
    for (final tab in ['Record', 'Practice', 'Library', 'Settings', 'Home']) {
      await tester.tap(find.text(tab).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      if (tab == 'Record') expect(find.text('Import video'), findsOneWidget);
      if (tab == 'Settings') expect(find.text('Playing hand'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
