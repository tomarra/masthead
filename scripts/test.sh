#!/bin/sh
# Runs every test suite on macOS and the iOS simulator.
#   scripts/test.sh            # everything
#   scripts/test.sh macos      # macOS only
#   scripts/test.sh ios        # iOS simulator only
# SIMULATOR overrides the iOS destination name (default: iPhone 18 Pro).
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
which="${1:-all}"
sim="${SIMULATOR:-iPhone 18 Pro}"
packages="SiteKit GitHubKit SyncEngine EditorKit MediaKit PreviewKit"
logs="${TMPDIR:-/tmp}/masthead-test-logs"
mkdir -p "$logs"
# No team or provisioning profile is needed to test: sign ad hoc, without the keychain access group.
signing="CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS=$root/scripts/adhoc.entitlements"

run() {  # label, log name, command...
  label="$1"; log="$logs/$2.log"; shift 2
  status=0
  "$@" >"$log" 2>&1 || status=$?
  # xcodebuild sometimes gets SIGTERM while tearing down the simulator after a finished run;
  # trust its own verdict in that case.
  if [ "$status" -eq 143 ] && grep -qE '\*\* (TEST|BUILD) SUCCEEDED \*\*' "$log" \
     && ! grep -qE '\*\* (TEST|BUILD) FAILED \*\*' "$log"; then
    status=0
  fi
  if [ "$status" -eq 0 ]; then
    summary="$(grep -E 'Test run with [0-9]+ tests?' "$log" | tail -1 | sed -E 's/.*(Test run with [0-9]+ tests?).*/\1/')"
    echo "PASS  $label  ${summary:-}"
  else
    echo "FAIL  $label  (log: $log)"
    grep -E 'error:|✘' "$log" | grep -v '/CWebP/' | head -20
    exit 1
  fi
}

if [ "$which" != ios ]; then
  for p in $packages; do
    run "macOS  $p" "macos-$p" swift test --package-path "$root/Packages/$p"
  done
  (cd "$root" && xcodegen generate --quiet)
  run "macOS  Masthead app" "macos-app" xcodebuild test -project "$root/Masthead.xcodeproj" -scheme Masthead \
    -destination 'platform=macOS' $signing
fi

if [ "$which" != macos ]; then
  dest="platform=iOS Simulator,name=$sim"
  for p in $packages; do
    (cd "$root/Packages/$p" && run "iOS    $p" "ios-$p" xcodebuild test -scheme "$p" -destination "$dest")
  done
  (cd "$root" && xcodegen generate --quiet)
  run "iOS    Masthead app" "ios-app" xcodebuild test -project "$root/Masthead.xcodeproj" -scheme Masthead \
    -destination "$dest" $signing
  run "iOS    device build" "ios-device" xcodebuild build -project "$root/Masthead.xcodeproj" -scheme Masthead \
    -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
fi
