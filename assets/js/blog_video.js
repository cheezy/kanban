// Click-to-load YouTube players for blog posts (W2953).
//
// KanbanWeb.Blog.Shortcodes renders `{{< youtube ID >}}` as a local
// placeholder: a <div data-blog-youtube="ID"> holding a play button. Nothing
// is requested from YouTube until the reader presses play; then the button is
// replaced by an iframe from youtube-nocookie.com, the one frame source the
// blog post page's Content Security Policy allows.
//
// The blog pages are controller-rendered, not LiveView, so this binds on page
// load rather than as a phx-hook. The id is validated again here with the same
// pattern the server used, and the iframe is built with createElement and
// setAttribute, never innerHTML, so a crafted id cannot inject markup or a URL.

export const EMBED_ORIGIN = "https://www.youtube-nocookie.com"
export const ID_PATTERN = /^[A-Za-z0-9_-]{11}$/
export const DEFAULT_TITLE = "YouTube video player"

const ALLOW = "accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"

export function validId(id) {
  return typeof id === "string" && ID_PATTERN.test(id)
}

export function embedUrl(id) {
  return validId(id) ? `${EMBED_ORIGIN}/embed/${id}?autoplay=1` : null
}

export function buildIframe(doc, id, title) {
  const src = embedUrl(id)
  if (!src) return null

  const iframe = doc.createElement("iframe")
  iframe.setAttribute("src", src)
  iframe.setAttribute("title", typeof title === "string" && title !== "" ? title : DEFAULT_TITLE)
  iframe.setAttribute("allow", ALLOW)
  iframe.setAttribute("allowfullscreen", "")
  iframe.setAttribute("referrerpolicy", "strict-origin-when-cross-origin")
  return iframe
}

// Replaces the placeholder's play button with the player and moves focus to
// it. Returns the iframe, or null when the id is invalid or already playing.
export function play(doc, placeholder) {
  const button = placeholder.querySelector("[data-blog-youtube-play]")
  if (!button) return null

  const iframe = buildIframe(
    doc,
    placeholder.getAttribute("data-blog-youtube"),
    placeholder.getAttribute("data-blog-youtube-title")
  )
  if (!iframe) return null

  button.replaceWith(iframe)
  if (typeof iframe.focus === "function") iframe.focus()
  return iframe
}

export function install(_win, doc) {
  doc.querySelectorAll("[data-blog-youtube]").forEach((placeholder) => {
    const button = placeholder.querySelector("[data-blog-youtube-play]")
    if (button) button.addEventListener("click", () => play(doc, placeholder), {once: true})
  })
}
