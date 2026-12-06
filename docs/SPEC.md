# Masthead: Plan & Tech Spec for a tomarra.com Publishing App

Dec 2, 2026 · Tom Arra

## Overview

Masthead is a personal SwiftUI app for Mac, iPad and iPhone that writes, publishes and maintains tomarra.com without hand-editing markdown or touching git. It treats the [tomarra/tomarra.github.io](https://github.com/tomarra/tomarra.github.io) repo as the only source of truth and keeps the existing pull-request checks in the loop.

**Goals**

- Make a new post, long or short, a few taps from idea to pull request, so more of your own writing ends up on the site.

- Write in a clean, styled view, with a one-tap switch to raw markdown.

- Open, watch and merge the pull request from the app, then confirm the deploy went live.

- Handle upkeep in the same place: old posts, tags, pages, config, assets, link-checker issues and the spelling dictionary.

**Non-goals for v1**

- Cross-posting to Bluesky, Mastodon or other networks.

- Public App Store release. TestFlight for your own devices is the ceiling.

- Running Jekyll on the device. The preview is an approximation.

- Supporting any site other than tomarra.com.

## Decisions so far

| Area                  | Decision                                                                                                                        |
|-----------------------|---------------------------------------------------------------------------------------------------------------------------------|
| Publishing            | Every change goes through a pull request so the existing checks run. The app opens it, watches the checks and merges to `main`. |
| Drafts                | A draft is a GitHub draft PR on its own branch. The repo is the source of truth; the device only caches.                        |
| Preview               | A rough in-app preview using the site's CSS is enough.                                                                          |
| Editor                | Styled markdown: write normally, toggle to raw markdown at any time.                                                            |
| Post types            | `post` and `link_post` now. A short type, Note (layout `micro`), follows in M4.                                                      |
| Cross-posting         | Out of scope for now.                                                                                                           |
| Maintenance           | All of it: old posts, tags, pages, config, assets, link-checker issues, spelling dictionary.                                    |
| Capture               | Share extension from Safari and Photos. Photo metadata, including GPS, is stripped on import.                                   |
| Platforms             | iOS, iPadOS and macOS 27; SwiftUI multiplatform; GitHub API, no on-device git.                                                  |
| Repo and distribution | App repo under the `tomarra` GitHub account, not CloudgateStudios. TestFlight only.                                             |
| Lesson from Pages CMS | It forced you to drop the PR flow and the UX was poor. Keeping PRs and native UX are the two things this app must get right.    |

## Post lifecycle

Each post lives on its own branch with its own draft PR from the first sync until merge. CI therefore runs on the real file the whole time you write, not only at the end.

![Post lifecycle](diagrams/post-lifecycle.png)

post lifecycle · 7 states, 1 check gate

1.  **Start.** A new post exists only on the device until it has a title or a first paragraph. That keeps empty ideas out of GitHub.

2.  **First sync.** The app creates the branch `post/<yyyy-mm-dd>-<slug>` from `main`, commits the markdown file and any images, then opens a **draft PR** titled `feat: <Post title>`. That title passes the existing semantic-PR check.

3.  **Writing.** Every keystroke autosaves locally. The app pushes a commit to the branch when you pause for about 60 seconds, leave the editor, background the app or tap Save. Squash-merging keeps `main` to one commit per post, so frequent commits are harmless.

4.  **Checks while drafting.** Draft PRs still trigger `pull_request` workflows, so build and spelling results show up in the editor as you go. Failures list the exact words or build error.

5.  **Publish.** Tapping Publish sets the final date, renames the file if the date changed, marks the PR ready for review and waits for green checks. A "merge when green" toggle merges automatically once checks pass.

6.  **Merge.** Squash merge to `main` with the PR title as the commit message, then delete the branch.

7.  **Deploy.** The app follows the "Deploy Jekyll site to Pages" run for the merge commit. Once it succeeds and the permalink returns 200, the post shows as **Live** with Open and Share buttons.

The same flow covers non-post changes, using a different branch prefix and title type:

| Change                                  | Branch                 | PR title                   |
|-----------------------------------------|------------------------|----------------------------|
| New post or note                        | `post/<date>-<slug>`   | `feat: <title>`            |
| Edit an existing post                   | `edit/<slug>`          | `fix: update <title>`      |
| Tags, pages, config, assets, dictionary | `chore/<topic>-<date>` | `chore: <summary>`         |
| Link-checker fixes                      | `fix/links-<date>`     | `fix: repair broken links` |

**Date rule:** a draft's date stays editable until Publish. By default Publish stamps today's date in America/Chicago and renames the file to match. A "keep original date" switch skips that step, for backdated posts.

**Concurrent edits:** every sync sends the branch head the app last saw (`expectedHeadOid`). If GitHub has moved on, for example because you edited on another device, the app pulls the newer version and shows a compare view instead of overwriting it.

## Content model

The app writes the same files you write by hand today. A post from the app has to be indistinguishable from one you typed, so the site needs no changes to accept it.

**Post types and front matter** (keys written in this order; unknown keys are kept as-is)

| Type              | `layout`    | Required                            | Optional                      | Shown in the editor as                          |
|-------------------|-------------|-------------------------------------|-------------------------------|-------------------------------------------------|
| Post              | `post`      | `title`, `date`, `tags`             | `description`, `image` (hero) | Title field, description field, hero image well |
| Link post         | `link_post` | `title`, `link_url`, `date`, `tags` | none                          | URL card at the top, then commentary            |
| Note (new, short) | `micro`     | `date`, `tags`                      | none                          | No title, just text and optional images         |

The note layout is named `micro` because `feed.json` already leaves out the title for `layout == "micro"`. The site work it needs is under Changes needed in the site repo.

**Filenames and URLs**

- Path: `_posts/<yyyy-mm-dd>-<Slug>.md`. The permalink is `/:year/:month/:day/:title.html`, so the slug becomes part of the URL.

- The slug comes from the title in your current style, title case joined with hyphens (`2026-Happy-Valley-70.3`), and stays editable until first merge.

- After a post is live, the slug is **locked**. Renaming would break the URL because the site has no redirect plugin, and the app warns before any change.

- Notes take their slug from the first five words, or from the time (`1432`) if the note starts with an image.

**Tags** are a space-separated string in the file and a token field in the app. Autocomplete draws on the tags already used across all 78 posts and lowercases what you type, which keeps cspell and the tags page tidy.

**Body blocks**, each written out as the exact markup the site already uses:

| Block in the app                                         | Markdown written to the file                                                                 |
|----------------------------------------------------------|----------------------------------------------------------------------------------------------|
| Paragraph, H2, H3, bold, italic, link, list, quote, code | Standard kramdown-compatible markdown                                                        |
| Image with caption                                       | `![alt](/images/posts/x.webp)` followed by `_caption_` on the next line                      |
| Image pair                                               | The `<div class="image-pair">` with two `<figure>` elements, as in the Chicago Marathon post |
| Hero image                                               | `image:` in front matter, not in the body                                                    |
| Raw HTML or Liquid                                       | Kept as is; shown as a locked block that is edited in markdown mode                          |

## Editor

The editor always stores the markdown text itself. Write mode and Markdown mode are two views of the same characters, so switching is instant and lossless. A rich-text model that converts back to markdown would risk mangling the image pairs and raw HTML.

**Write mode (default)**

- Markdown markers are hidden except in the paragraph you're editing. Headings render larger, bold and italic render styled, and links show as tinted text.

- Images, image pairs and the link-post URL appear as inline cards (TextKit 2 attachment views) with alt text and caption fields on the card.

- Front matter never appears in the text. Title, description, tags, date and hero image live in an inspector: a sidebar on Mac and iPad, a sheet on iPhone.

**Markdown mode**

- Every character shown, in a monospaced font with syntax coloring. Front matter shows at the top and can be edited.

- Switch with ⌘⇧M or the segmented control in the toolbar. The cursor position is kept.

**Formatting and insert**

- ⌘B, ⌘I, ⌘K (link) and heading and list shortcuts. On iPhone, a keyboard accessory bar covers the same actions.

- An Insert menu (+) adds an image, an image pair, a divider or a pull quote.

- Pasting a URL over selected text makes a link. Pasting a URL into a new link post fills `link_url` and suggests a title from the page metadata (LinkPresentation).

**Writing aids**

- Word count and read time, using the site's formula: under 360 words is 1 min, otherwise words ÷ 180.

- A counter on the description field turns amber past 160 characters, where `head.html` cuts it off.

- System spell check, with every word in `.vscode/cspell.json` treated as known so it isn't underlined.

- When cspell fails in CI, the flagged words are underlined in the editor with two fixes: correct the spelling, or "Add to dictionary". Adding writes the word in lowercase to `cspell.json` in the same PR.

- A focus mode hides the sidebar and toolbar.

**Implementation notes:** wrap `NSTextView` and `UITextView` (TextKit 2) in a shared representable. Parse with [swift-markdown](https://github.com/swiftlang/swift-markdown) for structure, and restyle only the paragraph being edited so long race reports (4,000+ words) stay smooth.

## Images

Images are converted to WebP on the device before they're committed. Commits made through the GitHub API never run your local pre-commit hook, so the app has to do what the hook does.

1.  **Import** from the Photos picker, Files, drag and drop on Mac and iPad, paste, or the share extension.

2.  **Normalize.** Apply the EXIF orientation, convert to sRGB and downscale to a maximum long edge (default 2400 px, adjustable in Settings).

3.  **Strip metadata.** Re-encoding from decoded pixels drops EXIF, GPS and maker notes entirely. A test checks that a GPS-tagged photo comes out with no location data.

4.  **Encode** with libwebp, bundled as a Swift package, at the hook's settings: quality 82 for photos (JPEG/HEIC) and 88 for screenshots (PNG).

5.  **Name** the file in your current style, `<year>_<Topic>_<Words>.webp` (for example `2026_Happy_Valley_Swim.webp`). The name is suggested from the post slug and alt text, and you can edit it.

6.  **Describe.** Alt text is required before publish. The on-device Foundation Models framework can suggest alt text from the image, which you edit.

7.  **Commit** the image into `images/posts/` with the next sync of the post's branch.

Each image card shows the before and after size, such as "4.8 MB HEIC → 410 KB WebP", so a missed compression is obvious. An image library screen lists everything in `images/posts/`, flags images no post references and can reuse an existing image in a new post.

**Safety net:** a small CI step (see Changes needed in the site repo) fails a PR that adds `.jpg`, `.jpeg` or `.png` under `images/`. That covers commits made from the GitHub website as well.

## Preview

The preview renders the post in a `WKWebView` with the live site's own stylesheet. That makes it close enough to judge layout, images and length without running Jekyll.

- **Markup:** a Swift copy of `post.html` and `link_post.html` (title, date, read time, hero image, body, tags), filled from the front matter. Markdown becomes HTML through swift-markdown's HTML formatter.

- **Styles:** the app downloads the compiled CSS and fonts from tomarra.com, caches them and refreshes weekly. When you change `_sass` in the app, the preview shows a "styles may be out of date" badge until the change deploys.

- **Liquid:** only `{{site.baseurl}}` is replaced (with an empty string). Any other Liquid tag shows as a gray placeholder chip.

- **Images not yet on the site** load from the local cache through a custom URL scheme, so a draft's photos show before they're merged.

- **Views:** a post page, a home-page card (to check how `description` or a link post's text reads as an excerpt) and a phone-width toggle.

- **Where it lives:** a split view beside the editor on Mac and iPad (⌘⌥P), a tab on iPhone.

## Site maintenance

Every maintenance task becomes a PR, like a post does, and the sidebar's Site section holds them all. Several small edits can collect on one open `chore/` PR before you merge it.

| Area          | What you can do                                                                                                                                                                                 | Files touched                                              |
|---------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|------------------------------------------------------------|
| All posts     | Search, filter by tag, type or year; open any post in the editor; fix a typo as an `edit/` PR                                                                                                   | `_posts/*.md`                                              |
| Tags          | See every tag with its post count; rename or merge tags across all posts in one PR; spot one-off tags                                                                                           | front matter of affected posts                             |
| Pages         | Edit About and any other page in `_pages/` with the same editor                                                                                                                                 | `_pages/*.md`                                              |
| Site settings | Form fields for title, description, hero title and text, hero image, social links (add, remove, reorder), posts per page                                                                        | `_config.yml`, rewritten so comments and key order survive |
| Assets        | Replace the resume PDF and the headshot; see the image library                                                                                                                                  | `assets/`, `images/`                                       |
| Link health   | List open "Link Checker Report" issues, split them into individual broken links, jump to the post, fix or remove each link, open one `fix:` PR that closes the issue, run the checker on demand | `_posts`, issue comments, `workflow_dispatch`              |
| Dictionary    | View, search, add to and remove from the cspell word list (lowercase enforced)                                                                                                                  | `.vscode/cspell.json`                                      |
| Activity      | Open PRs, recent merges, recent deploy runs with their status                                                                                                                                   | read only                                                  |

**Editing** `_config.yml` **without damage:** the app edits values in place (YAML node editing that keeps comments) rather than re-serializing the whole file. The diff for a hero-text change is one line.

**Out of scope for v1:** theme, layout and SCSS editing. Those stay in your code editor.

## Capture

Two share extensions get ideas into the app quickly. Both create a local draft that becomes a branch and draft PR on first sync.

- **From Safari or any app that shares a URL:** opens a small composer prefilled as a link post. It has the page title (editable), `link_url`, a commentary field and tags. Choose "Save draft" or "Open in Masthead". A shared text selection comes in as a blockquote.

- **From Photos:** pick one or more photos, then choose "New post", "New note" or "Add to draft …". Images go through the full Images pipeline, including metadata stripping, before anything is stored.

- **Quick note:** a widget and a Control Center control open a blank note, and an App Intent lets Shortcuts and Siri create a note or link post from text.

- **Hand-off:** the extension saves into a shared App Group container. The main app picks it up and syncs, so the extension never needs network access or credentials.

## Architecture and tech stack

The project is one Xcode project with a multiplatform SwiftUI app, a share extension and a widget extension, sitting on six local Swift packages. The site logic lives in a pure-Swift package that can be tested against all 78 real posts.

![Architecture](diagrams/architecture.png)

app architecture · 5 layers

Each layer uses only the layers below it. Only GitHubKit talks to the network, and nothing in the app talks to tomarra.com except the preview's CSS fetch and the post-deploy check.

| Module         | Responsibility                                                                                                                       | Depends on         |
|----------------|--------------------------------------------------------------------------------------------------------------------------------------|--------------------|
| **SiteKit**    | Post types, front-matter parse and write, slugs, filenames, permalinks, tags, cspell list, `_config.yml` editing. No UI, no network. | Yams               |
| **GitHubKit**  | Async REST and GraphQL client: branches, commits, PRs, checks, workflow runs, issues. Rate-limit aware.                              | Foundation only    |
| **SyncEngine** | Maps local drafts to branches and PRs, decides when to commit, detects conflicts, polls status.                                      | SiteKit, GitHubKit |
| **EditorKit**  | TextKit 2 editor for Write and Markdown modes, attachment cards, cspell underlines.                                                  | swift-markdown     |
| **MediaKit**   | Image import, orientation, resize, metadata strip, WebP encoding, naming.                                                            | libwebp            |
| **PreviewKit** | HTML templates, CSS cache, `WKWebView` scheme handler.                                                                               | swift-markdown     |
| **CaptureKit** | Hand-off from the extensions: pending captures in the App Group container, `masthead://` links. No UI, no network, no Keychain.     | Foundation only    |

**Platforms and UI:** iOS, iPadOS and macOS 27, built with Xcode 27. A three-column `NavigationSplitView` (sections → list → editor plus inspector) on Mac and iPad collapses to a stack on iPhone. The app uses the standard 27-series toolbar and Liquid Glass look, with no custom chrome.

**Local storage:** SwiftData holds a cache, not a second source of truth:

- `DraftDocument`: local text, the branch, the head commit it was last synced to, a dirty flag.

- `PostIndex`: metadata for every post on `main`, for fast search and tag counts. *(As built in M1: a JSON file in Caches plus post texts cached by blob oid, since it's a disposable cache; drafts in M2 use SwiftData.)*

- `PRSnapshot`: last-seen PR, check and deploy state.

GitHub carries everything across devices. Preferences sync through iCloud key-value storage.

**Auth:** a fine-grained personal access token scoped to `tomarra/tomarra.github.io` only, stored in the Keychain with iCloud Keychain sync so you enter it once. A GitHub App with device-flow sign-in can come later if token rotation gets annoying.

**Background:** on iOS, `BGAppRefreshTask` checks open PRs and sends local notifications for "Checks passed", "Checks failed" and "Live on tomarra.com". On Mac, the same polling runs while the app is open. There is no server, so no webhooks.

**Dependencies (kept lean):** swift-markdown (Apple), Yams (YAML), libwebp. Everything else uses system frameworks: SwiftUI, SwiftData, TextKit 2, WebKit, PhotosUI, LinkPresentation, Foundation Models and App Intents.

**Testing:** a golden-file test loads every post in the site repo, parses it and writes it back. The output must match byte for byte, so the app can never reformat an old post you only meant to fix a typo in.

## GitHub integration

The whole app runs on about a dozen GitHub API calls. Commits go through the GraphQL `createCommitOnBranch` mutation, which writes several files in one call, rejects stale writes through `expectedHeadOid` and makes commits GitHub signs as Verified.

| Step                                | API                                                                                                                         |
|-------------------------------------|-----------------------------------------------------------------------------------------------------------------------------|
| Index `main` (posts, pages, images) | GraphQL `repository.object(expression: "main:_posts")` tree entries; refetch only when the tree SHA changes                 |
| Read one file                       | GraphQL blob `text`, or REST contents for binaries                                                                          |
| Create the branch                   | REST `POST /repos/{o}/{r}/git/refs` from `main`'s head                                                                      |
| Commit text and images together     | GraphQL `createCommitOnBranch` with `fileChanges` (additions are base64; deletions cover renames)                           |
| Open the draft PR                   | REST `POST /pulls` with `draft: true`                                                                                       |
| Ready for review                    | GraphQL `markPullRequestReadyForReview`                                                                                     |
| Check status and errors             | REST `GET /commits/{sha}/check-runs`, then `/check-runs/{id}/annotations` for cspell words and build errors                 |
| Merge                               | REST `PUT /pulls/{n}/merge`, `merge_method: squash`, `commit_title` = the PR title; or GraphQL `enablePullRequestAutoMerge` |
| Delete the branch                   | Automatic with the repo setting below; otherwise REST `DELETE /git/refs/heads/{branch}`                                     |
| Deploy status                       | REST `GET /actions/workflows/jekyll_deploy.yml/runs?head_sha={merge sha}`                                                   |
| Link checker                        | REST issues filtered by label `automated issue`; `POST /actions/workflows/site_link_check.yaml/dispatches` to run on demand |

**Token permissions** (fine-grained PAT, this repo only): Contents read/write, Pull requests read/write, Issues read/write, Actions read/write. Metadata read is included automatically. Check runs can be read without a separate permission because the repo is public.

**Polling budget:** an open PR is polled every 15 s while it's on screen and every 2 min otherwise, using ETags. That is a few hundred requests an hour at most, well under the authenticated limit of 5,000 per hour.

**Recommended repo settings** (one-time, set by hand):

- [ ] Turn on "Allow auto-merge" and "Automatically delete head branches"

- [ ] Squash merge only, with "Default to pull request title" as the commit message

- [ ] A ruleset on `main` that requires the Validate PR Title, Validate Build and Validate Spelling checks. This also makes auto-merge wait for green.

## Changes needed in the site repo

The app needs no site changes to ship posts and link posts. Notes need a new layout, and reviewing the repo turned up two existing bugs worth fixing in the same pass.

| \#  | Change                                                                                                 | Why                                                                                                                                                              | When      |
|-----|--------------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------|-----------|
| 1   | Fix `feed.json`: `post.link` → `post.link_url`                                                         | Link posts store `link_url`, so the JSON feed never emits `external_url` today                                                                                   | Any time  |
| 2   | Fix the `og:image` and `twitter:image` paths in `head.html` for posts                                  | A post's `image` is a bare filename, so `absolute_url` produces `tomarra.com/<file>.webp` rather than `/images/posts/<file>.webp`, and social previews get a 404 | Any time  |
| 3   | Add a "no JPG/PNG under `images/`" step to `pull_request.yaml`                                         | API commits skip the pre-commit hook; this keeps the WebP-only rule enforced                                                                                     | Before M2 |
| 4   | Add `_layouts/micro.html`: no title, the date as the permalink text, full content                      | New short-post type                                                                                                                                              | M4        |
| 5   | Teach `article-content.html` to render `micro` posts inline on the home page                           | Today it handles only `post` and `link_post`, so a note would show as an empty card                                                                              | M4        |
| 6   | Title fallbacks for `micro` in `feed.xml`, `search.json` and `archive.html` (first words, or the date) | Those templates assume every post has a title                                                                                                                    | M4        |

Items 1 and 2 make good first real tests of the app's chore flow in M3. Item 3 edits a workflow file, which the app's token deliberately can't touch (no Workflows permission), so do it by hand.

## Milestones

Six milestones, each ending on a gate you can check. You'll be publishing real posts from the app after M3, and everything after that adds reach and upkeep.

![Milestones](diagrams/milestones.png)

milestones M0 to M5 · each closes on a gate

M0 goes first because the round-trip test and the libwebp spike are the two things most likely to force a change in design. Each milestone maps cleanly to a batch of issues in the app repo.

## Risks and open questions

| Risk                                                                     | Impact                                                                 | Mitigation                                                                                                            |
|--------------------------------------------------------------------------|------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------|
| Kramdown (Jekyll) and CommonMark (swift-markdown) disagree on edge cases | The preview differs slightly from the live page                        | The preview is explicitly rough; the CI build is the real check; the golden-file test covers how the app writes files |
| The editor reformats an old post while you fix a typo                    | Noisy diffs, possible breakage                                         | Text is stored as markdown, never regenerated; a byte-identical round-trip test runs on every post                    |
| libwebp packaging on the 27-series SDKs                                  | Images can't be encoded on-device                                      | Prove it in M0; fallback is to commit JPEG to a branch and let a CI step convert it                                   |
| The fine-grained token expires (1-year maximum)                          | Syncing stops                                                          | The app warns 14 days ahead and links to the token settings page                                                      |
| Polling only, with no webhooks                                           | Notifications can lag on iOS when the system delays background refresh | Acceptable for one user; the status in the app is always current when it's open                                       |
| Draft PRs run CI on every sync                                           | Noise in the Actions tab                                               | Free for a public repo; the 60-second idle debounce keeps runs to a handful per writing session                       |

**Open questions** (decided items checked, Dec 2, 2026)

- [x] App name: Masthead.

- [x] Maximum image size: 2400 px long edge, adjustable in Settings.

- [x] Slugs: title words as typed, joined with hyphens. Notes use the first five words, or the time (`1432`) when a note starts with an image.

- [ ] Should the app also open PRs for `_sass` and layout tweaks later, or does that stay in your code editor for good?

- [x] Bundle ID `com.tomarra.masthead`, personal Apple developer team (`KXYM4B4J29`), separate from Cloudgate Studios.

## Sources

- [tomarra/tomarra.github.io](https://github.com/tomarra/tomarra.github.io): repo reviewed at commit `3591926` (layouts, `_config.yml`, workflows, pre-commit hook, 78 posts)

- [GitHub changelog: createCommitOnBranch](https://github.blog/changelog/2021-09-13-a-simpler-api-for-authoring-commits/)

- [What's new in SwiftUI (WWDC26)](https://developer.apple.com/wwdc26/guides/swiftui/)

- [What's new in iOS 27](https://developer.apple.com/wwdc26/guides/ios/)

- [swift-markdown](https://github.com/swiftlang/swift-markdown)
