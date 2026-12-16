import 'dart:io';
import 'swing_history.dart';
import 'swing_history_store.dart';

/// A second history stream keeps original measurements and capture order
/// untouched. Each revision belongs to one original Library row.
SwingHistoryStore revisionStore(Directory dir) =>
    SwingHistoryStore(File('${dir.path}/swing_revisions.jsonl'));

extension RevisedSwing on SwingSession {
  String? get sourceId => reviewMetadata?['source_id'] as String?;
  int get sourceStartMs => reviewMetadata?['source_start_ms'] as int? ?? 0;
  int? get sourceDurationMs => reviewMetadata?['source_duration_ms'] as int?;
}

SwingSession asRevision(SwingSession result,
    {required String id,
    required DateTime recorded,
    required int startMs,
    required int durationMs,
    bool automatic = false}) {
  if (result.reviewMetadata == null ||
      result.clipName == null ||
      startMs < 0 ||
      durationMs <= 0 ||
      durationMs > 12000) {
    throw ArgumentError('Incomplete reanalysis result');
  }
  return SwingSession.fromJson({
    ...result.toJson(),
    'timestamp': formatIsoWithOffset(recorded),
    'review_v2': {
      ...result.reviewMetadata!,
      'source_id': id,
      if (automatic) 'auto_window': true,
      'recorded_us': recorded.microsecondsSinceEpoch,
      'source_start_ms': startMs,
      'source_duration_ms': durationMs,
      'analyzed_at': result.timestamp.toUtc().toIso8601String()
    }
  });
}

String historyId(SwingSession report, int index) =>
    '${report.timestamp.toIso8601String()}-$index';

/// Match the capture by file and instant rather than list position. The
/// position can change when a damaged line is skipped or time zones change.
class Revisions {
  final _latest = <(String, int), SwingSession>{};
  final videos = <String, SwingSession>{};
  Revisions(Iterable<SwingSession> revisions) {
    for (final r in revisions) {
      final clip = r.clipName;
      if (clip == null || r.sourceId == null) continue;
      if (r.sourceId == clip) {
        videos[clip] = r;
      } else {
        _latest[(
          clip,
          r.reviewMetadata?['recorded_us'] as int? ??
              r.timestamp.microsecondsSinceEpoch
        )] = r;
      }
    }
  }
  SwingSession current(SwingSession original) =>
      _latest[(
        original.clipName ?? '',
        original.timestamp.microsecondsSinceEpoch
      )] ??
      original;
}
