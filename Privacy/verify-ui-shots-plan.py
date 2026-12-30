#!/usr/bin/env python3
"""Offline verifier for Privacy/ui-shots.sh batch partitioning and CLI handling.

Runs without Xcode or simulators (Linux and macOS). Verifies:
- Default `--list` matches `--list --batch all` and has 325 rows across 76 scenes.
- The four CI batches (preview, 402x874-rest, 375x667, 440x956) are each single-size,
  pairwise disjoint, and their union matches `--list` row-for-row (filenames and args).
- `preview` stays within 15..25 shots on 402x874 and puts today-402x874-light-zh.png first
  under both list order and worker sort order.
- Invalid CLI arguments fail with non-zero exit codes.
"""

import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "Privacy" / "ui-shots.sh"
WORKFLOW = ROOT / ".github" / "workflows" / "openbean-ios.yml"

CI_BATCHES = [
    ("preview", "402x874"),
    ("402x874-rest", "402x874"),
    ("375x667", "375x667"),
    ("440x956", "440x956"),
]


def run_ui_shots(*args):
    return subprocess.run(
        ["bash", str(SCRIPT), *args],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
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

    counts_str = ", ".join(f"{b}={batch_counts[b]}" for b, _ in CI_BATCHES)
    print(f"[ok] Plan verified: {len(full_rows)} shots across {len(full_scenes)} scenes ({counts_str})")
    print(f"[ok] All {len(invalid_cases)} invalid CLI argument cases exited with code 2")
    print("[ok] Workflow batch order, zh-Hans check ordering, and pinned action SHAs verified")


if __name__ == "__main__":
    main()
