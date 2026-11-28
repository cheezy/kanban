defmodule KanbanWeb.Plugs.PutGoogleAdsPrompt do
  @moduledoc """
  Renders the hidden Google Ads consent prompt (W2946) on a page that is not
  a landing page but shares a live_session with one.

  The prompt lives in the root layout, which only the first full page load
  renders. A visitor who first loads `/resources/:id` or `/users/log-in` and
  then live-navigates to `/resources` or `/users/register` would otherwise
  reach a landing page with no prompt at all. When
  `KanbanWeb.GoogleAds.enabled?/1` is true, this plug assigns
  `google_ads_prompt: true`, so the layout renders the prompt hidden, and
  `assets/js/google_ads_consent.js` shows it only while the path is a landing
  page.

  Unlike `KanbanWeb.Plugs.PutGoogleAds`, it never widens the Content Security
  Policy and never assigns `:google_ads`, so these pages still cannot load
  Google code. The router pipes only the non-landing routes of the
  `:current_user` and `:public_app_shell` live_sessions through the
  `:put_google_ads_prompt` pipeline.
  """

  @behaviour Plug

  import Plug.Conn

  alias KanbanWeb.GoogleAds

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    if GoogleAds.enabled?(conn.assigns[:current_scope]) do
      assign(conn, :google_ads_prompt, true)
    else
      conn
    end
  end
end
