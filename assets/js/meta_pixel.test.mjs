// Unit tests for meta_pixel.js, run with `node --test` (no npm dependencies).
// test/kanban_web/js_hooks_test.exs runs this file as part of `mix test`
// whenever node is installed.
import {test} from "node:test"
import assert from "node:assert/strict"

import {
  SCRIPT_ORIGIN,
  SCRIPT_SRC,
  validPixelId,
  addressSafe,
  bootstrap,
  install,
  sendConversion,
  signupHook
} from "./meta_pixel.js"
import {install as installGoogleAds} from "./google_ads.js"
import {EVENT_NAME} from "./google_ads_consent.js"

const ID = "1234567890123"

// A page with an optional #meta-pixel-tag container and a consent module whose
// choice the test controls.
function fakePage({
  path = "/pricing",
  choice = null,
  container = true,
  pixelId = ID,
  nonce = "n0nce",
  googleTag = null,
  appendChild = null,
  search = "",
  referrer = ""
} = {}) {
  const listeners = {}
  const scripts = []
  const consent = {value: choice}

  const tag = container
    ? {
        nonce,
        getAttribute: (name) => (name === "data-meta-pixel-id" ? pixelId : null)
      }
    : null

  const google = googleTag
    ? {nonce, getAttribute: (name) => (name === "data-google-ads-tag" ? googleTag : null)}
    : null

  const doc = {
    referrer,
    querySelector: (selector) => {
      if (selector === "[data-meta-pixel-id]") return tag
      if (selector === "[data-google-ads-tag]") return google
      return null
    },
    createElement: (name) => ({tagName: name.toUpperCase()}),
    head: {appendChild: appendChild || ((el) => scripts.push(el))}
  }

  const win = {
    document: doc,
    location: {
      origin: "https://stride.test",
      pathname: path,
      search,
      href: `https://stride.test${path}${search}`
    },
    strideGoogleAdsConsent: {choice: () => consent.value},
    addEventListener: (type, fn) => (listeners[type] ||= []).push(fn),
    removeEventListener: (type, fn) => {
      listeners[type] = (listeners[type] || []).filter((other) => other !== fn)
    },
    // google_ads_consent.js dispatches this after a choice, or with null when
    // another tab clears it.
    choose(value) {
      consent.value = value
      for (const fn of listeners[EVENT_NAME] || []) fn({detail: {choice: value}})
    },
    listenerCount: (type) => (listeners[type] || []).length
  }

  return {win, doc, scripts, calls: () => ((win.fbq && win.fbq.queue) || []).map((args) => Array.from(args))}
}

function mount(hook) {
  const instance = Object.assign(Object.create(hook), {el: {getAttribute: () => null}})
  instance.mounted()
  return instance
}

const count = (calls, ...prefix) =>
  calls.filter((call) => prefix.every((value, i) => call[i] === value)).length

const indexOf = (calls, ...prefix) =>
  calls.findIndex((call) => prefix.every((value, i) => call[i] === value))

test("validPixelId accepts only the server's shape", () => {
  assert.equal(validPixelId(ID), ID)
  assert.equal(validPixelId("1234567890"), "1234567890")
  assert.equal(validPixelId("12345678901234567890"), "12345678901234567890")
})

test("bootstrap builds Meta's queue and keeps an fbq already on the page", () => {
  const win = {}
  const fbq = bootstrap(win)

  assert.equal(win.fbq, fbq)
  assert.equal(win._fbq, fbq)
  assert.equal(fbq.push, fbq)
  assert.equal(fbq.loaded, true)
  assert.equal(fbq.version, "2.0")

  fbq("track", "PageView")
  assert.deepEqual(Array.from(fbq.queue[0]), ["track", "PageView"])

  // Once fbevents.js installs callMethod, calls go there instead of the queue.
  const seen = []
  fbq.callMethod = (...args) => seen.push(args)
  fbq("track", "Lead")
  assert.deepEqual(seen, [["track", "Lead"]])
  assert.equal(fbq.queue.length, 1)

  const existing = () => {}
  assert.equal(bootstrap({fbq: existing}), existing)
})

test("meta pixel does nothing without the tag container", () => {
  const page = fakePage({container: false, choice: "granted"})

  assert.equal(install(page.win, page.doc), null)
  assert.equal(page.win.fbq, undefined)
  assert.equal(page.win.strideMetaPixel, undefined)
  assert.equal(page.scripts.length, 0)
  assert.equal(page.win.listenerCount(EVENT_NAME), 0)

  // With the container but no choice: queued revoke only, no init, no script.
  const unchosen = fakePage()
  install(unchosen.win, unchosen.doc)
  assert.equal(unchosen.scripts.length, 0)
  assert.equal(count(unchosen.calls(), "init"), 0)
  assert.equal(count(unchosen.calls(), "track"), 0)
  assert.equal(unchosen.win.strideMetaPixel.loaded(), false)
})

test("meta pixel revokes consent before init", () => {
  const page = fakePage({choice: "granted"})
  install(page.win, page.doc)

  const calls = page.calls()
  assert.deepEqual(calls[0], ["consent", "revoke"])
  assert.ok(indexOf(calls, "consent", "revoke") < indexOf(calls, "consent", "grant"))
  assert.ok(indexOf(calls, "consent", "grant") < indexOf(calls, "init"))
  // init carries the id and nothing else: no advanced-matching data.
  assert.deepEqual(calls[indexOf(calls, "init")], ["init", ID])
})

test("meta pixel loads fbevents.js only after a granted choice", () => {
  for (const choice of [null, "denied", "maybe"]) {
    const page = fakePage({choice})
    install(page.win, page.doc)
    assert.equal(page.scripts.length, 0, String(choice))
    assert.equal(count(page.calls(), "consent", "grant"), 0, String(choice))
  }

  const page = fakePage()
  install(page.win, page.doc)
  page.win.choose("denied")
  assert.equal(page.scripts.length, 0)

  page.win.choose("granted")
  assert.equal(page.scripts.length, 1)
  assert.equal(page.scripts[0].src, SCRIPT_SRC)
  assert.ok(page.scripts[0].src.startsWith(`${SCRIPT_ORIGIN}/`))
  assert.equal(page.scripts[0].async, true)
  assert.equal(page.scripts[0].nonce, "n0nce")
  assert.equal(page.win.strideMetaPixel.loaded(), true)

  const calls = page.calls()
  assert.ok(indexOf(calls, "consent", "grant") < indexOf(calls, "init"))
  assert.ok(indexOf(calls, "init") < indexOf(calls, "track", "PageView"))
})

test("meta pixel stays unloaded when the address or referrer can carry a token or an id", () => {
  const cases = [
    {path: "/users/register", search: "?invitation_token=s3cret"},
    {path: "/users/register", search: "?fbclid=abc&invitation_token=s3cret"},
    {path: "/users/confirmation-pending", referrer: "https://stride.test/users/register?invitation_token=s3cret"},
    {path: "/users/register", referrer: "https://stride.test/invitations/s3cret"},
    {path: "/users/register", referrer: "https://stride.test/users/reset-password/s3cret"},
    {path: "/users/register", referrer: "https://stride.test/users/confirm/s3cret"},
    {path: "/", referrer: "https://stride.test/users/settings/confirm-email/s3cret"},
    {path: "/resources", referrer: "https://stride.test/boards/42/goals/s3cret"},
    {path: "/", referrer: "https://stride.test/org/audit/streaming/s3cret"},
    {path: "/pricing", referrer: "https://stride.test/product"},
    {path: "/", referrer: "not a url"}
  ]

  for (const page of cases.map((options) => fakePage({choice: "granted", ...options}))) {
    install(page.win, page.doc)
    page.win.choose("granted")
    const label = `${page.win.location.pathname}${page.win.location.search} from ${page.doc.referrer}`

    assert.equal(addressSafe(page.win, page.doc), false, label)
    assert.equal(page.scripts.length, 0, label)
    assert.equal(count(page.calls(), "init"), 0, label)
    assert.equal(count(page.calls(), "track"), 0, label)
    assert.equal(page.win.strideMetaPixel.loaded(), false, label)
    assert.equal(sendConversion(page.win), false, label)
    assert.ok(!JSON.stringify(page.calls()).includes("s3cret"), label)
  }
})

test("meta pixel loads with Meta's click id, campaign tags and an outside referrer", () => {
  const cases = [
    {search: "?fbclid=IwAR0abc&utm_source=meta&utm_campaign=launch"},
    {referrer: "https://www.google.com/search?q=stride"},
    {referrer: "https://stride.test/pricing?utm_medium=cpc"},
    {referrer: "https://stride.test/"},
    {referrer: "https://stride.test/users/register"}
  ]

  for (const page of cases.map((options) => fakePage({choice: "granted", ...options}))) {
    install(page.win, page.doc)
    const label = `${page.win.location.search} from ${page.doc.referrer}`

    assert.equal(addressSafe(page.win, page.doc), true, label)
    assert.equal(page.scripts.length, 1, label)
    assert.equal(count(page.calls(), "track", "PageView"), 1, label)
  }
})

// A stand-in for fbevents.js loading: it replays the queue in order and, as
// the real script does, holds every call after a revoke, a queued grant
// included, until a grant arrives live, after it loaded.
function loadFbevents(win) {
  const sent = []
  const held = []
  let revoked = false

  const handle = (args, live) => {
    const [method, value] = args
    if (method === "consent" && value === "revoke") {
      revoked = true
    } else if (method === "consent" && value === "grant" && live) {
      revoked = false
      for (const call of held.splice(0)) handle(call, false)
    } else if (revoked) {
      held.push(args)
    } else {
      sent.push(args)
    }
  }

  for (const args of win.fbq.queue.splice(0)) handle(Array.from(args), false)
  win.fbq.callMethod = (...args) => handle(args, true)
  return {sent, held}
}

test("meta pixel sends the grant again once fbevents.js loads, releasing init and PageView", () => {
  const page = fakePage()
  install(page.win, page.doc)
  page.win.choose("granted")

  const meta = loadFbevents(page.win)
  // The queued grant alone leaves Meta holding everything behind the revoke.
  assert.equal(count(meta.sent, "init"), 0)
  assert.ok(count(meta.held, "init") === 1 && count(meta.held, "track", "PageView") === 1)

  page.scripts[0].onload()

  assert.deepEqual(meta.held, [])
  assert.deepEqual(meta.sent[indexOf(meta.sent, "init")], ["init", ID])
  assert.equal(count(meta.sent, "track", "PageView"), 1)
  assert.ok(indexOf(meta.sent, "init") < indexOf(meta.sent, "track", "PageView"))
})

test("meta pixel sends no grant on load after the visitor declined while it loaded", () => {
  const page = fakePage()
  install(page.win, page.doc)
  page.win.choose("granted")
  page.win.choose("denied")

  const meta = loadFbevents(page.win)
  page.scripts[0].onload()

  assert.equal(count(meta.sent, "init"), 0)
  assert.equal(count(meta.sent, "track"), 0)
  assert.equal(count(meta.held, "track", "PageView"), 1)
})

test("meta pixel's load handler survives a broken fbq", () => {
  const page = fakePage({choice: "granted"})
  install(page.win, page.doc)
  page.win.fbq.callMethod = () => {
    throw new Error("broken")
  }

  assert.doesNotThrow(() => page.scripts[0].onload())
})

test("meta pixel reads the nonce from the attribute when the property is empty", () => {
  const page = fakePage({choice: "granted", nonce: ""})
  page.doc.querySelector = () => ({
    nonce: "",
    getAttribute: (name) => ({"data-meta-pixel-id": ID, nonce: "attr-nonce"})[name] || null
  })
  install(page.win, page.doc)
  assert.equal(page.scripts[0].nonce, "attr-nonce")

  const bare = fakePage({choice: "granted", nonce: ""})
  install(bare.win, bare.doc)
  assert.equal(bare.scripts[0].nonce, undefined)
})

test("meta pixel loads the script once per page load", () => {
  const page = fakePage({choice: "granted"})
  install(page.win, page.doc)

  page.win.choose("granted")
  page.win.choose("denied")
  page.win.choose("granted")

  assert.equal(page.scripts.length, 1)
  assert.equal(count(page.calls(), "init"), 1)
  assert.equal(count(page.calls(), "track", "PageView"), 1)
})

test("meta pixel sets disablePushState and autoConfig off", () => {
  const page = fakePage({choice: "granted"})
  install(page.win, page.doc)

  assert.equal(page.win.fbq.disablePushState, true)

  const calls = page.calls()
  assert.deepEqual(calls[indexOf(calls, "set", "autoConfig")], ["set", "autoConfig", false, ID])
  assert.ok(indexOf(calls, "set", "autoConfig") < indexOf(calls, "init"))

  // Set before anything loads, so it holds without a grant too.
  const unchosen = fakePage()
  install(unchosen.win, unchosen.doc)
  assert.equal(unchosen.win.fbq.disablePushState, true)
  assert.equal(count(unchosen.calls(), "set", "autoConfig"), 1)
})

test("meta pixel revokes after a later decline", () => {
  const page = fakePage({choice: "granted"})
  install(page.win, page.doc)

  page.win.choose("denied")
  assert.deepEqual(page.calls().at(-1), ["consent", "revoke"])

  // Another tab clearing the choice arrives as null.
  page.win.choose("granted")
  assert.deepEqual(page.calls().at(-1), ["consent", "grant"])
  page.win.choose(null)
  assert.deepEqual(page.calls().at(-1), ["consent", "revoke"])

  assert.equal(count(page.calls(), "init"), 1)
  assert.equal(page.scripts.length, 1)
})

test("meta pixel sends no PageView after a live navigation", () => {
  const page = fakePage({path: "/resources", choice: "granted"})
  install(page.win, page.doc)

  // /resources to /resources/:id is a live navigation: nothing listens for it.
  page.win.location.pathname = "/resources/1"
  page.win.choose("granted")
  assert.equal(count(page.calls(), "track", "PageView"), 1)

  // A grant after a live navigation off a landing page loads nothing.
  const off = fakePage({path: "/pricing"})
  install(off.win, off.doc)
  off.win.location.pathname = "/users/log-in"
  off.win.choose("granted")
  assert.equal(off.scripts.length, 0)
  assert.equal(count(off.calls(), "init"), 0)
  assert.equal(off.win.strideMetaPixel.loaded(), false)
})

test("meta pixel survives a blocked script insert and leaves Google Ads loading", () => {
  const page = fakePage({
    choice: "granted",
    googleTag: "AW-123456789",
    appendChild: (el) => {
      if (el.src === SCRIPT_SRC) throw new Error("blocked")
      page.scripts.push(el)
    }
  })

  assert.doesNotThrow(() => install(page.win, page.doc))
  assert.doesNotThrow(() => installGoogleAds(page.win, page.doc))

  assert.equal(page.scripts.length, 1)
  assert.match(page.scripts[0].src, /googletagmanager/)
  // init and PageView are not queued a second time on a later grant.
  page.win.choose("granted")
  assert.equal(count(page.calls(), "init"), 1)
})

test("meta pixel passes no personal data to fbq", () => {
  const page = fakePage({choice: "granted", path: "/users/confirmation-pending"})
  install(page.win, page.doc)
  const hook = signupHook(page.win)
  mount(hook)

  for (const call of page.calls()) {
    for (const arg of call) {
      assert.notEqual(typeof arg, "object", JSON.stringify(call))
      assert.ok(!String(arg).includes("@"), JSON.stringify(call))
    }
  }
})

test("meta pixel ignores a malformed pixel id", () => {
  for (const bad of [null, "", "12345", "123456789012345678901", "1234567890abc", " 1234567890", "1234567890\"><script>", "AW-1234567890"]) {
    const page = fakePage({choice: "granted", pixelId: bad})
    assert.equal(install(page.win, page.doc), null, String(bad))
    assert.equal(page.win.fbq, undefined, String(bad))
    assert.equal(page.scripts.length, 0, String(bad))
  }

  for (const bad of [undefined, 1234567890, {}]) {
    assert.equal(validPixelId(bad), null, String(bad))
  }
})

test("signup hook sends CompleteRegistration once when granted", () => {
  const page = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(page.win, page.doc)

  const hook = signupHook(page.win)
  mount(hook)
  // A LiveView remount of the same page shares the hook's state.
  mount(hook)
  page.win.choose("granted")

  assert.equal(count(page.calls(), "track", "CompleteRegistration"), 1)
  const conversion = page.calls()[indexOf(page.calls(), "track", "CompleteRegistration")]
  assert.deepEqual(conversion, ["track", "CompleteRegistration"])
})

test("signup hook sends the conversion when the visitor accepts after it mounted", () => {
  const page = fakePage({path: "/users/confirmation-pending"})
  install(page.win, page.doc)

  const instance = mount(signupHook(page.win))
  assert.equal(count(page.calls(), "track", "CompleteRegistration"), 0)

  page.win.choose("granted")
  page.win.choose("granted")
  assert.equal(count(page.calls(), "track", "CompleteRegistration"), 1)

  instance.destroyed()
  // Only the pixel's own listener is left.
  assert.equal(page.win.listenerCount(EVENT_NAME), 1)
})

test("signup hook sends nothing when declined or not loaded", () => {
  const declined = fakePage({path: "/users/confirmation-pending", choice: "denied"})
  install(declined.win, declined.doc)
  const instance = mount(signupHook(declined.win))
  declined.win.choose("denied")
  assert.equal(count(declined.calls(), "track", "CompleteRegistration"), 0)
  instance.destroyed()

  // The pixel loaded, then the visitor declined before the hook mounted.
  const withdrawn = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(withdrawn.win, withdrawn.doc)
  withdrawn.win.choose("denied")
  mount(signupHook(withdrawn.win))
  assert.equal(count(withdrawn.calls(), "track", "CompleteRegistration"), 0)

  // Granted and fbq defined, but the pixel never loaded (a live navigation
  // left the landing pages before the grant).
  const offPage = fakePage({path: "/users/log-in", choice: "granted"})
  install(offPage.win, offPage.doc)
  assert.equal(typeof offPage.win.fbq, "function")
  assert.equal(sendConversion(offPage.win), false)
  assert.equal(count(offPage.calls(), "track", "CompleteRegistration"), 0)

  // Granted, but no tag container on the page: the pixel never loaded.
  const unloaded = fakePage({path: "/users/confirmation-pending", choice: "granted", container: false})
  install(unloaded.win, unloaded.doc)
  mount(signupHook(unloaded.win))
  assert.equal(unloaded.win.fbq, undefined)

  assert.equal(sendConversion({}), false)
  assert.equal(sendConversion({strideGoogleAdsConsent: {choice: () => "granted"}}), false)
  assert.equal(
    sendConversion({
      strideGoogleAdsConsent: {choice: () => "granted"},
      strideMetaPixel: {loaded: () => true}
    }),
    false
  )
  assert.equal(
    sendConversion({
      strideGoogleAdsConsent: {
        choice: () => {
          throw new Error("storage")
        }
      }
    }),
    false
  )
})

test("google ads and meta pixel load independently", () => {
  // Meta enabled, Google disabled: no Google container.
  const metaOnly = fakePage({choice: "granted"})
  assert.equal(installGoogleAds(metaOnly.win, metaOnly.doc), null)
  install(metaOnly.win, metaOnly.doc)
  assert.equal(metaOnly.scripts.length, 1)
  assert.equal(metaOnly.win.gtag, undefined)

  // Google enabled, Meta disabled: no Meta container.
  const googleOnly = fakePage({choice: "granted", container: false, googleTag: "AW-123456789"})
  assert.equal(install(googleOnly.win, googleOnly.doc), null)
  installGoogleAds(googleOnly.win, googleOnly.doc)
  assert.equal(googleOnly.scripts.length, 1)
  assert.equal(googleOnly.win.fbq, undefined)
})
