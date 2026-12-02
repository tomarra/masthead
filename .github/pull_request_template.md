## What changed and why

<!-- The behavior that changed and the reason for it. Link the issue or milestone (M1, M2…). -->

## Verification

**Checked:**

<!-- Tests you ran, and the platforms and simulators you looked at. -->

**Not checked:**

<!-- Anything you couldn't verify, so nobody assumes it was. Write "Nothing" if that's the case. -->

Screenshots for visual changes:

<!-- Before and after, where it helps. -->

## Checklist

Delete anything that doesn't apply to this change.

- [ ] Title is a semantic commit title, e.g. `feat(m1): …`; it becomes the commit on main
- [ ] Tests pass: `scripts/test.sh all`
- [ ] Posts still round-trip byte for byte; new site parsing has tests against `Packages/SiteKit/Tests/Fixtures`
- [ ] GitHub calls are tested against recordings, never the live API
- [ ] Images bound for the site are WebP with no metadata
- [ ] No new dependencies beyond swift-markdown, Yams and libwebp (or they were agreed first)
- [ ] Nothing secret or personal in the diff: this repo is public
- [ ] Screen copy follows the storyboards in `docs/storyboards/`
- [ ] Related docs are updated
