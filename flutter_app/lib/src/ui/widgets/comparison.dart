import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../analysis/reanalysis.dart';
import '../../analysis/swing_history.dart';
import '../../analysis/tracking.dart';
import 'pose_lines.dart';

int eventMs(SwingSession r, int event) =>
    r.checked ? r.sourceStartMs + (r.marks[event] * 1000 / r.fps!).round() : 0;

/// Piecewise linear map, with natural-speed padding outside the swing.
class PhaseMap {
  final List<int> a, b;
  PhaseMap(SwingSession first, SwingSession second)
      : a = List.generate(4, (i) => eventMs(first, i)),
        b = List.generate(4, (i) => eventMs(second, i));
  bool get valid =>
      [a, b].every((m) => [1, 2, 3].every((i) => m[i] > m[i - 1]));
  double rate(int ms) {
    for (int i = 1; i < 4; i++) {
      if (ms >= a[i - 1] && ms < a[i]) {
        return (b[i] - b[i - 1]) / (a[i] - a[i - 1]);
      }
    }
    return 1;
  }

  int at(int ms) {
    int i = 0;
    while (i < 3 && ms >= a[i + 1]) {
      i++;
    }
    return b[i] + ((ms - a[i]) * rate(ms)).round();
  }

  // Convert source B timestamps back to the output clock in seconds.
  String inverse(int start) {
    String t(int i) => '((T)-${(b[i] - at(start)) / 1000})';
    String part(int i, double speed) =>
        '(${(a[i] - start) / 1000}+${t(i)}/$speed)';
    var expr = part(3, 1);
    for (int i = 2; i >= 0; i--) {
      expr = 'if(lt(${t(i + 1)},0),${part(i, rate(a[i]))},$expr)';
    }
    return 'if(lt(${t(0)},0),${part(0, 1)},$expr)';
  }
}

bool compatible(SwingSession a, SwingSession b) =>
    a.eligible &&
    b.eligible &&
    a.handedness == b.handedness &&
    (a.view == 'Unknown' || b.view == 'Unknown' || a.view == b.view) &&
    (a.club == 'Club' || b.club == 'Club' || a.club == b.club);

class Body {
  final Offset anchor;
  final double height;
  final Size size;
  final Rect motion;
  Body(this.anchor, this.height, this.size, this.motion);
  Offset normalize(Offset p) => (p - anchor) / height;
  static List<Body> pair(List<SwingSession> reports) {
    if (reports.length != 2 || !reports.every((r) => r.checked)) return [];
    final useFeet = reports.every(
        (r) => [10, 11].every((j) => joint(r, r.marks.first, j) != null));
    return reports
        .map((r) => read(r, useFeet: useFeet))
        .whereType<Body>()
        .toList();
  }

  static Body? read(SwingSession r, {bool useFeet = true}) {
    final s = setupOf(r);
    if (s == null) return null;
    final t = r.marks.first;
    final l = joint(r, t, 10), right = joint(r, t, 11);
    final feet = useFeet && l != null && right != null ? (l + right) / 2 : null;
    // Give the planted feet a stable vote without fitting away torso motion.
    final anchor = feet == null ? s.hips : Offset.lerp(s.hips, feet, .45)!;
    final size = Size((r.review!['width'] as num).toDouble(),
        (r.review!['height'] as num).toDouble());
    var bounds = Rect.fromPoints(s.hips, s.hips);
    final stop =
        math.min(r.marks.last, (r.review!['joints'] as List).length - 1);
    for (int f = t; f <= stop; f++) {
      for (int j = 0; j < 13; j++) {
        final p = joint(r, f, j);
        if (p != null) bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
      }
    }
    return Body(
        anchor,
        s.height,
        size,
        Rect.fromPoints((bounds.topLeft - anchor) / s.height,
            (bounds.bottomRight - anchor) / s.height));
  }
}

class Framing {
  final List<Body> bodies;
  Framing(this.bodies);
  Rect rect(int n, Size viewport,
      {Offset shift = Offset.zero, double zoom = 1}) {
    final bounds =
        bodies.first.motion.expandToInclude(bodies.last.motion).inflate(.12);
    final scale = math.min(
        viewport.width / bounds.width, viewport.height / bounds.height);
    final center = viewport.center(Offset.zero);
    final b = bodies[n], base = bodies.first;
    // Keep the reference footage under the viewport whenever the motion
    // envelope allows it. The same translation applies to both golfers.
    double axis(double length, double lo, double hi, double edge, double far) {
      final preferred = (length - (lo + hi) * scale) / 2;
      final min = math.max(-lo * scale, length - far * scale);
      final max = math.min(length - hi * scale, edge * scale);
      if (min <= max) return preferred.clamp(min, max);
      // When pillarboxing is unavoidable, balance the exposed margins,
      // leaving all tracked positions inside the viewport.
      final middle = (length + (edge - far) * scale) / 2;
      return middle.clamp(
          -lo * scale, math.max(-lo * scale, length - hi * scale));
    }

    final origin = Offset(
        axis(
            viewport.width,
            bounds.left,
            bounds.right,
            base.anchor.dx / base.height,
            (base.size.width - base.anchor.dx) / base.height),
        axis(
            viewport.height,
            bounds.top,
            bounds.bottom,
            base.anchor.dy / base.height,
            (base.size.height - base.anchor.dy) / base.height));
    final top = origin - b.anchor * (scale / b.height);
    return (center +
            (top - center) * zoom +
            Offset(shift.dx * viewport.width, shift.dy * viewport.height)) &
        (b.size * (scale * zoom / b.height));
  }
}

class Differences extends CustomPainter {
  final List<SwingSession> reports;
  final List<int> frames;
  final Framing fit;
  Differences(this.reports, this.frames, this.fit);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.amber
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final rect = fit.rect(0, size);
    final scale =
        rect.height / fit.bodies.first.size.height * fit.bodies.first.height;
    for (final j in [0, 1, 2, 3, 6, 7, 8, 9, 12]) {
      Offset? delta;
      bool stable = true;
      for (int dt = -1; dt <= 1; dt++) {
        final a = joint(reports.first, frames.first + dt, j),
            b = joint(reports.last, frames.last + dt, j);
        if (a == null || b == null) {
          stable = false;
          break;
        }
        final d = fit.bodies.first.normalize(a) - fit.bodies.last.normalize(b);
        if (d.distance < .10 ||
            d.distance > .48 ||
            delta != null && (delta - d).distance > .08) {
          stable = false;
          break;
        }
        delta = d;
      }
      if (stable) {
        final p = joint(reports.last, frames.last, j)!;
        final box = fit.rect(1, size);
        canvas.drawCircle(
            box.topLeft + p * (box.height / fit.bodies.last.size.height),
            (scale * .025).clamp(5, 14),
            paint);
      }
    }
  }

  @override
  bool shouldRepaint(Differences old) =>
      frames.first != old.frames.first ||
      frames.last != old.frames.last ||
      fit != old.fit;
}
