import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/drill.dart';

typedef Lesson = ({String setup, String move, String check, String miss});
const lessons = <String, Lesson>{
  'head_against_wall': (
    setup:
        'Without a club, hinge forward near a wall. Leave a small gap by your forehead.',
    move: 'Fold your arms and turn your shoulders slowly.',
    check: 'Keep the gap comfortable. Never press your head into the wall.',
    miss: 'Head drifts sideways during the turn.'
  ),
  'alignment_stick_hip_bump': (
    setup:
        'Place a vertical marker just outside your trail hip, clear of your arms.',
    move: 'Cross your arms and turn your trail hip back.',
    check: 'Pause at the top with space beside the marker.',
    miss: 'The trail hip slides past the marker.'
  ),
  'feet_together_swings': (
    setup: 'Bring your feet together and soften your knees.',
    move: 'Rehearse a half swing at half speed.',
    check: 'Finish in balance and hold for two seconds.',
    miss: 'Weight moves beyond the feet.'
  ),
  'trail_shoulder_down': (
    setup: 'Set your trail shoulder slightly lower than your lead shoulder.',
    move: 'Turn slowly and let your lead shoulder move down.',
    check: 'Pause with your upper body tilted slightly away from the target.',
    miss: 'The head tips toward the target.'
  ),
  'load_into_trail_heel': (
    setup: 'Place a flat towel under your trail heel on a nonslip surface.',
    move: 'Rehearse a turn and feel pressure under that heel.',
    check: 'Stay balanced over the inside of your trail foot.',
    miss: 'The chest tips toward the target.'
  ),
  'cross_arm_tilt_mirror': (
    setup: 'Face a mirror with your arms crossed over your chest.',
    move: 'Turn until your lead shoulder points down.',
    check: 'Pause and check your upper body stays just behind center.',
    miss: 'The head leans toward the target.'
  ),
  'chair_glute_touch': (
    setup:
        'Stand with your hips lightly touching a stable chair. Leave the club aside.',
    move: 'Turn slowly and feel contact shift from trail to lead side.',
    check: 'Keep light contact without leaning on the chair.',
    miss: 'The hips move away from the chair.'
  ),
  'stick_across_hips': (
    setup: 'Hold a stick horizontally against your hips in a clear space.',
    move: 'Rotate slowly through impact with soft knees.',
    check: 'Watch the stick turn with your belt line.',
    miss: 'The belt line lifts abruptly.'
  ),
  'squat_and_rotate': (
    setup: 'Take your stance without a club. Cross your arms.',
    move: 'Soften your knees a little, then turn through.',
    check: 'Keep your chest over the ball as the hips turn.',
    miss: 'The legs straighten before the turn.'
  ),
  'butt_on_wall_posture': (
    setup: 'Stand with your hips lightly against a wall, arms folded.',
    move: 'Hinge forward and make a slow turn each way.',
    check: 'Keep light contact as you rotate through impact.',
    miss: 'Hips leave the wall as the chest lifts.'
  ),
  'maintain_spine_angle_mirror': (
    setup:
        'Stand side-on to a mirror. Mark your starting torso angle on the mirror with tape.',
    move: 'Rehearse a slow swing without a club.',
    check: 'Compare your torso to the line at simulated impact.',
    miss: 'The chest lifts away from the reference line.'
  ),
  'belt_line_stays_covered': (
    setup: 'Picture a ceiling just above your cap.',
    move: 'Rehearse a three-quarter swing in open space.',
    check: 'Keep your chest inclined through impact, then finish freely.',
    miss: 'The head rises above the guide before impact.'
  )
};

class DrillDemo extends StatefulWidget {
  final Drill drill;
  const DrillDemo(this.drill, {super.key});
  @override
  State<DrillDemo> createState() => _DemoState();
}

class _DemoState extends State<DrillDemo> with SingleTickerProviderStateMixin {
  late final anim =
      AnimationController(vsync: this, duration: const Duration(seconds: 4));
  bool miss = false, slow = false;
  @override
  void initState() {
    super.initState();
    anim.addStatusListener((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    anim.dispose();
    super.dispose();
  }

  void play() {
    if (anim.isCompleted) anim.reset();
    anim.forward();
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
                aspectRatio: 1.85,
                child: AnimatedBuilder(
                    animation: anim,
                    builder: (_, child) => CustomPaint(
                        painter: DrillGuide(widget.drill,
                            phase: anim.value, miss: miss))))),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          IconButton.filled(
              tooltip: anim.isAnimating ? 'Pause' : 'Play',
              onPressed: () {
                setState(() {
                  if (anim.isAnimating) {
                    anim.stop();
                  } else {
                    play();
                  }
                });
              },
              icon: Icon(anim.isAnimating ? Icons.pause : Icons.play_arrow)),
          IconButton(
              tooltip: 'Replay',
              onPressed: () => anim.forward(from: 0),
              icon: const Icon(Icons.replay)),
          TextButton(
              onPressed: () {
                setState(() {
                  slow = !slow;
                  anim.duration = Duration(seconds: slow ? 8 : 4);
                  if (anim.isAnimating) play();
                });
              },
              child: Text(slow ? '0.5×' : '1×')),
          ChoiceChip(
              label: const Text('Common miss'),
              selected: miss,
              onSelected: (v) {
                setState(() => miss = v);
                anim.forward(from: 0);
              })
        ]),
        Text(
            miss
                ? lessons[widget.drill.id]?.miss ?? ''
                : switch (widget.drill.fault) {
                    'early_extension' =>
                      'Watch how the hips turn through impact.',
                    'loss_of_posture' =>
                      'Watch the shoulder height through the turn.',
                    'reverse_pivot' => 'Watch the head relative to the hips.',
                    _ => 'Watch the head as the shoulders turn.'
                  },
            style: TextStyle(
                color: miss ? Colors.orangeAccent : const Color(0xffdfff72)))
      ]);
}

/// A stylized right-handed rehearsal. The fixed guides show the setup position.
class DrillGuide extends CustomPainter {
  final Drill d;
  final double phase;
  final bool miss;
  DrillGuide(this.d, {this.phase = .4, this.miss = false});
  @override
  void paint(Canvas c, Size s) {
    final scale = math.min(s.width / 320, s.height / 170);
    c.drawRect(
        Offset.zero & s,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xff295858), Color(0xff133732)])
              .createShader(Offset.zero & s));
    c.save();
    c.translate(s.width / 2, s.height / 2);
    c.scale(scale);
    c.translate(-160, -85);
    const mint = Color(0xffa2ded0),
        ink = Color(0xff0b2024),
        pants = Color(0xff658f98),
        skin = Color(0xffe4b28c),
        white = Color(0xfff3f5e6);
    final accent = miss ? const Color(0xffffa85c) : const Color(0xffdfff72);
    void line(Offset a, Offset b, double w, Color col) => c.drawLine(
        a,
        b,
        Paint()
          ..strokeWidth = w
          ..strokeCap = StrokeCap.round
          ..color = col);
    void dot(Offset a, double r, Color col) =>
        c.drawCircle(a, r, Paint()..color = col);
    void box(double x, double y, double w, double h, Color col) => c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h), const Radius.circular(3)),
        Paint()..color = col);
    void ring(Offset p, double r) {
      dot(p, r, accent.withValues(alpha: .13));
      c.drawCircle(
          p,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = accent);
    }

    for (int i = -2; i < 7; i++) {
      dot(Offset(i * 74.0, 177), 67 + (i % 3) * 7.0, const Color(0xff204940));
    }
    box(-200, 138, 740, 100, const Color(0xff285849));
    c.drawOval(
        Rect.fromCenter(center: const Offset(158, 151), width: 134, height: 10),
        Paint()..color = ink.withValues(alpha: .55));
    final id = d.id;
    final side = ['early_extension', 'loss_of_posture'].contains(d.fault);
    final hips = d.fault == 'early_extension';
    final feet = id == 'feet_together_swings';
    final stick = id == 'stick_across_hips';
    final crouch = id == 'squat_and_rotate';
    final t = (1 - math.cos(phase * 2 * math.pi)) / 2;
    final error = miss ? t : 0.0;
    final half = feet ? 7.0 : 25.0;
    final hip = Offset(side ? 138 + error * 17 : 160 - error * (feet ? 32 : 20),
        89 - error * (side ? 10 : 0) + (crouch ? 6 * t : 0));
    final tilt = side
        ? 0.55 - error * .44
        : d.fault == 'reverse_pivot'
            ? -.16 * t + .45 * error
            : -.05 * t;
    final shoulder = hip + Offset(math.sin(tilt), -math.cos(tilt)) * 44;
    final head = shoulder + Offset(side ? 12 : 0, -19);
    if (id == 'butt_on_wall_posture' || id == 'chair_glute_touch') {
      box(105, id == 'chair_glute_touch' ? 76 : 12, 20,
          id == 'chair_glute_touch' ? 70 : 134, const Color(0xff426866));
      line(Offset(125, id == 'chair_glute_touch' ? 76 : 12),
          const Offset(125, 145), 2, mint);
      if (id == 'chair_glute_touch') box(78, 109, 46, 7, mint);
    }
    if (id == 'head_against_wall') {
      line(const Offset(141, 8), const Offset(141, 53), 3, mint);
    }
    if (id == 'alignment_stick_hip_bump') {
      line(const Offset(136, 53), const Offset(136, 145), 2, accent);
    }
    if (id == 'load_into_trail_heel') box(124, 149, 26, 4, accent);
    if (id == 'cross_arm_tilt_mirror' || id == 'trail_shoulder_down') {
      line(const Offset(160, 9), const Offset(160, 128), 1, mint);
    }
    if (id == 'belt_line_stays_covered') {
      line(const Offset(85, 16), const Offset(248, 16), 2, accent);
    }
    for (final sign in [-1.0, 1.0]) {
      final foot = Offset(side ? 151 + sign * 10 : 160 + half * sign, 146);
      final joint = hip + Offset(sign * (side ? 4 : 8), 0);
      final knee = Offset(
          side ? 165 + sign * 6 - t * 3 : 160 + sign * half * .78,
          (joint.dy + foot.dy) / 2);
      final shade = sign < 0 ? const Color(0xff476472) : pants;
      line(joint, knee, 14, shade);
      line(knee, foot, 11, shade);
      line(foot, foot + Offset(side ? 12 : sign * 10, 1), 7, white);
    }
    final span = (side ? 5 + 11 * t : 16 - 9 * t);
    final a = shoulder - Offset(span, t * 7),
        b = shoulder + Offset(span, t * 7);
    final shirt = Path()
      ..moveTo(a.dx - 4, a.dy)
      ..lineTo(b.dx + 4, b.dy)
      ..lineTo(hip.dx + 11, hip.dy)
      ..lineTo(hip.dx - 11, hip.dy)
      ..close();
    c.drawPath(shirt, Paint()..color = mint);
    line(hip, shoulder, 19, mint);
    line(hip + Offset(-7 + 12 * t, 0), shoulder + Offset(-7 + 12 * t, 0), 3,
        const Color(0xff75bdac));
    line(a, b, 14, mint);
    line(hip - const Offset(10, 0), hip + const Offset(10, 0), 5, ink);
    dot(hip + Offset((side ? 3 : 0) + 8 * t, 0), 2.4, white);
    line(shoulder, head, 9, skin);
    dot(head, 10, skin);
    dot(head + const Offset(0, -4), 9, ink);
    dot(head + Offset(side ? 7 : 3, -1), 1.2, ink);
    line(head + const Offset(-8, -5), head + Offset(side ? 16 : 9, -5), 4,
        white);
    final folded = !stick &&
        !feet &&
        id != 'belt_line_stays_covered' &&
        id != 'maintain_spine_angle_mirror';
    final grip = stick
        ? hip
        : shoulder + Offset(side ? 17 + 22 * t : -43 * t, 42 - t * 48);
    for (final sign in [-1.0, 1.0]) {
      final start = sign < 0 ? a : b;
      final hand = folded
          ? shoulder + Offset(-sign * span * .66, 6)
          : grip + Offset(sign * (stick ? 17 : 2), 0);
      final elbow = folded
          ? start + Offset(sign * 4, 20)
          : (start + hand) / 2 + Offset(sign * 5, 5);
      line(start, elbow, 8, skin);
      line(start, Offset.lerp(start, elbow, .46)!, 10, mint);
      line(elbow, hand, 7, skin);
    }
    if (stick) {
      line(hip - Offset(42 - 13 * t, 8 * t), hip + Offset(42 - 13 * t, 8 * t),
          4, accent);
    }
    if (feet || id == 'belt_line_stays_covered') {
      final angle = (side ? 0.35 : -.16) + (side ? 1 : -1) * t * 1.48;
      final end = grip + Offset(math.sin(angle), math.cos(angle)) * 52;
      line(grip, end, 2, white);
      line(end, end + const Offset(7, 0), 5, ink);
    }
    if (id == 'maintain_spine_angle_mirror') {
      line(const Offset(121, 117), const Offset(184, 14), 2, accent);
    }
    ring(
        hips
            ? hip
            : side
                ? shoulder
                : head,
        17);
    c.restore();
  }

  @override
  bool shouldRepaint(DrillGuide old) =>
      old.phase != phase || old.miss != miss || old.d.id != d.id;
}
