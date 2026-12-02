#!/bin/zsh
# Checks the self-hosted runner has what the test workflows need, so a machine problem says
# what to fix before any test starts. It reports everything missing at once.
# Usage: scripts/ci/check-ci-tools.sh
set -uo pipefail
cd "$(dirname "$0")/../.."

# A runner started as a service may not have Homebrew on its PATH, so later steps get it too.
export PATH="/opt/homebrew/bin:$PATH"
[[ -n ${GITHUB_PATH:-} ]] && print /opt/homebrew/bin >> "$GITHUB_PATH"

problems=0
problem() {
    print "::error::$1"
    problems=$((problems + 1))
}

# xcodebuild exists on every Mac as a stub, and only works once Xcode is the active developer
# directory, so running it is the check. The Xcode checks after it would only repeat its error.
if xcodebuild -version > /dev/null 2>&1; then
    xcodebuild -version

    xcodebuild -license check > /dev/null 2>&1 ||
        problem "Xcode's license isn't accepted. Run: sudo xcodebuild -license accept"
    xcodebuild -checkFirstLaunchStatus > /dev/null 2>&1 ||
        problem "Xcode's first launch isn't finished. Run: xcodebuild -runFirstLaunch"

    wanted=$(sed -n 's/^[[:space:]]*xcodeVersion: "\(.*\)"$/\1/p' project.yml)
    found=$(xcodebuild -version | awk 'NR == 1 { print $2 }')
    [[ $found == $wanted ]] ||
        print "::warning::project.yml expects Xcode $wanted, and this runner has $found."

    # scripts/ci/ci-simulator.sh makes its own simulator, but needs an iOS 27 runtime for it.
    xcrun simctl list runtimes available 2>/dev/null | grep -q '^iOS 27\.' ||
        problem "No iOS 27 simulator runtime. Install one with: xcodebuild -downloadPlatform iOS"
else
    problem "Xcode isn't the active developer directory (now: $(xcode-select -p 2>&1)). Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
fi

command -v xcodegen > /dev/null || problem "XcodeGen is missing. Run: brew install xcodegen"

(( problems == 0 )) || exit 1
print "The runner has everything the tests need."
