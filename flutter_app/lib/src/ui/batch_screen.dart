import '../services/retry_notes.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../analysis/batch.dart';
import '../analysis/participant.dart';
import '../analysis/reanalysis.dart';
import '../analysis/tracking.dart';
import '../models/drill.dart';
import '../services/batch_review.dart';

class BatchScreen extends StatefulWidget {
  const BatchScreen(
      {super.key,
      required this.items,
      this.subset = false,
      required this.participant,
      required this.drills});
  final List<Entry> items;
  final bool subset;
  final Participant participant;
  final List<Drill> drills;
  @override
  State<BatchScreen> createState() => _BatchState();
}

class _BatchState extends State<BatchScreen> with WidgetsBindingObserver {
  late final remaining =
      widget.items.where((e) => !alreadyUpdated(e.report)).toList();
  late bool skip = !widget.subset &&
      remaining.isNotEmpty &&
      remaining.length < widget.items.length;
  String view = 'Unknown', club = 'Club', status = '';
  BatchQueue<Entry>? queue;
  bool running = false;
  String? warning;
  List<Entry> get targets => skip ? remaining : widget.items;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (running &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    queue?.stopped = true;
    super.dispose();
  }

  void stop() {
    if (mounted) {
      setState(() {
        queue?.stopped = true;
        status = 'Stopping…';
      });
    }
  }

  Future<void> run() async {
    if (running) return;
    final q = BatchQueue<Entry>(targets);
    setState(() {
      running = true;
      queue = q;
      warning = null;
    });
    try {
      try {
        await WakelockPlus.enable();
      } catch (_) {
        if (mounted) setState(() => warning = 'Keep your screen awake.');
      }
      final store = revisionStore(await getApplicationDocumentsDirectory());
      final notes = await RetryNotes.local();
      Future<void> logNote(String clip, String? reason) async {
        try {
          await notes.set(clip, reason);
        } catch (_) {
          warning = 'Could not save retry notes.';
        }
      }

      await q.run((item) async {
        try {
          if (mounted) setState(() => status = 'Reading video…');
          await reviewVideo(item,
              participant: widget.participant,
              drills: widget.drills,
              fallbackView: view,
              fallbackClub: club,
              check: q.check, progress: (window, fraction) {
            final next = 'Section $window · ${(fraction * 100).round()}%';
            if (mounted && next != status) setState(() => status = next);
          }, save: (r) async {
            await store.append(r);
          });
          await logNote(item.clip!.name, null);
        } on BatchStopped {
          rethrow;
        } catch (e) {
          await logNote(
              item.clip!.name,
              e is FormatException
                  ? e.message
                  : 'Check video playback and storage.');
          rethrow;
        }
      }, () {
        if (mounted) setState(() {});
      });
    } catch (_) {
      warning = 'Unable to access storage. Close this screen and try again.';
    } finally {
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = queue;
    final style = Theme.of(context).textTheme;
    final active = q != null && running && q.pending.isNotEmpty;
    return PopScope(
        canPop: !running,
        child: Scaffold(
            appBar: AppBar(
                automaticallyImplyLeading: !running,
                title: Text(
                    widget.subset ? 'Reanalyze selected' : 'Reanalyze all')),
            bottomNavigationBar: q == null
                ? SafeArea(
                    top: false,
                    minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: FilledButton(
                        onPressed: targets.isEmpty ? null : run,
                        child: Text('Start · ${targets.length} videos')))
                : null,
            body: SafeArea(
                child: ListView(padding: const EdgeInsets.all(20), children: [
              if (q == null) ...[
                Text('${widget.items.length} saved videos',
                    style: style.headlineMedium),
                const SizedBox(height: 12),
                if (widget.subset)
                  const Text(
                      'Only selected videos will be checked. Original reports and videos stay on this phone.')
                else
                  const Text(
                      'Includes all saved videos, even filtered ones. Original videos and reports stay on this phone.'),
                const SizedBox(height: 12),
                const Text(
                    'Keep the app open. This may take several minutes. You can stop and return later.'),
                if (remaining.length < widget.items.length)
                  SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                          'Skip ${widget.items.length - remaining.length} already reanalyzed'),
                      value: skip,
                      onChanged: (v) => setState(() => skip = v)),
                const SizedBox(height: 24),
                Text('Optional defaults', style: style.titleMedium),
                const Text(
                    'Only fill missing tags if the same angle or club applies. Otherwise leave them unknown.'),
                for (final choices in [views, clubs])
                  DropdownButton<String>(
                      isExpanded: true,
                      value: choices == views ? view : club,
                      items: [
                        for (final v in choices)
                          DropdownMenuItem(
                              value: v,
                              child: Text(v == 'Unknown'
                                  ? 'Camera angle · Unknown'
                                  : v == 'Club'
                                      ? 'Club · Unknown'
                                      : v))
                      ],
                      onChanged: (v) => setState(() {
                            if (choices == views) {
                              view = v!;
                            } else {
                              club = v!;
                            }
                          })),
                const SizedBox(height: 20),
              ] else ...[
                Text(
                    active
                        ? 'Video ${q.done + 1} of ${q.total}'
                        : q.pending.isEmpty
                            ? 'Review complete'
                            : 'Review stopped',
                    style: style.headlineSmall),
                const SizedBox(height: 16),
                LinearProgressIndicator(value: q.done / q.total, minHeight: 8),
                const SizedBox(height: 16),
                if (active) Text(status),
                Text(
                    '${q.saved} saved   ·   ${q.failures.length} need review   ·   ${q.pending.length} remaining'),
                if (warning != null) Text(warning!),
                const SizedBox(height: 16),
                if (running) ...[
                  const Text(
                      'Keep RangeRep open. Completed reports are saved as you go.'),
                  OutlinedButton(
                      onPressed: q.stopped ? null : stop,
                      child: const Text('Stop and keep results'))
                ] else ...[
                  if (q.pending.isNotEmpty)
                    const Text(
                        'Open Reanalyze all again and skip finished videos to continue.'),
                  FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Back to Library')),
                  if (q.failures.isNotEmpty)
                    const Text(
                        'Originals kept. Tap a video below to adjust the selection and try it individually.'),
                ],
                for (final f in q.failures.entries)
                  Card(
                      child: ListTile(
                          title: Text(f.key.clip!.name),
                          subtitle: Text(f.value),
                          onTap: running
                              ? null
                              : () => Navigator.pop(context, f.key.id)))
              ]
            ]))));
  }
}
