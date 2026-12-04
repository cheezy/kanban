// Unit tests for google_ads_consent.js, run with `node --test` (no npm
// dependencies). test/kanban_web/js_hooks_test.exs runs this file as part of
// `mix test` whenever node is installed.
import {test} from "node:test"
import assert from "node:assert/strict"

import {
  STORAGE_KEY,
  EVENT_NAME,
  isLandingPath,
  storageOf,
  readChoice,
  writeChoice,
  consentSignals,
  metaConsent,
  transition,
  install
} from "./google_ads_consent.js"

// The page's version carries the enabled vendor set
// (KanbanWeb.GoogleAdsConsent.consent_version/1).
const VERSION = "2026-12-04:google"
const PREVIOUS_VERSION = "2026-11-28"
const BOTH_VERSION = "2026-12-04:google+meta"

function memoryStorage(initial = {}) {
  const data = {...initial}
  return {
    data,
    getItem: (key) => (key in data ? data[key] : null),
    setItem: (key, value) => { data[key] = String(value) },
    removeItem: (key) => { delete data[key] }
  }
}

function throwingStorage() {
  return {
    getItem: () => { throw new Error("SecurityError") },
    setItem: () => { throw new Error("QuotaExceededError") }
  }
}

function stored(choice, version = VERSION, at = "2026-11-28T12:00:00.000Z") {
  return {[STORAGE_KEY]: JSON.stringify({choice, version, at})}
}

const DENIED = {
  ad_storage: "denied",
  ad_user_data: "denied",
  ad_personalization: "denied",
  analytics_storage: "denied"
}

// --- pure functions --------------------------------------------------------

test("no stored choice maps to all four signals denied", () => {
  assert.equal(readChoice(memoryStorage(), VERSION), null)
  assert.deepEqual({...consentSignals(readChoice(memoryStorage(), VERSION))}, DENIED)
})

test("Accept maps to ad_storage and ad_user_data granted, ad_personalization and analytics_storage denied", () => {
  assert.deepEqual({...consentSignals("granted")}, {
    ad_storage: "granted",
    ad_user_data: "granted",
    ad_personalization: "denied",
    analytics_storage: "denied"
  })
})

test("Decline and unknown values map to all four signals denied", () => {
  for (const choice of ["denied", null, undefined, "yes", "GRANTED", 1]) {
    assert.deepEqual({...consentSignals(choice)}, DENIED)
  }
})

test("metaConsent maps granted to grant and everything else to revoke", () => {
  assert.equal(metaConsent("granted"), "grant")
  for (const choice of ["denied", null, undefined, "yes", "GRANTED", 1]) {
    assert.equal(metaConsent(choice), "revoke", String(choice))
  }
})

test("a choice stored under the previous consent version reads as no choice", () => {
  const storage = memoryStorage(stored("granted", PREVIOUS_VERSION))
  assert.equal(readChoice(storage, VERSION), null)
  assert.deepEqual({...consentSignals(readChoice(storage, VERSION))}, DENIED)
  assert.equal(metaConsent(readChoice(storage, VERSION)), "revoke")
})

test("consentSignals returns a fresh frozen object", () => {
  const first = consentSignals("granted")
  assert.ok(Object.isFrozen(first))
  assert.notEqual(first, consentSignals("granted"))
})

test("a stored choice with an older consent-text version is treated as no choice", () => {
  const storage = memoryStorage(stored("granted", "draft-2026-01-01"))
  assert.equal(readChoice(storage, VERSION), null)
  assert.deepEqual({...consentSignals(readChoice(storage, VERSION))}, DENIED)
})

test("a stored choice for the current version is read back", () => {
  assert.equal(readChoice(memoryStorage(stored("granted")), VERSION), "granted")
  assert.equal(readChoice(memoryStorage(stored("denied")), VERSION), "denied")
})

test("malformed, wrong-choice or timestamp-less values read as no choice", () => {
  const cases = [
    "not json",
    "null",
    "42",
    JSON.stringify({choice: "maybe", version: VERSION, at: "x"}),
    JSON.stringify({choice: "granted", version: VERSION}),
    JSON.stringify({choice: "granted", at: "x"})
  ]
  for (const raw of cases) {
    assert.equal(readChoice(memoryStorage({[STORAGE_KEY]: raw}), VERSION), null, raw)
  }
  assert.equal(readChoice(memoryStorage(stored("granted")), undefined), null)
  assert.equal(readChoice(null, VERSION), null)
})

test("storage that throws (private mode) falls back to denied without breaking the page", () => {
  assert.equal(readChoice(throwingStorage(), VERSION), null)
  assert.deepEqual({...consentSignals(readChoice(throwingStorage(), VERSION))}, DENIED)
  assert.equal(writeChoice(throwingStorage(), "granted", VERSION), false)
})

test("storageOf returns null when the localStorage getter throws", () => {
  const win = {}
  Object.defineProperty(win, "localStorage", { get() { throw new Error("SecurityError") } })
  assert.equal(storageOf(win), null)
  assert.equal(storageOf(null), null)
  const storage = memoryStorage()
  assert.equal(storageOf({localStorage: storage}), storage)
})

test("writeChoice stores only the choice, the version and a timestamp", () => {
  const storage = memoryStorage()
  assert.equal(writeChoice(storage, "granted", VERSION, new Date("2026-11-28T12:00:00Z")), true)
  assert.deepEqual(JSON.parse(storage.data[STORAGE_KEY]), {
    choice: "granted",
    version: VERSION,
    at: "2026-11-28T12:00:00.000Z"
  })
})

test("writeChoice refuses an unknown choice or a missing version", () => {
  const storage = memoryStorage()
  assert.equal(writeChoice(storage, "maybe", VERSION), false)
  assert.equal(writeChoice(storage, "granted", null), false)
  assert.equal(writeChoice(null, "granted", VERSION), false)
  assert.deepEqual(storage.data, {})
})

test("isLandingPath accepts the five landing pages only", () => {
  for (const path of ["/", "/pricing", "/resources", "/resources/", "/users/register", "/users/confirmation-pending"]) {
    assert.equal(isLandingPath(path), true, path)
  }
  for (const path of ["/resources/1", "/users/log-in", "/product", "/privacy", "/boards/1", "", null]) {
    assert.equal(isLandingPath(path), false, String(path))
  }
})

test("isLandingPath reads repeated slashes the way the router does", () => {
  for (const path of ["//", "///", "//pricing", "/pricing//", "/users//register", "//resources/"]) {
    assert.equal(isLandingPath(path), true, path)
  }
  for (const path of ["//product", "/resources//1", "//users/log-in"]) {
    assert.equal(isLandingPath(path), false, path)
  }
})

test("transition covers every state change", () => {
  assert.equal(transition("unknown", {type: "load", choice: null, onLanding: true}), "asking")
  assert.equal(transition("unknown", {type: "load", choice: "denied", onLanding: true}), "chosen")
  assert.equal(transition("unknown", {type: "load", choice: null, onLanding: false}), "offpage")
  assert.equal(transition("asking", {type: "choose"}), "chosen")
  assert.equal(transition("reviewing", {type: "choose"}), "chosen")
  assert.equal(transition("offpage", {type: "choose"}), "offpage")
  assert.equal(transition("chosen", {type: "reopen"}), "reviewing")
  assert.equal(transition("asking", {type: "reopen"}), "asking")
  assert.equal(transition("reviewing", {type: "close"}), "chosen")
  assert.equal(transition("asking", {type: "close"}), "asking")
  assert.equal(transition("asking", {type: "storage", choice: "granted", onLanding: true}), "chosen")
  assert.equal(transition("chosen", {type: "storage", choice: null, onLanding: true}), "asking")
  assert.equal(transition("reviewing", {type: "storage", choice: "denied", onLanding: true}), "reviewing")
  assert.equal(transition("asking", {type: "nav", choice: null, onLanding: false}), "offpage")
  assert.equal(transition("offpage", {type: "nav", choice: "granted", onLanding: true}), "chosen")
  assert.equal(transition("chosen", {type: "bogus"}), "chosen")
})

// --- install, against a minimal fake DOM -------------------------------------

function fakeElement(attrs = {}, parent = null) {
  const el = {
    attrs: {...attrs},
    parent,
    textContent: "",
    focused: false,
    getAttribute: (name) => (name in el.attrs ? el.attrs[name] : null),
    setAttribute: (name, value) => { el.attrs[name] = value },
    removeAttribute: (name) => { delete el.attrs[name] },
    hasAttribute: (name) => name in el.attrs,
    focus: () => { el.focused = true },
    contains(other) {
      for (let node = other; node; node = node.parent) if (node === el) return true
      return false
    },
    closest(selector) {
      const wanted = selector.replace(/^\[|\]$/g, "")
      for (let node = el; node; node = node.parent) if (wanted in node.attrs) return node
      return null
    },
    querySelector: (selector) => null
  }
  return el
}

function fakePage({path = "/", storage = memoryStorage(), withPrompt = true, withControl = false, version = VERSION} = {}) {
  const all = []
  const add = (attrs, parent) => { const el = fakeElement(attrs, parent); all.push(el); return el }

  const prompt = withPrompt
    ? add({"data-google-ads-consent": "", "data-consent-version": version, "data-saved-granted": "Saved: allowed", "data-saved-denied": "Saved: declined", hidden: ""})
    : null
  const heading = prompt ? add({"data-google-ads-consent-heading": ""}, prompt) : null
  if (prompt) prompt.querySelector = (sel) => (sel === "[data-google-ads-consent-heading]" ? heading : null)
  const accept = prompt ? add({"data-google-ads-consent-choice": "granted"}, prompt) : null
  const decline = prompt ? add({"data-google-ads-consent-choice": "denied"}, prompt) : null
  const close = prompt ? add({"data-google-ads-consent-close": "", hidden: ""}, prompt) : null
  const pill = prompt ? add({"data-google-ads-consent-pill": "", hidden: ""}) : null

  const control = withControl
    ? add({"data-google-ads-consent-control": "", "data-consent-version": version, "data-saved-granted": "Saved: allowed", "data-saved-denied": "Saved: declined", hidden: ""})
    : null
  const controlDecline = control ? add({"data-google-ads-consent-choice": "denied"}, control) : null
  const current = control
    ? add({"data-google-ads-consent-current": "", "data-label-granted": "Allowed", "data-label-denied": "Declined", "data-label-none": "No choice"}, control)
    : null
  const status = add({"data-google-ads-consent-status": ""})

  const docListeners = {}
  const winListeners = {}
  const events = []

  const matching = (selector) => {
    const wanted = selector.replace(/^\[|\]$/g, "")
    return all.filter((el) => wanted in el.attrs)
  }

  const doc = {
    activeElement: null,
    querySelector: (selector) => matching(selector)[0] || null,
    querySelectorAll: (selector) => matching(selector),
    addEventListener: (type, fn) => { (docListeners[type] ||= []).push(fn) },
    fire: (type, event) => (docListeners[type] || []).forEach((fn) => fn(event))
  }

  const win = {
    location: {pathname: path},
    localStorage: storage,
    CustomEvent: class { constructor(type, init) { this.type = type; this.detail = init.detail } },
    dispatchEvent: (event) => { events.push(event) },
    addEventListener: (type, fn) => { (winListeners[type] ||= []).push(fn) },
    fire: (type, event = {}) => (winListeners[type] || []).forEach((fn) => fn(event))
  }

  return {win, doc, prompt, heading, accept, decline, close, pill, control, controlDecline, current, status, events, storage}
}

const isHidden = (el) => el.hasAttribute("hidden")

test("install does nothing on a page with no prompt or control", () => {
  const page = fakePage({withPrompt: false})
  assert.equal(install(page.win, page.doc), null)
  assert.equal(page.win.strideGoogleAdsConsent, undefined)
})

test("the prompt shows when no valid choice exists and nothing is pre-selected", () => {
  const page = fakePage()
  const handle = install(page.win, page.doc)
  assert.equal(handle.state(), "asking")
  assert.equal(isHidden(page.prompt), false)
  assert.equal(isHidden(page.pill), true)
  assert.equal(page.storage.data[STORAGE_KEY], undefined)
  assert.deepEqual({...page.win.strideGoogleAdsConsent.signals()}, DENIED)
})

test("a server-rendered prompt hides itself when a valid choice exists", () => {
  const page = fakePage({storage: memoryStorage(stored("denied"))})
  install(page.win, page.doc)
  assert.equal(isHidden(page.prompt), true)
  assert.equal(isHidden(page.pill), false)
})

test("Accept stores the choice, closes the prompt, announces and publishes granted signals", () => {
  const page = fakePage()
  install(page.win, page.doc)
  page.doc.fire("click", {target: page.accept})

  assert.equal(readChoice(page.storage, VERSION), "granted")
  assert.equal(isHidden(page.prompt), true)
  assert.equal(isHidden(page.pill), false)
  assert.equal(page.pill.focused, true)
  assert.equal(page.status.textContent, "Saved: allowed")
  assert.equal(page.events.at(-1).type, EVENT_NAME)
  assert.equal(page.events.at(-1).detail.signals.ad_storage, "granted")
  assert.equal(page.events.at(-1).detail.meta, "grant")
  assert.equal(page.win.strideGoogleAdsConsent.choice(), "granted")
  assert.equal(page.win.strideGoogleAdsConsent.meta(), "grant")
})

test("Decline publishes the Meta revoke and every Google signal denied", () => {
  const page = fakePage({version: BOTH_VERSION})
  install(page.win, page.doc)
  assert.equal(page.win.strideGoogleAdsConsent.meta(), "revoke")
  page.doc.fire("click", {target: page.decline})

  assert.equal(readChoice(page.storage, BOTH_VERSION), "denied")
  assert.equal(page.events.at(-1).detail.meta, "revoke")
  assert.deepEqual({...page.events.at(-1).detail.signals}, DENIED)
  assert.equal(page.win.strideGoogleAdsConsent.meta(), "revoke")
})

test("the consent API is frozen and adds meta beside choice and signals", () => {
  const page = fakePage()
  install(page.win, page.doc)
  const api = page.win.strideGoogleAdsConsent
  assert.ok(Object.isFrozen(api))
  assert.deepEqual(Object.keys(api).sort(), ["choice", "meta", "signals"])
})

test("turning the Meta Pixel on after a Google-only Accept asks again", () => {
  const storage = memoryStorage(stored("granted", VERSION))
  const page = fakePage({storage, version: BOTH_VERSION})
  const handle = install(page.win, page.doc)

  assert.equal(handle.state(), "asking")
  assert.equal(isHidden(page.prompt), false)
  assert.equal(page.win.strideGoogleAdsConsent.choice(), null)
  assert.equal(page.win.strideGoogleAdsConsent.meta(), "revoke")
  assert.deepEqual({...page.win.strideGoogleAdsConsent.signals()}, DENIED)
})

test("a choice made in one tab is honoured by a second tab that loads afterwards", () => {
  const storage = memoryStorage()
  const first = fakePage({path: "/pricing", storage, version: BOTH_VERSION})
  install(first.win, first.doc)
  first.doc.fire("click", {target: first.accept})

  const second = fakePage({path: "/", storage, version: BOTH_VERSION})
  const handle = install(second.win, second.doc)
  assert.equal(handle.state(), "chosen")
  assert.equal(second.win.strideGoogleAdsConsent.meta(), "grant")
})

test("a choice made on one landing page is honoured on another without asking again", () => {
  const storage = memoryStorage()
  const first = fakePage({path: "/pricing", storage})
  install(first.win, first.doc)
  first.doc.fire("click", {target: first.decline})

  const second = fakePage({path: "/users/register", storage})
  install(second.win, second.doc)
  assert.equal(isHidden(second.prompt), true)
  assert.equal(second.win.strideGoogleAdsConsent.choice(), "denied")
})

test("the pill reopens the prompt to change the choice, and Escape closes it again", () => {
  const page = fakePage({storage: memoryStorage(stored("granted"))})
  const handle = install(page.win, page.doc)

  page.doc.fire("click", {target: page.pill})
  assert.equal(handle.state(), "reviewing")
  assert.equal(isHidden(page.prompt), false)
  assert.equal(isHidden(page.close), false)
  assert.equal(page.heading.focused, true)

  page.doc.fire("keydown", {key: "Escape", target: page.heading})
  assert.equal(handle.state(), "chosen")
  assert.equal(isHidden(page.prompt), true)

  page.doc.fire("click", {target: page.pill})
  page.doc.fire("click", {target: page.decline})
  assert.equal(readChoice(page.storage, VERSION), "denied")
  assert.equal(handle.state(), "chosen")
})

test("the close button closes a reopened prompt", () => {
  const page = fakePage({storage: memoryStorage(stored("granted"))})
  const handle = install(page.win, page.doc)
  page.doc.fire("click", {target: page.pill})
  page.doc.fire("click", {target: page.close})
  assert.equal(handle.state(), "chosen")
  assert.equal(page.pill.focused, true)
})

test("a choice made in another tab is applied when the storage event fires", () => {
  const page = fakePage()
  const handle = install(page.win, page.doc)
  page.storage.setItem(STORAGE_KEY, stored("granted")[STORAGE_KEY])
  page.win.fire("storage", {key: "other-key"})
  assert.equal(handle.state(), "asking")
  page.win.fire("storage", {key: STORAGE_KEY})
  assert.equal(handle.state(), "chosen")
  assert.equal(isHidden(page.prompt), true)
})

test("a live navigation off the landing pages hides the prompt, and back shows it", () => {
  const page = fakePage({path: "/resources"})
  const handle = install(page.win, page.doc)
  page.win.location.pathname = "/resources/getting-started"
  page.win.fire("phx:page-loading-stop")
  assert.equal(handle.state(), "offpage")
  assert.equal(isHidden(page.prompt), true)
  assert.equal(isHidden(page.pill), true)

  page.win.location.pathname = "/resources"
  page.win.fire("popstate")
  assert.equal(handle.state(), "asking")
  assert.equal(isHidden(page.prompt), false)
})

test("a prompt loaded on a non-landing page stays hidden until a live navigation reaches a landing page", () => {
  const page = fakePage({path: "/resources/getting-started"})
  const handle = install(page.win, page.doc)
  assert.equal(handle.state(), "offpage")
  assert.equal(isHidden(page.prompt), true)
  assert.equal(isHidden(page.pill), true)

  page.win.location.pathname = "/resources"
  page.win.fire("phx:page-loading-stop")
  assert.equal(handle.state(), "asking")
  assert.equal(isHidden(page.prompt), false)
})

test("throwing storage still applies the choice for this page view and keeps the page working", () => {
  const page = fakePage({storage: throwingStorage(), version: BOTH_VERSION})
  const handle = install(page.win, page.doc)
  assert.equal(handle.state(), "asking")
  assert.equal(page.win.strideGoogleAdsConsent.meta(), "revoke")
  page.doc.fire("click", {target: page.accept})
  assert.equal(handle.state(), "chosen")
  assert.equal(page.win.strideGoogleAdsConsent.choice(), "granted")
  assert.equal(page.win.strideGoogleAdsConsent.meta(), "grant")

  const reload = fakePage({storage: throwingStorage(), version: BOTH_VERSION})
  install(reload.win, reload.doc)
  assert.equal(reload.win.strideGoogleAdsConsent.meta(), "revoke")
})

test("the privacy control changes the stored choice and shows the current one", () => {
  const page = fakePage({path: "/privacy", withPrompt: false, withControl: true, storage: memoryStorage(stored("granted"))})
  assert.equal(isHidden(page.control), true)
  install(page.win, page.doc)
  assert.equal(isHidden(page.control), false, "the script reveals the server-hidden control")
  assert.equal(page.current.textContent, "Allowed")

  page.doc.fire("click", {target: page.controlDecline})
  assert.equal(readChoice(page.storage, VERSION), "denied")
  assert.equal(page.current.textContent, "Declined")
  assert.equal(page.status.textContent, "Saved: declined")
})

test("signals() reflects a choice withdrawn in another tab", () => {
  const storage = memoryStorage(stored("granted"))
  const page = fakePage({storage})
  install(page.win, page.doc)
  assert.equal(page.win.strideGoogleAdsConsent.signals().ad_storage, "granted")
  storage.removeItem(STORAGE_KEY)
  page.win.fire("storage", {key: STORAGE_KEY})
  assert.equal(page.win.strideGoogleAdsConsent.signals().ad_storage, "denied")
})

test("a Decline that fails to save still wins over an earlier stored grant", () => {
  const storage = memoryStorage(stored("granted"))
  storage.setItem = () => { throw new Error("QuotaExceededError") }
  const page = fakePage({storage})
  install(page.win, page.doc)
  assert.equal(page.win.strideGoogleAdsConsent.signals().ad_storage, "granted")

  page.doc.fire("click", {target: page.pill})
  page.doc.fire("click", {target: page.decline})
  assert.deepEqual({...page.win.strideGoogleAdsConsent.signals()}, DENIED)
  assert.equal(page.events.at(-1).detail.signals.ad_storage, "denied")
  assert.equal(storage.data[STORAGE_KEY], undefined)
})

test("a Decline that fails to save stays denied even when the stale grant cannot be removed", () => {
  const storage = memoryStorage(stored("granted"))
  storage.setItem = () => { throw new Error("QuotaExceededError") }
  storage.removeItem = () => { throw new Error("SecurityError") }
  const page = fakePage({storage})
  install(page.win, page.doc)
  page.doc.fire("click", {target: page.pill})
  page.doc.fire("click", {target: page.decline})
  assert.deepEqual({...page.win.strideGoogleAdsConsent.signals()}, DENIED)
})

test("a choice saved in another tab replaces a choice this page could not save", () => {
  const data = {}
  let writable = false
  const storage = {
    data,
    getItem: (key) => (key in data ? data[key] : null),
    setItem: (key, value) => {
      if (!writable) throw new Error("QuotaExceededError")
      data[key] = String(value)
    },
    removeItem: (key) => { delete data[key] }
  }
  const page = fakePage({storage})
  install(page.win, page.doc)
  page.doc.fire("click", {target: page.decline})
  assert.equal(page.win.strideGoogleAdsConsent.choice(), "denied")

  data[STORAGE_KEY] = stored("granted")[STORAGE_KEY]
  page.win.fire("storage", {key: STORAGE_KEY})
  assert.equal(page.win.strideGoogleAdsConsent.choice(), "granted")
})
