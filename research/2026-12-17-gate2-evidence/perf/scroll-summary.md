# Touch scroll responsiveness and frame pacing

- runs: 2, swipes per run: 6 (500 ms alternating swipes y=450<->1350 at x=1280)
- screenrecord --bugreport 1280x800; timestamp overlay OCR anchored to PTS; changed frames detected in Kitty content region.
- update fps during scroll (median of per-gesture rates): median 22.32, min 21.94, max 22.7
- swipe gesture-start to first visible scroll frame (ms): median 69.15, min 45.6, max 183.6
- within-gesture update gap p95 max across runs: 84.9 ms; max gap: 102.8 ms; gaps>33.3ms: 113; gaps>16.7ms: 124 (200 ms rests between alternating swipes excluded)
