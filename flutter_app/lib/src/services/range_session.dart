import 'dart:io';
import 'dart:ui';
import 'dart:math' as math;
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:path_provider/path_provider.dart';
import '../analysis/swing_history.dart';
import '../analysis/swing_history_store.dart';
import '../analysis/tracking.dart';
import '../ui/tempo_display.dart';
import 'beta_metrics.dart';
import 'swing_analyzer.dart';
import 'clip_store.dart';
import 'retry_notes.dart';

/// Address is a readiness heuristic, independent of camera rotation. Require
/// full-body landmarks, hands together near hip level and a steady hold.
typedef Stance = ({Offset hips, Offset hands, double height});
Stance? address(Map<PoseLandmarkType, PoseLandmark> points) {
  const keys = [
    PoseLandmarkType.nose,
    PoseLandmarkType.leftAnkle,
    PoseLandmarkType.rightAnkle,
    PoseLandmarkType.leftHip,
    PoseLandmarkType.rightHip,
    PoseLandmarkType.leftWrist,
    PoseLandmarkType.rightWrist,
    PoseLandmarkType.leftShoulder,
    PoseLandmarkType.rightShoulder
  ];
  if (keys.any((k) => (points[k]?.likelihood ?? 0) < .65)) return null;
  final p = keys.map((k) => Offset(points[k]!.x, points[k]!.y)).toList();
  if (p.any((v) => !v.isFinite)) return null;
  final axis = (p[1] + p[2]) / 2 - p[0],
      hips = (p[3] + p[4]) / 2,
      hands = (p[5] + p[6]) / 2;
  final h = axis.distance;
  if (h < 120 || (p[5] - p[6]).distance > h * .18) return null;
  final d = hands - hips;
  final depth = (d.dx * axis.dx + d.dy * axis.dy) / (h * h);
  if (depth < -.05 || depth > .32 || d.distance > h * .43) return null;
  return (hips: hips, hands: hands, height: h);
}

class ReadyHold {
  Stance? _anchor;
  int _since = 0, _last = 0;
  bool update(Stance? s, int ms) {
    final a = _anchor;
    if (s == null ||
        a == null ||
        ms - _last > 650 ||
        (a.hips - s.hips).distance > a.height * .055 ||
        (a.hands - s.hands).distance > a.height * .075 ||
        (s.height - a.height).abs() > a.height * .12) {
      _since = ms;
      _anchor = s;
    }
    _last = ms;
    return s != null && ms - _since >= 1050;
  }
}

typedef Cut = ({int first, int end});
Cut? swingCut(SwingSession s) {
  if (!s.checked || s.frames == null) return null;
  final count = s.frames!.frameCount, pad = (s.fps! * .55).ceil();
  final first = math.max(0, s.marks.first - pad),
      end = math.min(count, s.marks.last + pad + 1);
  if (first >= end || s.marks.last >= end || end - first >= count) return null;
  return (first: first, end: end);
}

SwingSession linkCapture(SwingSession r, String name, Cut? cut) {
  final data = r.toJson()..['clip_name'] = name;
  if (cut != null) {
    final rows = r.frames!.toFeatures().sublist(cut.first, cut.end);
    final joints = r.review!['joints'];
    data['frame_count'] = rows.length;
    data['frames'] = FrameSeries.fromFeatures(rows).toJson();
    data['pose_coverage'] = poseCoverage(rows);
    data['review_v2'] = {
      ...r.review!,
      'events': [for (final f in r.marks) f - cut.first],
      if (joints is List) 'joints': joints.sublist(cut.first, cut.end)
    };
  }
  return SwingSession.fromJson(data);
}

List<String> trimCommand(String path, String out, Cut cut, double fps) => [
      '-i',
      path,
      '-map',
      '0:v:0',
      '-an',
      '-map_metadata',
      '-1',
      '-vf',
      'trim=start_frame=${cut.first}:end_frame=${cut.end},setpts=N/($fps*TB)',
      '-r',
      '$fps',
      '-c:v',
      'mpeg4',
      '-q:v',
      '2',
      '-pix_fmt',
      'yuv420p',
      out
    ];

String feedback(SwingSession s) {
  if (reviewTiming(s.tempoRatio)) return 'Check the timing markers in Library.';
  final tempo = 'Tempo ${s.tempoRatio!.toStringAsFixed(1)} to one.';
  final tilt = s.faults['loss_of_posture']?.value;
  final sway = s.faults['head_sway']?.value;
  if (s.supports('loss_of_posture') && tilt != null && tilt.isFinite) {
    return '$tempo ${tilt.round() == 0 ? 'Torso tilt stayed close to setup.' : 'Torso about ${tilt.round().abs()} degrees more ${tilt > 0 ? "upright" : "forward"} at estimated impact.'}';
  }
  if (s.supports('head_sway') && sway != null && sway.isFinite) {
    return '$tempo Head shift about ${(100 * sway.abs()).round()} percent of torso length.';
  }
  return '$tempo Check your finish in the replay.';
}

Future<({bool ok, SwingSession? report, String message})> saveRangeRep(File raw,
    SwingAnalyzer analyzer, String view, String club, String? focus) async {
  final store = await ClipStore.forApp();
  final dir = await getApplicationDocumentsDirectory();
  BetaMetrics.instance.count(BetaEvent.started);
  late SwingSession r;
  try {
    r = (await analyzer.analyze(raw.path,
            view: view, club: club, targeting: focus, durationMs: 7000))
        .session;
  } on SwingAnalysisException catch (e) {
    BetaMetrics.instance.count(BetaEvent.failed);
    final clip = await store.retain(raw.path);
    if (clip == null) throw const FileSystemException("Recording missing");
    await (await RetryNotes.local()).set(clip.name, e.reason ?? e.message);
    return (
      ok: false,
      report: null,
      message:
          'Clip saved for review. Keep your whole swing in frame and swing after the cue.'
    );
  } catch (_) {
    BetaMetrics.instance.count(BetaEvent.failed);
    await store.retain(raw.path);
    rethrow;
  }
  final cut = swingCut(r);
  final trimmed = File('${raw.path}.range.mp4');
  var output = raw;
  if (cut != null) {
    try {
      final session = await FFmpegKit.executeWithArguments(
          trimCommand(raw.path, trimmed.path, cut, r.fps!));
      if ((await session.getReturnCode())?.isValueSuccess() == true) {
        final info = (await FFprobeKit.getMediaInformation(trimmed.path))
            .getMediaInformation();
        final frames = info?.getStreams().first.getStringProperty('nb_frames');
        if (int.tryParse(frames ?? '') == cut.end - cut.first) {
          r = linkCapture(r, 'pending', cut);
          output = trimmed;
        }
      }
    } catch (_) {
      /* Keep the full-length capture if a trim cannot be verified. */
    }
  }
  final clip = await store.retain(output.path);
  if (clip == null) throw const FileSystemException("Recording missing");
  try {
    r = linkCapture(r, clip.name, null);
    await SwingHistoryStore(File('${dir.path}/swing_history.jsonl'),
            legacyFile: File('${dir.path}/swing_history.json'),
            participantId: analyzer.participantId)
        .append(r);
  } finally {
    for (final temp in [raw, trimmed]) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }
  BetaMetrics.instance.count(BetaEvent.completed);
  return (ok: true, report: r, message: feedback(r));
}
