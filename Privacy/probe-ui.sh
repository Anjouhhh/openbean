#!/bin/bash
# Throwaway: the leave tests and the gesture matrix, with the screen recorded while leaving and for runs D and H.
set -uo pipefail
BUILD="$1"; OUT="$2"; UDID="$(cat "$OUT/udid")"
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 TEST_RUNNER_PROBE_OUT="$OUT"
xcrun simctl ui "$UDID" content_size large; xcrun simctl ui "$UDID" appearance light
status=0; recorder=""

xc() { # action log extra...
  local action="$1" log="$2"; shift 2
  xcodebuild "$action" -project App/OpenBean.xcodeproj -scheme ProbeUITests -configuration Release \
    -destination "id=$UDID" -derivedDataPath "$BUILD" ARCHS="$(uname -m)" \
    CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM="" \
    "$@" > "$OUT/$log.log" 2>&1
  local code=$?
  grep -E "Test Case|error:|\*\* TEST" "$OUT/$log.log" | tail -40
  return $code
}
record() { # name. A failed recording never fails the job.
  # `exec` so that the signal reaches simctl itself; `set -m` so that a background job does not ignore SIGINT
  set -m
  ( exec xcrun simctl io "$UDID" recordVideo --codec h264 --force "$OUT/$1.mp4" ) > "$OUT/record-$1.log" 2>&1 &
  recorder=$!
  set +m
  sleep 2
}
stop_recording() {
  [[ -n "$recorder" ]] || return 0
  kill -INT "$recorder" 2>/dev/null
  local i=0; while kill -0 "$recorder" 2>/dev/null && [[ $i -lt 300 ]]; do sleep 0.1; i=$((i+1)); done
  kill -KILL "$recorder" 2>/dev/null
  wait "$recorder" 2>/dev/null
  recorder=""
}
trap stop_recording EXIT

xc build-for-testing xcodebuild-build || { tail -60 "$OUT/xcodebuild-build.log"; exit 1; }
# LeaveUITests goes first: one of its tests expects that nothing has been saved yet
record leave
xc test-without-building xcodebuild-leave -only-testing:ProbeUITests/LeaveUITests || status=1
stop_recording
GESTURES=ProbeUITests/GestureUITests
D="$GESTURES/testDSavedThenGestures"
xc test-without-building xcodebuild-abc -only-testing:"$GESTURES/testAReadyCard" \
  -only-testing:"$GESTURES/testBUnsavedGuardOff" -only-testing:"$GESTURES/testCUnsavedStays" || status=1
record run-D
xc test-without-building xcodebuild-d -only-testing:"$D" || status=1
stop_recording
record leave-card
xc test-without-building xcodebuild-h -only-testing:"$GESTURES/testHLeaveFromCardBothWays" || status=1
stop_recording
xc test-without-building xcodebuild-efg -only-testing:"$GESTURES/testEDiscardedThenGestures" \
  -only-testing:"$GESTURES/testFSearchStaysThenEdgeSwipeAfterSaving" -only-testing:"$GESTURES/testGReadyProgrammatic" || status=1

# launches that were not given a folder (LeaveUITests) logged inside the app
TMP="$(xcrun simctl get_app_container "$UDID" dev.openbean.privacy.ios data)/tmp"
cp "$TMP/probe-guard.txt" "$OUT/probe-guard-leave.txt" || true
cat "$OUT/gestures.tsv"
ls -l "$OUT"/*.mp4 || true
exit $status
