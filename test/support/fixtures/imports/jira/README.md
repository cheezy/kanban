# Recorded Jira Cloud responses

Real responses from the purpose-built Jira test site described in
`docs/plans/jira-import-test-site.md`, recorded on 2026-12-12 for task W3052
and scrubbed before they were committed. Adapter tests load them with
`Kanban.JiraFixtures.load!/1` and serve them from `Req.Test` stubs. A new
adapter adds `config :kanban, <Adapter>, req_options: [plug: {Req.Test, <Adapter>}]`
to `config/test.exs` (with `retry: false`, so the 429 fixture doesn't wait)
the way `Kanban.Webhooks.Transport` is tested, then stubs each endpoint with
`Req.Test.json(conn, Kanban.JiraFixtures.load!("search_jql_page_1"))`.

Don't hand-edit a fixture into something the site never returned. Re-record
it instead, and keep `test/support/jira_fixtures_test.exs` passing: it fails
the build if a site name, email address, account id, token or avatar URL
comes back.

## How they were made

Each request was made with a classic API token (Basic auth) against the test
site's own host, as the account that owns the site. The responses were
written as they came, pretty-printed, then scrubbed:

| Real value | Replaced with |
|---|---|
| The site's host and its first label (also inside group names) | `example-site.atlassian.net`, `example-site` |
| The account's email address | `importer@example.com` |
| The account id | `000000:00000000-0000-0000-0000-000000000001` |
| The account's display name and its parts | `Test Importer` |
| Every `avatarUrls` value | `https://avatar.example/<size>.png` |
| The account's profile time zone | `Etc/GMT+5` (the same offset) |
| One personal photo's file name | `photo.jpeg` |
| Any Atlassian token shape | `[token removed]` (none was in these responses) |

Each value was replaced in its raw form and its URL-encoded form: user
objects' `self` links carry the account id as `accountId=<id>` with the colon
encoded as `%3A`. The scrub test checks the raw text and a percent-decoded
copy of every file, so an encoded copy that comes back fails it too.

Everything else, including issue keys, Media Services ids in ADF media nodes
and attachment ids, is as Jira returned it.

## The files

| Fixture | Request |
|---|---|
| `myself` | `GET /rest/api/3/myself` |
| `server_info` | `GET /rest/api/3/serverInfo` |
| `project_search` | `GET /rest/api/3/project/search?keys=STRA&keys=STRB&expand=description,lead,issueTypes` |
| `board_list` | `GET /rest/agile/1.0/board?projectKeyOrId=STRA` |
| `board_configuration` | `GET /rest/agile/1.0/board/{id}/configuration` for the STRA board |
| `filter` | `GET /rest/api/3/filter/{id}` for that board's filter |
| `board_sprint` | `GET /rest/agile/1.0/board/{id}/sprint` (closed, active and future sprints) |
| `field` | `GET /rest/api/3/field` (with the test custom fields, two named Notes) |
| `priority_search` | `GET /rest/api/3/priority/search` |
| `status` | `GET /rest/api/3/status` |
| `issuetype` | `GET /rest/api/3/issuetype` |
| `issue_link_type` | `GET /rest/api/3/issueLinkType` |
| `timetracking_options` | `GET /rest/api/3/configuration/timetracking/options` |
| `approximate_count` | `POST /rest/api/3/search/approximate-count` with `{"jql": "project in (STRA, STRB)"}` |
| `search_jql_page_1` | `POST /rest/api/3/search/jql`, JQL `project in (STRA, STRB) AND key != STRA-9 ORDER BY key ASC`, `maxResults` 4, `fields` `*all`, `expand` `changelog`: a first page with a `nextPageToken` |
| `search_jql_page_2` | The same request with page 1's `nextPageToken` |
| `search_jql_last_page` | JQL `project = STRB ORDER BY key ASC`, `maxResults` 50: a last page, `isLast` true and no `nextPageToken` |
| `search_jql_media_and_cut_short` | JQL `key in (STRA-17, STRA-29)`: STRA-17's description and a comment hold editor-made media nodes; STRA-29's embedded comments (20 of 60) and changelog (40 of 106) are cut short |
| `issue_comment_page_1`, `issue_comment_page_2` | `GET /rest/api/3/issue/STRA-29/comment` with `startAt` 0 and 50, `maxResults` 50 |
| `issue_changelog_page_1`, `issue_changelog_page_2` | `GET /rest/api/3/issue/STRA-29/changelog` with `startAt` 0 and 100, `maxResults` 100 |
| `rate_limited_429`, `rate_limited_429.headers` | The body and rate-limit headers of the first `429` from a burst of 160 `GET /rest/api/3/serverInfo` requests, 40 at a time |

STRA-9 is left out of the search pages on purpose: its description holds a
made-up string shaped like an Atlassian API token, which belongs on the test
site but not in the repository. Attachment content (`GET
/rest/api/3/attachment/content/{id}?redirect=false`) is binary and has no
fixture here, and the Phase 3 write-back calls are not recorded.
