# Gate 2 evidence (2026-12-17)

Device: Redmi Pad 2 Pro (`flute_global`, 25099RP13G), Android 16 / API 36,
arm64-v8a, HyperOS OS3.0.304.0.WPWMIXM, build BP2A.250605.031.A3, Adreno 810,
2560x1600 panel, landscape orientation (user_rotation 1), wireless adb.

Build under test:

- App: `dev.fervflow.brazonative` 0.3.0-gate2 (versionCode 3), debug APK;
  final APK SHA-256 `053bb9e0f453327859f6f5bd3dfc769c38332fe5b728fb3bcfe7f6da104ae938`
  (`functional/build.txt`).
- Image: `gate2-20261217`, archive `gate2-rootfs.tar.gz` 238,960,776 bytes,
  SHA-256 `564062e36fe8717e98230b4385b5d9e37adb29255d7ee8f3a3958c4cec1b42f6`,
  manifest `out/gate2/manifest.json` signed with dev Ed25519 key.
- Native display library: `libbrazo-display.so` built with NDK r28c,
  16 KB-aligned, static libwayland-server 1.24.0 + libffi 3.4.8.

Layout:

- `functional/` — outputs of the final run of
  `tools/device-gate2-functional.sh`, `functional-summary.txt`, screenshots,
  protocol-smoke output.
- `perf/coldstart-*`, `perf/warmstart-*` — 10-run startup measurements
  (raw logcat and TSVs) and summaries.
- `perf/idle-*`, `perf/idle-raw/` — 15-minute idle measurement (see note in
  `idle-summary.md` about the telemetry sampler gap; 60 s CPU/PSS window is
  complete and clean).
- `perf/latency-*`, `perf/latency-raw/` — Kitty key latency measurement from
  `screenrecord --bugreport` timestamp overlays.
- `perf/scroll-*`, `perf/scroll-raw/` — touch scroll frame pacing and response.
- `perf/soak-*`, `perf/soak-raw/` — 30-minute active soak samples, screenshots
  and crash scan.

Raw screenrecord MP4s are analysed under `/tmp/opencode/` (not committed;
per-frame TSV/JSON analysis and OCR anchor residuals are preserved here).
`*.log` files are gitignored; key logs are copied as `.txt` where useful.
