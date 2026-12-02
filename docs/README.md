# Masthead: planning bundle

Planning docs for a native Mac, iPad and iPhone app that writes, publishes and maintains tomarra.com
(Jekyll, [tomarra/tomarra.github.io](https://github.com/tomarra/tomarra.github.io)) through pull requests.
"Masthead" is a working name.

## What's in here

| Path | What it is |
| --- | --- |
| `SPEC.md` | The full plan and tech spec in markdown: decisions, post lifecycle, content model, editor, images, preview, maintenance, capture, architecture, GitHub API map, site changes, milestones, risks |
| `Masthead-Spec.pdf` | The same spec as a PDF, diagrams included |
| `diagrams/*.png` | Post lifecycle, architecture and milestone diagrams, linked from SPEC.md |
| `storyboards/png/` | Screenshots of every storyboard screen (Mac, iPad, iPhone), plus the Markdown-mode and "Live" states |
| `storyboards/html/index.html` | Clickable storyboards. Open in a browser; no server needed |
| `storyboards/source/` | The original design-canvas source files (`.dc.html`) and layout (`canvas.json`) |
| `KICKOFF.md` | The first prompt for the coding session (M0) |

## Storyboard screens

| Screen | File | Interactive |
| --- | --- | --- |
| Mac editor | `Main` | Write/Markdown toggle, inspector toggle, Publish links to the publish flow |
| Mac publish flow | `MacPublish` | Failed spelling, add to dictionary, checks pass, merge, deploy, live |
| Mac link health | `MacSite` | Static |
| iPad editor and preview | `IPad` | Static |
| iPhone posts | `PhoneList` | Tabs, new-post menu |
| iPhone editor | `PhoneEditor` | Write/Markdown toggle |
| iPhone share extension | `PhoneShare` | Save and confirmation |

Sample text comes from the Happy Valley 70.3 post, with a few invented lines. Link URLs and page titles are placeholders.

## Decisions locked in

- Every change is a PR so the site's checks run; the app opens, watches and merges PRs.
- Drafts are GitHub draft PRs on their own branch; the repo is the source of truth.
- Styled-markdown editor with a toggle to raw markdown; the stored text is always markdown.
- Post types: `post`, `link_post`, and a new short `micro` type.
- iOS, iPadOS and macOS 27, SwiftUI, GitHub REST + GraphQL API, no on-device git.
- App repo lives under the `tomarra` GitHub account; TestFlight only.
- Cross-posting is out of scope.
