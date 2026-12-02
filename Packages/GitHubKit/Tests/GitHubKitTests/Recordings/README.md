# GitHub API recordings

Responses replayed by `RecordedTransport` in the GitHubKit tests. No test talks to the live API.

Recorded from the live API against `tomarra/tomarra.github.io` at `3591926` (read-only calls):

- `ref-main.json`, `ref-missing.json`: `GET /repos/{o}/{r}/git/ref/heads/{branch}`
- `tree-posts.json`, `tree-missing.json`: GraphQL `repository.object(expression:)` on a tree
- `blob-artemis.json`: GraphQL `repository.object(expression:)` on a blob
- `blobs-batch.json`: GraphQL aliased `repository.object(oid:)` lookups, one oid missing
- `repo.json`: `GET /repos/{o}/{r}`, trimmed to the fields the app reads
- `unauthorized.json`: any REST call with a bad token

Written by hand from GitHub's documented response shapes, because recording them would change the
site repo (branches, commits, PRs):

- `create-ref.json`, `create-ref-exists.json`: `POST /repos/{o}/{r}/git/refs`
- `commit.json`, `commit-stale.json`: GraphQL `createCommitOnBranch`
- `pull-create.json`: `POST /repos/{o}/{r}/pulls`, trimmed

Re-record the hand-written ones against a scratch repo once one exists, and check the shapes still match.
