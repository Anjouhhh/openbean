#!/usr/bin/env python3
"""Offline verifier for Privacy/ui-shots.sh batch partitioning, CLI handling, confirm readiness,
and launch-screen detection.

Runs without Xcode or simulators (Linux and macOS). Verifies:
- Default `--list` matches `--list --batch all` and has 326 rows across 76 scenes.
- The four CI batches (preview, 402x874-rest, 375x667, 440x956) are each single-size,
  pairwise disjoint, and their union matches `--list` row-for-row (filenames and args).
- `preview` stays within 15..25 shots on 402x874 and puts today-402x874-light-zh.png first
  under both list order and worker sort order.
- Invalid CLI arguments and invalid env vars (including UI_SHOTS_LAUNCH_TIMEOUT_SECONDS)
  fail with exit code 2.
- End-to-end execution of `Privacy/ui-shots.sh` against a mock `xcrun` simulator harness
  emitting real, decodable PNGs:
  - `-aiDemo confirm` passes a unique `-aiDemoReadyToken`, succeeds when the matching
    signal is emitted, and prints a `READY` timing line with elapsed seconds since launch.
  - Missing signal, stale/wrong-token signal, and process crash while waiting all fail
    explicitly without leaving a PNG behind.
  - Concurrent simulator runs isolate containers and per-launch tokens cleanly.
  - Launch screen then content (both normal scenes and `-aiDemo confirm`): retries, waits
    the scene's normal settle time again, saves the final settled content PNG, prints a
    `SLOW` line with measured seconds, and counts slow launches in the final summary.
  - Launch screen forever (light and dark uniform screens): fails with
    `still on the launch screen after Ns`, leaves no PNG behind, terminates the app, and
    exits non-zero.
  - App crash while waiting on the launch screen: fails promptly as a crash without
    waiting the full timeout or leaving a PNG behind.
  - Final capture reverting to launch screen and unexpected PNG layout (interlaced): both
    fail explicitly without leaving a PNG behind.
"""

from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import os
import pathlib
import plistlib
import re
import stat
import struct
import subprocess
import sys
import tempfile
import textwrap
import time
import traceback
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = pathlib.Path(os.environ.get("UI_SHOTS_SCRIPT", str(ROOT / "Privacy" / "ui-shots.sh")))
WORKFLOW = ROOT / ".github" / "workflows" / "openbean-ios.yml"
MANUAL_CLOUD_VIEW = ROOT / "App" / "Mobile" / "ManualCloudView.swift"

# Keep at most ~6 concurrent ui-shots.sh processes: 5 worker threads where at most one
# case (confirm_concurrent_isolation) spawns 2 processes => max 4*1 + 1*2 = 6 processes.
MAX_WORKERS = 5

CI_BATCHES = [
    ("preview", "402x874"),
    ("402x874-rest", "402x874"),
    ("375x667", "375x667"),
    ("440x956", "440x956"),
]


def make_png(width, height, row_bytes_fn, color_type=2, bit_depth=8, interlace=0):
    """Build a valid, decodable PNG using Python stdlib only."""

    def chunk(ctype, payload):
        crc = zlib.crc32(ctype + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + ctype + payload + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, bit_depth, color_type, 0, 0, interlace)
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # PNG filter type 0 (None)
        raw.extend(row_bytes_fn(y))
    idat = zlib.compress(bytes(raw), level=1)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", idat)
        + chunk(b"IEND", b"")
    )


def build_test_pngs():
    """Return real, decodable PNG fixtures (32x64 RGB)."""
    w, h = 32, 64

    # Normal UI content: every row in 12%..96% is distinct (54 distinct rows).
    content = make_png(
        w,
        h,
        lambda y: bytes([(y * 4) % 256, (y * 7 + 30) % 256, (255 - y * 3) % 256]) * w,
    )

    # Distinct valid UI content for verifying post-re-settle re-capture.
    content_settled = make_png(
        w,
        h,
        lambda y: bytes([(y * 3 + 15) % 256, (210 - y * 2) % 256, (y * 5 + 45) % 256]) * w,
    )

    # Light launch screen: status-bar pattern in top ~9%, uniform white below (1 distinct row in 12%..96%).
    def light_launch_row(y):
        if y < 6:
            return (b"\x14\x14\x14\xff\xff\xff" * (w // 2))[: w * 3]
        return b"\xff\xff\xff" * w

    light_launch = make_png(w, h, light_launch_row)

    # Dark uniform screen: solid dark gray across the entire frame (1 distinct row in 12%..96%).
    dark_launch = make_png(w, h, lambda _y: b"\x12\x12\x14" * w)

    # Unexpected PNG layout: interlaced PNG (interlace=1 in IHDR).
    interlaced = make_png(
        w,
        h,
        lambda y: bytes([(y * 4) % 256, (y * 7 + 30) % 256, (255 - y * 3) % 256]) * w,
        interlace=1,
    )

    assert content != content_settled
    return {
        "content.png": content,
        "content_settled.png": content_settled,
        "light_launch.png": light_launch,
        "dark_launch.png": dark_launch,
        "interlaced.png": interlaced,
    }


TEST_PNGS = build_test_pngs()


MOCK_HELPER_PY = textwrap.dedent(
    """\
    #!/usr/bin/env python3
    import json
    import os
    import pathlib
    import shutil
    import subprocess
    import sys
    import time

    action = sys.argv[1]
    state_dir = pathlib.Path(os.environ["MOCK_SIM_STATE_DIR"])
    png_dir = pathlib.Path(os.environ["MOCK_PNG_DIR"])

    if action == "launch_confirm":
        udid = sys.argv[2]
        app_bundle = sys.argv[3]
        launch_args = sys.argv[4:]
        mode = os.environ.get("MOCK_CONFIRM_MODE", "match")

        container = state_dir / "containers" / udid
        tmp_dir = container / "tmp"
        tmp_dir.mkdir(parents=True, exist_ok=True)
        signal_file = tmp_dir / "openbean-ai-demo-confirm-ready.txt"

        token = None
        for i, arg in enumerate(launch_args):
            if arg == "-aiDemoReadyToken" and i + 1 < len(launch_args):
                token = launch_args[i + 1]

        if mode == "crash":
            proc = subprocess.Popen(
                [sys.executable, "-c", "import time, sys; time.sleep(0.05); sys.exit(1)"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        elif mode == "match":
            helper = (
                "import pathlib, sys, time; "
                "time.sleep(0.15); "
                "p = pathlib.Path(sys.argv[1]); "
                "tmp = p.with_suffix('.tmp'); "
                "tmp.write_text('confirm:' + sys.argv[2] + chr(10), encoding='utf-8'); "
                "tmp.replace(p); "
                "time.sleep(30)"
            )
            proc = subprocess.Popen(
                [sys.executable, "-c", helper, str(signal_file), token or ""],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        elif mode == "stale":
            helper = (
                "import pathlib, sys, time; "
                "time.sleep(0.05); "
                "p = pathlib.Path(sys.argv[1]); "
                "p.write_text('confirm:stale-previous-launch-token' + chr(10), encoding='utf-8'); "
                "time.sleep(30)"
            )
            proc = subprocess.Popen(
                [sys.executable, "-c", helper, str(signal_file)],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        else:
            proc = subprocess.Popen(
                [sys.executable, "-c", "import time; time.sleep(30)"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )

        (state_dir / f"pid-{udid}").write_text(str(proc.pid), encoding="utf-8")
        print(f"{app_bundle}: {proc.pid}")
        sys.exit(0)

    if action == "screenshot":
        udid = sys.argv[2]
        out_path = pathlib.Path(sys.argv[3])
        fname = out_path.name

        script_map = json.loads(os.environ.get("MOCK_SHOT_SCRIPT", "{}"))
        seq = script_map.get(fname, ["content.png"])

        count_file = state_dir / f"count-{fname}"
        step = int(count_file.read_text(encoding="utf-8").strip()) + 1 if count_file.exists() else 1
        count_file.write_text(str(step), encoding="utf-8")

        chosen_png = seq[min(step - 1, len(seq) - 1)]
        shutil.copyfile(png_dir / chosen_png, out_path)

        with open(state_dir / "captures.jsonl", "a", encoding="utf-8") as f:
            f.write(json.dumps({
                "file": fname,
                "step": step,
                "png": chosen_png,
                "ts": time.monotonic(),
            }) + "\\n")

        crash_shot = os.environ.get("MOCK_CRASH_AFTER_FIRST_CAPTURE_SHOT", "")
        if crash_shot and fname == crash_shot and step == 1:
            pid_file = state_dir / f"pid-{udid}"
            if pid_file.exists():
                target_pid = pid_file.read_text(encoding="utf-8").strip()
                killer = (
                    "import os, signal, sys, time; "
                    "time.sleep(0.45); "
                    "os.kill(int(sys.argv[1]), signal.SIGKILL)"
                )
                subprocess.Popen(
                    [sys.executable, "-c", killer, target_pid],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
        sys.exit(0)

    sys.exit(f"mock helper: unknown action {action!r}")
    """
)


MOCK_XCRUN_SH = textwrap.dedent(
    r"""
    #!/usr/bin/env bash
    set -euo pipefail

    state_dir="${MOCK_SIM_STATE_DIR}"
    png_dir="${MOCK_PNG_DIR}"
    helper_py="${MOCK_HELPER_PY}"
    udid_402="${MOCK_UDID_402:-11111111-1111-4111-8111-111111111402}"
    udid_375="${MOCK_UDID_375:-11111111-1111-4111-8111-111111111375}"
    udid_440="${MOCK_UDID_440:-11111111-1111-4111-8111-111111111440}"
    runtime_id="com.apple.CoreSimulator.SimRuntime.iOS-26-0"
    dt_402="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
    dt_375="com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation"
    dt_440="com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"

    if [[ $# -lt 2 || "$1" != "simctl" ]]; then
      echo "mock xcrun: unsupported args: $*" >&2
      exit 1
    fi
    shift

    cmd="$1"
    shift

    case "$cmd" in
      list)
        if [[ "${1:-}" != "-j" || $# -ne 2 ]]; then
          echo "mock xcrun: unsupported list args: $*" >&2
          exit 1
        fi
        case "$2" in
          runtimes)
            printf '%s\n' "{\"runtimes\":[{\"identifier\":\"${runtime_id}\",\"name\":\"iOS 26.0\",\"platform\":\"iOS\",\"version\":\"26.0\",\"isAvailable\":true,\"supportedDeviceTypes\":[{\"identifier\":\"${dt_402}\"},{\"identifier\":\"${dt_375}\"},{\"identifier\":\"${dt_440}\"}]}]}"
            ;;
          devicetypes)
            printf '%s\n' "{\"devicetypes\":[{\"name\":\"iPhone 17 Pro\",\"identifier\":\"${dt_402}\"},{\"name\":\"iPhone SE (3rd generation)\",\"identifier\":\"${dt_375}\"},{\"name\":\"iPhone 17 Pro Max\",\"identifier\":\"${dt_440}\"}]}"
            ;;
          devices)
            printf '%s\n' "{\"devices\":{\"${runtime_id}\":[{\"udid\":\"${udid_402}\",\"deviceTypeIdentifier\":\"${dt_402}\",\"isAvailable\":true,\"state\":\"Booted\"},{\"udid\":\"${udid_375}\",\"deviceTypeIdentifier\":\"${dt_375}\",\"isAvailable\":true,\"state\":\"Booted\"},{\"udid\":\"${udid_440}\",\"deviceTypeIdentifier\":\"${dt_440}\",\"isAvailable\":true,\"state\":\"Booted\"}]}}"
            ;;
          *)
            echo "mock xcrun: unsupported list kind: $2" >&2
            exit 1
            ;;
        esac
        exit 0
        ;;
      boot|bootstatus|status_bar|ui|shutdown|delete)
        exit 0
        ;;
      install)
        udid="$1"
        mkdir -p "${state_dir}/containers/${udid}/tmp"
        exit 0
        ;;
      get_app_container)
        udid="$1"
        container="${state_dir}/containers/${udid}"
        mkdir -p "${container}/tmp"
        printf '%s\n' "$container"
        exit 0
        ;;
      terminate)
        udid="$1"
        printf '%s\n' "$udid" >> "${state_dir}/terminates.log"
        pid_file="${state_dir}/pid-${udid}"
        if [[ -f "$pid_file" ]]; then
          pid="$(cat "$pid_file" 2>/dev/null || true)"
          if [[ -n "$pid" ]]; then
            kill -TERM "$pid" 2>/dev/null || true
          fi
          rm -f "$pid_file"
        fi
        exit 0
        ;;
      launch)
        udid="$1"
        bundle="$2"
        shift 2
        (
          IFS=$'\t'
          printf '%s\t%s\t%s\n' "$udid" "$bundle" "$*" >> "${state_dir}/launches.tsv"
        )
        is_confirm=0
        prev=""
        for arg in "$@"; do
          if [[ "$prev" == "-aiDemo" && "$arg" == "confirm" ]]; then
            is_confirm=1
            break
          fi
          prev="$arg"
        done
        if [[ "$is_confirm" -eq 1 ]]; then
          exec python3 "$helper_py" launch_confirm "$udid" "$bundle" "$@"
        fi
        sleep 30 </dev/null >/dev/null 2>&1 &
        pid="$!"
        printf '%s' "$pid" > "${state_dir}/pid-${udid}"
        printf '%s: %s\n' "$bundle" "$pid"
        exit 0
        ;;
      io)
        udid="$1"
        if [[ "${2:-}" != "screenshot" ]]; then
          echo "mock xcrun: unsupported io args: $*" >&2
          exit 1
        fi
        out_path=""
        for arg in "$@"; do
          out_path="$arg"
        done
        fname="$(basename "$out_path")"
        printf '%s\n' "$fname" >> "${state_dir}/captures.log"
        if [[ -n "${MOCK_SHOT_SCRIPT:-}" && "${MOCK_SHOT_SCRIPT}" == *"\"${fname}\""* ]] || \
           [[ -n "${MOCK_CRASH_AFTER_FIRST_CAPTURE_SHOT:-}" && "${MOCK_CRASH_AFTER_FIRST_CAPTURE_SHOT}" == "$fname" ]]; then
          exec python3 "$helper_py" screenshot "$udid" "$out_path"
        fi
        cp "${png_dir}/content.png" "$out_path"
        exit 0
        ;;
      *)
        echo "mock xcrun: unhandled simctl command: $cmd $*" >&2
        exit 1
        ;;
    esac
    """
).lstrip("\n")


def run_ui_shots(*args, env=None):
    return subprocess.run(
        ["bash", str(SCRIPT), *args],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        env=env,
    )


def parse_list_output(stdout):
    lines = stdout.splitlines()
    assert lines, "empty --list output"
    header = lines[0]
    expected_header = "FILE\tDEVICE\tAPPEARANCE\tLANG\tCONTENT_SIZE\tARGS"
    assert header == expected_header, f"unexpected header: {header!r}"

    rows = []
    summary = None
    for line in lines[1:]:
        if not line.strip():
            continue
        if line.startswith("Total planned screenshots"):
            summary = line
            continue
        cols = line.split("\t")
        assert len(cols) == 6, f"expected 6 TSV columns, got {len(cols)}: {line!r}"
        rows.append((line, cols))
    assert summary is not None, "missing summary line in --list output"
    return rows, summary


def scene_of(filename, device, appearance, lang):
    suffix = f"-{device}-{appearance}-{lang}.png"
    assert filename.endswith(suffix), f"{filename!r} does not end with {suffix!r}"
    return filename[: -len(suffix)]


def make_fake_app(base_dir):
    app_dir = base_dir / "OpenBean.app"
    app_dir.mkdir(parents=True, exist_ok=True)
    with open(app_dir / "Info.plist", "wb") as f:
        plistlib.dump(
            {
                "CFBundleIdentifier": "dev.openbean.privacy.ios",
                "CFBundleExecutable": "OpenBean",
            },
            f,
        )
    exe = app_dir / "OpenBean"
    exe.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    exe.chmod(exe.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return app_dir


def make_mock_env_dirs(base_dir):
    bin_dir = base_dir / "bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    helper_py = bin_dir / "mock_helper.py"
    helper_py.write_text(MOCK_HELPER_PY, encoding="utf-8")
    helper_py.chmod(helper_py.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

    xcrun = bin_dir / "xcrun"
    xcrun.write_text(MOCK_XCRUN_SH, encoding="utf-8")
    xcrun.chmod(xcrun.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

    png_dir = base_dir / "pngs"
    png_dir.mkdir(parents=True, exist_ok=True)
    for name, data in TEST_PNGS.items():
        (png_dir / name).write_bytes(data)

    return bin_dir, helper_py, png_dir


def read_launches(state_dir):
    launches = []
    tsv_path = state_dir / "launches.tsv"
    if tsv_path.exists():
        for line in tsv_path.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            cols = line.split("\t")
            launches.append({"udid": cols[0], "bundle": cols[1], "args": cols[2:]})
    return launches


def read_capture_counts(state_dir):
    counts = {}
    log_path = state_dir / "captures.log"
    if log_path.exists():
        for line in log_path.read_text(encoding="utf-8").splitlines():
            name = line.strip()
            if name:
                counts[name] = counts.get(name, 0) + 1
    return counts


def read_scripted_captures(state_dir):
    events = []
    jsonl_path = state_dir / "captures.jsonl"
    if jsonl_path.exists():
        for line in jsonl_path.read_text(encoding="utf-8").splitlines():
            if line.strip():
                events.append(json.loads(line))
    return events


def build_preview_env(
    base_dir,
    mode="match",
    ready_timeout_s="1",
    launch_timeout_s="4",
    settle_s="0",
    ready_settle_s="0",
    udid_suffix="402",
    preseed_stale=False,
    shot_script=None,
    crash_after_first_capture_shot=None,
):
    app_dir = make_fake_app(base_dir / "app")
    bin_dir, helper_py, png_dir = make_mock_env_dirs(base_dir / "mock")
    state_dir = base_dir / "state"
    out_dir = base_dir / "out"
    state_dir.mkdir(parents=True, exist_ok=True)
    out_dir.mkdir(parents=True, exist_ok=True)

    udid = f"11111111-1111-4111-8111-111111111{udid_suffix}"
    if preseed_stale:
        stale_file = state_dir / "containers" / udid / "tmp" / "openbean-ai-demo-confirm-ready.txt"
        stale_file.parent.mkdir(parents=True, exist_ok=True)
        stale_file.write_text("confirm:stale-preexisting-token\n", encoding="utf-8")

    env = os.environ.copy()
    env["PATH"] = f"{bin_dir}:{env.get('PATH', '')}"
    env["MOCK_SIM_STATE_DIR"] = str(state_dir)
    env["MOCK_PNG_DIR"] = str(png_dir)
    env["MOCK_HELPER_PY"] = str(helper_py)
    env["MOCK_CONFIRM_MODE"] = mode
    env["MOCK_UDID_402"] = udid
    env["UI_SHOTS_SETTLE_SECONDS"] = str(settle_s)
    env["UI_SHOTS_READY_SETTLE_SECONDS"] = str(ready_settle_s)
    env["UI_SHOTS_INSTALL_SETTLE_SECONDS"] = "0"
    env["UI_SHOTS_CRASH_SETTLE_SECONDS"] = "0"
    env["UI_SHOTS_READY_TIMEOUT_SECONDS"] = str(ready_timeout_s)
    env["UI_SHOTS_LAUNCH_TIMEOUT_SECONDS"] = str(launch_timeout_s)
    if shot_script is not None:
        env["MOCK_SHOT_SCRIPT"] = json.dumps(shot_script)
    else:
        env.pop("MOCK_SHOT_SCRIPT", None)
    if crash_after_first_capture_shot is not None:
        env["MOCK_CRASH_AFTER_FIRST_CAPTURE_SHOT"] = crash_after_first_capture_shot
    else:
        env.pop("MOCK_CRASH_AFTER_FIRST_CAPTURE_SHOT", None)

    return app_dir, out_dir, state_dir, env


def run_mock_preview(case_name, **kwargs):
    with tempfile.TemporaryDirectory(prefix=f"openbean-uishots-{case_name}-") as td:
        tmp_root = pathlib.Path(td)
        app_dir, out_dir, state_dir, env = build_preview_env(tmp_root, **kwargs)
        t0 = time.monotonic()
        res = run_ui_shots("--batch", "preview", str(app_dir), str(out_dir), env=env)
        elapsed = time.monotonic() - t0
        launches = read_launches(state_dir)
        capture_counts = read_capture_counts(state_dir)
        scripted_captures = read_scripted_captures(state_dir)
        terminates_path = state_dir / "terminates.log"
        terminates = (
            terminates_path.read_text(encoding="utf-8").splitlines()
            if terminates_path.exists()
            else []
        )
        # Snapshot output files before temp dir is deleted
        out_files = {p.name: p.read_bytes() for p in out_dir.iterdir() if p.is_file()}
        sig_exists = {}
        containers_dir = state_dir / "containers"
        if containers_dir.exists():
            for udid_dir in containers_dir.iterdir():
                sig_exists[udid_dir.name] = (
                    udid_dir / "tmp" / "openbean-ai-demo-confirm-ready.txt"
                ).exists()
        return {
            "res": res,
            "out_files": out_files,
            "launches": launches,
            "capture_counts": capture_counts,
            "scripted_captures": scripted_captures,
            "terminates": terminates,
            "sig_exists": sig_exists,
            "elapsed": elapsed,
        }


# ---------------------------------------------------------------------------
# Independent verification cases (executed concurrently)
# ---------------------------------------------------------------------------

def case_plan_and_batches():
    full_res = run_ui_shots("--list")
    assert full_res.returncode == 0, f"--list failed: {full_res.stderr}"
    all_res = run_ui_shots("--list", "--batch", "all")
    assert all_res.returncode == 0, f"--list --batch all failed: {all_res.stderr}"
    assert full_res.stdout == all_res.stdout, "--list and --list --batch all outputs differ"

    full_rows, full_summary = parse_list_output(full_res.stdout)
    full_lines = [line for line, _ in full_rows]
    full_files = [cols[0] for _, cols in full_rows]
    full_scenes = {scene_of(c[0], c[1], c[2], c[3]) for _, c in full_rows}

    assert len(full_files) == len(set(full_files)), "duplicate filenames in full plan"
    assert len(full_rows) == 326, f"expected 326 total screenshots, got {len(full_rows)}"
    assert len(full_scenes) == 76, f"expected 76 total scenes, got {len(full_scenes)}"
    assert full_summary.startswith("Total planned screenshots: 326 across 76 scenes"), full_summary

    confirm_rows = [cols for _, cols in full_rows if " -aiDemo confirm" in cols[5]]
    assert len(confirm_rows) == 9, f"expected 9 -aiDemo confirm screenshots, got {len(confirm_rows)}"
    assert all("-aiDemoReadyToken" not in cols[5] for _, cols in full_rows), (
        "--list output must remain free of per-launch readiness tokens"
    )

    union_lines = []
    union_files = set()
    union_scenes = set()
    batch_counts = {}

    for batch, expected_dev in CI_BATCHES:
        res_a = run_ui_shots("--list", "--batch", batch)
        assert res_a.returncode == 0, f"--list --batch {batch} failed: {res_a.stderr}"
        res_b = run_ui_shots(f"--batch={batch}", "--list")
        assert res_b.returncode == 0, f"--batch={batch} --list failed: {res_b.stderr}"
        assert res_a.stdout == res_b.stdout, f"flag form mismatch for batch {batch}"

        rows, _ = parse_list_output(res_a.stdout)
        assert rows, f"batch {batch} is empty"
        batch_counts[batch] = len(rows)

        devices = {cols[1] for _, cols in rows}
        assert devices == {expected_dev}, f"batch {batch} devices={devices}, expected {{{expected_dev}}}"

        for line, cols in rows:
            fname = cols[0]
            assert fname not in union_files, f"overlap across batches on {fname}"
            union_files.add(fname)
            union_lines.append(line)
            union_scenes.add(scene_of(cols[0], cols[1], cols[2], cols[3]))

        if batch == "preview":
            assert 15 <= len(rows) <= 25, f"preview count {len(rows)} not in 15..25"
            assert rows[0][1][0] == "today-402x874-light-zh.png", (
                f"preview list must start with today-402x874-light-zh.png, got {rows[0][1][0]}"
            )
            worker_sorted = sorted(
                [cols for _, cols in rows],
                key=lambda c: (0 if c[4] == "large" else 1, 0 if c[2] == "light" else 1, 0 if c[3] == "zh" else 1),
            )
            assert worker_sorted[0][0] == "today-402x874-light-zh.png", (
                f"preview worker order must start with today-402x874-light-zh.png, got {worker_sorted[0][0]}"
            )

    assert len(union_lines) == len(full_lines), (
        f"union count {len(union_lines)} != full count {len(full_lines)}"
    )
    assert set(union_lines) == set(full_lines), "union of 4 batches does not match full --list row-for-row"
    assert union_scenes == full_scenes, f"scene coverage mismatch: {full_scenes ^ union_scenes}"

    counts_str = ", ".join(f"{b}={batch_counts[b]}" for b, _ in CI_BATCHES)
    return f"Plan verified: {len(full_rows)} shots across {len(full_scenes)} scenes ({counts_str}); 9 -aiDemo confirm shots"


def case_invalid_cli_and_env():
    invalid_cases = [
        ["--batch"],
        ["--batch="],
        ["--batch", "unknown", "--list"],
        ["--batch=unknown", "--list"],
        ["--batch", "--list"],
        ["--batch", "preview", "--batch", "375x667", "--list"],
        ["--unknown-option"],
        ["--list", "unexpected-arg"],
        [],
        ["--batch", "preview", "/tmp/only-one-arg"],
    ]
    for argv in invalid_cases:
        res = run_ui_shots(*argv)
        assert res.returncode == 2, (
            f"expected exit 2 for invalid args {argv!r}, got {res.returncode} "
            f"(stdout={res.stdout!r}, stderr={res.stderr!r})"
        )

    invalid_env_cases = [
        {"UI_SHOTS_SETTLE_SECONDS": "abc"},
        {"UI_SHOTS_READY_TIMEOUT_SECONDS": "0"},
        {"UI_SHOTS_READY_TIMEOUT_SECONDS": "bad"},
        {"UI_SHOTS_READY_SETTLE_SECONDS": "-1"},
        {"UI_SHOTS_LAUNCH_TIMEOUT_SECONDS": ""},
        {"UI_SHOTS_LAUNCH_TIMEOUT_SECONDS": "0"},
        {"UI_SHOTS_LAUNCH_TIMEOUT_SECONDS": "00"},
        {"UI_SHOTS_LAUNCH_TIMEOUT_SECONDS": "-1"},
        {"UI_SHOTS_LAUNCH_TIMEOUT_SECONDS": "abc"},
        {"UI_SHOTS_LAUNCH_TIMEOUT_SECONDS": "2.5"},
    ]
    for overrides in invalid_env_cases:
        env = os.environ.copy()
        env.update(overrides)
        res = run_ui_shots("--list", env=env)
        assert res.returncode == 2, (
            f"expected exit 2 for invalid env {overrides!r}, got {res.returncode} (stderr={res.stderr!r})"
        )

    # Also verify --help documents UI_SHOTS_LAUNCH_TIMEOUT_SECONDS.
    help_res = run_ui_shots("--help")
    assert help_res.returncode == 0, f"--help failed: {help_res.stderr}"
    assert "UI_SHOTS_LAUNCH_TIMEOUT_SECONDS" in help_res.stdout, (
        "usage (--help) must document UI_SHOTS_LAUNCH_TIMEOUT_SECONDS"
    )

    return f"All {len(invalid_cases)} invalid CLI argument cases and {len(invalid_env_cases)} invalid env cases exited with code 2"


def case_workflow_and_source_boundaries():
    wf_text = WORKFLOW.read_text(encoding="utf-8")
    batch_order = [
        m.group(1)
        for m in re.finditer(r"bash Privacy/ui-shots\.sh --batch ([A-Za-z0-9_-]+)", wf_text)
    ]
    expected_order = [b for b, _ in CI_BATCHES]
    assert batch_order == expected_order, f"workflow batch order {batch_order} != {expected_order}"

    check_pos = wf_text.index("Privacy/check-strings.py")
    first_shot_pos = wf_text.index("bash Privacy/ui-shots.sh --batch preview")
    assert check_pos < first_shot_pos, "check-strings.py must run before the first screenshot batch"

    for m in re.finditer(r"uses:\s*([^\s#]+)", wf_text):
        action = m.group(1)
        assert re.search(r"@[0-9a-f]{40}$", action), f"unpinned action in workflow: {action}"

    src = MANUAL_CLOUD_VIEW.read_text(encoding="utf-8")
    assert "#if targetEnvironment(simulator)" in src, "readiness signal must be simulator-only"
    assert "private enum DemoConfirmReadinessSignal" in src
    assert "Flavor.launchedWithDemoArg" in src
    assert "guard initialDemoConfirmSnapshot?.id == demoSnapshot.id else { return }" in src
    assert "guard !confirmed else { return }" in src
    # The confirmation page must draw all outbound text up front: lazy containers left it blank while scrolling.
    sheet_start = src.index("private struct ManualCloudConfirmSheet: View {")
    sheet = src[sheet_start:src.index("\n}\n", sheet_start)]
    lazy = re.findall(r"\b(?:LazyVStack|LazyHStack|List)\b", sheet)
    assert not lazy, f"ManualCloudConfirmSheet must not use lazy containers, found {lazy}"
    return "Workflow batch order, zh-Hans check ordering, pinned action SHAs, and simulator boundaries verified"


def case_confirm_match():
    confirm_png = "recording-ai-confirm-402x874-light-zh.png"
    run = run_mock_preview("confirm-ok", mode="match", ready_timeout_s="3", preseed_stale=True)
    res = run["res"]
    assert res.returncode == 0, f"expected success for matching signal, got {res.returncode}\nstdout={res.stdout}\nstderr={res.stderr}"
    assert confirm_png in run["out_files"], f"expected {confirm_png} to be produced"
    assert run["out_files"][confirm_png] == TEST_PNGS["content.png"]
    assert "0 slow launches" in res.stdout, f"expected '0 slow launches' in summary, got:\n{res.stdout}"

    ready_re = re.compile(
        rf"^\[402x874\] READY {re.escape(confirm_png)}: confirm page settled (\d+)s after launch$",
        re.MULTILINE,
    )
    ready_matches = ready_re.findall(res.stdout)
    assert len(ready_matches) == 1, (
        f"expected exactly 1 READY timing line for {confirm_png}, got {ready_matches!r}\nstdout={res.stdout}"
    )
    assert len(re.findall(r"^\[[^\]]+\] READY ", res.stdout, re.MULTILINE)) == 1, (
        f"expected READY timing line only for -aiDemo confirm shots, got:\n{res.stdout}"
    )

    token_launches = [item for item in run["launches"] if "-aiDemoReadyToken" in item["args"]]
    assert len(token_launches) == 1, f"expected exactly 1 confirm launch with -aiDemoReadyToken in preview, got {len(token_launches)}"
    tok_args = token_launches[0]["args"]
    assert "-aiDemo" in tok_args and tok_args[tok_args.index("-aiDemo") + 1] == "confirm"
    tok_val = tok_args[tok_args.index("-aiDemoReadyToken") + 1]
    assert re.fullmatch(r"[0-9a-f]{32}", tok_val), f"unexpected readiness token format: {tok_val!r}"
    udid = token_launches[0]["udid"]
    assert not run["sig_exists"].get(udid, False), "readiness signal file should be removed after capture"
    # Normal shots must only capture once.
    assert all(c == 1 for c in run["capture_counts"].values()), (
        f"normal preview run should capture each shot once, got {run['capture_counts']}"
    )
    return "confirm_match passed (unique token, stale preseed ignored, single capture per shot)"


def case_confirm_missing():
    confirm_png = "recording-ai-confirm-402x874-light-zh.png"
    run = run_mock_preview("confirm-missing", mode="missing", ready_timeout_s="1")
    res = run["res"]
    assert res.returncode != 0, "missing readiness signal must fail ui-shots.sh"
    assert confirm_png not in run["out_files"], "missing readiness signal must not produce a PNG"
    assert confirm_png in res.stderr and "no signal emitted" in res.stderr, (
        f"expected clear missing-signal diagnostic in stderr, got:\n{res.stderr}"
    )
    assert "] READY " not in res.stdout, f"unexpected READY line when signal was missing:\n{res.stdout}"
    return "confirm_missing passed"


def case_confirm_stale():
    confirm_png = "recording-ai-confirm-402x874-light-zh.png"
    run = run_mock_preview("confirm-stale", mode="stale", ready_timeout_s="1", preseed_stale=True)
    res = run["res"]
    assert res.returncode != 0, "stale readiness signal must fail ui-shots.sh"
    assert confirm_png not in run["out_files"], "stale readiness signal must not produce a PNG"
    assert confirm_png in res.stderr and "stale signal" in res.stderr, (
        f"expected clear stale-signal diagnostic in stderr, got:\n{res.stderr}"
    )
    assert "] READY " not in res.stdout, f"unexpected READY line when signal was stale:\n{res.stdout}"
    return "confirm_stale passed"


def case_confirm_crash():
    confirm_png = "recording-ai-confirm-402x874-light-zh.png"
    run = run_mock_preview("confirm-crash", mode="crash", ready_timeout_s="15")
    res = run["res"]
    assert res.returncode != 0, "app crash during readiness wait must fail ui-shots.sh"
    assert confirm_png not in run["out_files"], "crash during readiness wait must not produce a PNG"
    assert confirm_png in res.stderr and "crashed while waiting for confirm readiness" in res.stderr, (
        f"expected crash diagnostic in stderr, got:\n{res.stderr}"
    )
    assert "] READY " not in res.stdout, f"unexpected READY line when app crashed before ready:\n{res.stdout}"
    assert run["elapsed"] < 12.0, (
        f"crash detection appeared to wait for full 15s timeout ({run['elapsed']:.2f}s)"
    )
    return f"confirm_crash passed ({run['elapsed']:.2f}s < 15s timeout)"


def case_confirm_concurrent_isolation():
    confirm_png = "recording-ai-confirm-402x874-light-zh.png"
    with tempfile.TemporaryDirectory(prefix="openbean-uishots-conc-") as td:
        tmp_root = pathlib.Path(td)
        app_a, out_a, state_a, env_a = build_preview_env(
            tmp_root / "a", mode="match", ready_timeout_s="1", udid_suffix="001"
        )
        app_b, out_b, state_b, env_b = build_preview_env(
            tmp_root / "b", mode="stale", ready_timeout_s="1", udid_suffix="002"
        )
        p_a = subprocess.Popen(
            ["bash", str(SCRIPT), "--batch", "preview", str(app_a), str(out_a)],
            cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env_a,
        )
        p_b = subprocess.Popen(
            ["bash", str(SCRIPT), "--batch", "preview", str(app_b), str(out_b)],
            cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env_b,
        )
        out_a_s, err_a_s = p_a.communicate(timeout=30)
        out_b_s, err_b_s = p_b.communicate(timeout=30)
        assert p_a.returncode == 0, f"concurrent valid worker failed: {err_a_s}"
        assert (out_a / confirm_png).is_file()
        assert (out_a / confirm_png).read_bytes() == TEST_PNGS["content.png"]
        assert p_b.returncode != 0, f"concurrent stale worker unexpectedly passed: {out_b_s}"
        assert not (out_b / confirm_png).exists()

        launches_a = read_launches(state_a)
        launches_b = read_launches(state_b)
        tok_a = [x["args"][x["args"].index("-aiDemoReadyToken") + 1] for x in launches_a if "-aiDemoReadyToken" in x["args"]]
        tok_b = [x["args"][x["args"].index("-aiDemoReadyToken") + 1] for x in launches_b if "-aiDemoReadyToken" in x["args"]]
        assert len(tok_a) == 1 and len(tok_b) == 1 and tok_a[0] != tok_b[0], (
            f"concurrent confirm tokens must be unique: {tok_a} vs {tok_b}"
        )
    return "confirm_concurrent_isolation passed"


def case_launch_screen_then_content():
    target = "memories-402x874-light-zh.png"
    run = run_mock_preview(
        "launch-then-content",
        mode="match",
        ready_timeout_s="3",
        launch_timeout_s="4",
        shot_script={
            target: ["light_launch.png", "content.png", "content_settled.png"],
        },
    )
    res = run["res"]
    assert res.returncode == 0, (
        f"launch-screen-then-content should succeed, got {res.returncode}\nstdout={res.stdout}\nstderr={res.stderr}"
    )
    assert target in run["out_files"], f"expected {target} to be saved"
    assert run["out_files"][target] == TEST_PNGS["content_settled.png"], (
        "saved PNG must be the final post-re-settle content image, not the launch screen or initial content capture"
    )
    slow_re = re.compile(
        rf"\[402x874\] SLOW {re.escape(target)}: launch screen still showing at \d+s, content after \d+s"
    )
    assert slow_re.search(res.stdout), f"expected SLOW line in stdout, got:\n{res.stdout}"
    assert "23/23 succeeded, 0 failed, 1 slow launch" in res.stdout, (
        f"expected summary line with 1 slow launch, got:\n{res.stdout}"
    )
    assert run["capture_counts"].get(target) == 3, (
        f"expected 3 captures for slow shot (initial launch + retry content + final re-settled), got {run['capture_counts'].get(target)}"
    )
    for fname, count in run["capture_counts"].items():
        if fname != target:
            assert count == 1, f"normal shot {fname} should only be captured once, got {count}"
    return "launch_screen_then_content passed (SLOW line, summary count, final re-settled PNG saved)"


def case_confirm_launch_screen_then_content():
    target = "recording-ai-confirm-402x874-light-zh.png"
    run = run_mock_preview(
        "confirm-launch-then-content",
        mode="match",
        ready_timeout_s="3",
        ready_settle_s="1",
        launch_timeout_s="4",
        shot_script={
            target: ["light_launch.png", "content.png", "content_settled.png"],
        },
    )
    res = run["res"]
    assert res.returncode == 0, (
        f"confirm launch-screen-then-content should succeed, got {res.returncode}\nstdout={res.stdout}\nstderr={res.stderr}"
    )
    assert target in run["out_files"], f"expected {target} to be saved"
    assert run["out_files"][target] == TEST_PNGS["content_settled.png"], (
        "saved confirm PNG must be the post-re-settle content image"
    )
    ready_re = re.compile(
        rf"^\[402x874\] READY {re.escape(target)}: confirm page settled \d+s after launch$",
        re.MULTILINE,
    )
    assert ready_re.search(res.stdout), f"expected READY line for confirm scene, got:\n{res.stdout}"
    slow_re = re.compile(
        rf"\[402x874\] SLOW {re.escape(target)}: launch screen still showing at \d+s, content after \d+s"
    )
    assert slow_re.search(res.stdout), f"expected SLOW line for confirm scene, got:\n{res.stdout}"
    assert "23/23 succeeded, 0 failed, 1 slow launch" in res.stdout, (
        f"expected summary with 1 slow launch, got:\n{res.stdout}"
    )
    confirm_events = [e for e in run["scripted_captures"] if e["file"] == target]
    assert len(confirm_events) == 3, f"expected 3 scripted captures for confirm, got {confirm_events}"
    resettle_gap = confirm_events[2]["ts"] - confirm_events[1]["ts"]
    assert resettle_gap >= 0.9, (
        f"expected post-content re-settle wait of ~1s before final capture, got {resettle_gap:.2f}s"
    )
    return f"confirm_launch_screen_then_content passed (re-settle gap={resettle_gap:.2f}s)"


def case_launch_screen_forever():
    target = "memories-402x874-light-zh.png"
    run = run_mock_preview(
        "launch-forever",
        mode="match",
        ready_timeout_s="3",
        launch_timeout_s="2",
        shot_script={target: ["light_launch.png"]},
    )
    res = run["res"]
    assert res.returncode != 0, "launch screen forever must exit non-zero"
    assert target not in run["out_files"], "launch screen forever must not leave a PNG behind"
    assert re.search(rf"{re.escape(target)}.*still on the launch screen after \d+s", res.stderr), (
        f"expected 'still on the launch screen after Ns' diagnostic for {target}, got:\n{res.stderr}"
    )
    assert len(run["terminates"]) >= len(run["launches"]) * 2, (
        f"expected app termination on failure (launches={len(run['launches'])}, terminates={len(run['terminates'])})"
    )
    return "launch_screen_forever passed"


def case_launch_screen_dark_uniform():
    target = "memories-402x874-dark-zh.png"
    run = run_mock_preview(
        "launch-dark",
        mode="match",
        ready_timeout_s="3",
        launch_timeout_s="2",
        shot_script={target: ["dark_launch.png"]},
    )
    res = run["res"]
    assert res.returncode != 0, "dark uniform launch screen must exit non-zero"
    assert target not in run["out_files"], "dark uniform launch screen must not leave a PNG behind"
    assert re.search(rf"{re.escape(target)}.*still on the launch screen after \d+s", res.stderr), (
        f"expected launch screen failure for dark uniform screen {target}, got:\n{res.stderr}"
    )
    return "launch_screen_dark_uniform passed"


def case_launch_screen_crash():
    target = "memories-402x874-light-zh.png"
    run = run_mock_preview(
        "launch-crash",
        mode="match",
        ready_timeout_s="3",
        launch_timeout_s="15",
        shot_script={target: ["light_launch.png"]},
        crash_after_first_capture_shot=target,
    )
    res = run["res"]
    assert res.returncode != 0, "app crash while waiting on launch screen must exit non-zero"
    assert target not in run["out_files"], "app crash while waiting on launch screen must leave no PNG behind"
    assert target in res.stderr and "crashed while waiting for launch screen to clear" in res.stderr, (
        f"expected crash-during-launch-wait diagnostic in stderr, got:\n{res.stderr}"
    )
    assert run["elapsed"] < 12.0, (
        f"launch-screen crash detection appeared to wait for full 15s timeout ({run['elapsed']:.2f}s)"
    )
    return f"launch_screen_crash passed ({run['elapsed']:.2f}s < 15s timeout)"


def case_launch_screen_final_capture_revert():
    target = "memories-402x874-light-zh.png"
    run = run_mock_preview(
        "launch-final-revert",
        mode="match",
        ready_timeout_s="3",
        launch_timeout_s="4",
        shot_script={target: ["light_launch.png", "content.png", "light_launch.png"]},
    )
    res = run["res"]
    assert res.returncode != 0, "final capture reverting to launch screen must fail"
    assert target not in run["out_files"], "reverted final capture must not leave a PNG behind"
    assert re.search(rf"{re.escape(target)}.*still on the launch screen after \d+s", res.stderr), (
        f"expected launch screen failure on reverted final capture, got:\n{res.stderr}"
    )
    return "launch_screen_final_capture_revert passed"


def case_unexpected_png_layout():
    target = "memories-402x874-light-zh.png"
    run = run_mock_preview(
        "unexpected-png",
        mode="match",
        ready_timeout_s="3",
        launch_timeout_s="2",
        shot_script={target: ["interlaced.png"]},
    )
    res = run["res"]
    assert res.returncode != 0, "unexpected PNG layout (interlaced) must fail"
    assert target not in run["out_files"], "unexpected PNG layout must not leave a PNG behind"
    assert target in res.stderr and "unexpected PNG layout" in res.stderr and "interlaced" in res.stderr, (
        f"expected clear unexpected PNG layout diagnostic in stderr, got:\n{res.stderr}"
    )
    return "unexpected_png_layout passed"


def main():
    t_start = time.monotonic()

    # Order longest cases first to minimize tail latency across MAX_WORKERS threads.
    cases = [
        ("confirm_launch_screen_then_content", case_confirm_launch_screen_then_content),
        ("launch_screen_then_content", case_launch_screen_then_content),
        ("launch_screen_forever", case_launch_screen_forever),
        ("launch_screen_dark_uniform", case_launch_screen_dark_uniform),
        ("launch_screen_final_capture_revert", case_launch_screen_final_capture_revert),
        ("launch_screen_crash", case_launch_screen_crash),
        ("confirm_concurrent_isolation", case_confirm_concurrent_isolation),
        ("confirm_missing", case_confirm_missing),
        ("confirm_stale", case_confirm_stale),
        ("confirm_match", case_confirm_match),
        ("confirm_crash", case_confirm_crash),
        ("unexpected_png_layout", case_unexpected_png_layout),
        ("invalid_cli_and_env", case_invalid_cli_and_env),
        ("plan_and_batches", case_plan_and_batches),
        ("workflow_and_source_boundaries", case_workflow_and_source_boundaries),
    ]

    results = {}
    failures = []

    with ThreadPoolExecutor(max_workers=MAX_WORKERS) as executor:
        future_to_name = {executor.submit(fn): name for name, fn in cases}
        for future in as_completed(future_to_name):
            name = future_to_name[future]
            try:
                results[name] = future.result()
            except Exception as exc:
                failures.append((name, exc, traceback.format_exc()))

    elapsed = time.monotonic() - t_start

    for name, _ in cases:
        if name in results:
            print(f"[ok] {name}: {results[name]}")

    if failures:
        print("", file=sys.stderr)
        print(f"FAILED {len(failures)}/{len(cases)} verification case(s) in {elapsed:.2f}s:", file=sys.stderr)
        for name, exc, tb in failures:
            print(f"\n--- FAIL: {name} ---", file=sys.stderr)
            print(tb.rstrip(), file=sys.stderr)
        sys.exit(1)

    print(f"[ok] All {len(cases)} verification cases passed in {elapsed:.2f}s (max_workers={MAX_WORKERS})")


if __name__ == "__main__":
    main()
