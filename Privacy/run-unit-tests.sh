#!/usr/bin/env bash
# Runs upstream's OpenBeanKit and OpenBeanLibrary tests against the patched sources.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $(basename "$0") <patched-upstream-dir> <new-work-dir>" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
UPSTREAM_DIR="$(cd "$1" && pwd)"
WORK_DIR="$2"

mkdir "$WORK_DIR" "$WORK_DIR/Sources" "$WORK_DIR/Tests"
cp "$SCRIPT_DIR/UnitTestPackage.swift" "$WORK_DIR/Package.swift"
for module in OpenBeanKit OpenBeanLibrary; do
  cp -R "$UPSTREAM_DIR/Sources/$module" "$WORK_DIR/Sources/"
  cp -R "$UPSTREAM_DIR/Tests/${module}Tests" "$WORK_DIR/Tests/"
done

swift test --package-path "$WORK_DIR" --parallel
