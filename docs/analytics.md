# Analytics

Stride counts visits and sign-ups with [Umami](https://umami.is), a
cookie-free, open-source analytics service that runs on Umami Cloud or on a
host you run yourself. This page is for contributors and operators: how
analytics is switched on, which pages load the tracker, which events it sends,
how to add an event, and how to set up the funnel and goal in the Umami
dashboard. The module docs of
[`KanbanWeb.Analytics`](../lib/kanban_web/components/analytics.ex) are the
full reference.

Analytics answers one question the page views alone cannot: which page or
channel produced a user. Umami's funnel, goal and attribution reports need a
conversion step, so the sign-up is sent as an event from the visitor's own
browser, in the same Umami session as the page views before it.

## Configuration

Analytics is off unless all three variables are set. `config/runtime.exs`
reads them in every environment and sets `config :kanban, :umami`.

| Variable | Value | Umami Cloud |
|---|---|---|
| `UMAMI_SCRIPT_URL` | The tracker script, an `https` URL | `https://cloud.umami.is/script.js` |
| `UMAMI_WEBSITE_ID` | The website's UUID from the Umami dashboard | (from the dashboard) |
| `UMAMI_HOST_URL` | Where the tracker sends events, an `https` URL | `https://gateway.umami.is` |

Every value is public: the website id is printed in the HTML of every page
that loads the tracker. Set them as deployment secrets or plain environment
variables, for example with `fly secrets set` on Fly.io. Each value is trimmed
and a blank one counts as unset.

The boot stops, naming the variable and never printing its value, when:

- one or two of the three are set (set all three or none),
- a URL is not `https`, has a host that is not a plain DNS name (a `*`, `;`
  or quote would widen or break the CSP), or carries user info,
- the website id is not a UUID.

`KanbanWeb.Analytics.config/0` checks the configuration again at runtime and
returns `nil` for anything partial or malformed, so a bad application
environment turns analytics off rather than rendering a broken tag.

Nothing is set in `config/test.exs` or in the development config, so tests
and the dev server run with analytics off. Tests that need it put fake values
with `Application.put_env(:kanban, :umami, ...)` in a module that is not
async, and restore the environment afterwards; see
[`analytics_test.exs`](../test/kanban_web/analytics_test.exs).

## Which pages load the tracker

A page loads the tracker only when it opted in with the `:analytics` assign
and Umami is configured. The assign is off by default, so a new page, and in
particular a new signed-in page, never loads the tracker by accident. Pages
opt in in three ways:

- **Controller pages** pipe through the `:put_analytics` pipeline
  (`KanbanWeb.Plugs.PutAnalytics`). The router uses it for the public page
  scope: the home page, `/about`, `/pricing`, `/privacy`, `/product`,
  `/workflows`, the legal pages, `/changelog`, `/docs`, `/integrations` and
  `/compare`.
- **Public LiveView sessions** list `{KanbanWeb.AnalyticsOnMount, :track}` in
  their `on_mount`: `:public` (`/issue`, `/demo`) and `:public_app_shell`
  (`/resources`).
- **Single LiveViews** declare `on_mount {KanbanWeb.AnalyticsOnMount, :track}`
  themselves. Only `/users/register`, `/users/log-in` and
  `/users/confirmation-pending` do this, because the `:current_user` session
  they share also holds the token pages.

Signed-in pages (boards, settings, admin) and pages with a token in their path
(`/users/confirm/:token`, `/users/reset-password/:token`,
`/invitations/:token`) never opt in. A signed-in person still loads the
tracker on a public page such as `/pricing`, because the assign follows the
route, not the person. [`analytics_test.exs`](../test/kanban_web/analytics_test.exs)
walks every path in `KanbanWeb.SeoXML.public_paths/0` and pins which
sessions and views opt in.

The tag is rendered once, in the `<head>` of the root layout of the first
full page load, before `app.js`. Live navigation inside one live_session keeps
that layout, so a page reached only by live navigation from an opted-in page
is counted too; within `:current_user` that can only be another token-free
account page, such as `/users/forgot-password`.

### What the tag carries

```heex
<script defer src={script_url} nonce={@nonce}
  data-website-id={website_id}
  data-host-url={host_url}
  data-domains={KanbanWeb.Endpoint.host()}
  data-exclude-search="true"
  data-exclude-hash="true"
  data-before-send="strideAnalyticsBeforeSend">
</script>
```

- `data-exclude-search` and `data-exclude-hash` keep the query string and the
  fragment out of every URL Umami records, because some URLs can carry
  tokens. `/users/confirmation-pending` no longer carries the new account's
  email in its URL: it arrives in the signed session (W3019).
- `data-before-send` names a function in
  [`assets/js/analytics.js`](../assets/js/analytics.js) that also strips the
  query string and fragment from the page URL and the referrer before the
  tracker sends anything, on tracker versions that support the hook. It is
  defence in depth for the referrer, which the two exclude flags do not
  necessarily cover.
- `data-domains` counts only the canonical host, so a staging or local copy
  that shares the website id records nothing.
- Nothing identifies a visitor: no `umami.identify`, no `data-distinct-id`,
  no cookie, and no consent banner is needed.

## The Content Security Policy

When Umami is configured, `KanbanWeb.Plugs.CspNonce` adds exactly two sources:
the script's origin to `script-src`, and a `connect-src` directive with
`'self'` plus the origin of `UMAMI_HOST_URL`. `'self'` keeps the LiveView
socket and its long-poll fallback working, as `default-src 'self'` did before.
No wildcard is ever added, and without the configuration the policy is exactly
the one every page had before. The widening applies to every browser page,
because the policy is set before the router knows whether the page opted in;
pages that do not load the tracker simply never use it.

### The Google Ads widening

The Google Ads tag (`KanbanWeb.GoogleAds`, W2945) is handled differently: its
origins are never added site-wide. `KanbanWeb.Plugs.PutGoogleAds`, through the
router's `:put_google_ads` pipeline, calls `CspNonce.put_policy/2` with
`KanbanWeb.GoogleAds.csp_sources/0` on five routes only: `/`, `/pricing`,
`/resources` (the index, not `/resources/:id`), `/users/register` and
`/users/confirmation-pending`. It does so only when
`KanbanWeb.GoogleAds.enabled?/1` is true for the visitor. Every other page keeps
the default policy, and with Google Ads disabled no route's policy changes.

On those pages `script-src` adds `https://www.googletagmanager.com`, and
`connect-src` and `img-src` add `https://www.google.com`,
`https://googleads.g.doubleclick.net`, `https://www.googleadservices.com`,
`https://www.googletagmanager.com` and `https://ad.doubleclick.net`, which
gtag sends its `/ccm/s/collect` hits to after a visitor accepts. When Umami is also configured, `connect-src`
lists `'self'`, the Umami origin and the Google origins once each. `script-src`
stays nonce-based. `put_policy/2` raises on a wildcard or anything that is not
an exact `https://` origin. No `frame-src` is added, because gtag sends
conversion hits as fetch, beacon or image requests. Regional Google domains
such as `google.ca` are not listed. If the staging check shows a CSP violation
for either one, add the exact origin to `csp_sources/0` rather than a wildcard.

### The Meta Pixel widening

The Meta Pixel (`KanbanWeb.MetaPixel`, W3021) is widened by the same plug, on
the same five routes, only when `KanbanWeb.MetaPixel.enabled?/1` is true for
the visitor. `script-src` adds `https://connect.facebook.net`, and
`connect-src` and `img-src` add `https://www.facebook.com`, from
`KanbanWeb.MetaPixel.csp_sources/0`. No `frame-src` is added, because the
pixel's noscript and iframe variants are never used, and `script-src` stays
nonce-based.

`put_policy/2` replaces the header, so `KanbanWeb.Plugs.PutGoogleAds` calls it
once, with the sources of every enabled vendor merged per directive by
`CspNonce.merge_sources/1` (a plain `++` would repeat `:script_src`, and the
policy reads only the first). With Google Ads alone the header is exactly what
it was before the Meta Pixel; with the Meta Pixel alone it carries only Meta's
origins; with both, one header lists Google's origins and then Meta's; with
neither, no route's policy changes. The plug assigns `:google_ads` and
`:meta_pixel` per vendor.

LiveView sends the header only with the first HTTP response, so live
navigation keeps the first page's policy. From `/resources` to
`/resources/:id` the widened policy stays. From `/users/log-in` to
`/users/register` the default one stays. The tag must not send hits after a
live navigation away from a landing page. To check the routes, run
`curl -I` against each page with the flag on and fake configuration, and look
for the Google origins in `content-security-policy`.

## The events

Page views are sent by the tracker itself. The events are:

| Event | Properties | Sent when | Sent by |
|---|---|---|---|
| `signup` | none | A registration succeeded; sent once, from `/users/confirmation-pending` | The `AnalyticsSignup` hook |
| `install-command-copied` | `runtime`: the runtime slug, such as `codex` | The visitor copies text from an install command on `/integrations/:runtime` | The copy listener in `analytics.js` |
| `get-started-clicked` | `location`: `nav`, `hero`, `closing`, `pricing`, `product`, `workflows` or `demo` | A sign-up call to action is clicked | The tracker, from `data-umami-event` |
| `github-clicked` | `location`: `footer`, `docs-source`, `integration-listing`, `integration-docs`, `integration-install-note`, `security`, `workflows`, `workflows-runtime`, `compare-corrections`, `changelog` or `issue` | A GitHub link is clicked | The tracker, from `data-umami-event` |

The Google Ads sign-up conversion is not a Umami event: it goes to Google,
from the `GoogleAdsSignup` hook on the same page, and only after the visitor
accepted ad measurement. "The Google Ads tag" below describes it. The Meta
Pixel's `CompleteRegistration` conversion is not a Umami event either: it goes
to Meta, from the `MetaPixelSignup` hook on the same page, under the same
consent. "The Meta Pixel tag" below describes it.

Every property is a fixed string or a runtime slug that must match
`^[a-z0-9-]{1,40}$`. No event carries an email address, a token, a user or
account id, or a board name or any task text.

### How the signup event fires once

1. `UserSessionController.register/2` puts the one-shot flash flag
   `:analytics_signup` on a successful registration only, then redirects to
   `/users/confirmation-pending`.
2. `KanbanWeb.UserLive.ConfirmationPending` reads the flag and renders a
   hidden `#analytics-signup-event` element with `phx-hook="AnalyticsSignup"`,
   only when Umami is configured. It does not clear the flash, because the
   connected mount must see it too.
3. The hook calls `umami.track("signup")` once per page load, and does
   nothing when the tracker did not load (an ad blocker, say).

A flash is consumed by the request that reads it, so a reload or a direct
visit renders no element, and a LiveView reconnect receives no flash. A failed
registration sets no flag. The event is never sent from the server to Umami's
`/api/send`, because a server-side event would not join the visitor's Umami
session and the funnel could not use it.

## How to add an event

1. Choose a short kebab-case name and fixed properties. Never put personal
   data, a token, an id or board content in a property.
2. For a click, add `data-umami-event="<name>"` and one
   `data-umami-event-<property>="<value>"` per property to the link. The
   tracker sends it; no JavaScript is needed.
3. For anything else, call `umamiTrack(win, "<name>", {...})` from
   `analytics.js`, which does nothing when the tracker is missing and returns
   false when reading or calling the tracker throws, and add a
   `node --test` case to
   [`analytics.test.mjs`](../assets/js/analytics.test.mjs).
4. Add the event and its allowed values to the allow-lists in
   `analytics_test.exs` and to the table above.

## Setting up the dashboard

The funnel and the goal are set up by hand in the Umami dashboard, once per
website:

1. **Goal:** add a goal for the event `signup`.
2. **Funnel:** add a funnel with three steps: a landing page (for example
   `/` or `/pricing`), then the page `/users/register`, then the event
   `signup`.
3. **Attribution:** Umami's attribution report uses the referrer and the UTM
   parameters of the first page view of a session. Because the query string is
   excluded, UTM parameters are not recorded; use the referrer instead, or
   lift the exclusion only for the `utm_` parameters in a follow-up.

## Verifying it

With a Umami test website configured, register a new account on
`/users/register` and copy an install command on `/integrations/codex`. Umami
should show the page views, one `signup` event and one
`install-command-copied` event with `runtime` `codex`, and no recorded URL
should contain a query string or an email address. Then check the
`content-security-policy` header of `/pricing` with and without the `UMAMI_`
variables, and confirm a signed-in board page loads no tracker.

## Google Ads consent

> The operator guide for Google Ads, with its rollout and rollback steps, is
> [Google Ads Conversion Tracking](google-ads.md). This section and the next
> go deeper into the consent module and the tag.

> **Changing the wording.** The prompt and its saved messages use the
> owner-approved generic consent wording (2026-12-04), and the `/privacy`
> section the approved wording for Google Ads. The base version is
> `2026-12-04` (W3022, which made the prompt vendor-aware), and the version a
> stored choice must match adds the enabled vendor set (`consent_version/1`):
> `2026-12-04:google`, `2026-12-04:meta` or `2026-12-04:google+meta`. When
> any of the wording changes, change `@consent_version` in
> `KanbanWeb.GoogleAdsConsent` as well, so every visitor is asked again under
> the new wording.

One prompt and one stored choice cover every enabled ad measurement vendor:
Google Ads, the Meta Pixel, or both. The prompt's paragraph and its saved
messages use the same generic wording for every vendor set and name no
vendor: "May we use advertising cookies to measure whether our ads lead to
sign-ups? They are set only if you accept, and you can change your choice at
any time." The vendors are named on `/privacy`, which the prompt's "How we
use it" link opens. Because the version carries the vendor set,
turning the Meta Pixel on after a visitor accepted the Google-only wording
asks that visitor again.

`KanbanWeb.GoogleAdsConsent.consent_prompt/1` renders in the root, marketing
and app-chrome layouts only while a vendor is enabled: the
`:google_ads_conversion` flag with Google Ads configured, or the
`:meta_pixel_conversion` flag with the Meta Pixel configured. It renders on
the five landing pages, where `KanbanWeb.Plugs.PutGoogleAds` set the
`:google_ads` or `:meta_pixel` assign, and, through `render_prompt?/1` in the
root and app-chrome layouts, on the other pages of their live_sessions
(described below); the marketing layout renders it on landing pages only. On
those other pages it stays hidden
until a live navigation reaches a landing page. `prompt_vendor?/2` says which
vendors the prompt covers; its wording names none of them.
It renders hidden, and `assets/js/google_ads_consent.js` shows it when the visitor has no
valid stored choice. It is a non-modal region, never a dialog. On phones it
sits in the page flow between the nav and the page, so it never covers the
hero call to action; from 640px wide it is pinned to the bottom-left corner,
and the page reserves room under its content while it is open. On pages in
the app shell (`/resources`), which fills the viewport and scrolls its own
`<main>`, an in-flow prompt would overflow the page, so the app-chrome layout
wraps it in `.stride-consent-pinned`: it is pinned at every width, spanning
the width on phones, and the room is reserved inside `#app-shell main`. It does not
trap focus or block the page, Accept and Decline have
the same styling, and nothing is pre-selected. After a choice it closes and an
"Ad measurement choices" pill reopens it. `/privacy` shows the same choice,
and lets the visitor change it, in its `#privacy-ad-measurement` section,
rendered only while Google Ads or the Meta Pixel is enabled.

While Google Ads is enabled, `/privacy` also gives the full disclosure
(W2948): that section names Google LLC as the recipient, lists the pages, the
Google cookies and their 90-day lifetime, what Google receives, and how to
withdraw, and links Google's policies. The "How we use your information",
"Data sharing" and "Cookies and local storage" sections switch to wording that
mentions Google Ads. With the flag off, the page keeps its Umami-only
wording.
`test/kanban_web/controllers/page_controller_test.exs` ("GET /privacy and
Google Ads") pins both states in English and the Google Ads wording in every
locale, and checks that `README.md`, this file and `/security` do not deny
the Google Ads cookies.

While the Meta Pixel is enabled, the same section also carries the
owner-approved Meta Pixel paragraph (W3024): what the pixel sends Meta and
records, that it loads only after the visitor accepts, and that Meta may
combine it with what it already holds. It adds that the page address is sent
to Meta as is, with any ad click and campaign tags such as `fbclid` and `utm`
(unlike Google, which receives it without the query string), the `_fbp` and
`_fbc` cookies and their 90-day lifetime, Meta Platforms as the recipient,
how to withdraw, and links to Meta's privacy and cookie policies. The section
heading reads "Ad measurement" whenever the Meta Pixel is on, and the "How we
use your information", "Data sharing" and "Cookies and local storage"
sections name Meta, Google, or both, to match what is enabled. With its flag
off the page is exactly as above. Every variant of the page shows the same
last-updated date, December 29, 2026, since the "Mobile apps" section changed
all of them. That section (`KanbanWeb.PrivacyMobileApps`) and the "Apple and
Google notification services" line in "Data sharing" name Google whether or not
Google Ads is on, because Google delivers the Android app's notifications, so
the sentences about ads say only what ad measurement sends, never that Google
receives nothing.
`test/kanban_web/controllers/privacy_meta_pixel_test.exs` pins Meta only and
both vendors in English, the Meta wording in every locale, and the page with
the flag off.

The choice is stored in `localStorage` under `stride:google-ads-consent` as
`{"choice": "granted" | "denied", "version": "<consent version>", "at":
"<ISO 8601 timestamp>"}`, and nothing that identifies the visitor. No stored
choice, a choice for another version, a malformed value, or storage that
throws all read as no choice. A choice made in another tab applies at once
through the `storage` event. When storage refuses the write, the choice still
applies to the current page view.

The choice maps to Google Consent Mode v2 signals:

| Choice | `ad_storage` | `ad_user_data` | `ad_personalization` | `analytics_storage` |
| --- | --- | --- | --- | --- |
| No choice | denied | denied | denied | denied |
| Accept | granted | granted | denied | denied |
| Decline | denied | denied | denied | denied |

`ad_personalization` and `analytics_storage` are always denied: the tag is for
conversion measurement only, never remarketing or Google Analytics.

The same choice maps to the Meta Pixel's consent call, `fbq("consent", …)`,
through `metaConsent/1`:

| Choice | Meta Pixel consent |
| --- | --- |
| No choice | revoke |
| Accept | grant |
| Decline | revoke |

`window.strideGoogleAdsConsent.meta()` returns that value, and the
`stride:google-ads-consent` event's `detail` carries it as `meta`. The Meta
Pixel tag (`assets/js/meta_pixel.js`, see "The Meta Pixel tag" below)
queues a revoke on every page load and a grant only once the choice is
Accept, and passes a choice that arrives after the pixel loaded through the
same function. The
consent module itself loads no Google script and pushes nothing to
`dataLayer`. The tag (`assets/js/google_ads.js`, below) reads
`window.strideGoogleAdsConsent.choice()`, or listens for the
`stride:google-ads-consent` window event whose `detail` carries `choice` and
`signals`, and loads only when the choice is granted.

Because the prompt lives in the root layout, which a LiveView live navigation
keeps, it hides itself when a live navigation leaves the landing pages and
shows again when one returns.

The root layout is rendered only by the first full page load, so the other
pages of a live_session that holds a landing page render the prompt too:
`/resources/:id` (with `/resources`), and `/users/log-in`,
`/users/forgot-password`, `/users/two-factor` and the token pages
`/invitations/:token`, `/users/confirm/:token` and
`/users/reset-password/:token` (with `/users/register`). They pipe through `:put_google_ads_prompt`
(`KanbanWeb.Plugs.PutGoogleAdsPrompt`), which assigns `:google_ads_prompt`
but neither widens the CSP nor assigns `:google_ads`. When the Meta Pixel is
enabled it assigns `:meta_pixel_prompt` as well. Each assign follows its own
vendor, and the layouts render the one shared prompt when either is set,
versioned for the vendors that are. There the prompt stays
hidden until a live navigation reaches a landing page, so a visitor who
arrives on an article and then opens `/resources` is still asked.

## The Google Ads tag

`KanbanWeb.GoogleAds.tag_container/1` renders a hidden `#google-ads-tag`
element, carrying the tag id in `data-google-ads-tag` and the request's CSP
nonce, in the root, marketing and app-chrome layouts, only where
`KanbanWeb.Plugs.PutGoogleAds` set `:google_ads`: `/`, `/pricing`,
`/resources`, `/users/register` and `/users/confirmation-pending`. No page
renders a Google script. `assets/js/google_ads.js`, bundled in `app.js` and
installed after the consent module, does nothing without the container. With
it, it:

1. defines `window.dataLayer` and `window.gtag`, and sets the Consent Mode v2
   default to denied for all four signals;
2. once the visitor's choice is granted (`window.strideGoogleAdsConsent.choice()`
   at load, or a later `stride:google-ads-consent` event), and only while the
   path is a landing page, updates consent from the choice, calls
   `gtag("config", <tag id>, ...)` and inserts
   `https://www.googletagmanager.com/gtag/js?id=<tag id>` with the nonce, once
   per full page load;
3. on a later Decline, updates consent to denied. It cannot unload gtag.js.

`page_location` and `page_referrer` are sent with the query string and
fragment removed (a URL can carry a token; the confirmation-pending email
travels in the signed session since W3019, never in the URL): set with
`gtag("set", ...)` for every hit, passed to config with
`url_passthrough: false` and `allow_ad_personalization_signals: false`, and
passed again on the conversion event. Stripping `page_location` also drops a
`gclid` from it. Google's conversion linker is expected to read the click id
from the address bar instead, but that is confirmed only by the staging check
with Tag Assistant (the task's manual verification step), not by a test.
Nothing listens to LiveView page changes, so a live navigation from
`/resources` to `/resources/:id` sends Google no further page hit and never
configures the tag again. The CSP only
changes on a full page load, which is why the container renders only on a
page whose own response widened it.

The conversion reuses the one-shot `:analytics_signup` flash (see "How the
signup event fires once"). `KanbanWeb.UserLive.ConfirmationPending` renders
`KanbanWeb.GoogleAds.signup_conversion/1` beside the Umami signup element:
a hidden `#google-ads-signup-conversion` element with
`phx-hook="GoogleAdsSignup"` and `data-google-ads-send-to="<tag id>/<label>"`,
only while Google Ads is on for the visitor. The hook sends
`gtag("event", "conversion", {send_to})` once per page load, only when the
choice is granted and the tag loaded; a visitor who accepts on that page
after it mounted sends it then. No email, user id or board data is sent, and
enhanced conversions are off. `test/kanban_web/google_ads_routes_test.exs`
pins the five pages. It fails if any other page it checks renders the tag
container or a conversion: every sitemap page, an article, the signed-out
and token pages and two signed-in pages.

## The Meta Pixel tag

[Meta Pixel Conversion Tracking](meta-pixel.md) is the operator's guide: its
configuration and flag, the ad destination URL rule, the Events Manager
settings that must stay off, and how to verify, roll out and roll back. This
section describes the browser code.

`KanbanWeb.MetaPixel.tag_container/1` renders a hidden `#meta-pixel-tag`
element, carrying the pixel id in `data-meta-pixel-id` and the request's CSP
nonce, in the root, marketing and app-chrome layouts beside the Google tag
container, only where `KanbanWeb.Plugs.PutGoogleAds` set `:meta_pixel`: `/`,
`/pricing`, `/resources`, `/users/register` and
`/users/confirmation-pending`. No page renders Meta's inline base code or its
`noscript` image, which would send a hit without consent.

The same five routes also carry the `facebook-domain-verification` meta
element in the head (`KanbanWeb.MetaPixel.domain_verification/1`), for every
visitor and whatever the flag says, so Meta can verify the domain. It is a
plain meta tag with a public code, not Meta code: it loads no script and sends
nothing to Meta. [Domain verification](meta-pixel.md#domain-verification) has
the details.
`assets/js/meta_pixel.js`, bundled in `app.js` and installed after the
consent module, does nothing without the container or with a malformed id.
With it, it:

1. defines `window.fbq` as Meta's base code does (a queue that
   `fbevents.js` drains when it loads) and queues `fbq("consent", "revoke")`
   first, on every page load;
2. sets `fbq.disablePushState = true`, so history changes and LiveView
   navigation send no PageView, and queues
   `fbq("set", "autoConfig", false, <pixel id>)`, so no button clicks or page
   metadata are collected;
3. once the visitor's choice is granted (`window.strideGoogleAdsConsent.choice()`
   at load, or a later `stride:google-ads-consent` event), and only while the
   path is a landing page, queues `fbq("consent", "grant")`,
   `fbq("init", <pixel id>)` with no user data, and one
   `fbq("track", "PageView")`, then inserts
   `https://connect.facebook.net/en_US/fbevents.js` with the nonce, once per
   full page load, unless the page address or the referrer could carry a token
   or an id (below);
4. once `fbevents.js` has loaded, sends `fbq("consent", "grant")` again, live,
   if the choice is still granted (`grantOnLoad/2`). `fbevents.js` replays the
   queue in order and, on reaching the page-load revoke, holds every call after
   it, the queued grant included, until a grant arrives after it loaded.
   Without this second grant, `init` and the PageView are never sent: Meta
   fetches no pixel settings and sends nothing to `www.facebook.com/tr/`, which
   is what production showed until this step was added. A Decline made while
   the script loaded leaves the calls held;
5. on a later Decline, in this tab or another, queues `fbq("consent",
   "revoke")` through `metaConsent/1`. It cannot unload `fbevents.js`.

Advanced matching stays off: `init` carries only the pixel id, and no email,
user id or board data is passed to any `fbq` call. The confirmation-pending
address carries no query (the email travels in the signed session since
W3019), so the page URL Meta records holds no email. Landing-page query
strings such as `fbclid` and `utm_*` do reach Meta with the page URL.

Unlike the Google tag, which strips the query from `page_location` and
`page_referrer`, `fbevents.js` sends the whole page address and referrer with
every event and cannot be told to strip them. So `meta_pixel.js` does not load
it at all (`addressSafe/2`) when the address has any query parameter other
than `fbclid` and `utm_*`, or when the referrer is a page of this site other
than the five landing pages (`isLandingPath/1`), or a landing page whose query
holds anything else. A referrer from another site is allowed. The allow-list
refuses token pages (`/invitations/:token`, `/users/reset-password/:token`)
and signed-in pages (`/boards/:id/goals/:goal_id`, `/org/audit/streaming/:id`)
alike, and every route added later, so no board, goal or task id and no token
reaches Meta as the referrer. An invitation sign-up
(`/users/register?invitation_token=...`, and confirmation-pending after it,
whose referrer is that address) sends no Meta conversion, and neither does a
full page load that came from another page of this site, such as `/product`.
`test/kanban_web/meta_pixel_routes_test.exs` fails when `LANDING_PATHS` in
`google_ads_consent.js` names any page but the five, or one that takes a path
parameter.

While the Meta Pixel is enabled, `/privacy` says so: it names Meta Platforms
as the recipient and says that the page address reaches Meta as is, with any
`fbclid` and `utm` tags (W3024, see "Google Ads consent" above).
Automatic Advanced Matching must also stay off in Events Manager, or Meta
would hash the register form's email itself.

The conversion reuses the one-shot `:analytics_signup` flash, as the Google
one does. `KanbanWeb.UserLive.ConfirmationPending` renders
`KanbanWeb.MetaPixel.signup_conversion/1` beside the Google element: a hidden
`#meta-pixel-signup-conversion` element with `phx-hook="MetaPixelSignup"` and
no data attributes, only while the Meta Pixel is on for the visitor. The hook
sends `fbq("track", "CompleteRegistration")`, with no parameters, once per
page load, only when the choice is granted and the pixel loaded; a visitor
who accepts on that page after it mounted sends it then. Nothing is sent from
the server or from the register POST, and the Conversions API is not used.
`test/kanban_web/meta_pixel_routes_test.exs` pins the five pages: it fails if
any other page it checks renders Meta markup. The browser side is tested in
`assets/js/meta_pixel.test.mjs`.

One question is open for the owner before release: whether to set Meta's
Limited Data Use option.

## Follow-ups

- Serve the tracker and its collection endpoint through our own domain, so
  ad blockers do not drop it. That changes the two CSP origins to `'self'`.
