# Masthead

A SwiftUI app for macOS, iPadOS and iOS 27 that writes, publishes and maintains
[tomarra.com](https://tomarra.com) through pull requests. Plan and screens: [`docs/`](docs/README.md).

## Build

```sh
brew install xcodegen
xcodegen generate        # writes Masthead.xcodeproj from project.yml
open Masthead.xcodeproj
```

Signing uses the personal Apple team set in `project.yml`. Tests sign ad hoc and need no team.

## Test

```sh
scripts/test.sh          # every package and the app, on macOS and the iOS simulator
scripts/test.sh macos    # or: ios
```

Tests never call the live GitHub API; GitHubKit replays recordings in `Packages/GitHubKit/Tests/GitHubKitTests/Recordings`.
After new posts land on the site, refresh the round-trip fixtures with `scripts/update-site-fixtures.sh`.
