#!/usr/bin/env bash
# Runs OpenBeanKit and OpenBeanLibrary tests directly from this repository's Sources/ and Tests/.
set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") [<new-work-dir>]

Stages OpenBeanKit, OpenBeanLibrary, and their tests with Privacy/UnitTestPackage.swift
into <new-work-dir> (or a temporary directory if omitted) and runs swift test.
EOF
}

if [[ $# -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  usage
  exit 0
fi

if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ $# -eq 1 ]]; then
  if [[ "$1" == -* ]]; then
    echo "Unknown option: $1" >&2
    usage >&2
    exit 2
  fi
  WORK_DIR="$1"
  mkdir "$WORK_DIR"
else
  WORK_DIR="$(mktemp -d)"
  trap 'rm -rf "$WORK_DIR"' EXIT
fi

mkdir "$WORK_DIR/Sources" "$WORK_DIR/Tests"
cp "$SCRIPT_DIR/UnitTestPackage.swift" "$WORK_DIR/Package.swift"
for module in OpenBeanKit OpenBeanLibrary; do
  cp -R "$REPO_ROOT/Sources/$module" "$WORK_DIR/Sources/"
  cp -R "$REPO_ROOT/Tests/${module}Tests" "$WORK_DIR/Tests/"
done

swift test --package-path "$WORK_DIR" --parallel
