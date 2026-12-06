# GitHub API recordings

Responses replayed by `RecordedTransport` in the GitHubKit tests. No test talks to the live API.

Recorded from the live API against `tomarra/tomarra.github.io` at `3591926` (read-only calls):

- `ref-main.json`, `ref-missing.json`: `GET /repos/{o}/{r}/git/ref/heads/{branch}`
- `tree-posts.json`, `tree-missing.json`: GraphQL `repository.object(expression:)` on a tree
- `blob-artemis.json`: GraphQL `repository.object(expression:)` on a blob
- `blobs-batch.json`: GraphQL aliased `repository.object(oid:)` lookups, one oid missing
- `repo.json`: `GET /repos/{o}/{r}`, trimmed to the fields the app reads
- `unauthorized.json`: any REST call with a bad token
- `pull-merged.json`, `pull-files.json`: `GET /repos/{o}/{r}/pulls/100` and its `/files`, trimmed (recorded at PR #100)
- `check-runs.json`, `check-annotations.json`: `GET /commits/{sha}/check-runs` and `/check-runs/{id}/annotations` for a
  commit whose Validate Spelling failed (`d267ec9`, June 2026), trimmed
- `deploy-runs.json`: `GET /actions/workflows/jekyll_deploy.yml/runs?head_sha=…`, trimmed
- `compare-ahead.json`, `compare-behind.json`: `GET /repos/{o}/{r}/compare/{base}...{head}` between `03939d5` and
  `bc29c07`, both ways (Dec 2026), trimmed to the status and counts
- `issues-link-report.json`: `GET /repos/{o}/{r}/issues?labels=automated%20issue&state=open` (Dec 2026, the open
  "Link Checker Report" #101), trimmed to the fields the app reads

Written by hand from GitHub's documented response shapes, because recording them would change the
site repo (branches, commits, PRs):

- `create-ref.json`, `create-ref-exists.json`: `POST /repos/{o}/{r}/git/refs`
- `commit.json`, `commit-stale.json`: GraphQL `createCommitOnBranch`
- `pull-create.json`, `pull-create-exists.json`: `POST /repos/{o}/{r}/pulls`, trimmed
- `pulls-open.json`: `GET /repos/{o}/{r}/pulls?state=open`, one draft post PR and one Dependabot PR
- `pull-update.json`, `pull-close.json`: `PATCH /repos/{o}/{r}/pulls/{n}` (title; state closed)
- `pull-auto-merge.json`: `GET /repos/{o}/{r}/pulls/{n}`, open with auto-merge on
- `ready-for-review.json`: GraphQL `markPullRequestReadyForReview`
- `auto-merge.json`, `auto-merge-clean.json`: GraphQL `enablePullRequestAutoMerge`, and its error when the PR can merge now
- `pull-merge.json`, `pull-merge-not-mergeable.json`: `PUT /repos/{o}/{r}/pulls/{n}/merge` (200; 405)
- `issues-with-pull.json`: `GET /repos/{o}/{r}/issues`, one pull request (which the issues API lists too) and one issue with a null body
- `dispatch-forbidden.json`: `POST /actions/workflows/{file}/dispatches` with a token lacking Actions write (403); a
  dispatch that works answers 204 with no body

Re-record the hand-written ones against a scratch repo once one exists, and check the shapes still match.
- `secondary-rate-limit.json`: a 403 for a secondary rate limit that sends no `Retry-After` (written by hand from
  GitHub's documented message)
- `graphql-rate-limited.json`: GraphQL's rate limit, a 200 whose error has `type: RATE_LIMITED` (written by hand)
