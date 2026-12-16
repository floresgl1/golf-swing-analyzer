import 'reanalysis.dart';
import 'swing_history.dart';
import 'swing_phases.dart';
import 'tracking.dart';

typedef ClipWindow = ({int start, int duration});

/// A user's explicit selection takes precedence over automatic localization.
/// For old full-length videos use the prior trajectory only to find a search
/// window. Fresh ML Kit predictions supply every new measurement.
Iterable<ClipWindow> windowsFor(int ms, SwingSession? previous) sync* {
  if (ms <= 0) throw const FormatException('Invalid duration');
  final selected = previous?.sourceDurationMs;
  if (selected != null && previous?.review?['auto_window'] != true) {
    final start = previous!.sourceStartMs;
    if (start < 0 || start >= ms) {
      throw const FormatException('Missing selection');
    }
    yield (start: start, duration: selected.clamp(1, ms - start));
    return;
  }
  if (ms <= 12000) {
    yield (start: 0, duration: ms);
    return;
  }
  final visited = <int>{};
  final hint = suggestedStart(previous);
  if (hint != null) {
    final first = hint.clamp(0, ms - 12000);
    visited.add(first);
    yield (start: first, duration: 12000);
  }
  // Include both ends, overlapping so a swing crossing a boundary can pass.
  for (int start = 0;; start += 8000) {
    final at = start.clamp(0, ms - 12000);
    if (visited.add(at)) yield (start: at, duration: 12000);
    if (at + 12000 >= ms) break;
  }
}

int? suggestedStart(SwingSession? previous) {
  if (previous == null) return null;
  if (previous.sourceDurationMs != null) return previous.sourceStartMs;
  final frames = previous.frames, fps = previous.fps;
  if (frames == null || fps == null || !fps.isFinite || fps <= 0) return null;
  try {
    final data = frames.toFeatures().map(usable).toList();
    final p = detectPhases([for (final f in data) f.wristY],
        fps: fps,
        torso: [for (final f in data) f.torso],
        hipX: [for (final f in data) f.hipX]);
    if (p != null) return (1000 * p.top / fps).round() - 6000;
  } catch (_) {/* Missing legacy features. Search the complete clip. */}
  return null;
}

bool alreadyUpdated(SwingSession? r) =>
    r != null &&
    r.sourceId != null &&
    r.checked &&
    r.thresholdBasis == currentThresholds;

class BatchStopped implements Exception {
  const BatchStopped();
}

/// A job completes only once the caller has durably appended its report.
class BatchQueue<T> {
  BatchQueue(Iterable<T> items)
      : pending = items.toList(),
        total = items.length;
  final List<T> pending;
  final int total;
  final failures = <T, String>{};
  int saved = 0;
  bool stopped = false;
  int get done => saved + failures.length;
  void check() {
    if (stopped) throw const BatchStopped();
  }

  Future<void> run(
      Future<void> Function(T) process, void Function() changed) async {
    while (pending.isNotEmpty && !stopped) {
      final item = pending.first;
      try {
        await process(item);
        saved++;
      } on BatchStopped {
        stopped = true;
        break;
      } on FormatException catch (e) {
        failures[item] = e.message;
      } catch (_) {
        failures[item] = 'Check playback and available storage.';
      }
      pending.removeAt(0);
      changed();
    }
  }
}
