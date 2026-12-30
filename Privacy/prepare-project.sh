#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=pins.env
source "$SCRIPT_DIR/pins.env"

REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
UPSTREAM_DIR=""
XCODEGEN_BIN=""
GENERATE_ONLY=0

usage() {
  cat <<EOF
Usage: $(basename "$0") --upstream <upstream-checkout-dir> [--repo-root <repo-root>] [--xcodegen <xcodegen-bin>] [--generate-only]

Applies the pinned guard and Privacy patches onto a clean upstream OpenBean checkout,
installs Privacy/project.yml, strips stale plists and Wi-Fi entitlements, updates
InfoPlist.xcstrings for OpenBean Private, and optionally runs XcodeGen and validates
the generated plists. Pass --generate-only to run only the XcodeGen and plist check step.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-root)
      REPO_ROOT="$2"
      shift 2
      ;;
    --upstream)
      UPSTREAM_DIR="$2"
      shift 2
      ;;
    --xcodegen)
      XCODEGEN_BIN="$2"
      shift 2
      ;;
    --generate-only)
      GENERATE_ONLY=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$UPSTREAM_DIR" ]]; then
  echo "Error: --upstream is required." >&2
  usage >&2
  exit 2
fi

if [[ "$GENERATE_ONLY" -eq 1 && -z "$XCODEGEN_BIN" ]]; then
  echo "Error: --generate-only requires --xcodegen <xcodegen-bin>." >&2
  exit 2
fi

REPO_ROOT="$(cd "$REPO_ROOT" && pwd)"
UPSTREAM_DIR="$(cd "$UPSTREAM_DIR" && pwd)"

if [[ "$GENERATE_ONLY" -eq 0 ]]; then
  # 1. Verify pinned upstream commit
  ACTUAL_COMMIT="$(git -C "$UPSTREAM_DIR" rev-parse HEAD)"
  if [[ "$ACTUAL_COMMIT" != "$UPSTREAM_COMMIT" ]]; then
    echo "Error: upstream checkout HEAD mismatch." >&2
    echo "  expected: ${UPSTREAM_COMMIT}" >&2
    echo "  actual:   ${ACTUAL_COMMIT}" >&2
    exit 1
  fi
  echo "[ok] Upstream checkout pinned at ${ACTUAL_COMMIT}"

  # 2. Apply guard patch and Privacy patches to upstream checkout root
  PATCHES=(
    "${REPO_ROOT}/patches/guard-ios27-fm-classify.patch"
    "${REPO_ROOT}/Privacy/app.patch"
    "${REPO_ROOT}/Privacy/storage.patch"
    "${REPO_ROOT}/Privacy/cloud.patch"
    "${REPO_ROOT}/Privacy/tests.patch"
  )

  for patch in "${PATCHES[@]}"; do
    if [[ ! -f "$patch" ]]; then
      echo "Error: required patch not found: ${patch}" >&2
      exit 1
    fi
  done

  for patch in "${PATCHES[@]}"; do
    echo "[apply] ${patch}"
    git -C "$UPSTREAM_DIR" apply --whitespace=nowarn "$patch"
  done

  # 3. Replace App/project.yml with independent privacy iPhone-only spec
  cp "${SCRIPT_DIR}/project.yml" "${UPSTREAM_DIR}/App/project.yml"
  echo "[ok] Installed Privacy/project.yml -> App/project.yml"

  # 4. Remove upstream generated plists and Wi-Fi entitlements so XcodeGen creates clean plists
  rm -f \
    "${UPSTREAM_DIR}/App/Mobile/Info.plist" \
    "${UPSTREAM_DIR}/App/LiveActivity/Info.plist" \
    "${UPSTREAM_DIR}/App/Mobile/OpenBeanMobile.entitlements" \
    "${UPSTREAM_DIR}/App/OpenBeanMobile.entitlements"
  echo "[ok] Removed stale upstream plists and Wi-Fi entitlements"

  # 5. Update localized InfoPlist.xcstrings for OpenBean Private and remove local network permission
  XCSTRINGS_PATH="${UPSTREAM_DIR}/App/Mobile/Resources/InfoPlist.xcstrings"
  if [[ ! -f "$XCSTRINGS_PATH" ]]; then
    echo "Error: InfoPlist.xcstrings not found at ${XCSTRINGS_PATH}" >&2
    exit 1
  fi

  APP_DISPLAY_NAME="$APP_DISPLAY_NAME" python3 - "$XCSTRINGS_PATH" <<'PY'
import json, os, re, sys

path = sys.argv[1]
display_name = os.environ["APP_DISPLAY_NAME"]

with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)

strings = data.setdefault("strings", {})

# Remove local network permission string completely
strings.pop("NSLocalNetworkUsageDescription", None)

# Ensure localized display name is OpenBean Private in en and zh-Hans
display_entry = strings.setdefault("CFBundleDisplayName", {
    "comment": "Bundle display name",
    "extractionState": "manual",
    "localizations": {},
})
locs = display_entry.setdefault("localizations", {})
for lang in ("en", "zh-Hans"):
    locs[lang] = {
        "stringUnit": {
            "state": "translated",
            "value": display_name,
        }
    }

# Update app name in remaining permission prompts without doubling "Private"
pattern = re.compile(r"OpenBean(?! Private)")
for key in ("NSBluetoothAlwaysUsageDescription", "NSSpeechRecognitionUsageDescription"):
    entry = strings.get(key)
    if not isinstance(entry, dict):
        continue
    for loc_data in entry.get("localizations", {}).values():
        unit = loc_data.get("stringUnit")
        if isinstance(unit, dict) and isinstance(unit.get("value"), str):
            unit["value"] = pattern.sub(display_name, unit["value"])

with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")

# Post-write sanity check
assert "NSLocalNetworkUsageDescription" not in strings
for lang in ("en", "zh-Hans"):
    assert strings["CFBundleDisplayName"]["localizations"][lang]["stringUnit"]["value"] == display_name
PY
  echo "[ok] Updated InfoPlist.xcstrings (${APP_DISPLAY_NAME}, removed NSLocalNetworkUsageDescription)"
fi

# 6. Optional XcodeGen generation + generated plist validation
if [[ -n "$XCODEGEN_BIN" ]]; then
  if [[ ! -x "$XCODEGEN_BIN" ]]; then
    echo "Error: xcodegen binary is not executable: ${XCODEGEN_BIN}" >&2
    exit 1
  fi
  if [[ ! -d "${UPSTREAM_DIR}/App/Models" ]]; then
    echo "Error: App/Models directory missing. Run Privacy/fetch-deps.sh before XcodeGen." >&2
    exit 1
  fi
  (cd "${UPSTREAM_DIR}/App" && "$XCODEGEN_BIN" generate --spec project.yml)

  APP_DISPLAY_NAME="$APP_DISPLAY_NAME" \
  BG_PROCESSING_ID="$BG_PROCESSING_ID" \
  python3 - "${UPSTREAM_DIR}/App" <<'PY'
import os, plistlib, sys

app_dir = sys.argv[1]
display_name = os.environ["APP_DISPLAY_NAME"]
bg_id = os.environ["BG_PROCESSING_ID"]

mobile_plist_path = os.path.join(app_dir, "Mobile", "Info.plist")
ext_plist_path = os.path.join(app_dir, "LiveActivity", "Info.plist")
pbxproj_path = os.path.join(app_dir, "OpenBean.xcodeproj", "project.pbxproj")

with open(mobile_plist_path, "rb") as f:
    mobile = plistlib.load(f)
with open(ext_plist_path, "rb") as f:
    ext = plistlib.load(f)

assert mobile.get("CFBundleDisplayName") == display_name, f"unexpected mobile display name: {mobile.get('CFBundleDisplayName')}"
assert mobile.get("BGTaskSchedulerPermittedIdentifiers") == [bg_id], f"unexpected BGTask IDs: {mobile.get('BGTaskSchedulerPermittedIdentifiers')}"
bg_modes = set(mobile.get("UIBackgroundModes") or [])
for mode in ("bluetooth-central", "audio", "processing"):
    assert mode in bg_modes, f"missing UIBackgroundModes entry: {mode}"
assert mobile.get("NSBluetoothAlwaysUsageDescription"), "missing NSBluetoothAlwaysUsageDescription"
for forbidden in ("NSAppTransportSecurity", "NSLocalNetworkUsageDescription", "NSBonjourServices"):
    assert forbidden not in mobile, f"forbidden key in Mobile/Info.plist: {forbidden}"
    assert forbidden not in ext, f"forbidden key in LiveActivity/Info.plist: {forbidden}"

assert ext.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension"
assert not os.path.exists(os.path.join(app_dir, "Mobile", "OpenBeanMobile.entitlements"))

with open(pbxproj_path, "r", encoding="utf-8") as f:
    pbx = f.read()
for forbidden in ("OpenBeanMobile.entitlements", "com.upthos", "ZHPS34Z8M9", "dev.personal"):
    assert forbidden not in pbx, f"forbidden token in project.pbxproj: {forbidden}"
PY
  echo "[ok] Generated Xcode project and verified generated Info.plists"
fi
