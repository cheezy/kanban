defmodule KanbanWeb.DemoBoardMessages do
  @moduledoc """
  The story messages shown over the board on the public `/demo` page
  (`KanbanWeb.DemoBoardLive`): their order, their translated text and the
  card that shows one of them.

  The LiveView owns the timers that bring each message up and take it away;
  this module only renders. A timed message card carries a pause/play
  button, the page's only click binding: its `pause_message` and
  `resume_message` events change nothing but the LiveView's own timer
  assigns. The Start Again card has no timer and no button.
  """
  use KanbanWeb, :html

  # The story messages in the order a visitor sees them, for the "Step N of
  # M" label.
  @message_order [
    :ideation,
    :team_review,
    :backlog_locked,
    :moved_to_ready,
    :before_doing,
    :after_doing,
    :exploratory_testing,
    :security_review,
    :review_waits,
    :after_goal
  ]

  # The messages that name a plugin, and the plugin each names. The name is
  # a product name, never translated, and renders bold.
  @plugins %{
    ideation: "Stride Ideation",
    exploratory_testing: "Stride Exploratory Testing",
    security_review: "Stride Security Review"
  }

  # Stands in for the plugin name while the translated sentence is split, so
  # the name can render bold without putting markup in the translation.
  @name_marker <<0xE000::utf8>>

  @doc """
  The story message over the board. It fades out as LiveView removes it;
  the scrim and card use theme tokens, so it reads in light and dark. The
  id changes with the message, so each one is a new element.

  The card is anchored near the top of the board, never centred: the board
  can change height while a message fades (the upload fills Backlog as the
  first message goes), and a centred card would jump to the new middle and
  look like a second message.

  A timed card shows a pause button, or a play button while `paused`.
  Pausing only sets `data-paused` on the same card, so the timer bar's CSS
  animation freezes where it is rather than restarting.
  """
  attr :message, :atom, required: true
  attr :ms, :integer, default: 0, doc: "how long a message shows, for the timer bar"
  attr :paused, :boolean, default: false

  def story_message(%{message: :start_again} = assigns) do
    ~H"""
    <div
      id="demo-message-start_again"
      role="status"
      data-demo-message="start_again"
      class="absolute inset-0 z-10 flex items-start justify-center px-4 pt-6 md:pt-10"
      style="background: color-mix(in oklab, var(--bg) 72%, transparent); backdrop-filter: blur(3px);"
    >
      <%!-- A link back to /demo starts a new view, so the demo begins again
            from the intro without any click binding on this card. --%>
      <.link navigate={~p"/demo"} data-demo-restart class="demo-restart">
        <span class="demo-restart-badge">
          <.icon name="hero-check-circle" class="w-4 h-4" />
          {gettext("Goal complete")}
        </span>
        <span class="demo-restart-icon" aria-hidden="true">
          <.icon name="hero-arrow-path" class="w-8 h-8" />
        </span>
        <span class="demo-restart-title">{message_text(:start_again)}</span>
        <span class="demo-restart-sub">{gettext("Watch the demo again from the beginning.")}</span>
      </.link>
    </div>
    """
  end

  def story_message(assigns) do
    assigns =
      assigns
      |> assign(:step, message_step(assigns.message))
      |> assign(:total, length(@message_order))

    ~H"""
    <div
      id={"demo-message-#{@message}"}
      role="status"
      data-demo-message={@message}
      class="absolute inset-0 z-10 flex items-start justify-center px-4 pt-6 md:pt-10"
      style="background: color-mix(in oklab, var(--bg) 72%, transparent); backdrop-filter: blur(3px);"
      phx-remove={
        JS.hide(
          transition:
            {"transition-opacity duration-500 ease-out motion-reduce:transition-none", "opacity-100",
             "opacity-0"},
          time: 500
        )
      }
    >
      <div class="demo-message-card" data-paused={@paused} style={"--demo-message-ms: #{@ms}ms;"}>
        <span class="demo-message-timer" aria-hidden="true"></span>
        <button
          type="button"
          class="demo-message-pause"
          data-demo-message-pause={if @paused, do: "play", else: "pause"}
          phx-click={if @paused, do: "resume_message", else: "pause_message"}
          aria-label={pause_label(@paused)}
          title={pause_label(@paused)}
        >
          <.icon name={if @paused, do: "hero-play", else: "hero-pause"} class="w-4 h-4" />
        </button>
        <span class="demo-message-icon" aria-hidden="true">
          <.icon name={message_icon(@message)} class="w-6 h-6" />
        </span>
        <div class="min-w-0">
          <p class="demo-message-step" data-demo-message-step>
            {gettext("Step %{step} of %{total}", step: @step, total: @total)}
          </p>
          <p class="demo-message-text">{message_html(@message)}</p>
        </div>
      </div>
    </div>
    """
  end

  @doc "The translated label of the pause/play button: what pressing it does."
  @spec pause_label(boolean()) :: String.t()
  def pause_label(true), do: gettext("Play message")
  def pause_label(false), do: gettext("Pause message")

  @doc "The story messages in the order a visitor sees them."
  @spec message_order() :: [atom()]
  def message_order, do: @message_order

  defp message_step(message), do: Enum.find_index(@message_order, &(&1 == message)) + 1

  defp message_icon(:ideation), do: "hero-sparkles"
  defp message_icon(:team_review), do: "hero-user-group"
  defp message_icon(:backlog_locked), do: "hero-lock-closed"
  defp message_icon(:moved_to_ready), do: "hero-arrow-right-circle"
  defp message_icon(:review_waits), do: "hero-clipboard-document-check"
  defp message_icon(:before_doing), do: "hero-command-line"
  defp message_icon(:after_goal), do: "hero-flag"
  defp message_icon(:after_doing), do: "hero-check-badge"
  defp message_icon(:exploratory_testing), do: "hero-magnifying-glass"
  defp message_icon(:security_review), do: "hero-shield-check"

  # The sentences that name a plugin, with the name filled in by the caller.
  defp plugin_text(:ideation, plugin) do
    gettext(
      "The Product Owner uses the %{plugin} plugin to brainstorm the idea and upload the Goals and Tasks to the Backlog column.",
      plugin: plugin
    )
  end

  defp plugin_text(:exploratory_testing, plugin) do
    gettext(
      "After those commands finish the %{plugin} plugin mitigates any risks that were identified.",
      plugin: plugin
    )
  end

  defp plugin_text(:security_review, plugin) do
    gettext(
      "After that the %{plugin} plugin works to mitigate any security considerations that were identified.",
      plugin: plugin
    )
  end

  # A message as safe HTML. A message that names a plugin shows the name in
  # bold: the translated sentence is split where the name goes and every
  # piece, the name included, is escaped before the <strong> is added, so no
  # translation can inject markup. Every other message is its escaped text.
  defp message_html(message) when is_map_key(@plugins, message) do
    plugin = Map.fetch!(@plugins, message)
    bold = ["<strong>", escape(plugin), "</strong>"]

    pieces =
      message
      |> plugin_text(@name_marker)
      |> String.split(@name_marker)
      |> Enum.map(&escape/1)
      |> Enum.intersperse(bold)

    {:safe, pieces}
  end

  defp message_html(message), do: message |> message_text() |> Phoenix.HTML.html_escape()

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  @doc "The translated text of a story message."
  @spec message_text(atom()) :: String.t()
  def message_text(message) when is_map_key(@plugins, message),
    do: plugin_text(message, Map.fetch!(@plugins, message))

  def message_text(:start_again), do: gettext("Start Again")

  def message_text(:after_doing),
    do:
      gettext(
        "When an Agent is finished with implementation it runs some Developer defined commands to execute the tests, check code quality, and verify other quality characteristics."
      )

  def message_text(:after_goal),
    do:
      gettext(
        "When a Goal is finished another set of Developer defined commands are executed to do any final review necessary."
      )

  def message_text(:before_doing),
    do:
      gettext(
        "Before an Agent begins making changes it runs some Developer defined commands to ensure they have the latest code and that everything is in a good state to begin the work."
      )

  def message_text(:review_waits),
    do:
      gettext(
        "Tasks that need review wait in the Review column until a Human decides to accept or request changes."
      )

  def message_text(:moved_to_ready),
    do:
      gettext(
        "When the Tasks are ready they are moved to the Ready column. This makes them available to Agents so they can begin working."
      )

  def message_text(:backlog_locked),
    do: gettext("Agents cannot work on Tasks in the Backlog column.")

  def message_text(:team_review),
    do:
      gettext(
        "The team reviews the Tasks in the Backlog column for accuracy and completeness. They also decide which tasks need a Human Review."
      )
end
