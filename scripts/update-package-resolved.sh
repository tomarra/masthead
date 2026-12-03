#!/bin/zsh
# Re-pin the app's Swift package versions after changing a dependency.
#
# Xcode Cloud doesn't resolve packages itself: it builds exactly the versions in
# Package.resolved. The generated project isn't committed, so the pins live at the
# repository root, and ci_post_clone.sh and test.sh copy them into the project.

set -eu
cd "${0:A:h}/.."

pins=Masthead.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

xcodegen generate --quiet
rm -f "$pins"
xcodebuild -resolvePackageDependencies -project Masthead.xcodeproj -scheme Masthead > /dev/null
cp "$pins" Package.resolved
git diff --stat -- Package.resolved
