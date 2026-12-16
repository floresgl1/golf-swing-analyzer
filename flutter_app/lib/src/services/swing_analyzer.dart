/// Orchestrates the full "record then analyze" pipeline, the mobile equivalent
/// of the Python `faults.main()`:
///   1. extract every frame of the recorded video,
///   2. run pose estimation on each,
///   3. assemble the per-frame trajectory arrays,
///   4. detect swing phases + tempo,
///   5. run the four fault detectors,
///   6. recommend drills for whatever was flagged.
library;

import 'dart:async';
import 'dart:ui' as ui;
import '../analysis/tracking.dart';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../analysis/drill_recommender.dart';
import '../analysis/faults.dart';
import '../analysis/measurement_basis.dart';
import '../analysis/swing_history.dart';
import '../analysis/swing_phases.dart';
import '../models/drill.dart';
import '../models/frame_features.dart';
import '../models/key_frame.dart';
import '../models/swing_analysis.dart';
import 'frame_extractor.dart';
import 'pose_estimator.dart';

/// Thrown when the swing can't be analyzed (e.g. no pose detected in enough
/// frames, so phases can't be located).
class SwingAnalysisException implements Exception {
  /// What to show the golfer.
  final String message;

  /// Why the swing was rejected, in the detector's words rather than the
  /// golfer's — e.g. 'no phases were detected'.
  final String? reason;

  /// Everything measured before the rejection, so the clip can still become a
  /// corpus record.
  ///
  /// **A rejected clip is the most valuable clip there is, and until
  /// 2026-08-20 the app threw it away.** Nothing was written when analysis
  /// hard-failed, so the corpus could only ever contain swings that passed the
  /// gate — which makes the gate's own error rate unmeasurable from it. P1.1
  /// needs negatives, and the app was discarding the very clips a golfer had
  /// already gone to the trouble of filming. See P1.1 in ROADMAP.md.
  final FrameSeries? frames;
  final double? fps;
  final int? frameCount;
  final double? poseCoverageFraction;

  const SwingAnalysisException(
    this.message, {
    this.reason,
    this.frames,
    this.fps,
    this.frameCount,
    this.poseCoverageFraction,
  });

  @override
  String toString() => 'SwingAnalysisException: $message';
}

/// Progress phases reported to the UI while analysis runs.
enum AnalysisStage { extractingFrames, detectingPose, computingReport }

typedef ProgressCallback = void Function(
  AnalysisStage stage,
  double fraction,
);

class SwingAnalyzer {
  SwingAnalyzer({
    required this.drills,
    this.handedness = Handedness.right,
    this.participantId,
    this.captureSessionId,
    FrameExtractor? frameExtractor,
    PoseEstimator? poseEstimator,
  })  : _frameExtractor = frameExtractor ?? FrameExtractor(),
        _poseEstimator = poseEstimator ?? PoseEstimator(handedness: handedness);

  final List<Drill> drills;

  /// Which wrist phase detection tracks. Recorded on every swing so a record
  /// analyzed on the wrong wrist stays identifiable in the corpus.
  final Handedness handedness;

  /// Anonymous golfer these swings belong to.
  final String? participantId;

  /// Groups the swings recorded in one sitting.
  final String? captureSessionId;

  final FrameExtractor _frameExtractor;
  final PoseEstimator _poseEstimator;

  /// Analyze the recorded video at [videoPath]. [onProgress] is optional.
  ///
  /// [targeting] is the fault the golfer chose to work on (a fault id), or null
  /// for a full swing check. All four detectors run either way; targeting only
  /// marks the report's focus and is recorded in the swing history.
  /// [clipName] is the retained recording this swing was measured from, so
  /// the record can be joined back to a watchable video. Null when the clip
  /// could not be kept.
  Future<SwingAnalysis> analyze(
    String videoPath, {
    String? targeting,
    SwingKind swingKind = SwingKind.natural,
    String? calibrationFault,
    String? clipName,
    String view = 'Unknown',
    String club = 'Club',
    int startMs = 0,
    int? durationMs,
    ProgressCallback? onProgress,
  }) async {
    onProgress?.call(AnalysisStage.extractingFrames, 0);
    final extracted = await _frameExtractor.extract(videoPath,
        startMs: startMs, durationMs: durationMs);
    try {
      final features = <FrameFeatures>[];
      final total = extracted.framePaths.length;
      for (var i = 0; i < total; i++) {
        features.add(
          await _poseEstimator.featuresForFrame(extracted.framePaths[i]),
        );
        onProgress?.call(
          AnalysisStage.detectingPose,
          total == 0 ? 1 : (i + 1) / total,
        );
      }

      onProgress?.call(AnalysisStage.computingReport, 1);
      final analysis = _buildReport(
        features,
        extracted.fps,
        targeting,
        swingKind,
        calibrationFault,
        clipName,
      );

      // Preserve address / top / impact stills before the working directory
      // is cleaned up. These are the frames the golfer sees on the report —
      // the visual evidence that the numbers came from a real observation.
      // Reanalysis uses the original video for replay. Skip extra stills.
      final keyFrames = durationMs != null
          ? null
          : await _preserveKeyFrames(
              extracted.framePaths,
              analysis.phases,
              features,
            );

      return SwingAnalysis(
        phases: analysis.phases,
        tempo: analysis.tempo,
        fps: analysis.fps,
        frameCount: analysis.frameCount,
        faults: analysis.faults,
        recommendations: analysis.recommendations,
        session: await _attachReview(
            analysis, features, extracted.framePaths.first, view, club),
        targeting: analysis.targeting,
        keyFrames: keyFrames,
      );
    } finally {
      // Clean up the extracted JPEGs regardless of outcome.
      if (extracted.workingDir.existsSync()) {
        extracted.workingDir.deleteSync(recursive: true);
      }
    }
  }

  Future<SwingSession> _attachReview(SwingAnalysis result,
      List<FrameFeatures> frames, String file, String view, String club) async {
    final p = result.phases;
    final meta = <String, dynamic>{
      'view': view,
      'club': club,
      'events': [p.takeaway, p.top, p.impact, p.finish],
      'coverage': poseCoverage(frames.sublist(p.takeaway, p.impact + 1))
    };
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(file);
      try {
        final img = await ui.ImageDescriptor.encoded(buffer);
        meta['width'] = img.width;
        meta['height'] = img.height;
        img.dispose();
        meta['joints'] = [for (final f in frames) usable(f).joints];
      } finally {
        buffer.dispose();
      }
    } catch (_) {/* Replay without overlays when dimensions are unavailable. */}
    return SwingSession.fromJson(
        {...result.session.toJson(), 'review_v2': meta});
  }

  SwingAnalysis _buildReport(
    List<FrameFeatures> features,
    double fps,
    String? targeting,
    SwingKind swingKind,
    String? calibrationFault,
    String? clipName,
  ) {
    // Assemble parallel arrays, matching the lists built in faults.main().
    final trusted = features.map(usable).toList();
    final eyeX = [for (final f in trusted) f.eyeX];
    final eyeY = [for (final f in trusted) f.eyeY];
    final shX = [for (final f in trusted) f.shoulderX];
    final shY = [for (final f in trusted) f.shoulderY];
    final hipX = [for (final f in trusted) f.hipX];
    final hipY = [for (final f in trusted) f.hipY];
    final torso = [for (final f in trusted) f.torso];
    final wristY = [for (final f in trusted) f.wristY];

    // Stance-bounded localization, live as of 2026-08-20. Passing torso and
    // hipX opts into it; without them this is the peak-based localization that
    // scored **0/14** against device labels, anchoring in the walk-in on every
    // real clip ever measured. Bounded to the stance it scores 12/14 and
    // declines one of the three no-swing clips instead of inventing a swing.
    //
    // A null here now has two meanings, and both are handled by the gate
    // below: fewer than two frames had a pose, OR the golfer never stood still
    // long enough to form a stance. The second is a real answer -- there is no
    // swing in a clip where nobody settled -- and it must NOT fall back to the
    // 0/14 method. See P1.4 in ROADMAP.md.
    final detected = detectPhases(
      wristY,
      fps: fps,
      torso: torso,
      hipX: hipX,
    );

    // Hard fail rather than reporting around the gap. Showing tempo with the
    // verdicts suppressed would invite the surviving numbers to be read as
    // meaningful — the same failure in a smaller costume. If there was no
    // swing there is nothing for the app to say about it.
    final reason =
        implausibleSwing(detected) ?? trackingIssue(features, detected!, fps);
    if (reason != null) {
      // Carry the measurements out with the rejection. The golfer sees the
      // message; the corpus gets a negative it can be scored against.
      throw SwingAnalysisException(
        "Couldn't find a swing in that clip — $reason. "
        'Try filming from the side, with your whole body in frame '
        'and the camera still.',
        reason: reason,
        frames: FrameSeries.fromFeatures(features),
        fps: fps,
        frameCount: features.length,
        poseCoverageFraction: poseCoverage(features),
      );
    }

    // Non-null past the guard: implausibleSwing returns a reason for null.
    final phases = detected!;

    final head = detectHeadMovement(eyeX, eyeY, torso, phases, fps: fps);
    final pivot = detectReversePivot(eyeX, hipX, torso, phases, fps: fps);
    final extension = detectEarlyExtension(hipY, torso, phases, fps: fps);
    final posture = detectLossOfPosture(shX, shY, hipX, hipY, phases, fps: fps);

    final faultVerdicts = <FaultVerdict>[
      FaultVerdict(
        id: faultHeadSway,
        label: faultLabels[faultHeadSway]!,
        flagged: head.flagged,
        measured: head.lateral,
        reference: swayThreshold,
        detail: _headSwayDetail(head),
      ),
      FaultVerdict(
        id: faultReversePivot,
        label: faultLabels[faultReversePivot]!,
        flagged: pivot.flagged,
        measured: pivot.reverse,
        reference: reversePivotThreshold,
        detail: _reversePivotDetail(pivot),
      ),
      FaultVerdict(
        id: faultEarlyExtension,
        label: faultLabels[faultEarlyExtension]!,
        flagged: extension.flagged,
        measured: extension.rise,
        reference: earlyExtensionThreshold,
        detail: _earlyExtensionDetail(extension),
      ),
      FaultVerdict(
        id: faultLossOfPosture,
        label: faultLabels[faultLossOfPosture]!,
        flagged: posture.flagged,
        measured: posture.straighten,
        reference: postureThreshold,
        isAngle: true,
        detail: _lossOfPostureDetail(posture),
      ),
    ];

    final flaggedIds =
        faultVerdicts.where((f) => f.flagged).map((f) => f.id).toList();
    final recommendations = recommendDrills(flaggedIds, drills);

    final tempo = swingTempo(phases, fps);
    return SwingAnalysis(
      phases: phases,
      tempo: tempo,
      fps: fps,
      frameCount: features.length,
      faults: faultVerdicts,
      recommendations: recommendations,
      targeting: targeting,
      session: buildSession(
        head: head,
        pivot: pivot,
        extension: extension,
        posture: posture,
        tempo: tempo,
        targeting: targeting,
        // Capture context: none of this survives the frame cleanup below, so it
        // is written now or lost for this swing permanently.
        fps: fps,
        frameCount: features.length,
        handedness: handedness,
        poseCoverageFraction: poseCoverage(features),
        frames: FrameSeries.fromFeatures(features),
        // Grouping and provenance: who, which sitting, and what these numbers
        // mean. The basis stamps are what stop a value recorded now from being
        // compared with one recorded after P0.2 moves the thresholds.
        participantId: participantId,
        captureSessionId: captureSessionId,
        appVersion: appVersion,
        valueBasis: valueBasis,
        thresholdBasis: thresholdBasis,
        swingKind: swingKind,
        calibrationFault: calibrationFault,
        clipName: clipName,
      ),
    );
  }

  /// Copy the address / top / impact JPEGs to a persistent directory so the
  /// report screen can show them. Returns null on any failure — a missing
  /// montage must never block the report.
  Future<List<KeyFrame>?> _preserveKeyFrames(
    List<String> framePaths,
    SwingPhases phases,
    List<FrameFeatures> features,
  ) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = await Directory(p.join(docs.path, 'key_frames'))
          .create(recursive: true);

      // The three frames that tell the story of a swing.
      final entries = <_KeyFrameSpec>[
        _KeyFrameSpec('Address', phases.takeaway, features),
        _KeyFrameSpec('Top', phases.top, features),
        _KeyFrameSpec('Impact', phases.impact, features),
      ];

      final stamp = DateTime.now().millisecondsSinceEpoch;
      final result = <KeyFrame>[];
      for (final entry in entries) {
        if (entry.index < 0 || entry.index >= framePaths.length) continue;
        final source = File(framePaths[entry.index]);
        if (!source.existsSync()) continue;
        final dest = p.join(
          dir.path,
          '${stamp}_${entry.label.toLowerCase()}.jpg',
        );
        await source.copy(dest);
        result.add(KeyFrame(
          imagePath: dest,
          label: entry.label,
          frameIndex: entry.index,
          features:
              entry.index < features.length ? features[entry.index] : null,
        ));
      }
      return result.isEmpty ? null : result;
    } catch (_) {
      // Storage hiccup: the report still works without stills.
      return null;
    }
  }

  Future<void> dispose() => _poseEstimator.dispose();

  // ---------------------------------------------------------------------------
  // Fault detail copy — written for a golfer, not a log file.
  //
  // Each detail sits under a "Possible" or "Not flagged" badge and next to a
  // MeasurementGauge, so it does not need to restate both numbers — the gauge
  // draws them. The text says what was observed, in terms that mean something
  // to someone holding a club. The gauge line beneath carries the numeric
  // precision for anyone who wants it.
  //
  // THE CONSTRAINT (ROADMAP § Product voice): every hedge the old copy carried
  // is preserved. The tentative framing is structural (the badge), so the
  // detail itself stays plain — describing the measurement, not diagnosing the
  // swing. "Your head drifted sideways" is an observation; "you have head
  // sway" would be a diagnosis the thresholds can't support.
  // ---------------------------------------------------------------------------

  static String _headSwayDetail(HeadMovementResult head) {
    final lateralWord = head.flagged ? 'drifted' : 'stayed fairly quiet';
    final dip = head.vertical.isFinite && head.vertical.abs() > 0.02
        ? ' Dipped ${_fmt(head.vertical)} vertically.'
        : '';
    return head.flagged
        ? 'Your head $lateralWord from address to impact.$dip'
        : 'Your head $lateralWord through the swing.$dip';
  }

  static String _reversePivotDetail(ReversePivotResult pivot) {
    return pivot.flagged
        ? 'Your spine leaned toward the target at the top instead of '
            'loading behind the ball.'
        : 'Good weight loading — spine stayed behind the ball at the top.';
  }

  static String _earlyExtensionDetail(EarlyExtensionResult ext) {
    return ext.flagged
        ? 'Your hips moved toward the ball during the downswing. '
            'Try to keep them back through impact.'
        : 'Hips stayed in posture through the downswing.';
  }

  static String _lossOfPostureDetail(LossOfPostureResult posture) {
    final change = posture.straighten;
    if (!change.isFinite) return 'Spine angle could not be measured.';
    return posture.flagged
        ? 'Your spine straightened ${_fmtDeg(change.abs())} from address to '
            'impact — try to hold your tilt through the ball.'
        : 'Good posture — spine angle held steady through impact.';
  }

  static String _fmt(double v) => v.isFinite ? v.toStringAsFixed(2) : '—';
  static String _fmtDeg(double v) =>
      v.isFinite ? '${v.toStringAsFixed(0)}°' : '—';
}

/// Bundles a key frame spec for [SwingAnalyzer._preserveKeyFrames].
class _KeyFrameSpec {
  final String label;
  final int index;
  final List<FrameFeatures> features;
  const _KeyFrameSpec(this.label, this.index, this.features);
}
