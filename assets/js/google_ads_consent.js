// Ad measurement consent (W2946; Meta Pixel added by W3022). docs/analytics.md,
// "Google Ads consent".
//
// KanbanWeb.GoogleAdsConsent renders a hidden prompt on the ad measurement
// landing pages and a choices control on /privacy. One stored choice covers
// every enabled vendor. This file owns that choice and maps it to Google
// Consent Mode v2 signals and to the Meta Pixel's consent grant or revoke. It
// loads no Google or Meta script, pushes nothing to dataLayer and defines no
// fbq: the tag tasks read window.strideGoogleAdsConsent, or listen for the
// stride:google-ads-consent event, and load a tag only when the choice is
// granted.
//
// The consent-text version on the page carries the enabled vendor set
// (KanbanWeb.GoogleAdsConsent.consent_version/1), so a choice made before a
// vendor was turned on reads as no choice and the visitor is asked again.
//
// The stored value holds the choice, the consent-text version and a
// timestamp, nothing that identifies the visitor. No stored choice, a choice
// for an older version, a malformed value or storage that throws all read as
// no choice, which maps to every signal denied.

export const STORAGE_KEY = "stride:google-ads-consent"
export const EVENT_NAME = "stride:google-ads-consent"

// The pages the Google tag may run on (KanbanWeb.Plugs.PutGoogleAds). The
// prompt lives in the root layout, which live navigation keeps, so it hides
// itself when a live navigation leaves these pages.
export const LANDING_PATHS = [
  "/",
  "/pricing",
  "/resources",
  "/users/register",
  "/users/confirmation-pending"
]

const CHOICES = ["granted", "denied"]
const SIGNALS = ["ad_storage", "ad_user_data", "ad_personalization", "analytics_storage"]

export function isLandingPath(path) {
  if (typeof path !== "string") return false
  // The router treats "//pricing" as "/pricing", so the prompt is rendered there too.
  const collapsed = path.replace(/\/{2,}/g, "/")
  const trimmed = collapsed.length > 1 ? collapsed.replace(/\/+$/, "") : collapsed
  return LANDING_PATHS.includes(trimmed)
}

// window.localStorage is a getter that throws when storage is blocked.
export function storageOf(win) {
  try {
    return (win && win.localStorage) || null
  } catch (_error) {
    return null
  }
}

// "granted" | "denied" for a valid choice on this consent-text version, else null.
export function readChoice(storage, version) {
  try {
    if (!storage) return null
    const raw = storage.getItem(STORAGE_KEY)
    if (typeof raw !== "string") return null

    const stored = JSON.parse(raw)
    if (!stored || typeof stored !== "object") return null
    if (!CHOICES.includes(stored.choice)) return null
    if (typeof version !== "string" || stored.version !== version) return null
    if (typeof stored.at !== "string") return null

    return stored.choice
  } catch (_error) {
    return null
  }
}

// Stores the choice. Returns whether it was stored.
export function writeChoice(storage, choice, version, now = new Date()) {
  if (!CHOICES.includes(choice) || typeof version !== "string") return false

  try {
    if (!storage) return false
    storage.setItem(STORAGE_KEY, JSON.stringify({choice, version, at: now.toISOString()}))
    return true
  } catch (_error) {
    return false
  }
}

// Consent Mode v2: Accept grants ad_storage and ad_user_data only.
// ad_personalization (remarketing) and analytics_storage (Google Analytics)
// are always denied, and anything but "granted" denies everything.
export function consentSignals(choice) {
  const signals = {}
  for (const signal of SIGNALS) signals[signal] = "denied"

  if (choice === "granted") {
    signals.ad_storage = "granted"
    signals.ad_user_data = "granted"
  }

  return Object.freeze(signals)
}

// The Meta Pixel's consent call, fbq("consent", <this>): Accept grants, and
// Decline, no choice or anything else revokes. Meta has no partial signals.
export function metaConsent(choice) {
  return choice === "granted" ? "grant" : "revoke"
}

// The prompt's display state.
//   asking    - no valid choice: the prompt shows
//   chosen    - a valid choice: the prompt is closed and the choices pill shows
//   reviewing - the visitor reopened the prompt from the pill
//   offpage   - a live navigation left the landing pages: nothing shows
export function transition(state, event) {
  switch (event.type) {
    case "load":
    case "storage":
      if (!event.onLanding) return "offpage"
      if (state === "reviewing" && event.choice) return "reviewing"
      return event.choice ? "chosen" : "asking"

    case "choose":
      return state === "offpage" ? "offpage" : "chosen"

    case "reopen":
      return state === "chosen" ? "reviewing" : state

    case "close":
      return state === "reviewing" ? "chosen" : state

    case "nav":
      if (!event.onLanding) return "offpage"
      return event.choice ? "chosen" : "asking"

    default:
      return state
  }
}

// Best effort: drop a stored choice that a failed write could not replace.
function forget(storage) {
  try {
    if (storage) storage.removeItem(STORAGE_KEY)
  } catch (_error) {
    // Storage that refuses this too leaves memoryChoice to decide.
  }
}

function setHidden(el, hidden) {
  if (!el) return
  if (hidden) {
    el.setAttribute("hidden", "")
  } else {
    el.removeAttribute("hidden")
  }
}

function focusQuietly(el) {
  if (el && typeof el.focus === "function") el.focus({preventScroll: true})
}

function contains(container, el) {
  return !!(container && el && typeof container.contains === "function" && container.contains(el))
}

// Wires the prompt, the pill and any choices control on the page.
export function install(win, doc) {
  const prompt = doc.querySelector("[data-google-ads-consent]")
  const controls = Array.from(doc.querySelectorAll("[data-google-ads-consent-control]"))
  if (!prompt && controls.length === 0) return null

  const pill = doc.querySelector("[data-google-ads-consent-pill]")
  const source = prompt || controls[0]
  const version = source.getAttribute("data-consent-version")
  const storage = storageOf(win)

  // A choice the browser would not store still applies to this page view, and
  // wins over what storage holds, so a stale stored grant can never outlive a
  // Decline that failed to save.
  let memoryChoice = null
  const currentChoice = () => memoryChoice || readChoice(storage, version)

  const onLanding = () => isLandingPath(win.location && win.location.pathname)
  let state = prompt ? transition("unknown", {type: "load", choice: currentChoice(), onLanding: onLanding()}) : "offpage"

  const announce = (message) => {
    doc.querySelectorAll("[data-google-ads-consent-status]").forEach((node) => {
      node.textContent = message || ""
    })
  }

  const render = () => {
    const choice = currentChoice()

    setHidden(prompt, !(state === "asking" || state === "reviewing"))
    setHidden(pill, state !== "chosen")

    doc.querySelectorAll("[data-google-ads-consent-current]").forEach((node) => {
      const key = choice ? `data-label-${choice}` : "data-label-none"
      node.textContent = node.getAttribute(key) || ""
    })

    doc.querySelectorAll("[data-google-ads-consent-close]").forEach((node) => {
      setHidden(node, state !== "reviewing")
    })
  }

  const publish = () => {
    const choice = currentChoice()
    try {
      win.dispatchEvent(new win.CustomEvent(EVENT_NAME, {detail: {choice, signals: consentSignals(choice), meta: metaConsent(choice)}}))
    } catch (_error) {
      // A page without CustomEvent still gets the choice through signals().
    }
  }

  const choose = (choice, fromPrompt) => {
    if (!CHOICES.includes(choice)) return
    const stored = writeChoice(storage, choice, version)
    memoryChoice = stored ? null : choice
    if (!stored && choice === "denied") forget(storage)
    state = prompt ? transition(state, {type: "choose"}) : state
    render()
    announce(source.getAttribute(`data-saved-${choice}`))
    publish()
    if (fromPrompt && state === "chosen") focusQuietly(pill)
  }

  win.strideGoogleAdsConsent = Object.freeze({
    choice: () => currentChoice(),
    signals: () => consentSignals(currentChoice()),
    meta: () => metaConsent(currentChoice())
  })

  doc.addEventListener("click", (event) => {
    const target = event.target && event.target.closest ? event.target : null
    if (!target) return

    const choiceButton = target.closest("[data-google-ads-consent-choice]")
    if (choiceButton) {
      choose(choiceButton.getAttribute("data-google-ads-consent-choice"), contains(prompt, choiceButton))
      return
    }

    if (target.closest("[data-google-ads-consent-pill]")) {
      state = transition(state, {type: "reopen"})
      render()
      focusQuietly(prompt && prompt.querySelector("[data-google-ads-consent-heading]"))
      return
    }

    if (target.closest("[data-google-ads-consent-close]")) {
      state = transition(state, {type: "close"})
      render()
      focusQuietly(pill)
    }
  })

  // The control renders hidden, so a page without this script never shows a
  // label it cannot keep current or buttons that do nothing.
  controls.forEach((control) => setHidden(control, false))

  doc.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || state !== "reviewing" || !contains(prompt, event.target)) return
    state = transition(state, {type: "close"})
    render()
    focusQuietly(pill)
  })

  // A choice made in another tab applies here at once.
  win.addEventListener("storage", (event) => {
    if (event.key !== null && event.key !== STORAGE_KEY) return
    memoryChoice = null
    const hadFocus = contains(prompt, doc.activeElement)
    if (prompt) state = transition(state, {type: "storage", choice: currentChoice(), onLanding: onLanding()})
    render()
    publish()
    if (hadFocus && state === "chosen") focusQuietly(pill)
  })

  const onNav = () => {
    if (!prompt) return
    state = transition(state, {type: "nav", choice: currentChoice(), onLanding: onLanding()})
    render()
  }
  win.addEventListener("phx:page-loading-stop", onNav)
  win.addEventListener("popstate", onNav)

  render()
  return {state: () => state}
}
