defmodule Kanban.LiveAgentViewDocsTest do
  @moduledoc """
  Pins the live agent view documentation (W3293): the user page
  `docs/live-agent-view.md`, the Resources guide *Watch Your Agents Work*
  and the CHANGELOG entry.

  The three must agree with each other and with the panel: every bold label
  is a string the panel renders, they all give the retention period and the
  hook result file, all of them explain the panel's three actions (W3310), and
  the two workflow guides no longer say the plugin does not send step events.
  What they say of the wall is in `Kanban.LiveAgentViewWallDocsTest`.
  """
  use ExUnit.Case, async: true

  alias Kanban.AgentFollows
  alias Kanban.Notifications.Preference
  alias Kanban.Notifications.Preferences
  alias Kanban.Notifications.PushSettings
  alias Kanban.Tasks.CommentPolicy
  alias KanbanWeb.ResourcesLive.HowToData

  @page "docs/live-agent-view.md"
  @guide_id "watch-your-agents-work"
  @hook_file ".stride/.hook-result-<hook>.json"
  @entry_lead "**The live agent view is explained.**"

  # Where each bold label of the page and the guide is rendered: the panel and
  # its parts, the wall and its parts, the board menu and the sidebar.
  @label_sources [
    "lib/kanban_web/components/live_agent_panel.ex",
    "lib/kanban_web/components/live_agent_panel/actions.ex",
    "lib/kanban_web/components/live_agent_panel/apps_section.ex",
    "lib/kanban_web/components/live_agent_panel/follow_toggle.ex",
    "lib/kanban_web/components/step_tracker.ex",
    "lib/kanban_web/components/hooks_list.ex",
    "lib/kanban_web/components/signal_light.ex",
    "lib/kanban_web/components/activity_log.ex",
    "lib/kanban_web/live/agents_live/components/board_menu.ex",
    "lib/kanban_web/live/agents_live/components/wall.ex",
    "lib/kanban_web/live/agents_live/components/wall_stats.ex",
    "lib/kanban_web/live/agents_live/components/status_pills.ex",
    "lib/kanban_web/live/agents_live/components/idle_strip.ex",
    "lib/kanban_web/live/agents_live/components/finished_today.ex",
    "lib/kanban_web/live/agents_live/components/up_next.ex",
    "lib/kanban_web/live/agents_live/components/latest_activity.ex",
    "lib/kanban_web/components/wall_tile.ex",
    "lib/kanban_web/components/user_wait_line.ex",
    "lib/kanban_web/components/agent_step_chip.ex",
    "lib/kanban_web/components/side_nav.ex"
  ]

  # Sentences the page quotes from the panel, with the string that renders them.
  @quoted_messages [
    {"Agent activity not found", "Agent activity not found"},
    {"Loading the agent's activity…", "Loading the agent's activity…"},
    {"No steps recorded yet.", "No steps recorded yet."},
    {"No hooks have run yet.", "No hooks have run yet."},
    {"No activity yet.", "No activity yet."},
    {"No task has been completed today.", "No task has been completed today."},
    {"No task is claimed right now.", "No task is claimed right now."},
    {"Your plan doesn't include the Stride apps, so they show nothing for this agent.",
     "Your plan doesn't include the Stride apps, so they show nothing for this agent."},
    {"The Stride apps don't list this agent.", "The Stride apps don't list this agent."},
    {"The hook's output stays on the agent's machine, in",
     "The hook's output stays on the agent's machine, in %{path}."}
  ]

  @actions_lead "Release, comment on and follow from the live agent panel."

  defp page, do: File.read!(@page)

  defp guide do
    {:ok, guide} = HowToData.get_how_to(@guide_id)
    guide
  end

  defp guide_text, do: Enum.map_join(guide().steps, "\n\n", & &1.content)

  defp guide_step(title), do: Enum.find(guide().steps, &(&1.title == title)).content

  defp watching_step do
    {:ok, watching} = HowToData.get_how_to("watching-your-agents")
    Enum.find(watching.steps, &(&1.title == "Looking at One Agent"))
  end

  # The text from one heading of the page to the next heading.
  defp page_section(heading) do
    [_, rest] = String.split(page(), "\n" <> heading, parts: 2)
    rest |> String.split(~r/\n##+ /, parts: 2) |> hd()
  end

  # Every text that explains the actions, with how each marks a bold label.
  defp action_texts do
    markdown = &"**#{&1}**"

    [
      {@page, page_section("## Actions\n"), markdown},
      {"the guide", guide_step("Acting on an Agent's Work"), markdown},
      {"the CHANGELOG entry", actions_entry(), markdown},
      {"the changelog page", actions_html_entry(), &"<strong>#{&1}</strong>"}
    ]
  end

  defp changelog_entry, do: changelog_entry(@entry_lead)
  defp actions_entry, do: changelog_entry("**#{@actions_lead}**")

  defp changelog_entry(lead) do
    [_, rest] = "CHANGELOG.md" |> File.read!() |> String.split("## [Unreleased]\n", parts: 2)
    unreleased = rest |> String.split(~r/\n## \[/, parts: 2) |> hd()
    [_, entry] = String.split(unreleased, "- " <> lead, parts: 2)
    "- " <> lead <> (entry |> String.split(~r/\n- \*\*/, parts: 2) |> hd())
  end

  defp changelog_html_entry, do: changelog_html_entry("The live agent view is explained.")
  defp actions_html_entry, do: changelog_html_entry(@actions_lead)

  defp changelog_html_entry(lead) do
    [_, rest] =
      "priv/changelog/body.html" |> File.read!() |> String.split("[Unreleased]", parts: 2)

    unreleased =
      rest |> String.split("<section", parts: 2) |> hd() |> String.replace(~r/\s+/, " ")

    [_, entry] = String.split(unreleased, "<strong>#{lead}</strong>", parts: 2)
    entry |> String.split("</li>", parts: 2) |> hd()
  end

  defp bold_labels(text) do
    ~r/\*\*([^*]+)\*\*/
    |> Regex.scan(text, capture: :all_but_first)
    |> List.flatten()
    |> Enum.uniq()
  end

  defp sources, do: Enum.map_join(@label_sources, "\n", &File.read!/1)

  describe "the Resources guide" do
    test "has the pinned title, tags, steps and no screenshot" do
      guide = guide()

      assert guide.title == "Watch Your Agents Work"
      assert guide.tags == ["monitoring"]
      assert guide.content_type == "guide"

      assert Enum.map(guide.steps, & &1.title) == [
               "Opening an Agent's Live Panel",
               "Following the Steps",
               "Reading the Hooks",
               "When an Agent Is Failed or Stuck",
               "Acting on an Agent's Work"
             ]

      assert Enum.all?(guide.steps, &is_nil(&1.image))
      assert String.length(guide.description) <= 160
    end

    test "sits after Watching Your Agents and joins no other guide's chain" do
      {:ok, watching} = HowToData.get_how_to("watching-your-agents")
      {prev, next} = HowToData.get_navigation(guide())

      assert prev.id == "watching-your-agents"
      assert next.id == "staying-informed-with-notifications"
      assert "monitoring" in next.tags

      # Watching Your Agents still ends the ai-agents chain.
      {watching_prev, watching_next} = HowToData.get_navigation(watching)
      assert watching_prev.id == "writing-tasks-for-ai"
      assert watching_next == nil

      ai_agents = for how_to <- HowToData.all_how_tos(), "ai-agents" in how_to.tags, do: how_to.id
      refute @guide_id in ai_agents
    end

    test "links to Watching Your Agents and is linked back from it" do
      [first | _] = guide().steps
      assert first.content =~ "(/resources/watching-your-agents)"

      assert watching_step().content =~
               "[Watch Your Agents Work](/resources/watch-your-agents-work)"
    end

    test "says where the hook's output stays and the live panel's entry points" do
      text = guide_text()

      assert text =~
               "The hook's output stays on the agent's machine, in a file named `.stride/.hook-result-`"

      assert text =~ "`.stride/.hook-result-after_doing.json`"
      assert text =~ "Stride doesn't store it."
      refute text =~ "never receives"
      refute text =~ "<hook>", "a guide step may not hold raw HTML"
      assert text =~ "`mix credo --strict`"
      assert text =~ "`docs/live-agent-view.md`"
      refute text =~ "](docs/"
    end

    test "Looking at One Agent adds the task card, replay, older plugin and retention" do
      content = watching_step().content

      for phrase <- [
            "**Open task**",
            "**Open goal**",
            "read-only replay",
            "older plugin",
            "30 days"
          ] do
        assert content =~ phrase, "Looking at One Agent lost #{phrase}"
      end

      assert content =~ "`.stride/.hook-result-after_doing.json`"
    end
  end

  describe "every bold label is a string the panel renders" do
    test "the guide and the page use labels the components have" do
      sources = sources()

      for {name, text} <- [{"the guide", guide_text()}, {@page, page()}] do
        labels = bold_labels(text)
        assert labels != [], "#{name} has no bold label"

        for label <- labels do
          assert sources =~ ~r/gettext\((?:"[^"]*",\s*)?"#{Regex.escape(label)}"/,
                 "#{name} bolds #{inspect(label)}, which no component renders"
        end
      end
    end

    test "both use the main labels of the panel" do
      for text <- [guide_text(), page()] do
        labels = bold_labels(text)

        for label <-
              ~w(Steps Hooks Done Running Skipped Failed Passed) ++ ["Not reached", "Timed out"] do
          assert label in labels, "a text no longer names #{label}"
        end
      end

      for label <- ["Open details", "Earlier today", "As the apps see it", "Close"] do
        assert label in bold_labels(page())
        assert label in bold_labels(guide_text())
      end
    end

    test "the page quotes the panel's messages as rendered" do
      page = page()
      sources = sources() <> File.read!("lib/kanban_web/live/agents_live/live.ex")

      for {quoted, rendered} <- @quoted_messages do
        assert page =~ quoted, "#{@page} lost #{inspect(quoted)}"
        assert sources =~ ~s|gettext("#{rendered}"|, "no component renders #{inspect(rendered)}"
      end
    end

    test "the Steps section lists the hooks between the steps, as the tracker orders them" do
      [_, steps] = String.split(page(), "## Steps\n", parts: 2)
      steps = steps |> String.split("\n## ", parts: 2) |> hd()

      order =
        ["Claim", "before_doing", "Explore", "Plan", "Implement", "Review", "after_doing"] ++
          ["Complete", "before_review", "Review gate", "after_review"]

      positions = Enum.map(order, &(steps |> :binary.match(&1) |> elem(0)))
      assert positions == Enum.sort(positions), "the Steps section lists steps out of order"

      assert steps =~ "**Review gate** shows only for a task that needs review."
      assert steps =~ "`after_review` shows only once it has been reported"
      assert guide_text() =~ "**Review gate** shows only for a task that needs review."

      events = File.read!("lib/kanban/agent_activity/activity_event.ex")

      assert events =~
               ~s|@steps ~w(claim before_doing explorer planner implementation reviewer after_doing complete before_review review_gate after_review)|

      assert File.read!("lib/kanban/agent_activity/steps.ex") =~
               "@review_steps ~w(review_gate after_review)"

      guide_steps = guide_step("Following the Steps")
      assert guide_steps =~ "The hooks appear between the steps, each showing its latest attempt."
    end

    test "the page gives the step and hook names the tracker and the list render" do
      page = page()
      tracker = File.read!("lib/kanban_web/components/step_tracker.ex")
      events = File.read!("lib/kanban/agent_activity/activity_event.ex")

      for step <- ~w(claim explorer planner implementation reviewer complete review_gate) do
        assert tracker =~ ~s|def step_label("#{step}")|
      end

      for hook <- ~w(before_doing after_doing before_review after_review) do
        assert page =~ "`#{hook}`"
        assert events =~ ~r/@hook_steps ~w\([^)]*\b#{hook}\b/
      end
    end
  end

  describe "retention and the hook result file" do
    test "the page, the guide and the CHANGELOG entry all say 30 days and the file" do
      config = File.read!("config/config.exs")

      assert [_, days] =
               Regex.run(~r/Kanban\.AgentActivity\.Retention, retention_days: (\d+)/, config)

      assert days == "30"

      html = changelog_html_entry()

      for {name, text} <- [
            {@page, page()},
            {"the guide", guide_text()},
            {"the CHANGELOG entry", changelog_entry()},
            {"the changelog page", html}
          ] do
        assert text =~ "#{days} days", "#{name} does not say #{days} days"
        assert text =~ ".stride/.hook-result-", "#{name} does not name the hook result file"
      end

      assert page() =~ @hook_file
      assert changelog_entry() =~ "`#{@hook_file}`"
      assert html =~ "<code>.stride/.hook-result-&lt;hook&gt;.json</code>"
    end

    test "the page says the output is never sent and stays in the file on the machine" do
      page = page()

      assert page =~ "has no field for a hook's `stdout`, `stderr` or `output`"
      assert page =~ "It holds the result, how long the hook took and what its commands printed"
    end
  end

  describe "what the panel shows and when it closes" do
    test "the page and the guide say where the Implement time comes from" do
      guide = guide_text()

      assert page() =~ "The time it shows is worked out from those two, not sent by the agent."

      assert guide =~
               "its time runs from the end of the step before it to the start of the next one"

      refute page() =~ "no time of its own"
      refute guide =~ "no time of its own"
    end

    test "the page gives 200 characters as a limit, since a longer report is refused, not cut" do
      assert page() =~ "is at most 200 characters long"
      assert page() =~ "the text is at most 200 characters long"
      refute page() =~ ~r/(cut|shortened) to 200/
    end

    test "the guide says a hook an agent reports itself gets a row" do
      assert guide_text() =~ "or when an agent reports them itself"
    end

    test "the page says losing one board closes the panel only when no board is left" do
      assert page() =~ "the agent's own page drops that board at once"
      assert page() =~ "If you can see none of the agent's other boards, it closes"
    end

    test "the page gives the real times of a lost board and of a read that failed (D522)" do
      assert page() =~ "about a quarter of a second later"
      assert page() =~ "2 to 3 seconds after the first failure"
      assert page() =~ "up to 60 to 90 seconds"
      assert page() =~ "An agent you select before then opens no panel"
    end
  end

  describe "the three actions" do
    test "the page, the guide and both changelogs name all three and who may use each" do
      for {name, text, bold} <- action_texts() do
        for action <- ["Release task", "Comment on task", "Follow"] do
          assert text =~ bold.(action), "#{name} does not name #{action}"
        end

        assert text =~ "read-only members included", "#{name} does not say who may comment"

        assert text =~ ~r/board owner|owner of the task's board/,
               "#{name} does not say who may release"
      end

      actions = File.read!("lib/kanban_web/components/live_agent_panel/actions.ex")
      assert actions =~ "MapSet.member?(owner_board_ids, task.board_id)"

      for access <- [:owner, :modify, :read_only] do
        assert CommentPolicy.allowed?(%{user_id: 1, access: access}, :comment)
      end
    end

    test "they promise push for every follow notification but a completed task" do
      pushes = Preference.follow_event_types() -- [:agent_task_completed]
      assert pushes -- PushSettings.push_events() == []
      refute Enum.any?(pushes, &PushSettings.default_push?/1)
      assert :agent_task_completed in PushSettings.never_push_events()

      section = page_section("### Follow\n")
      assert section =~ "A failed hook and **Silent** can push to the Stride apps too."
      assert section =~ "A completed task does not push."

      assert guide_step("Acting on an Agent's Work") =~
               "A waiting agent, a failed hook and **Silent** can push to the Stride apps too, " <>
                 "once you turn on their push switches there."

      for text <- [actions_entry(), actions_html_entry()] do
        assert text =~ "a completed task does not push"
      end
    end

    test "the app guide says which apps change the hook failed and agent silent pushes" do
      guide = "docs/mobile-apps.md" |> File.read!() |> String.replace(~r/\s+/, " ")

      assert guide =~
               "**Hook failed** and **Agent silent** in the iPhone and iPad app's Settings, " <>
                 "start off for everyone"

      assert guide =~
               "The Android app and version 1.0 on an iPhone have no switch for them, and " <>
                 "nothing you choose there changes them"

      assert guide =~ "they still push after you choose **Decisions only** there"
      refute guide =~ "only in that column on the web"
    end

    test "none of them calls a comment a message to the agent" do
      assert page_section("### Comment on task\n") =~ "A comment is not a message to the agent."
      assert guide_step("Acting on an Agent's Work") =~ "It is not a message to the agent"

      for text <- [actions_entry(), actions_html_entry()] do
        assert text =~ "an agent sees them only when its workflow reads comments"
      end
    end

    test "the page gives the release's wording, codes and audit entry as built" do
      release = page_section("### Release task\n")
      notice = "The task goes back to Ready and the agent is told to stop on its next signal."

      assert release =~ "*#{notice}*"
      assert sources() =~ ~s|gettext("#{notice}")|

      activity = File.read!("lib/kanban/agent_activity.ex")

      for code <- ["claim_released", "not_claim_holder"] do
        assert release =~ "`#{code}`"
        assert activity =~ "{:error, :#{code}}"
      end

      assert release =~
               "When you release a claim that belongs to another member, Stride writes an entry in the audit log"
    end

    # follow_action_test.exs and follow_events_test.exs hold the behaviour.
    test "the page and the guide say when Follow is refused and which failures it misses" do
      follow = page_section("### Follow\n")
      guide = guide_step("Acting on an Agent's Work")

      assert follow =~ "Stride refuses it and says so"
      assert follow =~ "a failure the agent does not report"
      assert follow =~ "the light says **Failed** rather than **Silent**"
      assert guide =~ "Stride can't follow one with no work you can see"

      for text <- [guide, actions_entry(), actions_html_entry()] do
        assert text =~ "reports a failed hook"
      end
    end

    test "the page gives the follow cap, the sweep and the email defaults as configured" do
      follow = page_section("### Follow\n")

      assert follow =~ "up to #{AgentFollows.max_follows()} agents"
      assert follow =~ "Stride looks every five minutes"

      assert File.read!("config/config.exs") =~
               ~s|{"*/5 * * * *", Kanban.Notifications.AgentSilentWorker}|

      assert follow =~
               "Email starts on for a failed hook, for **Silent** and for a waiting agent, and off for a completed task."

      email = &Preferences.default_preference(&1).email
      assert email.(:agent_hook_failed) and email.(:agent_silent) and email.(:agent_waiting)
      refute email.(:agent_task_completed)
    end
  end

  describe "the back link and the return to Doing" do
    test "the page names the back link on the agent's page and on a replay" do
      assert page() |> String.split("← **Agents**") |> length() == 3
      assert File.read!("lib/kanban_web/live/agents_live/live.ex") =~ "data-agent-live-back"
    end

    test "the page says silence counts from the return to Doing" do
      assert page() =~ "its agent gets the same 30 minutes from that move before it is **Silent**"
    end
  end

  describe "the plugin and the workflow guides" do
    test "the page says the plugin reports only after_doing and before_review" do
      page = page()

      assert page =~
               "reports the `after_doing` hook, and the `before_review` hook for a task that needs review"

      assert page =~ "It does not report `before_doing` or `after_review`"
      assert page =~ "| 1.97.0 |"
      assert page =~ "| 1.99.0 |"
    end

    test "the guides and their /docs copies no longer say the plugin does not send step events" do
      for path <- [
            "docs/AI-WORKFLOW.md",
            "docs/AGENT-HOOK-EXECUTION-GUIDE.md",
            "priv/docs/AI-WORKFLOW.md",
            "priv/docs/AGENT-HOOK-EXECUTION-GUIDE.md"
          ] do
        doc = File.read!(path)

        for stale <- [
              "does not send step events yet",
              "does not send them yet",
              "planned to send",
              "A plugin release that sends hook outcomes is still to come"
            ] do
          refute doc =~ stale, "#{path} still says #{inspect(stale)}"
        end

        assert doc =~ "(live-agent-view.md)", "#{path} does not link the live agent view"
      end

      hook_guide = File.read!("docs/AGENT-HOOK-EXECUTION-GUIDE.md")
      assert hook_guide =~ "from version 1.97.0 (hook outcomes from version 1.99.0)"
      assert hook_guide =~ "`.stride/.hook-result-<hook>.json`"
    end

    test "docs/README.md lists the page and not its design" do
      readme = File.read!("docs/README.md")

      assert readme =~ "[The Live Agent View](live-agent-view.md) — "
      refute readme =~ "LIVE-AGENT-VIEW-DESIGN"
    end
  end
end
