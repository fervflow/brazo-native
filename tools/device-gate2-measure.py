#!/usr/bin/env python3
"""Gate 2 device measurements for Brazo Native on the connected Redmi.

Subcommands write raw runs and summaries under the evidence perf directory.
The device must be connected over adb, authorised, landscape (2560x1600), with
the Gate 2 APK installed and the Gate 2 image imported.

Run from the repository root after sourcing tools/toolchain.env.sh, e.g.:

    source tools/toolchain.env.sh
    python3 tools/device-gate2-measure.py coldstart
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import re
import shlex
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PKG = "dev.fervflow.brazonative"
RUN = "/data/user/0/dev.fervflow.brazonative/files/run"
EXT = "/sdcard/Android/data/dev.fervflow.brazonative/files"
IMAGE_ID = "gate2-20261217"
ROOTFS = f"/data/user/0/dev.fervflow.brazonative/files/images/{IMAGE_ID}/rootfs"
DEFAULT_OUT = ROOT / "research/2026-12-17-gate2-evidence/perf"

EPOCH_RE = re.compile(r"^\s*(\d+)\.(\d+)\s+(.*)$", re.S)


def run(cmd: list[str] | str, *, timeout: float = 30.0, check: bool = False,
        input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    if isinstance(cmd, str):
        cmd = ["bash", "-lc", cmd]
    if input_text is None:
        p = subprocess.run(cmd, text=True, capture_output=True, timeout=timeout,
                           stdin=subprocess.DEVNULL)
    else:
        p = subprocess.run(cmd, text=True, capture_output=True, timeout=timeout,
                           input=input_text)
    if check and p.returncode != 0:
        raise RuntimeError(f"command failed ({p.returncode}): {cmd}\n{p.stderr}")
    return p


def adb(*args: str, timeout: float = 30.0, check: bool = True) -> str:
    p = run(["adb", *args], timeout=timeout)
    if check and p.returncode != 0:
        raise RuntimeError(f"adb {' '.join(args)} failed: {p.stderr.strip()}")
    return p.stdout


def sh(cmd: str, timeout: float = 30.0, check: bool = True) -> str:
    return adb("shell", cmd, timeout=timeout, check=check)


def now_ms() -> int:
    return int(sh("date +%s%3N").strip())


def parse_logcat_epoch(timestamp: str) -> int:
    sec, frac = timestamp.split(".")
    return int(sec) * 1000 + int((frac + "000")[:3])


def parse_logcat(text: str) -> list[tuple[int, str]]:
    out: list[tuple[int, str]] = []
    for line in text.splitlines():
        m = EPOCH_RE.match(line)
        if not m:
            continue
        ms = parse_logcat_epoch(f"{m.group(1)}.{m.group(2)}")
        out.append((ms, m.group(3)))
    return out


def first_time(entries: list[tuple[int, str]], needle: str,
               after: int | None = None) -> int | None:
    for ms, line in entries:
        if after is not None and ms < after:
            continue
        if needle in line:
            return ms
    return None


def all_times(entries: list[tuple[int, str]], needle: str) -> list[int]:
    return [ms for ms, line in entries if needle in line]


def logcat_clear() -> None:
    adb("logcat", "-c")
    adb("logcat", "-b", "events", "-c")


def logcat_dump(tag: str, raw_dir: Path) -> tuple[list[tuple[int, str]], list[tuple[int, str]]]:
    main = adb("logcat", "-d", "-v", "epoch")
    events = adb("logcat", "-d", "-v", "epoch", "-b", "events")
    (raw_dir / f"{tag}-main.txt").write_text(main)
    (raw_dir / f"{tag}-events.txt").write_text(events)
    return parse_logcat(main), parse_logcat(events)


def app_pid() -> str:
    return adb("shell", "pidof", PKG, check=False).strip()


def marker_read() -> tuple[int | None, int | None]:
    out = sh(
        f"run-as {PKG} sh -c 'cat files/run/session-launched 2>/dev/null; "
        f"echo X; cat files/run/session-ready 2>/dev/null'",
        check=False,
    )
    parts = out.split("X")
    launched = parts[0].strip()
    ready = parts[1].strip() if len(parts) > 1 else ""
    return (int(launched) if launched.isdigit() else None,
            int(ready) if ready.isdigit() else None)


def clear_markers() -> None:
    sh(f"run-as {PKG} rm -f files/run/session-ready files/run/session-launched "
       f"files/run/wvkbd.hidden", check=False)


def wait_ready_fast(timeout_s: float = 15.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        r = run(["adb", "shell", f"run-as {PKG} test -s files/run/session-ready"], timeout=5)
        if r.returncode == 0:
            return True
        time.sleep(0.05)
    return False


def wait_marker_gone(marker: str, timeout_s: float = 10.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        r = run(["adb", "shell", f"run-as {PKG} test -e files/run/{marker}"], timeout=5)
        if r.returncode != 0:
            return True
        time.sleep(0.1)
    return False


def stop_session(force: bool = True) -> None:
    if not app_pid():
        if force:
            adb("shell", "am", "force-stop", PKG, check=False)
        return
    adb("shell", "am", "start", "-n", f"{PKG}/.MainActivity", "--ez",
        "stop_session", "true", check=False)
    # Wait until the guest session pid file is gone (stop script cleans it).
    deadline = time.monotonic() + 8.0
    while time.monotonic() < deadline:
        r = run(["adb", "shell", f"run-as {PKG} test -e files/run/brazo-session.pid"], timeout=5)
        if r.returncode != 0:
            break
        time.sleep(0.15)
    time.sleep(0.3)
    if force:
        adb("shell", "am", "force-stop", PKG, check=False)
        time.sleep(0.4)


def cleanup_before_run() -> None:
    stop_session(force=True)
    # Verify no guest session process remains before a cold run.
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        if not app_pid():
            break
        time.sleep(0.2)


def start_intent(extra_args: list[str] | None = None) -> None:
    args = ["shell", "am", "start", "-n", f"{PKG}/.MainActivity"]
    if extra_args:
        args.extend(extra_args)
    adb(*args, check=False)


def rotation_landscape() -> None:
    sh("settings put system accelerometer_rotation 0; settings put system user_rotation 1",
       check=False)


def parse_event_arg_proc_start(events: list[tuple[int, str]]) -> tuple[int | None, int | None]:
    for ms, line in events:
        if "am_proc_start:" in line and PKG in line:
            m = re.search(r"\[0,(\d+),\d+," + re.escape(PKG), line)
            pid = int(m.group(1)) if m else None
            return ms, pid
    return None, None


def geom_stats(values: list[float]) -> dict[str, float | int | list[float]]:
    vals = sorted(float(v) for v in values if v is not None)
    if not vals:
        return {"n": 0}
    med = statistics.median(vals)
    mean = sum(vals) / len(vals)
    return {
        "n": len(vals),
        "min": round(vals[0], 2),
        "median": round(med, 2),
        "mean": round(mean, 2),
        "max": round(vals[-1], 2),
        "spread_pct": round((vals[-1] - vals[0]) / med * 100, 1) if med else 0.0,
        "values": [round(v, 2) for v in vals],
    }


def write_summary(out_dir: Path, name: str, rows: list[dict], metric_keys: list[str]) -> None:
    json_path = out_dir / f"{name}-summary.json"
    summary = {
        "runs": len(rows),
        "successful": sum(1 for r in rows if r.get("status") == "ok"),
        "metrics": {},
    }
    for k in metric_keys:
        vals = [r[k] for r in rows if r.get("status") == "ok" and r.get(k) is not None]
        summary["metrics"][k] = geom_stats(vals)
    json_path.write_text(json.dumps(summary, indent=2) + "\n")
    md_path = out_dir / f"{name}-summary.md"
    lines = [f"# {name}", "", f"runs: {summary['runs']}  ok: {summary['successful']}", "",
             "| metric | unit | median | min | max | spread | n |",
             "|---|---|---:|---:|---:|---:|---:|"]
    unit_map = {"ms": "ms", "pct": "%"}
    for k, s in summary["metrics"].items():
        if not s.get("n"):
            continue
        unit = "ms" if k.endswith("_ms") else unit_map.get(k, "")
        lines.append(f"| {k} | {unit} | {s['median']} | {s['min']} | {s['max']} | "
                     f"{s['spread_pct']}% | {s['n']} |")
    md_path.write_text("\n".join(lines) + "\n")


def cmd_coldstart(args: argparse.Namespace) -> None:
    out_dir = Path(args.out)
    raw_dir = out_dir / "coldstart-raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    rotation_landscape()
    rows: list[dict] = []
    for i in range(1, args.runs + 1):
        cleanup_before_run()
        clear_markers()
        logcat_clear()
        cmd_ms = now_ms()
        start_intent(["--ez", "start_session", "true", "--es", "session_log",
                      "session.log", "--es", "result", "session-start.txt"])
        ok = wait_ready_fast(args.timeout)
        time.sleep(0.4)
        launched, ready = marker_read()
        entries, events = logcat_dump(f"cold-{i:02d}", raw_dir)
        proc_ms, pid = parse_event_arg_proc_start(events)
        server_ms = first_time(entries, "Wayland server listening", after=proc_ms)
        toplevel_ms = first_time(entries, "toplevel title: aquamarine", after=server_ms)
        mapped_ms = first_time(entries, "main surface mapped, output", after=proc_ms)
        frame_ms = first_time(entries, "presented frame 1", after=proc_ms)
        verify_ms = first_time(entries, "image gate2-20261217 verified", after=proc_ms)
        row = {
            "run": i,
            "status": "ok" if (ok and ready and proc_ms and frame_ms and mapped_ms) else "fail",
            "cmd_ms": cmd_ms,
            "proc_start_ms": proc_ms,
            "verify_ms": verify_ms,
            "server_listening_ms": server_ms,
            "toplevel_ms": toplevel_ms,
            "surface_mapped_ms": mapped_ms,
            "first_frame_ms": frame_ms,
            "session_launched_ms": launched,
            "prompt_ready_ms": ready,
            "pid": pid,
            "cmd_to_proc_ms": (proc_ms - cmd_ms) if proc_ms else None,
            "proc_to_frame_ms": (frame_ms - proc_ms) if (proc_ms and frame_ms) else None,
            "proc_to_prompt_ms": (ready - proc_ms) if (proc_ms and ready) else None,
            "frame_to_prompt_ms": (ready - frame_ms) if (ready and frame_ms) else None,
            "cmd_to_prompt_ms": (ready - cmd_ms) if ready else None,
        }
        rows.append(row)
        print(f"cold {i:02d}: status={row['status']} proc->frame={row['proc_to_frame_ms']}ms "
              f"proc->prompt={row['proc_to_prompt_ms']}ms cmd->prompt={row['cmd_to_prompt_ms']}ms")
        stop_session(force=True)
        if row["status"] != "ok" and not args.keep_going:
            print("cold start failed; stopping", file=sys.stderr)
            break
    fields = list(rows[0].keys())
    with (out_dir / "coldstart-runs.tsv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields, delimiter="\t")
        w.writeheader()
        w.writerows(rows)
    write_summary(out_dir, "coldstart", rows, [
        "cmd_to_proc_ms", "proc_to_frame_ms", "proc_to_prompt_ms",
        "frame_to_prompt_ms", "cmd_to_prompt_ms",
    ])


def cmd_warmstart(args: argparse.Namespace) -> None:
    out_dir = Path(args.out)
    raw_dir = out_dir / "warmstart-raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    rotation_landscape()
    cleanup_before_run()
    # Prime the app process and display server once, then stop only the session.
    clear_markers()
    logcat_clear()
    start_intent(["--ez", "start_session", "true", "--es", "session_log",
                  "session.log", "--es", "result", "session-start.txt"])
    if not wait_ready_fast(args.timeout):
        raise SystemExit("warmstart prime session failed")
    time.sleep(0.5)
    stop_session(force=False)
    if not wait_marker_gone("brazo-session.pid", 8.0):
        raise SystemExit("warmstart prime session did not stop")
    pid_keep = app_pid()
    rows: list[dict] = []
    for i in range(1, args.runs + 1):
        clear_markers()
        logcat_clear()
        cmd_ms = now_ms()
        start_intent(["--ez", "start_session", "true", "--es", "session_log",
                      "session.log", "--es", "result", "session-start.txt"])
        ok = wait_ready_fast(args.timeout)
        time.sleep(0.3)
        launched, ready = marker_read()
        entries, events = logcat_dump(f"warm-{i:02d}", raw_dir)
        started_ms = first_time(entries, "guest session started:")
        mapped_ms = first_time(entries, "main surface mapped, output")
        toplevel_ms = first_time(entries, "toplevel title: aquamarine")
        verify_ms = first_time(entries, "image gate2-20261217 verified")
        # Guard against stale lines before this run: use entries after cmd-500ms.
        floor = cmd_ms - 500
        if started_ms is not None and started_ms < floor:
            started_ms = first_time(entries, "guest session started:", after=floor)
        row = {
            "run": i,
            "status": "ok" if (ok and ready and mapped_ms and started_ms) else "fail",
            "cmd_ms": cmd_ms,
            "verify_ms": verify_ms,
            "session_started_ms": started_ms,
            "toplevel_ms": toplevel_ms,
            "surface_mapped_ms": mapped_ms,
            "session_launched_ms": launched,
            "prompt_ready_ms": ready,
            "pid": pid_keep,
            "cmd_to_started_ms": (started_ms - cmd_ms) if started_ms else None,
            "cmd_to_mapped_ms": (mapped_ms - cmd_ms) if mapped_ms else None,
            "cmd_to_prompt_ms": (ready - cmd_ms) if ready else None,
            "started_to_mapped_ms": (mapped_ms - started_ms) if (mapped_ms and started_ms) else None,
            "started_to_prompt_ms": (ready - started_ms) if (ready and started_ms) else None,
            "mapped_to_prompt_ms": (ready - mapped_ms) if (ready and mapped_ms) else None,
        }
        rows.append(row)
        print(f"warm {i:02d}: status={row['status']} cmd->mapped={row['cmd_to_mapped_ms']}ms "
              f"cmd->prompt={row['cmd_to_prompt_ms']}ms started->prompt={row['started_to_prompt_ms']}ms")
        stop_session(force=False)
        if not wait_marker_gone("brazo-session.pid", 8.0):
            print("warm stop timed out", file=sys.stderr)
        if row["status"] != "ok" and not args.keep_going:
            print("warm start failed; stopping", file=sys.stderr)
            break
    stop_session(force=True)
    fields = list(rows[0].keys())
    with (out_dir / "warmstart-runs.tsv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields, delimiter="\t")
        w.writeheader()
        w.writerows(rows)
    write_summary(out_dir, "warmstart", rows, [
        "cmd_to_started_ms", "cmd_to_mapped_ms", "cmd_to_prompt_ms",
        "started_to_mapped_ms", "started_to_prompt_ms", "mapped_to_prompt_ms",
    ])


_APP_UID: str | None = None


def app_uid() -> str:
    global _APP_UID
    if _APP_UID is None:
        _APP_UID = sh(f"run-as {PKG} id -u").strip()
    return _APP_UID


def collect_processes(timeout: float = 15.0) -> list[dict]:
    """Return per-process stats readable as the app UID (host + guest)."""
    host_pid = app_pid()
    uid = app_uid()
    ps = run(["adb", "shell", "ps", "-A", "-ww", "-o", "pid,uid,comm,args"],
             timeout=10)
    entries: list[dict] = []
    for line in ps.stdout.splitlines():
        parts = line.split(None, 3)
        if len(parts) < 4 or not parts[0].isdigit() or parts[1] != uid:
            continue
        comm = parts[2].strip("[]")
        args = parts[3].strip()
        entries.append({"pid": int(parts[0]), "comm": comm, "cmd": args})
    if not entries:
        return []
    pids = [str(e["pid"]) for e in entries]
    script = r'''
pids="$*"
for pid in $pids; do
  ticks=0
  statfile="/proc/$pid/stat"
  if [ -r "$statfile" ]; then
    line=""
    read -r line < "$statfile" 2>/dev/null
    if [ -n "$line" ]; then
      rest=${line##*) }
      set -- $rest
      ticks=$(( ${12} + ${13} ))
    fi
  fi
  pss=0; rss=0
  smaps="/proc/$pid/smaps_rollup"
  if [ -r "$smaps" ]; then
    while IFS= read -r l; do
      case "$l" in
        Pss:*) set -- $l; pss=$2;;
        Rss:*) set -- $l; rss=$2;;
      esac
      [ "$pss" != 0 ] && [ "$rss" != 0 ] && break
    done < "$smaps" 2>/dev/null
  fi
  printf '%s|%s|%s|%s\n' "$pid" "$pss" "$rss" "$ticks"
done
'''
    cmd = f"run-as {PKG} sh -s " + " ".join(pids)
    pr = subprocess.run(["adb", "shell", cmd], input=script, text=True,
                        capture_output=True, timeout=timeout)
    stats = {}
    for line in pr.stdout.splitlines():
        parts = line.split("|")
        if len(parts) == 4 and parts[0].isdigit():
            stats[int(parts[0])] = (int(parts[1] or 0), int(parts[2] or 0),
                                    int(parts[3] or 0))
    procs: list[dict] = []
    for e in entries:
        if e["pid"] not in stats:
            continue
        pss, rss, ticks = stats[e["pid"]]
        cls = classify_process(str(e["pid"]), e["comm"], e["cmd"], host_pid)
        if cls is None:
            continue
        procs.append({"pid": e["pid"], "pss_kb": pss, "rss_kb": rss,
                      "ticks": ticks, "comm": e["comm"], "cmd": e["cmd"],
                      "class": cls})
    return procs


def classify_process(pid: str, comm: str, cmd: str, host_pid: str) -> str | None:
    if pid == host_pid or cmd.strip() == PKG or comm.startswith("dev.fervflow"):
        return "host_app"
    if "/rootfs/" not in cmd:
        return None
    m = re.search(r"--argv0 (\S+)", cmd)
    argv0 = m.group(1) if m else ""
    if argv0 in ("/usr/bin/Hyprland", "Hyprland"):
        return "Hyprland (Aquamarine in-process)"
    if argv0 in ("/usr/bin/start-hyprland", "dbus-run-session"):
        return "session_wrapper"
    if argv0 == "Xwayland" or f"{ROOTFS}/usr/bin/Xwayland" in cmd:
        return "Xwayland"
    if argv0 in ("kitty", "/usr/bin/kitty", "/usr/bin/kitten"):
        return "kitty"
    if argv0 in ("wvkbd-mobintl", "/usr/bin/wvkbd-mobintl"):
        return "wvkbd"
    if argv0 == "xterm":
        return "xterm"
    if argv0 == "vkcube":
        return "vkcube"
    if ("brazo-clipboard-bridge" in cmd or argv0 in ("wl-paste", "wl-copy")):
        return "clipboard_bridge"
    if argv0 == "/usr/bin/brazo-session" or "brazo-session" in cmd:
        return "session_script"
    return "session_helpers"


def aggregate_processes(procs: list[dict]) -> dict[str, dict]:
    agg: dict[str, dict] = {}
    for p in procs:
        a = agg.setdefault(p["class"], {"count": 0, "pss_kb": 0, "rss_kb": 0, "ticks": 0,
                                        "pids": []})
        a["count"] += 1
        a["pss_kb"] += p["pss_kb"]
        a["rss_kb"] += p["rss_kb"]
        a["ticks"] += p["ticks"]
        a["pids"].append(p["pid"])
    return agg


def read_system_cpu() -> tuple[int, int]:
    out = run(["adb", "shell", "cat /proc/stat"], timeout=10).stdout
    for line in out.splitlines():
        if line.startswith("cpu "):
            vals = [int(x) for x in line.split()[1:]]
            idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
            total = sum(vals[:8])
            return total, idle
    return 0, 0


def read_power_thermal() -> dict:
    b = run(["adb", "shell", "dumpsys battery"], timeout=10).stdout
    t = run(["adb", "shell", "dumpsys thermalservice"], timeout=10).stdout
    info: dict = {"battery_level": None, "battery_status": None,
                  "battery_temp_c": None, "charge_counter_uah": None,
                  "thermal_status": None, "skin_c": None, "cpu_max_c": None,
                  "gpu_max_c": None, "battery_therm_c": None}
    for line in b.splitlines():
        line = line.strip()
        if line.startswith("level:"):
            info["battery_level"] = int(line.split(":")[1])
        elif line.startswith("status:"):
            info["battery_status"] = int(line.split(":")[1])
        elif line.startswith("temperature:"):
            info["battery_temp_c"] = int(line.split(":")[1]) / 10.0
        elif line.startswith("Charge counter:"):
            info["charge_counter_uah"] = int(line.split(":")[1])
    m = re.search(r"Thermal Status:\s*(\d+)", t)
    if m:
        info["thermal_status"] = int(m.group(1))
    temps = {}
    for m in re.finditer(r"Temperature\{mValue=([0-9.\-]+), mType=\d+, mName=([^,}]+)", t):
        temps[m.group(2)] = float(m.group(1))
    if temps:
        info["skin_c"] = temps.get("skin")
        info["battery_therm_c"] = temps.get("battery")
        cpus = [v for k, v in temps.items() if k.startswith("CPU")]
        gpus = [v for k, v in temps.items() if k.startswith("GPU")]
        if cpus:
            info["cpu_max_c"] = max(cpus)
        if gpus:
            info["gpu_max_c"] = max(gpus)
    return info


def snapshot_processes(tag: str, raw_dir: Path, procs: list[dict] | None = None) -> dict:
    if procs is None:
        procs = collect_processes()
    (raw_dir / f"processes-{tag}.txt").write_text(
        "\n".join(f"{p['pid']}\t{p['class']}\tpss={p['pss_kb']}kB\trss={p['rss_kb']}kB\t{p['cmd']}"
                  for p in procs) + "\n")
    return aggregate_processes(procs)


def screenshot_mean(path: Path) -> float:
    p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=20)
    path.write_bytes(p.stdout)
    m = run(["magick", str(path), "-format", "%[fx:mean]", "info:"], timeout=20)
    try:
        return float(m.stdout.strip())
    except ValueError:
        return -1.0


def cmd_idle(args: argparse.Namespace) -> None:
    out_dir = Path(args.out)
    raw_dir = out_dir / "idle-raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    for f in ("idle-cpu-window.json",):
        try:
            (out_dir / f).unlink()
        except FileNotFoundError:
            pass
    rotation_landscape()
    cleanup_before_run()
    clear_markers()
    logcat_clear()
    start_intent(["--ez", "start_session", "true", "--es", "session_log",
                  "session.log", "--es", "result", "session-start.txt"])
    if not wait_ready_fast(15):
        raise SystemExit("idle session failed to start")
    print("idle: session ready, settling 10s", flush=True)
    time.sleep(10)
    start_mono = time.monotonic()
    total_s = args.minutes * 60
    interval = args.sample_interval
    cols = ["elapsed_s", "epoch_ms", "battery_level", "battery_temp_c", "charge_counter_uah",
            "thermal_status", "skin_c", "battery_therm_c", "cpu_max_c", "gpu_max_c",
            "system_busy_pct", "host_pss_kb", "hyprland_pss_kb", "xwayland_pss_kb",
            "kitty_pss_kb", "clipboard_pss_kb", "total_session_pss_kb", "total_session_rss_kb",
            "total_ticks", "host_ticks", "hyprland_ticks", "xwayland_ticks", "kitty_ticks",
            "app_alive", "ready_marker"]
    rows: list[dict] = []
    prev_sys = read_system_cpu()
    first_sample: dict | None = None
    sample_idx = 0
    while True:
        if sample_idx > 0:
            target = min(sample_idx * interval, total_s)
            wait = target - (time.monotonic() - start_mono)
            if wait > 0:
                time.sleep(wait)
        elapsed_pre = time.monotonic() - start_mono
        if elapsed_pre > total_s + 0.05:
            break
        procs = collect_processes()
        agg = aggregate_processes(procs)
        sys_total, sys_idle = read_system_cpu()
        power = read_power_thermal()
        elapsed = time.monotonic() - start_mono
        d_total = sys_total - prev_sys[0]
        d_idle = sys_idle - prev_sys[1]
        busy = round((1.0 - d_idle / d_total) * 100.0, 2) if d_total > 0 else None
        prev_sys = (sys_total, sys_idle)
        cur_ticks = {k: v["ticks"] for k, v in agg.items()}
        total_pss = sum(v["pss_kb"] for k, v in agg.items() if k != "host_app")
        total_rss = sum(v["rss_kb"] for k, v in agg.items() if k != "host_app")
        row = {
            "elapsed_s": round(elapsed, 2),
            "epoch_ms": int(time.time() * 1000),
            "battery_level": power["battery_level"],
            "battery_temp_c": power["battery_temp_c"],
            "charge_counter_uah": power["charge_counter_uah"],
            "thermal_status": power["thermal_status"],
            "skin_c": power["skin_c"],
            "battery_therm_c": power["battery_therm_c"],
            "cpu_max_c": power["cpu_max_c"],
            "gpu_max_c": power["gpu_max_c"],
            "system_busy_pct": busy,
            "host_pss_kb": agg.get("host_app", {}).get("pss_kb", 0),
            "hyprland_pss_kb": agg.get("Hyprland (Aquamarine in-process)", {}).get("pss_kb", 0),
            "xwayland_pss_kb": agg.get("Xwayland", {}).get("pss_kb", 0),
            "kitty_pss_kb": agg.get("kitty", {}).get("pss_kb", 0),
            "clipboard_pss_kb": agg.get("clipboard_bridge", {}).get("pss_kb", 0),
            "total_session_pss_kb": total_pss,
            "total_session_rss_kb": total_rss,
            "total_ticks": sum(cur_ticks.values()),
            "host_ticks": agg.get("host_app", {}).get("ticks", 0),
            "hyprland_ticks": agg.get("Hyprland (Aquamarine in-process)", {}).get("ticks", 0),
            "xwayland_ticks": agg.get("Xwayland", {}).get("ticks", 0),
            "kitty_ticks": agg.get("kitty", {}).get("ticks", 0),
            "app_alive": bool(app_pid()),
            "ready_marker": run(["adb", "shell", f"run-as {PKG} test -s files/run/session-ready"],
                                check=False).returncode == 0,
        }
        rows.append(row)
        if sample_idx == 0:
            first_sample = {"sys_total": sys_total, "sys_idle": sys_idle,
                            "ticks": cur_ticks, "mono": time.monotonic(), "agg": agg}
            snapshot_processes("idle-start", raw_dir, procs)
            screenshot_mean(raw_dir / "idle-start.png")
            print(f"idle: start pss host={row['host_pss_kb']}k hypr={row['hyprland_pss_kb']}k "
                  f"kitty={row['kitty_pss_kb']}k xwayland={row['xwayland_pss_kb']}k "
                  f"total={total_pss}k", flush=True)
        if first_sample is not None and elapsed >= args.cpu_window - 0.01 and \
                not (out_dir / "idle-cpu-window.json").exists():
            dt_win = time.monotonic() - first_sample["mono"]
            dt_total = sys_total - first_sample["sys_total"]
            dt_idle = sys_idle - first_sample["sys_idle"]
            system_busy = round((1.0 - dt_idle / dt_total) * 100.0, 2) if dt_total > 0 else None
            classes = sorted(set(first_sample["ticks"]) | set(cur_ticks))
            per_class = {}
            for c in classes:
                dticks = cur_ticks.get(c, 0) - first_sample["ticks"].get(c, 0)
                per_class[c] = {
                    "cpu_pct_one_core": round(dticks / dt_win, 2),
                    "pss_kb": agg.get(c, {}).get("pss_kb", 0),
                    "rss_kb": agg.get(c, {}).get("rss_kb", 0),
                    "processes": agg.get(c, {}).get("count", 0),
                }
            cpu_window = {
                "window_s": round(dt_win, 3),
                "system_busy_pct": system_busy,
                "class_cpu": per_class,
                "total_session_cpu_pct_one_core": round(
                    sum(cur_ticks.get(c, 0) - first_sample["ticks"].get(c, 0) for c in classes
                        if c != "host_app") / dt_win, 2),
                "host_app_cpu_pct_one_core": per_class.get("host_app", {}).get("cpu_pct_one_core", 0),
                "process_snapshot": {
                    c: {k: v for k, v in agg[c].items() if k != "pids"}
                    for c in sorted(agg)
                },
                "processes": [
                    {"pid": p["pid"], "class": p["class"], "pss_kb": p["pss_kb"],
                     "rss_kb": p["rss_kb"], "comm": p["comm"]}
                    for p in procs
                ],
            }
            snapshot_processes("idle-60s", raw_dir, procs)
            screenshot_mean(raw_dir / "idle-60s.png")
            (out_dir / "idle-cpu-window.json").write_text(json.dumps(cpu_window, indent=2) + "\n")
            print(f"idle: {dt_win:.1f}s window system_busy={system_busy}% "
                  f"host_cpu={cpu_window['host_app_cpu_pct_one_core']}% "
                  f"session_cpu={cpu_window['total_session_cpu_pct_one_core']}%", flush=True)
        print(f"idle: t={elapsed:.0f}s battery={row['battery_level']}% "
              f"temp={row['battery_temp_c']}C skin={row['skin_c']}C "
              f"cpu={row['cpu_max_c']}C pss_total={total_pss}kB alive={row['app_alive']}",
              flush=True)
        sample_idx += 1
        if elapsed >= total_s - 0.5:
            break
    snapshot_processes("idle-end", raw_dir)
    screenshot_mean(raw_dir / "idle-end.png")
    with (out_dir / "idle-samples.tsv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols, delimiter="\t")
        w.writeheader()
        w.writerows(rows)
    summary = {
        "duration_s": round(time.monotonic() - start_mono, 2),
        "samples": len(rows),
        "samples_path": "idle-samples.tsv",
        "cpu_window": json.loads((out_dir / "idle-cpu-window.json").read_text())
        if (out_dir / "idle-cpu-window.json").exists() else None,
        "battery_start": rows[0]["battery_level"], "battery_end": rows[-1]["battery_level"],
        "charge_counter_start_uah": rows[0]["charge_counter_uah"],
        "charge_counter_end_uah": rows[-1]["charge_counter_uah"],
        "battery_temp_start_c": rows[0]["battery_temp_c"],
        "battery_temp_end_c": rows[-1]["battery_temp_c"],
        "skin_start_c": rows[0]["skin_c"], "skin_end_c": rows[-1]["skin_c"],
        "cpu_max_end_c": rows[-1]["cpu_max_c"],
        "thermal_status_max": max((r["thermal_status"] or 0) for r in rows),
        "pss_kb_start": rows[0]["total_session_pss_kb"],
        "pss_kb_end": rows[-1]["total_session_pss_kb"],
        "app_alive_all": all(r["app_alive"] and r["ready_marker"] for r in rows),
    }
    (out_dir / "idle-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2), flush=True)
    stop_session(force=True)


def guest_cmd(cmd: str, timeout_ms: int = 15000, out_name: str = "g2-measure-guest.txt") -> str:
    p = subprocess.run(
        [str(ROOT / "tools/device-gate2-guest.sh"), cmd, str(timeout_ms), out_name],
        text=True, capture_output=True, timeout=timeout_ms / 1000.0 + 20, stdin=subprocess.DEVNULL,
    )
    out = p.stdout
    m = re.search(r"STDOUT_BEGIN\n(.*?)STDOUT_END", out, re.S)
    if m:
        return m.group(1)
    return out


def ffprobe_pts_ms(video: Path) -> list[float]:
    out = subprocess.check_output(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
         "frame=best_effort_timestamp_time", "-of", "csv=p=0", str(video)],
        text=True, stdin=subprocess.DEVNULL,
    )
    return [float(line.strip()) * 1000.0 for line in out.splitlines() if line.strip()]


def extract_gray_crop(video: Path, w: int, h: int, x: int = 0, y: int = 0) -> list[bytes]:
    p = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(video), "-vf",
         f"crop={w}:{h}:{x}:{y},format=gray", "-fps_mode", "passthrough",
         "-f", "rawvideo", "-"],
        capture_output=True, check=True, timeout=180, stdin=subprocess.DEVNULL,
    )
    raw = p.stdout
    size = w * h
    n = len(raw) // size
    return [raw[i * size:(i + 1) * size] for i in range(n)]


def video_size(video: Path) -> tuple[int, int]:
    out = subprocess.check_output(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
         "stream=width,height", "-of", "csv=p=0", str(video)],
        text=True, stdin=subprocess.DEVNULL,
    ).strip()
    w, h = out.split(",")[:2]
    return int(w), int(h)


def ocr_bugreport_offset_ms(video: Path, pts_ms: list[float], date_str: str,
                            tz_str: str, sample_step: int = 7,
                            approx_epoch_ms: float | None = None) -> tuple[float, dict]:
    """Fit epoch(frame) = offset + PTS using OCR of screenrecord's timestamp overlay."""
    w, h = video_size(video)
    ocr_w = min(w, max(400, int(w * 0.45)))
    ocr_h = max(40, int(h * 0.055))
    crops = extract_gray_crop(video, ocr_w, ocr_h, 0, 0)
    n = min(len(crops), len(pts_ms))
    indices = sorted(set(list(range(0, n, max(1, sample_step))) + [n - 1]))
    offsets: list[float] = []
    ocred: dict[int, str] = {}
    import tempfile
    with tempfile.TemporaryDirectory(prefix="brazo-ocr-") as td:
        for idx in indices:
            if idx >= len(crops):
                continue
            inv = bytes(255 - b for b in crops[idx])
            # Add a white (inverted background) left margin so tesseract does
            # not drop a leading '1' from the hour (17 -> 07).
            pad = 24
            rows = []
            for yy in range(ocr_h):
                rows.append(b"\xff" * pad + inv[yy * ocr_w:(yy + 1) * ocr_w])
            p = Path(td) / f"f{idx:04d}.pgm"
            p.write_bytes(f"P5\n{ocr_w + pad} {ocr_h}\n255\n".encode() + b"".join(rows))
            out = subprocess.run(
                ["tesseract", str(p), "stdout", "--psm", "7"],
                capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL,
            ).stdout.strip()
            ocred[idx] = out
            m = re.search(r"(\d{1,2})[:.](\d{2})[:.](\d{2})[.,:]?(\d{3})", out)
            if not m:
                continue
            hh, mm, ss, mss = (int(m.group(1)), int(m.group(2)),
                               int(m.group(3)), int(m.group(4)))
            from datetime import datetime, timedelta, timezone
            tzsign = 1 if tz_str[0] == "+" else -1
            tz = timezone(tzsign * timedelta(hours=int(tz_str[1:3]),
                                             minutes=int(tz_str[3:5])))
            base_dt = datetime.strptime(date_str, "%Y-%m-%d").replace(tzinfo=tz)
            candidates = []
            for add_h in (0, 10, 20):
                hh2 = hh + add_h
                if hh2 > 23:
                    continue
                try:
                    dt = base_dt.replace(hour=hh2, minute=mm, second=ss,
                                         microsecond=mss * 1000)
                except ValueError:
                    continue
                candidates.append(dt.timestamp() * 1000.0)
            if not candidates:
                continue
            if approx_epoch_ms is not None:
                wall_epoch_ms = min(candidates, key=lambda c: abs(c - approx_epoch_ms))
            else:
                wall_epoch_ms = candidates[0]
            offsets.append(wall_epoch_ms - pts_ms[idx])
    if not offsets:
        raise RuntimeError("bugreport timestamp OCR failed to produce an anchor")
    offsets.sort()
    base = statistics.median(offsets)
    residuals = [round(o - base, 2) for o in offsets
                 if abs(o - base) < 2000]
    info = {"ocr_samples": len(offsets), "ocr_anchor_count": len(offsets),
            "offset_ms_median": round(base, 2),
            "residual_spread_ms": round(max(residuals) - min(residuals), 2) if residuals else None,
            "ocr_text_samples": {str(k): v for k, v in list(ocred.items())[:5]}}
    return base, info


def band_diff_count(a: bytes, b: bytes, pixel_threshold: int = 45) -> int:
    return sum(1 for x, y in zip(a, b) if abs(x - y) > pixel_threshold)


def latest_frame_before(times: list[float], t_ms: float) -> int | None:
    idx = None
    for i, tm in enumerate(times):
        if tm <= t_ms:
            idx = i
        else:
            break
    return idx


def first_frame_in_window(times: list[float], start_ms: float, end_ms: float) -> range:
    out = []
    for i, tm in enumerate(times):
        if start_ms <= tm <= end_ms:
            out.append(i)
        elif tm > end_ms:
            break
    return out


def prepare_noblink_kitty() -> None:
    """Replace the startup Kitty with one that has a non-blinking cursor.

    The blinking cursor otherwise changes the terminal image while idle and
    masks the glyph-update frame used for input latency measurement.
    """
    procs = collect_processes()
    kitty_pids = []
    for p in procs:
        if p["class"] == "kitty" and "--argv0 kitty " in p["cmd"]:
            kitty_pids.append(str(p["pid"]))
    if kitty_pids:
        adb("shell", f"run-as {PKG} kill -TERM " + " ".join(kitty_pids), check=False)
        time.sleep(0.7)
    guest_cmd(
        f"export XDG_RUNTIME_DIR={RUN}; "
        f"export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t {RUN}/hypr | head -1); "
        "hyprctl dispatch 'hl.dsp.exec_cmd(\"kitty --override cursor_blink_interval=0\")'; "
        "sleep 1.6; hyprctl clients | grep -E 'class: kitty'",
        timeout_ms=12000, out_name="latency-kitty.txt",
    )
    time.sleep(1.0)
    # Focus the new fullscreen Kitty and park the pointer away from text.
    adb("shell", "input", "tap", "1280", "800", check=False)
    time.sleep(0.4)


KEYCODE_NAMES = [chr(ord("A") + i) for i in range(26)]


def run_latency_round(run_idx: int, args: argparse.Namespace, raw_dir: Path,
                      out_dir: Path) -> list[dict]:
    cleanup_before_run()
    clear_markers()
    logcat_clear()
    start_intent(["--ez", "start_session", "true", "--es", "session_log",
                  "session.log", "--es", "result", "session-start.txt"])
    if not wait_ready_fast(15):
        raise RuntimeError("latency session failed to start")
    time.sleep(1.0)
    prepare_noblink_kitty()
    date_str, tz_str = sh("date +%Y-%m-%d; date +%z").split()
    nkeys = args.keys
    keys = [KEYCODE_NAMES[i % 26] for i in range(nkeys)]
    pre_s = 2.2
    sleep_between = 0.55
    time_limit = int(pre_s + nkeys * 0.8 + 4.0)
    dev_video = f"/sdcard/latency-{run_idx}.mp4"
    sh(f"rm -f {dev_video}", check=False)
    rec = subprocess.Popen(
        ["adb", "shell", "screenrecord", "--bugreport", "--size", "1280x800",
         "--bit-rate", "8M", "--time-limit", str(time_limit), dev_video],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
    )
    time.sleep(pre_s)
    # Build a device-side key sequence with device timestamps bracketing each
    # `input keyevent` call.
    loop = []
    for i, k in enumerate(keys):
        loop.append(
            f'a=$(date +%s%3N); input keyevent KEYCODE_{k}; '
            f'b=$(date +%s%3N); echo "KEY {i} {k} $a $b"; sleep {sleep_between}'
        )
    key_script = "; ".join(loop)
    kp = subprocess.run(["adb", "shell", key_script], text=True, capture_output=True,
                        timeout=time_limit + 20, stdin=subprocess.DEVNULL)
    key_lines = [l for l in kp.stdout.splitlines() if l.startswith("KEY ")]
    try:
        rec.wait(timeout=time_limit + 20)
    except subprocess.TimeoutExpired:
        rec.kill()
    time.sleep(0.4)
    remote_ls = sh(f"ls -l {dev_video} 2>&1", check=False).strip()
    local_video = raw_dir / f"latency-{run_idx}.mp4"
    if not args.keep_video:
        local_video = Path("/tmp/opencode") / f"latency-{run_idx}.mp4"
        local_video.parent.mkdir(parents=True, exist_ok=True)
    pull = run(["adb", "pull", dev_video, str(local_video)], timeout=60)
    sh(f"rm -f {dev_video}", check=False)
    if not local_video.is_file() or local_video.stat().st_size < 1000:
        raise RuntimeError(
            f"screenrecord produced no latency video: rc={rec.returncode} remote={remote_ls!r} "
            f"pull_rc={pull.returncode} pull_out={pull.stdout.strip()!r} pull_err={pull.stderr.strip()!r}")
    pts = ffprobe_pts_ms(local_video)
    approx_epoch = int(sh("date +%s%3N").strip())
    offset, ocr_info = ocr_bugreport_offset_ms(local_video, pts, date_str, tz_str,
                                               approx_epoch_ms=approx_epoch)
    times = [offset + p for p in pts]
    # Prompt band at 1920x1200 (scale 0.75 from the 2560x1600 panel):
    # top app bar is screen y 0..104; Kitty text row starts around screen y 114.
    vw, vh = video_size(local_video)
    scale = vw / 2560.0
    band_y = int(114 * scale) - 2
    band_h = max(16, int(26 * scale))
    band_w = int(1000 * scale)
    bands = extract_gray_crop(local_video, band_w, band_h, 0, band_y)
    if len(bands) != len(times):
        n = min(len(bands), len(times))
        bands, times = bands[:n], times[:n]
    key_rows: list[dict] = []
    # Static noise before the first key.
    first_t0 = int(key_lines[0].split()[-2]) if key_lines else 0
    static_idx = [i for i, t in enumerate(times)
                  if first_t0 - 900 <= t <= first_t0 - 60]
    noise = 0
    for a_i, b_i in zip(static_idx, static_idx[1:]):
        noise = max(noise, band_diff_count(bands[a_i], bands[b_i]))
    threshold = max(4, noise * 3 + 2)
    for line in key_lines:
        parts = line.split()
        if len(parts) != 5:
            continue
        _, idx_s, key, t0_s, t1_s = parts
        t0, t1 = int(t0_s), int(t1_s)
        nxt_t1 = None
        try:
            next_i = int(idx_s) + 1
            if next_i < len(key_lines):
                nxt_t1 = int(key_lines[next_i].split()[-1])
        except Exception:
            pass
        ref = latest_frame_before(times, t1 - 30)
        if ref is None:
            key_rows.append({"run": run_idx, "key_index": int(idx_s), "key": key,
                             "t0_ms": t0, "t1_ms": t1, "status": "no_ref"})
            continue
        win_start = t1 - 20
        win_end = min(t1 + 550, (nxt_t1 - 40) if nxt_t1 else t1 + 550)
        found = None
        found_diff = 0
        for j in first_frame_in_window(times, win_start, win_end):
            d = band_diff_count(bands[j], bands[ref])
            if d >= threshold:
                found = j
                found_diff = d
                break
        if found is None:
            key_rows.append({"run": run_idx, "key_index": int(idx_s), "key": key,
                             "t0_ms": t0, "t1_ms": t1, "status": "missed",
                             "static_noise": noise, "threshold": threshold})
            continue
        visible = times[found]
        key_rows.append({
            "run": run_idx, "key_index": int(idx_s), "key": key,
            "t0_ms": t0, "t1_ms": t1, "visible_ms": round(visible, 1),
            "latency_after_input_ms": round(visible - t1, 1),
            "latency_from_t0_ms": round(visible - t0, 1),
            "input_command_ms": t1 - t0,
            "diff_pixels": found_diff, "frame_index": found,
            "status": "ok", "static_noise": noise, "threshold": threshold,
        })
    # Save representative pre/post prompt crop montage PNG for evidence.
    try:
        ok_rows = [r for r in key_rows if r.get("status") == "ok"]
        if ok_rows:
            first = ok_rows[0]
            j = first["frame_index"]
            ref = latest_frame_before(times, first["t1_ms"] - 30)
            def write_pgm(path: Path, data: bytes) -> None:
                path.write_bytes(f"P5\n{band_w} {band_h}\n255\n".encode() + data)
            write_pgm(raw_dir / f"latency-{run_idx}-before.pgm", bands[ref])
            write_pgm(raw_dir / f"latency-{run_idx}-visible.pgm", bands[j])
            run(["magick", str(raw_dir / f"latency-{run_idx}-before.pgm"),
                 str(raw_dir / f"latency-{run_idx}-visible.pgm"), "-append",
                 f"png:{raw_dir / f'latency-{run_idx}-before-after.png'}"], check=False)
            (raw_dir / f"latency-{run_idx}-before.pgm").unlink(missing_ok=True)
            (raw_dir / f"latency-{run_idx}-visible.pgm").unlink(missing_ok=True)
    except Exception:
        pass
    analysis = {"run": run_idx, "video": str(local_video), "video_size": [vw, vh],
                "frames": len(times), "static_noise_pixels": noise,
                "diff_threshold": threshold, "ocr": ocr_info,
                "keys": key_rows}
    (raw_dir / f"latency-{run_idx}-analysis.json").write_text(json.dumps(analysis, indent=2) + "\n")
    (raw_dir / f"latency-{run_idx}-keys.tsv").write_text(
        "key_index\tkey\tstatus\tlatency_after_input_ms\tlatency_from_t0_ms\t"
        "input_command_ms\tdiff_pixels\tstatic_noise\n" +
        "\n".join("\t".join(str(r.get(k, "")) for k in [
            "key_index", "key", "status", "latency_after_input_ms", "latency_from_t0_ms",
            "input_command_ms", "diff_pixels", "static_noise"]) for r in key_rows) + "\n")
    print(f"latency run {run_idx}: frames={len(times)} noise={noise} threshold={threshold} "
          f"ok={sum(1 for r in key_rows if r.get('status') == 'ok')}/{len(key_rows)} "
          f"ocr_residual={ocr_info.get('residual_spread_ms')}ms", flush=True)
    stop_session(force=True)
    return key_rows


def cmd_latency(args: argparse.Namespace) -> None:
    out_dir = Path(args.out)
    raw_dir = out_dir / "latency-raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    all_rows: list[dict] = []
    for r in range(1, args.runs + 1):
        all_rows.extend(run_latency_round(r, args, raw_dir, out_dir))
    with (out_dir / "latency-keys.tsv").open("w", newline="") as f:
        fields = ["run", "key_index", "key", "status", "t0_ms", "t1_ms", "visible_ms",
                  "latency_after_input_ms", "latency_from_t0_ms", "input_command_ms",
                  "diff_pixels", "static_noise"]
        w = csv.DictWriter(f, fieldnames=fields, delimiter="\t", extrasaction="ignore")
        w.writeheader()
        w.writerows(all_rows)
    ok = [r for r in all_rows if r.get("status") == "ok"]
    if not ok:
        raise RuntimeError("latency run produced no detected key frames")
    lat1 = [r["latency_after_input_ms"] for r in ok]
    lat0 = [r["latency_from_t0_ms"] for r in ok]
    def pct(vals: list[float], p: float) -> float:
        if not vals:
            return 0.0
        s = sorted(vals)
        k = (len(s) - 1) * p
        f = int(k)
        c = min(f + 1, len(s) - 1)
        return s[f] + (s[c] - s[f]) * (k - f)
    summary = {
        "runs": args.runs, "keys_total": len(all_rows), "keys_ok": len(ok),
        "keys_missed": sum(1 for r in all_rows if r.get("status") == "missed"),
        "latency_after_input_ms": geom_stats(lat1),
        "latency_from_t0_ms": geom_stats(lat0),
        "latency_after_input_ms_p90": round(pct(lat1, 0.90), 1),
        "latency_after_input_ms_p95": round(pct(lat1, 0.95), 1),
        "latency_from_t0_ms_p90": round(pct(lat0, 0.90), 1),
        "latency_from_t0_ms_p95": round(pct(lat0, 0.95), 1),
    }
    (out_dir / "latency-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    md = ["# Key latency (Kitty, hardware key via adb `input keyevent`)", "",
          f"- runs: {args.runs}, keys: {len(all_rows)}, ok: {len(ok)}",
          f"- method: screenrecord --bugreport 1280x800; per-frame wall clock from "
          f"bugreport overlay OCR anchored to video PTS; input timestamp T1 = device "
          f"`date +%s%3N` immediately after `input keyevent` returns; T0 = before launch.",
          f"- latency T1->visible (ms): median {summary['latency_after_input_ms']['median']}, "
          f"min {summary['latency_after_input_ms']['min']}, max {summary['latency_after_input_ms']['max']}, "
          f"p90 {summary['latency_after_input_ms_p90']}, p95 {summary['latency_after_input_ms_p95']}",
          f"- latency T0->visible (ms): median {summary['latency_from_t0_ms']['median']}, "
          f"min {summary['latency_from_t0_ms']['min']}, max {summary['latency_from_t0_ms']['max']}, "
          f"p90 {summary['latency_from_t0_ms_p90']}, p95 {summary['latency_from_t0_ms_p95']}"]
    (out_dir / "latency-summary.md").write_text("\n".join(md) + "\n")
    print(json.dumps(summary, indent=2), flush=True)


def frame_change_counts(frames: list[bytes], pixel_threshold: int = 25) -> list[int]:
    counts = [0]
    for a, b in zip(frames, frames[1:]):
        counts.append(sum(1 for x, y in zip(a, b) if abs(x - y) > pixel_threshold))
    return counts


def run_scroll_round(run_idx: int, args: argparse.Namespace, raw_dir: Path) -> dict:
    cleanup_before_run()
    clear_markers()
    logcat_clear()
    start_intent(["--ez", "start_session", "true", "--es", "session_log",
                  "session.log", "--es", "result", "session-start.txt"])
    if not wait_ready_fast(15):
        raise RuntimeError("scroll session failed to start")
    time.sleep(0.8)
    adb("shell", "input", "tap", "1280", "800", check=False)
    time.sleep(0.3)
    # Populate Kitty scrollback with a long numbered listing, then wait until
    # the rendered screen is stable before starting the recording.
    adb("shell", "input text 'seq%s1%s800'", check=False)
    time.sleep(0.2)
    adb("shell", "input keyevent KEYCODE_ENTER", check=False)
    last_hash = None
    stable = 0
    for _ in range(30):
        time.sleep(0.25)
        p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True,
                           timeout=20)
        h = hashlib.sha256(p.stdout).hexdigest()
        if h == last_hash:
            stable += 1
            if stable >= 2:
                break
        else:
            stable = 0
        last_hash = h
    time.sleep(0.3)
    # Save baseline screenshot via Android screencap for visual evidence.
    p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=20)
    (raw_dir / f"scroll-{run_idx}-before.png").write_bytes(p.stdout)
    date_str, tz_str = sh("date +%Y-%m-%d; date +%z").split()
    swipes = args.swipes
    duration_ms = 500
    gap_s = 0.2
    pre_s = 2.0
    time_limit = int(pre_s + swipes * (0.5 + 0.2 + 0.25 + gap_s) + 3.0)
    dev_video = f"/sdcard/scroll-{run_idx}.mp4"
    sh(f"rm -f {dev_video}", check=False)
    rec = subprocess.Popen(
        ["adb", "shell", "screenrecord", "--bugreport", "--size", "1280x800",
         "--bit-rate", "8M", "--time-limit", str(time_limit), dev_video],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
    )
    time.sleep(pre_s)
    loop = []
    for i in range(swipes):
        y1, y2 = (450, 1350) if i % 2 == 0 else (1350, 450)
        loop.append(
            f'a=$(date +%s%3N); input swipe 1280 {y1} 1280 {y2} {duration_ms}; '
            f'b=$(date +%s%3N); echo "SWIPE {i} $a $b"; sleep {gap_s}'
        )
    sw = subprocess.run(["adb", "shell", "; ".join(loop)], text=True,
                        capture_output=True, timeout=time_limit + 20,
                        stdin=subprocess.DEVNULL)
    swipe_lines = [l for l in sw.stdout.splitlines() if l.startswith("SWIPE ")]
    try:
        rec.wait(timeout=time_limit + 20)
    except subprocess.TimeoutExpired:
        rec.kill()
    p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=20)
    (raw_dir / f"scroll-{run_idx}-after.png").write_bytes(p.stdout)
    local_video = Path("/tmp/opencode") / f"scroll-{run_idx}.mp4"
    local_video.parent.mkdir(parents=True, exist_ok=True)
    adb("pull", dev_video, str(local_video), check=False)
    sh(f"rm -f {dev_video}", check=False)
    if not local_video.is_file() or local_video.stat().st_size < 1000:
        raise RuntimeError("screenrecord produced no scroll video")
    pts = ffprobe_pts_ms(local_video)
    approx_epoch = int(sh("date +%s%3N").strip())
    offset, ocr_info = ocr_bugreport_offset_ms(local_video, pts, date_str, tz_str,
                                               approx_epoch_ms=approx_epoch)
    times = [offset + p for p in pts]
    vw, vh = video_size(local_video)
    # Left text column of Kitty (numbered lines), away from the top bar,
    # pointer icon and prompt/cursor line.  Keep full capture resolution so
    # the 1x-scale terminal glyphs are not lost to downscaling.
    if vw >= 1900:
        crop_w, crop_h, x, y = int(200 * vw / 1280), int(620 * vh / 800), 0, int(60 * vh / 800)
    else:
        crop_w, crop_h, x, y = 200, 620, 0, 60
    p = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(local_video), "-vf",
         f"crop={crop_w}:{crop_h}:{x}:{y},format=gray",
         "-fps_mode", "passthrough", "-f", "rawvideo", "-"],
        capture_output=True, check=True, timeout=180, stdin=subprocess.DEVNULL,
    )
    ww, hh = crop_w, crop_h
    raw = p.stdout
    nfr = len(raw) // (ww * hh)
    frames = [raw[i * ww * hh:(i + 1) * ww * hh] for i in range(nfr)]
    if len(times) != len(frames):
        n = min(len(times), len(frames))
        times, frames = times[:n], frames[:n]
    diffs = frame_change_counts(frames, 25)
    # Determine a static-noise threshold from the frames before first swipe T0.
    first_t0 = int(swipe_lines[0].split()[2]) if swipe_lines else 0
    static = [i for i, t in enumerate(times)
              if first_t0 - 900 <= t <= first_t0 - 60]
    static_diff = max((diffs[i] for i in static if i > 0), default=0)
    change_threshold = max(20, static_diff * 3 + 10)
    changed = [i for i in range(1, len(times)) if diffs[i] >= change_threshold]
    changed_times = [times[i] for i in changed]
    swipe_rows = []
    for line in swipe_lines:
        parts = line.split()
        if len(parts) != 4:
            continue
        _, idx_s, t0_s, t1_s = parts
        t0, t1 = int(t0_s), int(t1_s)
        gesture_start = t1 - duration_ms
        # First visible frame change after the gesture begins (allow 40 ms
        # clock/OCR jitter before the nominal start).
        cand = [t for t in changed_times if t >= gesture_start - 40 and t <= t1 + 400]
        resp = round(cand[0] - gesture_start, 1) if cand else None
        swipe_rows.append({
            "run": run_idx, "swipe": int(idx_s), "t0_ms": t0, "t1_ms": t1,
            "gesture_start_est_ms": gesture_start,
            "first_change_ms": round(cand[0], 1) if cand else None,
            "response_ms": resp,
            "change_frames_in_swipe": sum(1 for t in changed_times
                                          if gesture_start <= t <= t1 + 200),
        })
    # Frame pacing within each gesture (exclude the 200ms rests between
    # alternating swipes, otherwise inter-gesture idle gaps masquerade as
    # dropped frames).
    if swipe_lines:
        act_start = int(swipe_lines[0].split()[2]) - 100
        act_end = int(swipe_lines[-1].split()[3]) + 150
    else:
        act_start = act_end = 0
    per_swipe_fps = []
    within_gaps: list[float] = []
    act_times: list[float] = []
    for sw in swipe_rows:
        ws = sw["gesture_start_est_ms"] - 20
        we = sw["t1_ms"] + 60
        sw_times = [t for t in changed_times if ws <= t <= we]
        act_times.extend(sw_times)
        sw["frames_inside_gesture"] = len(sw_times)
        if len(sw_times) >= 2:
            span = (sw_times[-1] - sw_times[0]) / 1000.0
            if span > 0:
                per_swipe_fps.append((len(sw_times) - 1) / span)
            within_gaps.extend(round(b - a, 1) for a, b in zip(sw_times, sw_times[1:]))
    act_times = sorted(act_times)
    gaps = within_gaps
    span_s = (act_times[-1] - act_times[0]) / 1000.0 if len(act_times) > 1 else 0
    fps = round(statistics.median(per_swipe_fps), 2) if per_swipe_fps else 0
    gaps_sorted = sorted(gaps)
    def gpct(p: float) -> float:
        if not gaps_sorted:
            return 0.0
        k = (len(gaps_sorted) - 1) * p
        f = int(k)
        c = min(f + 1, len(gaps_sorted) - 1)
        return round(gaps_sorted[f] + (gaps_sorted[c] - gaps_sorted[f]) * (k - f), 1)
    analysis = {
        "run": run_idx, "video_frames": len(times), "content_change_frames": len(changed),
        "static_noise_pixels": static_diff, "change_threshold": change_threshold,
        "ocr": ocr_info,
        "active_window_ms": [act_start, act_end],
        "active_change_frames": len(act_times),
        "active_span_s": round(span_s, 3), "fps_during_scroll": fps,
        "fps_per_swipe": [round(x, 2) for x in per_swipe_fps],
        "gap_ms_min": gaps_sorted[0] if gaps_sorted else 0,
        "gap_ms_median": gpct(0.5), "gap_ms_p95": gpct(0.95),
        "gap_ms_max": gaps_sorted[-1] if gaps_sorted else 0,
        "gaps_gt_16_7ms": sum(1 for g in gaps if g > 16.7),
        "gaps_gt_33_3ms": sum(1 for g in gaps if g > 33.3),
        "swipes": swipe_rows,
        "changed_frame_times_ms": [round(t, 1) for t in act_times],
    }
    (raw_dir / f"scroll-{run_idx}-analysis.json").write_text(json.dumps(analysis, indent=2) + "\n")
    with (raw_dir / f"scroll-{run_idx}-swipes.tsv").open("w", newline="") as f:
        fields = ["run", "swipe", "t0_ms", "t1_ms", "gesture_start_est_ms",
                  "first_change_ms", "response_ms", "change_frames_in_swipe",
                  "frames_inside_gesture"]
        w = csv.DictWriter(f, fieldnames=fields, delimiter="\t")
        w.writeheader(); w.writerows(swipe_rows)
    print(f"scroll run {run_idx}: frames={len(times)} active_changes={len(act_times)} "
          f"fps={fps} gaps p95={gpct(0.95)}ms max={gaps_sorted[-1] if gaps_sorted else 0}ms "
          f"swipe_response={[r['response_ms'] for r in swipe_rows]}", flush=True)
    stop_session(force=True)
    return analysis


def cmd_scroll(args: argparse.Namespace) -> None:
    out_dir = Path(args.out)
    raw_dir = out_dir / "scroll-raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    runs = [run_scroll_round(i, args, raw_dir) for i in range(1, args.runs + 1)]
    responses = [s["response_ms"] for r in runs for s in r["swipes"]
                 if s["response_ms"] is not None]
    fps_vals = [r["fps_during_scroll"] for r in runs]
    p95_vals = [r["gap_ms_p95"] for r in runs]
    max_vals = [r["gap_ms_max"] for r in runs]
    summary = {
        "runs": args.runs, "swipes_per_run": args.swipes,
        "fps_during_scroll": geom_stats(fps_vals),
        "scroll_response_ms": geom_stats(responses) if responses else {"n": 0, "median": 0, "min": 0, "max": 0},
        "gap_p95_ms_max_over_runs": max(p95_vals) if p95_vals else 0,
        "gap_max_ms_max_over_runs": max(max_vals) if max_vals else 0,
        "gaps_gt_33_3ms_total": sum(r["gaps_gt_33_3ms"] for r in runs),
        "gaps_gt_16_7ms_total": sum(r["gaps_gt_16_7ms"] for r in runs),
        "per_run": [{k: v for k, v in r.items() if k not in ("swipes", "changed_frame_times_ms")}
                    for r in runs],
    }
    (out_dir / "scroll-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    md = ["# Touch scroll responsiveness and frame pacing", "",
          f"- runs: {args.runs}, swipes per run: {args.swipes} (500 ms alternating swipes y=450<->1350 at x=1280)",
          f"- screenrecord --bugreport 1280x800; timestamp overlay OCR anchored to PTS; "
          f"changed frames detected in Kitty content region.",
          f"- update fps during scroll (median of per-gesture rates): median "
          f"{summary['fps_during_scroll']['median']}, min {summary['fps_during_scroll']['min']}, "
          f"max {summary['fps_during_scroll']['max']}",
          f"- swipe gesture-start to first visible scroll frame (ms): "
          f"median {summary['scroll_response_ms']['median']}, min {summary['scroll_response_ms']['min']}, "
          f"max {summary['scroll_response_ms']['max']}",
          f"- within-gesture update gap p95 max across runs: {summary['gap_p95_ms_max_over_runs']} ms; "
          f"max gap: {summary['gap_max_ms_max_over_runs']} ms; "
          f"gaps>33.3ms: {summary['gaps_gt_33_3ms_total']}; gaps>16.7ms: {summary['gaps_gt_16_7ms_total']} "
          f"(200 ms rests between alternating swipes excluded)"]
    (out_dir / "scroll-summary.md").write_text("\n".join(md) + "\n")
    print(json.dumps(summary, indent=2), flush=True)


def cmd_soak(args: argparse.Namespace) -> None:
    out_dir = Path(args.out)
    raw_dir = out_dir / "soak-raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    for f in raw_dir.glob("soak-shot-*.png"):
        f.unlink(missing_ok=True)
    rotation_landscape()
    cleanup_before_run()
    clear_markers()
    logcat_clear()
    start_intent(["--ez", "start_session", "true", "--es", "session_log",
                  "session.log", "--es", "result", "session-start.txt"])
    if not wait_ready_fast(15):
        raise SystemExit("soak session failed to start")
    time.sleep(1.0)
    adb("shell", "input", "tap", "1280", "800", check=False)
    time.sleep(0.3)
    adb("shell", "input text 'seq%s1%s300'", check=False)
    time.sleep(0.2)
    adb("shell", "input keyevent KEYCODE_ENTER", check=False)
    time.sleep(1.2)
    start_mono = time.monotonic()
    total_s = args.minutes * 60.0
    interval = args.sample_interval
    cols = ["sample", "elapsed_s", "epoch_ms", "battery_level", "battery_temp_c",
            "charge_counter_uah", "thermal_status", "skin_c", "cpu_max_c", "gpu_max_c",
            "host_pss_kb", "hypr_pss_kb", "kitty_pss_kb", "xwayland_pss_kb",
            "total_session_pss_kb", "total_session_rss_kb",
            "app_pid", "app_alive", "ready_marker", "marker_name", "marker_created",
            "scroll_done", "clear_screen_done", "screen_bright_fraction"]
    rows: list[dict] = []
    failures: list[str] = []
    marker_seq = 0
    sample_idx = 0
    while True:
        if sample_idx > 0:
            target = min(sample_idx * interval, total_s)
            wait = target - (time.monotonic() - start_mono)
            if wait > 0:
                time.sleep(wait)
        elapsed_pre = time.monotonic() - start_mono
        if elapsed_pre > total_s + 0.05:
            break
        marker_seq += 1
        marker_name = f"soak{marker_seq}"
        marker_rel = f"files/images/{IMAGE_ID}/rootfs/tmp/{marker_name}"
        # Touch focus and type a command that creates a marker file; this
        # proves hardware key input -> Kitty shell -> guest /tmp still works.
        adb("shell", "input", "tap", "1280", "500", check=False)
        time.sleep(0.15)
        adb("shell", f"input text 'touch%s/tmp/{marker_name}'", check=False)
        time.sleep(0.15)
        adb("shell", "input keyevent KEYCODE_ENTER", check=False)
        time.sleep(0.6)
        marker_ok = run(["adb", "shell", f"run-as {PKG} test -e {marker_rel}",
                         ], timeout=10, check=False).returncode == 0
        if not marker_ok:
            failures.append(f"sample {sample_idx}: marker {marker_name} missing")
        scroll_done = False
        if sample_idx > 0 and sample_idx % 2 == 0:
            adb("shell", "input", "swipe", "1280", "1050", "1280", "450", "350", check=False)
            time.sleep(0.35)
            scroll_done = True
        clear_done = False
        if sample_idx > 0 and sample_idx % 5 == 0:
            adb("shell", "input", "tap", "50", "1556", check=False)
            time.sleep(0.1)
            adb("shell", "input keyevent KEYCODE_L", check=False)
            adb("shell", "input", "tap", "50", "1556", check=False)
            time.sleep(0.2)
            clear_done = True
        bright = None
        if sample_idx == 0 or sample_idx % 5 == 2:
            shot = raw_dir / f"soak-shot-{sample_idx:03d}.png"
            p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True,
                               timeout=20)
            shot.write_bytes(p.stdout)
            m = run(["magick", str(shot), "-crop", "2500x1300+30+150", "+repage",
                     "-threshold", "20%", "-format", "%[fx:mean]", "info:"], timeout=20)
            try:
                bright = float(m.stdout.strip())
            except ValueError:
                bright = None
            if bright is None or bright < 0.0002:
                failures.append(f"sample {sample_idx}: screen appears blank (bright={bright})")
        procs = collect_processes()
        agg = aggregate_processes(procs)
        power = read_power_thermal()
        elapsed = time.monotonic() - start_mono
        pid = app_pid()
        ready = run(["adb", "shell", f"run-as {PKG} test -s files/run/session-ready"],
                    check=False).returncode == 0
        total_pss = sum(v["pss_kb"] for k, v in agg.items() if k != "host_app")
        total_rss = sum(v["rss_kb"] for k, v in agg.items() if k != "host_app")
        row = {
            "sample": sample_idx,
            "elapsed_s": round(elapsed, 1),
            "epoch_ms": int(time.time() * 1000),
            "battery_level": power["battery_level"],
            "battery_temp_c": power["battery_temp_c"],
            "charge_counter_uah": power["charge_counter_uah"],
            "thermal_status": power["thermal_status"],
            "skin_c": power["skin_c"],
            "cpu_max_c": power["cpu_max_c"],
            "gpu_max_c": power["gpu_max_c"],
            "host_pss_kb": agg.get("host_app", {}).get("pss_kb", 0),
            "hypr_pss_kb": agg.get("Hyprland (Aquamarine in-process)", {}).get("pss_kb", 0),
            "kitty_pss_kb": agg.get("kitty", {}).get("pss_kb", 0),
            "xwayland_pss_kb": agg.get("Xwayland", {}).get("pss_kb", 0),
            "total_session_pss_kb": total_pss,
            "total_session_rss_kb": total_rss,
            "app_pid": pid,
            "app_alive": bool(pid),
            "ready_marker": ready,
            "marker_name": marker_name,
            "marker_created": marker_ok,
            "scroll_done": scroll_done,
            "clear_screen_done": clear_done,
            "screen_bright_fraction": bright,
        }
        rows.append(row)
        if not pid or not ready:
            failures.append(f"sample {sample_idx}: app alive={bool(pid)} ready={ready}")
        print(f"soak: t={elapsed:.0f}s sample={sample_idx} marker={marker_ok} "
              f"battery={power['battery_level']}% temp={power['battery_temp_c']}C "
              f"skin={power['skin_c']}C cpu={power['cpu_max_c']}C pss_total={total_pss}kB "
              f"fails={len(failures)}", flush=True)
        sample_idx += 1
        if elapsed >= total_s - 2.0:
            break
    # Final state: screenshot + crash scan + clean stop.
    shot = raw_dir / "soak-end.png"
    p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=20)
    shot.write_bytes(p.stdout)
    logcat = adb("logcat", "-d", "-v", "epoch")
    crash_lines = [l for l in logcat.splitlines()
                   if ("Fatal signal" in l or "Native crash" in l or
                       ("am_crash" in l and PKG in l))]
    (raw_dir / "soak-crash-lines.txt").write_text("\n".join(crash_lines) + "\n")
    if crash_lines:
        failures.append(f"crash/crash markers in logcat: {len(crash_lines)}")
    pid_after = app_pid()
    stop_session(force=False)
    time.sleep(0.5)
    pid_after_stop = app_pid()
    stop_session(force=True)
    with (out_dir / "soak-samples.tsv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols, delimiter="\t")
        w.writeheader(); w.writerows(rows)
    summary = {
        "duration_s": round(time.monotonic() - start_mono, 1),
        "samples": len(rows),
        "failures": failures,
        "pass": len(failures) == 0,
        "app_alive_all": all(r["app_alive"] and r["ready_marker"] for r in rows),
        "markers_ok": sum(1 for r in rows if r["marker_created"]),
        "markers_total": len(rows),
        "scroll_actions": sum(1 for r in rows if r["scroll_done"]),
        "clear_screen_actions": sum(1 for r in rows if r["clear_screen_done"]),
        "battery_start": rows[0]["battery_level"], "battery_end": rows[-1]["battery_level"],
        "charge_counter_start_uah": rows[0]["charge_counter_uah"],
        "charge_counter_end_uah": rows[-1]["charge_counter_uah"],
        "battery_temp_start_c": rows[0]["battery_temp_c"],
        "battery_temp_end_c": rows[-1]["battery_temp_c"],
        "battery_temp_max_c": max((r["battery_temp_c"] or -99) for r in rows),
        "skin_start_c": rows[0]["skin_c"], "skin_end_c": rows[-1]["skin_c"],
        "skin_max_c": max((r["skin_c"] or -99) for r in rows),
        "cpu_max_max_c": max((r["cpu_max_c"] or -99) for r in rows),
        "gpu_max_max_c": max((r["gpu_max_c"] or -99) for r in rows),
        "thermal_status_max": max((r["thermal_status"] or 0) for r in rows),
        "pss_kb_start": rows[0]["total_session_pss_kb"],
        "pss_kb_end": rows[-1]["total_session_pss_kb"],
        "pss_kb_max": max(r["total_session_pss_kb"] for r in rows),
        "crash_lines": len(crash_lines),
        "pid_after_soak": pid_after, "pid_after_clean_stop": pid_after_stop,
    }
    (out_dir / "soak-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    md = ["# 30-minute active soak", "",
          f"- duration: {summary['duration_s']} s, samples: {summary['samples']}",
          f"- active inputs: {summary['markers_ok']}/{summary['markers_total']} Kitty marker "
          f"commands created guest files; {summary['scroll_actions']} touch scroll actions; "
          f"{summary['clear_screen_actions']} Ctrl+L clear chords via Android extra-keys bar",
          f"- app alive + ready marker all samples: {summary['app_alive_all']}",
          f"- failures: {summary['failures']}",
          f"- battery {summary['battery_start']}% -> {summary['battery_end']}% "
          f"(charge counter {summary['charge_counter_start_uah']} -> "
          f"{summary['charge_counter_end_uah']} uAh)",
          f"- battery temp {summary['battery_temp_start_c']}C -> {summary['battery_temp_end_c']}C "
          f"(max {summary['battery_temp_max_c']}C); skin {summary['skin_start_c']}C -> "
          f"{summary['skin_end_c']}C (max {summary['skin_max_c']}C); CPU max {summary['cpu_max_max_c']}C; "
          f"GPU max {summary['gpu_max_max_c']}C; thermal status max {summary['thermal_status_max']}",
          f"- guest session PSS {summary['pss_kb_start']} kB -> {summary['pss_kb_end']} kB "
          f"(max {summary['pss_kb_max']} kB); native crash lines: {summary['crash_lines']}"]
    (out_dir / "soak-summary.md").write_text("\n".join(md) + "\n")
    print(json.dumps(summary, indent=2), flush=True)


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out", default=str(DEFAULT_OUT))
    sub = p.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("coldstart")
    c.add_argument("--runs", type=int, default=10)
    c.add_argument("--timeout", type=float, default=15.0)
    c.add_argument("--keep-going", action="store_true")
    c.set_defaults(func=cmd_coldstart)
    w = sub.add_parser("warmstart")
    w.add_argument("--runs", type=int, default=10)
    w.add_argument("--timeout", type=float, default=15.0)
    w.add_argument("--keep-going", action="store_true")
    w.set_defaults(func=cmd_warmstart)
    i = sub.add_parser("idle")
    i.add_argument("--minutes", type=float, default=15.0)
    i.add_argument("--sample-interval", type=float, default=30.0)
    i.add_argument("--cpu-window", type=float, default=60.0)
    i.set_defaults(func=cmd_idle)
    l = sub.add_parser("latency")
    l.add_argument("--runs", type=int, default=2)
    l.add_argument("--keys", type=int, default=24)
    l.add_argument("--keep-video", action="store_true")
    l.set_defaults(func=cmd_latency)
    sc = sub.add_parser("scroll")
    sc.add_argument("--runs", type=int, default=2)
    sc.add_argument("--swipes", type=int, default=6)
    sc.set_defaults(func=cmd_scroll)
    sk = sub.add_parser("soak")
    sk.add_argument("--minutes", type=float, default=30.0)
    sk.add_argument("--sample-interval", type=float, default=60.0)
    sk.set_defaults(func=cmd_soak)
    return p


def main() -> None:
    args = build_parser().parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
