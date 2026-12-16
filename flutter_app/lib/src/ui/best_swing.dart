import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../analysis/swing_history_store.dart';
import '../analysis/reanalysis.dart';
import '../analysis/swing_history.dart';
import '../analysis/tracking.dart';
import '../services/clip_store.dart';
import 'widgets/pose_lines.dart';
import 'widgets/review_player.dart';
import 'widgets/comparison.dart';

bool benchmarkReady(SwingSession? r) =>
    r != null && r.eligible && r.clipName != null && setupOf(r) != null;
bool canPair(SwingSession a, SwingSession b) =>
    a.clipName != b.clipName &&
    benchmarkReady(a) &&
    benchmarkReady(b) &&
    compatible(a, b) &&
    PhaseMap(a, b).valid;

// Save only a local identifier. Resolve edits against the latest report.
// Never construct a path from the contents of the preferences file.
class BestSwing {
  final Directory dir;
  BestSwing(this.dir);
  File get file => File('${dir.path}/best-swing.txt');
  static String key(SwingSession r) =>
      '${r.timestamp.microsecondsSinceEpoch}/${r.clipName}';
  Future<String?> read() async {
    try {
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> set(String? id) async {
    if (id == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    final tmp = await File('${file.path}.tmp').writeAsString(id, flush: true);
    await tmp.rename(file.path);
  }

  static Future<({ReplaySource? best, List<SwingSession> history})> forNew(
      SwingSession current) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final id = await BestSwing(dir).read();

      final revisions = Revisions((await revisionStore(dir).load()).sessions);
      final history = await SwingHistoryStore(
              File('${dir.path}/swing_history.jsonl'),
              legacyFile: File('${dir.path}/swing_history.json'))
          .load();
      final reports = [
        ...history.sessions.map(revisions.current),
        ...revisions.videos.values
      ];
      if (id == null) return (best: null, history: reports);
      final clips = await (await ClipStore.forApp()).list();
      for (final r in reports) {
        if (key(r) != id || !canPair(r, current)) continue;
        final clip = clips.where((c) => c.name == r.clipName).firstOrNull;
        if (clip != null) {
          return (best: (path: clip.path, report: r), history: reports);
        }
      }
      return (best: null, history: reports);
    } catch (_) {/* A missing reference must never block the current replay. */}
    return (best: null, history: const <SwingSession>[]);
  }
}
