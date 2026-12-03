# Link Checker Report fixtures

Bodies of "Link Checker Report" issues that the site's `site_link_check.yaml` workflow (lychee-action)
opened on `tomarra/tomarra.github.io`, copied verbatim with `gh api repos/{o}/{r}/issues/{n} --jq .body`:

- `issue-101.md`: Nov 2026, lychee's newer format: `* [TIMEOUT] <url> (at 16:22) | reason`, plus redirects
- `issue-41.md`: Jan 2025, the older format: `* [403] [url](url) | reason`
- `issue-37.md`: Jun 2023, the older format with `[ERR]` and a Liquid URL from a layout

Written by hand in the newer format, because no real report has had one yet:

- `issue-sample-404.md`: a 404 and a network error in `<url> (at line:col)` form

`lycheeignore.txt` is the site's `.lycheeignore` at the time, for the Ignore edit.
