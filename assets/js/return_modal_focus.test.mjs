// Unit tests for return_modal_focus.js, run with `node --test` (no npm
// dependencies). test/kanban_web/js_hooks_test.exs runs this file as part of
// `mix test` whenever node is installed.
import {test} from "node:test"
import assert from "node:assert/strict"

import {
  SAVE_FOCUS_EVENT, RETURN_FOCUS_EVENT, saveFocus, returnFocus, install
} from "./return_modal_focus.js"

function page() {
  const doc = {body: {tagName: "BODY"}, open: [], links: [], ids: {}}
  doc.activeElement = doc.body
  doc.querySelectorAll = (selector) => {
    assert.equal(selector, "[data-scroll-lock]")
    return doc.open
  }
  doc.getElementById = (id) => doc.ids[id] || null
  return doc
}

// A control, inside `modal` when one is given.
function control(doc, modal = null, {id = "", href = null} = {}) {
  const el = {isConnected: true, focused: 0, id}
  if (id) doc.ids[id] = el
  if (href) doc.links.push(el)
  el.getAttribute = (name) => (name === "href" ? href : null)
  el.closest = () => (doc.open.includes(modal) ? modal : null)
  el.focus = (options) => {
    el.focused += 1
    el.options = options
    doc.activeElement = el
  }
  el.contains = (node) => node === el || node.area === el
  if (modal) modal.nodes.push(el)
  return el
}

function modal() {
  const el = {nodes: []}
  el.contains = (node) => el.nodes.includes(node)
  return el
}

// Opens `dialog` from `opener`, as show_modal does, with the focus moved in.
function open(doc, dialog, opener) {
  doc.activeElement = opener
  saveFocus(doc, dialog)
  doc.open.push(dialog)
  doc.activeElement = control(doc, dialog)
}

// Closes `dialog`, as hide_modal does: the focus is released before it returns.
function close(doc, dialog) {
  doc.activeElement = doc.body
  doc.open = doc.open.filter((el) => el !== dialog)
  returnFocus(doc, dialog)
}

test("the focus returns to what opened the modal, once and without scrolling", () => {
  const doc = page()
  const [dialog, opener] = [modal(), control(doc)]
  open(doc, dialog, opener)
  close(doc, dialog)
  returnFocus(doc, dialog)

  assert.equal(doc.activeElement, opener)
  assert.equal(opener.focused, 1)
  assert.deepEqual(opener.options, {preventScroll: true})
})

test("nothing had the focus: closing leaves it where it is", () => {
  const doc = page()
  const dialog = modal()
  open(doc, dialog, doc.body)
  close(doc, dialog)
  assert.equal(doc.activeElement, doc.body)

  open(doc, dialog, null)
  close(doc, dialog)
  assert.equal(doc.activeElement, doc.body)
})

test("an opener that is gone leaves the focus where it was put", () => {
  const doc = page()
  const [dialog, opener, elsewhere] = [modal(), control(doc), control(doc)]
  open(doc, dialog, opener)
  opener.isConnected = false
  doc.activeElement = elsewhere
  returnFocus(doc, dialog)

  assert.equal(doc.activeElement, elsewhere)
  assert.equal(opener.focused, 0)
})

test("a modal opened from another one returns the focus into it", () => {
  const doc = page()
  const [first, second, opener] = [modal(), modal(), control(doc)]
  open(doc, first, opener)
  const inFirst = control(doc, first)
  open(doc, second, inFirst)

  close(doc, second)
  assert.equal(doc.activeElement, inFirst)
  close(doc, first)
  assert.equal(doc.activeElement, opener)
})

test("a modal that replaces another one returns the focus to the first opener", () => {
  const doc = page()
  const [first, second, opener] = [modal(), modal(), control(doc)]
  open(doc, first, opener)
  const inFirst = control(doc, first)
  open(doc, second, inFirst)

  // The first closes behind the second, which keeps the focus.
  const inSecond = doc.activeElement
  doc.open = [second]
  returnFocus(doc, first)
  assert.equal(doc.activeElement, inSecond)
  assert.equal(opener.focused, 0)

  inFirst.isConnected = false
  close(doc, second)
  assert.equal(doc.activeElement, opener)
})

test("opening again while the focus is inside keeps the first opener", () => {
  const doc = page()
  const [dialog, opener] = [modal(), control(doc)]
  open(doc, dialog, opener)
  saveFocus(doc, dialog)
  close(doc, dialog)

  assert.equal(doc.activeElement, opener)
})

// The page draws `opener` anew: a copy takes its place, and the focus is lost.
function redraw(doc, opener, attributes) {
  opener.isConnected = false
  doc.links = doc.links.filter((link) => link !== opener)
  doc.activeElement = doc.body
  return control(doc, null, attributes)
}

test("an opener drawn anew as the modal opens is found by its id", () => {
  const doc = page()
  const [dialog, opener] = [modal(), control(doc, null, {id: "edit"})]
  const copy = redraw(doc, opener, {id: "edit"})
  saveFocus(doc, dialog, opener)
  close(doc, dialog)

  assert.equal(doc.activeElement, copy)
})

test("a link without an id is found by its address", () => {
  const doc = page()
  const [dialog, opener] = [modal(), control(doc, null, {href: "/tasks/1/edit"})]
  open(doc, dialog, opener)
  redraw(doc, opener, {href: "/tasks/2/edit"})
  const copy = control(doc, null, {href: "/tasks/1/edit"})
  close(doc, dialog)

  assert.equal(doc.activeElement, copy)
})

test("a command link that is gone is never taken for another one", () => {
  const doc = page()
  const [dialog, opener] = [modal(), control(doc, null, {href: "#"})]
  open(doc, dialog, opener)
  const other = redraw(doc, opener, {href: "#"})
  close(doc, dialog)

  assert.equal(doc.activeElement, doc.body)
  assert.equal(other.focused, 0)
})

test("the focus stays on a button that a click left unfocused, inside what was saved", () => {
  const doc = page()
  const [dialog, area, button] = [modal(), control(doc), control(doc)]
  button.area = area
  open(doc, dialog, area)
  doc.open = []
  button.focus()
  returnFocus(doc, dialog)

  assert.equal(doc.activeElement, button)
  assert.equal(area.focused, 0)
})

test("a control the user has left is not taken for the opener", () => {
  const doc = page()
  const [dialog, left] = [modal(), control(doc)]
  saveFocus(doc, dialog, left)
  close(doc, dialog)

  assert.equal(doc.activeElement, doc.body)
  assert.equal(left.focused, 0)
})

test("install follows the focus, and saves and returns it on the modal's two events", () => {
  const listeners = {}
  const listen = {addEventListener: (type, fn) => { listeners[type] = fn }}
  const doc = {...page(), ...listen}
  const [dialog, opener] = [modal(), control(doc, null, {id: "edit"})]
  install(listen, doc)

  listeners.focusin({target: opener})
  const copy = redraw(doc, opener, {id: "edit"})
  listeners[SAVE_FOCUS_EVENT]({target: dialog})
  listeners[RETURN_FOCUS_EVENT]({target: dialog})

  assert.deepEqual([SAVE_FOCUS_EVENT, RETURN_FOCUS_EVENT],
    ["stride:save-focus", "stride:return-focus"])
  assert.equal(doc.activeElement, copy)
})
