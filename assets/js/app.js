// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/kanban"
import AutoDismissFlash from "./hooks/auto-dismiss-flash"
import SortableHook from "./hooks/sortable"
import ColumnSortableHook from "./hooks/column_sortable"
import CommentAnchor from "./hooks/comment_anchor"
import DelayedModalClickAway from "./hooks/delayed_modal_click_away"
import Dropdown from "./hooks/dropdown"
import KeyboardShortcuts from "./hooks/keyboard_shortcuts"
import MentionAutocomplete from "./hooks/mention_autocomplete"
import PasswordToggle from "./hooks/password_toggle"
import Sidebar from "./hooks/sidebar"
import SnapIndicator from "./hooks/snap_indicator"
import ThemeToggle from "./hooks/theme_toggle"
import topbar from "../vendor/topbar"
import {install as installFocusAfterMove} from "./focus_after_move"
import {install as installFocusInPlace} from "./focus_in_place"
import {install as installCopyToClipboard} from "./copy_to_clipboard"
import {install as installReleaseModalFocus} from "./release_modal_focus"
import {install as installReturnModalFocus} from "./return_modal_focus"
import {install as installAnalytics, signupHook as analyticsSignupHook} from "./analytics"
import {install as installGoogleAdsConsent} from "./google_ads_consent"
import {install as installGoogleAds, signupHook as googleAdsSignupHook} from "./google_ads"
import {install as installMetaPixel, signupHook as metaPixelSignupHook} from "./meta_pixel"
import {install as installBlogVideo} from "./blog_video"

const MyHooks = {
  // Sends the Umami signup event once after a registration (W2897).
  AnalyticsSignup: analyticsSignupHook(window),
  // Sends the Google Ads sign-up conversion once, only after consent (W2947).
  GoogleAdsSignup: googleAdsSignupHook(window),
  // Sends the Meta Pixel CompleteRegistration once, only after consent (W3023).
  MetaPixelSignup: metaPixelSignupHook(window),
  AutoDismissFlash,
  Sortable: SortableHook,
  ColumnSortable: ColumnSortableHook,
  CommentAnchor,
  DelayedModalClickAway,
  Dropdown,
  KeyboardShortcuts,
  MentionAutocomplete,
  PasswordToggle,
  Sidebar,
  SnapIndicator,
  ThemeToggle,
}

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")

// The viewer's IANA zone, sent two ways: the stride_tz cookie lets the next
// static render (KanbanWeb.Plugs.Timezone) already use it, and the connect
// param wins once the LiveView connects. Rewriting the cookie on every load
// follows a browser whose zone changed. It holds only the zone name.
const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone
if (timezone) {
  const secure = window.location.protocol === "https:" ? "; Secure" : ""
  document.cookie = `stride_tz=${encodeURIComponent(timezone)}; path=/; max-age=31536000; SameSite=Lax${secure}`
}

const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {
    _csrf_token: csrfToken,
    timezone: timezone,
  },
  hooks: {...colocatedHooks, ...MyHooks},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// A comment thread scrolls on its own, so a comment just posted can land below
// its visible rows. The server names the new comment's row once it is rendered.
window.addEventListener("phx:comment-thread:scroll-to", event => {
  const row = document.getElementById(event.detail.id)
  if (row) row.scrollIntoView({block: "nearest", behavior: "smooth"})
})

// Copies an element's text to the clipboard and shows whether it worked:
// JS.dispatch("stride:copy", to: "#id", detail: %{copied: "id", failed: "id"}).
// The status is shown with LiveView's JS commands so it survives a re-render.
installCopyToClipboard(window, document, (el, visible) =>
  visible ? liveSocket.js().show(el) : liveSocket.js().hide(el)
)

// Umami analytics (W2897): the install-command copy event and the tracker's
// data-before-send hook. Each does nothing when the tracker did not load.
installAnalytics(window, document)

// Google Ads consent (W2946): the prompt on the landing pages and the choices
// control on /privacy. Does nothing on a page that renders neither.
installGoogleAdsConsent(window, document)

// The Google Ads tag (W2947): loads gtag.js on the landing pages only after
// the visitor accepted. After the consent module, whose choice it reads.
// Does nothing on a page without the tag container.
installGoogleAds(window, document)

// The Meta Pixel (W3023): loads fbevents.js on the landing pages only after
// the visitor accepted, with consent revoked first. After the consent module,
// whose choice it reads. Does nothing on a page without the tag container.
installMetaPixel(window, document)

// Click-to-load YouTube players on blog posts (W2953): nothing loads from
// YouTube until the reader presses play. Does nothing on other pages.
installBlogVideo(window, document)

// Return keyboard focus after a card's Move to Ready arrow leaves with its card.
installFocusAfterMove(window, document)

// Move the focus without scrolling the page, as when the wall opens a panel.
installFocusInPlace(window)

// Blur a closing modal's field before it is removed, so Safari does not scroll
// the page to the caret it leaves behind. hide_modal/2 dispatches
// "stride:release-focus" on the modal as its first command.
installReleaseModalFocus(window, document)

// Puts the keyboard focus back on what opened a modal, however it closes.
installReturnModalFocus(window, document)

// Close any open <details class="js-mobile-menu"> when the user presses Escape,
// and return focus to its summary. Used by the marketing nav disclosure.
window.addEventListener("keydown", (e) => {
  if (e.key !== "Escape") return
  document.querySelectorAll("details.js-mobile-menu[open]").forEach((el) => {
    el.removeAttribute("open")
    const summary = el.querySelector("summary")
    if (summary) summary.focus()
  })
})

// Close an open <details class="js-mobile-menu"> when the user clicks outside
// it, as a dropdown would. Used by the marketing nav's menu and Admin disclosures.
document.addEventListener("click", (e) => {
  document.querySelectorAll("details.js-mobile-menu[open]").forEach((el) => {
    if (!el.contains(e.target)) el.removeAttribute("open")
  })
})

// Mirror the <details open> state onto the summary's aria-expanded so screen
// readers announce the correct toggle state. The `toggle` event does not bubble,
// so we listen in the capture phase at the document root.
document.addEventListener("toggle", (e) => {
  const el = e.target
  if (!(el instanceof HTMLDetailsElement)) return
  if (!el.classList.contains("js-mobile-menu")) return
  const summary = el.querySelector("summary")
  if (summary) summary.setAttribute("aria-expanded", el.open ? "true" : "false")
}, true)

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

