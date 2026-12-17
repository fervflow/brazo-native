# Gate 1 A/B benchmark (5 interleaved runs)

| Metric | Unit | Type | Baseline median (min–max, spread) | Native median (min–max, spread) | Speedup B/N |
|---|---|---|---:|---:|---:|
| stat | ns/op | path | 387030.6 ns (324714.4–432505.4, 27.9%) | 3193.8 ns (2958.0–5912.2, 92.5%) | 121.18x |
| open_read_close | ns/op | path | 294632.4 ns (222903.2–404803.1, 61.7%) | 7157.7 ns (6715.6–7287.9, 8.0%) | 41.16x |
| launch_true | ns/op | launch | 12276289.1 ns (8531080.7–12467494.3, 32.1%) | 4434489.1 ns (1896998.4–5196660.4, 74.4%) | 2.77x |
| launch_sh | ns/op | launch | 14837237.5 ns (10789069.8–15257047.9, 30.1%) | 4621789.6 ns (2465553.1–5019575.0, 55.3%) | 3.21x |
| launch_git | ns/op | launch | 26184122.4 ns (20632390.6–27491835.9, 26.2%) | 11176283.8 ns (7928078.2–12959903.7, 45.0%) | 2.34x |
| tar | ms | path | 1422.97 ms (872.62–1907.89, 72.8%) | 42.92 ms (18.59–56.43, 88.2%) | 33.15x |
| find | ms | path | 164.87 ms (107.40–176.53, 41.9%) | 28.78 ms (24.42–41.52, 59.4%) | 5.73x |
| git_status | ms | path | 602.95 ms (331.92–732.47, 66.4%) | 39.68 ms (24.19–49.81, 64.6%) | 15.20x |
| python_walk | ms | path | 923.42 ms (645.41–1170.28, 56.8%) | 108.11 ms (99.39–129.57, 27.9%) | 8.54x |
| cpu_hash | ms | cpu-control | 59.08 ms (49.64–62.31, 21.4%) | 47.85 ms (40.26–58.51, 38.1%) | 1.23x |

Baseline:
INFO os=PRETTY_NAME="Debian GNU/Linux forky/sid"
INFO uname=Linux localhost 6.17.0-PRoot-Distro #1 SMP PREEMPT_DYNAMIC Fri, 10 Oct 2025 00:00:00 +0000 aarch64 GNU/Linux
INFO python=Python 3.14.10
INFO git=git version 2.53.0
INFO gcc=gcc (Debian 16.2.0-8) 16.2.0
INFO bash=GNU bash, version 5.3.15(1)-release (aarch64-unknown-linux-gnu)
INFO tracer=6174

Native:
INFO os=PRETTY_NAME="Ubuntu 26.04.1 LTS"
INFO uname=Linux localhost 6.1.157-android14-11-g78a0a76cd7b7-ab15497637 #1 SMP PREEMPT Tue May 26 16:06:02 UTC 2026 aarch64 aarch64 aarch64 GNU/Linux
INFO python=Python 3.14.4
INFO git=git version 2.53.0
INFO gcc=gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
INFO bash=GNU bash, version 5.3.9(1)-release (aarch64-unknown-linux-gnu)
INFO tracer=0

Pass-bar checks:
- stat: speedup 121.18x (bar >= 2x) PASS
- open_read_close: speedup 41.16x (bar >= 2x) PASS
- launch_true: speedup 2.77x (bar >= 2x) PASS
- launch_sh: speedup 3.21x (bar >= 2x) PASS
- launch_git: speedup 2.34x (bar >= 2x) PASS
- tar: speedup 33.15x (bar >= 2x) PASS
- find: speedup 5.73x (bar >= 2x) PASS
- git_status: speedup 15.20x (bar >= 2x) PASS
- python_walk: speedup 8.54x (bar >= 2x) PASS
- cpu_hash (pure CPU control): native/baseline time ratio = 0.81x (expect ~1.0, no regression)
