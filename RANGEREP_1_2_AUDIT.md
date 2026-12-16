# RangeRep 1.2 internal beta audit

## Evidence

The Flutter test in flutter_app/test/review_test.dart replays 20 unique device trajectories against validation/device_corpus/labels.json. It runs the stance detector and screening rules on saved features. It cannot exercise iOS camera capture or re-run ML Kit on these sources. Older trajectories lack landmark confidence and use the historical default of 1.

- All three labeled no-swing recordings were refused. Three examples cannot establish a general false-positive rate.
- 16 of 20 records passed screening. Of the 14 with approximate start labels, 11 passed with both takeaway and top within two seconds of the label. At 18:02:51 on Aug 20 and 07:55:17 on Aug 17 the detected events missed the window. The 17:18:49 Aug 20 recording localized inside the window but failed the timing screen (47 backswing frames divided by eight downswing frames). The earlier localization-only result was 12/14. The stricter screen trades recall for fewer suspect reports. Three other records lack coarse timing labels.
- These are regression checks on development data. No exact impact labels, coach-scored movement labels or independent validation set were supplied. A matching start cannot establish an accurate impact, swing fault, tempo or prescription.
- Desktop FFmpeg produced a 36-frame silent 1080 by 996 comparison from 30 and 120 fps test patterns, with independent offsets and 1.2 seconds of output. Test hardware playback and the native share sheet separately.

## Findings and changes

1. Detection confidence used to affect the coverage display while finite low-confidence coordinates still reached localization. Mask them before phase and movement calculations. Reject implausible timing, inadequate wrist travel, gaps over 100 ms, missing events and less than 85 percent coverage between takeaway and impact. These are provisional full-swing heuristics. Occlusion, left-handed swings, partial swings and unusual tempo need deliberate field testing.
2. Fixed frame counts changed measurement duration at different capture speeds. Scale the original phone windows from their 30 fps durations, distinguish algorithm version 2 in measurement stamps and prefer average video fps. Variable-frame-rate playback and seeking remain approximate. The wrist low point estimates impact without detecting ball contact.
3. Horizontal head displacement is a face-on estimate. Signed lean depends on inferred target direction at finish. Vertical pelvis change has no depth information. Screen-plane torso angle includes rotation. Label these quantities explicitly. Only head sway face-on and torso tilt down the line can suggest a drill. Thresholds remain experimental. Calibration, unknown angles and older reports do not trigger recommendations. Tagged tempo trends require matching view, club, hand and measurement basis.
4. New local records store phase indices and landmark coordinates for replay. They are included in manual data exports. The analytics path is unchanged. Silent share videos contain visible footage, branding and tempo, with source metadata removed. Deleting a Library video keeps its report. A framing check uses a delayed local snapshot and attempts to remove it immediately.
5. Phase buttons and timed playback depend on the recorded frame rate. Synchronized pairs share an estimated impact anchor and common time span. Legacy pairs play from their starts. Skeleton and guides are interactive in-app layers. The exported MP4 includes tempo captions without those layers.

## Internal iPhone checks

Update in place. Confirm old clips still play, an older report identifies its provenance, and old swings stay out of trends. Check camera permissions and the five-second framing snapshot. Film a single face-on swing, trim out other swings, tag the club and check the phase markers and setup lines. Repeat at the same angle, compare impact, play at quarter speed and share a copy to Files. Check portrait and landscape, front and rear cameras and a slow-motion import. Check a down-the-line clip separately. Verify an empty-room clip produces no report. Confirm the privacy switch, hardware audio behavior, and readable settings in sunlight. Use a throwaway clip for deletion testing.

Before wider distribution collect consented, separately held-out recordings with both hands, camera angles, varied frame rates, multiple golfers, empty scenes and partial swings. Label takeaway, top, impact and finish independently and compare against time in milliseconds. Report false accepts, false rejections and timing errors by group. Check coaching cues against qualified independent ratings.
