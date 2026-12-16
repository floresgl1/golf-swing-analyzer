# RangeRep 1.6 internal beta

## iPhone Range Mode

Mount the phone where it can see your full body and hands. Choose a clear practice area where recording is permitted. Open Record → Range mode, choose view and club, check the volume and tap Start range session. Use a normal session with calibration off. The camera preview looks for one stable pose with both hands near the hips. A steady hold for just over one second starts the 3–2–1 countdown. Stay at address until the Swing cue. The five-second silent recording includes roughly one second before the cue. Wait for feedback and return to address to begin again. Voice is optional. Watch the on-screen prompts if muted.

Stop session ends the loop. Leaving the app ends scanning, with no automatic restart. A completed capture may finish saving while the loop stops. Two unclear swings in a row or 90 seconds without a steady stance stop the session. Detection is a heuristic and can misfire or miss occluded wrists. This beta processes one rep at a time and does not continuously capture during analysis.

Range clips are trimmed around the tracked motion with 0.55 seconds of padding when possible. Frame counts are checked before using a trim. If verification fails the original clip is retained. Reports, clips, retry notes and daily drill completion stay local. Existing optional aggregate beta counts still apply.

## Device checks

- Test the countdown and two complete reps on both cameras. Check that the phone waits for a new stance. Interrupt scanning, countdown and capture separately, then ensure ordinary recording still works. Check voice volume and Bluetooth routing.
- In Library, review the saved clip at address, top, impact and finish. Confirm playback and measurements correspond. Check swipe right to favorite and swipe left to open the share sheet. Cancel without sharing. Long press for bulk favorites, tagging and analysis. The overflow menu holds Best Swing, single-clip actions and confirmed deletion.
- Expand Review videos and retry only flagged clips. The prior reason is unknown for older attempts without a stored note. A new attempt can establish a current reason. Individual replay selection remains available.
- Compare Home and Practice suggestions. Mark an illustrated drill complete, reopen the tab and check the daily count, then uncheck it. Review Settings → Storage and export, feedback and diagnostics.
- Automated coverage includes synthetic stance signals, interrupted scanning with a stub camera, trimmed metadata, recommendations and practice logs. Physical camera, speaker and thermal behavior require iPhone validation.
