# Kickoff prompt for the coding session

Paste this into the first message, with this folder attached or copied into `docs/`.

---

We're building Masthead, the app described in `docs/SPEC.md`, with storyboards in
`docs/storyboards/`. Read SPEC.md and CLAUDE.md first.

Start with milestone M0 (Foundations) only:

1. Create the repo layout from CLAUDE.md: a multiplatform SwiftUI app for iOS, iPadOS and macOS 27, plus the six local Swift packages, each with a test target.
2. SiteKit: parse and serialize posts (front matter plus body) and generate slugs and permalinks. Add a golden test that round-trips every file in a fixture copy of the site's `_posts/` byte for byte.
3. GitHubKit: a token-authenticated client that can read `main`'s `_posts` tree, create a branch, commit with `createCommitOnBranch` and open a draft PR. Cover it with tests against recorded responses, not the live API.
4. MediaKit spike: prove libwebp builds as a Swift package for all three platforms, and that a GPS-tagged HEIC comes out as WebP with no metadata.
5. A token sign-in screen that stores a fine-grained PAT in the Keychain with iCloud Keychain sync.

Done means all tests pass on macOS and the iOS simulator, and the round-trip test covers all 78 posts.
Stop after M0 and summarize what's left open before starting M1.
