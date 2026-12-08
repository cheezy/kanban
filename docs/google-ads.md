# Google Ads Conversion Tracking

Stride measures whether its Google Ads lead to sign-ups. A visitor who arrives
from an ad, accepts the ad measurement prompt and signs up sends Google one
sign-up conversion. Nothing else is measured, nothing is personalized, and
the tag never runs inside the app.

This is option 2 from the "Google Analytics vs Umami for Stride" decision.
Umami keeps running everywhere it ran before. The Google tag (`gtag.js` with
an `AW-` id) is added only on the pages ads point to, only after consent.
Without conversions, Google Ads bidding works blind. Option 2 gives it
sign-ups while keeping the consent and privacy footprint as small as
possible. Running the tag site-wide (option 3) was rejected.

A Google Tag Manager container (`GTM-` id) is deliberately not used. Anyone
with access to the container could publish any script to the site without a
deploy or a code review. The tag id is always an `AW-` id.

Umami analytics is separate and unchanged. [Analytics](analytics.md) covers
Umami and goes deeper into the consent module, the tag and the CSP. The Meta
Pixel shares this page's landing plug, CSP header and consent prompt, behind
its own flag; [Meta Pixel Conversion Tracking](meta-pixel.md) covers it.

## Configuration

Google Ads is off unless both variables are set. `config/runtime.exs` reads
them and refuses to boot when only one of them is set, or when either is
malformed:

| Variable | Shape | Example placeholder |
| --- | --- | --- |
| `GOOGLE_ADS_TAG_ID` | `AW-` and 6 to 12 digits | `AW-000000000` |
| `GOOGLE_ADS_SIGNUP_CONVERSION_LABEL` | 1 to 64 of `A-Z`, `a-z`, `0-9`, `_` and `-` | `AbCdEf_123` |

Both come from the sign-up conversion action in the Google Ads account. Its
event snippet's `send_to` is `<tag id>/<label>`. Set them as deployment
secrets and never commit real values. `KanbanWeb.GoogleAds.config/0` checks
both shapes again at runtime, so a malformed value turns Google Ads off rather
than rendering a broken tag.

## The feature flag

Configuration alone renders nothing. The `:google_ads_conversion` flag must
also be on for the visitor. Signed-out visitors see only the flag's everyone
gate, so production rollout means turning the flag on for everyone.
`KanbanWeb.GoogleAds.enabled?/1` is true only when Google Ads is configured and
the flag is on. The tag, Google's origins in the CSP widening, the conversion
and the Google Ads wording on `/privacy` all follow it. So does the consent
prompt, which is shared with the Meta Pixel and also shows while
`:meta_pixel_conversion` is on. Toggle it at
`/admin/feature-flags`, as [Feature Flags](feature-flags.md) describes.

## Which pages load the tag

The tag can load on four landing pages, five routes in all:

| Page | Route |
| --- | --- |
| Home | `/` |
| Pricing | `/pricing` |
| Resources | `/resources` (the index, not an article) |
| Sign-up | `/users/register` and `/users/confirmation-pending` |

These are the pages an ad points to, plus the sign-up flow that ends in the
conversion. Every other page, including articles, log-in, password reset,
`/privacy` and every signed-in page, renders no tag container, no conversion
and no widened CSP, so none of them can load Google code. Two kinds of page
still render consent markup and load nothing. The other pages of the
landing pages' live_sessions (articles, log-in, two-factor, forgot-password
and the token pages) render the consent prompt hidden, as "The LiveView
navigation caveat" explains. `/privacy` renders the choice control.
`test/kanban_web/google_ads_routes_test.exs` pins the five routes. It fails
if any other page it checks renders the tag container or a conversion:
every sitemap page, an article, the signed-out and token pages and two
signed-in pages.

**Every Google Ads final URL must be `/`, `/pricing`, `/resources` or
`/users/register`.** An ad that lands anywhere else, an article for example,
never loads the tag. Google Ads then never sees the click, and a sign-up
from it is not attributed to the ad. `/users/confirmation-pending` is not a
valid final URL either: it sends a conversion only right after a registration.

### The LiveView navigation caveat

LiveView sends the Content Security Policy and the root layout only with the
first full page load. A live navigation keeps both. From `/resources` to an
article, the tag that loaded on `/resources` stays loaded, but nothing sends
Google a further page hit and nothing calls `config` again. From
`/users/register` to `/users/log-in`, a tag that already loaded stays in the
page but sends nothing further, and `google_ads.js` never loads it on a path
that is not a landing page. From `/users/log-in` to `/users/register`, the
page keeps log-in's unwidened policy and has no tag container, so the tag does
not load until a full page load of a landing page. The consent prompt is still
shown there, so the visitor's choice is ready for that page load.

## The Content Security Policy

Only the five routes widen the policy, through `KanbanWeb.Plugs.PutGoogleAds`,
which despite its name serves both ad vendors. Google's origins come from
`KanbanWeb.GoogleAds.csp_sources/0` and are added only while Google Ads is
enabled:

| Directive | Added origins |
| --- | --- |
| `script-src` | `https://www.googletagmanager.com` |
| `connect-src` | `https://www.google.com`, `https://googleads.g.doubleclick.net`, `https://www.googleadservices.com`, `https://www.googletagmanager.com`, `https://ad.doubleclick.net` |
| `img-src` | the same five as `connect-src` |

`script-src` stays nonce-based: the tag script carries the request's nonce. No
wildcard, no `frame-src` and no regional Google domain such as `google.ca` is
added. If the staging check shows a CSP violation for another Google origin,
add that exact origin to `csp_sources/0`.

When the Meta Pixel is enabled too, the same plug adds its origins
(`KanbanWeb.MetaPixel.csp_sources/0`) to the same header in one
`put_policy/2` call, after Google's. The rows above are unchanged, and with
Google Ads alone the header is exactly as before. See
[The Meta Pixel widening](analytics.md#the-meta-pixel-widening) and
[Meta Pixel Conversion Tracking](meta-pixel.md#the-content-security-policy).

## Consent

Nothing loads from Google until the visitor accepts. The prompt
(`KanbanWeb.GoogleAdsConsent`) asks on the landing pages. Despite its name it
is the shared ad measurement prompt: when the Meta Pixel is enabled too, the
same prompt and the same choice cover both vendors, and the Meta Pixel tag
loads only after the same Accept (see
[The Meta Pixel tag](analytics.md#the-meta-pixel-tag) and
[Meta Pixel Conversion Tracking](meta-pixel.md#consent)). The
prompt uses the owner-approved generic wording, which names no vendor, for
every vendor set; `/privacy`, reached by its "How we use it" link, names the
vendors. The visitor can
change the choice later from the **Ad measurement choices** pill or from the
`/privacy` page. The choice is kept in this browser only, with its date and
the consent version. The version carries the enabled vendor set, so turning
the Meta Pixel on or off asks every visitor again. Changing the prompt wording
means changing `@consent_version`, so every visitor is asked again.

The choice maps to Consent Mode v2:

| Choice | `ad_storage` | `ad_user_data` | `ad_personalization` | `analytics_storage` |
| --- | --- | --- | --- | --- |
| No choice | denied | denied | denied | denied |
| Accept | granted | granted | denied | denied |
| Decline | denied | denied | denied | denied |

The default is denied for all four before anything else. `ad_personalization`
and `analytics_storage` are never granted. A Decline after the tag loaded
updates consent to denied and stops the conversion. It cannot unload `gtag.js`
until the next full page load.

## The conversion

After a successful registration, `/users/confirmation-pending` renders a
hidden `#google-ads-signup-conversion` element with
`data-google-ads-send-to="<tag id>/<label>"`. It reuses the one-shot flash
that sends Umami's signup event. Its `GoogleAdsSignup` hook sends
`gtag("event", "conversion", {send_to, page_location, page_referrer})` once,
only when the choice is granted and the tag loaded. A visitor who accepts on
that page sends it then. A reload, a direct visit or a failed registration
sends none.

## What is never sent to Google

- No email address, user id, account detail, board, task or workspace data.
  Enhanced conversions are off.
- No query string or fragment. `page_location` and `page_referrer` are
  stripped for every hit, as a defence in depth: the confirmation-pending URL
  no longer carries the new account's email, which travels in the signed
  session instead (W3019), but other URLs can carry tokens. `url_passthrough`
  is off.
- No personalization signal. `allow_ad_personalization_signals` is false and
  `ad_personalization` is always denied.
- No Google Analytics. `analytics_storage` is always denied, and no GA
  property is configured.
- Nothing at all from a visitor who has not accepted, and nothing from any
  page outside the five routes.

Stripping `page_location` also drops a `gclid` from it. Google's conversion
linker is expected to read the click id from the address bar instead. Only
the staging check below confirms that.

## Verifying it

On staging, with the variables set and the flag on:

1. Run `curl -I` against each of the five routes and check that
   `content-security-policy` lists the Google origins. Check that `/privacy`
   and an article do not.
2. Open `/pricing` with `?gclid=test` in a private window and Google Tag
   Assistant (tagassistant.google.com) connected. Before you choose, no
   request goes to a Google origin.
3. Accept. Tag Assistant shows the tag with consent `ad_storage` and
   `ad_user_data` granted and `ad_personalization` denied, and the
   `_gcl_au` and `_gcl_aw` cookies appear.
4. Register a new account. Tag Assistant shows one `conversion` event whose
   `send_to` is the tag id and label, and whose page location has no query
   string. Reload the page: no second conversion.
5. In a new private window, decline instead. No request goes to a Google
   origin, and the browser console shows no CSP violation.
6. Open `/privacy` and check that the Google Ads wording shows and the choice
   can be changed there. With the Meta Pixel on too, check that the page
   names both Google and Meta.

The conversion appears in Google Ads as a test conversion within a few hours.

## Rollout and rollback

1. Set `GOOGLE_ADS_TAG_ID` and `GOOGLE_ADS_SIGNUP_CONVERSION_LABEL` as
   secrets and deploy. With the flag still off, nothing changes for visitors.
2. Turn `:google_ads_conversion` on for everyone at `/admin/feature-flags`.
3. Run the checks in "Verifying it" against production with a test account.
4. Point the Google Ads final URLs at the four landing pages.

To roll back, turn the flag off for everyone at `/admin/feature-flags`. The
next page load renders no Google tag, no Google conversion and none of
Google's CSP origins, and `/privacy` returns to its Umami-only wording (or,
while the Meta Pixel is on, its Meta-only wording). With the Meta Pixel off,
no prompt and no widened CSP render at all. While the Meta Pixel is on, the
prompt and Meta's origins stay, and the prompt asks every visitor again
because the vendor set in the consent version changed. No deploy is needed.
Removing the secrets as well turns Google Ads off at the configuration level
on the next deploy. Cookies Google already set stay in visitors' browsers
until they expire or are cleared.
