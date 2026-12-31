#!/bin/bash
# Throwaway: the production confirmation page. Opening time, scroll jumps, largest text, live size and appearance changes.
set -euo pipefail
APP="$1"; OUT="$2"; mkdir -p "$OUT/scroll"
BID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")"
UDID="$(xcrun simctl create probe 'iPhone 17' 2>/dev/null || xcrun simctl create probe 'iPhone 16')"
echo "$UDID" > "$OUT/udid"
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
TMP="$(xcrun simctl get_app_container "$UDID" "$BID" data)/tmp"
F="$TMP/openbean-ai-demo-confirm-ready.txt"
run() { # name args...
  local name="$1"; shift
  rm -f "$F"; xcrun simctl terminate "$UDID" "$BID" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BID" -demo YES -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN \
    -tab recordings -library title:Q4 -aiDemo confirm -aiDemoReadyToken t "$@" >/dev/null
  local i=0; while [[ ! -s "$F" && $i -lt 400 ]]; do sleep 0.1; i=$((i+1)); done
  local r="none none"; [[ -s "$F" ]] && r="$(cat "$F")"
  printf '%s\t%s\n' "$name" "$(printf '%s' "$r" | awk '{print $2}')" | tee -a "$OUT/times.tsv"
}
snap() { xcrun simctl io "$UDID" screenshot "$OUT/$1.png" >/dev/null 2>&1 || true; }
scroll() { # name args...
  local name="$1"; shift
  run "scroll-$name" -probeScroll "$name" "$@"
  local i=0; while [[ ! -s "$TMP/probe-scroll/$name-done.txt" && $i -lt 900 ]]; do sleep 0.1; i=$((i+1)); done
  snap "$name-held"
}
run warmup >/dev/null; : > "$OUT/times.tsv"
for rep in 1; do run "normal-$rep"; run "long-$rep" -probeLong YES; done
xcrun simctl terminate "$UDID" "$BID" >/dev/null 2>&1 || true
rm -f "$TMP/probe-menu.txt"
