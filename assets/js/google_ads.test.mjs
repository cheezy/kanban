// Unit tests for google_ads.js, run with `node --test` (no npm dependencies).
// test/kanban_web/js_hooks_test.exs runs this file as part of `mix test`
// whenever node is installed.
import {test} from "node:test"
import assert from "node:assert/strict"

import {
  SCRIPT_ORIGIN,
  validTagId,
  validSendTo,
  consentChoice,
  bootstrap,
  configParams,
  pageUrls,
  install,
  sendConversion,
  signupHook
} from "./google_ads.js"
import {EVENT_NAME} from "./google_ads_consent.js"

const TAG = "AW-123456789"
const SEND_TO = "AW-123456789/AbC-12_xyz"

// A page with an optional #google-ads-tag container and a consent module
// whose choice the test controls.
function fakePage({
  path = "/pricing",
  href = `https://stride.test${path}`,
  referrer = "",
  choice = null,
  container = true,
  tagId = TAG,
  nonce = "n0nce"
} = {}) {
  const listeners = {}
  const scripts = []
  const consent = {value: choice}

  const tag = container
    ? {
        nonce,
        getAttribute: (name) => (name === "data-google-ads-tag" ? tagId : null)
      }
    : null

  const doc = {
    referrer,
    querySelector: (selector) => (selector === "[data-google-ads-tag]" ? tag : null),
    createElement: (name) => ({tagName: name.toUpperCase()}),
    head: {appendChild: (el) => scripts.push(el)}
  }

  const win = {
    document: doc,
    location: {pathname: path, href},
    strideGoogleAdsConsent: {choice: () => consent.value},
    addEventListener: (type, fn) => (listeners[type] ||= []).push(fn),
    removeEventListener: (type, fn) => {
      listeners[type] = (listeners[type] || []).filter((other) => other !== fn)
    },
    // google_ads_consent.js dispatches this after a choice.
    choose(value) {
      consent.value = value
      for (const fn of listeners[EVENT_NAME] || []) fn({detail: {choice: value}})
    },
    listenerCount: (type) => (listeners[type] || []).length
  }

  return {win, doc, scripts, calls: () => (win.dataLayer || []).map((args) => Array.from(args))}
}

function hookFor(attrs) {
  return {el: {getAttribute: (name) => (name in attrs ? attrs[name] : null)}}
}

function mount(hook, el) {
  const instance = Object.assign(Object.create(hook), el)
  instance.mounted()
  return instance
}

test("validTagId and validSendTo accept only the server's shapes", () => {
  assert.equal(validTagId(TAG), TAG)
  assert.equal(validSendTo(SEND_TO), SEND_TO)

  for (const bad of [null, undefined, 42, "", "GTM-ABC123", "AW-12", "AW-123456789\"><script>", " AW-123456789"]) {
    assert.equal(validTagId(bad), null, String(bad))
  }

  for (const bad of [null, "", TAG, "AW-123456789/", "AW-123456789/a b", "AW-123456789/x/y", "G-123/abc"]) {
    assert.equal(validSendTo(bad), null, String(bad))
  }
})

test("consentChoice reads the consent module and tolerates its absence or a throw", () => {
  assert.equal(consentChoice({strideGoogleAdsConsent: {choice: () => "granted"}}), "granted")
  assert.equal(consentChoice({}), null)
  assert.equal(consentChoice(null), null)
  assert.equal(consentChoice({strideGoogleAdsConsent: {choice: () => { throw new Error("x") }}}), null)

  const throwing = {}
  Object.defineProperty(throwing, "strideGoogleAdsConsent", {get() { throw new Error("blocked") }})
  assert.equal(consentChoice(throwing), null)
})

test("bootstrap defines dataLayer and a gtag that pushes its arguments object", () => {
  const win = {}
  const gtag = bootstrap(win)
  gtag("js", 1)

  assert.equal(win.gtag, gtag)
  assert.equal(win.dataLayer.length, 1)
  assert.equal(Object.prototype.toString.call(win.dataLayer[0]), "[object Arguments]")

  // An existing gtag and dataLayer are kept.
  assert.equal(bootstrap(win), gtag)
  assert.equal(win.dataLayer.length, 1)
})

test("with no container, install does nothing and defines no gtag", () => {
  const {win, doc, scripts} = fakePage({container: false, choice: "granted"})

  assert.equal(install(win, doc), null)
  assert.equal(win.gtag, undefined)
  assert.equal(win.dataLayer, undefined)
  assert.equal(scripts.length, 0)
})

test("a malformed tag id is ignored", () => {
  const {win, doc, scripts} = fakePage({tagId: "GTM-XYZ\"", choice: "granted"})

  assert.equal(install(win, doc), null)
  assert.equal(win.gtag, undefined)
  assert.equal(scripts.length, 0)
})

test("no script is inserted while consent is unset or denied; the default is all denied", () => {
  for (const choice of [null, "denied"]) {
    const {win, doc, scripts, calls} = fakePage({choice})
    const ads = install(win, doc)

    assert.equal(ads.loaded(), false)
    assert.equal(scripts.length, 0)
    assert.deepEqual(calls(), [
      [
        "consent",
        "default",
        {ad_storage: "denied", ad_user_data: "denied", ad_personalization: "denied", analytics_storage: "denied"}
      ]
    ])
  }
})

test("a stored grant inserts one script with the AW id and the page nonce", () => {
  const {win, doc, scripts, calls} = fakePage({choice: "granted"})
  const ads = install(win, doc)

  assert.equal(ads.loaded(), true)
  assert.equal(scripts.length, 1)
  assert.equal(scripts[0].tagName, "SCRIPT")
  assert.equal(scripts[0].src, `${SCRIPT_ORIGIN}/gtag/js?id=${TAG}`)
  assert.equal(scripts[0].nonce, "n0nce")
  assert.equal(scripts[0].async, true)

  const names = calls().map(([name, arg]) => `${name}:${arg instanceof Date ? "date" : typeof arg === "string" ? arg : ""}`)
  assert.deepEqual(names, ["consent:default", "consent:update", "js:date", "set:", `config:${TAG}`])
  assert.deepEqual(calls()[1][2], {
    ad_storage: "granted",
    ad_user_data: "granted",
    ad_personalization: "denied",
    analytics_storage: "denied"
  })
})

test("accepting after load inserts the script once, however many grants follow", () => {
  const {win, doc, scripts, calls} = fakePage()
  install(win, doc)
  assert.equal(scripts.length, 0)

  win.choose("granted")
  win.choose("granted")

  assert.equal(scripts.length, 1)
  assert.equal(calls().filter(([name]) => name === "config").length, 1)
})

test("declining after the tag loaded updates consent to denied and loads nothing more", () => {
  const {win, doc, scripts, calls} = fakePage({choice: "granted"})
  install(win, doc)

  win.choose("denied")

  assert.equal(scripts.length, 1)
  const last = calls().at(-1)
  assert.deepEqual(last.slice(0, 2), ["consent", "update"])
  assert.equal(last[2].ad_storage, "denied")
  assert.equal(last[2].ad_user_data, "denied")
})

test("declining before any load pushes nothing", () => {
  const {win, doc, calls} = fakePage()
  install(win, doc)
  win.choose("denied")

  assert.equal(calls().length, 1)
})

test("config page_location and page_referrer have no query string or fragment", () => {
  const {win, doc, calls} = fakePage({
    path: "/users/confirmation-pending",
    href: "https://stride.test/users/confirmation-pending?email=a%40b.test#top",
    referrer: "https://stride.test/users/register?token=secret#x",
    choice: "granted"
  })
  install(win, doc)

  const [, , params] = calls().find(([name]) => name === "config")
  assert.deepEqual(params, {
    page_location: "https://stride.test/users/confirmation-pending",
    page_referrer: "https://stride.test/users/register",
    url_passthrough: false,
    allow_ad_personalization_signals: false
  })

  for (const args of calls()) assert.doesNotMatch(JSON.stringify(args), /email|token|[?#]/)
})

test("configParams sends an empty referrer when there is none", () => {
  const {win, doc} = fakePage()
  assert.equal(configParams(win, doc).page_referrer, "")
})

test("a grant that arrives after a live navigation off the landing pages loads nothing", () => {
  const {win, doc, scripts} = fakePage({path: "/resources"})
  install(win, doc)

  // LiveView changes the path without reloading the root layout.
  win.location.pathname = "/resources/getting-started"
  win.choose("granted")
  assert.equal(scripts.length, 0)

  win.location.pathname = "/resources"
  win.choose("granted")
  assert.equal(scripts.length, 1)
})

test("a LiveView page change after the tag loaded does not call config again", () => {
  const {win, doc, scripts, calls} = fakePage({path: "/resources", choice: "granted"})
  install(win, doc)
  const before = calls().length

  win.location.pathname = "/resources/getting-started"
  for (const type of ["phx:page-loading-stop", "popstate"]) {
    assert.equal(win.listenerCount(type), 0, `${type} is listened to`)
  }
  win.choose("granted")

  assert.equal(scripts.length, 1)
  assert.equal(calls().length, before)
})

test("a script insert that throws is caught and leaves the tag unloaded", () => {
  const {win, doc} = fakePage({choice: "granted"})
  doc.head = {appendChild: () => { throw new Error("blocked") }}

  const ads = install(win, doc)
  assert.equal(ads.loaded(), false)
  assert.equal(win.strideGoogleAds.loaded(), false)
})

test("sendConversion sends only with a grant, a loaded tag and a valid send_to", () => {
  const {win, doc, calls} = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(win, doc)

  assert.equal(sendConversion(win, "bad"), false)
  assert.equal(sendConversion(win, SEND_TO), true)
  assert.deepEqual(calls().at(-1), [
    "event",
    "conversion",
    {send_to: SEND_TO, page_location: "https://stride.test/users/confirmation-pending", page_referrer: ""}
  ])

  assert.equal(sendConversion({}, SEND_TO), false)
  assert.equal(sendConversion({strideGoogleAdsConsent: {choice: () => "denied"}}, SEND_TO), false)
})

test("sendConversion is harmless when gtag is missing or throws (ad blocker)", () => {
  const granted = {choice: () => "granted"}
  const loaded = {loaded: () => true}

  assert.equal(sendConversion({strideGoogleAdsConsent: granted, strideGoogleAds: loaded}, SEND_TO), false)
  assert.equal(
    sendConversion(
      {strideGoogleAdsConsent: granted, strideGoogleAds: loaded, gtag: () => { throw new Error("x") }},
      SEND_TO
    ),
    false
  )
  assert.equal(sendConversion({strideGoogleAdsConsent: granted, strideGoogleAds: {loaded: () => false}, gtag() {}}, SEND_TO), false)
})

test("GoogleAdsSignup sends one conversion per load, however often it mounts", () => {
  const {win, doc, calls} = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(win, doc)
  const state = {sent: false}
  const hook = signupHook(win, state)
  const el = hookFor({"data-google-ads-send-to": SEND_TO})

  mount(hook, el)
  mount(hook, el)

  assert.equal(state.sent, true)
  assert.equal(calls().filter(([name, kind]) => name === "event" && kind === "conversion").length, 1)
})

test("GoogleAdsSignup sends nothing when declined, then once if the visitor accepts on the page", () => {
  const {win, doc, calls} = fakePage({path: "/users/confirmation-pending"})
  install(win, doc)
  const state = {sent: false}
  const instance = mount(signupHook(win, state), hookFor({"data-google-ads-send-to": SEND_TO}))
  const conversions = () => calls().filter(([name]) => name === "event").length

  win.choose("denied")
  assert.equal(conversions(), 0)

  win.choose("granted")
  win.choose("granted")
  assert.equal(conversions(), 1)

  instance.destroyed()
  assert.equal(win.listenerCount(EVENT_NAME), 1)
})

test("GoogleAdsSignup sends nothing when gtag is missing (ad blocker) and throws nothing", () => {
  const win = {strideGoogleAdsConsent: {choice: () => "granted"}, addEventListener() {}, removeEventListener() {}}
  const state = {sent: false}
  const instance = mount(signupHook(win, state), hookFor({"data-google-ads-send-to": SEND_TO}))

  assert.equal(state.sent, false)
  assert.doesNotThrow(() => instance.destroyed())
})

test("GoogleAdsSignup ignores a malformed or missing send_to", () => {
  const {win, doc, calls} = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(win, doc)

  for (const attrs of [{}, {"data-google-ads-send-to": "AW-1/x"}, {"data-google-ads-send-to": `${SEND_TO}"`}]) {
    const instance = mount(signupHook(win, {sent: false}), hookFor(attrs))
    assert.doesNotThrow(() => instance.destroyed())
  }

  assert.equal(calls().filter(([name]) => name === "event").length, 0)
  assert.equal(win.listenerCount(EVENT_NAME), 1)
})

test("every hit, the conversion included, carries only stripped URLs", () => {
  const {win, doc, calls} = fakePage({
    path: "/users/confirmation-pending",
    href: "https://stride.test/users/confirmation-pending?email=a%40b.test#top",
    referrer: "https://stride.test/users/register?x=1",
    choice: "granted"
  })
  install(win, doc)
  mount(signupHook(win, {sent: false}), hookFor({"data-google-ads-send-to": SEND_TO}))

  const set = calls().find(([name]) => name === "set")
  assert.deepEqual(set[1], {
    page_location: "https://stride.test/users/confirmation-pending",
    page_referrer: "https://stride.test/users/register"
  })

  const conversion = calls().find(([name]) => name === "event")
  assert.equal(conversion[2].page_location, "https://stride.test/users/confirmation-pending")
  assert.equal(conversion[2].page_referrer, "https://stride.test/users/register")

  for (const args of calls()) assert.doesNotMatch(JSON.stringify(args), /email|%40|[?#]/)
})

test("pageUrls tolerates a missing window or document", () => {
  assert.deepEqual(pageUrls(null, null), {page_location: null, page_referrer: ""})
})

test("a gtag that throws on the withdrawn-consent update does not break the listener", () => {
  const {win, doc} = fakePage({choice: "granted"})
  install(win, doc)
  win.gtag = () => { throw new Error("blocked") }

  // install kept its own reference; replace dataLayer.push to make that throw too.
  win.dataLayer.push = () => { throw new Error("blocked") }
  assert.doesNotThrow(() => win.choose("denied"))
})

test("an ad landing, a page without the tag, then sign-up: the confirmation page load sends one conversion", () => {
  // /pricing: the ad lands and the visitor accepts.
  const landing = fakePage({path: "/pricing", href: "https://stride.test/pricing?gclid=test"})
  install(landing.win, landing.doc)
  landing.win.choose("granted")
  assert.equal(landing.scripts.length, 1)

  // /product renders no container, so nothing loads there.
  const product = fakePage({path: "/product", container: false, choice: "granted"})
  assert.equal(install(product.win, product.doc), null)
  assert.equal(product.scripts.length, 0)

  // The register POST redirects to a full load of confirmation-pending, which
  // reads the stored grant, loads the tag and sends the conversion once.
  // Whether Google keeps the click id from /pricing is the staging check.
  const pending = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(pending.win, pending.doc)
  const state = {sent: false}
  const hook = signupHook(pending.win, state)
  mount(hook, hookFor({"data-google-ads-send-to": SEND_TO}))
  mount(hook, hookFor({"data-google-ads-send-to": SEND_TO}))

  assert.equal(pending.scripts.length, 1)
  assert.equal(pending.calls().filter(([name]) => name === "event").length, 1)
})

test("a Decline after the tag loaded stops the conversion", () => {
  const {win, doc, calls} = fakePage({path: "/users/confirmation-pending", choice: "granted"})
  install(win, doc)
  win.choose("denied")

  assert.equal(sendConversion(win, SEND_TO), false)
  mount(signupHook(win, {sent: false}), hookFor({"data-google-ads-send-to": SEND_TO}))
  assert.equal(calls().filter(([name]) => name === "event").length, 0)
})
