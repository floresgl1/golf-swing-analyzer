import 'widgets/comparison.dart';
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

class GhostExport {
  final Framing fit;
  final Offset shift;
  final double zoom, opacity;
  final bool dual, rings;
  const GhostExport(
      this.fit, this.shift, this.zoom, this.opacity, this.dual, this.rings);
  static const size = Size.square(720);
  Rect rect(int i) => fit.rect(i, size,
      shift: i == 1 ? shift : Offset.zero, zoom: i == 1 ? zoom : 1);
}

List<String> exportArgs(
    List<ExportClip> clips, int duration, String png, String out,
    {bool animated = false, PhaseMap? phase, GhostExport? ghost}) {
  final start = clips.first.start;
  final secondLength =
      phase == null ? duration : phase.at(start + duration) - phase.at(start);
  String input(int i) {
    final warp = i == 1 && phase != null
        ? ",settb=AVTB,setpts='${phase.inverse(start)}/TB'"
        : "";
    return '[$i:v]setpts=PTS-STARTPTS$warp,fps=30';
  }

  final filters = <String>[];
  if (ghost != null) {
    filters.add('color=c=0x0a1b17:s=720x816:r=30:d=${duration / 1000}[bg]');
    for (int i = 0; i < (ghost.dual ? 2 : 1); i++) {
      final rect = ghost.rect(i);
      final alpha =
          i == 1 ? ',format=rgba,colorchannelmixer=aa=${ghost.opacity}' : '';
      final width = 2 * (rect.width / 2).round(),
          height = 2 * (rect.height / 2).round();
      if (width > 8192 || height > 8192) throw StateError('Zoom too large');
      filters.add('${input(i)},scale=$width:$height,setsar=1$alpha[v$i]');
      filters.add(
          '[${i == 0 ? "bg" : "layer0"}][v$i]overlay=${rect.left.round()}:${rect.top.round()}[layer$i]');
    }
    filters.add('[layer${ghost.dual ? 1 : 0}][2:v]overlay=0:0[video]');
  } else {
    for (int i = 0; i < clips.length; i++) {
      filters.add(
          '${input(i)},scale=540:900:force_original_aspect_ratio=decrease,pad=540:996:(ow-iw)/2:0:color=0x0a1b17,setsar=1[v$i]');
    }
    if (clips.length == 2) {
      filters.add('[v0][v1]hstack=inputs=2:shortest=1[both]');
    }
    filters.add(
        '${clips.length == 2 ? "[both]" : "[v0]"}[${clips.length}:v]overlay=0:${animated ? 0 : 900}[video]');
  }
  return [
    for (final (i, clip) in clips.indexed) ...[
      '-ss',
      '${clip.start / 1000}',
      '-t',
      '${(i == 1 ? secondLength : duration) / 1000}',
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
    {bool bones = false,
    bool lines = false,
    PhaseMap? phase,
    GhostExport? ghost}) async {
  final temp = await Directory.systemTemp.createTemp('rr-share');
  try {
    final animated = ghost != null ||
        (bones || lines) &&
            clips.any((c) => c.report.review?['joints'] != null);
    final png = File('${temp.path}/caption.png');
    final frames = animated ? (duration * 30 / 1000).ceil() : 1;
    for (int n = 0; n < frames; n++) {
      if (!active()) return;
      final rec = ui.PictureRecorder(), canvas = Canvas(rec);
      final time = clips.first.start + (n * 1000 / 30).round();
      final indexes = [
        for (final (i, c) in clips.indexed)
          (((i == 1 && phase != null
                          ? phase.at(time)
                          : c.start + time - clips.first.start) -
                      c.report.sourceStartMs) *
                  c.report.fps! /
                  1000)
              .round()
      ];
      if (ghost != null) {
        canvas.drawRect(const Rect.fromLTWH(0, 720, 720, 96),
            Paint()..color = const Color(0xff0a1b17));
      }
      for (final (i, c) in clips.indexed) {
        final r = c.report;
        if (animated && r.review?['joints'] != null) {
          final w = (r.review!['width'] as num).toDouble(),
              h = (r.review!['height'] as num).toDouble();
          final scale = math.min(540 / w, 900 / h);
          canvas.save();
          final rect = ghost?.rect(i) ??
              Rect.fromLTWH(
                  540 * i + (540 - w * scale) / 2, 0, w * scale, h * scale);
          if (ghost != null) canvas.clipRect(Offset.zero & GhostExport.size);
          canvas.translate(rect.left, rect.top);
          PoseLines(r, indexes[i], bones, lines && (ghost == null || i == 0),
                  color: i == 0
                      ? lime
                      : blue.withValues(alpha: ghost?.opacity ?? 1))
              .paint(canvas, rect.size);
          canvas.restore();
        }
        final column = ghost == null ? 540.0 : 360.0;
        final p = TextPainter(
            text: TextSpan(
                text:
                    'RangeRep   /   Tempo  ${tempoLabel(c.report.tempoRatio)}',
                style: TextStyle(
                    color: i == 0 ? lime : blue,
                    fontSize: ghost == null ? 28 : 21,
                    fontWeight: FontWeight.w700)),
            textDirection: TextDirection.ltr)
          ..layout(maxWidth: column - 10);
        p.paint(
            canvas,
            Offset(
                i * column + (column - p.width) / 2,
                ghost != null
                    ? 751
                    : animated
                        ? 928
                        : 28));
        p.dispose();
      }
      if (ghost != null && ghost.rings) {
        canvas.clipRect(Offset.zero & GhostExport.size);
        Differences(clips.map((c) => c.report).toList(), indexes, ghost.fit)
            .paint(canvas, GhostExport.size);
      }
      final picture = rec.endRecording();
      final image = await picture.toImage(
          ghost != null ? 720 : 540 * clips.length,
          ghost != null
              ? 816
              : animated
                  ? 996
                  : 96);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      await (animated ? File('${temp.path}/overlay-$n.png') : png)
          .writeAsBytes(bytes!.buffer.asUint8List());
    }
    final out = File('${temp.path}/RangeRep.mp4');
    final session = await FFmpegKit.executeWithArguments(exportArgs(clips,
        duration, animated ? '${temp.path}/overlay-%d.png' : png.path, out.path,
        animated: animated, phase: phase, ghost: ghost));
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
