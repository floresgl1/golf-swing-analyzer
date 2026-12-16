import 'best_swing.dart';
import '../services/retry_notes.dart';
import 'tags.dart';
import 'batch_screen.dart';
import '../services/batch_review.dart';
export '../services/batch_review.dart' show Entry;
import 'dart:convert';
import '../analysis/participant.dart';
import '../analysis/reanalysis.dart';
import 'swing_preview_screen.dart';
import '../analysis/tracking.dart';
import 'progress.dart';
import 'widgets/review_player.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import '../analysis/swing_history.dart';
import '../analysis/swing_history_store.dart';
import '../models/drill.dart';
import '../services/clip_store.dart';
import 'swing_detail_screen.dart';
import 'tempo_display.dart';

String day(DateTime d) => d.toLocal().toIso8601String().split('T').first;

class SwingsScreen extends StatefulWidget {
  const SwingsScreen(
      {super.key,
      required this.drills,
      required this.record,
      required this.participant,
      required this.captureId,
      required this.home,
      required this.go});
  final List<Drill> drills;
  final ValueChanged<String?> record;
  final Participant participant;
  final String captureId;
  final bool home;
  final ValueChanged<int> go;
  @override
  State<SwingsScreen> createState() => _SwingsState();
}

class _SwingsState extends State<SwingsScreen> {
  List<Entry>? entries;
  final originals = <String, SwingSession>{};
  final stars = <String>{};
  final selected = <String>{};
  late File prefs;
  late BestSwing benchmark;
  String? bestKey;
  Entry? get bestEntry => entries
      ?.where((e) =>
          e.clip != null &&
          benchmarkReady(e.report) &&
          BestSwing.key(e.report!) == bestKey)
      .firstOrNull;
  Future<void> chooseBest(Entry e) async {
    final key = BestSwing.key(e.report!);
    final next = bestKey == key ? null : key;
    try {
      await benchmark.set(next);
      if (mounted) setState(() => bestKey = next);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save best swing.')));
      }
    }
  }

  String filter = 'All', club = 'Club';
  bool comparing = false;
  Future<void> removeVideo(Entry e) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('Delete this video?'),
                content: const Text(
                    'Deletes the local clip. Reports and the original in Photos are kept.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Keep')),
                  TextButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Delete'))
                ]));
    if (ok != true || !mounted) return;
    try {
      await File(e.clip!.path).delete();
      await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not delete video.')));
      }
    }
  }

  Map<String, String> notes = {};
  bool failed = false;
  bool partial = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      benchmark = BestSwing(dir);
      bestKey = await benchmark.read();
      notes = await (await RetryNotes.local()).read();
      prefs = File('${dir.path}/favorites.json');
      try {
        if (await prefs.exists()) {
          stars.addAll(
              (jsonDecode(await prefs.readAsString()) as List).cast<String>());
        }
      } catch (_) {
        stars.clear();
      } // A damaged favorites file must not hide videos.
      final history = await SwingHistoryStore(
              File('${dir.path}/swing_history.jsonl'),
              legacyFile: File('${dir.path}/swing_history.json'))
          .load();
      partial = history.skippedLines > 0 || history.recoveredFromCorruption;
      var revisions = Revisions([]);
      try {
        final stored = await revisionStore(dir).load();
        revisions = Revisions(stored.sessions);
        partial = partial ||
            stored.skippedLines > 0 ||
            stored.recoveredFromCorruption;
      } catch (_) {
        partial = true;
      }
      originals.clear();
      for (final (i, r) in history.sessions.indexed) {
        originals[historyId(r, i)] = r;
      }
      final files = {
        for (final c in await (await ClipStore.forApp()).list()) c.name: c
      };
      final all = <Entry>[
        for (final (id, r) in originals.entries.map((e) => (e.key, e.value)))
          (
            report: revisions.current(r),
            clip: files.remove(r.clipName),
            time: r.timestamp,
            id: id
          ),
        for (final r in revisions.videos.values)
          (
            report: r,
            clip: files.remove(r.clipName),
            time: r.timestamp,
            id: r.clipName!
          ),
        for (final c in files.values)
          (report: null, clip: c, time: c.modified, id: c.name)
      ]..sort((a, b) => b.time.compareTo(a.time));
      if (mounted) setState(() => entries = all);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void toggle(String id) {
    final next = {...stars};
    if (!next.remove(id)) next.add(id);
    try {
      final temp = File('${prefs.path}.tmp')
        ..writeAsStringSync(jsonEncode(next.toList()));
      temp.renameSync(prefs.path);
      setState(() {
        stars
          ..clear()
          ..addAll(next);
      });
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save favorite.')));
    }
  }

  Future<void> batch(List<Entry> videos) async {
    final retry = await Navigator.push(
        context,
        MaterialPageRoute<String>(
            builder: (_) => BatchScreen(
                items: videos,
                participant: widget.participant,
                drills: widget.drills)));
    if (!mounted) return;
    await load();
    if (!mounted || retry == null) return;
    final item = entries?.where((e) => e.id == retry).firstOrNull;
    if (item != null) await reanalyze(item);
  }

  Future<void> reanalyze(Entry e) async {
    final clip = e.clip;
    if (clip == null) return;
    final result = await Navigator.push(
        context,
        MaterialPageRoute<SwingSession>(
            builder: (_) => SwingPreviewScreen(
                videoPath: clip.path,
                saved: (
                  name: clip.name,
                  id: e.id,
                  recorded: e.time,
                  previous: e.report
                ),
                drills: widget.drills,
                record: widget.record,
                participantId: widget.participant.id,
                captureSessionId: widget.captureId,
                initialView: e.report?.view ?? 'Unknown',
                handedness: e.report?.handedness ??
                    widget.participant.handedness ??
                    Handedness.right)));
    if (!mounted || result == null) return;
    notes.remove(clip.name);
    final updated = (clip: clip, id: e.id, report: result, time: e.time);
    setState(() =>
        entries = [for (final old in entries!) old.id == e.id ? updated : old]);
    open(updated);
  }

  void open(Entry e, {bool video = false}) {
    final best = bestEntry;
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => video || e.report == null
                ? Replay(e.clip!)
                : SwingDetailScreen(
                    session: e.report!,
                    history: entries!
                        .map((v) => v.report)
                        .whereType<SwingSession>()
                        .toList(),
                    reference: best == null
                        ? null
                        : (report: best.report!, path: best.clip!.path),
                    onSaved: (r) {
                      if (mounted) {
                        setState(() => entries = [
                              for (final old in entries!)
                                old.id == e.id
                                    ? (
                                        id: e.id,
                                        time: e.time,
                                        clip: e.clip,
                                        report: r
                                      )
                                    : old
                            ]);
                      }
                    },
                    original:
                        e.report?.sourceId == null ? null : originals[e.id],
                    reanalyze: e.clip == null
                        ? null
                        : () {
                            Navigator.pop(context);
                            reanalyze(entries!.firstWhere((v) => v.id == e.id));
                          },
                    path: e.clip?.path,
                    drills: widget.drills,
                    record: widget.record)));
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home, all = entries ?? <Entry>[];
    final unresolved = all
        .where((e) =>
            e.clip != null &&
            (notes.containsKey(e.clip!.name) || e.report?.checked != true))
        .toList();
    final videos = all.where((e) => e.clip != null).toList();
    final reports = all.where((e) => e.report != null);
    final history = reports.map((e) => e.report!).toList();
    final focus = reports
        .where((e) => e.report!.eligible)
        .take(5)
        .where((e) => e.report!.focusId != null)
        .firstOrNull;
    final count = reports.map((e) => day(e.time)).toSet().length;
    final shown = home
        ? all.take(3).toList()
        : all
            .where((e) => club == 'Club' || e.report?.club == club)
            .where((e) => switch (filter) {
                  'Favorites' => stars.contains(e.id),
                  'Videos' => e.clip != null,
                  'Reports' => e.report != null,
                  _ => true
                })
            .toList();
    final taggable = shown.where((e) => e.report?.clipName != null).toList();
    final scheme = Theme.of(context).colorScheme;
    final groups = <String, List<Entry>>{};
    for (final e in shown) {
      final key = '${day(e.time)}|${e.report?.captureSessionId ?? ""}';
      (groups[key] ??= []).add(e);
    }
    final pair = all.where((e) => selected.contains(e.id)).toList();
    return Scaffold(
        appBar: AppBar(title: Text(home ? 'RangeRep' : 'Library'), actions: [
          if (home)
            IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.tune),
                onPressed: () => widget.go(4)),
          if (!home && !comparing)
            IconButton(
                tooltip: 'Edit tags',
                icon: const Icon(Icons.sell_outlined),
                onPressed: taggable.isEmpty
                    ? null
                    : () async {
                        await Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                                builder: (_) => TagsScreen(taggable)));
                        if (mounted) {
                          club = 'Club';
                          await load();
                        }
                      }),
          if (!home)
            TextButton(
                onPressed: () => setState(() {
                      comparing = !comparing;
                      selected.clear();
                    }),
                child: Text(comparing ? 'Done' : 'Compare'))
        ]),
        bottomNavigationBar: pair.isEmpty
            ? null
            : SafeArea(
                top: false,
                child: FilledButton(
                    onPressed: pair.length != 2
                        ? null
                        : () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                                builder: (_) =>
                                    Compare(pair.reversed.toList()))),
                    child: Text(pair.length == 1
                        ? 'Select another report'
                        : 'Compare two swings'))),
        body: failed
            ? Center(
                child: TextButton(
                    onPressed: loadAgain,
                    child: const Text('Could not load library. Retry')))
            : entries == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(padding: const EdgeInsets.all(16), children: [
                    if (partial)
                      const ListTile(
                          title: Text(
                              "Some past reports could not be read. Your videos are stored separately.")),
                    if (home) ...[
                      Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(
                              color: scheme.primary,
                              borderRadius: BorderRadius.circular(26)),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('YOUR PRACTICE',
                                    style: TextStyle(
                                        letterSpacing: 2,
                                        color: scheme.onPrimary,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 20),
                                Text(
                                    reports.isEmpty
                                        ? 'Start with one swing.'
                                        : '${reports.length} swing reports',
                                    style: TextStyle(
                                        fontSize: 31,
                                        height: 1.08,
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onPrimary)),
                                const SizedBox(height: 8),
                                Text(
                                    count == 0
                                        ? 'Film or import a side view with your full body visible.'
                                        : '$count practice ${count == 1 ? "day" : "days"}  •  ${all.where((e) => e.clip != null).length} videos',
                                    style: TextStyle(color: scheme.onPrimary)),
                                const SizedBox(height: 22),
                                FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                        backgroundColor: scheme.onPrimary,
                                        foregroundColor: scheme.primary),
                                    onPressed: () => widget.go(1),
                                    icon: const Icon(Icons.videocam),
                                    label: const Text('Record or import'))
                              ])),
                      const SizedBox(height: 12),
                      Card(
                          child: ListTile(
                              leading: const Icon(Icons.flag_outlined),
                              title: Text(focus == null
                                  ? 'Pick one drill'
                                  : 'Review ${faultLabels[focus.report!.focusId]!.toLowerCase()}'),
                              subtitle: Text(focus == null
                                  ? 'Try it, then film another swing.'
                                  : 'A recent swing has a drill to try.'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () =>
                                  focus == null ? widget.go(3) : open(focus))),
                      ProgressCard(
                          history,
                          (r) =>
                              open(reports.firstWhere((e) => e.report == r))),
                      Row(children: [
                        const Expanded(child: Text('Recently saved')),
                        TextButton(
                            onPressed: () => widget.go(2),
                            child: const Text('All swings'))
                      ])
                    ] else ...[
                      if (!comparing && videos.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: FilledButton.icon(
                                icon: const Icon(
                                    Icons.auto_awesome_motion_outlined),
                                onPressed: () => batch(videos),
                                label:
                                    Text('Reanalyze all (${videos.length})'))),
                      if (!comparing && unresolved.isNotEmpty)
                        Card(
                            child: ExpansionTile(
                                title:
                                    Text('Review ${unresolved.length} videos'),
                                subtitle: const Text(
                                    'Older reports, unprocessed clips and retry notes'),
                                children: [
                              for (final e in unresolved)
                                ListTile(
                                    title: Text(e.clip!.name),
                                    subtitle: Text(notes[e.clip!.name] ??
                                        'No saved result from the latest checks. Select one swing from setup through finish.'),
                                    trailing: const Icon(Icons.refresh),
                                    onTap: () => reanalyze(e))
                            ])),
                      Wrap(spacing: 6, children: [
                        for (final name in [
                          'All',
                          'Favorites',
                          'Videos',
                          'Reports'
                        ])
                          ChoiceChip(
                              label: Text(name),
                              selected: filter == name,
                              onSelected: (_) => setState(() => filter = name))
                      ]),
                      DropdownButton<String>(
                          value: club,
                          items: [
                            for (final name in clubs)
                              DropdownMenuItem(
                                  value: name,
                                  child:
                                      Text(name == 'Club' ? 'All clubs' : name))
                          ],
                          onChanged: (v) => setState(() => club = v!)),
                      Text(comparing
                          ? 'Select two reports to compare.'
                          : 'Tap a thumbnail to replay or a time to open a report. Set a best swing to overlay compatible reports automatically.')
                    ],
                    if (shown.isEmpty)
                      Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(all.isEmpty
                              ? 'Your first recording will appear here.'
                              : 'No matches. Try another filter.')),
                    for (final group in groups.values) ...[
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                              MaterialLocalizations.of(context)
                                  .formatMediumDate(group.first.time.toLocal()),
                              style: TextStyle(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.bold))),
                      for (final e in group)
                        Card(
                            child: Column(children: [
                          ListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              leading: e.clip == null
                                  ? const Icon(Icons.analytics_outlined)
                                  : InkWell(
                                      onTap: () => open(e, video: true),
                                      child: Thumb(
                                          key: ValueKey(
                                              (e.clip!.path, e.report?.review?['analyzed_at'])),
                                          report: e.report,
                                          clip: e.clip!)),
                              title: Text(
                                  TimeOfDay.fromDateTime(e.time.toLocal())
                                      .format(context)),
                              subtitle: Text(
                                  e.report == null
                                      ? 'Video only'
                                      : 'Tempo · ${tempoLabel(e.report!.tempoRatio)}',
                                  style: TextStyle(
                                      color: scheme.onSurfaceVariant)),
                              trailing: IconButton(
                                  tooltip: 'Favorite',
                                  icon: Icon(
                                      stars.contains(e.id) ? Icons.star : Icons.star_border,
                                      color: scheme.primary),
                                  onPressed: () => toggle(e.id)),
                              onTap: () => open(e, video: filter == 'Videos')),
                          if (!home &&
                              !comparing &&
                              e.clip != null &&
                              benchmarkReady(e.report))
                            Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                    onPressed: () => chooseBest(e),
                                    icon: Icon(
                                        bestKey == BestSwing.key(e.report!)
                                            ? Icons.emoji_events
                                            : Icons.emoji_events_outlined),
                                    label:
                                        Text(bestKey == BestSwing.key(e.report!)
                                            ? 'Best swing · Clear'
                                            : bestKey == null
                                                ? 'Set as best swing'
                                                : 'Make best swing'))),
                          if (!home)
                            Row(children: [
                              if (comparing && e.report != null)
                                TextButton.icon(
                                    onPressed: selected.length == 2 &&
                                            !selected.contains(e.id)
                                        ? null
                                        : () => setState(() {
                                              if (!selected.remove(e.id)) {
                                                selected.add(e.id);
                                              }
                                            }),
                                    icon: Icon(selected.contains(e.id)
                                        ? Icons.check_box
                                        : Icons.check_box_outline_blank),
                                    label: const Text('Compare')),
                              if (!comparing && e.clip != null)
                                Flexible(
                                    flex: 8,
                                    child: TextButton.icon(
                                        onPressed: () => reanalyze(e),
                                        icon: const Icon(Icons.refresh),
                                        label: Text(e.report == null
                                            ? 'Analyze video'
                                            : 'Reanalyze'))),
                              const Spacer(),
                              if (e.clip != null && !comparing)
                                IconButton(
                                    tooltip: 'Delete video',
                                    onPressed: () => removeVideo(e),
                                    icon: const Icon(Icons.delete_outline)),
                              if (e.clip != null)
                                Builder(
                                    builder: (ctx) => IconButton(
                                        tooltip: 'Share video',
                                        icon: const Icon(Icons.ios_share),
                                        onPressed: () async {
                                          final box = ctx.findRenderObject()
                                              as RenderBox;
                                          try {
                                            await shareClip(e.clip!,
                                                origin: box.localToGlobal(
                                                        Offset.zero) &
                                                    box.size);
                                          } catch (_) {
                                            if (ctx.mounted) {
                                              ScaffoldMessenger.of(ctx)
                                                  .showSnackBar(const SnackBar(
                                                      content: Text(
                                                          'Sharing unavailable.')));
                                            }
                                          }
                                        }))
                            ])
                        ]))
                    ]
                  ]));
  }

  void loadAgain() {
    setState(() => failed = false);
    load();
  }
}

class Thumb extends StatefulWidget {
  const Thumb({super.key, required this.clip, this.report});
  final SwingSession? report;
  final StoredClip clip;
  @override
  State<Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<Thumb> {
  static Future<void> queue = Future.value();
  ImageProvider? image;
  @override
  void initState() {
    super.initState();
    queue = queue.then((_) async {
      if (!mounted) return;
      File? temp;
      try {
        final dir = await getTemporaryDirectory();
        temp =
            File('${dir.path}/rr-${DateTime.now().microsecondsSinceEpoch}.jpg');
        await FFmpegKit.executeWithArguments([
          if (widget.report?.checked == true) ...[
            '-ss',
            '${eventMs(widget.report!, 1) / 1000}'
          ],
          '-i',
          widget.clip.path,
          '-frames:v',
          '1',
          '-vf',
          'scale=144:-2',
          temp.path
        ]);
        final bytes = await temp.readAsBytes();
        if (mounted) setState(() => image = MemoryImage(bytes));
      } catch (_) {/* Keep the replay icon. */} finally {
        try {
          await temp?.delete();
        } catch (_) {}
      }
    });
  }

  @override
  Widget build(BuildContext context) => Container(
      width: 78,
      height: 54,
      decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          image: image == null
              ? null
              : DecorationImage(image: image!, fit: BoxFit.cover)),
      child: const Icon(Icons.play_circle_outline));
}

class Replay extends StatefulWidget {
  const Replay(this.clip, {super.key});
  final StoredClip clip;
  @override
  State<Replay> createState() => _ReplayState();
}

class _ReplayState extends State<Replay> {
  late final player = VideoPlayerController.file(File(widget.clip.path));
  late final ready = player.initialize();
  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Replay')),
      body: FutureBuilder(
          future: ready,
          builder: (context, s) {
            if (s.hasError) {
              return const Center(child: Text('Video unavailable'));
            }
            if (!player.value.isInitialized) {
              return const Center(child: CircularProgressIndicator());
            }
            return Column(children: [
              Expanded(
                  child: Center(
                      child: AspectRatio(
                          aspectRatio: player.value.aspectRatio,
                          child: VideoPlayer(player)))),
              VideoProgressIndicator(player,
                  allowScrubbing: true, padding: const EdgeInsets.all(16)),
              SafeArea(
                  child: ValueListenableBuilder(
                      valueListenable: player,
                      builder: (_, v, child) => IconButton(
                          icon: Icon(
                              v.isPlaying ? Icons.pause : Icons.play_arrow),
                          onPressed: v.isPlaying ? player.pause : player.play)))
            ]);
          }));
}

class Compare extends StatelessWidget {
  const Compare(this.pair, {super.key});
  final List<Entry> pair;
  @override
  Widget build(BuildContext context) {
    final a = pair.first.report!, b = pair.last.report!;
    final sameView = a.view == b.view && a.view != 'Unknown';
    final valid = a.eligible && b.eligible && a.handedness == b.handedness;
    final sameClub = a.club == b.club && a.club != 'Club';
    Widget row(String title, String Function(SwingSession) value,
            {String? difference}) =>
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(children: [
              Row(children: [
                Expanded(
                    child: Text(title,
                        style: Theme.of(context).textTheme.titleMedium)),
                if (difference != null) Text(difference)
              ]),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, e) in pair.indexed)
                  Expanded(
                      child: Padding(
                          padding: const EdgeInsets.only(right: 10, top: 5),
                          child: Text(value(e.report!),
                              style: TextStyle(
                                  color: i == 0
                                      ? const Color(0xffdcff78)
                                      : const Color(0xff56caff)))))
              ]),
            ]));
    String? delta(String id) {
      final x = a.faults[id]?.value, y = b.faults[id]?.value;
      if (!valid || !sameClub || x == null || y == null) return null;
      final angle = id == 'loss_of_posture';
      final d = (y - x) * (angle ? 1 : 100);
      return '${d > 0 ? "+" : ""}${d.toStringAsFixed(1)} ${angle ? "°" : "pp"}';
    }

    final dt =
        valid && !reviewTiming(a.tempoRatio) && !reviewTiming(b.tempoRatio)
            ? b.tempoRatio! - a.tempoRatio!
            : null;
    return Scaffold(
        appBar: AppBar(title: const Text('Compare swings')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (pair.every((e) => e.clip != null))
            ReviewPlayer([
              for (final e in pair) (path: e.clip!.path, report: e.report!)
            ]),
          if (!valid || !sameView || !sameClub)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(!valid
                        ? 'Different analysis settings or calibration. Check both reports.'
                        : !sameView
                            ? 'Match the camera angles for movement comparisons.'
                            : a.club == 'Club' || b.club == 'Club'
                                ? 'Club tags missing. Use Edit tags in Library to compare movement changes.'
                                : 'Different clubs. Compare movement with the same club.'))),
          row(
              'Recorded',
              (r) =>
                  '${day(r.timestamp)}\n${TimeOfDay.fromDateTime(r.timestamp.toLocal()).format(context)}'),
          if (dt != null)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(dt.abs() < .05
                    ? 'Both swings had similar tempo ratios.'
                    : dt > 0
                        ? 'The later backswing took longer relative to its downswing.'
                        : 'The later backswing took less time relative to its downswing.')),
          row('Setup', (r) => r.checked ? r.setup : 'Earlier report'),
          row('Tempo', (r) => tempoLabel(r.tempoRatio),
              difference: dt == null
                  ? null
                  : '${dt > 0 ? "+" : ""}${dt.toStringAsFixed(1)}'),
          for (final id in faultIds)
            if (a.supports(id) && b.supports(id) && a.checked && b.checked)
              ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: row(faultLabels[id] ?? id, (r) => reading(r, id),
                      difference: delta(id)),
                  children: [Text(explanations[id]!)]),
          if (sameView)
            Text(a.view == 'Down the line'
                ? 'Head movement requires face-on footage.'
                : 'Hip rise and torso tilt require down-the-line footage.'),
          const Divider(),
          const Text(
              'Changes are later minus earlier. Distances use torso length at setup. pp means percentage points. These are estimates.')
        ]));
  }
}

class PracticeScreen extends StatelessWidget {
  const PracticeScreen({super.key, required this.drills, required this.record});
  final List<Drill> drills;
  final ValueChanged<String?> record;
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Practice')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Choose a focus',
            style: Theme.of(context).textTheme.headlineMedium),
        const Text(
            'Pick one exercise, follow the instructions and film another swing.'),
        const SizedBox(height: 16),
        for (final id in faultIds)
          Card(
              child: ExpansionTile(
                  title: Text(faultLabels[id] ?? id),
                  subtitle: Text(focusHint(id)),
                  children: [
                TextButton.icon(
                    onPressed: () => record(id),
                    icon: const Icon(Icons.videocam_outlined),
                    label: const Text('Record with this focus')),
                for (final d in drills.where((d) => d.fault == id))
                  ListTile(
                      title: Text(d.name),
                      subtitle: Text(
                          '${d.difficulty} · ${d.equipment}\n${d.description}'))
              ])),
        FilledButton(
            onPressed: () => record(null), child: const Text('Record a swing'))
      ]));
}

String focusHint(String id) => switch (id) {
      'head_sway' => 'How far your head shifts sideways.',
      'early_extension' => 'How much higher your hips are at impact.',
      'reverse_pivot' => 'Head shift relative to your hips at the top.',
      _ => 'How much your spine angle changes.'
    };
