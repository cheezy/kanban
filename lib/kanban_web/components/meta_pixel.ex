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

  Nothing renders the pixel yet. When it is on, `KanbanWeb.Plugs.PutGoogleAds`
  widens the Content Security Policy with `csp_sources/0` (W3021), and the
  shared ad measurement prompt (`KanbanWeb.GoogleAdsConsent`) covers the Meta
  Pixel, in wording that names no vendor, and maps the visitor's choice to its
  consent grant or revoke (W3022);
  the tag itself comes in a later task. The pixel may load only on the
  home page (`/`), `/pricing`, the `/resources` index and the sign-up pages
  `/users/register` and `/users/confirmation-pending` (where the conversion
  fires), the five routes that plug runs on. `/resources/:id`, `/product`,
  `/about`, `/demo`, `/blog`, `/users/log-in`, token, board, account and admin
  pages never load Meta code.
  """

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
end
