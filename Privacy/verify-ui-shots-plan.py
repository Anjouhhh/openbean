#!/usr/bin/env python3
"""Offline verifier for Privacy/ui-shots.sh batch partitioning, CLI handling, and confirm readiness.

Runs without Xcode or simulators (Linux and macOS). Verifies:
- Default `--list` matches `--list --batch all` and has 325 rows across 76 scenes.
- The four CI batches (preview, 402x874-rest, 375x667, 440x956) are each single-size,
  pairwise disjoint, and their union matches `--list` row-for-row (filenames and args).
- `preview` stays within 15..25 shots on 402x874 and puts today-402x874-light-zh.png first
  under both list order and worker sort order.
- Invalid CLI arguments and invalid readiness env vars fail with exit code 2.
- End-to-end execution of `Privacy/ui-shots.sh` against a mock `xcrun` simulator harness:
  - `-aiDemo confirm` passes a unique `-aiDemoReadyToken` and succeeds when the matching
    signal is emitted.
  - Missing signal, stale/wrong-token signal, and process crash while waiting all fail
    explicitly without leaving a PNG behind.
  - Concurrent simulator runs isolate containers and per-launch tokens cleanly.
"""

import json
import os
import pathlib
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import textwrap
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "Privacy" / "ui-shots.sh"
WORKFLOW = ROOT / ".github" / "workflows" / "openbean-ios.yml"
MANUAL_CLOUD_VIEW = ROOT / "App" / "Mobile" / "ManualCloudView.swift"

CI_BATCHES = [
    ("preview", "402x874"),
    ("402x874-rest", "402x874"),
    ("375x667", "375x667"),
    ("440x956", "440x956"),
]

# Minimal valid 1x1 PNG (> 64 bytes) for mock `simctl io screenshot`.
DUMMY_PNG = (
    b"\x89PNG\r\n\x1a\n"
    b"\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
    b"\x00\x00\x00\x0cIDATx\x9cc```\x00\x00\x00\x04\x00\x01\xf6\x178U"
    b"\x00\x00\x00\x00IEND\xaeB`\x82"
    + b"\x00" * 16
)

MOCK_XCRUN_PY = textwrap.dedent(
    """\
    #!/usr/bin/env python3
    import json
    import os
    import pathlib
    import signal
    import subprocess
    import sys

    state_dir = pathlib.Path(os.environ["MOCK_SIM_STATE_DIR"])
    mode = os.environ.get("MOCK_CONFIRM_MODE", "match")
    bundle_id = "dev.openbean.privacy.ios"
    udid_map = {
        "402x874": os.environ.get("MOCK_UDID_402", "11111111-1111-4111-8111-111111111402"),
        "375x667": os.environ.get("MOCK_UDID_375", "11111111-1111-4111-8111-111111111375"),
        "440x956": os.environ.get("MOCK_UDID_440", "11111111-1111-4111-8111-111111111440"),
    }
    runtime_id = "com.apple.CoreSimulator.SimRuntime.iOS-26-0"
    dt_402 = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
    dt_375 = "com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation"
    dt_440 = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"

    args = sys.argv[1:]
    if not args or args[0] != "simctl":
        sys.exit(f"mock xcrun: unsupported args: {args!r}")
    sub = args[1:]

    if sub[:2] == ["list", "-j"] and len(sub) == 3:
        kind = sub[2]
        if kind == "runtimes":
            print(json.dumps({
                "runtimes": [{
                    "identifier": runtime_id,
                    "name": "iOS 26.0",
                    "platform": "iOS",
                    "version": "26.0",
                    "isAvailable": True,
                    "supportedDeviceTypes": [
                        {"identifier": dt_402},
                        {"identifier": dt_375},
                        {"identifier": dt_440},
                    ],
                }]
            }))
        elif kind == "devicetypes":
            print(json.dumps({
                "devicetypes": [
                    {"name": "iPhone 17 Pro", "identifier": dt_402},
                    {"name": "iPhone SE (3rd generation)", "identifier": dt_375},
                    {"name": "iPhone 17 Pro Max", "identifier": dt_440},
                ]
            }))
        elif kind == "devices":
            print(json.dumps({
                "devices": {
                    runtime_id: [
                        {"udid": udid_map["402x874"], "deviceTypeIdentifier": dt_402, "isAvailable": True, "state": "Booted"},
                        {"udid": udid_map["375x667"], "deviceTypeIdentifier": dt_375, "isAvailable": True, "state": "Booted"},
                        {"udid": udid_map["440x956"], "deviceTypeIdentifier": dt_440, "isAvailable": True, "state": "Booted"},
                    ]
                }
            }))
        sys.exit(0)

    cmd = sub[0]
    if cmd in ("boot", "bootstatus", "status_bar", "ui", "shutdown", "delete"):
        sys.exit(0)

    if cmd == "install":
        udid = sub[1]
        container = state_dir / "containers" / udid
        (container / "tmp").mkdir(parents=True, exist_ok=True)
        sys.exit(0)

    if cmd == "get_app_container":
        udid = sub[1]
        container = state_dir / "containers" / udid
        (container / "tmp").mkdir(parents=True, exist_ok=True)
        print(str(container))
        sys.exit(0)

    if cmd == "terminate":
        udid = sub[1]
        pid_file = state_dir / f"pid-{udid}"
        if pid_file.exists():
            try:
                pid = int(pid_file.read_text(encoding="utf-8").strip())
                os.kill(pid, signal.SIGTERM)
            except Exception:
                pass
            pid_file.unlink(missing_ok=True)
        sys.exit(0)

    if cmd == "launch":
        udid = sub[1]
        app_bundle = sub[2]
        launch_args = sub[3:]
        log_file = state_dir / "launches.jsonl"
        with open(log_file, "a", encoding="utf-8") as f:
            f.write(json.dumps({"udid": udid, "bundle": app_bundle, "args": launch_args}) + chr(10))

        container = state_dir / "containers" / udid
        tmp_dir = container / "tmp"
        tmp_dir.mkdir(parents=True, exist_ok=True)
        signal_file = tmp_dir / "openbean-ai-demo-confirm-ready.txt"

        is_confirm = False
        token = None
        for i, arg in enumerate(launch_args):
            if arg == "-aiDemo" and i + 1 < len(launch_args) and launch_args[i + 1] == "confirm":
                is_confirm = True
            if arg == "-aiDemoReadyToken" and i + 1 < len(launch_args):
                token = launch_args[i + 1]

        if is_confirm and mode == "crash":
            proc = subprocess.Popen(
                [sys.executable, "-c", "import time, sys; time.sleep(0.05); sys.exit(1)"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        elif is_confirm and mode == "match":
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
        elif is_confirm and mode == "stale":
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
            # Non-confirm scenes, or confirm with mode == "missing" (stay alive, write nothing).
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

    if cmd == "io" and len(sub) >= 4 and sub[2] == "screenshot":
        out_path = pathlib.Path(sub[-1])
        out_path.write_bytes(bytes.fromhex(os.environ["MOCK_DUMMY_PNG_HEX"]))
        sys.exit(0)

    sys.exit(f"mock xcrun: unhandled simctl command: {sub!r}")
    """
)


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


def make_mock_xcrun_bin(base_dir):
    bin_dir = base_dir / "bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    xcrun = bin_dir / "xcrun"
    xcrun.write_text(MOCK_XCRUN_PY, encoding="utf-8")
    xcrun.chmod(xcrun.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return bin_dir


def run_mock_preview(tmp_root, name, mode, timeout_s="1", udid_suffix="402", preseed_stale=False):
    app_dir = make_fake_app(tmp_root / f"app-{name}")
    bin_dir = make_mock_xcrun_bin(tmp_root / f"bin-{name}")
    state_dir = tmp_root / f"state-{name}"
    out_dir = tmp_root / f"out-{name}"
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
    env["MOCK_CONFIRM_MODE"] = mode
    env["MOCK_DUMMY_PNG_HEX"] = DUMMY_PNG.hex()
    env["MOCK_UDID_402"] = udid
    env["UI_SHOTS_SETTLE_SECONDS"] = "0"
    env["UI_SHOTS_READY_SETTLE_SECONDS"] = "0"
    env["UI_SHOTS_INSTALL_SETTLE_SECONDS"] = "0"
    env["UI_SHOTS_CRASH_SETTLE_SECONDS"] = "0"
    env["UI_SHOTS_READY_TIMEOUT_SECONDS"] = str(timeout_s)

    t0 = time.monotonic()
    res = run_ui_shots("--batch", "preview", str(app_dir), str(out_dir), env=env)
    elapsed = time.monotonic() - t0

    launches = []
    launch_log = state_dir / "launches.jsonl"
    if launch_log.exists():
        for line in launch_log.read_text(encoding="utf-8").splitlines():
            if line.strip():
                launches.append(json.loads(line))
    return res, out_dir, state_dir, launches, elapsed


def verify_confirm_readiness_harness():
    confirm_png = "recording-ai-confirm-402x874-light-zh.png"

    with tempfile.TemporaryDirectory(prefix="openbean-uishots-test-") as td:
        tmp_root = pathlib.Path(td)

        # 1. Success: matching per-launch token passes even if a pre-existing stale file was present;
        # only -aiDemo confirm receives -aiDemoReadyToken.
        res, out_dir, state_dir, launches, ok_elapsed = run_mock_preview(
            tmp_root, "ok", mode="match", timeout_s="3", preseed_stale=True
        )
        assert res.returncode == 0, f"expected success for matching signal, got {res.returncode}\nstdout={res.stdout}\nstderr={res.stderr}"
        assert (out_dir / confirm_png).is_file(), f"expected {confirm_png} to be produced"
        assert (out_dir / confirm_png).read_bytes() == DUMMY_PNG

        token_launches = [item for item in launches if "-aiDemoReadyToken" in item["args"]]
        assert len(token_launches) == 1, f"expected exactly 1 confirm launch with -aiDemoReadyToken in preview, got {len(token_launches)}"
        tok_args = token_launches[0]["args"]
        assert "-aiDemo" in tok_args and tok_args[tok_args.index("-aiDemo") + 1] == "confirm"
        tok_val = tok_args[tok_args.index("-aiDemoReadyToken") + 1]
        assert re.fullmatch(r"[0-9a-f]{32}", tok_val), f"unexpected readiness token format: {tok_val!r}"
        # Readiness file must be cleaned up after successful capture.
        udid = token_launches[0]["udid"]
        sig_file = state_dir / "containers" / udid / "tmp" / "openbean-ai-demo-confirm-ready.txt"
        assert not sig_file.exists(), "readiness signal file should be removed after capture"

        # 2. Missing signal: app stays alive without emitting signal -> MUST fail and leave no PNG.
        res, out_dir, _, _, _ = run_mock_preview(tmp_root, "missing", mode="missing", timeout_s="1")
        assert res.returncode != 0, "missing readiness signal must fail ui-shots.sh"
        assert not (out_dir / confirm_png).exists(), "missing readiness signal must not produce a PNG"
        assert confirm_png in res.stderr and "no signal emitted" in res.stderr, (
            f"expected clear missing-signal diagnostic in stderr, got:\n{res.stderr}"
        )

        # 3. Stale / mismatched token signal -> MUST fail and leave no PNG.
        res, out_dir, _, _, _ = run_mock_preview(tmp_root, "stale", mode="stale", timeout_s="1", preseed_stale=True)
        assert res.returncode != 0, "stale readiness signal must fail ui-shots.sh"
        assert not (out_dir / confirm_png).exists(), "stale readiness signal must not produce a PNG"
        assert confirm_png in res.stderr and "stale signal" in res.stderr, (
            f"expected clear stale-signal diagnostic in stderr, got:\n{res.stderr}"
        )

        # 4. Crash while waiting -> MUST fail quickly without waiting full 15s timeout or producing PNG.
        res, out_dir, _, _, crash_elapsed = run_mock_preview(tmp_root, "crash", mode="crash", timeout_s="15")
        assert res.returncode != 0, "app crash during readiness wait must fail ui-shots.sh"
        assert not (out_dir / confirm_png).exists(), "crash during readiness wait must not produce a PNG"
        assert confirm_png in res.stderr and "crashed while waiting for confirm readiness" in res.stderr, (
            f"expected crash diagnostic in stderr, got:\n{res.stderr}"
        )
        assert crash_elapsed < ok_elapsed + 8.0, (
            f"crash detection appeared to wait for full 15s timeout ({crash_elapsed:.2f}s vs baseline {ok_elapsed:.2f}s)"
        )

        # 5. Concurrent simulators: run two independent preview captures simultaneously (one match, one stale).
        app_a = make_fake_app(tmp_root / "app-conc-a")
        app_b = make_fake_app(tmp_root / "app-conc-b")
        bin_a = make_mock_xcrun_bin(tmp_root / "bin-conc-a")
        bin_b = make_mock_xcrun_bin(tmp_root / "bin-conc-b")
        state_a, out_a = tmp_root / "state-conc-a", tmp_root / "out-conc-a"
        state_b, out_b = tmp_root / "state-conc-b", tmp_root / "out-conc-b"
        for d in (state_a, out_a, state_b, out_b):
            d.mkdir(parents=True, exist_ok=True)

        def make_env(bin_dir, state_dir, mode, udid_suffix):
            e = os.environ.copy()
            e["PATH"] = f"{bin_dir}:{e.get('PATH', '')}"
            e["MOCK_SIM_STATE_DIR"] = str(state_dir)
            e["MOCK_CONFIRM_MODE"] = mode
            e["MOCK_DUMMY_PNG_HEX"] = DUMMY_PNG.hex()
            e["MOCK_UDID_402"] = f"22222222-2222-4222-8222-222222222{udid_suffix}"
            e["UI_SHOTS_SETTLE_SECONDS"] = "0"
            e["UI_SHOTS_READY_SETTLE_SECONDS"] = "0"
            e["UI_SHOTS_INSTALL_SETTLE_SECONDS"] = "0"
            e["UI_SHOTS_CRASH_SETTLE_SECONDS"] = "0"
            e["UI_SHOTS_READY_TIMEOUT_SECONDS"] = "1"
            return e

        p_a = subprocess.Popen(
            ["bash", str(SCRIPT), "--batch", "preview", str(app_a), str(out_a)],
            cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            env=make_env(bin_a, state_a, "match", "001"),
        )
        p_b = subprocess.Popen(
            ["bash", str(SCRIPT), "--batch", "preview", str(app_b), str(out_b)],
            cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            env=make_env(bin_b, state_b, "stale", "002"),
        )
        out_a_s, err_a_s = p_a.communicate(timeout=30)
        out_b_s, err_b_s = p_b.communicate(timeout=30)
        assert p_a.returncode == 0, f"concurrent valid worker failed: {err_a_s}"
        assert (out_a / confirm_png).is_file()
        assert p_b.returncode != 0, f"concurrent stale worker unexpectedly passed: {out_b_s}"
        assert not (out_b / confirm_png).exists()

        launches_a = [json.loads(l) for l in (state_a / "launches.jsonl").read_text(encoding="utf-8").splitlines() if l.strip()]
        launches_b = [json.loads(l) for l in (state_b / "launches.jsonl").read_text(encoding="utf-8").splitlines() if l.strip()]
        tok_a = [x["args"][x["args"].index("-aiDemoReadyToken") + 1] for x in launches_a if "-aiDemoReadyToken" in x["args"]]
        tok_b = [x["args"][x["args"].index("-aiDemoReadyToken") + 1] for x in launches_b if "-aiDemoReadyToken" in x["args"]]
        assert len(tok_a) == 1 and len(tok_b) == 1 and tok_a[0] != tok_b[0], (
            f"concurrent confirm tokens must be unique: {tok_a} vs {tok_b}"
        )


def verify_source_boundaries():
    src = MANUAL_CLOUD_VIEW.read_text(encoding="utf-8")
    assert "#if targetEnvironment(simulator)" in src, "readiness signal must be simulator-only"
    assert "private enum DemoConfirmReadinessSignal" in src
    assert "Flavor.launchedWithDemoArg" in src
    assert "guard initialDemoConfirmSnapshot?.id == demoSnapshot.id else { return }" in src
    assert "guard !confirmed else { return }" in src


def main():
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
    assert len(full_rows) == 325, f"expected 325 total screenshots, got {len(full_rows)}"
    assert len(full_scenes) == 76, f"expected 76 total scenes, got {len(full_scenes)}"
    assert full_summary.startswith("Total planned screenshots: 325 across 76 scenes"), full_summary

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

        rows, summary = parse_list_output(res_a.stdout)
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
            # Match ui-shots.sh worker sort key: (large before a11y, light before dark, zh before en)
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
    ]
    for overrides in invalid_env_cases:
        env = os.environ.copy()
        env.update(overrides)
        res = run_ui_shots("--list", env=env)
        assert res.returncode == 2, (
            f"expected exit 2 for invalid env {overrides!r}, got {res.returncode} (stderr={res.stderr!r})"
        )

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

    verify_source_boundaries()
    verify_confirm_readiness_harness()

    counts_str = ", ".join(f"{b}={batch_counts[b]}" for b, _ in CI_BATCHES)
    print(f"[ok] Plan verified: {len(full_rows)} shots across {len(full_scenes)} scenes ({counts_str}); 9 -aiDemo confirm shots")
    print(f"[ok] All {len(invalid_cases)} invalid CLI argument cases and {len(invalid_env_cases)} invalid env cases exited with code 2")
    print("[ok] Workflow batch order, zh-Hans check ordering, and pinned action SHAs verified")
    print("[ok] Offline confirm-readiness harness verified (match, missing signal, stale signal, crash, concurrent isolation)")


if __name__ == "__main__":
    main()
