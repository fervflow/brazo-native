# 15-minute idle measurement (one Kitty window, no typing)

- duration to final sample: 912.2 s; samples: 15
- note: telemetry sampler hit an old collector timeout at 391 s; clean 60 s CPU/PSS window was recorded at the start and the final sample was taken at 15 min. Brief adb read-only diagnostics ran around minutes 8-11; there was no foreground input.
- 60 s CPU window (system busy, 8 cores): 6.52%
- CPU % of one core: host app 0.76%, guest session total 1.81% (Hyprland 0.97%, clipboard 0.81%, Kitty 0.03%, Xwayland 0.0%)
- PSS at 60 s: host app 72557 kB, Hyprland 96927 kB, Kitty(+kitten) 69937 kB, Xwayland 10520 kB, clipboard 2698 kB, guest session total 185942 kB
- PSS at 15 min: host app 71574 kB, Hyprland 96534 kB, Kitty(+kitten) 69067 kB, Xwayland 10283 kB, guest session total 184395 kB; RSS guest total 260156 kB
- battery 70% -> 69% (charge counter 8341200 -> 8222040 uAh)
- battery temp 30.0C -> 28.0C (max 30.0C); skin 32.401C -> 30.578C (max 32.401C); CPU max 41.6C; thermal status max 0
- app alive + ready marker at every logged sample/final: True / True
