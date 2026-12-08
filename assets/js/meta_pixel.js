// The Meta Pixel and the CompleteRegistration conversion (W3023).
// docs/analytics.md, "The Meta Pixel tag".
//
// KanbanWeb.MetaPixel.tag_container/1 renders a hidden #meta-pixel-tag element
// on the five landing pages only, where KanbanWeb.Plugs.PutGoogleAds widened
// the Content Security Policy for Meta. Without it this file does nothing.
// With it, it builds Meta's fbq queue the way Meta's base code does, but with
// no inline snippet and no noscript image, and queues, in this order:
//
//   fbq("consent", "revoke")             - on every page load, before init
//   fbq.disablePushState = true          - no PageView on a history change
//   fbq("set", "autoConfig", false, id)  - no buttons or page metadata
//
// Only once google_ads_consent.js reports the visitor accepted does it queue
// fbq("consent", "grant"), fbq("init", id) with no user data and one
// PageView, and insert fbevents.js with the page's CSP nonce, once per full
// page load, and only when the address and referrer carry no token (see
// addressSafe below). When fbevents.js has loaded it sends the grant again,
// live (see grantOnLoad below): without that the queued revoke holds init and
// the PageView forever. A later Decline (here or in another tab) queues a
// revoke.
// Nothing sends a PageView on a LiveView navigation, and no email, user id or
// board data is ever passed to fbq: advanced matching stays off.

import {EVENT_NAME, isLandingPath, metaConsent} from "./google_ads_consent.js"
import {consentChoice} from "./google_ads.js"

// KanbanWeb.MetaPixel's script origin: the Content Security Policy allows
// this origin only.
export const SCRIPT_ORIGIN = "https://connect.facebook.net"
export const SCRIPT_SRC = `${SCRIPT_ORIGIN}/en_US/fbevents.js`

// The same shape KanbanWeb.MetaPixel validates on the server: digits only.
const PIXEL_ID = /^[0-9]{10,20}$/

export function validPixelId(value) {
  return typeof value === "string" && PIXEL_ID.test(value) ? value : null
}

// fbevents.js sends the whole page address and referrer with every event, and
// unlike gtag it cannot be told to strip them. So the pixel loads only when
// neither can carry a secret or an id: the query may hold only Meta's click id
// and campaign tags, and a referrer from this site must be one of the five
// landing pages (with the same query rule). Any other page of this site, such
// as a token page (/invitations/:token) or a signed-in page
// (/boards/:id/goals/:goal_id), is refused, so a new route is refused too.
// /users/register?invitation_token=... is refused by the query rule, both as
// the address and, after the sign-up POST, as confirmation-pending's referrer.
const SAFE_PARAM = /^(fbclid|utm_[a-z]+)$/

function safeSearch(search) {
  try {
    for (const key of new URLSearchParams(search || "").keys()) {
      if (!SAFE_PARAM.test(key)) return false
    }
    return true
  } catch (_error) {
    return false
  }
}

function safeReferrer(referrer, origin) {
  if (!referrer) return true

  try {
    const url = new URL(referrer)
    if (url.origin !== origin) return true
    return isLandingPath(url.pathname) && safeSearch(url.search)
  } catch (_error) {
    return false
  }
}

// Whether this page's address and referrer may reach Meta.
export function addressSafe(win, doc) {
  const location = (win && win.location) || {}
  return safeSearch(location.search) && safeReferrer(doc && doc.referrer, location.origin)
}

// window.fbq as Meta's base code defines it: a function that queues its
// arguments object until fbevents.js loads and installs callMethod. An fbq
// already on the page is kept.
export function bootstrap(win) {
  if (typeof win.fbq === "function") return win.fbq

  const fbq = function fbq() {
    if (fbq.callMethod) {
      fbq.callMethod.apply(fbq, arguments)
    } else {
      fbq.queue.push(arguments)
    }
  }

  fbq.push = fbq
  fbq.loaded = true
  fbq.version = "2.0"
  fbq.queue = []

  win.fbq = fbq
  if (!win._fbq) win._fbq = fbq
  return fbq
}

function nonceOf(el) {
  // Browsers hide a nonce attribute from getAttribute once the page loads and
  // keep it on the nonce property.
  return (el && (el.nonce || (el.getAttribute && el.getAttribute("nonce")))) || ""
}

// fbevents.js replays the queue in order, and on reaching the revoke queued
// at page load it holds everything after it, including the queued grant,
// until a grant arrives after it loaded. So once it has loaded, the grant is
// sent again, live, which releases init and the PageView. The choice is read
// again first: a Decline made while the script was loading queued a revoke,
// and the pixel then stays held.
export function grantOnLoad(win, fbq) {
  return () => {
    try {
      if (consentChoice(win) === "granted") fbq("consent", "grant")
    } catch (_error) {
      // A broken pixel must never break the page.
    }
  }
}

function insertScript(doc, nonce, onload) {
  const script = doc.createElement("script")
  script.async = true
  script.src = SCRIPT_SRC
  if (nonce) script.nonce = nonce
  script.onload = onload
  doc.head.appendChild(script)
}

// Wires the pixel on a page that renders #meta-pixel-tag.
export function install(win, doc) {
  const container = doc.querySelector("[data-meta-pixel-id]")
  if (!container) return null

  const pixelId = validPixelId(container.getAttribute("data-meta-pixel-id"))
  if (!pixelId) return null

  const nonce = nonceOf(container)
  let loaded = false

  const fbq = bootstrap(win)
  fbq("consent", "revoke")
  fbq.disablePushState = true
  fbq("set", "autoConfig", false, pixelId)

  // Loads at most once per full page load, and only while the visitor is on a
  // landing page: the container stays in the root layout after a live
  // navigation away, and a grant made in another tab can arrive there.
  const load = () => {
    if (loaded) return false
    if (!isLandingPath(win.location && win.location.pathname)) return false
    if (!addressSafe(win, doc)) return false

    try {
      fbq("consent", "grant")
      fbq("init", pixelId)
      fbq("track", "PageView")
      // Marked before the insert: init and PageView are queued, so a blocked
      // insert must not queue them a second time.
      loaded = true
      insertScript(doc, nonce, grantOnLoad(win, fbq))
    } catch (_error) {
      // A blocked or broken pixel must never break the page.
    }
    return loaded
  }

  win.strideMetaPixel = Object.freeze({loaded: () => loaded})

  if (consentChoice(win) === "granted") load()

  win.addEventListener(EVENT_NAME, (event) => {
    const choice = event && event.detail ? event.detail.choice : null

    if (choice === "granted" && !loaded) {
      load()
    } else if (loaded) {
      // A withdrawn choice cannot unload fbevents.js; revoke stops it sending.
      try {
        fbq("consent", metaConsent(choice))
      } catch (_error) {
        // Nothing to do.
      }
    }
  })

  return {loaded: () => loaded}
}

// Sends CompleteRegistration when the visitor accepted and the pixel loaded.
// Returns whether it was sent. It carries no parameters.
export function sendConversion(win) {
  try {
    if (consentChoice(win) !== "granted") return false

    const pixel = win.strideMetaPixel
    if (!pixel || typeof pixel.loaded !== "function" || !pixel.loaded()) return false
    if (typeof win.fbq !== "function") return false

    win.fbq("track", "CompleteRegistration")
    return true
  } catch (_error) {
    return false
  }
}

// The MetaPixelSignup hook. KanbanWeb.MetaPixel.signup_conversion/1 renders its
// element only right after a successful registration. It sends one conversion
// per page load: `state` keeps a LiveView remount from sending a second, and a
// visitor who accepts on this page after it mounted still sends it then.
export function signupHook(win, state = {sent: false}) {
  return {
    mounted() {
      if (state.sent) return

      state.sent = sendConversion(win)
      if (state.sent) return

      this.onMetaPixelConsent = () => {
        if (state.sent) return
        state.sent = sendConversion(win)
      }
      win.addEventListener(EVENT_NAME, this.onMetaPixelConsent)
    },

    destroyed() {
      if (this.onMetaPixelConsent) win.removeEventListener(EVENT_NAME, this.onMetaPixelConsent)
    }
  }
}
