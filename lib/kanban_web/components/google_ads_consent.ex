defmodule KanbanWeb.GoogleAdsConsent do
  @moduledoc """
  The ad measurement consent prompt (W2946, made vendor-aware by W3022) and
  the choices control on `/privacy`.

  One prompt and one stored choice cover every enabled ad measurement vendor:
  Google Ads, the Meta Pixel, or both. The prompt and its saved messages use
  the owner-approved generic wording whichever vendors are enabled, and name
  none of them: `/privacy`, which the prompt's "How we use it" link opens, is
  where the vendors and what each measures are named. The version a stored
  choice must match carries the vendor set (`consent_version/1`), so turning
  a vendor on or off asks every visitor again.

  > #### Changing the wording {: .warning}
  >
  > When any visitor-facing string here changes, change `@consent_version`
  > too: a stored choice for an older version reads as no choice, so every
  > visitor is asked again under the new wording.

  Layouts render `consent_prompt/1` when `render_prompt?/1` is true: on the
  ad measurement landing pages (`KanbanWeb.Plugs.PutGoogleAds`) and on the
  other pages of their live_sessions (`KanbanWeb.Plugs.PutGoogleAdsPrompt`),
  only while a vendor is enabled: the `:google_ads_conversion` flag with
  Google Ads configured, or the `:meta_pixel_conversion` flag with the Meta
  Pixel configured. `prompt_vendor?/2` says which vendors a page enables. It
  renders hidden, and `assets/js/google_ads_consent.js` shows it when the visitor has
  no valid stored choice, so a visitor who already chose never sees it flash.
  It is a non-modal region, not a dialog: it never traps focus or blocks the
  page, and Accept and Decline carry the same weight.

  `choices_control/1` lets a visitor change or withdraw the choice from the
  privacy policy. Neither component loads a Google or Meta script: the stored
  choice maps to Consent Mode v2 signals and to the Meta Pixel's consent
  grant or revoke in the JS module, and everything defaults to denied. The
  element ids and data attributes keep their `google-ads` names, which
  `assets/js/google_ads_consent.js` and the tests select on; `google_ads.js`
  imports the module's `EVENT_NAME`, `consentSignals` and `isLandingPath`,
  which keep their names and shapes. `docs/analytics.md`
  ("Google Ads consent") has the storage shape, the signal mapping and the
  version rule.

  Render `consent_prompt/1` inside the `.stride-marketing` CSS scope so its
  design tokens resolve.
  """
  use KanbanWeb, :html

  # Bump on every change to the consent wording, so visitors are asked again.
  @consent_version "2026-12-04"

  # The ad measurement vendors, in the order the version suffix names them.
  @vendors [:google_ads, :meta_pixel]

  @typedoc "An ad measurement vendor the prompt can name."
  @type vendor :: :google_ads | :meta_pixel

  @doc """
  The base version of the consent wording. A stored choice must match
  `consent_version/1` for the enabled vendors.
  """
  @spec consent_version() :: String.t()
  def consent_version, do: @consent_version

  @doc """
  The version a stored choice must match while `vendors` are enabled: the base
  version and the vendor set, such as `"2026-12-04:google+meta"`. The order of
  `vendors` does not matter. With no vendor it is the base version.
  """
  @spec consent_version([vendor()]) :: String.t()
  def consent_version(vendors) when is_list(vendors) do
    case Enum.filter(@vendors, &(&1 in vendors)) do
      [] -> @consent_version
      enabled -> @consent_version <> ":" <> Enum.map_join(enabled, "+", &vendor_key/1)
    end
  end

  defp vendor_key(:google_ads), do: "google"
  defp vendor_key(:meta_pixel), do: "meta"

  @doc """
  The consent prompt and its "Ad measurement choices" pill, versioned for the
  enabled vendors, or nothing when neither `google_ads` nor `meta_pixel` is
  true.
  """
  attr :google_ads, :boolean, default: false
  attr :meta_pixel, :boolean, default: false

  def consent_prompt(assigns) do
    case enabled_vendors(assigns) do
      [] -> ~H""
      vendors -> prompt(assign(assigns, :version, consent_version(vendors)))
    end
  end

  defp prompt(assigns) do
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
        {prompt_copy()}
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

  @doc """
  Whether a layout renders `consent_prompt/1`: when `prompt_vendor?/2` is
  true for Google Ads or the Meta Pixel.
  """
  @spec render_prompt?(map()) :: boolean()
  def render_prompt?(assigns) when is_map(assigns),
    do: prompt_vendor?(assigns, :google_ads) or prompt_vendor?(assigns, :meta_pixel)

  @doc """
  Whether the prompt covers `vendor` on this page: on a landing page (`:google_ads` or
  `:meta_pixel`, from `KanbanWeb.Plugs.PutGoogleAds`) or on a page that shares
  its live_session (`:google_ads_prompt` or `:meta_pixel_prompt`, from
  `KanbanWeb.Plugs.PutGoogleAdsPrompt`). On the latter the prompt stays hidden
  until a live navigation reaches a landing page.
  """
  @spec prompt_vendor?(map(), vendor()) :: boolean()
  def prompt_vendor?(assigns, :google_ads) when is_map(assigns),
    do: assigns[:google_ads] == true or assigns[:google_ads_prompt] == true

  def prompt_vendor?(assigns, :meta_pixel) when is_map(assigns),
    do: assigns[:meta_pixel] == true or assigns[:meta_pixel_prompt] == true

  @doc """
  The control on `/privacy` that shows the stored choice and changes it,
  versioned for the enabled vendors, or nothing when neither is enabled. Pass
  the same vendors as the prompt, so both read and write the same version.
  """
  attr :google_ads, :boolean, default: false
  attr :meta_pixel, :boolean, default: false

  def choices_control(assigns) do
    case enabled_vendors(assigns) do
      [] -> ~H""
      vendors -> control(assign(assigns, :version, consent_version(vendors)))
    end
  end

  defp control(assigns) do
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

  defp enabled_vendors(assigns), do: Enum.filter(@vendors, &(assigns[&1] == true))

  # The owner-approved wording (2026-12-04) is the same for every vendor set:
  # the vendors are named on /privacy, which the "How we use it" link opens.
  defp prompt_copy do
    gettext(
      "May we use advertising cookies to measure whether our ads lead to sign-ups? They are set only if you accept, and you can change your choice at any time."
    )
  end

  defp saved_message("granted"), do: gettext("Saved: ad measurement is allowed.")
  defp saved_message("denied"), do: gettext("Saved: ad measurement is declined.")
end
