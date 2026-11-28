// Unit tests for blog_video.js, run with `node --test` (no npm dependencies).
// test/kanban_web/js_hooks_test.exs runs this file as part of `mix test`
// whenever node is installed.
import {test} from "node:test"
import assert from "node:assert/strict"

import {EMBED_ORIGIN, DEFAULT_TITLE, validId, embedUrl, buildIframe, play, install} from "./blog_video.js"

const ID = "abc_DEF-123"

// A minimal element: attributes, children, click listeners, replaceWith, and
// an innerHTML setter that fails the test if anything uses it.
function element(tag, attrs = {}) {
  const el = {
    tag,
    attrs: {...attrs},
    children: [],
    parent: null,
    listeners: [],
    focused: false,
    setAttribute(name, value) { this.attrs[name] = String(value) },
    getAttribute(name) { return name in this.attrs ? this.attrs[name] : null },
    addEventListener(type, fn, opts) { this.listeners.push({type, fn, once: !!(opts && opts.once)}) },
    click() {
      const current = this.listeners.filter((l) => l.type === "click")
      this.listeners = this.listeners.filter((l) => !(l.type === "click" && l.once))
      current.forEach((l) => l.fn())
    },
    focus() { this.focused = true },
    append(child) { child.parent = this; this.children.push(child) },
    replaceWith(other) {
      const siblings = this.parent.children
      siblings[siblings.indexOf(this)] = other
      other.parent = this.parent
      this.parent = null
    },
    querySelector(selector) { return find(this, selector)[0] || null },
    querySelectorAll(selector) { return find(this, selector) }
  }
  Object.defineProperty(el, "innerHTML", {
    set() { throw new Error("innerHTML must not be used") }
  })
  return el
}

function find(root, selector) {
  const name = selector.replace(/^\[|\]$/g, "")
  const found = []
  const walk = (node) => node.children.forEach((child) => {
    if (name in child.attrs) found.push(child)
    walk(child)
  })
  walk(root)
  return found
}

function fakePage(ids) {
  const body = element("body")
  ids.forEach((id) => {
    const placeholder = element("div", {"data-blog-youtube": id, "data-blog-youtube-title": "Lecteur vidéo YouTube"})
    placeholder.append(element("button", {"data-blog-youtube-play": ""}))
    body.append(placeholder)
  })
  const doc = {
    created: [],
    createElement(tag) { const el = element(tag); this.created.push(el); return el },
    querySelectorAll(selector) { return find(body, selector) }
  }
  return {doc, placeholders: body.children}
}

const iframes = (placeholder) => placeholder.children.filter((c) => c.tag === "iframe")
const button = (placeholder) => placeholder.querySelector("[data-blog-youtube-play]")

test("validId accepts an 11-character YouTube id and rejects anything else", () => {
  assert.equal(validId(ID), true)
  assert.equal(validId("abcdefghij"), false)
  assert.equal(validId("abcdefghijkl"), false)
  assert.equal(validId("\"><script>x"), false)
  assert.equal(validId("a/b?c=1aaaa"), false)
  assert.equal(validId(null), false)
  assert.equal(validId(12345678901), false)
})

test("embedUrl uses the youtube-nocookie.com embed host", () => {
  assert.equal(EMBED_ORIGIN, "https://www.youtube-nocookie.com")
  assert.equal(embedUrl(ID), `https://www.youtube-nocookie.com/embed/${ID}?autoplay=1`)
  assert.equal(embedUrl("bad id"), null)
})

test("buildIframe sets the src and title with setAttribute", () => {
  const {doc} = fakePage([])
  const iframe = buildIframe(doc, ID, "")
  assert.equal(iframe.getAttribute("src"), embedUrl(ID))
  assert.equal(iframe.getAttribute("title"), DEFAULT_TITLE)
  assert.equal(buildIframe(doc, "nope", "t"), null)
})

test("clicking a placeholder inserts one nocookie iframe and leaves the others alone", () => {
  const {doc, placeholders} = fakePage([ID, "zyx_WVU-987"])
  install(null, doc)

  button(placeholders[0]).click()

  assert.equal(iframes(placeholders[0]).length, 1)
  const iframe = iframes(placeholders[0])[0]
  assert.equal(iframe.getAttribute("src"), `https://www.youtube-nocookie.com/embed/${ID}?autoplay=1`)
  assert.equal(iframe.getAttribute("title"), "Lecteur vidéo YouTube")
  assert.equal(iframe.focused, true)
  assert.equal(button(placeholders[0]), null)
  assert.equal(iframes(placeholders[1]).length, 0)
  assert.notEqual(button(placeholders[1]), null)

  button(placeholders[1]).click()
  assert.equal(iframes(placeholders[1])[0].getAttribute("src"), embedUrl("zyx_WVU-987"))
})

test("nothing is created before a click", () => {
  const {doc} = fakePage([ID])
  install(null, doc)
  assert.equal(doc.created.length, 0)
})

test("an invalid id creates no iframe", () => {
  const {doc, placeholders} = fakePage(["\"><img src=x"])
  install(null, doc)
  const btn = button(placeholders[0])
  btn.click()
  assert.equal(doc.created.length, 0)
  assert.equal(iframes(placeholders[0]).length, 0)
  assert.equal(play(doc, placeholders[0]), null)
})
