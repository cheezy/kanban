defmodule KanbanWeb.Plugs.PutGoogleAds do
  @moduledoc """
  Opts a landing page in to the ad vendors' tags: Google Ads (W2945) and the
  Meta Pixel (W3021). The name predates the Meta Pixel and is kept so the
  router's `:put_google_ads` pipeline and its tests stay as they are.

  For each vendor that is on for the visitor's scope
  (`KanbanWeb.GoogleAds.enabled?/1`, `KanbanWeb.MetaPixel.enabled?/1`), it
  assigns `google_ads: true` or `meta_pixel: true`, and it widens the Content
  Security Policy with the merged `csp_sources/0` of every enabled vendor in
  one `KanbanWeb.Plugs.CspNonce.put_policy/2` call. `put_policy/2` replaces
  the header, so a second call, or a second plug calling it, would drop the
  first vendor's origins. With Google Ads alone the header is exactly what it
  was before the Meta Pixel; with neither vendor on the policy is left alone.

  On every page it runs on it also assigns `meta_pixel_page: true`, whatever
  the vendors say (W3048). The layouts read it to render
  `KanbanWeb.MetaPixel.domain_verification/1`, the meta tag Meta's domain
  check reads, which must be there for a signed-out visitor while the pixel
  is off. It never touches the Content Security Policy.

  The router pipes only `/`, `/pricing`, `/resources` (the index, not
  `/resources/:id`), `/users/register` and `/users/confirmation-pending`
  through the `:put_google_ads` pipeline, so every other page keeps the
  default policy. It must run after `:browser_headers`, which assigns the
  nonce, and `:browser`, which assigns `current_scope`.

  LiveView sends the policy only with the first HTTP response. Live navigation
  keeps that page's header: from `/resources` to `/resources/:id` the widened
  policy stays, and from `/users/log-in` to `/users/register` the default one
  does. A tag must therefore not send hits after a live navigation away from
  a landing page, and cannot rely on loading after one.
  """

  @behaviour Plug

  import Plug.Conn

  alias KanbanWeb.GoogleAds
  alias KanbanWeb.MetaPixel
  alias KanbanWeb.Plugs.CspNonce

  # Google first, so a Google-only header lists its origins exactly as before.
  @vendors [google_ads: GoogleAds, meta_pixel: MetaPixel]

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    conn = assign(conn, :meta_pixel_page, true)

    case enabled_vendors(conn.assigns[:current_scope]) do
      [] -> conn
      vendors -> widen(conn, vendors)
    end
  end

  defp enabled_vendors(scope),
    do: Enum.filter(@vendors, fn {_assign, vendor} -> vendor.enabled?(scope) end)

  defp widen(conn, vendors) do
    sources = vendors |> Enum.map(fn {_assign, vendor} -> vendor.csp_sources() end)

    vendors
    |> Enum.reduce(conn, fn {assign, _vendor}, conn -> assign(conn, assign, true) end)
    |> CspNonce.put_policy(CspNonce.merge_sources(sources))
  end
end
