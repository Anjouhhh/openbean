#!/usr/bin/env bash
# Captures simulator UI screenshots of OpenBean Private using demo data.
# Bash 3.2 compatible (macOS default /bin/bash).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=pins.env
source "$SCRIPT_DIR/pins.env"

SETTLE_SECONDS="${UI_SHOTS_SETTLE_SECONDS:-4}"

usage() {
  cat <<EOF
Usage:
  $(basename "$0") --list
  $(basename "$0") <OpenBean.app> <output-dir>

Boots iOS Simulators for each required screen size (402x874, 375x667, 440x956),
installs <OpenBean.app>, launches each demo scene, waits for it to settle, and
saves PNGs named <scene>-<device>-<light|dark>-<zh|en>.png in <output-dir>.

Options:
  --list      Expand the scene table and print every planned screenshot (dry run)
  -h, --help  Show this help text

Environment:
  UI_SHOTS_SETTLE_SECONDS  Seconds to wait after launch before capture (default: 4)
EOF
}

# ---------------------------------------------------------------------------
# Scene table
# ---------------------------------------------------------------------------
# Format per row:
#   "scene_name | variants | launch_args"
#
# Each variant in `variants` is space-separated:
#   <device>:<appearance>:<lang>[:<content_size>]
# where:
#   device       = 402x874 | 375x667 | 440x956
#   appearance   = light | dark
#   lang         = zh | en
#   content_size = simctl ui content_size value (defaults to "large")
#
# Output filename is always: <scene_name>-<device>-<appearance>-<lang>.png
# Launch args are appended after "-demo YES -AppleLanguages ... -AppleLocale ...".
# ---------------------------------------------------------------------------

V_ZH="402x874:light:zh 402x874:dark:zh 375x667:light:zh 440x956:light:zh"
V_ZH_EN="${V_ZH} 402x874:light:en"
V_A11Y="402x874:light:zh:accessibility-large"

SCENES=(
  # Today (HeartTab)
  "today                   | ${V_ZH_EN} | -tab heart"
  "today-a11y              | ${V_A11Y}  | -tab heart"
  "today-recording         | ${V_ZH}    | -tab heart -demoState recording"
  "today-syncing           | ${V_ZH}    | -tab heart -demoState syncing -heartSync running"
  "today-sync-done         | ${V_ZH}    | -tab heart -heartSync expanded"
  "today-incase            | ${V_ZH}    | -tab heart -demoState inCase"
  "today-auth              | ${V_ZH}    | -tab heart -demoState authRequired"
  "today-yesterday         | ${V_ZH}    | -tab heart -heartDaysBack 1"
  "today-brief             | ${V_ZH}    | -tab heart -heartDaysBack 4"
  "today-empty             | ${V_ZH}    | -tab heart -heartEmpty YES"
  "today-timeline          | ${V_ZH_EN} | -tab heart -heartOpen timeline"
  "today-people            | ${V_ZH}    | -tab heart -heartOpen people"
  "today-disconnected      | ${V_ZH}    | -tab heart -demoState disconnected"
  "today-connecting        | ${V_ZH}    | -tab heart -demoState connecting"
  "today-playing           | ${V_ZH}    | -tab heart -demoState playing"
  "past-quiet-day          | ${V_ZH}    | -tab heart -heartDaysBack 7"
  "today-heart-off         | ${V_ZH}    | -tab heart -heartOff YES"
  "conversation            | ${V_ZH}    | -tab heart -heartOpen segment -heartPlay YES"
  "heart-settings          | ${V_ZH}    | -tab heart -heartOpen settings"
  "heart-intro             | ${V_ZH}    | -tab heart -heartIntro 0"

  # Memories (RecordingsTab) & RecordingDetail
  "memories                | ${V_ZH_EN} | -tab recordings"
  "memories-filter-marked  | ${V_ZH}    | -tab recordings -library filter:marked"
  "memories-select         | ${V_ZH}    | -tab recordings -library select"
  "memories-delete         | ${V_ZH}    | -tab recordings -library delete"
  "memories-empty          | ${V_ZH}    | -tab recordings -demoProfile empty"
  "recording               | ${V_ZH_EN} | -tab recordings -library title:Q4"
  "recording-a11y          | ${V_A11Y}  | -tab recordings -library title:Q4"
  "recording-playing       | ${V_ZH}    | -tab recordings -library title:Q4 -playAt 315 -playRate 1.5"
  "recording-segmented     | ${V_ZH}    | -tab recordings -library open:0"
  "recording-ondevice      | ${V_ZH}    | -tab recordings -library open:1"
  "storage                 | ${V_ZH}    | -tab recordings -library storage"
  "wordlist                | ${V_ZH}    | -tab recordings -library words"

  # Search (SearchTab)
  "search                  | ${V_ZH}    | -tab search"

  # Hardware sheets & onboarding
  "bean-sheet              | ${V_ZH}    | -demoState beanSheet"
  "bean-sheet-white        | ${V_ZH}    | -demoState whiteHealth"
  "bean-sheet-syncing      | ${V_ZH}    | -demoState syncing -tab recorder"
  "live-listen             | ${V_ZH}    | -demoState liveListen"
  "find-bean               | ${V_ZH}    | -demoState findBean"
  "onboarding              | ${V_ZH}    | -demoState onboarding"

  # Settings & sub-screens
  "settings                | ${V_ZH_EN} | -tab settings"
  "settings-speech         | ${V_ZH}    | -settingsScreen speech"
  "settings-model          | ${V_ZH}    | -settingsScreen model"
  "settings-binding        | ${V_ZH}    | -settingsScreen binding"
)

# Expand SCENES into TSV lines:
#   filename \t scene \t device \t appearance \t lang \t content_size \t launch_args
expand_scenes() {
  printf '%s\n' "${SCENES[@]}" | python3 -c '
import sys

valid_devices = {"402x874", "375x667", "440x956"}
valid_appearances = {"light", "dark"}
valid_langs = {"zh", "en"}
seen_files = set()

for lineno, raw in enumerate(sys.stdin, 1):
    line = raw.strip()
    if not line:
        continue
    parts = [p.strip() for p in line.split("|")]
    if len(parts) != 3:
        sys.exit(f"Scene table line {lineno}: expected 3 pipe-separated fields, got {len(parts)}: {line!r}")
    scene, variants_str, launch_args = parts
    if not scene:
        sys.exit(f"Scene table line {lineno}: empty scene name")
    for token in variants_str.split():
        vparts = token.split(":")
        if len(vparts) not in (3, 4):
            sys.exit(f"Scene {scene!r}: invalid variant {token!r} (expected device:appearance:lang[:content_size])")
        device, appearance, lang = vparts[0], vparts[1], vparts[2]
        content_size = vparts[3] if len(vparts) == 4 else "large"
        if device not in valid_devices:
            sys.exit(f"Scene {scene!r}: unsupported device size {device!r}")
        if appearance not in valid_appearances:
            sys.exit(f"Scene {scene!r}: unsupported appearance {appearance!r}")
        if lang not in valid_langs:
            sys.exit(f"Scene {scene!r}: unsupported language {lang!r}")
        filename = f"{scene}-{device}-{appearance}-{lang}.png"
        if filename in seen_files:
            sys.exit(f"Duplicate output filename in scene table: {filename}")
        seen_files.add(filename)
        print(f"{filename}\t{scene}\t{device}\t{appearance}\t{lang}\t{content_size}\t{launch_args}")
'
}

# Parse CLI arguments
LIST_ONLY=0
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --list)
      LIST_ONLY=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [[ "$LIST_ONLY" -eq 1 ]]; then
  if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    echo "Error: --list does not take positional arguments." >&2
    usage >&2
    exit 2
  fi
  PLAN="$(expand_scenes)"
  printf 'FILE\tDEVICE\tAPPEARANCE\tLANG\tCONTENT_SIZE\tARGS\n'
  while IFS=$'\t' read -r filename scene device appearance lang content_size launch_args; do
    if [[ "$lang" == "zh" ]]; then
      lang_args='-AppleLanguages "(zh-Hans)" -AppleLocale zh_CN'
    else
      lang_args='-AppleLanguages "(en)" -AppleLocale en_US'
    fi
    printf '%s\t%s\t%s\t%s\t%s\t-demo YES %s %s\n' \
      "$filename" "$device" "$appearance" "$lang" "$content_size" "$lang_args" "$launch_args"
  done <<< "$PLAN"
  printf '%s\n' "$PLAN" | python3 -c '
import collections, sys
counts = collections.Counter()
total = 0
for line in sys.stdin:
    if not line.strip():
        continue
    cols = line.rstrip("\n").split("\t")
    counts[cols[2]] += 1
    total += 1
summary = ", ".join(f"{dev}={counts[dev]}" for dev in ("402x874", "375x667", "440x956") if counts[dev])
print(f"\nTotal planned screenshots: {total} ({summary})")
'
  exit 0
fi

if [[ ${#POSITIONAL[@]} -ne 2 ]]; then
  echo "Error: expected <OpenBean.app> <output-dir> (or --list)." >&2
  usage >&2
  exit 2
fi

APP_PATH="${POSITIONAL[0]}"
OUT_DIR="${POSITIONAL[1]}"

if [[ ! -d "$APP_PATH" || ! -f "${APP_PATH}/Info.plist" ]]; then
  echo "Error: simulator app bundle not found or missing Info.plist: ${APP_PATH}" >&2
  exit 1
fi
APP_PATH="$(cd "$APP_PATH" && pwd)"

BUNDLE_ID="$(python3 - "${APP_PATH}/Info.plist" "$APP_BUNDLE_ID" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    pl = plistlib.load(f)
print(pl.get("CFBundleIdentifier") or sys.argv[2])
PY
)"

APP_EXE_NAME="$(python3 - "${APP_PATH}/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    pl = plistlib.load(f)
print(pl.get("CFBundleExecutable") or "OpenBean")
PY
)"

if [[ ! -x "${APP_PATH}/${APP_EXE_NAME}" ]]; then
  echo "Error: app executable missing or not executable: ${APP_PATH}/${APP_EXE_NAME}" >&2
  exit 1
fi

if ! command -v xcrun >/dev/null 2>&1; then
  echo "Error: xcrun is required (run on macOS with Xcode)." >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

WORK_TMP="$(mktemp -d)"
BOOTED_UDIDS_FILE="${WORK_TMP}/booted_udids"
CREATED_UDIDS_FILE="${WORK_TMP}/created_udids"
: > "$BOOTED_UDIDS_FILE"
: > "$CREATED_UDIDS_FILE"

cleanup() {
  if [[ -f "$BOOTED_UDIDS_FILE" ]]; then
    while IFS= read -r udid; do
      [[ -n "$udid" ]] && xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    done < "$BOOTED_UDIDS_FILE"
  fi
  if [[ -f "$CREATED_UDIDS_FILE" ]]; then
    while IFS= read -r udid; do
      [[ -n "$udid" ]] && xcrun simctl delete "$udid" >/dev/null 2>&1 || true
    done < "$CREATED_UDIDS_FILE"
  fi
  rm -rf "$WORK_TMP"
}
trap cleanup EXIT

PLAN_FILE="${WORK_TMP}/plan.tsv"
expand_scenes > "$PLAN_FILE"

# Determine which device sizes are needed by the plan
NEEDED_SIZES=()
while IFS= read -r sz; do
  [[ -n "$sz" ]] && NEEDED_SIZES+=("$sz")
done < <(python3 - "$PLAN_FILE" <<'PY'
import sys
seen = []
with open(sys.argv[1], "r", encoding="utf-8") as f:
    for line in f:
        if not line.strip():
            continue
        dev = line.rstrip("\n").split("\t")[2]
        if dev not in seen:
            seen.append(dev)
for dev in seen:
    print(dev)
PY
)

# Query simctl for available runtimes, device types, and existing devices
RUNTIMES_JSON="${WORK_TMP}/runtimes.json"
DEVICETYPES_JSON="${WORK_TMP}/devicetypes.json"
DEVICES_JSON="${WORK_TMP}/devices.json"
xcrun simctl list -j runtimes > "$RUNTIMES_JSON"
xcrun simctl list -j devicetypes > "$DEVICETYPES_JSON"
xcrun simctl list -j devices > "$DEVICES_JSON"

# Resolve simulator runtime & device type for every required size
RESOLVED_FILE="${WORK_TMP}/resolved_simulators.tsv"
python3 - "$RUNTIMES_JSON" "$DEVICETYPES_JSON" "$DEVICES_JSON" "${NEEDED_SIZES[@]}" > "$RESOLVED_FILE" <<'PY'
import json, sys

runtimes_path, devicetypes_path, devices_path = sys.argv[1], sys.argv[2], sys.argv[3]
needed_sizes = sys.argv[4:]

with open(runtimes_path, "r", encoding="utf-8") as f:
    runtimes = json.load(f).get("runtimes", [])
with open(devicetypes_path, "r", encoding="utf-8") as f:
    devicetypes = json.load(f).get("devicetypes", [])
with open(devices_path, "r", encoding="utf-8") as f:
    devices_by_runtime = json.load(f).get("devices", {})

def parse_version(v):
    parts = []
    for p in str(v).split("."):
        try:
            parts.append(int(p))
        except ValueError:
            parts.append(0)
    return tuple(parts)

ios_runtimes = []
for rt in runtimes:
    if not rt.get("isAvailable", False):
        continue
    platform = rt.get("platform", "")
    name = rt.get("name", "")
    if platform == "iOS" or name.startswith("iOS "):
        ver = parse_version(rt.get("version", "0"))
        if ver >= (26, 0):
            ios_runtimes.append((ver, rt))

if not ios_runtimes:
    avail = [f"{r.get('name')} ({r.get('identifier')}, available={r.get('isAvailable')})" for r in runtimes]
    sys.exit(
        "Error: no available iOS >= 26.0 simulator runtime found.\n"
        "Available runtimes:\n  - " + ("\n  - ".join(avail) if avail else "(none)")
    )

ios_runtimes.sort(key=lambda item: item[0], reverse=True)
chosen_runtime = ios_runtimes[0][1]
runtime_id = chosen_runtime["identifier"]
runtime_name = chosen_runtime.get("name", runtime_id)

supported_ids = {
    dt.get("identifier")
    for dt in (chosen_runtime.get("supportedDeviceTypes") or [])
    if dt.get("identifier")
}

# Candidate device type names per point size, in preference order.
size_candidates = {
    "402x874": ["iPhone 17 Pro", "iPhone 17", "iPhone 16 Pro"],
    "375x667": ["iPhone SE (3rd generation)", "iPhone SE (2nd generation)"],
    "440x956": ["iPhone 17 Pro Max", "iPhone 16 Pro Max"],
}

dt_by_name = {dt.get("name"): dt for dt in devicetypes if dt.get("name") and dt.get("identifier")}
runtime_devices = devices_by_runtime.get(runtime_id, [])
claimed_udids = set()

errors = []
rows = []

for size in needed_sizes:
    candidates = size_candidates.get(size, [])
    chosen_dt = None
    for cname in candidates:
        dt = dt_by_name.get(cname)
        if not dt:
            continue
        if supported_ids and dt["identifier"] not in supported_ids:
            continue
        chosen_dt = dt
        break
    if not chosen_dt:
        errors.append(
            f"  - size {size}: none of {candidates} is available for runtime {runtime_name} ({runtime_id})"
        )
        continue

    dt_id = chosen_dt["identifier"]
    dt_name = chosen_dt["name"]
    existing_udid = ""
    existing_state = ""
    for dev in runtime_devices:
        if not dev.get("isAvailable", False):
            continue
        if dev.get("deviceTypeIdentifier") != dt_id:
            continue
        udid = dev.get("udid", "")
        if not udid or udid in claimed_udids:
            continue
        existing_udid = udid
        existing_state = dev.get("state", "")
        claimed_udids.add(udid)
        break

    if existing_udid:
        rows.append(f"reuse\t{size}\t{existing_udid}\t{existing_state}\t{dt_id}\t{runtime_id}\t{dt_name}")
    else:
        rows.append(f"create\t{size}\t\t\t{dt_id}\t{runtime_id}\t{dt_name}")

if errors:
    iphone_dts = sorted(
        dt.get("name", "")
        for dt in devicetypes
        if "iPhone" in dt.get("name", "")
        and (not supported_ids or dt.get("identifier") in supported_ids)
    )
    msg = [
        f"Error: could not provide all requested simulator sizes on {runtime_name} ({runtime_id}):",
        *errors,
        "Available iPhone device types for this runtime:",
        "  " + (", ".join(iphone_dts) if iphone_dts else "(none)"),
    ]
    sys.exit("\n".join(msg))

for r in rows:
    print(r)
PY

# Provision simulators sequentially so UDIDs never collide across workers
PROVISIONED_FILE="${WORK_TMP}/provisioned.tsv"
: > "$PROVISIONED_FILE"

while IFS=$'\t' read -r action size udid state dt_id runtime_id dt_name; do
  if [[ "$action" == "create" ]]; then
    echo "[sim] Creating ${size} simulator (${dt_name}, ${runtime_id})..."
    udid="$(xcrun simctl create "OpenBean-UI-${size}" "$dt_id" "$runtime_id")"
    state="Shutdown"
    printf '%s\n' "$udid" >> "$CREATED_UDIDS_FILE"
  else
    echo "[sim] Using existing ${size} simulator (${dt_name}, ${udid}, state=${state})"
  fi
  printf '%s\t%s\t%s\t%s\n' "$size" "$udid" "$state" "$dt_name" >> "$PROVISIONED_FILE"
done < "$RESOLVED_FILE"

save_crash_logs() {
  local pid="$1"
  local marker="$2"
  local shot_stem="$3"
  local out_dir="$4"
  local app_name="$5"

  python3 - "$pid" "$marker" "$shot_stem" "$out_dir" "$app_name" <<'PY'
import glob, os, shutil, sys

pid_str, marker, shot_stem, out_dir, app_name = sys.argv[1:6]
marker_mtime = os.path.getmtime(marker) if os.path.exists(marker) else 0.0

search_dirs = [
    os.path.expanduser("~/Library/Logs/DiagnosticReports"),
    "/Library/Logs/DiagnosticReports",
]

candidates = []
for d in search_dirs:
    if not os.path.isdir(d):
        continue
    for ext in ("*.ips", "*.crash"):
        for path in glob.glob(os.path.join(d, f"{app_name}*{ext}")):
            try:
                st = os.stat(path)
            except OSError:
                continue
            if st.st_mtime >= marker_mtime - 2.0:
                candidates.append((st.st_mtime, path))

candidates.sort(key=lambda x: x[0], reverse=True)

matched = []
if pid_str and pid_str.isdigit():
    pid_markers = (f'"pid" : {pid_str}', f'"pid":{pid_str}', f'[{pid_str}]')
    for _, path in candidates:
        try:
            with open(path, "r", encoding="utf-8", errors="ignore") as f:
                head = f.read(8192)
            if any(m in head for m in pid_markers):
                matched.append(path)
        except OSError:
            continue

if not matched and candidates:
    matched = [candidates[0][1]]

saved = []
for idx, src in enumerate(matched):
    ext = os.path.splitext(src)[1] or ".ips"
    suffix = "" if idx == 0 else f"-{idx}"
    dst = os.path.join(out_dir, f"{shot_stem}{suffix}{ext}")
    try:
        shutil.copy2(src, dst)
        saved.append(os.path.basename(dst))
    except OSError:
        pass

if saved:
    print(",".join(saved))
PY
}

is_valid_png() {
  local path="$1"
  python3 - "$path" <<'PY'
import os, sys
p = sys.argv[1]
if not os.path.isfile(p) or os.path.getsize(p) < 64:
    sys.exit(1)
with open(p, "rb") as f:
    sig = f.read(8)
sys.exit(0 if sig == b"\x89PNG\r\n\x1a\n" else 1)
PY
}

run_device_worker() {
  local size="$1"
  local udid="$2"
  local initial_state="$3"
  local dt_name="$4"
  local shots_file="$5"
  local result_file="$6"

  : > "$result_file"

  record_all_failed() {
    local reason="$1"
    while IFS=$'\t' read -r filename scene device appearance lang content_size launch_args; do
      printf 'FAIL\t%s\t%s\t\n' "$filename" "$reason" >> "$result_file"
    done < "$shots_file"
  }

  echo "[${size}] Booting ${dt_name} (${udid})..."
  if [[ "$initial_state" != "Booted" ]]; then
    if ! xcrun simctl boot "$udid" >/dev/null 2>&1; then
      # Ignore if already booted concurrently; verify with bootstatus below
      true
    fi
    printf '%s\n' "$udid" >> "${WORK_TMP}/booted-${size}"
  fi

  if ! xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1; then
    echo "[${size}] ERROR: simulator failed to boot (${udid})" >&2
    record_all_failed "simulator boot failed"
    return 0
  fi

  xcrun simctl status_bar "$udid" override \
    --time "9:41" \
    --dataNetwork wifi \
    --wifiMode active \
    --wifiBars 3 \
    --cellularMode active \
    --cellularBars 4 \
    --batteryState charged \
    --batteryLevel 100 >/dev/null 2>&1 || true

  echo "[${size}] Installing ${APP_PATH}..."
  if ! xcrun simctl install "$udid" "$APP_PATH" >/dev/null 2>&1; then
    echo "[${size}] ERROR: simctl install failed on ${udid}" >&2
    record_all_failed "simctl install failed"
    return 0
  fi
  sleep 1

  local cur_appearance=""
  local cur_content_size=""
  local marker="${WORK_TMP}/marker-${size}"

  while IFS=$'\t' read -r filename scene device appearance lang content_size launch_args; do
    local out_png="${OUT_DIR}/${filename}"
    local shot_stem="${filename%.png}"
    rm -f "$out_png"

    if [[ "$appearance" != "$cur_appearance" ]]; then
      if ! xcrun simctl ui "$udid" appearance "$appearance" >/dev/null 2>&1; then
        echo "[${size}] FAIL ${filename}: simctl ui appearance ${appearance} failed" >&2
        printf 'FAIL\t%s\t%s\t\n' "$filename" "simctl ui appearance ${appearance} failed" >> "$result_file"
        continue
      fi
      cur_appearance="$appearance"
    fi

    if [[ "$content_size" != "$cur_content_size" ]]; then
      if ! xcrun simctl ui "$udid" content_size "$content_size" >/dev/null 2>&1; then
        echo "[${size}] FAIL ${filename}: simctl ui content_size ${content_size} failed" >&2
        printf 'FAIL\t%s\t%s\t\n' "$filename" "simctl ui content_size ${content_size} failed" >> "$result_file"
        continue
      fi
      cur_content_size="$content_size"
    fi

    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
    touch "$marker"

    local apple_lang="(zh-Hans)"
    local apple_locale="zh_CN"
    if [[ "$lang" == "en" ]]; then
      apple_lang="(en)"
      apple_locale="en_US"
    fi

    local extra_args=()
    if [[ -n "$launch_args" ]]; then
      # Split space-delimited launch arguments (none contain spaces)
      IFS=' ' read -r -a extra_args <<< "$launch_args"
    fi

    local launch_out=""
    if ! launch_out="$(xcrun simctl launch "$udid" "$BUNDLE_ID" \
      -demo YES -AppleLanguages "$apple_lang" -AppleLocale "$apple_locale" \
      ${extra_args[@]+"${extra_args[@]}"} 2>&1)"; then
      sleep 1.5
      local crash_files
      crash_files="$(save_crash_logs "" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
      echo "[${size}] FAIL ${filename}: launch failed (${launch_out})" >&2
      printf 'FAIL\t%s\tlaunch failed: %s\t%s\n' "$filename" "${launch_out//$'\n'/ }" "$crash_files" >> "$result_file"
      continue
    fi

    local pid
    pid="$(printf '%s\n' "$launch_out" | awk -F': ' 'NF>=2 {print $NF}' | tr -dc '0-9')"

    # Wait for the view to settle while monitoring whether the app stays alive
    local crashed=0
    local steps=$(( SETTLE_SECONDS * 2 ))
    if [[ "$steps" -lt 2 ]]; then steps=2; fi
    local i=0
    while [[ "$i" -lt "$steps" ]]; do
      sleep 0.5
      if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
        crashed=1
        break
      fi
      i=$(( i + 1 ))
    done

    if [[ "$crashed" -eq 1 ]]; then
      sleep 1.5
      local crash_files
      crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
      echo "[${size}] FAIL ${filename}: app crashed during settle (pid=${pid})" >&2
      printf 'FAIL\t%s\tcrashed during settle (pid=%s)\t%s\n' "$filename" "$pid" "$crash_files" >> "$result_file"
      continue
    fi

    if ! xcrun simctl io "$udid" screenshot --type=png "$out_png" >/dev/null 2>&1; then
      sleep 1
      local crash_files
      crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
      rm -f "$out_png"
      echo "[${size}] FAIL ${filename}: simctl io screenshot failed" >&2
      printf 'FAIL\t%s\tsimctl io screenshot failed\t%s\n' "$filename" "$crash_files" >> "$result_file"
      xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
      continue
    fi

    if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
      sleep 1.5
      local crash_files
      crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
      echo "[${size}] FAIL ${filename}: app crashed during capture (pid=${pid})" >&2
      printf 'FAIL\t%s\tcrashed during capture (pid=%s)\t%s\n' "$filename" "$pid" "$crash_files" >> "$result_file"
      continue
    fi

    if ! is_valid_png "$out_png"; then
      rm -f "$out_png"
      echo "[${size}] FAIL ${filename}: empty or invalid PNG produced" >&2
      printf 'FAIL\t%s\tempty or invalid PNG produced\t\n' "$filename" >> "$result_file"
      xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
      continue
    fi

    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "[${size}] OK   ${filename}"
    printf 'PASS\t%s\t\t\n' "$filename" >> "$result_file"
  done < "$shots_file"
}

# Partition the shot plan per device size and run all sizes in parallel
WORKER_PIDS=()
RESULT_FILES=()

while IFS=$'\t' read -r size udid state dt_name; do
  dev_shots="${WORK_TMP}/shots-${size}.tsv"
  dev_results="${WORK_TMP}/results-${size}.tsv"

  # Sort each device's shots by (content_size, appearance) to minimize simctl ui switches
  python3 - "$PLAN_FILE" "$size" > "$dev_shots" <<'PY'
import sys
plan_path, target_size = sys.argv[1], sys.argv[2]
rows = []
with open(plan_path, "r", encoding="utf-8") as f:
    for line in f:
        if not line.strip():
            continue
        cols = line.rstrip("\n").split("\t")
        if cols[2] == target_size:
            rows.append(cols)
rows.sort(key=lambda c: (0 if c[5] == "large" else 1, c[3], c[4]))
for cols in rows:
    print("\t".join(cols))
PY

  RESULT_FILES+=("$dev_results")
  run_device_worker "$size" "$udid" "$state" "$dt_name" "$dev_shots" "$dev_results" &
  WORKER_PIDS+=("$!")
done < "$PROVISIONED_FILE"

# Wait for all device workers
for wpid in "${WORKER_PIDS[@]}"; do
  wait "$wpid" || true
done

# Collect booted UDIDs recorded by workers so cleanup trap shuts them down
for sz in "${NEEDED_SIZES[@]}"; do
  if [[ -f "${WORK_TMP}/booted-${sz}" ]]; then
    cat "${WORK_TMP}/booted-${sz}" >> "$BOOTED_UDIDS_FILE"
  fi
done

# Summarize results across all workers
python3 - "$PLAN_FILE" "$OUT_DIR" "${RESULT_FILES[@]}" <<'PY'
import os, sys

plan_path = sys.argv[1]
out_dir = sys.argv[2]
result_files = sys.argv[3:]

planned = []
with open(plan_path, "r", encoding="utf-8") as f:
    for line in f:
        if line.strip():
            planned.append(line.rstrip("\n").split("\t")[0])

results = {}
for rf in result_files:
    if not os.path.isfile(rf):
        continue
    with open(rf, "r", encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            cols = line.rstrip("\n").split("\t")
            while len(cols) < 4:
                cols.append("")
            status, fname, reason, crashes = cols[:4]
            results[fname] = (status, reason, crashes)

passed = []
failed = []
for fname in planned:
    if fname not in results:
        failed.append((fname, "worker exited before running scene", ""))
    else:
        status, reason, crashes = results[fname]
        if status == "PASS" and os.path.isfile(os.path.join(out_dir, fname)):
            passed.append(fname)
        else:
            failed.append((fname, reason or "image missing", crashes))

print("")
print(f"UI screenshots summary: {len(passed)}/{len(planned)} succeeded, {len(failed)} failed")
if failed:
    print("Failed scenes:", file=sys.stderr)
    for fname, reason, crashes in failed:
        extra = f" [crash logs: {crashes}]" if crashes else ""
        print(f"  - {fname}: {reason}{extra}", file=sys.stderr)
    sys.exit(1)
PY
