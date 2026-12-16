import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:share_plus/share_plus.dart';
import '../analysis/swing_history.dart';
import 'tempo_display.dart';

typedef ExportClip = ({String path, SwingSession report, int start});

List<String> exportArgs(
    List<ExportClip> clips, int duration, String png, String out) {
  final filters = [
    for (int i = 0; i < clips.length; i++)
      '[$i:v]setpts=PTS-STARTPTS,fps=30,scale=540:900:force_original_aspect_ratio=decrease,pad=540:996:(ow-iw)/2:0:color=0x0a1b17,setsar=1[v$i]',
    if (clips.length == 2) '[v0][v1]hstack=inputs=2:shortest=1[both]',
    '${clips.length == 2 ? "[both]" : "[v0]"}[${clips.length}:v]overlay=0:900[video]'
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

Future<void> exportReview(List<ExportClip> clips, int duration, Rect origin,
    bool Function() active) async {
  final temp = await Directory.systemTemp.createTemp('rr-share');
  try {
    final rec = ui.PictureRecorder(), canvas = Canvas(rec);
    for (final (i, c) in clips.indexed) {
      final p = TextPainter(
          text: TextSpan(
              text: 'RangeRep   /   Tempo  ${tempoLabel(c.report.tempoRatio)}',
              style: const TextStyle(
                  color: Color(0xffdcff78),
                  fontSize: 28,
                  fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr)
        ..layout(maxWidth: 530);
      p.paint(canvas, Offset(i * 540 + (540 - p.width) / 2, 28));
      p.dispose();
    }
    final picture = rec.endRecording();
    final image = await picture.toImage(540 * clips.length, 96);
    final png = File('${temp.path}/caption.png');
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    await png.writeAsBytes(bytes!.buffer.asUint8List());
    final out = File('${temp.path}/RangeRep.mp4');
    final session = await FFmpegKit.executeWithArguments(
        exportArgs(clips, duration, png.path, out.path));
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
