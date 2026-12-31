#!/bin/bash
# Throwaway: a booted simulator with the app installed, for the UI tests.
set -euo pipefail
APP="$1"; OUT="$2"; mkdir -p "$OUT"
UDID="$(xcrun simctl create probe 'iPhone 17' 2>/dev/null || xcrun simctl create probe 'iPhone 16')"
echo "$UDID" > "$OUT/udid"
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
