// Moves the keyboard focus without scrolling the page to it. An element that
// takes the focus is scrolled into view, which pushes a tall one's page along.
//
// KanbanWeb.WallOpener.focus_in_place/2 dispatches `stride:focus-in-place` on
// the element. One that cannot take the focus, such as a hidden one, leaves it
// where it is.
export const FOCUS_IN_PLACE_EVENT = "stride:focus-in-place"

export function install(win) {
  win.addEventListener(FOCUS_IN_PLACE_EVENT, (event) => {
    const el = event.target
    if (el && typeof el.focus === "function") el.focus({preventScroll: true})
  })
}
