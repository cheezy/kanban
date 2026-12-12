defmodule KanbanWeb.UserLive.Confirmation do
  use KanbanWeb, :live_view

  # A token or account page: never in search results (W2890).
  on_mount {KanbanWeb.SeoOnMount, :noindex}

  import KanbanWeb.AuthFrame
  import KanbanWeb.UserLive.ConfirmationComponents

  alias Kanban.Accounts
  alias Kanban.Workspaces.Invitations
  alias KanbanWeb.OnboardingPlugins
  alias KanbanWeb.SlackCommunity
  alias KanbanWeb.WorkspaceLive.InvitationMessages

  @impl true
  def render(assigns) do
    ~H"""
    <.auth_frame flash={@flash}>
      <div style="display: flex; flex-direction: column; align-items: center; text-align: center;">
        <div style="width: 72px; height: 72px; border-radius: 20px; background: linear-gradient(135deg, var(--stride-orange-soft) 0%, var(--stride-violet-soft) 100%); display: inline-flex; align-items: center; justify-content: center; color: var(--stride-orange-ink); box-shadow: inset 0 0 0 1px var(--line), 0 0 0 6px var(--surface-2);">
          <.icon :if={@confirmed} name="hero-check-badge" class="size-9" />
          <svg
            :if={!@confirmed}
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

        <%= if @confirmed do %>
          <h1 style="margin: 22px 0 0; font-size: 28px; font-weight: 600; letter-spacing: -0.025em; line-height: 1.15; text-wrap: balance;">
            {gettext("Your account is confirmed")}
          </h1>

          <p style="margin: 10px 0 0; font-size: 14px; color: var(--ink-3); max-width: 360px; text-wrap: pretty;">
            {gettext("You're all set. Follow these steps to get up and running.")}
          </p>

          <div style="margin-top: 28px; width: 100%; text-align: left;">
            <div style="font-family: var(--font-mono); font-size: 10.5px; text-transform: uppercase; letter-spacing: 0.08em; color: var(--ink-3); margin: 0 0 10px 2px;">
              {gettext("Getting started")}
            </div>

            <ol
              role="list"
              style="list-style: none; margin: 0; padding: 0; background: var(--surface); border: 1px solid var(--line); border-radius: 14px; box-shadow: 0 1px 2px color-mix(in oklch, var(--ink) 6%, transparent); overflow: hidden;"
            >
              <.onboarding_step first number="1" title={gettext("Set up your coding agent")}>
                {gettext("Paste this prompt into your agent to configure Stride in your project:")}
                <span style="display: flex; gap: 8px; align-items: flex-start; margin-top: 8px;">
                  <code id="agent-onboarding-prompt" style={code_style()}>{agent_onboarding_prompt()}</code>
                  <.copy_button id="agent-onboarding-copy" target="agent-onboarding-prompt" />
                </span>
              </.onboarding_step>

              <.onboarding_step rich number="2" title={gettext("Install the Stride plugin")}>
                {gettext(
                  "Pick your coding agent, then run its install command to add the Stride plugin:"
                )}
                <.agent_plugin_picker selected_agent={@selected_agent} />
              </.onboarding_step>

              <.onboarding_step number="3" title={gettext("Sign in to your account")}>
                {gettext("Use the button below to sign in with your new credentials.")}
              </.onboarding_step>

              <.onboarding_step number="4" title={gettext("Create your first board")}>
                {gettext("Boards are where your work lives — set one up for your team or project.")}
                <.guide_link href={~p"/resources/creating-your-first-board"}>
                  {gettext("Guide: Creating your first board")}
                </.guide_link>
              </.onboarding_step>

              <.onboarding_step number="5" title={gettext("Generate an API token")}>
                {gettext(
                  "On your board, open the Tokens tab to create one (available on AI-optimized boards). The token is shown only once — copy it and keep it secret."
                )}
                <.guide_link href={~p"/resources/api-authentication"}>
                  {gettext("Guide: Configuring API authentication")}
                </.guide_link>
              </.onboarding_step>

              <.onboarding_step number="6" title={gettext("Add your team")}>
                {gettext("Invite collaborators to your board and choose what they can do.")}
                <.guide_link href={~p"/resources/inviting-team-members"}>
                  {gettext("Guide: Adding team members")}
                </.guide_link>
              </.onboarding_step>

              <.onboarding_step
                :if={@slack_invite_url}
                number="7"
                title={gettext("Join the Stride community")}
              >
                {gettext(
                  "Ask questions, share feedback and learn from other teams in the Stride community."
                )}
                <%!-- noreferrer keeps this page's URL, which holds the
                      confirmation token, out of Slack's Referer header. --%>
                <.link
                  id="slack-community-link"
                  href={@slack_invite_url}
                  target="_blank"
                  rel="noopener noreferrer"
                  style="display: flex; width: fit-content; align-items: center; gap: 6px; margin-top: 10px; padding: 7px 12px; border-radius: 10px; background: var(--stride-violet-soft); border: 1px solid var(--line); color: var(--stride-violet-ink); font-weight: 500; text-decoration: none;"
                >
                  <.icon name="hero-chat-bubble-left-right" class="size-4" />
                  {gettext("Join the Stride community on Slack")}
                  <span aria-hidden="true">↗</span>
                </.link>
              </.onboarding_step>
            </ol>
          </div>

          <div style="margin-top: 24px; width: 100%;">
            <%!-- One link drawn as the ink primary button, so the whole button
                  is the target: a link inside a <button> only answered taps on
                  its words. The label token (var(--surface)) keeps it legible
                  on the inverted ink background in both light and dark. --%>
            <.link
              id="confirmation-sign-in"
              navigate={~p"/users/log-in"}
              style="height: 40px; border-radius: 6px; background: var(--ink); color: var(--surface); font-size: 13.5px; font-weight: 500; letter-spacing: -0.005em; display: flex; align-items: center; justify-content: center; gap: 8px; box-shadow: 0 1px 0 rgba(255, 255, 255, 0.1) inset, 0 1px 3px rgba(0, 0, 0, 0.2); width: 100%; text-decoration: none;"
            >
              {gettext("Sign in")} <span aria-hidden="true">→</span>
            </.link>
          </div>
        <% else %>
          <h1 style="margin: 22px 0 0; font-size: 28px; font-weight: 600; letter-spacing: -0.025em; line-height: 1.15; text-wrap: balance;">
            {gettext("Confirming your account…")}
          </h1>

          <p style="margin: 10px 0 0; font-size: 14px; color: var(--ink-3); max-width: 360px; text-wrap: pretty;">
            {gettext("Hold tight — this will only take a moment.")}
          </p>

          <div style="margin-top: 28px; padding: 14px 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 12px; display: flex; align-items: center; gap: 12px; width: 100%;">
            <span style="width: 16px; height: 16px; border-radius: 50%; border: 2px solid var(--surface-sunken); border-top-color: var(--stride-orange); animation: authspin 0.8s linear infinite; flex-shrink: 0;"></span>
            <div style="flex: 1; text-align: left;">
              <div style="font-size: 12.5px; color: var(--ink); font-weight: 500;">
                {gettext("Verifying your confirmation link…")}
              </div>
              <div style="font-family: var(--font-mono); font-size: 10.5px; color: var(--ink-3); letter-spacing: -0.01em;">
                {gettext("you can sign in as soon as it's verified")}
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </.auth_frame>
    """
  end

  # The copy-paste prompt for the user's coding agent. The onboarding endpoint
  # returns the full setup instructions, so the prompt only needs to point the
  # agent at it and name the two files the setup produces.
  defp agent_onboarding_prompt do
    gettext(
      "Fetch %{url} and follow the instructions it returns to set up Stride in this project, creating the .stride_auth.md and .stride.md configuration files.",
      url: url(~p"/api/agent/onboarding")
    )
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    if connected?(socket) do
      send(self(), :confirm)
    end

    {:ok,
     assign(socket,
       token: token,
       confirmed: false,
       selected_agent: "claude_code",
       slack_invite_url: SlackCommunity.invite_url()
     )}
  end

  @impl true
  def handle_event("select_agent", %{"agent" => key}, socket) do
    # get/1 is nil-safe: an unknown/tampered key leaves the current selection.
    case OnboardingPlugins.get(key) do
      nil -> {:noreply, socket}
      agent -> {:noreply, assign(socket, :selected_agent, agent.key)}
    end
  end

  # An account registered from an invitation link joins once its email is
  # confirmed (W2219); the outcome is shown as a flash on this page.
  defp accept_registered_invitation(socket, user) do
    case Invitations.accept_registered(user) do
      :none ->
        socket

      result ->
        {kind, message} = InvitationMessages.flash(result)
        put_flash(socket, kind, message)
    end
  end

  @impl true
  def handle_info(:confirm, socket) do
    case Accounts.confirm_user(socket.assigns.token) do
      {:ok, user} ->
        {:noreply, socket |> assign(confirmed: true) |> accept_registered_invitation(user)}

      {:error, :already_confirmed} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("This account has already been confirmed. You can log in."))
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, :invalid_token} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Confirmation link is invalid or has expired."))
         |> push_navigate(to: ~p"/users/log-in")}
    end
  end
end
