defmodule KanbanWeb.MetaPixel do
  @moduledoc """
  Meta Pixel conversion tracking (W3020): the configuration and the gate.

  The Meta Pixel is configured by `config :kanban, :meta_pixel` with
  `pixel_id`, which `config/runtime.exs` sets from `META_PIXEL_ID` only when it
  is 10 to 20 digits. It is on for a visitor only when it is configured and the
  `:meta_pixel_conversion` feature flag is on for their scope, so the feature
  ships dark, and it is switched on and rolled back on its own, apart from
  Google Ads (`:google_ads_conversion`, `KanbanWeb.GoogleAds`).

  The sign-up conversion is Meta's standard `CompleteRegistration` event, so
  there is no conversion label to configure. The Conversions API (server-side
  events) is out of scope, and no Meta access token is read.

  When it is on, `KanbanWeb.Plugs.PutGoogleAds` widens the Content Security
  Policy with `csp_sources/0` (W3021), and the shared ad measurement prompt
  (`KanbanWeb.GoogleAdsConsent`) covers the Meta Pixel, in wording that names
  no vendor, and maps the visitor's choice to its consent grant or revoke
  (W3022).

  `tag_container/1` renders, on the landing pages below only, the hidden element
  `assets/js/meta_pixel.js` reads (W3023): it queues a consent revoke on every
  page load and loads `fbevents.js` only once the visitor accepted.
  `signup_conversion/1` renders the hidden element whose `MetaPixelSignup`
  hook sends `CompleteRegistration`. Neither renders a script: the pixel id
  reaches the browser only as a validated data attribute, and no email, user
  id or board data is ever passed to the pixel. `docs/analytics.md` ("The Meta
  Pixel tag") has the flow.

  `domain_verification/1` renders the `facebook-domain-verification` meta tag
  that proves to Meta we own the domain (W3048). It is on the same five
  routes, for every visitor, whatever the flag, consent or `META_PIXEL_ID`
  say, because Meta's checker fetches the home page signed out. It is a meta
  element with a public code: it loads no Meta code and sends nothing to Meta.

  The pixel may load only on the home page (`/`), `/pricing`, the
  `/resources` index and the sign-up pages `/users/register` and
  `/users/confirmation-pending` (where the conversion fires), the five routes
  that plug runs on, and the browser loads it there only when the page
  address carries no query but Meta's click id and campaign tags, and a
  referrer from this site is one of those five pages. `/resources/:id`,
  `/product`, `/about`, `/demo`, `/blog`, `/users/log-in`, token, board,
  account and admin pages never load Meta code.
  """
  use Phoenix.Component

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags

  # The id is spliced into a data attribute and a script URL, so this admits
  # digits only: no quote, angle bracket, whitespace or script text.
  @pixel_id ~r/\A[0-9]{10,20}\z/

  @typedoc "The validated Meta Pixel settings."
  @type config :: %{pixel_id: String.t()}

  @doc """
  The Meta Pixel settings, or `nil` when the Meta Pixel is not configured.

  It re-checks what `config/runtime.exs` already checked, so a missing or
  malformed application environment turns the Meta Pixel off rather than
  rendering a broken or unsafe tag.
  """
  @spec config() :: config() | nil
  def config, do: :kanban |> Application.get_env(:meta_pixel) |> validated()

  defp validated(settings) when is_list(settings) do
    case List.keyfind(settings, :pixel_id, 0) do
      {:pixel_id, pixel_id} when is_binary(pixel_id) -> checked(pixel_id)
      _missing -> nil
    end
  end

  defp validated(_settings), do: nil

  defp checked(pixel_id) do
    if Regex.match?(@pixel_id, pixel_id), do: %{pixel_id: pixel_id}, else: nil
  end

  @doc """
  Whether the Meta Pixel is on for `scope`: it is configured and the
  `:meta_pixel_conversion` flag is on for the scope. A `nil` scope (a
  signed-out visitor) sees only the flag's everyone gate.
  """
  @spec enabled?(Scope.t() | nil) :: boolean()
  def enabled?(scope),
    do: config() != nil and FeatureFlags.enabled?(scope, :meta_pixel_conversion)

  # The origins fbevents.js loads from and sends hits to (W3021). Exact https
  # origins, never a wildcard. frame-src is left out: the pixel sends its hits
  # as fetch, beacon or image requests, and the noscript and iframe variants
  # are never used.
  @script_origins ["https://connect.facebook.net"]
  @hit_origins ["https://www.facebook.com"]

  @doc """
  The Content Security Policy sources the Meta Pixel needs, as options for
  `KanbanWeb.Plugs.CspNonce.put_policy/2`.
  """
  @spec csp_sources() :: keyword([String.t()])
  def csp_sources,
    do: [script_src: @script_origins, connect_src: @hit_origins, img_src: @hit_origins]

  @doc """
  The hidden `#meta-pixel-tag` element `assets/js/meta_pixel.js` loads the
  pixel from: the pixel id and the request's CSP nonce, which the script
  element it inserts carries. Layouts pass `enabled` only on the landing
  pages, where `KanbanWeb.Plugs.PutGoogleAds` set `:meta_pixel` and widened
  the Content Security Policy. Renders nothing when the Meta Pixel is not
  configured.
  """
  attr :enabled, :boolean, default: false, doc: "whether the page is a Meta Pixel landing page"
  attr :nonce, :string, default: nil, doc: "the request CSP nonce"

  def tag_container(assigns) do
    assigns = assign(assigns, :config, if(assigns.enabled, do: config()))

    ~H"""
    <div
      :if={@config}
      id="meta-pixel-tag"
      data-meta-pixel-id={@config.pixel_id}
      nonce={@nonce}
      hidden
    >
    </div>
    """
  end

  # Meta issues this code for the domain; it is public, not a secret.
  @domain_verification_code "m63wqu7w7nkpwvcvwx4vl4etzvg6o9"

  @doc """
  The `facebook-domain-verification` meta tag Meta's domain check reads, for
  the head of a page. Layouts pass `page` on the five landing routes, where
  `KanbanWeb.Plugs.PutGoogleAds` assigned `:meta_pixel_page`; it renders
  nothing otherwise. It does not depend on the feature flag, consent or the
  pixel id.
  """
  attr :page, :boolean, default: false, doc: "whether the page is a Meta Pixel landing page"

  def domain_verification(assigns) do
    assigns = assign(assigns, :code, @domain_verification_code)

    ~H"""
    <meta :if={@page} name="facebook-domain-verification" content={@code} />
    """
  end

  @doc """
  The hidden element whose `MetaPixelSignup` hook sends the
  `CompleteRegistration` event. `KanbanWeb.UserLive.ConfirmationPending`
  renders it only on the request right after a successful registration; it
  renders nothing unless the Meta Pixel is on for `scope`. It carries no data
  at all, so nothing about the person can reach Meta from it.
  """
  attr :scope, :any, default: nil, doc: "the current scope"

  def signup_conversion(assigns) do
    assigns = assign(assigns, :enabled, enabled?(assigns.scope))

    ~H"""
    <div :if={@enabled} id="meta-pixel-signup-conversion" phx-hook="MetaPixelSignup" hidden></div>
    """
  end
end
