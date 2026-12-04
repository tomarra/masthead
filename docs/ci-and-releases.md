# CI and releases

How the test workflows run and how a release reaches TestFlight. This is the same setup as Footnotes, adapted for a public repository under the personal `tomarra` account.

## Semantic commits

`main` only takes squash merges, and the squash commit's message is the PR title. So the PR title is the commit on `main`, and the **Semantic title** check makes sure it follows [Conventional Commits](https://www.conventionalcommits.org): `feat:`, `fix:`, `chore:`, `docs:`, `refactor:`, `test:`, `ci:`, `build:`, `perf:`, `style:`, `revert:`, with an optional scope such as `feat(m1): …`. Commits inside a PR branch can say anything; only the title lands.

Release commits are the exception: Version Bump pushes `chore(release): vX.Y.Z` straight to `main`.

## CI

Anything that needs Xcode runs on the self-hosted Mac mini (runner `TomsMacMiniWorker-masthead`). The PR title check and Version Bump run on GitHub's Linux runners, since they don't need a Mac and shouldn't wait behind a test run. Nothing runs on GitHub-hosted macOS, which doesn't have Xcode 27.2.

- **PR** runs on every PR. Its `Tests` job runs `scripts/test.sh all`: every package and the app on macOS and the iOS simulator, then unsigned Release builds for iOS and macOS checked by `scripts/ci/check-release-app.sh`. It passes without testing anything if a PR only changes docs. Its `Semantic title` job checks the PR title. It doesn't run again when a title is edited, so after fixing one, use **Re-run failed jobs**.
- **Main** runs the same tests after each merge to `main`, and by hand from the Actions tab. To try it on a branch:

```bash
gh workflow run main.yml --ref your-branch
```

`Tests` and `Semantic title` are required checks on `main`.

To run what CI runs, locally:

```bash
scripts/test.sh          # every package and the app, macOS and iOS
scripts/test.sh all      # plus the Release builds and their checks
```

The runner keeps DerivedData between runs, beside its workspace, so most runs only rebuild what changed. If its builds start failing for no clear reason, delete that `DerivedData` folder on the Mac mini (`~/actions-runner-masthead/_work/masthead/DerivedData`).

The Mac mini needs the Xcode version in `project.yml` (`xcodeVersion`), selected with `xcode-select`, an iOS 27 simulator runtime, and XcodeGen from Homebrew. Both workflows run `scripts/ci/check-ci-tools.sh` first, which says what's missing and how to fix it. iOS tests run on a "Masthead CI" simulator that `scripts/ci/ci-simulator.sh` creates. The runner has to run in a logged-in session, because simulators don't start without one.

### A self-hosted runner on a public repository

Footnotes is private; Masthead isn't. Anyone can open a PR here, and a PR's workflows run from the PR's own copy of the workflow files, so a fork could edit `pr.yml` to run anything on the Mac mini. Two things stop that:

- **Approval for outside contributors.** Settings > Actions > General > "Require approval for all external contributors". Workflows from anyone without write access wait until you approve them. Read a fork's workflow changes before approving, and never approve one that touches `.github/` or `scripts/`.
- **Read-only token by default.** Settings > Actions > General > Workflow permissions is "Read repository contents". Workflows ask for more per job.

The `if:` on the Tests job also skips fork PRs, which keeps approved fork runs off the Mac mini too.

## Releasing

Run the **Version Bump** workflow from the Actions tab and pick `patch`, `minor` or `major`. It bumps `MARKETING_VERSION` in `project.yml`, pushes `chore(release): vX.Y.Z` straight to `main` with a `vX.Y.Z` tag, and creates the GitHub Release with generated notes. Xcode Cloud starts on that tag, archives for iOS and macOS, and uploads both to App Store Connect, where the builds go to TestFlight.

- **Only the marketing version is ours.** Xcode Cloud assigns the build number at upload, so `CURRENT_PROJECT_VERSION` stays put and is only what local builds show.
- **The version lives in `project.yml`,** at project level, and `Info.plist` reads it. Don't add per-target overrides or literal values, and don't use `agvtool`: it edits the generated `.xcodeproj`, which the next `xcodegen` wipes.
- **Pushing to main** uses a personal release GitHub App owned by `tomarra` (`RELEASE_APP_CLIENT_ID` variable and `RELEASE_APP_PRIVATE_KEY` secret on this repository). It is the ruleset's only bypass actor. It's deliberately not Cloudgate Studios' release bot.
- **Signing** uses the personal team `KXYM4B4J29`, set in `project.yml`, with automatic signing.

After a bump, regenerate the project before building locally, or local builds keep showing the old version:

```bash
git pull && xcodegen generate
```

### Xcode Cloud

A fresh clone has no `.xcodeproj`. `ci_scripts/ci_post_clone.sh` runs after the clone and before the build, and runs `xcodegen` to produce the project and the shared `Masthead` scheme. It must stay executable (`100755`) and beside the project, or Xcode Cloud doesn't run it.

Xcode Cloud doesn't resolve Swift packages itself: it builds exactly the versions in the project's `Package.resolved`, and fails if there isn't one. Because the project isn't committed, the pins live in `Package.resolved` at the repository root. The post-clone script copies them into the project, and so does `scripts/test.sh`, which builds the app with `-disableAutomaticPackageResolution` so stale pins fail in PR checks rather than in a release. After adding or updating a dependency, run `scripts/update-package-resolved.sh` and commit the result.

The workflow itself lives in App Store Connect, not this repository:

| Setting | Value |
|---|---|
| Repository | `tomarra/masthead`, with the Xcode Cloud GitHub App given access |
| Project and scheme | `Masthead.xcodeproj`, `Masthead` |
| Environment | Latest release of Xcode (the deployment target is 27.0), clean builds on |
| Start condition | Tag Changes, tags beginning with `v` |
| Actions | Archive for iOS; Archive for macOS |
| Deployment preparation | TestFlight (Internal Testing Only) on both archives |
| Environment variables | None yet |

Create the first workflow from Xcode (Integrate > Create Workflow) with the generated project open.

### Upload checks

`scripts/ci/check-release-app.sh` catches what would get an upload refused, on both platforms: the bundle ID, `CFBundleShortVersionString` matching `project.yml`, `ITSAppUsesNonExemptEncryption = false`, an app icon, a valid `PrivacyInfo.xcprivacy`, iPhone and iPad device families on iOS, an app category on macOS, and (from the build settings, since the build is unsigned) the hardened runtime notarization needs on macOS.

The app icon is a placeholder drawn by `scripts/make-app-icon.swift`. `PrivacyInfo.xcprivacy` declares no tracking and no collected data; add an `NSPrivacyAccessedAPITypes` entry when the app starts using a required-reason API such as `UserDefaults`.

## First-time setup

What has to exist once, outside this repository, before the first release:

1. **App ID** `com.tomarra.masthead` on team `KXYM4B4J29`. Automatic signing in Xcode creates it. Register this Mac as a device on the team so local macOS builds get a provisioning profile.
2. **App Store Connect app record** for that bundle ID, with iOS and macOS platforms.
3. **Release App:** a GitHub App owned by `tomarra`, installed only on this repository, with *Contents: read and write* (Metadata read comes with it). No webhook. Its client ID goes in the `RELEASE_APP_CLIENT_ID` repository variable and a generated private key in the `RELEASE_APP_PRIVATE_KEY` repository secret. Then add it as the bypass actor on the `main` ruleset.
4. **Self-hosted runner** `TomsMacMiniWorker-masthead`, registered to this repository and running as a launchd agent from `~/actions-runner-masthead` in a logged-in session.
5. **Repository settings:** squash merge only, using the PR title; delete head branches; allow auto-merge; external contributors need approval for workflows; read-only default workflow token.
6. **Ruleset on `main`:** no deletion or force-push, changes through PRs with squash merges only, and the required checks `Tests` and `Semantic title`.
7. **Xcode Cloud workflow** as in the table above.
8. **App Group** `group.com.tomarra.masthead`, registered in the Developer portal (Identifiers > App Groups) and enabled on the `com.tomarra.masthead` App ID, and on each extension's App ID as they're added. Automatic signing then puts it in the profiles, locally and in Xcode Cloud. Test runs sign ad hoc without it (`scripts/adhoc.entitlements`), so the app imports nothing there.
    - `com.tomarra.masthead.widgets`: the quick-note widget and Control Center control (`MastheadWidgets`), iOS and macOS.
    - `com.tomarra.masthead.share-link`: the link share extension (`LinkShareExtension`), iOS and macOS.
    - `com.tomarra.masthead.share-photos`: the Photos share extension (`PhotoShareExtension`), iOS and macOS.
9. **iCloud (key-value storage)** enabled on the `com.tomarra.masthead` App ID, for the preferences `PreferenceSync` keeps in step across devices (`com.apple.developer.ubiquity-kvstore-identifier`). Enabling the iCloud capability is enough; no container is needed. Test runs sign ad hoc without it, and preferences then stay local.
