import '../analysis/handedness.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../analysis/participant.dart';
import '../models/drill.dart';
import 'onboarding_overlay.dart';
import 'profile_screen.dart';
import 'record_screen.dart';
import 'swings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.drills,
    required this.cameras,
    required this.participant,
    required this.participantStore,
    required this.captureSession,
  });

  final List<Drill> drills;
  final List<CameraDescription> cameras;
  final Participant participant;

  /// Null when device storage was unavailable at startup.
  final ParticipantStore? participantStore;

  /// Groups every swing recorded in this run of the app.
  final CaptureSession captureSession;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _currentIndex = 0;
  bool _locked = false;
  String? _focus;

  /// The live participant record — updated when Profile saves changes, so
  /// RecordScreen picks up the new participant id and (eventually) handedness
  /// without an app restart.
  late Participant _participant = widget.participant;

  void _onParticipantChanged(Participant updated) {
    setState(() => _participant = updated);
  }

  @override
  void initState() {
    super.initState();
    // Show the onboarding overlay once, on first launch.
    if (!_participant.onboardingShown) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showOnboarding());
    }
  }

  void _showOnboarding() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => OnboardingOverlay(
          onDismissed: () {
            Navigator.of(context).pop();
            _markOnboardingSeen();
          },
        ),
      ),
    );
  }

  Future<void> _markOnboardingSeen() async {
    final store = widget.participantStore;
    if (store == null) return;
    try {
      final updated = await store.setOnboardingShown();
      if (mounted) _onParticipantChanged(updated);
    } catch (_) {
      // Non-critical: worst case the overlay shows again next launch.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: [
        SwingsScreen(
            participant: _participant,
            captureId: widget.captureSession.id,
            drills: widget.drills,
            record: (id) {
              _go(1);
              _focus = id;
            },
            home: true,
            go: _go),
        RecordScreen(
            initialFocus: _focus,
            lockTabs: (v) => setState(() => _locked = v),
            drills: widget.drills,
            cameras: widget.cameras,
            participant: _participant,
            captureSession: widget.captureSession),
        SwingsScreen(
            participant: _participant,
            captureId: widget.captureSession.id,
            drills: widget.drills,
            record: (id) {
              _go(1);
              _focus = id;
            },
            home: false,
            go: _go),
        PracticeScreen(
            cameras: widget.cameras,
            left: _participant.handedness == Handedness.left,
            drills: widget.drills,
            record: (id) {
              _go(1);
              _focus = id;
            }),
        ProfileScreen(
            participant: _participant,
            store: widget.participantStore,
            onParticipantChanged: _onParticipantChanged),
      ][_currentIndex],
      bottomNavigationBar: _locked
          ? null
          : NavigationBar(
              selectedIndex: _currentIndex,
              onDestinationSelected: _go,
              destinations: const [
                  NavigationDestination(
                      icon: Icon(Icons.home_outlined), label: 'Home'),
                  NavigationDestination(
                      icon: Icon(Icons.videocam_outlined), label: 'Record'),
                  NavigationDestination(
                      icon: Icon(Icons.video_library_outlined),
                      label: 'Library'),
                  NavigationDestination(
                      icon: Icon(Icons.flag_outlined), label: 'Practice'),
                  NavigationDestination(
                      icon: Icon(Icons.tune), label: 'Settings'),
                ]),
    );
  }

  void _go(int i) => setState(() {
        _focus = null;
        _currentIndex = i;
      });
}
