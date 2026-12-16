import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:golf_swing_analyzer/src/services/swing_analyzer.dart';
import 'package:golf_swing_analyzer/src/ui/range_screen.dart';

class CameraStub extends CameraController {
  CameraStub()
      : super(
            const CameraDescription(
                name: 'Stub',
                lensDirection: CameraLensDirection.back,
                sensorOrientation: 90),
            ResolutionPreset.high,
            enableAudio: false) {
    value =
        value.copyWith(isInitialized: true, previewSize: const Size(1280, 720));
  }
  @override
  Widget buildPreview() => const ColoredBox(color: Colors.grey);
  @override
  Future<void> startImageStream(void Function(CameraImage) onAvailable) async {
    value = value.copyWith(isStreamingImages: true);
  }

  @override
  Future<void> stopImageStream() async {
    value = value.copyWith(isStreamingImages: false);
  }
}

class LockStub extends WakelockPlusPlatformInterface {
  bool on = false;
  @override
  Future<void> toggle({required bool enable}) async {
    on = enable;
  }
}

void main() {
  testWidgets(
      'Backgrounding while looking for a golfer ends scanning and releases wake lock',
      (tester) async {
    final old = wakelockPlusPlatformInstance;
    final lock = LockStub();
    wakelockPlusPlatformInstance = lock;
    final messenger = tester.binding.defaultBinaryMessenger;
    const tts = MethodChannel('flutter_tts'),
        ml = MethodChannel('google_mlkit_pose_detector');
    messenger.setMockMethodCallHandler(tts, (_) async => 1);
    messenger.setMockMethodCallHandler(ml, (_) async => null);
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() async {
      wakelockPlusPlatformInstance = old;
      messenger.setMockMethodCallHandler(tts, null);
      messenger.setMockMethodCallHandler(ml, null);
      await tester.binding.setSurfaceSize(null);
    });
    final camera = CameraStub();
    await tester.pumpWidget(MaterialApp(
        home: RangeScreen(
            camera: camera,
            analyzer: SwingAnalyzer(drills: const []),
            initialView: 'Down the line')));
    await tester.tap(find.text('Start range session'));
    await tester.pumpAndSettle();
    expect(lock.on, isTrue);
    expect(camera.value.isStreamingImages, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(camera.value.isStreamingImages, isFalse);
    expect(camera.value.isRecordingVideo, isFalse);
    expect(lock.on, isFalse);
    expect(find.text('Start range session'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
