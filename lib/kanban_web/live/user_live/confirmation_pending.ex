defmodule KanbanWeb.UserLive.ConfirmationPending do
  use KanbanWeb, :live_view

  # A token or account page: never in search results (W2890).
  on_mount {KanbanWeb.SeoOnMount, :noindex}
  # Loads the Umami tracker (W2897): a finished sign-up lands here, so the
  # signup event is sent from this page. The email it shows arrives in the
  # signed session, never in the URL (W3019), so no tag on the page can read it
  # from the page address.
  on_mount {KanbanWeb.AnalyticsOnMount, :track}

  import KanbanWeb.AuthFrame

  alias Kanban.Accounts
  alias Kanban.RateLimit

  # Graphemes, as the registration changeset's validate_length counts them, so
  # every address registration accepts is shown and accepted here. No byte cap:
  # the session value is set by the server, and a typed value is bounded by the
  # LiveView message size.
  @max_email_length 160
  # A session email older than this is ignored, so on a shared browser the
  # next person does not see an earlier sign-up's address (W3019).
  @max_session_email_age 30 * 60
  @email_format ~r/^[^@,;\s]+@[^@,;\s]+$/

  @impl true
  def render(assigns) do
    ~H"""
    <.auth_frame flash={@flash}>
      <KanbanWeb.Analytics.signup_event :if={@signup_event} />
      <KanbanWeb.GoogleAds.signup_conversion :if={@signup_event} scope={@current_scope} />
      <KanbanWeb.MetaPixel.signup_conversion :if={@signup_event} scope={@current_scope} />
      <:footer_switch>
        <.link navigate={~p"/"} style="color: var(--ink); font-weight: 500; text-decoration: none;">
          <span aria-hidden="true">←</span> {gettext("Return to Stride")}
        </.link>
      </:footer_switch>

      <div
        :if={@email}
        style="display: flex; flex-direction: column; align-items: center; text-align: center;"
      >
        <div style="width: 72px; height: 72px; border-radius: 16px; background: linear-gradient(135deg, var(--stride-orange-soft) 0%, var(--stride-violet-soft) 100%); display: inline-flex; align-items: center; justify-content: center; color: var(--stride-orange-ink); box-shadow: inset 0 0 0 1px var(--line);">
          <svg
            width="34"
            height="34"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            stroke-width="1.5"
            stroke-linecap="round"
            stroke-linejoin="round"
            xmlns="http://www.w3.org/2000/svg"
          >
            <rect x="3" y="6" width="18" height="13" rx="2" />
            <path d="M3 8l9 6 9-6" />
          </svg>
        </div>

        <h1 style="margin: 20px 0 0; font-size: 28px; font-weight: 600; letter-spacing: -0.025em; line-height: 1.15;">
          {gettext("Check your email")}
        </h1>

        <p style="margin: 10px 0 0; font-size: 13.5px; color: var(--ink-3); max-width: 360px; text-wrap: pretty;">
          {gettext(
            "We sent a confirmation link to %{email}. You won't be able to sign in until your account is confirmed.",
            email: @email
          )}
        </p>

        <p style="margin: 8px 0 0; font-family: var(--font-mono); font-size: 10.5px; color: var(--ink-3); letter-spacing: -0.01em;">
          {gettext("Didn't get it? Check your spam folder or resend below.")}
        </p>

        <div style="margin-top: 28px; width: 100%;">
          <.primary_full_button
            type="button"
            phx-click="resend"
            phx-disable-with={gettext("Sending…")}
          >
            {gettext("Resend confirmation email")}
          </.primary_full_button>
        </div>
      </div>

      <div :if={is_nil(@email)}>
        <div>
          <h1 style="margin: 0; font-size: 28px; font-weight: 600; letter-spacing: -0.025em; line-height: 1.15;">
            {gettext("Resend confirmation email")}
          </h1>
          <p style="margin: 8px 0 0; font-size: 13.5px; color: var(--ink-3); text-wrap: pretty;">
            {gettext("Enter the email you signed up with and we'll send a new confirmation link.")}
          </p>
        </div>

        <.form
          :let={f}
          for={@form}
          id="resend_confirmation_form"
          phx-submit="send_email"
          style="margin-top: 28px; display: flex; flex-direction: column; gap: 12px;"
        >
          <label style="display: flex; flex-direction: column; gap: 5px;">
            <span style="font-size: 12px; font-weight: 500; color: var(--ink-2);">
              {gettext("Email")}
            </span>
            <input
              type="email"
              name={f[:email].name}
              id={f[:email].id}
              value={Phoenix.HTML.Form.normalize_value("email", f[:email].value)}
              autocomplete="username"
              required
              maxlength="160"
              phx-mounted={JS.focus()}
              style="padding: 0 10px; height: 36px; border-radius: 6px; background: var(--surface); border: 1px solid var(--line-input); font-size: 13.5px; color: var(--ink); outline: none; font-family: inherit;"
            />
          </label>

          <.primary_full_button kbd="↵" type="submit" phx-disable-with={gettext("Sending…")}>
            {gettext("Send confirmation link")}
          </.primary_full_button>
        </.form>
      </div>
    </.auth_frame>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    # Set by UserSessionController.register/2 on success only. The flash is
    # not cleared here: the connected mount must see it too, or the hook
    # element would vanish before it mounts. A reconnect gets no flash.
    socket =
      socket
      |> assign(:client_ip, KanbanWeb.ClientIp.from_session_or_socket(session, socket))
      |> assign(:signup_event, Phoenix.Flash.get(socket.assigns.flash, :analytics_signup) == true)

    # The email comes only from the session UserSessionController set on a
    # registration or an unconfirmed log-in. The URL is never read: a leftover
    # ?email= query neither shows nor uses its address (W3019).
    case session_email(session) do
      {:ok, email} ->
        {:ok, assign(socket, email: email)}

      :error ->
        {:ok, assign(socket, email: nil, form: to_form(%{}, as: "user"))}
    end
  end

  @impl true
  def handle_event("resend", _params, socket) do
    if rate_limited?(socket, socket.assigns.email) do
      {:noreply, put_flash(socket, :info, throttle_message())}
    else
      {:noreply, deliver_and_flash(socket, socket.assigns.email)}
    end
  end

  def handle_event("send_email", %{"user" => %{"email" => email}}, socket) do
    cond do
      not valid_email?(email) ->
        {:noreply, put_flash(socket, :error, gettext("Enter a valid email address."))}

      rate_limited?(socket, email) ->
        {:noreply, put_flash(socket, :info, throttle_message())}

      true ->
        {:noreply, socket |> deliver_and_flash(email) |> assign(:email, email)}
    end
  end

  # Deliver only when the account exists and is unconfirmed; the flash is
  # identical either way so the endpoint can't be used to enumerate emails.
  defp deliver_and_flash(socket, email) do
    if user = Accounts.get_user_by_email(email) do
      Accounts.deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))
    end

    put_flash(
      socket,
      :info,
      gettext(
        "If your email is in our system and the account isn't confirmed yet, you will receive a new confirmation link shortly."
      )
    )
  end

  # Keyed on (IP, email) and applied uniformly for existing and non-existing
  # accounts (the existence lookup happens later in deliver_and_flash), so the
  # throttle does not become an enumeration oracle.
  defp rate_limited?(socket, email) do
    case RateLimit.check(:resend, ip: socket.assigns.client_ip, identity: email) do
      :ok -> false
      {:error, {:rate_limited, _}} -> true
    end
  end

  defp throttle_message do
    gettext("Too many requests. Please wait a few minutes and try again.")
  end

  # UserSessionController sets both keys. The email is used only while it is
  # fresh, well formed and its account is still unconfirmed: a confirmed account
  # gets the resend form rather than "you won't be able to sign in". The session
  # is this browser's own sign-up, so that difference names no other address.
  defp session_email(%{"confirmation_email" => email, "confirmation_email_at" => set_at}) do
    if fresh?(set_at) and valid_email?(email) and not confirmed_account?(email),
      do: {:ok, email},
      else: :error
  end

  defp session_email(_session), do: :error

  # A minute of slack for clock skew between the node that set it and this one.
  defp fresh?(set_at) when is_integer(set_at) do
    age = System.system_time(:second) - set_at
    age >= -60 and age <= @max_session_email_age
  end

  defp fresh?(_set_at), do: false

  defp confirmed_account?(email) do
    case Accounts.get_user_by_email(email) do
      %{confirmed_at: confirmed_at} when not is_nil(confirmed_at) -> true
      _ -> false
    end
  end

  defp valid_email?(email) when is_binary(email) do
    String.length(email) <= @max_email_length and Regex.match?(@email_format, email)
  end

  defp valid_email?(_email), do: false
end
