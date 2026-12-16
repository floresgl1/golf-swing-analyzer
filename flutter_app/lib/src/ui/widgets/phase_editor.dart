import 'package:flutter/material.dart';
import '../../analysis/edits.dart';
import '../../analysis/swing_history.dart';
import '../../analysis/tracking.dart';

const phaseNames = ['Address', 'Top', 'Impact', 'Finish'];

class PhaseEditor extends StatefulWidget {
  const PhaseEditor(
      {super.key,
      required this.r,
      required this.currentFrame,
      required this.jump,
      required this.save});
  final SwingSession r;
  final int currentFrame;
  final ValueChanged<int> jump;
  final Future<void> Function(SwingSession) save;
  @override
  State<PhaseEditor> createState() => _Editor();
}

class _Editor extends State<PhaseEditor> {
  late List<int> marks = widget.r.marks;
  int selected = 2;
  bool saving = false;
  String? error;
  @override
  Widget build(BuildContext context) {
    SwingSession? updated;
    String? warning;
    try {
      updated = edited(widget.r, events: marks);
    } on FormatException catch (e) {
      warning = e.message;
    }
    final original = widget.r.review?['automatic_events'];
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<int>(
                        value: selected,
                        items: [
                          for (final (i, name) in phaseNames.indexed)
                            DropdownMenuItem(
                                value: i,
                                child: Text('$name · ${marks[i] + 1}'))
                        ],
                        onChanged: saving
                            ? null
                            : (i) {
                                if (i != null) {
                                  setState(() => selected = i);
                                  widget.jump(marks[i]);
                                }
                              }),
                    TextButton(
                        onPressed: saving
                            ? null
                            : () => setState(() {
                                  marks[selected] = widget.currentFrame;
                                  error = null;
                                }),
                        child: Text('Set frame ${widget.currentFrame + 1}'))
                  ]),
              if (warning != null)
                Text(warning)
              else
                Text(
                    'Updated tempo   ${updated!.tempoRatio!.toStringAsFixed(1)} : 1'),
              if (error != null) Text(error!),
              Wrap(children: [
                FilledButton(
                    onPressed: saving || updated == null
                        ? null
                        : () async {
                            setState(() => saving = true);
                            try {
                              await widget.save(updated!);
                            } catch (_) {
                              if (mounted) {
                                setState(() {
                                  saving = false;
                                  error =
                                      'Could not save. Check storage and try again.';
                                });
                              }
                            }
                          },
                    child: const Text('Save & recalculate')),
                TextButton(
                    onPressed: saving
                        ? null
                        : () => setState(() => marks = original is List
                            ? List<int>.from(original)
                            : widget.r.marks),
                    child: const Text('Reset to detected'))
              ])
            ])));
  }
}
