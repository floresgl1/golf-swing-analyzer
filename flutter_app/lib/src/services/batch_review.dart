import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import '../analysis/batch.dart';
import '../analysis/participant.dart';
import '../analysis/reanalysis.dart';
import '../analysis/swing_history.dart';
import '../analysis/tracking.dart';
import '../models/drill.dart';
import 'clip_store.dart';
import 'swing_analyzer.dart';

typedef Entry = ({
  SwingSession? report,
  StoredClip? clip,
  DateTime time,
  String id
});

/// Run the existing device pipeline, reading directly from retained clips.
/// No clip retention, seeking edits, or practice-session creation here.
Future<void> reviewVideo(
  Entry e, {
  required Participant participant,
  required List<Drill> drills,
  required String fallbackView,
  required String fallbackClub,
  required void Function() check,
  required void Function(int window, double fraction) progress,
  required Future<void> Function(SwingSession) save,
}) async {
  final clip = e.clip!;
  if (!await File(clip.path).exists()) {
    throw const FormatException('Video unavailable.');
  }
  final probe = await FFprobeKit.getMediaInformation(clip.path);
  final duration =
      double.tryParse(probe.getMediaInformation()?.getDuration() ?? '');
  if (duration == null || !duration.isFinite || duration <= 0) {
    throw const FormatException('Could not read video length.');
  }
  final prior = e.report;
  final analyzer = SwingAnalyzer(
      drills: drills,
      participantId: prior?.participantId ?? participant.id,
      captureSessionId: prior?.captureSessionId,
      handedness:
          prior?.handedness ?? participant.handedness ?? Handedness.right);
  final view = prior?.view ?? 'Unknown', club = prior?.club ?? 'Club';
  var reason = 'Select one complete swing.';
  try {
    for (final (index, w)
        in windowsFor((duration * 1000).round(), prior).indexed) {
      check();
      try {
        final analysis = await analyzer.analyze(clip.path,
            startMs: w.start,
            durationMs: w.duration,
            clipName: clip.name,
            view: view == 'Unknown' ? fallbackView : view,
            club: club == 'Club' ? fallbackClub : club,
            swingKind: prior?.swingKind ?? SwingKind.natural,
            targeting: prior?.targeting,
            calibrationFault: prior?.calibrationFault,
            onProgress: (stage, fraction) {
          check();
          progress(index + 1, fraction);
        });
        check();
        final revision = asRevision(analysis.session,
            id: e.id,
            recorded: e.time,
            startMs: w.start,
            durationMs: w.duration,
            automatic: prior?.sourceDurationMs == null ||
                prior?.review?['auto_window'] == true);
        await save(revision);
        return;
      } on SwingAnalysisException catch (error) {
        reason = error.reason ?? reason;
      }
    }
    throw FormatException(reason);
  } finally {
    try {
      await analyzer.dispose();
    } catch (_) {/* The saved result is already durable. */}
  }
}
