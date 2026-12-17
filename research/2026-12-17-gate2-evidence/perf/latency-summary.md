# Key latency (Kitty, hardware key via adb `input keyevent`)

- runs: 2, keys: 48, ok: 47
- method: screenrecord --bugreport 1280x800; per-frame wall clock from bugreport overlay OCR anchored to video PTS; input timestamp T1 = device `date +%s%3N` immediately after `input keyevent` returns; T0 = before launch.
- latency T1->visible (ms): median 34.6, min 9.6, max 83.8, p90 56.3, p95 73.1
- latency T0->visible (ms): median 128.2, min 90.2, max 179.8, p90 147.3, p95 161.8
