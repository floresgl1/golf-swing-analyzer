import 'dart:convert';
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
  const SwingsScreen({super.key, required this.home, required this.go});
  final bool home;
  final ValueChanged<int> go;
  @override
  State<SwingsScreen> createState() => _SwingsState();
}

typedef Entry = ({
  SwingSession? report,
  StoredClip? clip,
  DateTime time,
  String id
});

class _SwingsState extends State<SwingsScreen> {
  List<Entry>? entries;
  final stars = <String>{};
  final selected = <String>{};
  late File prefs;
  String filter = 'All';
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
      final files = {
        for (final c in await (await ClipStore.forApp()).list()) c.name: c
      };
      final all = <Entry>[
        for (final (i, r) in history.sessions.indexed)
          (
            report: r,
            clip: files.remove(r.clipName),
            time: r.timestamp,
            id: '${r.timestamp.toIso8601String()}-$i'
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

  void open(Entry e, {bool video = false}) {
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => video || e.report == null
                ? Replay(e.clip!)
                : SwingDetailScreen(session: e.report!)));
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home, all = entries ?? <Entry>[];
    final reports = all.where((e) => e.report != null);
    final count = reports.map((e) => day(e.time)).toSet().length;
    final shown = home
        ? all.take(3).toList()
        : all
            .where((e) => switch (filter) {
                  'Favorites' => stars.contains(e.id),
                  'Videos' => e.clip != null,
                  'Reports' => e.report != null,
                  _ => true
                })
            .toList();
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
          if (!home && selected.isNotEmpty)
            TextButton(
                onPressed: () => setState(selected.clear),
                child: const Text('Clear'))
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
                                builder: (_) => Compare(pair))),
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
                              title: const Text('Pick one drill'),
                              subtitle: const Text(
                                  'Try it, then film another swing.'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => widget.go(3))),
                      Row(children: [
                        const Expanded(child: Text('Recently saved')),
                        TextButton(
                            onPressed: () => widget.go(2),
                            child: const Text('All swings'))
                      ])
                    ] else ...[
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
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                              'Select two reports to compare. Tap a thumbnail to replay.'))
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
                                          key: ValueKey(e.clip!.path),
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
                                      stars.contains(e.id)
                                          ? Icons.star
                                          : Icons.star_border,
                                      color: scheme.primary),
                                  onPressed: () => toggle(e.id)),
                              onTap: () => open(e, video: filter == 'Videos')),
                          if (!home)
                            Row(children: [
                              if (e.report != null)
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
                              const Spacer(),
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
  const Thumb({super.key, required this.clip});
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
      width: 54,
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
    Widget row(String title, String Function(SwingSession) value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(children: [
          Expanded(child: Text(title)),
          for (final e in pair)
            Expanded(child: Text(value(e.report!), textAlign: TextAlign.center))
        ]));
    return Scaffold(
        appBar: AppBar(title: const Text('Compare swings')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          row(
              'Recorded',
              (r) =>
                  '${day(r.timestamp)}\n${TimeOfDay.fromDateTime(r.timestamp.toLocal()).format(context)}'),
          row('Tempo', (r) => tempoLabel(r.tempoRatio)),
          for (final id in faultIds)
            row(faultLabels[id] ?? id, (r) {
              final v = r.faults[id]?.value;
              return v == null ? '—' : formatFaultValue(id, v);
            }),
          const Divider(),
          const Text(
              'These are estimates. Compare swings filmed from the same angle with the same club. Different versions can measure differently.'),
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
      'early_extension' => 'Whether your hips move toward the ball.',
      'reverse_pivot' => 'Which way your torso leans at the top.',
      _ => 'How much your spine angle changes.'
    };
