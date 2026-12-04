defmodule KanbanWeb.Plugs.PutGoogleAdsPrompt do
  @moduledoc """
  Marks a page that is not a landing page, but shares a live_session with one,
  for the ad vendors' hidden consent prompts: Google Ads (W2946) and the Meta
  Pixel (W3021).

  The prompt lives in the root layout, which only the first full page load
  renders. A visitor who first loads `/resources/:id` or `/users/log-in` and
  then live-navigates to `/resources` or `/users/register` would otherwise
  reach a landing page with no prompt at all. When
  `KanbanWeb.GoogleAds.enabled?/1` is true, this plug assigns
  `google_ads_prompt: true`, so the layout renders the prompt hidden, and
  `assets/js/google_ads_consent.js` shows it only while the path is a landing
  page. When `KanbanWeb.MetaPixel.enabled?/1` is true it assigns
  `meta_pixel_prompt: true`. Each assign follows its own vendor: the layouts
  render one shared prompt when either is set, versioned for the vendors that
  are (`KanbanWeb.GoogleAdsConsent.prompt_vendor?/2`, W3022).

  Unlike `KanbanWeb.Plugs.PutGoogleAds`, it never widens the Content Security
  Policy and never assigns `:google_ads` or `:meta_pixel`, so these pages
  still cannot load either vendor's code. The router pipes only the
  non-landing routes of the `:current_user` and `:public_app_shell`
  live_sessions through the `:put_google_ads_prompt` pipeline.
  """

  @behaviour Plug

  import Plug.Conn

  alias KanbanWeb.GoogleAds
  alias KanbanWeb.MetaPixel

  @vendors [google_ads_prompt: GoogleAds, meta_pixel_prompt: MetaPixel]

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    scope = conn.assigns[:current_scope]

    Enum.reduce(@vendors, conn, fn {assign, vendor}, conn ->
      if vendor.enabled?(scope), do: assign(conn, assign, true), else: conn
    end)
  end
end
