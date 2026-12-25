// Unit tests for focus_in_place.js, run with `node --test` (no npm
// dependencies). test/kanban_web/js_hooks_test.exs runs this file as part of
// `mix test` whenever node is installed.
import {test} from "node:test"
import assert from "node:assert/strict"

import {FOCUS_IN_PLACE_EVENT, install} from "./focus_in_place.js"

function fakeWindow() {
  const listeners = {}
  return {
    addEventListener: (type, fn) => { listeners[type] = fn },
    fire: (type, event) => listeners[type](event)
  }
}

test("the element of the event takes the focus without a scroll", () => {
  const calls = []
  const win = fakeWindow()
  install(win)

  win.fire(FOCUS_IN_PLACE_EVENT, {target: {focus: (options) => calls.push(options)}})

  assert.equal(FOCUS_IN_PLACE_EVENT, "stride:focus-in-place")
  assert.deepEqual(calls, [{preventScroll: true}])
})

test("a target that cannot take the focus is left alone", () => {
  const win = fakeWindow()
  install(win)

  assert.doesNotThrow(() => win.fire(FOCUS_IN_PLACE_EVENT, {target: {}}))
  assert.doesNotThrow(() => win.fire(FOCUS_IN_PLACE_EVENT, {target: null}))
})
