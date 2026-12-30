#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=pins.env
source "$SCRIPT_DIR/pins.env"

REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
  cat <<EOF
Usage: $(basename "$0") <xcodegen-bin>

Verifies App/Mobile/Resources/InfoPlist.xcstrings, runs XcodeGen in App/ using
App/project.yml, and verifies the generated Info.plists and project.pbxproj for
OpenBean Private.
EOF
}

if [[ $# -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  usage
  exit 0
fi

if [[ $# -ne 1 ]]; then
  echo "Error: expected <xcodegen-bin>." >&2
  usage >&2
  exit 2
fi

XCODEGEN_BIN="$1"
if [[ ! -x "$XCODEGEN_BIN" ]]; then
  echo "Error: xcodegen binary is not executable: ${XCODEGEN_BIN}" >&2
  exit 1
fi

APP_DIR="${REPO_ROOT}/App"
XCSTRINGS_PATH="${APP_DIR}/Mobile/Resources/InfoPlist.xcstrings"

if [[ ! -f "$XCSTRINGS_PATH" ]]; then
  echo "Error: InfoPlist.xcstrings not found at ${XCSTRINGS_PATH}" >&2
  exit 1
fi

# 1. Verify localized InfoPlist.xcstrings (display name in en and zh-Hans, no local network prompt)
APP_DISPLAY_NAME="$APP_DISPLAY_NAME" python3 - "$XCSTRINGS_PATH" <<'PY'
import json, os, re, sys

path = sys.argv[1]
display_name = os.environ["APP_DISPLAY_NAME"]

with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)

strings = data.get("strings")
assert isinstance(strings, dict), "InfoPlist.xcstrings missing 'strings' object"
assert "NSLocalNetworkUsageDescription" not in strings, (
    "forbidden NSLocalNetworkUsageDescription present in InfoPlist.xcstrings"
)

display_entry = strings.get("CFBundleDisplayName")
assert isinstance(display_entry, dict), "missing CFBundleDisplayName in InfoPlist.xcstrings"
locs = display_entry.get("localizations")
assert isinstance(locs, dict), "missing localizations for CFBundleDisplayName"
for lang in ("en", "zh-Hans"):
    val = ((locs.get(lang) or {}).get("stringUnit") or {}).get("value")
    assert val == display_name, (
        f"InfoPlist.xcstrings CFBundleDisplayName[{lang}]={val!r}, expected {display_name!r}"
    )

stale_name = re.compile(r"OpenBean(?! Private)")
for key in ("NSBluetoothAlwaysUsageDescription", "NSSpeechRecognitionUsageDescription"):
    entry = strings.get(key)
    assert isinstance(entry, dict), f"missing {key} in InfoPlist.xcstrings"
    for lang in ("en", "zh-Hans"):
        val = (((entry.get("localizations") or {}).get(lang) or {}).get("stringUnit") or {}).get("value")
        assert isinstance(val, str) and val.strip(), f"missing {key}[{lang}] in InfoPlist.xcstrings"
        assert not stale_name.search(val), f"unbranded 'OpenBean' in {key}[{lang}]: {val!r}"
PY
echo "[ok] Verified InfoPlist.xcstrings (${APP_DISPLAY_NAME}, no NSLocalNetworkUsageDescription)"

# 2. Ensure bundled models exist and no Wi-Fi entitlements files remain
if [[ ! -d "${APP_DIR}/Models" ]]; then
  echo "Error: App/Models directory missing. Run Privacy/fetch-deps.sh before XcodeGen." >&2
  exit 1
fi

for ent in "${APP_DIR}/Mobile/OpenBeanMobile.entitlements" "${APP_DIR}/OpenBeanMobile.entitlements"; do
  if [[ -e "$ent" ]]; then
    echo "Error: forbidden entitlements file present: ${ent}" >&2
    exit 1
  fi
done

# Remove any previously generated plists so XcodeGen generates them cleanly from App/project.yml
rm -f "${APP_DIR}/Mobile/Info.plist" "${APP_DIR}/LiveActivity/Info.plist"

# 3. Generate Xcode project from App/project.yml
(cd "$APP_DIR" && "$XCODEGEN_BIN" generate --spec project.yml)

# 4. Verify generated Info.plists and project.pbxproj
APP_DISPLAY_NAME="$APP_DISPLAY_NAME" \
BG_PROCESSING_ID="$BG_PROCESSING_ID" \
python3 - "$APP_DIR" <<'PY'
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
assert not os.path.exists(os.path.join(app_dir, "OpenBeanMobile.entitlements"))

with open(pbxproj_path, "r", encoding="utf-8") as f:
    pbx = f.read()
for forbidden in ("OpenBeanMobile.entitlements", "com.upthos", "ZHPS34Z8M9", "dev.personal"):
    assert forbidden not in pbx, f"forbidden token in project.pbxproj: {forbidden}"
PY
echo "[ok] Generated Xcode project and verified generated Info.plists and project.pbxproj"
