defmodule KanbanWeb.Plugs.PutGoogleAds do
  @moduledoc """
  Opts a landing page in to the Google Ads tag (W2945).

  When `KanbanWeb.GoogleAds.enabled?/1` is true for the visitor's scope, it
  assigns `google_ads: true` and widens the Content Security Policy with
  `KanbanWeb.GoogleAds.csp_sources/0` through
  `KanbanWeb.Plugs.CspNonce.put_policy/2`. Otherwise it leaves the conn alone.

  The router pipes only `/`, `/pricing`, `/resources` (the index, not
  `/resources/:id`), `/users/register` and `/users/confirmation-pending`
  through the `:put_google_ads` pipeline, so every other page keeps the
  default policy. It must run after `:browser_headers`, which assigns the
  nonce, and `:browser`, which assigns `current_scope`.

  LiveView sends the policy only with the first HTTP response. Live navigation
  keeps that page's header: from `/resources` to `/resources/:id` the widened
  policy stays, and from `/users/log-in` to `/users/register` the default one
  does. The tag must therefore not send hits after a live navigation away from
  a landing page, and cannot rely on loading after one.
  """

  @behaviour Plug

  import Plug.Conn

  alias KanbanWeb.GoogleAds
  alias KanbanWeb.Plugs.CspNonce

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    if GoogleAds.enabled?(conn.assigns[:current_scope]) do
      conn
      |> assign(:google_ads, true)
      |> CspNonce.put_policy(GoogleAds.csp_sources())
    else
      conn
    end
  end
end
