// Returns the keyboard focus to what had it when a modal opened, so that a
// keyboard or screen reader user keeps their place however the modal closes.
//
// CoreComponents.show_modal/2 dispatches `stride:save-focus` on the modal before
// it moves the focus in, and CoreComponents.hide_modal/2 dispatches
// `stride:return-focus` on it last, after JS.pop_focus(). That one only knows an
// opener that pushed the focus itself; this covers every other opener too.
//
// A page may draw the opener anew as the modal opens or closes, as the board does
// with its columns. Its element is then gone, and it is found again by its id, or
// a link by its address.
//
// A modal opened from another one that closes in its favour keeps that one's
// opener as well, for when its own is gone. An opener that is gone, or that lies
// behind another open modal, is left alone.
export const SAVE_FOCUS_EVENT = "stride:save-focus"
export const RETURN_FOCUS_EVENT = "stride:return-focus"

const OPEN_MODAL = "[data-scroll-lock]"
const openers = new WeakMap()

// `last` is what was focused last. It counts only when it lost the focus by being
// removed, never when the user left it.
export function saveFocus(doc, modal, last = null) {
  if (!modal) return
  const active = doc.activeElement
  const focused = active && active !== doc.body
  const opener = focused ? active : last && !last.isConnected ? last : null
  if (!opener || modal.contains(opener)) return

  openers.set(modal, [opener, ...(openers.get(opener.closest(OPEN_MODAL)) || [])])
}

export function returnFocus(doc, modal) {
  const saved = openers.get(modal) || []
  openers.delete(modal)
  const opener = saved.map((el) => find(doc, el)).find(Boolean)
  // JS.pop_focus() has just put the focus on the opener itself. Safari leaves the
  // focus of a click on the area around the button, and that is what was saved.
  if (!opener || opener.contains(doc.activeElement)) return

  const covered = Array.from(doc.querySelectorAll(OPEN_MODAL))
    .some((other) => other !== modal && !other.contains(opener))
  if (!covered) opener.focus({preventScroll: true})
}

function find(doc, el) {
  if (el.isConnected) return el
  if (el.id) return doc.getElementById(el.id)
  // A link that only runs a command has "#", which many others share.
  const href = el.getAttribute("href")
  return href && href !== "#" && Array.from(doc.links).find((link) => link.getAttribute("href") === href)
}

export function install(win, doc) {
  let last = null
  doc.addEventListener("focusin", (event) => { last = event.target })
  win.addEventListener(SAVE_FOCUS_EVENT, (event) => saveFocus(doc, event.target, last))
  win.addEventListener(RETURN_FOCUS_EVENT, (event) => returnFocus(doc, event.target))
}
