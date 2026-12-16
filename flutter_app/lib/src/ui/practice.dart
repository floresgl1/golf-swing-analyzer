import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../analysis/reanalysis.dart';
import '../analysis/swing_history.dart';
import '../analysis/swing_history_store.dart';
import '../analysis/tracking.dart';
import '../analysis/drill_recommender.dart';
import '../models/drill.dart';

typedef Plan = ({Drill drill, String reason});
Plan? practicePlan(Iterable<SwingSession> history, List<Drill> drills) {
  final recent = history.where((r) => r.eligible).take(8).toList();
  final counts = <String, int>{};
  for (final r in recent) {
    final id = r.targeting ?? r.focusId;
    if (id != null && r.supports(id)) counts[id] = (counts[id] ?? 0) + 1;
  }
  final ranked = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  for (final id in ranked) {
    final drill = drillsForFault(id, drills).firstOrNull;
    if (drill != null) {
      return (
        drill: drill,
        reason: recent.length == 1
            ? 'Your latest swing focused on ${faultLabels[id]!.toLowerCase()}.'
            : '${faultLabels[id]} was a focus in ${counts[id]} of your last ${recent.length} swings.'
      );
    }
  }
  final side = recent.firstOrNull?.view == 'Down the line';
  final d = drillsForFault(side ? 'loss_of_posture' : 'head_sway', drills)
          .firstOrNull ??
      drills.firstOrNull;
  if (d == null) return null;
  return (
    drill: d,
    reason: recent.isEmpty
        ? 'Start with a slow rehearsal before filming.'
        : 'Try a warm-up for your latest camera view. Film three reps with the same club.'
  );
}

class DrillLog {
  final File file;
  DrillLog(this.file);
  String key(DateTime now) => now.toLocal().toIso8601String().split('T').first;
  Future<Set<String>> read(DateTime now) async {
    if (!await file.exists()) return {};
    final all = jsonDecode(await file.readAsString()) as Map;
    return (all[key(now)] as List? ?? []).cast<String>().toSet();
  }

  Future<void> save(DateTime now, Set<String> done) async {
    final all = await file.exists()
        ? jsonDecode(await file.readAsString()) as Map
        : <String, dynamic>{};
    all[key(now)] = done.toList();
    final temp = await File('${file.path}.tmp')
        .writeAsString(jsonEncode(all), flush: true);
    await temp.rename(file.path);
  }
}

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({super.key, required this.drills, required this.record});
  final List<Drill> drills;
  final ValueChanged<String?> record;
  @override
  State<PracticeScreen> createState() => _PracticeState();
}

class _PracticeState extends State<PracticeScreen> {
  List<SwingSession> history = [];
  Set<String> done = {};
  DrillLog? log;
  bool saving = false;
  DateTime today = DateTime.now();
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final store = DrillLog(File('${dir.path}/practice_days.json'));
      final completed = await store.read(today);
      if (mounted) {
        setState(() {
          log = store;
          done = completed;
        });
      }
      final all = await SwingHistoryStore(
              File('${dir.path}/swing_history.jsonl'),
              legacyFile: File('${dir.path}/swing_history.json'))
          .load();
      final rev = Revisions((await revisionStore(dir).load()).sessions);
      final sessions = [...all.sessions.map(rev.current), ...rev.videos.values]
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      if (mounted) setState(() => history = sessions);
    } catch (_) {
      /* Drills can still be read offline without a history store. */
    }
  }

  Future<void> mark(String id) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final now = DateTime.now();
      final next = DateUtils.isSameDay(now, today) ? {...done} : <String>{};
      if (!next.remove(id)) next.add(id);
      await log!.save(now, next);
      if (mounted) {
        setState(() {
          today = now;
          done = next;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save drill progress.')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = practicePlan(history, widget.drills);
    final ids = {if (plan != null) plan.drill.fault, ...faultIds};
    return Scaffold(
        appBar: AppBar(title: const Text('Practice')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Today’s practice',
              style: Theme.of(context).textTheme.headlineSmall),
          if (plan != null) ...[
            Text('Try ${plan.drill.name}',
                style: Theme.of(context).textTheme.titleMedium),
            Text(plan.reason),
          ],
          const SizedBox(height: 10),
          Text(log == null
              ? 'Drill library'
              : '${done.length} of ${widget.drills.length} drills completed today'),
          if (widget.drills.isNotEmpty)
            LinearProgressIndicator(
                value: (done.length / widget.drills.length).clamp(0, 1)),
          const SizedBox(height: 12),
          for (final id in ids)
            Card(
                child: ExpansionTile(
                    key: PageStorageKey(id),
                    title: Text(faultLabels[id] ?? id),
                    subtitle: Text(focusHint(id)),
                    leading: id == plan?.drill.fault
                        ? const Icon(Icons.flag_outlined)
                        : null,
                    children: [
                  TextButton.icon(
                      onPressed: () => widget.record(id),
                      icon: const Icon(Icons.videocam_outlined),
                      label: const Text('Record with this focus')),
                  for (final d in drillsForFault(id, widget.drills))
                    Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(d.name,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              Text(
                                  '${d.difficulty} · ${d.needsEquipment ? d.equipment : "No equipment"}'),
                              Semantics(
                                  label: focusHint(id),
                                  child: SizedBox(
                                      width: double.infinity,
                                      height: 115,
                                      child:
                                          CustomPaint(painter: DrillGuide(d)))),
                              Text(d.description),
                              CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Completed today'),
                                  value: done.contains(d.id),
                                  onChanged: saving ? null : (_) => mark(d.id)),
                              const Divider()
                            ]))
                ])),
          FilledButton(
              onPressed: () => widget.record(null),
              child: const Text('Record a swing'))
        ]));
  }
}

/// Two reference poses with a fixed guide through the focus point.
class DrillGuide extends CustomPainter {
  final Drill d;
  DrillGuide(this.d);
  @override
  void paint(Canvas canvas, Size size) {
    final s = (size.width / 244).clamp(.1, 1.0);
    canvas.translate((size.width - 244 * s) / 2, 4);
    canvas.scale(s);
    final line = Paint()
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final guide = Paint()
      ..color = const Color(0xffdcff78)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    void stroke(Offset a, Offset b) => canvas.drawLine(a, b, line);
    for (final turn in [false, true]) {
      canvas.save();
      canvas.translate(turn ? 181 : 61, 0);
      final side = ['early_extension', 'loss_of_posture'].contains(d.fault);
      final narrow = d.id == 'feet_together_swings';
      final squat = turn && d.id == 'squat_and_rotate' ? 7.0 : 0.0;
      final hip = Offset(side ? -10 : 0, 57 + squat);
      final neck = Offset(
          side
              ? 10
              : turn
                  ? -4
                  : 0,
          26 + squat);
      final head = neck + Offset(side ? 5 : 0, -11);
      final hands =
          turn ? Offset(side ? 43 : -38, side ? 46 : 12) : const Offset(22, 59);
      line.color = turn ? const Color(0xffe0ff91) : const Color(0xffafd1c6);
      canvas.drawCircle(head, 8, line);
      stroke(neck, hip);
      for (final k in [-1.0, 1.0]) {
        final shoulder = neck + Offset(k * (side ? 4 : 14), turn ? k * 6 : 0);
        stroke(neck, shoulder);
        final elbow = Offset.lerp(shoulder, hands, .58)! + Offset(k * 4, 5);
        if (d.id != 'cross_arm_tilt_mirror') {
          stroke(shoulder, elbow);
          stroke(elbow, hands);
        }
        final foot = Offset(
            k *
                (narrow
                    ? 4
                    : side
                        ? 9
                        : 20),
            99);
        final knee = Offset(foot.dx * .65 + (side ? 8 : 0), 76);
        stroke(hip, knee);
        stroke(knee, foot);
        stroke(foot, foot + const Offset(7, 0));
      }
      if (d.id == 'stick_across_hips') {
        canvas.drawLine(hip + const Offset(-24, 0),
            hip + Offset(32, turn ? -10 : 0), guide);
      }
      if (d.id == 'alignment_stick_hip_bump') {
        canvas.drawLine(const Offset(-26, 28), const Offset(-26, 104), guide);
      }
      if (d.id == 'head_against_wall') {
        canvas.drawLine(const Offset(-42, 2), const Offset(42, 2), guide);
      }
      if (d.id == 'belt_line_stays_covered') {
        canvas.drawLine(const Offset(-32, 57), const Offset(33, 57), guide);
      }
      if (d.id == 'cross_arm_tilt_mirror') {
        canvas.drawLine(
            neck + const Offset(-13, 1), neck + const Offset(13, 18), guide);
        canvas.drawLine(
            neck + const Offset(13, 1), neck + const Offset(-13, 18), guide);
      }
      if (side) {
        if (d.fault == 'early_extension' || d.id == 'butt_on_wall_posture') {
          canvas.drawLine(const Offset(-15, 29), const Offset(-15, 91), guide);
          if (d.id == 'chair_glute_touch') {
            canvas.drawLine(
                const Offset(-44, 63), const Offset(-15, 63), guide);
          }
        } else {
          canvas.drawLine(const Offset(-20, 72), const Offset(22, 7), guide);
        }
      } else {
        canvas.drawLine(const Offset(0, 2), const Offset(0, 67), guide);
        canvas.drawCircle(
            d.id == 'load_into_trail_heel'
                ? Offset(narrow ? -4 : -20, 99)
                : head,
            11,
            guide);
      }
      canvas.restore();
    }
    canvas.drawLine(const Offset(111, 52), const Offset(133, 52), guide);
    for (final k in [-1, 1]) {
      canvas.drawLine(const Offset(133, 52), Offset(126, 52 + k * 6.0), guide);
    }
  }

  @override
  bool shouldRepaint(DrillGuide old) => d.id != old.d.id;
}

String focusHint(String id) => switch (id) {
      'head_sway' => 'How far your head shifts sideways.',
      'early_extension' => 'How much higher your hips are at impact.',
      'reverse_pivot' => 'Head shift relative to your hips at the top.',
      _ => 'How much your spine angle changes.'
    };
