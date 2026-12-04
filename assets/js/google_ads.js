// The Google Ads tag and the sign-up conversion (W2947). docs/analytics.md,
// "The Google Ads tag".
//
// KanbanWeb.GoogleAds.tag_container/1 renders a hidden #google-ads-tag element
// on the five landing pages only, where KanbanWeb.Plugs.PutGoogleAds widened
// the Content Security Policy. Without it this file does nothing. With it, it
// defines window.dataLayer and window.gtag, sets every Consent Mode v2 signal
// to denied, and only once google_ads_consent.js reports the visitor accepted
// does it insert gtag.js with the page's CSP nonce and call config, once per
// full page load. A LiveView navigation never configures it again, and
// nothing sends a page hit on a live navigation.
//
// Nothing sent to Google carries a query string or fragment: page_location and
// page_referrer are stripped (a URL can carry a token; the confirmation-pending
// email travels in the session since W3019, never in the URL), and
// url_passthrough stays off. No email, user id or board data is ever sent.

import {stripQuery} from "./analytics.js"
import {EVENT_NAME, consentSignals, isLandingPath} from "./google_ads_consent.js"

export const SCRIPT_ORIGIN = "https://www.googletagmanager.com"

// The same shapes KanbanWeb.GoogleAds validates on the server.
const TAG_ID = /^AW-[0-9]{6,12}$/
const SEND_TO = /^AW-[0-9]{6,12}\/[A-Za-z0-9_-]{1,64}$/

export function validTagId(value) {
  return typeof value === "string" && TAG_ID.test(value) ? value : null
}

export function validSendTo(value) {
  return typeof value === "string" && SEND_TO.test(value) ? value : null
}

// The visitor's choice from google_ads_consent.js, or null when that module
// is not on the page or reading it throws.
export function consentChoice(win) {
  try {
    const consent = win && win.strideGoogleAdsConsent
    if (!consent || typeof consent.choice !== "function") return null
    return consent.choice()
  } catch (_error) {
    return null
  }
}

// window.dataLayer and the gtag function Google's script reads. gtag pushes
// its arguments object, the shape gtag.js expects, not an array.
export function bootstrap(win) {
  win.dataLayer = win.dataLayer || []
  if (typeof win.gtag !== "function") {
    win.gtag = function gtag() {
      win.dataLayer.push(arguments)
    }
  }
  return win.gtag
}

// The page URLs Google may see: the query string and fragment removed.
export function pageUrls(win, doc) {
  return {
    page_location: stripQuery(win && win.location && win.location.href),
    page_referrer: stripQuery((doc && doc.referrer) || "")
  }
}

// The config parameters: stripped URLs, no URL passthrough and no
// personalized-ads signals.
export function configParams(win, doc) {
  return {
    ...pageUrls(win, doc),
    url_passthrough: false,
    allow_ad_personalization_signals: false
  }
}

function nonceOf(el) {
  // Browsers hide a nonce attribute from getAttribute once the page loads and
  // keep it on the nonce property.
  return (el && (el.nonce || (el.getAttribute && el.getAttribute("nonce")))) || ""
}

function insertScript(doc, tagId, nonce) {
  const script = doc.createElement("script")
  script.async = true
  script.src = `${SCRIPT_ORIGIN}/gtag/js?id=${encodeURIComponent(tagId)}`
  if (nonce) script.nonce = nonce
  doc.head.appendChild(script)
}

// Wires the tag on a page that renders #google-ads-tag.
export function install(win, doc) {
  const container = doc.querySelector("[data-google-ads-tag]")
  if (!container) return null

  const tagId = validTagId(container.getAttribute("data-google-ads-tag"))
  if (!tagId) return null

  const nonce = nonceOf(container)
  let loaded = false

  const gtag = bootstrap(win)
  gtag("consent", "default", consentSignals(null))

  // Loads at most once per full page load, and only while the visitor is on a
  // landing page: the container stays in the root layout after a live
  // navigation away, and a grant made in another tab can arrive there.
  const load = () => {
    if (loaded) return false
    if (!isLandingPath(win.location && win.location.pathname)) return false

    try {
      gtag("consent", "update", consentSignals("granted"))
      gtag("js", new Date())
      // Set for every later hit too, not just config: the conversion is sent
      // from a URL carrying the email.
      gtag("set", pageUrls(win, doc))
      gtag("config", tagId, configParams(win, doc))
      insertScript(doc, tagId, nonce)
      loaded = true
    } catch (_error) {
      // A blocked or broken tag must never break the page.
    }
    return loaded
  }

  win.strideGoogleAds = Object.freeze({loaded: () => loaded})

  if (consentChoice(win) === "granted") load()

  win.addEventListener(EVENT_NAME, (event) => {
    const choice = event && event.detail ? event.detail.choice : null

    if (choice === "granted") {
      load()
    } else if (loaded) {
      // A withdrawn choice cannot unload gtag.js; it stops it storing or
      // sending ad data.
      try {
        gtag("consent", "update", consentSignals(choice))
      } catch (_error) {
        // Nothing to do.
      }
    }
  })

  return {loaded: () => loaded}
}

// Sends the conversion when the visitor accepted and the tag loaded. Returns
// whether it was sent.
export function sendConversion(win, sendTo, doc = win && win.document) {
  try {
    if (!validSendTo(sendTo)) return false
    if (consentChoice(win) !== "granted") return false

    const ads = win.strideGoogleAds
    if (!ads || typeof ads.loaded !== "function" || !ads.loaded()) return false
    if (typeof win.gtag !== "function") return false

    win.gtag("event", "conversion", {send_to: sendTo, ...pageUrls(win, doc)})
    return true
  } catch (_error) {
    return false
  }
}

// The GoogleAdsSignup hook. KanbanWeb.GoogleAds.signup_conversion/1 renders
// its element only right after a successful registration. It sends one
// conversion per page load: `state` keeps a LiveView remount from sending a
// second, and a visitor who accepts on this page after it mounted still
// sends it then.
export function signupHook(win, state = {sent: false}) {
  return {
    mounted() {
      const sendTo = validSendTo(this.el && this.el.getAttribute("data-google-ads-send-to"))
      if (!sendTo || state.sent) return

      state.sent = sendConversion(win, sendTo)
      if (state.sent) return

      this.onGoogleAdsConsent = () => {
        if (state.sent) return
        state.sent = sendConversion(win, sendTo)
      }
      win.addEventListener(EVENT_NAME, this.onGoogleAdsConsent)
    },

    destroyed() {
      if (this.onGoogleAdsConsent) win.removeEventListener(EVENT_NAME, this.onGoogleAdsConsent)
    }
  }
}
