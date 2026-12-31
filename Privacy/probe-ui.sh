#!/bin/bash
# Throwaway: UI tests on the simulator that probe.sh made, then compare what Copy put on the pasteboard.
set -uo pipefail
BUILD="$1"; OUT="$2"; UDID="$(cat "$OUT/udid")"
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 TEST_RUNNER_PROBE_OUT="$OUT"
xcrun simctl ui "$UDID" content_size large; xcrun simctl ui "$UDID" appearance light
xcodebuild test -project App/OpenBean.xcodeproj -scheme ProbeUITests -configuration Release \
  -destination "id=$UDID" -derivedDataPath "$BUILD" ARCHS="$(uname -m)" \
  CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM="" \
  > "$OUT/xcodebuild-test.log" 2>&1
status=$?
grep -E "Test Case|error:|\*\* TEST" "$OUT/xcodebuild-test.log" | tail -40
xcrun simctl pbpaste "$UDID" > "$OUT/pasted.txt" || true
TMP="$(xcrun simctl get_app_container "$UDID" dev.openbean.privacy.ios data)/tmp"
cp "$TMP/probe-menu.txt" "$OUT/menu-tree.txt" || true
cp "$TMP"/probe-guard.txt "$TMP"/probe-pasted-*.txt "$OUT/" || true
cat "$OUT/gestures.tsv"
for f in "$OUT"/probe-pasted-*.txt; do cmp "$f" "$TMP/probe-transcript.txt" && echo "$f equals the transcript"; done
cp "$TMP/probe-transcript.txt" "$OUT/transcript.txt" || true
cmp "$OUT/pasted.txt" "$OUT/transcript.txt" && echo "pasteboard equals the transcript"; wc -c "$OUT/pasted.txt" "$OUT/transcript.txt"
exit $status
