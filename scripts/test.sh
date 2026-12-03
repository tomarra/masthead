#!/bin/zsh
# Runs the tests. CI runs `scripts/test.sh all`.
# Usage: scripts/test.sh [both|macos|ios|all]
#   both:  every package and the app, on macOS and the iOS simulator. The default.
#   macos: macOS only.   ios: iOS simulator only.
#   all:   both, then unsigned Release builds for iOS and macOS checked by
#          scripts/ci/check-release-app.sh. Before a PR, and in CI.
# iOS runs on a dedicated "Masthead CI" simulator (scripts/ci/ci-simulator.sh).
# DERIVED_DATA moves the build folder; CI keeps it beside the runner's workspace.
set -euo pipefail
root=${0:A:h:h}
cd "$root"

tier=${1:-both}
case $tier in
    both|macos|ios|all) ;;
    *)
        print -u2 "Usage: scripts/test.sh [both|macos|ios|all]"
        exit 2
        ;;
esac

packages=(SiteKit GitHubKit SyncEngine EditorKit MediaKit PreviewKit CaptureKit)
derived=${DERIVED_DATA:-$root/build/DerivedData}
logs=$derived/logs
mkdir -p "$logs"
# No team or provisioning profile is needed to test: sign ad hoc, without the keychain access group.
signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS="$root/scripts/adhoc.entitlements")

# GitHub's cleanup after a cancelled job can miss xcodebuild, which then keeps using the
# simulator. The runner does one job at a time, so an xcodebuild still writing to this
# runner's DerivedData is left over. Only those: the Mac mini also runs local builds.
leftover_runs() {
    local pid
    for pid in $(pgrep -x xcodebuild); do
        [[ $(ps -o args= -p $pid 2> /dev/null) == *"-derivedDataPath $derived/"* ]] && print $pid
    done
    return 0
}
if [[ -n ${CI:-} ]] && pids=($(leftover_runs)) && (( $#pids )); then
    print "Stopped a test run left behind by a cancelled job."
    kill $pids 2> /dev/null || true
    for _ in {1..10}; do
        pids=($(leftover_runs))
        (( $#pids )) || break
        sleep 1
    done
    (( $#pids )) && kill -9 $pids 2> /dev/null || true
fi

run() {  # label, log name, command...
    local label=$1 log=$logs/$2.log rc=0
    shift 2
    "$@" > "$log" 2>&1 || rc=$?
    # xcodebuild sometimes gets SIGTERM while tearing down the simulator after a finished run;
    # trust its own verdict in that case.
    if (( rc == 143 )) && grep -qE '\*\* (TEST|BUILD) SUCCEEDED \*\*' "$log" &&
        ! grep -qE '\*\* (TEST|BUILD) FAILED \*\*' "$log"; then
        rc=0
    fi
    if (( rc == 0 )); then
        # One "Test run with N tests" line per test bundle; the app has more than one.
        local counts=($(grep -oE 'Test run with [0-9]+ tests?' "$log" | grep -oE '[0-9]+'))
        local summary=""
        if (( $#counts == 1 )); then
            summary="Test run with $counts[1] tests"
        elif (( $#counts > 1 )); then
            summary="Test run with $(( ${(j:+:)counts} )) tests (${(j: + :)counts})"
        fi
        print "PASS  $label  $summary"
    else
        print "FAIL  $label  (log: $log)"
        grep -E ' error: |error: |✘|\*\* (TEST|BUILD) FAILED' "$log" | grep -v '/CWebP/' | head -30 || true
        tail -n 30 "$log"
        exit 1
    fi
}

xcodegen generate --quiet
# Build the app from the pinned package versions without updating them, as Xcode Cloud does,
# so a stale Package.resolved fails here instead of in the release build.
pins=Masthead.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p $pins && cp Package.resolved $pins/Package.resolved
pinned=-disableAutomaticPackageResolution

if [[ $tier != ios ]]; then
    for p in $packages; do
        run "macOS  $p" "macos-$p" swift test --package-path "Packages/$p"
    done
    run "macOS  Masthead app" macos-app xcodebuild test $pinned -project Masthead.xcodeproj -scheme Masthead \
        -destination 'platform=macOS' -derivedDataPath "$derived/app" $signing
fi

if [[ $tier != macos ]]; then
    udid=$(scripts/ci/ci-simulator.sh)
    for p in $packages; do
        # A package's copied resource folders (.copy) aren't refreshed in a reused build folder: CI's
        # kept SiteKit's old test bundle without a newly added folder. They're only copies, so rebuild them.
        rm -rf "$derived/pkg-$p"/Build/Products/*/*.bundle(N) "$derived/pkg-$p"/Build/Products/*/*.xctest/*.bundle(N)
        (cd "Packages/$p" && run "iOS    $p" "ios-$p" xcodebuild test -scheme "$p" \
            -destination "id=$udid" -derivedDataPath "$derived/pkg-$p")
    done
    run "iOS    Masthead app" ios-app xcodebuild test $pinned -project Masthead.xcodeproj -scheme Masthead \
        -destination "id=$udid" -derivedDataPath "$derived/app" $signing
fi

[[ $tier == all ]] || exit 0

# Tests build Debug only. These catch code that compiles only there, and settings that would get
# an upload refused. Unsigned: Xcode Cloud signs the real archives.
run "iOS    Release build" ios-release xcodebuild build $pinned -project Masthead.xcodeproj -scheme Masthead \
    -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$derived/release" \
    CODE_SIGNING_ALLOWED=NO
scripts/ci/check-release-app.sh "$derived/release/Build/Products/Release-iphoneos/Masthead.app"

run "macOS  Release build" macos-release xcodebuild build $pinned -project Masthead.xcodeproj -scheme Masthead \
    -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$derived/release" \
    CODE_SIGNING_ALLOWED=NO
scripts/ci/check-release-app.sh "$derived/release/Build/Products/Release/Masthead.app"
# The build above is unsigned, so the hardened runtime notarization needs shows only in the settings.
xcodebuild -showBuildSettings -project Masthead.xcodeproj -scheme Masthead -configuration Release \
    -destination 'generic/platform=macOS' 2> /dev/null | grep -q '^ *ENABLE_HARDENED_RUNTIME = YES$' ||
    { echo "FAIL (macOS): ENABLE_HARDENED_RUNTIME isn't YES, so notarization would refuse the app" >&2; exit 1; }
