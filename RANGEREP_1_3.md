# RangeRep 1.3 internal beta

## Phone checks

1. Update in place. Confirm that the original videos and reports remain available. Run Reanalyze all with Skip enabled. Review remaining clips individually. This build stores new batch problems locally and clears resolved notes on retry. The previous build did not persist why seven clips remained.
2. Open a reanalyzed report in Library. Choose Adjust swing positions, select a phase, step to a frame, tap Set frame, then Save & recalculate. Verify the revised tempo and reopen the original. A timing edit reuses tracked frames and cannot restore a missing pose.
3. Tag selected reports with a shared camera view and club only when known. Check tempo history with and without a club filter. Compare like setups and verify the direction of changes against recording dates.
4. Compare two swings with usable setup landmarks. Check both overlays at address and estimated impact. Toggle Align and Ghost, drag and pinch the blue golfer, then reset. Enter full screen, hide and restore controls by tapping, then close. Check playback on a small phone and with rotation lock.
5. Preview a shared file locally in Photos. Expect silent side-by-side video with tempo and selected annotations. Ghost and manual framing are playback controls only. Check portrait orientation and marker timing with mixed frame rates.

## Impact estimation and clubhead tracking

The [ML Kit Flutter package](https://pub.dev/packages/google_mlkit_pose_detection) uses body landmarks. The [33-point pose schema](https://github.com/google-ai-edge/mediapipe/blob/master/mediapipe/python/solutions/pose.py) includes wrists and fingers but no clubhead or ball. Smoothing and hiding low-confidence joints improve the display only. Impact remains an estimate.

[GolfDB](https://github.com/wmcnally/golfdb) provides event timing, not clubhead pixel labels. Its noncommercial license requires review before any product use. The older [validation run](validation/golfdb/README.md) cannot establish accuracy for this implementation.

At an illustrative 40 m/s, the head moves about 1.33 m between 30 fps frames and 0.33 m at 120 fps. A 1/1000 s exposure still allows 4 cm of motion. Frame stepping alone cannot guarantee a visible contact frame.

For validation, obtain consented high-speed face-on and down-the-line footage. Have two reviewers mark contact, ball and clubhead separately, including occlusions. Downsample to typical phone rates. Hold out golfers across train and test sets. Compare with the wrist-based baseline using median and 95th percentile absolute timing error in milliseconds, spatial error and abstention rate by view, frame rate and blur. Withhold unreliable detections and keep manual correction available.
