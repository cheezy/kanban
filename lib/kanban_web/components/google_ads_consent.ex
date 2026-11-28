defmodule KanbanWeb.GoogleAdsConsent do
  @moduledoc """
  The Google Ads consent prompt (W2946) and the choices control on `/privacy`.

  > #### Changing the wording {: .warning}
  >
  > When any visitor-facing string here changes, change `@consent_version`
  > too: a stored choice for an older version reads as no choice, so every
  > visitor is asked again under the new wording.

  Layouts render `consent_prompt/1` when `render_prompt?/1` is true: on the
  Google Ads landing pages (`KanbanWeb.Plugs.PutGoogleAds`) and on the other
  pages of their live_sessions (`KanbanWeb.Plugs.PutGoogleAdsPrompt`), only
  while the `:google_ads_conversion` flag is on and Google Ads is configured.
  It renders hidden, and `assets/js/google_ads_consent.js` shows it when the
  visitor has no valid stored choice, so a visitor who already chose never
  sees it flash. It is a non-modal region, not a dialog: it never traps focus
  or blocks the page, and Accept and Decline carry the same weight.

  `choices_control/1` lets a visitor change or withdraw the choice from the
  privacy policy. Neither component loads a Google script: the stored choice
  maps to Consent Mode v2 signals in the JS module, and everything defaults to
  denied. `docs/analytics.md` ("Google Ads consent") has the storage shape,
  the signal mapping and the version rule.

  Render `consent_prompt/1` inside the `.stride-marketing` CSS scope so its
  design tokens resolve.
  """
  use KanbanWeb, :html

  # Bump on every change to the consent wording, so visitors are asked again.
  @consent_version "2026-11-28"

  @doc """
  The version of the consent wording a stored choice must match.
  """
  @spec consent_version() :: String.t()
  def consent_version, do: @consent_version

  @doc """
  The consent prompt and its "Ad measurement choices" pill, or nothing when
  `google_ads` is false.
  """
  attr :google_ads, :boolean, default: false

  def consent_prompt(%{google_ads: true} = assigns) do
    assigns = assign(assigns, :version, @consent_version)

    ~H"""
    <section
      id="google-ads-consent"
      class="stride-consent"
      role="region"
      aria-labelledby="google-ads-consent-heading"
      data-google-ads-consent
      data-consent-version={@version}
      data-saved-granted={saved_message("granted")}
      data-saved-denied={saved_message("denied")}
      hidden
    >
      <div class="stride-consent-head">
        <h2
          id="google-ads-consent-heading"
          class="stride-consent-heading"
          tabindex="-1"
          data-google-ads-consent-heading
        >
          {gettext("Ad measurement")}
        </h2>
        <.button
          type="button"
          class="stride-consent-close"
          aria-label={gettext("Close ad measurement choices")}
          data-google-ads-consent-close
          hidden
        >
          <.icon name="hero-x-mark" class="size-4" />
        </.button>
      </div>
      <p id="google-ads-consent-copy" class="stride-consent-copy">
        {gettext(
          "May we use a Google Ads cookie to measure whether our ads lead to sign-ups? It is set only if you accept, it is never used for personalized ads or remarketing, and you can change your choice at any time."
        )}
        <.link href={~p"/privacy#privacy-ad-measurement"} class="stride-consent-link">
          {gettext("How we use it")}
        </.link>
      </p>
      <.choice_buttons described_by="google-ads-consent-copy" />
    </section>
    <.button
      type="button"
      class="stride-consent-pill"
      aria-controls="google-ads-consent"
      data-google-ads-consent-pill
      hidden
    >
      {gettext("Ad measurement choices")}
    </.button>
    <%!-- Outside the section: a live region inside hidden content is never
         announced, and a choice hides the section. --%>
    <p
      id="google-ads-consent-status"
      class="sr-only"
      role="status"
      aria-live="polite"
      data-google-ads-consent-status
    >
    </p>
    """
  end

  def consent_prompt(assigns), do: ~H""

  @doc """
  Whether a layout renders `consent_prompt/1`: on a landing page
  (`:google_ads`, from `KanbanWeb.Plugs.PutGoogleAds`) or on a page that
  shares its live_session (`:google_ads_prompt`, from
  `KanbanWeb.Plugs.PutGoogleAdsPrompt`). On the latter the prompt stays
  hidden until a live navigation reaches a landing page.
  """
  @spec render_prompt?(map()) :: boolean()
  def render_prompt?(assigns) when is_map(assigns),
    do: assigns[:google_ads] == true or assigns[:google_ads_prompt] == true

  @doc """
  The control on `/privacy` that shows the stored choice and changes it.
  """
  def choices_control(assigns) do
    assigns = assign(assigns, :version, @consent_version)

    ~H"""
    <div
      id="google-ads-consent-control"
      class="stride-consent-control"
      data-google-ads-consent-control
      data-consent-version={@version}
      data-saved-granted={saved_message("granted")}
      data-saved-denied={saved_message("denied")}
      hidden
    >
      <%!-- Hidden until assets/js/google_ads_consent.js reads the stored
           choice: without the script the label and buttons would be wrong
           and inert. --%>
      <p class="stride-consent-current">
        {gettext("Your choice on this browser:")}
        <strong
          data-google-ads-consent-current
          data-label-granted={gettext("Allowed")}
          data-label-denied={gettext("Declined")}
          data-label-none={gettext("No choice yet")}
        >
          {gettext("No choice yet")}
        </strong>
      </p>
      <.choice_buttons />
      <p class="sr-only" role="status" aria-live="polite" data-google-ads-consent-status></p>
    </div>
    """
  end

  attr :described_by, :string, default: nil

  # Accept and Decline share one class so neither is more prominent.
  defp choice_buttons(assigns) do
    ~H"""
    <div class="stride-consent-actions">
      <.button
        type="button"
        class="btn btn-primary btn-soft stride-consent-btn"
        aria-describedby={@described_by}
        data-google-ads-consent-choice="granted"
      >
        {gettext("Accept")}
      </.button>
      <.button
        type="button"
        class="btn btn-primary btn-soft stride-consent-btn"
        aria-describedby={@described_by}
        data-google-ads-consent-choice="denied"
      >
        {gettext("Decline")}
      </.button>
    </div>
    """
  end

  defp saved_message("granted"), do: gettext("Saved: Google Ads measurement is allowed.")
  defp saved_message("denied"), do: gettext("Saved: Google Ads measurement is declined.")
end
