defmodule KanbanWeb.DemoBoardLive do
  @moduledoc """
  The public `/demo` page: a read-only sample board on which agents claim
  tasks, run their hooks and move cards to Done, replayed from the static
  script in `KanbanWeb.DemoBoard`.

  Nothing here reads or writes the database. Every visitor's LiveView
  process holds its own replay, so two tabs replay independently and a
  reconnect starts again from the first move. A `Process.send_after/3`
  timer advances the replay; it is armed only on the connected mount and
  dies with the process when the visitor leaves.

  Above the columns, the goals strip shows the sample goal's progress, taken
  from the replay on every move.

  Before the first move, the page tells a short story in `@story`: one
  message over the board at a time, each shown for `:demo_board_message_ms`
  (10 seconds), with `:demo_board_pause_ms` (5 seconds) of uncovered board
  between them. The page opens on an empty board under the Ideation
  message; as it goes, the goal and its tasks land in Backlog
  (`KanbanWeb.DemoBoard.upload/1`); then the team-review message shows, and
  as it goes the third and fifth tasks get the review pill
  (`KanbanWeb.DemoBoard.mark_for_review/1`); five seconds later a message
  says agents cannot work on tasks in Backlog, the next says ready work moves
  to Ready, and as that goes the goal and its tasks move to Ready
  (`KanbanWeb.DemoBoard.promote/1`).
  A story timer, armed like the tick timer, moves the story on, and the
  first replay move waits until the story ends.

  When the last move has landed, a Start Again card covers the board. It is a
  link to `/demo`, so following it mounts a new view and the demo begins
  again from the intro.

  The page is read-only: it renders no form, drag hook or click binding, and
  every event and live patch that reaches it is ignored.

  It is a page for visitors, so it renders in the marketing layout, with the
  marketing header and footer, and never in the app shell. It looks the same
  to everyone, signed in or not.
  """
  use KanbanWeb, :live_view

  alias KanbanWeb.Avatar
  alias KanbanWeb.ColumnHeader
  alias KanbanWeb.DemoBoard
  alias KanbanWeb.GoalsStrip
  alias KanbanWeb.TaskCard

  @default_tick_ms 3_000
  @default_message_ms 10_000
  @default_pause_ms 5_000
  @default_review_ms 5_000

  # The story told before the first move, one step per entry. Each step sets
  # the message over the board (nil for none), may upload the product
  # owner's goal and tasks into Backlog, put the review pill on the tasks the
  # team picked, or move the work to Ready, and waits a message's or a pause's
  # length before the next. After the last step the replay starts.
  @story [
    %{message: :ideation, wait: :message},
    %{message: nil, upload: true, wait: :pause},
    %{message: :team_review, wait: :message},
    %{message: nil, mark_for_review: true, wait: :pause},
    %{message: :backlog_locked, wait: :message},
    %{message: :moved_to_ready, wait: :message},
    %{message: nil, promote: true}
  ]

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

  @impl true
  def mount(_params, session, socket) do
    Gettext.put_locale(KanbanWeb.Gettext, session["locale"] || "en")

    socket =
      socket
      |> assign(DemoBoard.new())
      |> assign(
        page_title: gettext("Live demo board"),
        meta_description: meta_description(),
        tick_token: nil,
        tick_timer: nil,
        story_step: 0,
        story_token: nil,
        message_token: nil,
        queued_messages: [],
        message: @story |> hd() |> Map.fetch!(:message)
      )

    {:ok, if(connected?(socket), do: arm_story(socket), else: socket)}
  end

  @doc "The page's meta description, in the current locale."
  @spec meta_description() :: String.t()
  def meta_description do
    gettext(
      "Watch AI agents claim tasks, run their hooks and move cards to Done on a sample Stride board. No sign-up needed."
    )
  end

  # A live_patch to /demo (only a crafted one: the page renders no patch
  # link) changes nothing, rather than crashing the view.
  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  # The tick after the last move brings up the Start Again card.
  def handle_info({:tick, token}, %{assigns: %{tick_token: token}} = socket)
      when is_reference(token) do
    if DemoBoard.finished?(socket.assigns),
      do: {:noreply, socket |> cancel_tick() |> assign(:message, :start_again)},
      else: {:noreply, make_move(socket)}
  end

  # A tick from a timer this view has already replaced.
  def handle_info({:tick, _stale}, socket), do: {:noreply, socket}

  def handle_info({:story, token}, %{assigns: %{story_token: token}} = socket)
      when is_reference(token) do
    index = socket.assigns.story_step + 1
    step = Enum.at(@story, index)

    socket =
      socket
      |> assign(story_step: index, story_token: nil, message: step.message)
      |> maybe_upload(step)
      |> maybe_mark_for_review(step)
      |> maybe_promote(step)

    {:noreply,
     if(index == length(@story) - 1, do: schedule_tick(socket), else: arm_story(socket))}
  end

  # A story message from a timer that has already fired, or a crafted one.
  def handle_info({:story, _stale}, socket), do: {:noreply, socket}

  # The message a move brought up goes: the next one it named shows, or the
  # replay carries on.
  def handle_info({:move_message, token}, %{assigns: %{message_token: token}} = socket)
      when is_reference(token) do
    case socket.assigns.queued_messages do
      [] ->
        {:noreply, socket |> assign(message: nil, message_token: nil) |> continue_replay()}

      queued ->
        {:noreply, show_move_messages(socket, queued)}
    end
  end

  def handle_info({:move_message, _stale}, socket), do: {:noreply, socket}

  # The page is read-only. A crafted event (a move, a delete, a form submit)
  # is ignored here, so it can never reach a board context function.
  @impl true
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp maybe_upload(socket, %{upload: true}),
    do:
      assign(socket, socket.assigns |> Map.take([:index, :board, :events]) |> DemoBoard.upload())

  defp maybe_upload(socket, _step), do: socket

  defp maybe_mark_for_review(socket, %{mark_for_review: true}),
    do:
      assign(
        socket,
        socket.assigns |> Map.take([:index, :board, :events]) |> DemoBoard.mark_for_review()
      )

  defp maybe_mark_for_review(socket, _step), do: socket

  defp maybe_promote(socket, %{promote: true}),
    do:
      assign(socket, socket.assigns |> Map.take([:index, :board, :events]) |> DemoBoard.promote())

  defp maybe_promote(socket, _step), do: socket

  # Arms the timer that ends the current story step. A wait of 0 (the test
  # config) arms no timer, and tests send the story message themselves.
  defp arm_story(socket) do
    token = make_ref()
    step = Enum.at(@story, socket.assigns.story_step)
    send_after(story_wait(step.wait), {:story, token})
    assign(socket, :story_token, token)
  end

  defp story_wait(:message),
    do: Application.get_env(:kanban, :demo_board_message_ms, @default_message_ms)

  defp story_wait(:pause),
    do: Application.get_env(:kanban, :demo_board_pause_ms, @default_pause_ms)

  # Makes the next move, then shows its message or arms the move after it.
  defp make_move(socket) do
    replay = socket.assigns |> Map.take([:index, :board, :events]) |> DemoBoard.advance()
    socket = socket |> assign(replay) |> cancel_tick()

    case replay.events do
      [%{messages: messages} | _] -> show_move_messages(socket, messages)
      _ -> continue_replay(socket)
    end
  end

  # Shows the first of the messages a move names, for a message's length,
  # and queues the rest. The next move waits until the last one goes.
  defp show_move_messages(socket, [message | queued]) do
    token = make_ref()
    send_after(story_wait(:message), {:move_message, token})
    assign(socket, message: message, message_token: token, queued_messages: queued)
  end

  # Arms the next move. After a move that holds a card in Review, the next
  # move waits the review pause instead of the usual interval. After the last
  # move, the next tick brings up the Start Again card.
  defp continue_replay(socket) do
    cond do
      DemoBoard.finished?(socket.assigns) -> schedule_tick(socket, tick_ms())
      held_in_review?(socket.assigns.events) -> schedule_tick(socket, review_ms())
      true -> schedule_tick(socket, tick_ms())
    end
  end

  # A move that also showed a message has already paused for its length.
  defp held_in_review?([%{hold: true} = step | _]), do: not Map.has_key?(step, :messages)
  defp held_in_review?(_events), do: false

  # Arms the next tick. A fresh token per tick means a tick from an earlier
  # timer is recognised as stale and ignored. An interval of 0 (the test
  # config) arms no timer, and tests send the tick themselves.
  defp schedule_tick(socket, ms \\ tick_ms()) do
    token = make_ref()
    socket = cancel_tick(socket)
    assign(socket, tick_token: token, tick_timer: send_after(ms, {:tick, token}))
  end

  # Cancels a pending tick, so no move is armed.
  defp cancel_tick(socket) do
    if socket.assigns.tick_timer, do: Process.cancel_timer(socket.assigns.tick_timer)
    assign(socket, tick_token: nil, tick_timer: nil)
  end

  defp send_after(ms, message) when is_integer(ms) and ms > 0,
    do: Process.send_after(self(), message, ms)

  defp send_after(_ms, _message), do: nil

  defp tick_ms, do: Application.get_env(:kanban, :demo_board_tick_ms, @default_tick_ms)

  defp review_ms,
    do: Application.get_env(:kanban, :demo_board_review_ms, @default_review_ms)

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- The marketing layout gives the page its header and footer. The board
          sits in a .stride-screen scope, as it does on a real board. --%>
    <main>
      <div class="stride-screen flex flex-col gap-5 py-[18px]" data-demo-board>
        <header class="px-4 md:px-7 flex flex-col md:flex-row md:items-end gap-3">
          <div class="flex flex-col gap-1 flex-1 min-w-0">
            <h1 class="m-0 text-[18px] font-semibold tracking-tight" style="color: var(--ink);">
              {gettext("Live demo board")}
            </h1>
            <p class="m-0 text-[12.5px]" style="color: var(--ink-2); text-wrap: pretty;">
              {gettext(
                "A replay of AI agents working a sample board: they claim tasks, run their hooks and move cards to Done. Nothing here is saved."
              )}
            </p>
          </div>
          <.link
            href={~p"/users/register"}
            data-umami-event="get-started-clicked"
            data-umami-event-location="demo"
            class="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-md text-sm font-medium hover:opacity-90 transition-opacity self-start"
            style="background: var(--ink); color: var(--surface);"
            data-demo-cta
          >
            {gettext("Start now")}
            <.icon name="hero-arrow-right" class="w-3 h-3" />
          </.link>
        </header>

        <div class="relative flex flex-col gap-5">
          <.story_message :if={@message} message={@message} />

          <%!-- No board is passed, so each goal pill renders as plain text, not a link. --%>
          <div data-demo-goals>
            <GoalsStrip.goals_strip goals={DemoBoard.goals(@board)} />
          </div>

          <div class="px-4 md:px-7 flex gap-3 overflow-x-auto pb-1">
            <section
              :for={column <- DemoBoard.columns()}
              data-demo-column={column}
              aria-label={DemoBoard.column_name(column)}
              class="flex flex-col flex-1 min-w-[220px] rounded-lg"
              style="background: var(--surface-sunken); border: 1px solid var(--line);"
            >
              <ColumnHeader.column_header
                column={%{name: DemoBoard.column_name(column)}}
                status={column}
                count={DemoBoard.task_count(@board, column)}
              />
              <div class="flex flex-col gap-2 p-2 min-h-[64px]">
                <div
                  :for={card <- DemoBoard.cards_in(@board, column)}
                  data-demo-card={card.identifier}
                >
                  <TaskCard.task_card task={card} column={column} read_only review_pill_in_review />
                </div>
              </div>
            </section>
          </div>
        </div>

        <section class="px-4 md:px-7 flex flex-col gap-2" aria-labelledby="demo-activity-heading">
          <h2
            id="demo-activity-heading"
            class="m-0 text-[12.5px] font-semibold tracking-tight"
            style="color: var(--ink);"
          >
            {gettext("Agent activity")}
          </h2>
          <ol class="m-0 p-0 list-none flex flex-col gap-1.5" aria-live="polite" data-demo-activity>
            <li :if={@events == []} class="text-[12.5px]" style="color: var(--ink-3);">
              {gettext("Waiting for the first agent…")}
            </li>
            <.activity_row :for={step <- @events} step={step} />
          </ol>
        </section>
      </div>
    </main>
    """
  end

  # The story message over the board. It fades out as LiveView removes it;
  # the scrim and card use theme tokens, so it reads in light and dark. The
  # id changes with the message, so each one is a new element.
  #
  # The card is anchored near the top of the board, never centred: the board
  # can change height while a message fades (the upload fills Backlog as the
  # first message goes), and a centred card would jump to the new middle and
  # look like a second message.
  attr :message, :atom, required: true

  defp story_message(%{message: :start_again} = assigns) do
    ~H"""
    <div
      id="demo-message-start_again"
      role="status"
      data-demo-message="start_again"
      class="absolute inset-0 z-10 flex items-start justify-center px-4 pt-6 md:pt-10"
      style="background: color-mix(in oklab, var(--bg) 72%, transparent); backdrop-filter: blur(3px);"
    >
      <%!-- A link back to /demo starts a new view, so the demo begins again
            from the intro without any click binding on this read-only page. --%>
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

  defp story_message(assigns) do
    assigns =
      assigns
      |> assign(:step, message_step(assigns.message))
      |> assign(:total, length(@message_order))
      |> assign(:ms, story_wait(:message))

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
      <div class="demo-message-card" style={"--demo-message-ms: #{@ms}ms;"}>
        <span class="demo-message-timer" aria-hidden="true"></span>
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

  attr :step, :map, required: true

  defp activity_row(assigns) do
    assigns = assign(assigns, :agent, DemoBoard.agent(assigns.step.agent))

    ~H"""
    <li
      class="flex flex-wrap items-center gap-2 text-[12.5px] rounded-md px-2.5 py-1.5"
      style="background: var(--surface); border: 1px solid var(--line); color: var(--ink);"
      data-demo-event={@step.card}
    >
      <Avatar.avatar kind={@agent.kind} name={@agent.name} palette={@agent.palette} size={16} />
      <span class="flex-1 min-w-0">{DemoBoard.describe(@step)}</span>
      <code style="font-family: var(--font-mono); font-size: 11px; color: var(--ink-2);">
        {@step.hook}
      </code>
      <span
        data-demo-result={@step.result}
        style={[
          "font-size: 11px; font-weight: 600; padding: 0 6px; border-radius: 999px;",
          "border: 1px solid var(--line);",
          result_colors(@step.result)
        ]}
      >
        {DemoBoard.result_label(@step.result)}
      </span>
    </li>
    """
  end

  defp result_colors(:passed), do: "background: var(--st-done-soft); color: var(--st-done);"
  defp result_colors(:failed), do: "background: var(--st-blocked-soft); color: var(--st-blocked);"
end
