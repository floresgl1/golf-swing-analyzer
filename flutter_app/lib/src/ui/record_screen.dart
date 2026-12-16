import 'range_screen.dart';
import '../services/swing_analyzer.dart';
import 'dart:async';
import 'dart:io';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import '../analysis/tracking.dart';
import 'package:image_picker/image_picker.dart';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analysis/participant.dart';
import '../analysis/swing_history.dart';

import '../models/drill.dart';
import 'swing_preview_screen.dart';
import 'theme/app_theme.dart';

/// First screen: full-bleed camera viewfinder with a circular shutter button,
/// focus picker, framing guide, and elapsed timer. When recording stops, hands
/// the clip to the analysis screen ("record then analyze").
class RecordScreen extends StatefulWidget {
  const RecordScreen({
    super.key,
    required this.drills,
    required this.cameras,
    required this.participant,
    required this.captureSession,
    required this.lockTabs,
    this.initialFocus,
  });

  final List<Drill> drills;
  final List<CameraDescription> cameras;

  /// The anonymous local golfer these swings belong to. Updated by the shell
  /// when Profile saves changes, so [didUpdateWidget] picks up the latest.
  final Participant participant;

  /// Groups every swing recorded in this run of the app.
  final CaptureSession captureSession;
  final ValueChanged<bool> lockTabs;
  final String? initialFocus;

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  CameraController? _controller;
  Future<void>? _initFuture;
  bool _isRecording = false;
  double _zoom = 1, _baseZoom = 1, _maxZoom = 1;
  bool _busy = false;
  String? framing;
  Future<void> checkFrame() async {
    final camera = _controller;
    if (_busy ||
        camera == null ||
        _isRecording ||
        _selfTimerRemaining != null) {
      return;
    }
    _busy = true;
    setState(() => framing = 'Step into frame · 5 s');
    final detector = PoseDetector(
        options: PoseDetectorOptions(mode: PoseDetectionMode.single));
    File? photo;
    try {
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted || camera != _controller) return;
      photo = File((await camera.takePicture()).path);
      final poses =
          await detector.processImage(InputImage.fromFilePath(photo.path));
      final ok = poses.length == 1 &&
          [
            PoseLandmarkType.nose,
            PoseLandmarkType.leftShoulder,
            PoseLandmarkType.rightShoulder,
            PoseLandmarkType.leftHip,
            PoseLandmarkType.rightHip,
            PoseLandmarkType.leftAnkle,
            PoseLandmarkType.rightAnkle
          ].every((p) => (poses.single.landmarks[p]?.likelihood ?? 0) >= .65);
      if (mounted) {
        setState(() =>
            framing = ok ? 'Head to ankles detected' : 'Step back into view');
      }
    } catch (_) {
      if (mounted) setState(() => framing = 'Check unavailable');
    } finally {
      try {
        await photo?.delete();
      } catch (_) {}
      _busy = false;
      await detector.close();
      if (mounted) {
        await Future<void>.delayed(const Duration(seconds: 4));
        if (mounted && !_busy) setState(() => framing = null);
      }
    }
  }

  Future<void> _range() async {
    if (_busy || _isRecording || _selfTimerRemaining != null) return;
    if (widget.participant.calibrationMode) {
      _notice('Turn off calibration in Settings for range mode.');
      return;
    }
    _busy = true;
    final rangeAnalyzer = SwingAnalyzer(
        drills: widget.drills,
        handedness: _handedness,
        participantId: widget.participant.id,
        captureSessionId: widget.captureSession.id);
    try {
      await Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (_) => RangeScreen(
                  cameras: widget.cameras,
                  initialZoom: _zoom,
                  onZoom: (v, max) {
                    if (mounted) {
                      setState(() {
                        _zoom = v;
                        _maxZoom = max;
                      });
                    }
                  },
                  camera: _controller!,
                  initialView: view,
                  focus: _targeting,
                  analyzer: rangeAnalyzer)));
    } finally {
      _busy = false;
    }
  }

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _import() async {
    if (_busy || _isRecording || _selfTimerRemaining != null) return;
    _busy = true;
    try {
      final video = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (mounted && video != null) _preview(video.path, imported: true);
    } catch (_) {
      _notice('Could not open video. Check Photos access and try again.');
    } finally {
      _busy = false;
    }
  }

  Future<void> _switch() async {
    if (_busy || _isRecording || _selfTimerRemaining != null) return;
    _busy = true;
    final old = _controller!;
    final next = widget.cameras.firstWhere(
        (c) => c.lensDirection != old.description.lensDirection,
        orElse: () => old.description);
    try {
      setState(() => _initFuture = Completer<void>().future);
      await old.dispose();
      if (mounted) _setupCamera(next);
    } catch (_) {
      if (mounted) _setupCamera(old.description);
    } finally {
      _busy = false;
    }
  }

  Future<void> _setZoom(double v) async {
    final camera = _controller;
    if (camera == null || !camera.value.isInitialized || _busy) return;
    final level = v.clamp(1.0, _maxZoom).toDouble();
    try {
      await camera.setZoomLevel(level);
      if (mounted && camera == _controller) setState(() => _zoom = level);
    } catch (_) {
      _notice('Zoom unavailable for this camera.');
    }
  }

  /// The fault the golfer wants to work on this swing, or null for a full swing
  /// check. Every detector still runs; this only sets the report's focus.
  String? _targeting;
  String view = 'Face-on';

  /// Which hand the golfer swings with. This is not cosmetic: it picks the
  /// wrist phase detection tracks, and every measurement is sampled at the
  /// frame indices that produces. Analyzing a lefty as right-handed measures
  /// the trail wrist and yields meaningless phases.
  ///
  /// Remembered on the participant record, so it survives app restarts and does
  /// not silently revert to right-handed for a lefty who set it last week.
  late Handedness _handedness;

  /// Derived from the participant's calibration mode — set in Profile, read
  /// here. No longer local state: the ROADMAP requires the calibration
  /// controls off the viewfinder and behind a Profile toggle.
  SwingKind get _swingKind => widget.participant.calibrationMode
      ? SwingKind.calibration
      : SwingKind.natural;

  String get _calibrationFault =>
      widget.participant.calibrationFault ?? faultIds.first;

  /// Elapsed recording timer.
  Timer? _elapsedTimer;
  Duration _elapsed = Duration.zero;

  /// Self-timer countdown. Null when not counting down.
  int? _selfTimerRemaining;
  Timer? _selfTimer;

  @override
  void initState() {
    super.initState();
    _targeting = widget.initialFocus;
    if (["loss_of_posture", "early_extension"].contains(_targeting)) {
      view = "Down the line";
    }
    _handedness = widget.participant.handedness ?? Handedness.right;
    if (widget.cameras.isNotEmpty) {
      _setupCamera(widget.cameras.first);
    }
  }

  @override
  void didUpdateWidget(covariant RecordScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.participant.id != widget.participant.id) {
      // Participant changed (e.g. Profile saved) — pick up new handedness.
      _handedness = widget.participant.handedness ?? _handedness;
    }
  }

  void _setupCamera(CameraDescription camera) {
    final controller = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: Platform.isIOS ? ImageFormatGroup.bgra8888 : null,
    );
    _controller = controller;
    _zoom = _maxZoom = 1;
    _initFuture = controller.initialize().then((_) async {
      try {
        final max = await controller.getMaxZoomLevel();
        if (mounted && controller == _controller) {
          _maxZoom = max.clamp(1.0, 5.0).toDouble();
        }
      } catch (_) {}
    });
    setState(() {});
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _selfTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  void _startElapsedTimer() {
    _elapsed = Duration.zero;
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsed += const Duration(seconds: 1));
    });
  }

  void _stopElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
  }

  String get _elapsedLabel {
    final minutes = _elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = _elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  /// Start a 3-second countdown before recording begins. Gives the golfer time
  /// to step back from the phone.
  void _startSelfTimer() {
    if (_busy) return;
    SystemSound.play(SystemSoundType.click);
    setState(() => _selfTimerRemaining = 3);
    HapticFeedback.mediumImpact();
    _selfTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final remaining = (_selfTimerRemaining ?? 0) - 1;
      if (remaining <= 0) {
        timer.cancel();
        setState(() => _selfTimerRemaining = null);
        _startRecording();
      } else {
        HapticFeedback.lightImpact();
        SystemSound.play(SystemSoundType.click);
        setState(() => _selfTimerRemaining = remaining);
      }
    });
  }

  void _cancelSelfTimer() {
    _selfTimer?.cancel();
    _selfTimer = null;
    if (mounted) setState(() => _selfTimerRemaining = null);
  }

  Future<void> _startRecording() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (_busy) return;
    _busy = true;
    widget.lockTabs(true);
    try {
      await controller.startVideoRecording();
    } catch (_) {
      if (mounted) widget.lockTabs(false);
      _notice('Recording could not start.');
      return;
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    _startElapsedTimer();
    SystemSound.play(SystemSoundType.click);
    setState(() => _isRecording = true);
  }

  Future<void> _stopRecording() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (_busy) return;
    _busy = true;
    late XFile file;
    try {
      file = await controller.stopVideoRecording();
    } catch (_) {
      _notice('Could not save recording. Try again.');
      return;
    } finally {
      _busy = false;
      if (mounted) {
        _stopElapsedTimer();
        setState(() => _isRecording = false);
        widget.lockTabs(false);
      }
    }
    if (!mounted) return;
    _preview(file.path);
  }

  void _preview(String path, {bool imported = false}) {
    HapticFeedback.heavyImpact();

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwingPreviewScreen(
          videoPath: path,
          initialView: imported ? 'Unknown' : view,
          record: (id) {
            if (mounted) setState(() => _targeting = id);
          },
          imported: imported,
          drills: widget.drills,
          handedness: _handedness,
          targeting: _targeting,
          participantId: widget.participant.id,
          captureSessionId: widget.captureSession.id,
          swingKind: _swingKind,
          calibrationFault: _calibrationFault,
        ),
      ),
    );
  }

  void _onShutterTap() {
    if (_selfTimerRemaining != null) {
      _cancelSelfTimer();
      return;
    }
    if (_isRecording) {
      _stopRecording();
    } else {
      _startRecording();
    }
  }

  void _onSelfTimerTap() {
    if (_selfTimerRemaining != null) {
      _cancelSelfTimer();
      return;
    }
    if (_isRecording) return;
    _startSelfTimer();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cameras.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Record')),
        body: Center(
            child: FilledButton.icon(
                onPressed: _import,
                icon: const Icon(Icons.video_library),
                label: const Text('Import video'))),
      );
    }

    return Scaffold(
      // Edge-to-edge: no AppBar, camera fills the screen.
      extendBodyBehindAppBar: true,
      body: FutureBuilder<void>(
        future: _initFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Camera unavailable. Check camera access.'),
                FilledButton(
                    onPressed: _import, child: const Text('Import video'))
              ]),
            );
          }
          return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (_) => _baseZoom = _zoom,
              onScaleUpdate: (d) {
                if (d.pointerCount > 1 && !_isRecording) {
                  _setZoom(_baseZoom * d.scale);
                }
              },
              child: _ViewfinderLayout(
                framing: framing,
                checkFrame: checkFrame,
                range: _range,
                view: view,
                onView: (v) => setState(() => view = v),
                controller: _controller!,
                isRecording: _isRecording,
                selfTimerRemaining: _selfTimerRemaining,
                elapsed: _elapsedLabel,
                elapsedSeconds: _elapsed.inSeconds,
                targeting: _targeting,
                onImport: _import,
                switchCamera: widget.cameras.any((c) =>
                        c.lensDirection !=
                        _controller!.description.lensDirection)
                    ? _switch
                    : null,
                zoom: _zoom,
                maxZoom: _maxZoom,
                changeZoom: _setZoom,
                onTargetingChanged: _isRecording
                    ? null
                    : (value) => setState(() => _targeting = value),
                onShutterTap: _onShutterTap,
                onSelfTimerTap: _onSelfTimerTap,
              ));
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Viewfinder layout — camera + overlays
// ---------------------------------------------------------------------------

class _ViewfinderLayout extends StatelessWidget {
  const _ViewfinderLayout({
    required this.framing,
    required this.range,
    required this.checkFrame,
    required this.view,
    required this.onView,
    required this.controller,
    required this.isRecording,
    required this.selfTimerRemaining,
    required this.elapsed,
    required this.elapsedSeconds,
    required this.targeting,
    required this.onImport,
    required this.switchCamera,
    required this.zoom,
    required this.maxZoom,
    required this.changeZoom,
    required this.onTargetingChanged,
    required this.onShutterTap,
    required this.onSelfTimerTap,
  });

  final String? framing;
  final VoidCallback range;
  final VoidCallback checkFrame;
  final String view;
  final ValueChanged<String> onView;
  final CameraController controller;
  final bool isRecording;
  final int? selfTimerRemaining;
  final String elapsed;
  final int elapsedSeconds;
  final String? targeting;
  final VoidCallback onImport;
  final VoidCallback? switchCamera;
  final double zoom, maxZoom;
  final ValueChanged<double> changeZoom;
  final ValueChanged<String?>? onTargetingChanged;
  final VoidCallback onShutterTap;
  final VoidCallback onSelfTimerTap;

  @override
  Widget build(BuildContext context) {
    final sc = SwingColors.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // Camera preview — center-cropped to the screen aspect ratio.
        //
        // CameraPreview wraps an AspectRatio, which cannot honor its ratio
        // under the tight constraints a non-positioned Stack child receives.
        // Without this fix the preview stretches to the screen shape, which
        // distorts what the golfer frames against — a measurement-quality
        // issue, not a cosmetic one. FittedBox.cover sizes the child at its
        // natural ratio and then scales + center-crops to fill the parent.
        //
        // previewSize is reported in landscape orientation by the camera
        // plugin, so width↔height are swapped for portrait display.
        Positioned.fill(
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: controller.value.previewSize?.height ?? 1,
              height: controller.value.previewSize?.width ?? 1,
              child: CameraPreview(controller),
            ),
          ),
        ),

        // Framing guide overlay — always visible when not recording.
        if (!isRecording && selfTimerRemaining == null) const _FramingGuide(),

        if (!isRecording && selfTimerRemaining == null)
          Positioned(
              left: 10,
              top: 64,
              child: SafeArea(
                  child: ActionChip(
                      backgroundColor: framing == 'Head to ankles detected'
                          ? Theme.of(context).colorScheme.primary
                          : sc.scrim,
                      label: Text(framing ?? 'Check framing · 5 s',
                          style: TextStyle(
                              color: framing == 'Head to ankles detected'
                                  ? Theme.of(context).colorScheme.onPrimary
                                  : sc.onScrim)),
                      onPressed: framing == null ? checkFrame : null))),
        if (Platform.isIOS && !isRecording && selfTimerRemaining == null)
          Positioned(
              left: 10,
              top: 118,
              child: SafeArea(
                  child: FilledButton.icon(
                      onPressed: range,
                      icon: const Icon(Icons.repeat),
                      label: const Text('Range mode')))),
        // Self-timer countdown overlay.
        if (selfTimerRemaining != null)
          _SelfTimerOverlay(remaining: selfTimerRemaining!),

        if (!isRecording && selfTimerRemaining == null)
          Positioned(
              right: 10,
              top: 64,
              child: SafeArea(
                  child: Material(
                      color: sc.scrim,
                      borderRadius: BorderRadius.circular(24),
                      child: Column(children: [
                        if (switchCamera != null)
                          IconButton(
                              tooltip: 'Switch camera',
                              icon: const Icon(Icons.cameraswitch),
                              onPressed: switchCamera),
                        if (maxZoom > 1) ...[
                          IconButton(
                              tooltip: 'Zoom in',
                              onPressed: () => changeZoom(zoom + 0.5),
                              icon: const Icon(Icons.add)),
                          Text('${zoom.toStringAsFixed(1)}×'),
                          IconButton(
                              tooltip: 'Zoom out',
                              onPressed: () => changeZoom(zoom - 0.5),
                              icon: const Icon(Icons.remove))
                        ]
                      ])))),
        // Recording-length nudge — appears after 8 seconds to encourage
        // shorter clips. Shorter clips analyze faster and contain less
        // walk-in/walk-out noise for the stance-bounded localizer.
        if (isRecording && elapsedSeconds >= 8)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 32),
                child: Center(
                  child: AnimatedOpacity(
                    opacity: 1.0,
                    duration: const Duration(milliseconds: 400),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: sc.scrim,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        'Got your swing? Tap stop.',
                        style: TextStyle(
                          color: sc.onScrim.withValues(alpha: 0.8),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Top bar — profile button + instruction hint.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!isRecording && selfTimerRemaining == null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: sc.scrim,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: PopupMenuButton<String>(
                          onSelected: onView,
                          itemBuilder: (_) => [
                                for (final v in views.skip(1))
                                  PopupMenuItem(value: v, child: Text(v))
                              ],
                          child: Text(
                            '$view ▾   •   Full body in frame',
                            style: TextStyle(
                                color: sc.onScrim,
                                fontSize: 12,
                                fontWeight: FontWeight.w500),
                          )),
                    ),
                  if (isRecording)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: sc.scrim,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: sc.drillAdvanced,
                              shape: BoxShape.circle,
                            ),
                          ),
                          Gap.hsm,
                          Text(
                            elapsed,
                            style: TextStyle(
                              color: sc.onScrim,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),

        // Bottom control bar.
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    sc.scrim,
                  ],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Focus picker — only when not recording.
                  if (!isRecording)
                    _FocusPicker(
                      value: targeting,
                      onChanged: onTargetingChanged,
                    ),
                  if (!isRecording) Gap.md,
                  // Shutter row: self-timer + shutter button + spacer.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Self-timer button.
                      SizedBox(
                        width: 48,
                        child: isRecording
                            ? const SizedBox.shrink()
                            : IconButton(
                                tooltip: 'Self-timer',
                                icon: Icon(Icons.timer,
                                    color: sc.onScrim, size: 28),
                                onPressed: onSelfTimerTap,
                              ),
                      ),
                      Gap.hlg,
                      // Circular shutter button.
                      _ShutterButton(
                        isRecording: isRecording,
                        onTap: onShutterTap,
                      ),
                      Gap.hlg,
                      // Balance the row.
                      SizedBox(
                          width: 62,
                          child: isRecording
                              ? null
                              : IconButton(
                                  tooltip: 'Import video',
                                  onPressed: selfTimerRemaining == null
                                      ? onImport
                                      : null,
                                  icon: const Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.video_library_outlined),
                                        Text('Import',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: Colors.white))
                                      ]))),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Shutter button — circular, with a recording ring animation
// ---------------------------------------------------------------------------

class _ShutterButton extends StatelessWidget {
  const _ShutterButton({required this.isRecording, required this.onTap});

  final bool isRecording;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sc = SwingColors.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: sc.onScrim,
            width: 4,
          ),
        ),
        padding: const EdgeInsets.all(4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          decoration: BoxDecoration(
            color: isRecording ? sc.drillAdvanced : sc.onScrim,
            borderRadius: BorderRadius.circular(isRecording ? 8 : 28),
          ),
          width: isRecording ? 28 : 56,
          height: isRecording ? 28 : 56,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Framing guide — CustomPainter silhouette + vertical alignment line
// ---------------------------------------------------------------------------

class _FramingGuide extends StatelessWidget {
  const _FramingGuide();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _FramingGuidePainter(
          color: SwingColors.of(context).onScrim.withValues(alpha: 0.72),
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _FramingGuidePainter extends CustomPainter {
  _FramingGuidePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final centerX = size.width * 0.5;

    // Vertical alignment line — helps the golfer center themselves.
    canvas.drawLine(
      Offset(centerX, size.height * 0.1),
      Offset(centerX, size.height * 0.9),
      paint,
    );

    // A setup outline scaled to the available preview.
    canvas.translate(centerX, size.height * .21);
    canvas.scale(size.height * .53 / 300);
    final body = Path()
      ..moveTo(-10, 40)
      ..quadraticBezierTo(-50, 42, -43, 80)
      ..lineTo(-31, 142)
      ..lineTo(-46, 210)
      ..lineTo(-59, 280)
      ..lineTo(-73, 290)
      ..lineTo(-73, 298)
      ..lineTo(-40, 298)
      ..lineTo(-23, 222)
      ..lineTo(0, 174)
      ..lineTo(23, 222)
      ..lineTo(40, 298)
      ..lineTo(73, 298)
      ..lineTo(73, 290)
      ..lineTo(59, 280)
      ..lineTo(46, 210)
      ..lineTo(31, 142)
      ..lineTo(43, 80)
      ..quadraticBezierTo(50, 42, 10, 40)
      ..close();
    canvas.drawPath(body, paint);
    canvas.drawOval(const Rect.fromLTWH(-18, -4, 36, 44), paint);
    canvas.drawPath(
        Path()
          ..moveTo(-38, 58)
          ..lineTo(-22, 117)
          ..lineTo(0, 154)
          ..lineTo(22, 117)
          ..lineTo(38, 58)
          ..moveTo(0, 154)
          ..lineTo(18, 290)
          ..lineTo(32, 290),
        paint);
  }

  @override
  bool shouldRepaint(covariant _FramingGuidePainter oldDelegate) =>
      color != oldDelegate.color;
}

// ---------------------------------------------------------------------------
// Self-timer countdown overlay
// ---------------------------------------------------------------------------

class _SelfTimerOverlay extends StatelessWidget {
  const _SelfTimerOverlay({required this.remaining});

  final int remaining;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: Text(
          '$remaining',
          style: TextStyle(
            fontSize: 96,
            fontWeight: FontWeight.w300,
            color: SwingColors.of(context).onScrim.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Focus picker — compact pill-style chips instead of a dropdown
// ---------------------------------------------------------------------------

class _FocusPicker extends StatelessWidget {
  const _FocusPicker({required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final sc = SwingColors.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _focusChip(
            context: context,
            label: 'Full swing',
            selected: value == null,
            onTap: onChanged == null ? null : () => onChanged!(null),
            sc: sc,
          ),
          for (final id in faultIds) ...[
            Gap.hsm,
            _focusChip(
              context: context,
              label: faultLabels[id] ?? id,
              selected: value == id,
              onTap: onChanged == null ? null : () => onChanged!(id),
              sc: sc,
            ),
          ],
        ],
      ),
    );
  }

  Widget _focusChip({
    required BuildContext context,
    required String label,
    required bool selected,
    required VoidCallback? onTap,
    required SwingColors sc,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? sc.focus.withValues(alpha: 0.85) : sc.scrim,
          borderRadius: BorderRadius.circular(16),
          border: selected
              ? Border.all(color: sc.focus, width: 1.5)
              : Border.all(color: sc.onScrim.withValues(alpha: 0.2)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected
                ? Theme.of(context).colorScheme.onPrimary
                : sc.onScrim.withValues(alpha: 0.7),
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
