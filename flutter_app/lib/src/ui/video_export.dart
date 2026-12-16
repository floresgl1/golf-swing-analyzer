import 'widgets/pose_lines.dart';
import '../analysis/reanalysis.dart';
import '../analysis/tracking.dart';
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:share_plus/share_plus.dart';
import '../analysis/swing_history.dart';
import 'tempo_display.dart';

typedef ExportClip = ({String path, SwingSession report, int start});

List<String> exportArgs(
    List<ExportClip> clips, int duration, String png, String out,
    {bool animated = false}) {
  final filters = [
    for (int i = 0; i < clips.length; i++)
      '[$i:v]setpts=PTS-STARTPTS,fps=30,scale=540:900:force_original_aspect_ratio=decrease,pad=540:996:(ow-iw)/2:0:color=0x0a1b17,setsar=1[v$i]',
    if (clips.length == 2) '[v0][v1]hstack=inputs=2:shortest=1[both]',
    '${clips.length == 2 ? "[both]" : "[v0]"}[${clips.length}:v]overlay=0:${animated ? 0 : 900}[video]'
  ];
  return [
    for (final clip in clips) ...[
      '-ss',
      '${clip.start / 1000}',
      '-t',
      '${duration / 1000}',
      '-i',
      clip.path
    ],
    if (animated) ...['-framerate', '30', '-start_number', '0'],
    '-i',
    png,
    '-filter_complex',
    filters.join(';'),
    '-map',
    '[video]',
    '-map_metadata',
    '-1',
    '-an',
    '-c:v',
    'mpeg4',
    '-q:v',
    '3',
    '-pix_fmt',
    'yuv420p',
    out
  ];
}

Future<void> exportReview(
    List<ExportClip> clips, int duration, Rect origin, bool Function() active,
    {bool bones = false, bool lines = false}) async {
  final temp = await Directory.systemTemp.createTemp('rr-share');
  try {
    final animated = (bones || lines) &&
        clips.any((c) => c.report.review?['joints'] != null);
    final png = File('${temp.path}/caption.png');
    final frames = animated ? (duration * 30 / 1000).ceil() : 1;
    for (int n = 0; n < frames; n++) {
      if (!active()) return;
      final rec = ui.PictureRecorder(), canvas = Canvas(rec);
      for (final (i, c) in clips.indexed) {
        final r = c.report;
        if (animated && r.review?['joints'] != null) {
          final w = (r.review!['width'] as num).toDouble(),
              h = (r.review!['height'] as num).toDouble();
          final scale = math.min(540 / w, 900 / h);
          canvas.save();
          canvas.translate(540 * i + (540 - w * scale) / 2, 0);
          final index =
              ((c.start - r.sourceStartMs + n * 1000 / 30) * r.fps! / 1000)
                  .round();
          PoseLines(r, index, bones, lines, color: i == 0 ? lime : blue)
              .paint(canvas, Size(w * scale, h * scale));
          canvas.restore();
        }
        final p = TextPainter(
            text: TextSpan(
                text:
                    'RangeRep   /   Tempo  ${tempoLabel(c.report.tempoRatio)}',
                style: TextStyle(
                    color: i == 0 ? lime : blue,
                    fontSize: 28,
                    fontWeight: FontWeight.w700)),
            textDirection: TextDirection.ltr)
          ..layout(maxWidth: 530);
        p.paint(
            canvas, Offset(i * 540 + (540 - p.width) / 2, animated ? 928 : 28));
        p.dispose();
      }
      final picture = rec.endRecording();
      final image =
          await picture.toImage(540 * clips.length, animated ? 996 : 96);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      await (animated ? File('${temp.path}/overlay-$n.png') : png)
          .writeAsBytes(bytes!.buffer.asUint8List());
    }
    final out = File('${temp.path}/RangeRep.mp4');
    final session = await FFmpegKit.executeWithArguments(exportArgs(clips,
        duration, animated ? '${temp.path}/overlay-%d.png' : png.path, out.path,
        animated: animated));
    if (!(await session.getReturnCode())!.isValueSuccess()) {
      throw StateError('Video export failed');
    }
    if (active()) {
      await Share.shareXFiles([XFile(out.path, mimeType: 'video/mp4')],
          sharePositionOrigin: origin);
    }
  } finally {
    await temp.delete(recursive: true);
  }
}
