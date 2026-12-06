# Masthead

Personal SwiftUI app (macOS, iPadOS, iOS 27) for writing, publishing and maintaining
tomarra.com. The site is Jekyll in `tomarra/tomarra.github.io`; this app edits it only
through the GitHub API and pull requests.

Full spec: `docs/SPEC.md`. Screens: `docs/storyboards/png/`.

## Non-negotiables

- Every change to the site goes through a PR. Never commit to `main`.
- A post written by the app must be byte-identical to one written by hand. Never
  regenerate markdown from a rich-text model; the editor stores markdown text.
- Round-trip test: parsing and re-serializing every post in the site repo must produce
  identical bytes. Keep a fixture copy of `_posts/` in `Packages/SiteKit/Tests/Fixtures`.
- Images committed to the site are WebP only (quality 82 photos, 88 PNG/screenshots),
  with all EXIF/GPS removed.
- PR titles follow the site's semantic rule: `feat:`, `fix:`, `chore:` and so on.
- This repo's PR titles are semantic commit titles too (`feat(m1): …`, `fix: …`); squash merge
  makes the title the commit on `main`. The `Semantic title` check enforces it.
- This repo is public, and CI runs on a personal Mac mini: nothing secret or personal in commits,
  and never approve a fork's workflow run that touches `.github/` or `scripts/`.
- Keep dependencies lean: swift-markdown, Yams, libwebp. Ask before adding anything else.

## Layout

- `Masthead/`: the multiplatform app target
- `ShareExtension/`, `Widgets/`: extensions; hand-off through an App Group
- `Packages/SiteKit`: post model, front matter, slugs, permalinks, tags, cspell list, `_config.yml` edits. No UI, no network.
- `Packages/GitHubKit`: async REST + GraphQL client
- `Packages/SyncEngine`: drafts to branches and PRs, conflict checks, polling
- `Packages/EditorKit`: TextKit 2 editor (Write and Markdown modes)
- `Packages/MediaKit`: image pipeline and WebP encoding
- `Packages/PreviewKit`: WKWebView preview with the site's CSS
- `Packages/CaptureKit`: the extensions' hand-off (`PendingCapture`, `CaptureStore` in App Group
  `group.com.tomarra.masthead`, `masthead://` links). Foundation only, so extensions can link it; the app
  imports captures into drafts in `Masthead/Capture/CaptureImport.swift`.

## Site facts the code relies on

- Posts: `_posts/YYYY-MM-DD-Slug.md`; permalink `/:year/:month/:day/:title.html` (the slug is in the URL, so lock it after publish).
- Front matter: `layout` (`post` | `link_post` | `micro`), `title`, `description`, `link_url`, `date`, `image` (bare filename in `images/posts/`), `tags` (space-separated).
- Images in posts: `![alt](/images/posts/x.webp)` with an optional `_caption_` on the next line (posts before tomarra.github.io#114 wrote `{{site.baseurl}}/images/posts/…`; both are read); image pairs use `<div class="image-pair">` with two `<figure>` elements.
- CI on PRs: semantic PR title, `jekyll build`, cspell against `.vscode/cspell.json` (lowercase words). Push to `main` deploys via "Deploy Jekyll site to Pages".

## Commands

- `xcodegen generate`: regenerate `Masthead.xcodeproj` from `project.yml` (the project is not committed).
- `scripts/test.sh [both|macos|ios|all]`: package and app tests on macOS and the iOS simulator;
  `all` adds the Release builds and upload checks, which is what CI runs.
- CI, releases (Version Bump → tag → Xcode Cloud → TestFlight) and first-time setup: `docs/ci-and-releases.md`.
- `scripts/update-package-resolved.sh`: re-pin package versions in the root `Package.resolved` after changing a
  dependency; Xcode Cloud builds only the pinned versions.
- `scripts/update-site-fixtures.sh`: refresh `Packages/SiteKit/Tests/Fixtures` from the live site repo.
- libwebp is vendored in `Packages/MediaKit/Sources/CWebP` (see `VENDORED.md`); don't edit it.
- GitHubKit tests replay `Tests/GitHubKitTests/Recordings`; never hit the live API in tests.
- `scripts/record-live-posts.py`: refresh the live-site text PreviewKit's "every post previews like the
  live site" test compares against (run after `update-site-fixtures.sh`).
- Debug builds: `MASTHEAD_DEMO_POSTS=<dir>` skips sign-in and reads posts from a folder
  (`MASTHEAD_DEMO_OPEN=<slug>`, `MASTHEAD_DEMO_PANE=preview`, `MASTHEAD_DEMO_SECTION=link-health`); see `Masthead/App/DemoMode.swift`.
  On a simulator, prefix them with `SIMCTL_CHILD_`.
