defmodule KanbanWeb.GoogleAds do
  @moduledoc """
  Google Ads conversion tracking (W2944): the configuration and the gate the
  Google Ads tag reads. Nothing renders the tag yet.

  Google Ads is configured by `config :kanban, :google_ads` with `tag_id` and
  `signup_conversion_label`, which `config/runtime.exs` sets from
  `GOOGLE_ADS_TAG_ID` and `GOOGLE_ADS_SIGNUP_CONVERSION_LABEL` only when both
  are set. It is on for a visitor only when it is configured and the
  `:google_ads_conversion` feature flag is on for their scope, so the feature
  ships dark. The tag id is a Google Ads tag id (`AW-` and digits) loaded by
  gtag.js, never a Google Tag Manager container id (`GTM-`).

  `csp_sources/0` lists the exact origins the tag needs (W2945), which
  `KanbanWeb.Plugs.PutGoogleAds` adds to the Content Security Policy on the
  four landing pages only: `/`, `/pricing`, `/resources` and the sign-up pages
  `/users/register` and `/users/confirmation-pending`.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags

  # Both values are spliced into HTML and a gtag call, so these admit no
  # quote, angle bracket, whitespace or script text.
  @tag_id ~r/\AAW-[0-9]{6,12}\z/
  @label ~r/\A[A-Za-z0-9_-]{1,64}\z/

  @typedoc "The validated Google Ads settings."
  @type config :: %{tag_id: String.t(), signup_conversion_label: String.t()}

  @doc """
  The Google Ads settings, or `nil` when Google Ads is not configured.

  It re-checks what `config/runtime.exs` already checked, so a partial or
  malformed application environment turns Google Ads off rather than
  rendering a broken or unsafe tag.
  """
  @spec config() :: config() | nil
  def config, do: :kanban |> Application.get_env(:google_ads) |> validated()

  defp validated(settings) when is_list(settings) do
    settings
    |> Enum.filter(&match?({key, _value} when key in [:tag_id, :signup_conversion_label], &1))
    |> Map.new()
    |> checked()
  end

  defp validated(_settings), do: nil

  defp checked(%{tag_id: tag_id, signup_conversion_label: label} = google_ads)
       when is_binary(tag_id) and is_binary(label) do
    if Regex.match?(@tag_id, tag_id) and Regex.match?(@label, label),
      do: google_ads,
      else: nil
  end

  defp checked(_google_ads), do: nil

  @doc """
  Whether Google Ads is on for `scope`: it is configured and the
  `:google_ads_conversion` flag is on for the scope. A `nil` scope (a
  signed-out visitor) sees only the flag's everyone gate.
  """
  @spec enabled?(Scope.t() | nil) :: boolean()
  def enabled?(scope),
    do: config() != nil and FeatureFlags.enabled?(scope, :google_ads_conversion)

  # The origins gtag.js loads from and sends hits to (W2945). Exact https
  # origins, never a wildcard. Regional Google domains (google.ca and the like)
  # are left out: a pixel the CSP blocks on one shows up as a console
  # violation in the staging check and is added here by name. frame-src is
  # left out too: gtag sends conversion hits as fetch, beacon or image
  # requests, and only the td.doubleclick.net iframe would need it.
  @script_origins ["https://www.googletagmanager.com"]
  @hit_origins [
    "https://www.google.com",
    "https://googleads.g.doubleclick.net",
    "https://www.googleadservices.com",
    "https://www.googletagmanager.com"
  ]

  @doc """
  The Content Security Policy sources the Google tag needs, as options for
  `KanbanWeb.Plugs.CspNonce.put_policy/2`.
  """
  @spec csp_sources() :: keyword([String.t()])
  def csp_sources,
    do: [script_src: @script_origins, connect_src: @hit_origins, img_src: @hit_origins]
end
