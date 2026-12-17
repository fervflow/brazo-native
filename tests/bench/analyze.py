#!/usr/bin/env python3
"""Aggregate Gate 1 A/B benchmark raw outputs into CSV + Markdown summary."""
import csv
import os
import re
import statistics
import sys

METRICS = [
    ("stat", "ns/op", "path"),
    ("open_read_close", "ns/op", "path"),
    ("launch_true", "ns/op", "launch"),
    ("launch_sh", "ns/op", "launch"),
    ("launch_git", "ns/op", "launch"),
    ("tar", "ms", "path"),
    ("find", "ms", "path"),
    ("git_status", "ms", "path"),
    ("python_walk", "ms", "path"),
    ("cpu_hash", "ms", "cpu-control"),
]
METRIC_NAMES = [m[0] for m in METRICS]
RESULT_RE = re.compile(r"^RESULT\s+(.*)$")


def parse_raw(path):
    if not os.path.exists(path):
        raise SystemExit(f"missing raw file: {path}")
    text = open(path, encoding="utf-8", errors="replace").read()
    if "STDOUT_BEGIN" in text:
        # Native app result file
        exit_m = re.search(r"^EXIT=(-?\d+)$", text, re.M)
        if exit_m is None or exit_m.group(1) != "0":
            raise SystemExit(f"{path}: non-zero app exit: {exit_m.group(1) if exit_m else '?'}")
        body = text.split("STDOUT_BEGIN", 1)[1].split("STDOUT_END", 1)[0]
    else:
        body = text
    values = {}
    info = []
    for line in body.splitlines():
        if line.startswith("INFO "):
            info.append(line)
        m = RESULT_RE.match(line.strip())
        if not m:
            continue
        fields = dict(kv.split("=", 1) for kv in m.group(1).split() if "=" in kv)
        name = fields.get("name")
        if name not in METRIC_NAMES:
            continue
        total_ns = float(fields["total_ns"])
        ops = float(fields.get("ops", "1"))
        failures = int(fields.get("failures", "0"))
        if failures or total_ns <= 0:
            raise SystemExit(f"{path}: metric {name} failed (failures={failures})")
        values[name] = total_ns / ops
    missing = [m for m in METRIC_NAMES if m not in values]
    if missing:
        raise SystemExit(f"{path}: missing metrics {missing}")
    return values, info


def main():
    out_dir = sys.argv[1]
    runs = int(sys.argv[2])
    raw = os.path.join(out_dir, "raw")
    baseline = {m: [] for m in METRIC_NAMES}
    native = {m: [] for m in METRIC_NAMES}
    info_b = []
    info_n = []
    for i in range(1, runs + 1):
        vb, ib = parse_raw(os.path.join(raw, f"baseline-run{i}.txt"))
        vn, in_ = parse_raw(os.path.join(raw, f"native-run{i}.txt"))
        info_b = ib or info_b
        info_n = in_ or info_n
        for m in METRIC_NAMES:
            baseline[m].append(vb[m])
            native[m].append(vn[m])

    rows = []
    print(f"# Gate 1 A/B benchmark ({runs} interleaved runs)\n")
    print("| Metric | Unit | Type | Baseline median (min–max, spread) | Native median (min–max, spread) | Speedup B/N |")
    print("|---|---|---|---:|---:|---:|")
    for name, unit, kind in METRICS:
        b = baseline[name]
        n = native[name]
        bmed = statistics.median(b)
        nmed = statistics.median(n)
        # ns -> ms for display in ms metrics; ns/op stays ns
        def fmt(vals, med):
            if unit == "ms":
                return f"{med / 1e6:.2f} ms ({min(vals) / 1e6:.2f}–{max(vals) / 1e6:.2f}, {(max(vals) - min(vals)) / med * 100:.1f}%)"
            return f"{med:.1f} ns ({min(vals):.1f}–{max(vals):.1f}, {(max(vals) - min(vals)) / med * 100:.1f}%)"

        speedup = bmed / nmed if nmed else 0
        print(f"| {name} | {unit} | {kind} | {fmt(b, bmed)} | {fmt(n, nmed)} | {speedup:.2f}x |")
        scale = 1e6 if unit == "ms" else 1.0
        row = {
            "metric": name,
            "unit": unit,
            "type": kind,
            "baseline_median": f"{bmed / scale:.3f}",
            "baseline_min": f"{min(b) / scale:.3f}",
            "baseline_max": f"{max(b) / scale:.3f}",
            "baseline_spread_pct": f"{(max(b) - min(b)) / bmed * 100:.2f}",
            "native_median": f"{nmed / scale:.3f}",
            "native_min": f"{min(n) / scale:.3f}",
            "native_max": f"{max(n) / scale:.3f}",
            "native_spread_pct": f"{(max(n) - min(n)) / nmed * 100:.2f}",
            "speedup_baseline_over_native": f"{speedup:.3f}",
            "runs": runs,
        }
        rows.append(row)

    with open(os.path.join(out_dir, "results.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    with open(os.path.join(out_dir, "info.txt"), "w", encoding="utf-8") as f:
        f.write("[baseline]\n" + "\n".join(info_b) + "\n\n[native]\n" + "\n".join(info_n) + "\n")
    print("\nBaseline:\n" + "\n".join(info_b))
    print("\nNative:\n" + "\n".join(info_n))
    # Pass-bar summary for owner review (not silently applied)
    print("\nPass-bar checks:")
    for row in rows:
        name = row["metric"]
        sp = float(row["speedup_baseline_over_native"])
        nmed = float(row["native_median"])
        bmed = float(row["baseline_median"])
        if name == "cpu_hash":
            print(f"- {name} (pure CPU control): native/baseline time ratio = {nmed / bmed:.2f}x (expect ~1.0, no regression)")
        elif float(row["type"] in ("path", "launch")) and name != "cpu_hash":
            mark = "PASS" if sp >= 2.0 else "BELOW 2x"
            print(f"- {name}: speedup {sp:.2f}x (bar >= 2x) {mark}")


if __name__ == "__main__":
    main()
