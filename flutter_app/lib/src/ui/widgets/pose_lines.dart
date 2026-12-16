import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../analysis/swing_history.dart';
import '../../analysis/tracking.dart';

const lime = Color(0xffdcff78), blue = Color(0xff56caff);

/// Joints are in the upright extracted JPEG's pixels. Never interpolate an
/// occluded landmark. Suppress a one-frame jump only when both neighbors agree.
Offset? joint(SwingSession r, int frame, int j) {
  final meta = r.review;
  final data = meta?['joints'];
  if (data is! List) return null;
  Offset? raw(int t) {
    if (t < 0 || t >= data.length) return null;
    final row = data[t];
    if (row is! List || row.length < 2 * j + 2) return null;
    final x = row[2 * j], y = row[2 * j + 1];
    if (x is! num ||
        y is! num ||
        !x.isFinite ||
        !y.isFinite ||
        x < 0 ||
        y < 0 ||
        x > meta!['width'] ||
        y > meta['height']) {
      return null;
    }
    return Offset(x.toDouble(), y.toDouble());
  }

  final p = raw(frame);
  if (p == null) return null;
  final a = raw(frame - 1), b = raw(frame + 1);
  if (a == null || b == null) return p;
  final h = (meta!['height'] as num).toDouble();
  if ((a - b).distance < h * .045 && (p - (a + b) / 2).distance > h * .12) {
    return null;
  }
  if ((a - p).distance < h * .04 && (b - p).distance < h * .04) {
    return (a + p * 4 + b) / 6;
  }
  return p;
}

class Setup {
  final Offset hips;
  final double height;
  const Setup(this.hips, this.height);
}

Setup? setupOf(SwingSession r) {
  if (!r.checked) return null;
  final t = r.marks.first;
  final l = joint(r, t, 2),
      right = joint(r, t, 3),
      nose = joint(r, t, 12),
      a = joint(r, t, 10),
      b = joint(r, t, 11);
  if (l == null || right == null) {
    return null;
  }
  final shoulders =
      [joint(r, t, 0), joint(r, t, 1)].whereType<Offset>().toList();
  final hips = (l + right) / 2;
  if (shoulders.isEmpty && (nose == null || a == null && b == null)) {
    return null;
  }
  final height = nose != null && (a != null || b != null)
      ? math.max(a?.dy ?? 0.0, b?.dy ?? 0.0) - nose.dy
      : (hips - shoulders.reduce((x, y) => x + y) / shoulders.length.toDouble())
              .distance *
          3.3;
  if (height < r.review!['height'] * .15) return null;
  return Setup((l + right) / 2, height);
}

class PoseLines extends CustomPainter {
  PoseLines(this.r, this.frame, this.bones, this.lines, {this.color = lime});
  final SwingSession r;
  final int frame;
  final bool bones, lines;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final m = r.review;
    if (m == null || m['joints'] == null) return;
    final w = m['width'] as int, h = m['height'] as int;
    if (((w / h) / (size.width / size.height) - 1).abs() > .05) return;
    Offset? point(int t, int j) {
      final p = joint(r, t, j);
      return p == null
          ? null
          : Offset(p.dx * size.width / w, p.dy * size.height / h);
    }

    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    if (lines) {
      final nose = point(r.marks.first, 12),
          hip = point(r.marks.first, 2),
          other = point(r.marks.first, 3);
      final ref = Paint()
        ..color = Colors.white70
        ..strokeWidth = 1.5;
      if (nose != null) {
        canvas.drawLine(Offset(nose.dx, 0), Offset(nose.dx, size.height), ref);
      }
      if (hip != null && other != null) {
        final y = (hip.dy + other.dy) / 2;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), ref);
      }
    }
    if (!bones) return;
    final points = [for (int j = 0; j < 13; j++) point(frame, j)];
    final maxBone = size.height * .36;
    for (final edge in const [
      (0, 1),
      (0, 2),
      (1, 3),
      (2, 3),
      (0, 4),
      (1, 5),
      (4, 6),
      (5, 7),
      (2, 8),
      (3, 9),
      (8, 10),
      (9, 11)
    ]) {
      final a = points[edge.$1], b = points[edge.$2];
      if (a != null && b != null && (a - b).distance < maxBone) {
        canvas.drawLine(a, b, paint);
        canvas.drawCircle(b, 2.8, paint);
      }
    }
    final l = points[0], rr = points[1], head = points[12];
    if (l != null &&
        rr != null &&
        head != null &&
        ((l + rr) / 2 - head).distance < size.height * .2) {
      canvas.drawLine((l + rr) / 2, head, paint);
      canvas.drawCircle(head, 3, paint);
    }
  }

  @override
  bool shouldRepaint(PoseLines old) =>
      frame != old.frame ||
      bones != old.bones ||
      lines != old.lines ||
      r != old.r ||
      color != old.color;
}
