defmodule Kanban.LiveAgentViewWallDocsTest do
  @moduledoc """
  Pins what the documentation says of the wall at `/agents` (W3345) to
  the wall itself: the labels are read from the rendered page, so one that is
  renamed or added fails here until the user page, the Resources guide and the
  CHANGELOG entry follow, and the modules and functions the moduledocs name must
  exist.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.FinishedToday
  alias Kanban.Agents.LatestActivity
  alias Kanban.Agents.UpNext
  alias KanbanWeb.AgentsLive
  alias KanbanWeb.AgentsLive.Components.Wall
  alias KanbanWeb.AgentsLive.WallState
  alias KanbanWeb.ResourcesLive.HowToData
  alias KanbanWeb.WallTile

  @entry_lead "Watch every claimed task on one wall."
  @idle_lead "Idle agents leave the Agents page after 24 hours."
  @panel_lead "Open an agent's live panel beside the wall."
  @groups_lead "What needs you comes first on the wall."

  @one_layout_lead "The Agents page has one layout."
  @finished_lead "See what was finished today on the wall."
  @goal_lead "A goal whose after-goal step failed shows under Needs you."
  @up_next_lead "See what is up next on the Agents page."
  @wait_lead "See when an agent waits for you."

  # Four tasks ready and one for each reason a task in Ready cannot start.
  @up_next_reasons [
    {:waiting_for, %{identifier: "W9", title: "Another"}},
    :waiting_for_missing,
    :blocked,
    :in_progress,
    :completed,
    {:shares_files, %{identifier: "W9", title: "Another"}}
  ]

  defp up_next do
    row = %{
      id: 1,
      identifier: "W1",
      title: "A task",
      type: :work,
      priority: :high,
      board_id: 1,
      assigned_to: %{name: "Ada", email: nil}
    }

    %{
      board_id: nil,
      ready_count: 4,
      ready: [row],
      blocked_count: 2,
      blocked:
        for(
          {reason, id} <- Enum.with_index(@up_next_reasons, 2),
          do: Map.merge(row, %{id: id, reason: reason})
        ),
      task_ids: MapSet.new(),
      dependencies: MapSet.new()
    }
  end

  # The wall with the card, which only a viewer with a board has.
  defp up_next_wall(assigns \\ []) do
    boards = [%{id: 1, name: "One", user_access: :owner}]
    wall([boards: boards, up_next: up_next()] ++ assigns)
  end

  # Eleven tasks finished today, with one of each ending and one by nobody known.
  defp finished_today do
    for id <- 1..11 do
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        agent: if(id > 1, do: {"Agent One", "1"}),
        person: nil,
        duration_ms: 60_000,
        ending: Enum.at([:approved, :no_review, :waiting], rem(id, 3))
      }
    end
  end

  # The wall with one of everything its title row, cards, buttons and strip show.
  defp wall(assigns \\ []) do
    base = [
      needs_you_tiles: [],
      working_tiles: [],
      groups: [:needs_you, :working],
      needs_you_count: 2,
      reviewable_task_ids: MapSet.new(),
      idle_agents: [%Agent{name: "Agent One", owner_key: "1", status: :idle}],
      older_idle_agents:
        for(n <- 1..4, do: %Agent{name: "Older #{n}", owner_key: "1", status: :idle}),
      finished_today: finished_today(),
      boards: [],
      connected_count: 2,
      fleet_health: %{working: 3, waiting: 1, idle: 1, silent: 1, failed_hook: 1, stuck: 1},
      between_tasks_count: 1,
      stats: %{created_today: 4, claimed_today: 3, completed_today: 2, approved_today: 1},
      latest_activity: []
    ]

    (&Wall.wall/1)
    |> render_component(Keyword.merge(base, assigns))
    |> LazyHTML.from_fragment()
  end

  defp labels(html, selector) do
    found = for node <- LazyHTML.query(html, selector), do: node |> LazyHTML.text() |> squish()
    assert found != [], "the wall renders nothing for #{selector}"
    found
  end

  defp squish(text), do: text |> String.replace(~r/\s+/, " ") |> String.trim()

  defp page_wall_section do
    [_, rest] = "docs/live-agent-view.md" |> File.read!() |> String.split("\n## Wall view\n")
    rest |> String.split("\n## ", parts: 2) |> hd()
  end

  defp guide_step(id, title) do
    {:ok, guide} = HowToData.get_how_to(id)
    Enum.find(guide.steps, &(&1.title == title)).content
  end

  defp changelog_entry(lead \\ @entry_lead) do
    [_, rest] = "CHANGELOG.md" |> File.read!() |> String.split("- **#{lead}**", parts: 2)
    rest |> String.split("\n", parts: 2) |> hd() |> squish()
  end

  # The rendered copy of the entry, with its markup written as the CHANGELOG's.
  defp changelog_html_entry(lead \\ @entry_lead) do
    [_, rest] =
      "priv/changelog/body.html"
      |> File.read!()
      |> String.split("<strong>#{lead}</strong>", parts: 2)

    rest
    |> String.split("</li>", parts: 2)
    |> hd()
    |> String.replace(~r{</?strong>}, "**")
    |> String.replace(~r{</?code>}, "`")
    |> String.replace(~r{</?em>}, "*")
    |> squish()
  end

  defp bold(text) do
    ~r/\*\*([^*]+)\*\*/ |> Regex.scan(text, capture: :all_but_first) |> List.flatten()
  end

  defp moduledoc(module) do
    {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(module)
    doc
  end

  describe "the wall's own labels" do
    test "the user page and the guide name every count and status the wall renders" do
      html = wall()

      rendered =
        labels(html, "[data-wall-stat] > dt") ++
          labels(html, "#agents-status-pills button") ++
          labels(html, "#wall-latest-activity-title")

      for {name, text} <- [
            {"the user page", page_wall_section()},
            {"the guide", guide_step("watching-your-agents", "Opening the Agents Page")}
          ],
          label <- rendered do
        assert label in bold(text), "#{name} does not name #{inspect(label)}"
      end
    end

    test "every text names the two groups and the button of each tile that needs the user" do
      buttons =
        for need <- [:answer, :failure, :silence, :review] do
          [button] = labels(tile(need), "[data-wall-action=panel], [data-wall-action=review]")
          String.trim_trailing(button, " W1")
        end

      assert buttons == ["Check on it", "See the failure", "Check on it", "Review"]

      for {name, text} <- [
            {"the user page", page_wall_section()},
            {"the guide", guide_step("watching-your-agents", "Opening the Agents Page")},
            {"the CHANGELOG", changelog_entry(@groups_lead)}
          ],
          label <- labels(wall(), "[data-wall-group-title]") ++ buttons do
        assert label in bold(text), "#{name} does not name #{inspect(label)}"
      end

      assert changelog_html_entry(@groups_lead) == changelog_entry(@groups_lead)
    end

    test "every text describes the tile of an agent that waits for its user as rendered" do
      words =
        for kind <- [:permission, :question] do
          wait = %{kind: kind, started_at: DateTime.add(DateTime.utc_now(), -250)}
          html = tile(:answer, %{signal: :waiting_for_you, user_wait: wait})
          [light] = labels(html, "[data-signal-light-label]")
          [reason] = labels(html, "[data-user-wait-reason]")
          [hint] = labels(html, "[data-user-wait-hint]")
          {light, reason, hint}
        end

      page = page_wall_section()

      for {light, reason, hint} <- words do
        assert page =~ "*#{hint}*"

        for text <- [
              page,
              guide_step("watching-your-agents", "The Tiles"),
              changelog_entry(@wait_lead)
            ] do
          assert light in bold(text)
          assert reason in bold(text)
          # No text says that Stride knows what was asked.
          assert text =~ "where the agent runs"
          refute text =~ ~r/live view/i
        end
      end

      assert changelog_html_entry(@wait_lead) == changelog_entry(@wait_lead)
    end

    test "every text describes the tile of a goal whose after-goal step failed" do
      goal = %{
        kind: :goal,
        id: 1,
        name: nil,
        owner_key: nil,
        owner_name: nil,
        agent: nil,
        person: nil,
        identifier: "G1",
        title: "A goal",
        board_id: 1,
        attempts: 2,
        last_attempt_at: nil,
        last_hook_outcome: %{hook: "after_goal", state: "failed", attempt: 2}
      }

      html = (&WallTile.tile/1) |> render_component(tile: goal) |> LazyHTML.from_fragment()
      assert labels(html, "[data-wall-action=goal]") == ["Open goal G1"]
      [outcome] = labels(html, "[data-agent-hook-outcome-label]")
      assert page_wall_section() =~ "`#{outcome}`"

      for text <- [
            page_wall_section(),
            guide_step("watching-your-agents", "Opening the Agents Page"),
            changelog_entry(@goal_lead)
          ] do
        assert text =~ "after-goal step failed" or text =~ "`after_goal` hook then fails"
        assert text =~ "until a later attempt succeeds"

        for label <- ["Open goal", "Needs you", "All", "Failed hook"],
            do: assert(label in bold(text))
      end

      assert changelog_html_entry(@goal_lead) == changelog_entry(@goal_lead)
    end

    # A tile that needs the user, whose review the viewer may decide.
    defp tile(need, attrs \\ %{}) do
      tile = %{
        kind: :task,
        group: :needs_you,
        need: need,
        id: 1,
        name: "Agent One",
        owner_key: "1",
        owner_name: nil,
        via: nil,
        identifier: "W1",
        title: "A task",
        column: :review,
        goal_target: nil,
        step: nil,
        step_started_at: nil,
        waiting_since: nil,
        live_reporting: true,
        steps: [],
        last_hook_outcome: nil,
        failed: false,
        stuck: false,
        signal: nil,
        last_signal_at: nil,
        user_wait: nil
      }

      (&WallTile.tile/1)
      |> render_component(tile: Map.merge(tile, attrs), reviewable?: true)
      |> LazyHTML.from_fragment()
    end

    test "the user page names the heading, the board menu and the Today card" do
      html = wall()
      bold = bold(page_wall_section())

      for selector <- ["h1", "#agents-filter-board option", "#wall-today-label"],
          label <- labels(html, selector) do
        assert label in bold, "the user page does not name #{inspect(label)}"
      end
    end

    test "the CHANGELOG entry and its rendered copy bold only labels the wall renders" do
      html = wall()

      fleet = labels(html, "[data-wall-fleet] dt") -- ["Stuck"]
      title = labels(html, "#wall-latest-activity-title")

      assert changelog_entry() |> bold() |> Enum.sort() == Enum.sort(fleet ++ title)
      assert changelog_html_entry() == changelog_entry()
    end

    test "the user page quotes the counts' captions and the empty lines as rendered" do
      section = page_wall_section()
      text = wall() |> LazyHTML.text() |> squish()

      for quoted <- [
            "of which 1 between tasks",
            "2 connected",
            "No activity yet."
          ] do
        assert section =~ "*#{quoted}*"
        assert text =~ quoted
      end

      empty = [groups: []] |> wall() |> LazyHTML.text() |> squish()
      assert section =~ "*No task is claimed right now.*"
      assert empty =~ "No task is claimed right now."

      minutes = Agents.signal_thresholds().silent_minutes
      assert text =~ "over #{minutes} min"
      assert section =~ "#{minutes} minutes by default"
    end

    test "the user page, the guide and the CHANGELOG quote the folded line as rendered" do
      [line] = labels(wall(), "#wall-idle-older-toggle")
      assert line == "Show 4 not seen in #{Agents.idle_hours()} hours"

      for text <- [
            page_wall_section(),
            guide_step("watching-your-agents", "Opening the Agents Page"),
            changelog_entry(@idle_lead)
          ] do
        assert text =~ "*#{line}*"
      end

      assert changelog_html_entry(@idle_lead) == changelog_entry(@idle_lead)
      assert changelog_entry(@idle_lead) =~ "`idle_hours` (#{Agents.idle_hours()})"

      assert guide_step("watch-your-agents-work", "Opening an Agent's Live Panel") =~
               "the idle agents of the last #{Agents.idle_hours()} hours"
    end

    test "the user page, the guide and the CHANGELOG describe Finished today as rendered" do
      html = wall()
      [button] = labels(html, "#wall-finished-today-toggle")
      endings = html |> labels("[data-finished-ending]") |> Enum.uniq()
      assert Enum.sort(endings) == ["Approved", "No review needed", "Waiting for review"]

      for {name, text} <- [
            {"the user page", page_wall_section()},
            {"the guide", guide_step("watching-your-agents", "Opening the Agents Page")},
            {"the CHANGELOG", changelog_entry(@finished_lead)}
          ] do
        for label <- labels(html, "#wall-finished-today-title") ++ endings do
          assert label in bold(text), "#{name} does not name #{inspect(label)}"
        end

        assert text =~ "*#{button}*"
        assert text =~ "newest #{FinishedToday.limit()} show"
      end

      assert page_wall_section() =~ "*A person*"
      assert hd(labels(html, "[data-finished-by]")) == "Completed by A person"

      empty = [finished_today: []] |> wall() |> labels("[data-finished-today-empty]")
      assert page_wall_section() =~ "*#{hd(empty)}*"

      assert guide_step("watch-your-agents-work", "Opening an Agent's Live Panel") =~
               "**Finished today**"

      assert changelog_html_entry(@finished_lead) == changelog_entry(@finished_lead)
    end

    test "the user page, the guide and the CHANGELOG describe Up next as rendered" do
      html = up_next_wall(fleet_health: %{idle_fleet() | working: 0})
      page = page_wall_section()

      for {name, text} <- [
            {"the user page", page},
            {"the guide", guide_step("watching-your-agents", "Opening the Agents Page")},
            {"the CHANGELOG", changelog_entry(@up_next_lead)}
          ] do
        [title] = labels(html, "#wall-up-next-title")
        assert title in bold(text), "#{name} does not name #{inspect(title)}"
        [nobody] = labels(html, "[data-up-next-nobody]")
        assert text =~ "*#{nobody}*"
        assert text =~ "the next #{UpNext.limit()} in the order agents take them"
      end

      for selector <- ["#wall-up-next-ready", "#wall-up-next-blocked"],
          [quoted] = labels(html, selector),
          do: assert(page =~ "*#{quoted}*")

      # Each reason, without the task it names.
      for reason <- labels(html, "[data-up-next-reason]"),
          part <- String.split(reason, ~r/ W9 Another(, )?/, trim: true),
          do: assert(page =~ "*#{part}*", "the user page does not give #{inspect(part)}")

      for blocked <- [0, 1] do
        none = %{up_next() | ready_count: 0, blocked_count: blocked}
        [quoted] = labels(up_next_wall(up_next: none), "[data-up-next-none]")
        assert page =~ "*#{quoted}*"
      end

      assert changelog_html_entry(@up_next_lead) == changelog_entry(@up_next_lead)
    end

    defp idle_fleet,
      do: %{working: 0, waiting: 1, idle: 1, silent: 0, failed_hook: 0, stuck: 0}

    test "every text says where selecting an agent opens its panel and how it closes" do
      for text <- [
            page_wall_section(),
            guide_step("watching-your-agents", "Opening the Agents Page"),
            guide_step("watch-your-agents-work", "Opening an Agent's Live Panel"),
            changelog_entry(@panel_lead)
          ] do
        assert text =~ "at the right of the tiles, in place of"
        assert text =~ "opens the agent's own page"
        assert "Close" in bold(text)
      end

      assert changelog_html_entry(@panel_lead) == changelog_entry(@panel_lead)
    end

    # The page has one view since W3362, so no text may offer another.
    test "the user page describes no roster, feed or toggle" do
      page = File.read!("docs/live-agent-view.md")

      refute page =~ ~r/roster|toggle|\bthe feed\b|\*\*Clear\*\*|view=/i
      assert page_wall_section() =~ "`?board_id=…&status=…`"
    end

    test "the CHANGELOG says the page has one layout, as its rendered copy does" do
      entry = changelog_entry(@one_layout_lead)

      assert entry =~ "`/agents` always opens the wall"
      assert entry =~ "`GET /api/me/agents`"
      assert changelog_html_entry(@one_layout_lead) == entry
    end

    test "every text gives the length of the latest activity as the list caps it" do
      for text <- [
            page_wall_section(),
            guide_step("watching-your-agents", "Opening the Agents Page"),
            changelog_entry(),
            changelog_html_entry()
          ] do
        assert text =~ "the last #{LatestActivity.limit()} "
      end
    end
  end

  describe "the moduledocs of Wall, WallState and AgentsLive" do
    test "AgentsLive names every component of the page" do
      doc = moduledoc(AgentsLive)

      # The target page's dialogs live there too (W3183), but are not on this page.
      files =
        "lib/kanban_web/live/agents_live/components/*.ex"
        |> Path.wildcard()
        |> Enum.reject(&(Path.basename(&1) == "intervention_dialogs.ex"))

      assert files != []

      for file <- files do
        component = file |> Path.basename(".ex") |> Macro.camelize()
        assert doc =~ "`Components.#{component}`", "AgentsLive does not name #{component}"
      end
    end

    test "Wall names the part behind each section it renders" do
      html = up_next_wall()
      doc = moduledoc(Wall)

      for {selector, part} <- [
            {"[data-wall-stats]", "KanbanWeb.AgentsLive.Components.WallStats"},
            {"#agents-status-pills", "KanbanWeb.AgentsLive.Components.StatusPills"},
            {"#wall-grid", "KanbanWeb.WallTile"},
            {"[data-wall-idle]", "KanbanWeb.AgentsLive.Components.IdleStrip"},
            {"[data-wall-finished-today]", "KanbanWeb.AgentsLive.Components.FinishedToday"},
            {"[data-wall-up-next]", "KanbanWeb.AgentsLive.Components.UpNext"},
            {"[data-wall-latest-activity]", "KanbanWeb.AgentsLive.Components.LatestActivity"}
          ] do
        assert html |> LazyHTML.query(selector) |> Enum.count() == 1
        assert doc =~ "`#{part}`", "Wall does not name #{part}"
      end
    end

    test "every module and function the three name exists" do
      for module <- [Wall, WallState, AgentsLive] do
        references =
          Regex.scan(
            ~r/`(Kanban(?:Web)?(?:\.[A-Z]\w*)+)(?:\.([a-z]\w*[?!]?)\/(\d+))?`/,
            moduledoc(module),
            capture: :all_but_first
          )

        assert references != []
        Enum.each(references, &assert_exists(module, &1))
      end
    end

    defp assert_exists(module, [name | function]) do
      # Found by name among the app's modules, so no atom is made from the text.
      named = :kanban |> Application.spec(:modules) |> Enum.find(&(inspect(&1) == name))
      assert named, "#{inspect(module)} names #{name}, which does not exist"

      with [function, arity] <- function do
        exported = for {fun, arity} <- named.__info__(:functions), do: "#{fun}/#{arity}"

        assert "#{function}/#{arity}" in exported,
               "#{inspect(module)} names #{name}.#{function}/#{arity}, which does not exist"
      end
    end
  end
end
