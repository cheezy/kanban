# Meta Pixel Conversion Tracking

Stride measures whether its Meta ads (Facebook and Instagram) lead to
sign-ups. A visitor who arrives from an ad, accepts the ad measurement prompt
and signs up sends Meta a page view on each landing page it loads and one
`CompleteRegistration` event. Nothing else is measured, no advanced matching is used, and the pixel never
runs inside the app.

It follows the same design as [Google Ads Conversion Tracking](google-ads.md):
the pixel is added only on the pages ads point to, only after consent, and it
switches on and rolls back on its own flag, apart from Google Ads. Without
conversions, Meta's ad delivery optimizes for clicks rather than sign-ups.
The Conversions API (server-side events) is out of scope, so no Meta access
token is configured anywhere.

Some shared parts keep their Google names because they predate the Meta
Pixel: the `KanbanWeb.Plugs.PutGoogleAds` plug and its `:put_google_ads`
pipeline, the `KanbanWeb.GoogleAdsConsent` prompt, `google_ads_consent.js`
and its `stride:google-ads-consent` storage key and event. Each serves both
vendors. [Analytics](analytics.md) covers Umami and goes deeper into the
pixel's browser code in "The Meta Pixel tag".

## Configuration

The Meta Pixel is off unless `META_PIXEL_ID` is set. `config/runtime.exs`
reads it in every environment:

| Variable | Shape | Example placeholder |
| --- | --- | --- |
| `META_PIXEL_ID` | 10 to 20 digits | `000000000000000` |

The value is trimmed, and a blank one counts as unset. A value that is not
10 to 20 digits stops the boot with an error that names the variable and never
prints its value. The id comes from the pixel (dataset) in Meta Events
Manager. It is public once the pixel runs, because the landing pages print it
in their HTML, but set it as a deployment secret anyway and never commit a
real value. There is no conversion label to set: the sign-up is Meta's
standard `CompleteRegistration` event. `KanbanWeb.MetaPixel.config/0` checks
the shape again at runtime, so a malformed value turns the Meta Pixel off
rather than rendering a broken tag.

## The feature flag

Configuration alone renders nothing. The `:meta_pixel_conversion` flag must
also be on for the visitor. Signed-out visitors see only the flag's everyone
gate, so production rollout means turning the flag on for everyone.
`KanbanWeb.MetaPixel.enabled?/1` is true only when the Meta Pixel is
configured and the flag is on. The pixel tag, Meta's origins in the CSP, the
conversion and the Meta wording on `/privacy` all follow it, and so does the
consent prompt, which also shows while Google Ads is on. The flag ships off.
Toggle it at `/admin/feature-flags`, as [Feature Flags](feature-flags.md)
describes.

## Which pages load the pixel

The pixel can load on the same four landing pages, five routes in all, as the
Google tag:

| Page | Route |
| --- | --- |
| Home | `/` |
| Pricing | `/pricing` |
| Resources | `/resources` (the index, not an article) |
| Sign-up | `/users/register` and `/users/confirmation-pending` |

Every other page, including articles, `/product`, log-in, password reset,
`/privacy` and every signed-in page, renders no pixel tag, no conversion and
no widened CSP, so none of them can load Meta code. The other pages of the
landing pages' live_sessions render the consent prompt hidden, through
`KanbanWeb.Plugs.PutGoogleAdsPrompt`, as for Google Ads.
`test/kanban_web/meta_pixel_routes_test.exs` pins the five routes and fails if
any other page it checks renders Meta markup.

Unlike the Google tag, which strips the query from the addresses it sends,
Meta's `fbevents.js` sends the whole page address and referrer with every
event. So the browser also refuses to load the pixel on a landing page when:

- the page address has any query parameter other than `fbclid` and `utm_`
  tags with lowercase names, such as `utm_source` or `utm_campaign`;
- the referrer is a page of this site other than the five landing pages, or a
  landing page whose query holds anything else.

A referrer from another site, such as Facebook, is allowed. An invitation
sign-up (`/users/register?invitation_token=...`) therefore never loads the
pixel, and neither does a full page load that came from another page of this
site, such as `/product`.

**Every Meta ad destination URL must be `/`, `/pricing`, `/resources` or
`/users/register`, with no query parameters but `fbclid` and `utm_*`.** Meta
adds `fbclid` itself, and the ad's URL parameters field may add only `utm_`
tags whose names are lowercase letters, such as `utm_source` or
`utm_campaign`: `utm_ID` or `utm_id2` stops the pixel loading. An ad that lands anywhere else, or carries any other parameter, never
loads the pixel, so Meta never sees the visit and a sign-up from it is not
attributed to the ad. `/users/confirmation-pending` is not a valid destination
either: it sends a conversion only right after a registration.

### The LiveView navigation caveat

LiveView sends the Content Security Policy and the root layout only with the
first full page load. A live navigation keeps both. From `/resources` to an
article, a pixel that loaded on `/resources` stays loaded but sends nothing
further: `fbq.disablePushState` is set, so no history change sends a page
view. A grant made after a live navigation away from a landing page loads
nothing, because the pixel loads only while the path is a landing page. From
`/users/log-in` to `/users/register`, the page keeps log-in's unwidened policy
and has no pixel tag, so the pixel does not load until a full page load of a
landing page. The consent prompt is still shown there, so the visitor's
choice is ready for that page load.

## The Content Security Policy

Only the five routes widen the policy, through `KanbanWeb.Plugs.PutGoogleAds`
and `KanbanWeb.MetaPixel.csp_sources/0`, and only while the Meta Pixel is
enabled:

| Directive | Added origins |
| --- | --- |
| `script-src` | `https://connect.facebook.net` |
| `connect-src` | `https://www.facebook.com` |
| `img-src` | `https://www.facebook.com` |

`script-src` stays nonce-based: the inserted `fbevents.js` script carries the
request's nonce. No wildcard and no `frame-src` is added, because the pixel's
`noscript` image and iframe variants are never used. With Google Ads on too,
the plug merges both vendors' origins into one header, Google's first. If the
staging check shows a CSP violation for another Meta origin, add that exact
origin to `csp_sources/0`. [The Meta Pixel
widening](analytics.md#the-meta-pixel-widening) has the merge rule.

## Consent

Nothing loads from Meta until the visitor accepts. The shared ad measurement
prompt (`KanbanWeb.GoogleAdsConsent`) asks on the landing pages, and one
stored choice covers every enabled vendor. The prompt uses the owner-approved
generic wording, which names no vendor; `/privacy`, reached by its "How we
use it" link, names Meta Platforms, what the pixel measures and its `_fbp`
and `_fbc` cookies. The visitor can change the choice later from the **Ad
measurement choices** pill or from the `/privacy` page.

The choice is kept in this browser only, under the `stride:google-ads-consent`
localStorage key, with its date and the consent version. The version carries
the enabled vendor set, such as `2026-12-04:meta` or `2026-12-04:google+meta`,
so turning the Meta Pixel on or off asks every visitor again.

The choice maps to the pixel's consent call:

| Choice | `fbq("consent", ...)` | `fbevents.js` |
| --- | --- | --- |
| No choice | `revoke` | not loaded |
| Accept | `grant` | loaded, once per full page load |
| Decline | `revoke` | not loaded |

`revoke` is queued first on every page load, before anything else. Because
of it, `fbevents.js` holds every queued call after it, the queued `grant`
included, until a `grant` arrives after the script loaded, so
`assets/js/meta_pixel.js` sends the `grant` again from the script's `onload`
while the choice is still Accept. Without that second `grant` the pixel loads
but never sends `init`, the PageView or the conversion. Meta has no
partial signals, so there is nothing like Google's `ad_personalization`. A
Decline after the pixel loaded queues a `revoke`, in this tab or another, and
stops the conversion. It cannot unload `fbevents.js` until the next full page
load.

## The conversion

After a successful registration, `/users/confirmation-pending` renders a
hidden `#meta-pixel-signup-conversion` element with
`phx-hook="MetaPixelSignup"` and no data attributes. It reuses the one-shot
flash that sends Umami's signup event and the Google conversion. The hook
sends `fbq("track", "CompleteRegistration")`, with no parameters, once per
page load, only when the choice is granted and the pixel loaded. A visitor who
accepts on that page sends it then. A reload, a direct visit, a failed
registration or an invitation sign-up sends none. Nothing is sent from the
server or from the register POST.

## What is never sent to Meta

- No email address, user id, account detail, board, task or workspace data.
  `fbq("init")` carries only the pixel id, so advanced matching is off in the
  code, and Automatic Advanced Matching must stay off in Events Manager (see
  below).
- No automatically collected events. `fbq("set", "autoConfig", false, ...)`
  stops the pixel from reading button clicks and page metadata.
- No page view on a history change or a LiveView navigation.
- No server-side event. The Conversions API is not used.
- Nothing at all from a visitor who has not accepted, and nothing from any
  page outside the five routes.

What Meta does receive after Accept: the page address and referrer as they
are, including `fbclid` and `utm_*`, the visitor's IP address and browser
details, and its `_fbp` and `_fbc` cookies, which last up to 90 days. That is
why the pixel loads only when the address and referrer pass the rule in
"Which pages load the pixel".

## Events Manager settings

Some of what the pixel does is set in Meta Events Manager, not in the code,
and the code cannot stop it. In the pixel's settings in Events Manager:

- **Automatic Advanced Matching must be off.** When it is on, the pixel reads
  form fields itself, so it would hash the register form's email and send it.
  Check this before turning the flag on, and again whenever someone changes
  the pixel's settings.
- **Automatic event setup must be off**: the setting that tracks events
  automatically without code. `autoConfig` is already false in the code, but
  leave the setting off so nothing collects button clicks or page metadata.
- **Do not add events with the Event Setup Tool.** The only events are the
  code's `PageView` and `CompleteRegistration`.

The site's domain is verified with a meta tag in the page head; see "Domain
verification" below. Never commit or paste the pixel id or the Business
Manager id into this repository.

One question is open for the owner before release: whether to set Meta's
Limited Data Use option.

## Domain verification

Meta checks that we own the domain by reading a meta element in the head of
the home page:

```html
<meta name="facebook-domain-verification" content="m63wqu7w7nkpwvcvwx4vl4etzvg6o9" />
```

`KanbanWeb.MetaPixel.domain_verification/1` renders it in the root,
marketing and app-chrome layouts on the five landing routes (`/`, `/pricing`,
`/resources`, `/users/register` and `/users/confirmation-pending`), where
`KanbanWeb.Plugs.PutGoogleAds` assigns `:meta_pixel_page`. It renders there
for every visitor, whatever the feature flag, consent or `META_PIXEL_ID` say,
because Meta's checker fetches the home page signed out while the flag may be
on for only a few people. No other page has it.

The code is public, not a secret: Meta issues it for the domain and anyone
can read it in the page source. The tag loads no Meta code and sends nothing
to Meta, so it needs no consent and does not change the Content Security
Policy. A live navigation, for example from `/users/log-in` to
`/users/register`, does not re-render the head, so that page keeps the head
it was loaded with; Meta's checker loads `/` in full, so verification is not
affected.

To check it, fetch the home page signed out and look for the tag in the
head, for example with
`curl -s https://www.stridelikeaboss.com/ | grep facebook-domain-verification`,
then press **Verify** for the domain in Meta Business settings. Meta also
accepts a DNS TXT record instead, which needs no code.

## Verifying it

On staging, with `META_PIXEL_ID` set and the flag on:

1. Run `curl -I` against each of the five routes and check that
   `content-security-policy` lists `https://connect.facebook.net` and
   `https://www.facebook.com`. Check that `/privacy` and an article do not.
2. Open `/pricing?fbclid=test` in a private window with the Meta Pixel Helper
   browser extension. Before you choose, no request goes to a Meta origin.
3. Accept. Pixel Helper shows the pixel with one `PageView` and no advanced
   matching parameters, and the `_fbp` and `_fbc` cookies appear. In the
   Network tab, `fbevents.js` is followed by
   `connect.facebook.net/signals/config/<pixel id>` and a request to
   `www.facebook.com/tr/`; `fbevents.js` alone, with `fbq.queue` still holding
   `init` and `PageView`, means the pixel is held behind the page-load
   `revoke`.
4. Open the pixel's **Test Events** tab in Events Manager, follow its steps to
   send browser events from staging, and register a new account. Test Events
   and Pixel Helper show one `CompleteRegistration` with no parameters, and no
   email. Reload the page: no second conversion.
5. In a new private window, decline instead. No request goes to a Meta origin,
   and the browser console shows no CSP violation.
6. Open `/pricing?ref=test` after accepting. The pixel does not load.
7. Open `/privacy` and check that it names Meta and that the choice can be
   changed there.

## Rollout and rollback

1. In Events Manager, check that Automatic Advanced Matching and automatic
   event setup are off, and verify the domain by DNS.
2. Set `META_PIXEL_ID` as a secret and deploy. With the flag still off,
   nothing changes for visitors.
3. Turn `:meta_pixel_conversion` on for everyone at `/admin/feature-flags`.
   Every visitor is asked again, because the consent version changes.
4. Run the checks in "Verifying it" against production with a test account.
5. Point the Meta ad destination URLs at the four landing pages, with no query
   parameters but `utm_` tags.

To roll back, turn the flag off for everyone at `/admin/feature-flags`. The
next page load renders no pixel tag, no conversion and none of Meta's CSP
origins, and `/privacy` drops its Meta wording. While Google Ads is on, the
consent prompt stays for Google and asks every visitor again, because the
vendor set in the consent version changed; with Google Ads off too, no prompt
renders. No deploy is needed. Removing the secret as well turns the Meta
Pixel off at the configuration level on the next deploy. The `_fbp` and
`_fbc` cookies Meta already set stay in visitors' browsers until they expire
or are cleared.
