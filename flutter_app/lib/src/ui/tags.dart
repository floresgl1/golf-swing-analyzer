import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../analysis/edits.dart';
import '../analysis/reanalysis.dart';
import '../analysis/swing_history.dart';
import '../analysis/tracking.dart';
import '../services/batch_review.dart';

Future<void> saveRevision(SwingSession r) async {
  await revisionStore(await getApplicationDocumentsDirectory()).append(r);
}

class TagsScreen extends StatefulWidget {
  const TagsScreen(this.items, {super.key, this.preselect = false});
  final List<Entry> items;
  final bool preselect;
  @override
  State<TagsScreen> createState() => _Tags();
}

class _Tags extends State<TagsScreen> {
  late final selected = <String>{
    if (widget.preselect)
      for (final e in widget.items) e.id
  };
  String? view, club;
  bool busy = false;
  String? warning;
  Future<void> apply() async {
    setState(() => busy = true);
    try {
      final store = revisionStore(await getApplicationDocumentsDirectory());
      for (final e in widget.items) {
        if (!selected.contains(e.id)) continue;
        await store.append(edited(e.report!, view: view, club: club));
        selected.remove(e.id);
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          warning =
              'Could not save all tags. Remaining reports are still selected.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: Scaffold(
          appBar: AppBar(
              automaticallyImplyLeading: !busy, title: const Text('Edit tags')),
          bottomNavigationBar: SafeArea(
              minimum: const EdgeInsets.all(14),
              child: FilledButton(
                  onPressed:
                      busy || selected.isEmpty || view == null && club == null
                          ? null
                          : apply,
                  child: Text(busy
                      ? 'Saving…'
                      : 'Apply to ${selected.length} swings'))),
          body: AbsorbPointer(
              absorbing: busy,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                const Text(
                    'Change the selected reports without rerunning video analysis. Angle determines which measurements are shown.'),
                for (final options in [views, clubs])
                  DropdownButton<String>(
                      isExpanded: true,
                      value: options == views ? view : club,
                      items: [
                        DropdownMenuItem(
                            value: null,
                            child: Text(options == views
                                ? 'Keep camera angles'
                                : 'Keep clubs')),
                        for (final v in options)
                          DropdownMenuItem(
                              value: v,
                              child: Text(v == 'Club'
                                  ? 'Clear club'
                                  : v == 'Unknown'
                                      ? 'Clear angle'
                                      : v))
                      ],
                      onChanged: (v) => setState(() {
                            if (options == views) {
                              view = v;
                            } else {
                              club = v;
                            }
                          })),
                if (warning != null) Text(warning!),
                TextButton(
                    onPressed: () => setState(() {
                          if (selected.length == widget.items.length) {
                            selected.clear();
                          } else {
                            selected.addAll(widget.items.map((e) => e.id));
                          }
                        }),
                    child: Text(selected.length == widget.items.length
                        ? 'Deselect all'
                        : 'Select all shown')),
                for (final e in widget.items)
                  CheckboxListTile(
                      value: selected.contains(e.id),
                      title: Text(
                          '${MaterialLocalizations.of(context).formatMediumDate(e.time.toLocal())} · ${TimeOfDay.fromDateTime(e.time.toLocal()).format(context)}'),
                      subtitle: Text(
                          '${e.report!.view} · ${e.report!.club == "Club" ? "Untagged" : e.report!.club}\n${e.report!.clipName}'),
                      onChanged: (yes) => setState(() {
                            if (yes == true) {
                              selected.add(e.id);
                            } else {
                              selected.remove(e.id);
                            }
                          }))
              ]))));
}
