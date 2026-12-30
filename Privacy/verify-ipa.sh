#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=pins.env
source "$SCRIPT_DIR/pins.env"

if [[ $# -ne 1 ]]; then
  echo "Usage: $(basename "$0") <path-to-OpenBean-Private.ipa>" >&2
  exit 2
fi

IPA_PATH="$1"
if [[ ! -f "$IPA_PATH" ]]; then
  echo "Error: IPA not found: ${IPA_PATH}" >&2
  exit 1
fi

APP_BUNDLE_ID="$APP_BUNDLE_ID" \
LIVE_ACTIVITY_BUNDLE_ID="$LIVE_ACTIVITY_BUNDLE_ID" \
BG_PROCESSING_ID="$BG_PROCESSING_ID" \
APP_DISPLAY_NAME="$APP_DISPLAY_NAME" \
SENSEVOICE_MODEL_RELPATH="$SENSEVOICE_MODEL_RELPATH" \
SENSEVOICE_MODEL_SHA256="$SENSEVOICE_MODEL_SHA256" \
SENSEVOICE_TOKENS_RELPATH="$SENSEVOICE_TOKENS_RELPATH" \
SENSEVOICE_TOKENS_SHA256="$SENSEVOICE_TOKENS_SHA256" \
VAD_MODEL_RELPATH="$VAD_MODEL_RELPATH" \
VAD_MODEL_SHA256="$VAD_MODEL_SHA256" \
SPEAKER_MODEL_RELPATH="$SPEAKER_MODEL_RELPATH" \
SPEAKER_MODEL_SHA256="$SPEAKER_MODEL_SHA256" \
python3 - "$IPA_PATH" <<'PY'
import hashlib
import os
import plistlib
import re
import sys
import zipfile

ipa_path = sys.argv[1]

app_bundle_id = os.environ["APP_BUNDLE_ID"]
ext_bundle_id = os.environ["LIVE_ACTIVITY_BUNDLE_ID"]
bg_processing_id = os.environ["BG_PROCESSING_ID"]
display_name = os.environ["APP_DISPLAY_NAME"]

expected_models = {
    os.environ["SENSEVOICE_MODEL_RELPATH"]: os.environ["SENSEVOICE_MODEL_SHA256"],
    os.environ["SENSEVOICE_TOKENS_RELPATH"]: os.environ["SENSEVOICE_TOKENS_SHA256"],
    os.environ["VAD_MODEL_RELPATH"]: os.environ["VAD_MODEL_SHA256"],
    os.environ["SPEAKER_MODEL_RELPATH"]: os.environ["SPEAKER_MODEL_SHA256"],
}

errors = []


def fail(msg):
    errors.append(msg)


def parse_strings(raw: bytes, label: str) -> dict:
    try:
        parsed = plistlib.loads(raw)
        if isinstance(parsed, dict):
            return parsed
    except Exception:
        pass

    text = None
    for enc in ("utf-16", "utf-8-sig", "utf-8"):
        try:
            text = raw.decode(enc)
            break
        except UnicodeDecodeError:
            continue
    if text is None:
        fail(f"Could not decode {label}")
        return {}

    result = {}
    for m in re.finditer(r'"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;', text):
        k = bytes(m.group(1), "utf-8").decode("unicode_escape")
        v = bytes(m.group(2), "utf-8").decode("unicode_escape")
        result[k] = v
    return result


def collect_strings(obj):
    if isinstance(obj, str):
        yield obj
    elif isinstance(obj, dict):
        for k, v in obj.items():
            yield str(k)
            yield from collect_strings(v)
    elif isinstance(obj, list):
        for item in obj:
            yield from collect_strings(item)


with zipfile.ZipFile(ipa_path, "r") as zf:
    bad = zf.testzip()
    if bad is not None:
        fail(f"Corrupt zip entry: {bad}")

    names = set(zf.namelist())
    app_prefix = "Payload/OpenBean.app/"
    ext_prefix = f"{app_prefix}PlugIns/OpenBeanLiveActivity.appex/"

    # 1. Executables exist, are non-empty, and are executable
    for exe in (f"{app_prefix}OpenBean", f"{ext_prefix}OpenBeanLiveActivity"):
        if exe not in names:
            fail(f"Missing executable: {exe}")
        else:
            info = zf.getinfo(exe)
            if info.file_size == 0:
                fail(f"Empty executable: {exe}")
            unix_mode = (info.external_attr >> 16) & 0o777
            if unix_mode != 0 and (unix_mode & 0o111) == 0:
                fail(f"Executable lacks execute bit: {exe} (mode {oct(unix_mode)})")

    # 2. App Info.plist checks
    app_plist_path = f"{app_prefix}Info.plist"
    if app_plist_path not in names:
        fail(f"Missing {app_plist_path}")
    else:
        app_plist = plistlib.loads(zf.read(app_plist_path))
        if app_plist.get("CFBundleIdentifier") != app_bundle_id:
            fail(f"App CFBundleIdentifier={app_plist.get('CFBundleIdentifier')!r}, expected {app_bundle_id!r}")
        if app_plist.get("CFBundleDisplayName") != display_name:
            fail(f"App CFBundleDisplayName={app_plist.get('CFBundleDisplayName')!r}, expected {display_name!r}")
        if app_plist.get("BGTaskSchedulerPermittedIdentifiers") != [bg_processing_id]:
            fail(
                f"BGTaskSchedulerPermittedIdentifiers={app_plist.get('BGTaskSchedulerPermittedIdentifiers')!r}, "
                f"expected {[bg_processing_id]!r}"
            )
        bg_modes = set(app_plist.get("UIBackgroundModes") or [])
        for mode in ("bluetooth-central", "audio", "processing"):
            if mode not in bg_modes:
                fail(f"Missing UIBackgroundModes entry: {mode}")
        if not app_plist.get("NSBluetoothAlwaysUsageDescription"):
            fail("Missing NSBluetoothAlwaysUsageDescription in app Info.plist")
        for forbidden_key in ("NSAppTransportSecurity", "NSLocalNetworkUsageDescription", "NSBonjourServices"):
            if forbidden_key in app_plist:
                fail(f"Forbidden key present in app Info.plist: {forbidden_key}")
        for s in collect_strings(app_plist):
            for bad_tok in ("com.upthos", "ZHPS34Z8M9", "dev.personal"):
                if bad_tok in s:
                    fail(f"Forbidden identifier {bad_tok!r} found in app Info.plist")

    # 3. Live Activity extension Info.plist checks
    ext_plist_path = f"{ext_prefix}Info.plist"
    if ext_plist_path not in names:
        fail(f"Missing {ext_plist_path}")
    else:
        ext_plist = plistlib.loads(zf.read(ext_plist_path))
        if ext_plist.get("CFBundleIdentifier") != ext_bundle_id:
            fail(f"Extension CFBundleIdentifier={ext_plist.get('CFBundleIdentifier')!r}, expected {ext_bundle_id!r}")
        if display_name not in str(ext_plist.get("CFBundleDisplayName", "")):
            fail(f"Extension CFBundleDisplayName={ext_plist.get('CFBundleDisplayName')!r} does not contain {display_name!r}")
        ext_point = (ext_plist.get("NSExtension") or {}).get("NSExtensionPointIdentifier")
        if ext_point != "com.apple.widgetkit-extension":
            fail(f"Extension NSExtensionPointIdentifier={ext_point!r}")
        for forbidden_key in ("NSAppTransportSecurity", "NSLocalNetworkUsageDescription", "NSBonjourServices"):
            if forbidden_key in ext_plist:
                fail(f"Forbidden key present in extension Info.plist: {forbidden_key}")
        for s in collect_strings(ext_plist):
            for bad_tok in ("com.upthos", "ZHPS34Z8M9", "dev.personal"):
                if bad_tok in s:
                    fail(f"Forbidden identifier {bad_tok!r} found in extension Info.plist")

    # 4. Localized InfoPlist checks (.loctable and/or *.lproj/InfoPlist.strings)
    found_langs = set()
    loc_sources = []

    loctable_path = f"{app_prefix}InfoPlist.loctable"
    if loctable_path in names:
        loctable = plistlib.loads(zf.read(loctable_path))
        if not isinstance(loctable, dict):
            fail(f"Unexpected root type in {loctable_path}")
        else:
            for lang, table in sorted(loctable.items()):
                if not isinstance(table, dict):
                    continue
                found_langs.add(lang)
                loc_sources.append(f"loctable:{lang}")
                if table.get("CFBundleDisplayName") != display_name:
                    fail(
                        f"{loctable_path}[{lang}] CFBundleDisplayName={table.get('CFBundleDisplayName')!r}, "
                        f"expected {display_name!r}"
                    )
                if "NSLocalNetworkUsageDescription" in table:
                    fail(f"Forbidden NSLocalNetworkUsageDescription present in {loctable_path}[{lang}]")
                if not table.get("NSBluetoothAlwaysUsageDescription"):
                    fail(f"Missing NSBluetoothAlwaysUsageDescription in {loctable_path}[{lang}]")

    lproj_strings = sorted(
        n for n in names
        if n.startswith(app_prefix) and n.endswith(".lproj/InfoPlist.strings") and n.count("/") == 3
    )
    for loc_path in lproj_strings:
        lang = loc_path.split("/")[2][:-len(".lproj")]
        found_langs.add(lang)
        loc_sources.append(f"{lang}.lproj")
        parsed = parse_strings(zf.read(loc_path), loc_path)
        if parsed.get("CFBundleDisplayName") != display_name:
            fail(f"{loc_path} CFBundleDisplayName={parsed.get('CFBundleDisplayName')!r}, expected {display_name!r}")
        if "NSLocalNetworkUsageDescription" in parsed:
            fail(f"Forbidden NSLocalNetworkUsageDescription present in {loc_path}")
        if not parsed.get("NSBluetoothAlwaysUsageDescription"):
            fail(f"Missing NSBluetoothAlwaysUsageDescription in {loc_path}")

    for req_lang in ("en", "zh-Hans"):
        if req_lang not in found_langs:
            fail(f"Missing localized InfoPlist entries for language: {req_lang}")

    # 5. Unsigned / no provisioning / no Wi-Fi entitlements
    for name in sorted(names):
        if name.endswith(".entitlements"):
            fail(f"Entitlements file bundled in IPA: {name}")
        if name.endswith("embedded.mobileprovision"):
            fail(f"Provisioning profile bundled in IPA: {name}")
        if "/_CodeSignature/" in name:
            fail(f"Code signature found in unsigned IPA: {name}")

    for exe in (f"{app_prefix}OpenBean", f"{ext_prefix}OpenBeanLiveActivity"):
        if exe in names:
            raw_bin = zf.read(exe)
            for ent in (
                b"com.apple.developer.networking.HotspotConfiguration",
                b"com.apple.developer.networking.wifi-info",
            ):
                if ent in raw_bin:
                    fail(f"Forbidden Wi-Fi entitlement string {ent.decode()!r} found in {exe}")

    # 6. Bundled read-only Models/ exact set & SHA-256 verification
    models_prefix = f"{app_prefix}Models/"
    actual_models = {}
    for name in sorted(names):
        if not name.startswith(models_prefix) or name.endswith("/"):
            continue
        rel = name[len(models_prefix):]
        h = hashlib.sha256()
        with zf.open(name, "r") as mf:
            for chunk in iter(lambda: mf.read(1048576), b""):
                h.update(chunk)
        actual_models[rel] = h.hexdigest()

    missing = sorted(set(expected_models) - set(actual_models))
    extra = sorted(set(actual_models) - set(expected_models))
    if missing:
        fail(f"Missing bundled model files: {missing}")
    if extra:
        fail(f"Unexpected files under Models/: {extra}")
    for rel, exp_sha in sorted(expected_models.items()):
        got_sha = actual_models.get(rel)
        if got_sha is not None and got_sha != exp_sha:
            fail(f"Checksum mismatch for Models/{rel}: got {got_sha}, expected {exp_sha}")

if errors:
    print("IPA verification FAILED:", file=sys.stderr)
    for err in errors:
        print(f"  - {err}", file=sys.stderr)
    sys.exit(1)

print(f"[ok] Verified {ipa_path}:")
print(f"  App ID:          {app_bundle_id}")
print(f"  Extension ID:    {ext_bundle_id}")
print(f"  BGTask ID:       {bg_processing_id}")
print(f"  Display name:    {display_name} (Info.plist + {', '.join(loc_sources)})")
print(f"  Bundled models:  {len(expected_models)} files matched pinned SHA-256")
print("  Network/signing: no ATS, no local network permission, no Wi-Fi entitlements, unsigned")
PY
