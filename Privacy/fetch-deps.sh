#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=pins.env
source "$SCRIPT_DIR/pins.env"

ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
XCODEGEN_DIR=""
CACHE_DIR=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [--root <repo-root>] [--xcodegen-dir <dir>] [--cache-dir <dir>]

Downloads and SHA-256-verifies pinned iOS static frameworks, bundled offline models,
and optionally XcodeGen ${XCODEGEN_VERSION} before extraction or installation.
Defaults to the repository root (${ROOT}). When --cache-dir is set, downloaded
archives are persisted there and re-verified by SHA-256 on every run.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root)
      if [[ $# -lt 2 ]]; then
        echo "Error: --root requires a directory argument." >&2
        usage >&2
        exit 2
      fi
      ROOT="$2"
      shift 2
      ;;
    --xcodegen-dir)
      if [[ $# -lt 2 ]]; then
        echo "Error: --xcodegen-dir requires a directory argument." >&2
        usage >&2
        exit 2
      fi
      XCODEGEN_DIR="$2"
      shift 2
      ;;
    --cache-dir)
      if [[ $# -lt 2 ]]; then
        echo "Error: --cache-dir requires a directory argument." >&2
        usage >&2
        exit 2
      fi
      CACHE_DIR="$2"
      shift 2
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

mkdir -p "$ROOT"
ROOT="$(cd "$ROOT" && pwd)"

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    python3 -c 'import hashlib, sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb"); [h.update(c) for c in iter(lambda: f.read(1048576), b"")]; print(h.hexdigest())' "$1"
  fi
}

verify_sha256() {
  local file="$1"
  local expected="$2"
  local label="$3"
  local actual
  actual="$(sha256_file "$file")"
  if [[ "$actual" != "$expected" ]]; then
    echo "SHA-256 mismatch for ${label}:" >&2
    echo "  expected: ${expected}" >&2
    echo "  actual:   ${actual}" >&2
    return 1
  fi
}

download_verified_file() {
  local url="$1"
  local expected="$2"
  local dest="$3"
  local label="$4"

  mkdir -p "$(dirname "$dest")"
  if [[ -f "$dest" ]]; then
    if verify_sha256 "$dest" "$expected" "$label" 2>/dev/null; then
      echo "[ok] ${label} already present and verified"
      return 0
    fi
    echo "[warn] ${label} checksum mismatch on disk; re-downloading"
    rm -f "$dest"
  fi

  local tmp="${dest}.part.$$"
  rm -f "$tmp"
  echo "[fetch] ${label}"
  curl --fail --location --silent --show-error \
    --retry 3 --retry-delay 2 --proto '=https' --tlsv1.2 \
    -o "$tmp" "$url"
  if ! verify_sha256 "$tmp" "$expected" "$label"; then
    rm -f "$tmp"
    return 1
  fi
  mv -f "$tmp" "$dest"
  echo "[ok] ${label} verified (${expected})"
}

extract_zip() {
  local archive="$1"
  local dest="$2"
  mkdir -p "$dest"
  if command -v unzip >/dev/null 2>&1; then
    unzip -q "$archive" -d "$dest"
  else
    python3 - "$archive" "$dest" <<'PY'
import os, stat, sys, zipfile
archive, dest = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(archive, "r") as zf:
    for info in zf.infolist():
        target = os.path.join(dest, info.filename)
        mode = info.external_attr >> 16
        if stat.S_ISLNK(mode):
            os.makedirs(os.path.dirname(target), exist_ok=True)
            if os.path.lexists(target):
                os.unlink(target)
            os.symlink(zf.read(info).decode("utf-8"), target)
        elif info.is_dir():
            os.makedirs(target, exist_ok=True)
        else:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with zf.open(info, "r") as src, open(target, "wb") as dst:
                dst.write(src.read())
            if mode & 0o777:
                os.chmod(target, mode & 0o777)
PY
  fi
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ARCHIVE_DIR="$TMP_DIR"
if [[ -n "$CACHE_DIR" ]]; then
  mkdir -p "$CACHE_DIR"
  CACHE_DIR="$(cd "$CACHE_DIR" && pwd)"
  ARCHIVE_DIR="$CACHE_DIR"
fi

# 1. Optional pinned XcodeGen
if [[ -n "$XCODEGEN_DIR" ]]; then
  mkdir -p "$XCODEGEN_DIR"
  XCODEGEN_DIR="$(cd "$XCODEGEN_DIR" && pwd)"
  XCODEGEN_STAMP="${XCODEGEN_DIR}/.xcodegen-${XCODEGEN_VERSION}.sha256"
  XCODEGEN_ARCHIVE="${ARCHIVE_DIR}/xcodegen-${XCODEGEN_VERSION}.zip"
  if [[ -n "$CACHE_DIR" ]]; then
    download_verified_file "$XCODEGEN_URL" "$XCODEGEN_SHA256" "$XCODEGEN_ARCHIVE" "XcodeGen ${XCODEGEN_VERSION}"
  fi
  if [[ -x "${XCODEGEN_DIR}/xcodegen/bin/xcodegen" && -f "$XCODEGEN_STAMP" && "$(cat "$XCODEGEN_STAMP")" == "$XCODEGEN_SHA256" ]]; then
    echo "[ok] XcodeGen ${XCODEGEN_VERSION} already installed and verified"
  else
    if [[ -z "$CACHE_DIR" ]]; then
      download_verified_file "$XCODEGEN_URL" "$XCODEGEN_SHA256" "$XCODEGEN_ARCHIVE" "XcodeGen ${XCODEGEN_VERSION}"
    fi
    extract_zip "$XCODEGEN_ARCHIVE" "${TMP_DIR}/xcodegen-extract"
    rm -rf "${XCODEGEN_DIR}/xcodegen"
    mv "${TMP_DIR}/xcodegen-extract/xcodegen" "${XCODEGEN_DIR}/xcodegen"
    chmod +x "${XCODEGEN_DIR}/xcodegen/bin/xcodegen"
    printf '%s\n' "$XCODEGEN_SHA256" > "$XCODEGEN_STAMP"
    echo "[ok] XcodeGen ${XCODEGEN_VERSION} extracted to ${XCODEGEN_DIR}/xcodegen"
  fi
fi

# 2. Pinned iOS static xcframeworks (sherpa-onnx + onnxruntime)
VENDOR_DIR="${ROOT}/Vendor/sherpa-onnx-${SHERPA_VERSION}-ios-static"
mkdir -p "$VENDOR_DIR"

SHERPA_STAMP="${VENDOR_DIR}/.sherpa-onnx.sha256"
SHERPA_ARCHIVE="${ARCHIVE_DIR}/sherpa-onnx-${SHERPA_VERSION}-ios-static.xcframework.zip"
if [[ -n "$CACHE_DIR" ]]; then
  download_verified_file "$SHERPA_IOS_URL" "$SHERPA_IOS_SHA256" "$SHERPA_ARCHIVE" "sherpa-onnx ${SHERPA_VERSION} iOS static xcframework"
fi
if [[ -f "${VENDOR_DIR}/sherpa-onnx.xcframework/ios-arm64/SherpaOnnxC.framework/SherpaOnnxC" \
   && -f "${VENDOR_DIR}/sherpa-onnx.xcframework/ios-arm64_x86_64-simulator/SherpaOnnxC.framework/SherpaOnnxC" \
   && -f "$SHERPA_STAMP" && "$(cat "$SHERPA_STAMP")" == "$SHERPA_IOS_SHA256" ]]; then
  echo "[ok] sherpa-onnx ${SHERPA_VERSION} iOS xcframework already present and verified"
else
  if [[ -z "$CACHE_DIR" ]]; then
    download_verified_file "$SHERPA_IOS_URL" "$SHERPA_IOS_SHA256" "$SHERPA_ARCHIVE" "sherpa-onnx ${SHERPA_VERSION} iOS static xcframework"
  fi
  extract_zip "$SHERPA_ARCHIVE" "${TMP_DIR}/sherpa-extract"
  SHERPA_XC="$(find "${TMP_DIR}/sherpa-extract" -maxdepth 3 -name 'sherpa-onnx.xcframework' -print -quit)"
  if [[ -z "$SHERPA_XC" ]]; then
    echo "Error: sherpa-onnx.xcframework not found in verified archive." >&2
    exit 1
  fi
  rm -rf "${VENDOR_DIR}/sherpa-onnx.xcframework"
  mv "$SHERPA_XC" "${VENDOR_DIR}/sherpa-onnx.xcframework"
  printf '%s\n' "$SHERPA_IOS_SHA256" > "$SHERPA_STAMP"
  echo "[ok] sherpa-onnx.xcframework ready"
fi

ORT_STAMP="${VENDOR_DIR}/.onnxruntime.sha256"
ORT_ARCHIVE="${ARCHIVE_DIR}/onnxruntime-ios-static-xcframework-${ORT_VERSION}.xcframework.zip"
if [[ -n "$CACHE_DIR" ]]; then
  download_verified_file "$ORT_IOS_URL" "$ORT_IOS_SHA256" "$ORT_ARCHIVE" "onnxruntime ${ORT_VERSION} iOS static xcframework"
fi
if [[ -f "${VENDOR_DIR}/onnxruntime.xcframework/ios-arm64/onnxruntime.framework/onnxruntime" \
   && -f "${VENDOR_DIR}/onnxruntime.xcframework/ios-arm64_x86_64-simulator/onnxruntime.framework/onnxruntime" \
   && -f "$ORT_STAMP" && "$(cat "$ORT_STAMP")" == "$ORT_IOS_SHA256" ]]; then
  echo "[ok] onnxruntime ${ORT_VERSION} iOS xcframework already present and verified"
else
  if [[ -z "$CACHE_DIR" ]]; then
    download_verified_file "$ORT_IOS_URL" "$ORT_IOS_SHA256" "$ORT_ARCHIVE" "onnxruntime ${ORT_VERSION} iOS static xcframework"
  fi
  extract_zip "$ORT_ARCHIVE" "${TMP_DIR}/ort-extract"
  ORT_XC="$(find "${TMP_DIR}/ort-extract" -maxdepth 3 -name 'onnxruntime.xcframework' -print -quit)"
  if [[ -z "$ORT_XC" ]]; then
    echo "Error: onnxruntime.xcframework not found in verified archive." >&2
    exit 1
  fi
  rm -rf "${VENDOR_DIR}/onnxruntime.xcframework"
  mv "$ORT_XC" "${VENDOR_DIR}/onnxruntime.xcframework"
  printf '%s\n' "$ORT_IOS_SHA256" > "$ORT_STAMP"
  echo "[ok] onnxruntime.xcframework ready"
fi

ln -sfn "sherpa-onnx-${SHERPA_VERSION}-ios-static" "${ROOT}/Vendor/sherpa-onnx-ios"

# 3. Bundled read-only offline models under App/Models/
MODELS_DIR="${ROOT}/App/Models"
mkdir -p "${MODELS_DIR}/sensevoice" "${MODELS_DIR}/vad" "${MODELS_DIR}/speaker"

download_verified_file "$SENSEVOICE_MODEL_URL" "$SENSEVOICE_MODEL_SHA256" "${MODELS_DIR}/${SENSEVOICE_MODEL_RELPATH}" "Models/${SENSEVOICE_MODEL_RELPATH}"
download_verified_file "$SENSEVOICE_TOKENS_URL" "$SENSEVOICE_TOKENS_SHA256" "${MODELS_DIR}/${SENSEVOICE_TOKENS_RELPATH}" "Models/${SENSEVOICE_TOKENS_RELPATH}"
download_verified_file "$VAD_MODEL_URL" "$VAD_MODEL_SHA256" "${MODELS_DIR}/${VAD_MODEL_RELPATH}" "Models/${VAD_MODEL_RELPATH}"
download_verified_file "$SPEAKER_MODEL_URL" "$SPEAKER_MODEL_SHA256" "${MODELS_DIR}/${SPEAKER_MODEL_RELPATH}" "Models/${SPEAKER_MODEL_RELPATH}"

# Remove any leftover temporary files inside Models/ before bundling
find "$MODELS_DIR" \( -name '.DS_Store' -o -name '*.part.*' \) -delete

echo "[ok] All pinned iOS dependencies and bundled models are verified in ${ROOT}"
