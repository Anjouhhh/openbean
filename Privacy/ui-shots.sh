#!/usr/bin/env bash
# Captures simulator UI screenshots of OpenBean Private using demo data.
# Bash 3.2 compatible (macOS default /bin/bash).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=pins.env
source "$SCRIPT_DIR/pins.env"

SETTLE_SECONDS="${UI_SHOTS_SETTLE_SECONDS:-4}"
READY_TIMEOUT_SECONDS="${UI_SHOTS_READY_TIMEOUT_SECONDS:-20}"
READY_SETTLE_SECONDS="${UI_SHOTS_READY_SETTLE_SECONDS:-2}"
LAUNCH_TIMEOUT_SECONDS="${UI_SHOTS_LAUNCH_TIMEOUT_SECONDS-20}"
INSTALL_SETTLE_SECONDS="${UI_SHOTS_INSTALL_SETTLE_SECONDS:-1}"
CRASH_SETTLE_SECONDS="${UI_SHOTS_CRASH_SETTLE_SECONDS:-1.5}"
CONFIRM_READY_FILE_REL="tmp/openbean-ai-demo-confirm-ready.txt"

case "$SETTLE_SECONDS" in
  ''|*[!0-9]*)
    echo "Error: UI_SHOTS_SETTLE_SECONDS must be a non-negative integer (got: ${SETTLE_SECONDS})." >&2
    exit 2
    ;;
esac
case "$READY_TIMEOUT_SECONDS" in
  ''|*[!0-9]*|0)
    echo "Error: UI_SHOTS_READY_TIMEOUT_SECONDS must be a positive integer (got: ${READY_TIMEOUT_SECONDS})." >&2
    exit 2
    ;;
esac
case "$READY_SETTLE_SECONDS" in
  ''|*[!0-9]*)
    echo "Error: UI_SHOTS_READY_SETTLE_SECONDS must be a non-negative integer (got: ${READY_SETTLE_SECONDS})." >&2
    exit 2
    ;;
esac
case "$LAUNCH_TIMEOUT_SECONDS" in
  ''|*[!0-9]*)
    echo "Error: UI_SHOTS_LAUNCH_TIMEOUT_SECONDS must be a positive integer (got: ${LAUNCH_TIMEOUT_SECONDS})." >&2
    exit 2
    ;;
esac
if [[ "$((10#$LAUNCH_TIMEOUT_SECONDS))" -le 0 ]]; then
  echo "Error: UI_SHOTS_LAUNCH_TIMEOUT_SECONDS must be a positive integer (got: ${LAUNCH_TIMEOUT_SECONDS})." >&2
  exit 2
fi
LAUNCH_TIMEOUT_SECONDS="$((10#$LAUNCH_TIMEOUT_SECONDS))"

usage() {
  cat <<EOF
Usage:
  $(basename "$0") --list [--batch <batch>]
  $(basename "$0") [--batch <batch>] <OpenBean.app> <output-dir>

Boots iOS Simulators for each required screen size (402x874, 375x667, 440x956),
installs <OpenBean.app>, launches each demo scene, waits for it to settle, and
saves PNGs named <scene>-<device>-<light|dark>-<zh|en>.png in <output-dir>.

Options:
  --list           Expand the scene table and print every planned screenshot (dry run)
  --batch <batch>  Select a screenshot batch (default: all)
                   Valid batches: all, preview, 402x874-rest, 375x667, 440x956
  -h, --help       Show this help text

Environment:
  UI_SHOTS_SETTLE_SECONDS          Seconds to wait after launch before capture (default: 4)
  UI_SHOTS_READY_TIMEOUT_SECONDS   Max seconds to wait for -aiDemo confirm readiness signal (default: 20)
  UI_SHOTS_READY_SETTLE_SECONDS    Seconds to wait after readiness signal before capture (default: 2)
  UI_SHOTS_LAUNCH_TIMEOUT_SECONDS  Max extra seconds to wait if launch screen is still showing (default: 20)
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
#
# Coverage note:
#   - All approved redesign screens in SPEC.md are covered across 402x874, 375x667,
#     and 440x956 in light & dark mode, plus English samples and accessibility-large,
#     except the Lock Screen Live Activity (OpenBeanLiveActivity): `simctl io
#     screenshot` captures the active app window and cannot lock the simulator or
#     capture Lock Screen / Dynamic Island banners.
# ---------------------------------------------------------------------------

V_CORE="402x874:light:zh 402x874:dark:zh 375x667:light:zh 375x667:dark:zh 440x956:light:zh 440x956:dark:zh"
V_CORE_EN="${V_CORE} 402x874:light:en"
V_SECONDARY="402x874:light:zh 402x874:dark:zh 375x667:light:zh 440x956:light:zh"
V_STATE="402x874:light:zh 375x667:light:zh 440x956:light:zh"
V_A11Y="402x874:light:zh:accessibility-large 375x667:light:zh:accessibility-large"

SCENES=(
  # Group 1: Today (HeartTab) & Recorder Bar (BottomAccessoryBar)
  "today                     | ${V_CORE_EN}   | -tab heart"
  "today-a11y                | ${V_A11Y}      | -tab heart"
  "today-recording           | ${V_CORE}      | -tab heart -demoState recording"
  "today-empty               | ${V_CORE}      | -tab heart -heartEmpty YES"
  "today-timeline            | ${V_CORE_EN}   | -tab heart -heartOpen timeline"
  "today-people              | ${V_SECONDARY} | -tab heart -heartOpen people"
  "today-syncing             | ${V_SECONDARY} | -tab heart -demoState syncing -heartSync running"
  "today-sync-done           | ${V_STATE}     | -tab heart -heartSync expanded"
  "today-incase              | ${V_SECONDARY} | -tab heart -demoState inCase"
  "today-auth                | ${V_SECONDARY} | -tab heart -demoState authRequired"
  "today-disconnected        | ${V_SECONDARY} | -tab heart -demoState disconnected"
  "today-connecting          | ${V_STATE}     | -tab heart -demoState connecting"
  "today-playing             | ${V_SECONDARY} | -tab heart -demoState playing"
  "today-yesterday           | ${V_STATE}     | -tab heart -heartDaysBack 1"
  "today-brief               | ${V_STATE}     | -tab heart -heartDaysBack 4"
  "past-quiet-day            | ${V_STATE}     | -tab heart -heartDaysBack 7"
  "today-heart-off           | ${V_STATE}     | -tab heart -heartOff YES"
  "conversation              | ${V_SECONDARY} | -tab heart -heartOpen segment -heartPlay YES"
  "heart-settings            | ${V_STATE}     | -tab heart -heartOpen settings"
  "heart-intro               | ${V_STATE}     | -tab heart -heartIntro 0"

  # Group 2: Memories (RecordingsTab), Recording Detail, Full Transcript & My AI
  "memories                  | ${V_CORE_EN}   | -tab recordings"
  "memories-a11y             | ${V_A11Y}      | -tab recordings"
  "memories-filter-marked    | ${V_STATE}     | -tab recordings -library filter:marked"
  "memories-select           | ${V_STATE}     | -tab recordings -library select"
  "memories-delete           | ${V_STATE}     | -tab recordings -library delete"
  "memories-empty            | ${V_STATE}     | -tab recordings -demoProfile empty"
  "recording                 | ${V_CORE_EN}   | -tab recordings -library title:Q4"
  "recording-a11y            | ${V_A11Y}      | -tab recordings -library title:Q4"
  "recording-transcript      | ${V_CORE_EN}   | -tab recordings -library title:Q4 -detailSegment transcript -demoSpeakers YES"
  "recording-transcript-a11y | ${V_A11Y}      | -tab recordings -library title:Q4 -detailSegment transcript -demoSpeakers YES"
  "recording-playing         | ${V_SECONDARY} | -tab recordings -library title:Q4 -playAt 315 -playRate 1.5"
  "recording-segmented       | ${V_STATE}     | -tab recordings -library open:0"
  "recording-ondevice        | ${V_STATE}     | -tab recordings -library open:1"
  "recording-ai              | ${V_CORE_EN}   | -tab recordings -library title:Q4 -aiDemo ready"
  "recording-ai-unset        | ${V_STATE}     | -tab recordings -library title:Q4 -aiDemo unset"
  "recording-ai-unsaved      | ${V_CORE_EN}   | -tab recordings -library title:Q4 -aiDemo unsaved"
  "recording-ai-leave        | ${V_CORE_EN}   | -tab recordings -library title:Q4 -aiDemo leave"
  "recording-ai-result       | ${V_CORE_EN}   | -tab recordings -library title:Q4 -aiDemo result"
  "recording-ai-compose      | ${V_CORE_EN}   | -tab recordings -library title:Q4 -aiDemo compose"
  "recording-ai-confirm      | ${V_CORE_EN}   | -tab recordings -library title:Q4 -aiDemo confirm"
  "recording-ai-confirm-a11y | ${V_A11Y}      | -tab recordings -library title:Q4 -aiDemo confirm"
  "recording-ai-setup        | ${V_CORE}      | -tab recordings -library title:Q4 -aiDemo setup"
  "recording-ai-sending      | ${V_STATE}     | -tab recordings -library title:Q4 -aiDemo sending"
  "recording-ai-error        | ${V_SECONDARY} | -tab recordings -library title:Q4 -aiDemo error"

  # Group 3: Search (SearchTab)
  "search                    | ${V_CORE_EN}   | -tab search"
  "search-results            | ${V_CORE_EN}   | -tab search -search Priya"
  "search-results-a11y       | ${V_A11Y}      | -tab search -search Priya"
  "search-filter-marked      | ${V_STATE}     | -tab search -searchFilter marked"
  "search-empty              | ${V_STATE}     | -tab search -search zzznotfound"

  # Group 4: Recorder sheets, Settings, Privacy & Onboarding
  "bean-sheet                | ${V_CORE_EN}   | -demoState beanSheet"
  "bean-sheet-white          | ${V_STATE}     | -demoState whiteHealth"
  "bean-sheet-syncing        | ${V_STATE}     | -demoState syncing -tab recorder"
  "live-listen               | ${V_CORE}      | -demoState liveListen"
  "find-bean                 | ${V_CORE}      | -demoState findBean"
  "settings                  | ${V_CORE_EN}   | -tab settings"
  "settings-a11y             | ${V_A11Y}      | -tab settings"
  "settings-privacy          | ${V_CORE_EN}   | -settingsScreen privacy"
  "settings-privacy-a11y     | ${V_A11Y}      | -settingsScreen privacy"
  "storage                   | ${V_CORE}      | -settingsScreen storage"
  "wordlist                  | ${V_CORE_EN}   | -tab recordings -library words"
  "settings-binding          | ${V_CORE}      | -settingsScreen binding"
  "settings-ai-service       | ${V_STATE}     | -settingsScreen aiService"
  "settings-model            | ${V_SECONDARY} | -settingsScreen model"
  "settings-speech           | ${V_STATE}     | -settingsScreen speech"
  "settings-voice            | ${V_STATE}     | -settingsScreen voice"
  "settings-about            | ${V_STATE}     | -settingsScreen about"
  "onboarding-1              | ${V_CORE_EN}   | -demoState onboarding -onboardingStep 0"
  "onboarding-1-a11y         | ${V_A11Y}      | -demoState onboarding -onboardingStep 0"
  "onboarding-2              | ${V_CORE}      | -demoState onboarding -onboardingStep 1"
  "onboarding-3              | ${V_CORE}      | -demoState onboarding -onboardingStep 2"
  "onboarding-3-searching    | ${V_STATE}     | -demoState onboarding -onboardingStep 2 -onboardingState searching"
  "onboarding-3-connected    | ${V_STATE}     | -demoState onboarding -onboardingStep 2 -onboardingState ready"
  "onboarding-3-binding      | ${V_STATE}     | -demoState onboarding -onboardingStep 2 -onboardingState binding"
  "onboarding-3-not-found    | ${V_SECONDARY} | -demoState onboarding -onboardingStep 2 -onboardingState notFound"
  "onboarding-3-bt-off       | ${V_STATE}     | -demoState onboarding -onboardingStep 2 -onboardingState bluetoothOff"
  "onboarding-3-no-perm      | ${V_STATE}     | -demoState onboarding -onboardingStep 2 -onboardingState noPermission"
  "onboarding-4              | ${V_CORE_EN}   | -demoState onboarding -onboardingStep 3"
  "onboarding-4-no-model     | ${V_SECONDARY} | -demoState onboarding -onboardingStep 3 -onboardingState noModel"
)

# Design-review preview batch (23 key screenshots on standard 402x874).
# Partitioned with 402x874-rest, 375x667, and 440x956 so the 4 CI batches are
# pairwise disjoint and their union equals the full SCENES plan.
PREVIEW_SHOTS=(
  "today-402x874-light-zh.png"
  "today-402x874-dark-zh.png"
  "today-recording-402x874-light-zh.png"
  "today-timeline-402x874-light-zh.png"
  "memories-402x874-light-zh.png"
  "memories-402x874-dark-zh.png"
  "recording-402x874-light-zh.png"
  "recording-402x874-dark-zh.png"
  "recording-transcript-402x874-light-zh.png"
  "recording-ai-402x874-light-zh.png"
  "recording-ai-result-402x874-light-zh.png"
  "recording-ai-compose-402x874-light-zh.png"
  "recording-ai-confirm-402x874-light-zh.png"
  "search-402x874-light-zh.png"
  "search-results-402x874-light-zh.png"
  "bean-sheet-402x874-light-zh.png"
  "live-listen-402x874-light-zh.png"
  "find-bean-402x874-light-zh.png"
  "settings-402x874-light-zh.png"
  "settings-privacy-402x874-light-zh.png"
  "storage-402x874-light-zh.png"
  "onboarding-1-402x874-light-zh.png"
  "onboarding-4-402x874-light-zh.png"
)

# Expand SCENES into TSV lines (filtered by --batch):
#   filename \t scene \t device \t appearance \t lang \t content_size \t launch_args
expand_scenes() {
  local target_batch="${1:-all}"
  printf '%s\n' "${SCENES[@]}" | python3 -c '
import sys

batch = sys.argv[1]
preview_list = sys.argv[2:]
valid_batches = {"all", "preview", "402x874-rest", "375x667", "440x956"}
if batch not in valid_batches:
    sys.exit(f"Unsupported batch: {batch!r}")

valid_devices = {"402x874", "375x667", "440x956"}
valid_appearances = {"light", "dark"}
valid_langs = {"zh", "en"}
seen_files = set()
rows = []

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
        rows.append((filename, scene, device, appearance, lang, content_size, launch_args))

preview_set = set()
for fname in preview_list:
    if fname in preview_set:
        sys.exit(f"Duplicate filename in PREVIEW_SHOTS: {fname}")
    preview_set.add(fname)

standard_files = {r[0] for r in rows if r[2] == "402x874"}
invalid_preview = sorted(preview_set - standard_files)
if invalid_preview:
    sys.exit(f"PREVIEW_SHOTS contains filenames missing from 402x874 scene table: {invalid_preview}")

if batch == "all":
    selected = rows
elif batch == "preview":
    selected = [r for r in rows if r[0] in preview_set]
elif batch == "402x874-rest":
    selected = [r for r in rows if r[2] == "402x874" and r[0] not in preview_set]
else:
    selected = [r for r in rows if r[2] == batch]

if not selected:
    sys.exit(f"Batch {batch!r} matched 0 screenshots")

for r in selected:
    print("\t".join(r))
' "$target_batch" "${PREVIEW_SHOTS[@]}"
}

# Parse CLI arguments
LIST_ONLY=0
BATCH="all"
BATCH_SET=0
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --list)
      LIST_ONLY=1
      shift
      ;;
    --batch)
      if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
        echo "Error: --batch requires a value (all, preview, 402x874-rest, 375x667, 440x956)." >&2
        usage >&2
        exit 2
      fi
      if [[ "$BATCH_SET" -eq 1 ]]; then
        echo "Error: --batch may only be specified once." >&2
        usage >&2
        exit 2
      fi
      BATCH="$2"
      BATCH_SET=1
      shift 2
      ;;
    --batch=*)
      if [[ "$BATCH_SET" -eq 1 ]]; then
        echo "Error: --batch may only be specified once." >&2
        usage >&2
        exit 2
      fi
      BATCH="${1#--batch=}"
      if [[ -z "$BATCH" ]]; then
        echo "Error: --batch requires a value (all, preview, 402x874-rest, 375x667, 440x956)." >&2
        usage >&2
        exit 2
      fi
      BATCH_SET=1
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

case "$BATCH" in
  all|preview|402x874-rest|375x667|440x956)
    ;;
  *)
    echo "Error: unknown --batch value: ${BATCH} (expected: all, preview, 402x874-rest, 375x667, 440x956)." >&2
    usage >&2
    exit 2
    ;;
esac

if [[ "$LIST_ONLY" -eq 1 ]]; then
  if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
    echo "Error: --list does not take positional arguments." >&2
    usage >&2
    exit 2
  fi
  PLAN="$(expand_scenes "$BATCH")"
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
batch = sys.argv[1]
dev_counts = collections.Counter()
app_counts = collections.Counter()
lang_counts = collections.Counter()
size_counts = collections.Counter()
scenes = set()
total = 0
for line in sys.stdin:
    if not line.strip():
        continue
    cols = line.rstrip("\n").split("\t")
    scenes.add(cols[1])
    dev_counts[cols[2]] += 1
    app_counts[cols[3]] += 1
    lang_counts[cols[4]] += 1
    size_counts[cols[5]] += 1
    total += 1
dev_summary = ", ".join(f"{dev}={dev_counts[dev]}" for dev in ("402x874", "375x667", "440x956") if dev_counts[dev])
light = app_counts["light"]
dark = app_counts["dark"]
zh = lang_counts["zh"]
en = lang_counts["en"]
a11y = size_counts["accessibility-large"]
label = "" if batch == "all" else f" (batch={batch})"
print(
    f"\nTotal planned screenshots{label}: {total} across {len(scenes)} scenes "
    f"({dev_summary}; light={light}, dark={dark}; zh={zh}, en={en}; a11y={a11y})"
)
' "$BATCH"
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
expand_scenes "$BATCH" > "$PLAN_FILE"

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

PLANNED_COUNT="$(awk 'NF {c++} END {print c+0}' "$PLAN_FILE")"
echo "[plan] batch=${BATCH}: ${PLANNED_COUNT} screenshots across ${NEEDED_SIZES[*]}"

# Query simctl for available runtimes, device types, and existing devices
RUNTIMES_JSON="${WORK_TMP}/runtimes.json"
DEVICETYPES_JSON="${WORK_TMP}/devicetypes.json"
DEVICES_JSON="${WORK_TMP}/devices.json"
xcrun simctl list -j runtimes > "$RUNTIMES_JSON"
xcrun simctl list -j devicetypes > "$DEVICETYPES_JSON"
xcrun simctl list -j devices > "$DEVICES_JSON"

# Resolve simulator runtime & device type for every required size.
# Uses `|` (IFS non-whitespace) as field delimiter so empty udid/state columns on
# `create` rows are never collapsed by Bash `read`.
RESOLVED_FILE="${WORK_TMP}/resolved_simulators.psv"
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

    def sanitize(val):
        return str(val).replace("|", " ").replace("\n", " ").replace("\r", " ")

    if existing_udid:
        rows.append("|".join(sanitize(x) for x in ("reuse", size, existing_udid, existing_state, dt_id, runtime_id, dt_name)))
    else:
        rows.append("|".join(sanitize(x) for x in ("create", size, "", "", dt_id, runtime_id, dt_name)))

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
PROVISIONED_FILE="${WORK_TMP}/provisioned.psv"
: > "$PROVISIONED_FILE"

while IFS='|' read -r action size udid state dt_id runtime_id dt_name; do
  if [[ "$action" == "create" ]]; then
    echo "[sim] Creating ${size} simulator (${dt_name}, ${runtime_id})..."
    udid="$(xcrun simctl create "OpenBean-UI-${size}" "$dt_id" "$runtime_id")"
    state="Shutdown"
    printf '%s\n' "$udid" >> "$CREATED_UDIDS_FILE"
  else
    echo "[sim] Using existing ${size} simulator (${dt_name}, ${udid}, state=${state})"
  fi
  printf '%s|%s|%s|%s\n' "$size" "$udid" "$state" "$dt_name" >> "$PROVISIONED_FILE"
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

# Inspects a captured PNG using Python stdlib only.
# Prints one status line:
#   content:<distinct_rows>  valid PNG showing real content (> 3 distinct rows in 12%..96%)
#   launch:<distinct_rows>   valid PNG showing only a uniform launch screen (<= 3 distinct rows)
#   error:<reason>           missing, corrupt, or unexpected PNG layout
inspect_captured_png() {
  local path="$1"
  python3 - "$path" <<'PY'
import os, struct, sys, zlib

path = sys.argv[1]
if not os.path.isfile(path):
    print("error:PNG file missing")
    sys.exit(0)

size = os.path.getsize(path)
if size < 64:
    print(f"error:empty or invalid PNG produced (size={size} bytes)")
    sys.exit(0)

with open(path, "rb") as f:
    data = f.read()

if data[:8] != b"\x89PNG\r\n\x1a\n":
    print("error:empty or invalid PNG produced (invalid signature)")
    sys.exit(0)

pos = 8
ihdr = None
idat_parts = []
saw_iend = False
data_len = len(data)

while pos < data_len:
    if pos + 8 > data_len:
        print("error:unexpected PNG layout (truncated chunk header)")
        sys.exit(0)
    length, chunk_type = struct.unpack(">I4s", data[pos : pos + 8])
    chunk_end = pos + 12 + length
    if chunk_end > data_len:
        print(f"error:unexpected PNG layout (truncated {chunk_type!r} chunk)")
        sys.exit(0)
    payload = data[pos + 8 : pos + 8 + length]
    if chunk_type == b"IHDR":
        if ihdr is not None:
            print("error:unexpected PNG layout (duplicate IHDR chunk)")
            sys.exit(0)
        if length != 13:
            print(f"error:unexpected PNG layout (IHDR length {length} != 13)")
            sys.exit(0)
        ihdr = struct.unpack(">IIBBBBB", payload)
    elif chunk_type == b"IDAT":
        idat_parts.append(payload)
    elif chunk_type == b"IEND":
        saw_iend = True
        break
    pos = chunk_end

if ihdr is None:
    print("error:unexpected PNG layout (missing IHDR chunk)")
    sys.exit(0)
if not saw_iend:
    print("error:unexpected PNG layout (missing IEND chunk)")
    sys.exit(0)
if not idat_parts:
    print("error:unexpected PNG layout (missing IDAT chunk)")
    sys.exit(0)

width, height, bit_depth, color_type, compression, filter_method, interlace = ihdr
if width <= 0 or height <= 0:
    print(f"error:unexpected PNG layout (invalid dimensions {width}x{height})")
    sys.exit(0)
if compression != 0 or filter_method != 0:
    print(f"error:unexpected PNG layout (unsupported compression={compression} filter={filter_method})")
    sys.exit(0)
if interlace != 0:
    print(f"error:unexpected PNG layout (interlaced PNG interlace={interlace})")
    sys.exit(0)

channels_by_color_type = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
valid_bit_depths = {
    0: (1, 2, 4, 8, 16),
    2: (8, 16),
    3: (1, 2, 4, 8),
    4: (8, 16),
    6: (8, 16),
}
if color_type not in channels_by_color_type or bit_depth not in valid_bit_depths[color_type]:
    print(f"error:unexpected PNG layout (unsupported color_type={color_type} bit_depth={bit_depth})")
    sys.exit(0)

channels = channels_by_color_type[color_type]
stride = 1 + (width * channels * bit_depth + 7) // 8

try:
    raw = zlib.decompress(b"".join(idat_parts))
except zlib.error as exc:
    print(f"error:unexpected PNG layout (zlib decompress failed: {exc})")
    sys.exit(0)

expected_len = stride * height
if len(raw) != expected_len:
    print(f"error:unexpected PNG layout (decompressed {len(raw)} bytes, expected {expected_len})")
    sys.exit(0)

y_start = int(height * 0.12)
y_end = int(height * 0.96)
if y_end - y_start < 4:
    print(f"error:unexpected PNG layout (image height {height} too small to inspect)")
    sys.exit(0)

distinct_rows = len({raw[y * stride : (y + 1) * stride] for y in range(y_start, y_end)})
if distinct_rows <= 3:
    print(f"launch:{distinct_rows}")
else:
    print(f"content:{distinct_rows}")
PY
}

# Captures a screenshot and inspects it, setting CAPTURE_STATUS ("content", "launch",
# or "failed"), CAPTURE_REASON, and CAPTURE_CRASHES in the caller's scope.
capture_and_inspect_shot() {
  local cap_udid="$1"
  local cap_pid="$2"
  local cap_marker="$3"
  local cap_shot_stem="$4"
  local cap_out_png="$5"

  CAPTURE_STATUS=""
  CAPTURE_REASON=""
  CAPTURE_CRASHES=""

  if ! xcrun simctl io "$cap_udid" screenshot --type=png "$cap_out_png" >/dev/null 2>&1; then
    if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
      sleep 1
    fi
    CAPTURE_CRASHES="$(save_crash_logs "$cap_pid" "$cap_marker" "$cap_shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
    CAPTURE_STATUS="failed"
    CAPTURE_REASON="simctl io screenshot failed"
    return 0
  fi

  if [[ -n "$cap_pid" ]] && ! kill -0 "$cap_pid" 2>/dev/null; then
    if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
      sleep "$CRASH_SETTLE_SECONDS"
    fi
    CAPTURE_CRASHES="$(save_crash_logs "$cap_pid" "$cap_marker" "$cap_shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
    CAPTURE_STATUS="failed"
    CAPTURE_REASON="crashed during capture (pid=${cap_pid})"
    return 0
  fi

  local png_check=""
  if ! png_check="$(inspect_captured_png "$cap_out_png")"; then
    png_check="error:PNG inspection failed"
  fi

  case "$png_check" in
    content:*)
      CAPTURE_STATUS="content"
      ;;
    launch:*)
      CAPTURE_STATUS="launch"
      ;;
    error:*)
      CAPTURE_STATUS="failed"
      CAPTURE_REASON="${png_check#error:}"
      ;;
    *)
      CAPTURE_STATUS="failed"
      CAPTURE_REASON="unexpected PNG inspection output: ${png_check}"
      ;;
  esac
}

generate_ready_token() {
  python3 -c 'import uuid; print(uuid.uuid4().hex)'
}

get_app_data_container() {
  local udid="$1"
  xcrun simctl get_app_container "$udid" "$BUNDLE_ID" data 2>/dev/null || true
}

# Prints one of: "match", "stale", "missing".
check_ready_signal() {
  local signal_file="$1"
  local expected="$2"
  if [[ ! -f "$signal_file" ]]; then
    printf 'missing\n'
    return 0
  fi
  local raw=""
  if ! raw="$(cat "$signal_file" 2>/dev/null)"; then
    printf 'missing\n'
    return 0
  fi
  local cleaned=""
  cleaned="$(printf '%s' "$raw" | tr -d '\r\n')"
  if [[ "$cleaned" == "$expected" ]]; then
    printf 'match\n'
  else
    printf 'stale\n'
  fi
}

# Sleeps for <seconds> in 0.5s increments while checking that <pid> stays alive.
# Returns 0 if alive throughout, 1 if the process exited.
wait_settle_while_alive() {
  local seconds="$1"
  local pid="$2"
  if [[ "$seconds" -le 0 ]]; then
    if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
      return 1
    fi
    return 0
  fi
  local steps=$(( seconds * 2 ))
  local i=0
  while [[ "$i" -lt "$steps" ]]; do
    sleep 0.5
    if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
      return 1
    fi
    i=$(( i + 1 ))
  done
  return 0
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
  if [[ "$INSTALL_SETTLE_SECONDS" != "0" ]]; then
    sleep "$INSTALL_SETTLE_SECONDS"
  fi

  local app_data_dir=""
  app_data_dir="$(get_app_data_container "$udid")"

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

    local needs_confirm_ready=0
    case " ${launch_args} " in
      *" -aiDemo confirm "*)
        needs_confirm_ready=1
        ;;
    esac

    local ready_token=""
    local ready_file=""
    if [[ "$needs_confirm_ready" -eq 1 ]]; then
      ready_token="$(generate_ready_token)"
      if [[ -z "$app_data_dir" || ! -d "$app_data_dir" ]]; then
        app_data_dir="$(get_app_data_container "$udid")"
      fi
      if [[ -n "$app_data_dir" ]]; then
        ready_file="${app_data_dir}/${CONFIRM_READY_FILE_REL}"
        rm -f "$ready_file"
      fi
      extra_args+=("-aiDemoReadyToken" "$ready_token")
    fi

    local launch_out=""
    if ! launch_out="$(xcrun simctl launch "$udid" "$BUNDLE_ID" \
      -demo YES -AppleLanguages "$apple_lang" -AppleLocale "$apple_locale" \
      ${extra_args[@]+"${extra_args[@]}"} 2>&1)"; then
      if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
        sleep "$CRASH_SETTLE_SECONDS"
      fi
      local crash_files
      crash_files="$(save_crash_logs "" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
      if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
      echo "[${size}] FAIL ${filename}: launch failed (${launch_out})" >&2
      printf 'FAIL\t%s\tlaunch failed: %s\t%s\n' "$filename" "${launch_out//$'\n'/ }" "$crash_files" >> "$result_file"
      continue
    fi

    local launch_start="$SECONDS"
    local pid
    pid="$(printf '%s\n' "$launch_out" | awk -F': ' 'NF>=2 {print $NF}' | tr -dc '0-9')"
    local scene_settle="$SETTLE_SECONDS"

    if [[ "$needs_confirm_ready" -eq 1 ]]; then
      # Wait with an upper bound for THIS launch's unique readiness token emitted by
      # the real ManualCloudConfirmSheet once settled in a visible window.
      local expected_signal="confirm:${ready_token}"
      local ready_ok=0
      local crashed=0
      local saw_stale_signal=0
      local max_polls=$(( READY_TIMEOUT_SECONDS * 5 ))
      local poll=0

      while [[ "$poll" -lt "$max_polls" ]]; do
        if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
          crashed=1
          break
        fi
        if [[ -z "$app_data_dir" || ! -d "$app_data_dir" ]]; then
          app_data_dir="$(get_app_data_container "$udid")"
        fi
        if [[ -n "$app_data_dir" ]]; then
          ready_file="${app_data_dir}/${CONFIRM_READY_FILE_REL}"
          local sig_state=""
          sig_state="$(check_ready_signal "$ready_file" "$expected_signal")"
          if [[ "$sig_state" == "match" ]]; then
            ready_ok=1
            break
          elif [[ "$sig_state" == "stale" ]]; then
            saw_stale_signal=1
          fi
        fi
        sleep 0.2
        poll=$(( poll + 1 ))
      done

      if [[ "$crashed" -eq 0 && "$ready_ok" -eq 0 ]]; then
        if [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
          crashed=1
        elif [[ -n "$app_data_dir" ]]; then
          ready_file="${app_data_dir}/${CONFIRM_READY_FILE_REL}"
          local final_sig_state=""
          final_sig_state="$(check_ready_signal "$ready_file" "$expected_signal")"
          if [[ "$final_sig_state" == "match" ]]; then
            ready_ok=1
          elif [[ "$final_sig_state" == "stale" ]]; then
            saw_stale_signal=1
          fi
        fi
      fi

      if [[ "$crashed" -eq 1 ]]; then
        if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
          sleep "$CRASH_SETTLE_SECONDS"
        fi
        local crash_files
        crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        echo "[${size}] FAIL ${filename}: app crashed while waiting for confirm readiness (pid=${pid})" >&2
        printf 'FAIL\t%s\tcrashed while waiting for confirm readiness (pid=%s)\t%s\t0\n' "$filename" "$pid" "$crash_files" >> "$result_file"
        continue
      fi

      if [[ "$ready_ok" -ne 1 ]]; then
        local timeout_detail="no signal emitted"
        if [[ "$saw_stale_signal" -eq 1 ]]; then
          timeout_detail="stale signal did not match launch token"
        elif [[ -z "$app_data_dir" ]]; then
          timeout_detail="app data container unavailable"
        fi
        local reason="confirm screen readiness timed out after ${READY_TIMEOUT_SECONDS}s (${timeout_detail})"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        echo "[${size}] FAIL ${filename}: ${reason}" >&2
        printf 'FAIL\t%s\t%s\t\t0\n' "$filename" "$reason" >> "$result_file"
        continue
      fi

      local ready_elapsed=$(( SECONDS - launch_start ))
      echo "[${size}] READY ${filename}: confirm page settled ${ready_elapsed}s after launch"

      scene_settle="$READY_SETTLE_SECONDS"
      if ! wait_settle_while_alive "$scene_settle" "$pid"; then
        if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
          sleep "$CRASH_SETTLE_SECONDS"
        fi
        local crash_files
        crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        echo "[${size}] FAIL ${filename}: app crashed during confirm post-ready settle (pid=${pid})" >&2
        printf 'FAIL\t%s\tcrashed during confirm post-ready settle (pid=%s)\t%s\t0\n' "$filename" "$pid" "$crash_files" >> "$result_file"
        continue
      fi
    else
      # Wait for the view to settle while monitoring whether the app stays alive.
      # My AI compose/setup present a single sheet once the detail transition settles
      # (covered by SETTLE_SECONDS); sending/error update that sheet in place after
      # another 700ms, so give them +1s headroom.
      case " ${launch_args} " in
        *" -aiDemo sending "*|*" -aiDemo error "*)
          if [[ "$scene_settle" -gt 0 ]]; then
            scene_settle=$(( scene_settle + 1 ))
          fi
          ;;
      esac
      if ! wait_settle_while_alive "$scene_settle" "$pid"; then
        if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
          sleep "$CRASH_SETTLE_SECONDS"
        fi
        local crash_files
        crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
        rm -f "$out_png"
        echo "[${size}] FAIL ${filename}: app crashed during settle (pid=${pid})" >&2
        printf 'FAIL\t%s\tcrashed during settle (pid=%s)\t%s\t0\n' "$filename" "$pid" "$crash_files" >> "$result_file"
        continue
      fi
    fi

    capture_and_inspect_shot "$udid" "$pid" "$marker" "$shot_stem" "$out_png"
    if [[ "$CAPTURE_STATUS" == "failed" ]]; then
      if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
      rm -f "$out_png"
      xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
      echo "[${size}] FAIL ${filename}: ${CAPTURE_REASON}" >&2
      printf 'FAIL\t%s\t%s\t%s\t0\n' "$filename" "$CAPTURE_REASON" "$CAPTURE_CRASHES" >> "$result_file"
      continue
    fi

    local is_slow=0
    local launch_screen_at=0
    local content_at=0

    if [[ "$CAPTURE_STATUS" == "launch" ]]; then
      is_slow=1
      launch_screen_at=$(( SECONDS - launch_start ))
      local wait_start="$SECONDS"
      local waited=0
      local got_content=0
      local launch_failed=0
      local fail_reason=""
      local fail_crashes=""

      while [[ "$waited" -lt "$LAUNCH_TIMEOUT_SECONDS" ]]; do
        local remaining=$(( LAUNCH_TIMEOUT_SECONDS - waited ))
        if [[ "$waited" -gt 0 ]]; then
          local extra_elapsed=$(( SECONDS - wait_start ))
          local wall_remaining=$(( LAUNCH_TIMEOUT_SECONDS - extra_elapsed ))
          if [[ "$wall_remaining" -le 0 ]]; then
            break
          fi
          if [[ "$wall_remaining" -lt "$remaining" ]]; then
            remaining="$wall_remaining"
          fi
        fi
        local step=2
        if [[ "$remaining" -lt "$step" ]]; then
          step="$remaining"
        fi

        if ! wait_settle_while_alive "$step" "$pid"; then
          if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
            sleep "$CRASH_SETTLE_SECONDS"
          fi
          fail_crashes="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
          fail_reason="crashed while waiting for launch screen to clear (pid=${pid})"
          launch_failed=1
          break
        fi
        waited=$(( waited + step ))

        capture_and_inspect_shot "$udid" "$pid" "$marker" "$shot_stem" "$out_png"
        if [[ "$CAPTURE_STATUS" == "failed" ]]; then
          fail_reason="$CAPTURE_REASON"
          fail_crashes="$CAPTURE_CRASHES"
          launch_failed=1
          break
        elif [[ "$CAPTURE_STATUS" == "content" ]]; then
          content_at=$(( SECONDS - launch_start ))
          got_content=1
          break
        fi
      done

      if [[ "$launch_failed" -eq 1 ]]; then
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        echo "[${size}] FAIL ${filename}: ${fail_reason}" >&2
        printf 'FAIL\t%s\t%s\t%s\t0\n' "$filename" "$fail_reason" "$fail_crashes" >> "$result_file"
        continue
      fi

      if [[ "$got_content" -ne 1 ]]; then
        local final_elapsed=$(( SECONDS - launch_start ))
        local reason="still on the launch screen after ${final_elapsed}s"
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        echo "[${size}] FAIL ${filename}: ${reason}" >&2
        printf 'FAIL\t%s\t%s\t\t0\n' "$filename" "$reason" >> "$result_file"
        continue
      fi

      # Content appeared: wait the scene's normal settle time again and capture once more
      # so a half-loaded screen is never what gets saved.
      if ! wait_settle_while_alive "$scene_settle" "$pid"; then
        if [[ "$CRASH_SETTLE_SECONDS" != "0" ]]; then
          sleep "$CRASH_SETTLE_SECONDS"
        fi
        local crash_files
        crash_files="$(save_crash_logs "$pid" "$marker" "$shot_stem" "$OUT_DIR" "$APP_EXE_NAME")"
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        echo "[${size}] FAIL ${filename}: app crashed during post-launch-screen settle (pid=${pid})" >&2
        printf 'FAIL\t%s\tcrashed during post-launch-screen settle (pid=%s)\t%s\t0\n' "$filename" "$pid" "$crash_files" >> "$result_file"
        continue
      fi

      capture_and_inspect_shot "$udid" "$pid" "$marker" "$shot_stem" "$out_png"
      if [[ "$CAPTURE_STATUS" == "failed" ]]; then
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        echo "[${size}] FAIL ${filename}: ${CAPTURE_REASON}" >&2
        printf 'FAIL\t%s\t%s\t%s\t0\n' "$filename" "$CAPTURE_REASON" "$CAPTURE_CRASHES" >> "$result_file"
        continue
      elif [[ "$CAPTURE_STATUS" == "launch" ]]; then
        local final_elapsed=$(( SECONDS - launch_start ))
        local reason="still on the launch screen after ${final_elapsed}s"
        if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
        rm -f "$out_png"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        echo "[${size}] FAIL ${filename}: ${reason}" >&2
        printf 'FAIL\t%s\t%s\t\t0\n' "$filename" "$reason" >> "$result_file"
        continue
      fi
    fi

    if [[ -n "$ready_file" ]]; then rm -f "$ready_file"; fi
    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
    if [[ "$is_slow" -eq 1 ]]; then
      echo "[${size}] SLOW ${filename}: launch screen still showing at ${launch_screen_at}s, content after ${content_at}s"
    fi
    echo "[${size}] OK   ${filename}"
    printf 'PASS\t%s\t\t\t%s\n' "$filename" "$is_slow" >> "$result_file"
  done < "$shots_file"
}

# Partition the shot plan per device size and run all sizes in parallel
WORKER_PIDS=()
RESULT_FILES=()

while IFS='|' read -r size udid state dt_name; do
  dev_shots="${WORK_TMP}/shots-${size}.tsv"
  dev_results="${WORK_TMP}/results-${size}.tsv"

  # Sort each device's shots by (content_size, appearance, lang) to minimize
  # simctl ui switches while prioritizing standard-size light zh-Hans first
  # (so preview captures today-402x874-light-zh.png first).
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
rows.sort(key=lambda c: (0 if c[5] == "large" else 1, 0 if c[3] == "light" else 1, 0 if c[4] == "zh" else 1))
for cols in rows:
    print("\t".join(cols))
PY

  RESULT_FILES+=("$dev_results")
  run_device_worker "$size" "$udid" "$state" "$dt_name" "$dev_shots" "$dev_results" &
  WORKER_PIDS+=("$!")
done < "$PROVISIONED_FILE"

# Wait for all device workers
for wpid in ${WORKER_PIDS[@]+"${WORKER_PIDS[@]}"}; do
  wait "$wpid" || true
done

# Collect booted UDIDs recorded by workers so cleanup trap shuts them down
for sz in ${NEEDED_SIZES[@]+"${NEEDED_SIZES[@]}"}; do
  if [[ -f "${WORK_TMP}/booted-${sz}" ]]; then
    cat "${WORK_TMP}/booted-${sz}" >> "$BOOTED_UDIDS_FILE"
  fi
done

# Summarize results across all workers
python3 - "$BATCH" "$PLAN_FILE" "$OUT_DIR" ${RESULT_FILES[@]+"${RESULT_FILES[@]}"} <<'PY'
import os, sys

batch = sys.argv[1]
plan_path = sys.argv[2]
out_dir = sys.argv[3]
result_files = sys.argv[4:]

planned = []
with open(plan_path, "r", encoding="utf-8") as f:
    for line in f:
        if line.strip():
            planned.append(line.rstrip("\n").split("\t")[0])

if not planned:
    sys.exit(f"Error: screenshot plan is empty (batch={batch})")

results = {}
for rf in result_files:
    if not os.path.isfile(rf):
        continue
    with open(rf, "r", encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            cols = line.rstrip("\n").split("\t")
            while len(cols) < 5:
                cols.append("")
            status, fname, reason, crashes, slow_flag = cols[:5]
            results[fname] = (status, reason, crashes, slow_flag == "1")

def valid_png(path):
    if not os.path.isfile(path) or os.path.getsize(path) < 64:
        return False
    with open(path, "rb") as f:
        return f.read(8) == b"\x89PNG\r\n\x1a\n"

passed = []
failed = []
slow_count = 0
for fname in planned:
    out_path = os.path.join(out_dir, fname)
    if fname not in results:
        failed.append((fname, "worker exited before running scene", ""))
    else:
        status, reason, crashes, is_slow = results[fname]
        if status == "PASS" and valid_png(out_path):
            passed.append(fname)
            if is_slow:
                slow_count += 1
        else:
            failed.append((fname, reason or "image missing or invalid", crashes))

print("")
slow_label = "slow launch" if slow_count == 1 else "slow launches"
print(
    f"UI screenshots summary (batch={batch}): {len(passed)}/{len(planned)} succeeded, "
    f"{len(failed)} failed, {slow_count} {slow_label}"
)
if failed or len(passed) != len(planned):
    print("Failed scenes:", file=sys.stderr)
    for fname, reason, crashes in failed:
        extra = f" [crash logs: {crashes}]" if crashes else ""
        print(f"  - {fname}: {reason}{extra}", file=sys.stderr)
    sys.exit(1)
PY
