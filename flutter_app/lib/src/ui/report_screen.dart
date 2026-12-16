import 'package:flutter/material.dart';
import '../analysis/swing_history.dart';
import '../analysis/swing_history_store.dart';
import '../models/drill.dart';
import '../models/swing_analysis.dart';
import 'swing_detail_screen.dart';

/// Fresh and saved reports use the same language and controls.
class ReportScreen extends StatelessWidget {
  const ReportScreen(
      {super.key,
      required this.analysis,
      required this.drills,
      required this.record,
      this.comparison,
      this.writeStatus = HistoryWriteStatus.saved,
      this.clipPath});
  final SwingAnalysis analysis;
  final List<Drill> drills;
  final ValueChanged<String?> record;
  final SwingComparison? comparison;
  final HistoryWriteStatus writeStatus;
  final String? clipPath;
  @override
  Widget build(BuildContext context) => SwingDetailScreen(
      session: analysis.session,
      fresh: true,
      previous: comparison?.previousSession,
      drills: drills,
      record: record,
      path: clipPath,
      failed: writeStatus == HistoryWriteStatus.failed,
      stills: analysis.keyFrames);
}
