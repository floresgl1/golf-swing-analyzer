import 'practice_along.dart';
import 'package:camera/camera.dart';
import 'drill_demo.dart';
import 'review_insights.dart' show measure;
import 'tempo_display.dart';
export 'drill_demo.dart' show DrillGuide;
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
    final id = r.targeting != null && r.supports(r.targeting!)
        ? r.targeting
        : r.focusId;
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
  final List<CameraDescription> cameras;
  final bool left;
  const PracticeScreen(
      {super.key,
      this.cameras = const [],
      this.left = false,
      required this.drills,
      required this.record});
  final List<Drill> drills;
  final ValueChanged<String?> record;
  @override
  State<PracticeScreen> createState() => _PracticeState();
}

String focusHint(String id) => switch (id) {
      'head_sway' => 'How far your head shifts sideways.',
      'early_extension' => 'How much higher your hips are at impact.',
      'reverse_pivot' => 'Head shift relative to your hips at the top.',
      _ => 'How much your spine angle changes.'
    };

const _lime = Color(0xffdfff72);
String _view(Drill d) => ['head_sway', 'reverse_pivot'].contains(d.fault)
    ? 'Face-on'
    : 'Down the line';
int _reps(Drill d) => d.id == 'squat_and_rotate' ? 15 : 10;
String _meta(Drill d) =>
    '${d.difficulty} · ${_reps(d) == 15 ? 5 : 3} min · ${_reps(d)} reps';
String _gear(Drill d) => d.needsEquipment ? d.equipment : 'No equipment';
bool _home(Drill d) => ![
      'alignment_stick_hip_bump',
      'feet_together_swings',
      'stick_across_hips',
      'belt_line_stays_covered'
    ].contains(d.id);
bool _range(Drill d) => ![
      'head_against_wall',
      'butt_on_wall_posture',
      'chair_glute_touch',
      'maintain_spine_angle_mirror'
    ].contains(d.id);
String dayKey(DateTime d) => d.toLocal().toIso8601String().split('T').first;
({int week, int streak}) practiceStats(Set<String> days, DateTime date) {
  final today = date.toLocal();
  String back(int n) =>
      dayKey(DateTime(today.year, today.month, today.day - n));
  int i = days.contains(back(0)) ? 0 : 1;
  int streak = 0;
  while (days.contains(back(i++))) {
    streak++;
  }
  return (
    week: List.generate(today.weekday, back).where(days.contains).length,
    streak: streak
  );
}

/// Compare the nearest three earlier reports to the first three targeted
/// captures after the drill. An edited clip never contributes twice.
class PracticeResult {
  final List<SwingSession> before = [], after = [];
  PracticeResult(Iterable<SwingSession> history, DateTime start, String focus,
      {DateTime? end}) {
    final seen = <String>{};
    final ordered = history
        .where((r) =>
            r.eligible &&
            r.supports(focus) &&
            comparable(r, r) &&
            r.clipName != null)
        .toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    for (final r in ordered) {
      if (r.timestamp.isBefore(start) ||
          r.targeting != focus ||
          !DateUtils.isSameDay(start, r.timestamp) ||
          (end != null && !r.timestamp.isBefore(end))) {
        continue;
      }
      if (after.isNotEmpty && !comparable(after.first, r)) continue;
      if (seen.add(r.clipName!)) after.add(r);
      if (after.length == 3) break;
    }
    if (after.isEmpty) return;
    for (final r in ordered.reversed) {
      if (r.timestamp.isBefore(start) &&
          comparable(after.first, r) &&
          seen.add(r.clipName!)) {
        before.add(r);
      }
      if (before.length == 3) break;
    }
  }
  bool get ready => before.length == 3 && after.length == 3;
  double? median(List<SwingSession> set, String id) {
    final values = <double>[];
    for (final r in set) {
      final v = id == 'tempo'
          ? (reviewTiming(r.tempoRatio) ? null : r.tempoRatio)
          : measure(r, id);
      if (v == null) return null;
      values.add(v);
    }
    values.sort();
    return values.length == 3 ? values[1] : null;
  }

  String label(double v, String id) => switch (id) {
        'tempo' => tempoLabel(v),
        'loss_of_posture' => '${v.toStringAsFixed(1)}°',
        _ => '${(v * 100).toStringAsFixed(1)}%'
      };
}

class _PracticeState extends State<PracticeScreen> with WidgetsBindingObserver {
  List<SwingSession> history = [];
  Map<String, dynamic> days = {}, prefs = {};
  File? settings;
  DrillLog? log;
  String filter = 'All';
  bool saving = false, loaded = false;
  Set<String> get done =>
      (days[dayKey(DateTime.now())] as List? ?? []).cast<String>().toSet();
  Set<String> get stars =>
      (prefs['stars'] as List? ?? []).cast<String>().toSet();
  int get goal => prefs['goal'] ?? 3;
  List<Map> get sessions => (prefs['sessions'] as List? ?? []).cast<Map>();
  Drill? byId(String id) => widget.drills.where((d) => d.id == id).firstOrNull;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }

  Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final store = DrillLog(File('${dir.path}/practice_days.json'));
      if (await store.file.exists()) {
        days = jsonDecode(await store.file.readAsString());
      }
      log = store;
      final file = File('${dir.path}/practice_settings.json');
      if (await file.exists()) prefs = jsonDecode(await file.readAsString());
      settings = file;
      final all = await SwingHistoryStore(
              File('${dir.path}/swing_history.jsonl'),
              legacyFile: File('${dir.path}/swing_history.json'))
          .load();
      final rev = Revisions((await revisionStore(dir).load()).sessions);
      history = [...all.sessions.map(rev.current), ...rev.videos.values]
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    } catch (_) {/* Keep the offline guides accessible. */}
    if (mounted) setState(() => loaded = true);
  }

  Future<bool> save(
      {String? id, bool complete = false, Map<String, dynamic>? change}) async {
    if (!mounted || saving) return false;
    setState(() => saving = true);
    try {
      if (id != null) {
        final now = DateTime.now();
        final next = await log!.read(now);
        if (complete || !next.remove(id)) next.add(id);
        await log!.save(now, next);
        days[dayKey(now)] = next.toList();
      }
      if (change != null) {
        final updated = {...prefs, ...change};
        final tmp = await File('${settings!.path}.tmp')
            .writeAsString(jsonEncode(updated), flush: true);
        await tmp.rename(settings!.path);
        prefs = updated;
      }
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not save progress. Please try again.')));
      }
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> guide(Drill d) async {
    final film = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => _Guided(d,
                    left: widget.left,
                    camera: Platform.isIOS && d.id == 'feet_together_swings'
                        ? widget.cameras
                            .where((c) =>
                                c.lensDirection == CameraLensDirection.front)
                            .firstOrNull
                        : null, finish: () async {
                  final now = DateTime.now();
                  return save(id: d.id, complete: true, change: {
                    'sessions': [
                      {'id': d.id, 'time': now.toIso8601String()},
                      ...sessions
                    ]
                  });
                })));
    if (mounted && film == true) widget.record(d.fault);
  }

  void past() {
    final dates = {
      ...days.keys.where((k) => (days[k] as List).isNotEmpty),
      for (final s in sessions) dayKey(DateTime.parse(s['time']))
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        builder: (_) => SafeArea(
                child: ListView(padding: const EdgeInsets.all(20), children: [
              Text('Practice history',
                  style: Theme.of(context).textTheme.headlineSmall),
              if (dates.isEmpty)
                const Text('Your completed drills will appear here.'),
              for (final date in dates) ...[
                const SizedBox(height: 18),
                Text(date, style: const TextStyle(color: _lime)),
                for (final id in days[date] ?? []) Text(byId(id)?.name ?? id),
                for (final (i, s) in sessions.indexed)
                  if (dayKey(DateTime.parse(s['time'])) == date &&
                      byId(s['id']) != null)
                    result(s, i, archive: true)
              ]
            ])));
  }

  Widget result(Map session, int index, {bool archive = false}) {
    final d = byId(session['id'])!;
    final start = DateTime.parse(session['time']);
    final r = PracticeResult(history, start, d.fault,
        end: index == 0 ? null : DateTime.parse(sessions[index - 1]['time']));
    final active = index == 0 && DateUtils.isSameDay(start, DateTime.now());
    final ids = [
      for (final id in {d.fault, ...faultIds, 'tempo'})
        if (r.ready &&
            r.median(r.before, id) != null &&
            r.median(r.after, id) != null)
          id
    ];
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${d.name} · ${r.after.length}/3',
                  style: Theme.of(context).textTheme.titleMedium),
              if (r.after.isNotEmpty) Text(r.after.first.setup),
              if (ids.isNotEmpty) ...[
                const Text('Median of three swings per set'),
                const SizedBox(height: 8),
                Table(columnWidths: const {
                  0: FlexColumnWidth(2)
                }, children: [
                  const TableRow(children: [
                    Text('Measure'),
                    Text('Before'),
                    Text('After')
                  ]),
                  for (final id in ids)
                    TableRow(children: [
                      Text(faultLabels[id] ?? 'Tempo'),
                      for (final group in [r.before, r.after])
                        Text(r.label(r.median(group, id)!, id))
                    ])
                ]),
                const SizedBox(height: 8),
                const Text(
                    'Distances use setup torso length. Review the replay to judge whether the change helped.'),
                for (final id in ids.take(1))
                  Text(_difference(r, id),
                      style: const TextStyle(color: _lime)),
              ] else if (r.after.length == 3)
                Text(r.ready
                    ? 'Check the timing and measurements in Library.'
                    : 'Need three earlier swings with matching club, angle and handedness. Check tags in Library.')
              else if (active && !archive) ...[
                Text(
                    'Film three ${_view(d).toLowerCase()} swings today. Keep the same focus and club tag, then return to Practice.'),
                TextButton.icon(
                    onPressed: () => widget.record(d.fault),
                    icon: const Icon(Icons.videocam_outlined),
                    label: const Text('Record with this focus'))
              ] else
                const Text('Incomplete comparison set.')
            ])));
  }

  String _difference(PracticeResult r, String id) {
    final x = r.median(r.before, id)!, y = r.median(r.after, id)!;
    final label = faultLabels[id] ?? 'Tempo';
    if (r.label(x, id) == r.label(y, id)) {
      return '$label was steady at the displayed precision.';
    }
    final factor = id == 'tempo' || id == 'loss_of_posture' ? 10 : 1000;
    final delta = ((y * factor).round() - (x * factor).round()).abs() / factor;
    final amount = id == 'tempo'
        ? delta.toStringAsFixed(1)
        : id == 'loss_of_posture'
            ? '${delta.toStringAsFixed(1)}°'
            : '${(delta * 100).toStringAsFixed(1)} percentage points';
    return '$label was $amount ${y > x ? "higher" : "lower"}.';
  }

  @override
  Widget build(BuildContext context) {
    final plan = practicePlan(history, widget.drills);
    final stats = practiceStats(
        days.keys.where((k) => (days[k] as List).isNotEmpty).toSet(),
        DateTime.now());
    final list = widget.drills
        .where((d) => switch (filter) {
              'Home' => _home(d),
              'Range' => _range(d),
              'No equipment' => !d.needsEquipment,
              'Favorites' => stars.contains(d.id),
              _ => true
            })
        .toList();
    final featured = plan == null
        ? null
        : drillsForFault(plan.drill.fault, widget.drills)
                .where((d) => !done.contains(d.id))
                .firstOrNull ??
            plan.drill;
    final last = sessions.firstOrNull;
    return Scaffold(
        appBar: AppBar(title: const Text('Practice'), actions: [
          IconButton(
              tooltip: 'Practice history',
              onPressed: past,
              icon: const Icon(Icons.history))
        ]),
        body: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 36),
            children: [
              if (loaded && (settings == null || log == null))
                const Text(
                    'Progress storage unavailable. You can still browse the drills.'),
              if (last != null &&
                  byId(last['id']) != null &&
                  DateUtils.isSameDay(
                      DateTime.parse(last['time']), DateTime.now()))
                result(last, 0),
              if (featured != null)
                Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                        color: _lime, borderRadius: BorderRadius.circular(24)),
                    child: DefaultTextStyle(
                        style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                            color: const Color(0xff0b211a),
                            fontSize: 15,
                            height: 1.35),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  'TODAY  /  ${faultLabels[featured.fault]?.toUpperCase()}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1,
                                      fontSize: 12)),
                              const SizedBox(height: 10),
                              Text(featured.name,
                                  style: const TextStyle(
                                      fontSize: 25,
                                      fontWeight: FontWeight.bold)),
                              Text('${_meta(featured)} · ${_gear(featured)}'),
                              const SizedBox(height: 8),
                              Text(plan!.reason),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xff0b211a),
                                      foregroundColor: _lime),
                                  onPressed: () => guide(featured),
                                  icon: const Icon(Icons.play_arrow),
                                  label: const Text('Start guided practice'))
                            ]))),
              const SizedBox(height: 12),
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${stats.week} of $goal days this week'),
                    Text('${stats.streak}-day streak'),
                    PopupMenuButton<int>(
                        tooltip: 'Weekly goal',
                        enabled: loaded && !saving,
                        onSelected: (v) => save(change: {'goal': v}),
                        itemBuilder: (_) => [
                              for (int i = 1; i <= 7; i++)
                                PopupMenuItem(
                                    value: i,
                                    child: Text(
                                        '$i ${i == 1 ? "day" : "days"} per week'))
                            ],
                        icon: const Icon(Icons.tune))
                  ]),
              LinearProgressIndicator(
                  value: (stats.week / goal).clamp(0, 1),
                  color: _lime,
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(4)),
              const SizedBox(height: 22),
              Text('Drill library',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final f in [
                      'All',
                      'Home',
                      'Range',
                      'No equipment',
                      'Favorites'
                    ])
                      Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                              showCheckmark: false,
                              selected: filter == f,
                              label: Text(f),
                              onSelected: (_) => setState(() => filter = f)))
                  ])),
              if (list.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                        'No drills here yet. Tap a star to save a favorite.')),
              for (final d in list)
                Card(
                    margin: const EdgeInsets.only(top: 12),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      InkWell(
                          onTap: () => guide(d),
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                              child: Row(children: [
                                ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: CustomPaint(
                                        size: const Size(88, 84),
                                        painter:
                                            DrillGuide(d, left: widget.left))),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Text(faultLabels[d.fault] ?? d.fault,
                                          style: const TextStyle(
                                              color: _lime, fontSize: 12)),
                                      Text(d.name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium),
                                      Text('${_meta(d)}\n${_gear(d)}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall)
                                    ]))
                              ]))),
                      Row(children: [
                        IconButton(
                            tooltip: stars.contains(d.id)
                                ? 'Remove favorite'
                                : 'Add favorite',
                            color: _lime,
                            onPressed: !loaded || saving
                                ? null
                                : () {
                                    final next = stars;
                                    if (!next.remove(d.id)) next.add(d.id);
                                    save(change: {'stars': next.toList()});
                                  },
                            icon: Icon(stars.contains(d.id)
                                ? Icons.star
                                : Icons.star_outline)),
                        Expanded(
                            child: TextButton.icon(
                                onPressed: !loaded || saving
                                    ? null
                                    : () => save(id: d.id),
                                icon: Icon(done.contains(d.id)
                                    ? Icons.check_circle
                                    : Icons.circle_outlined),
                                label: Text(done.contains(d.id)
                                    ? 'Done today'
                                    : 'Mark done'))),
                        IconButton.filledTonal(
                            tooltip: 'Start ${d.name}',
                            onPressed: () => guide(d),
                            icon: const Icon(Icons.play_arrow)),
                        const SizedBox(width: 8)
                      ])
                    ]))
            ]));
  }
}

class _Guided extends StatefulWidget {
  final Drill drill;
  final Future<bool> Function() finish;
  final bool left;
  final CameraDescription? camera;
  const _Guided(this.drill,
      {required this.left, required this.camera, required this.finish});
  @override
  State<_Guided> createState() => _GuidedState();
}

class _GuidedState extends State<_Guided> {
  int count = 0;
  int demoKey = 0;
  Future<void> along({bool camera = false}) async {
    setState(() => demoKey++);
    final total = await Navigator.push<int>(
        context,
        MaterialPageRoute(
            builder: (_) => PracticeAlong(
                drill: widget.drill,
                left: widget.left,
                start: count,
                goal: _reps(widget.drill),
                camera: camera ? widget.camera : null)));
    if (mounted && total != null) setState(() => count = total);
  }

  bool busy = false, finished = false;
  @override
  Widget build(BuildContext context) {
    final d = widget.drill;
    final n = _reps(d);
    final lesson = lessons[d.id];
    final steps = lesson == null
        ? [d.description]
        : [lesson.setup, lesson.move, lesson.check];
    return Scaffold(
        appBar: AppBar(title: const Text('Guided practice')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(d.name, style: Theme.of(context).textTheme.headlineSmall),
          Text('${_meta(d)} · ${_gear(d)}'),
          const SizedBox(height: 14),
          DrillDemo(d, key: ValueKey(demoKey), left: widget.left),
          if (!finished && count < n) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: busy ? null : () => along(),
                icon: const Icon(Icons.record_voice_over),
                label: const Text('Practice Along')),
            if (widget.camera != null)
              OutlinedButton.icon(
                  onPressed: busy ? null : () => along(camera: true),
                  icon: const Icon(Icons.camera_front),
                  label: const Text('Camera count · Beta')),
          ],
          const SizedBox(height: 8),
          Text(widget.left ? 'Left-handed demo' : 'Right-handed demo',
              style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 16),
          for (final (i, step) in steps.indexed)
            Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                          radius: 13,
                          backgroundColor: _lime,
                          foregroundColor: Colors.black,
                          child: Text('${i + 1}')),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Text(step,
                              style:
                                  const TextStyle(fontSize: 16, height: 1.4)))
                    ])),
          if (!finished) ...[
            LinearProgressIndicator(value: count / n, color: _lime),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              IconButton(
                  tooltip: 'Undo rep',
                  onPressed:
                      count == 0 || busy ? null : () => setState(() => count--),
                  icon: const Icon(Icons.remove_circle_outline)),
              Text('$count / $n reps'),
              IconButton(
                  tooltip: 'Add rep',
                  onPressed:
                      count == n || busy ? null : () => setState(() => count++),
                  icon: const Icon(Icons.add_circle_outline))
            ]),
            if (count == n)
              FilledButton(
                  onPressed: busy
                      ? null
                      : () async {
                          setState(() => busy = true);
                          final ok = await widget.finish();
                          if (mounted) {
                            setState(() {
                              busy = false;
                              finished = ok;
                              if (ok) count = n;
                            });
                          }
                        },
                  child: const Text('Finish drill'))
          ] else ...[
            Text('Drill complete',
                style: Theme.of(context).textTheme.titleLarge),
            Text(
                'Move clear of props. Film three ${_view(d).toLowerCase()} swings with the same club tag and focus. Return to Practice for your comparison.'),
            FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.videocam),
                label: const Text('Record three swings')),
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Finish without filming'))
          ],
          if (!finished)
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context, true),
                child: const Text('Record with this focus'))
        ])));
  }
}
