defmodule KanbanWeb.LiveAgentPanelTest do
  use ExUnit.Case, async: true
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Steps.Step
  alias KanbanWeb.AgentKey
  alias KanbanWeb.LiveAgentPanel

  @now ~U[2026-12-18 12:00:00.000000Z]
  @locales ~w(de en es fr ja pt zh)
  @open MapSet.new(["apps"])

  defp render(panel, opts \\ []) do
    assigns = Keyword.merge([panel: panel, now: @now], opts)

    (&LiveAgentPanel.live_agent_panel/1)
    |> render_component(assigns)
    |> LazyHTML.from_fragment()
  end

  defp panel(attrs \\ []) do
    Map.merge(
      %{
        header: header(),
        following: false,
        cards: [card()],
        last_completed: nil,
        earlier_today: []
      },
      Map.new(attrs)
    )
  end

  defp header(attrs \\ []) do
    Map.merge(
      %{
        name: "Claude Code",
        owner_key: "7",
        owner: %{id: 7, name: "Ada Lovelace", email: "ada@example.com"},
        plugin: "stride",
        plugin_version: "1.98.0",
        last_signal_at: ago(4),
        last_active_at: ~N[2026-12-18 11:59:00],
        status: :working,
        stuck: false,
        failed: false,
        signal: nil,
        via: [],
        between_tasks: [],
        today: 3,
        last_7d: 14,
        success_rate: 0.875
      },
      Map.new(attrs)
    )
  end

  defp card(task \\ [], attrs \\ []) do
    Map.merge(
      %{
        task:
          Map.merge(
            %{
              id: 2519,
              board_id: 55,
              identifier: "W2519",
              title: "Add the roster card",
              column: "Doing",
              complexity: :medium,
              key_file_count: 6,
              needs_review: false,
              claimed_at: ago(22 * 60),
              claim_expires_at: from_now(58 * 60),
              completed_at: nil
            },
            Map.new(task)
          ),
        goal: %{id: 490, board_id: 56, identifier: "G490", title: "Ship it"},
        target: %{id: 12, name: "Q4 Launch", status: :at_risk},
        via: nil,
        steps: [%Step{name: "claim", status: :done, duration_ms: 4_000}],
        hooks: [],
        log: [],
        source: :events,
        live_reporting: true,
        waiting_since: nil,
        failed: false,
        user_wait: nil
      },
      Map.new(attrs)
    )
  end

  describe "totals" do
    @totals "[data-live-panel-totals]"

    test "The panel header shows the agent's today, last_7d and success_rate" do
      assert text(render(panel()), @totals) ==
               "Completed today: 3 · Last 7 days: 14 · Success rate: 88%"
    end

    test "shows no success rate until a task was reviewed, which is not a rate of 0%" do
      none = render(panel(header: header(today: 0, last_7d: 0, success_rate: nil)))
      assert text(none, @totals) == "Completed today: 0 · Last 7 days: 0"

      all_rejected = render(panel(header: header(success_rate: 0.0)))
      assert text(all_rejected, @totals) =~ "Success rate: 0%"
    end

    test "are translated, with their numbers, in every locale" do
      texts =
        for locale <- @locales do
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            text(render(panel()), @totals)
          end)
        end

      assert texts |> Enum.uniq() |> length() == length(@locales)

      for text <- texts, number <- ~w(3 14 88) do
        assert text =~ number
        refute text =~ "%{"
      end
    end
  end

  test "show_apps leaves the apps section out, and it is there by default" do
    assert count(render(panel()), "[data-live-panel-apps]") == 1
    assert count(render(panel(), show_apps: false), "[data-live-panel-apps]") == 0
  end

  defp expiring(at, attrs \\ []), do: panel(cards: [card([claim_expires_at: at], attrs)])

  defp earlier(attrs) do
    Map.merge(
      %{
        id: 2514,
        identifier: "W2514",
        title: "Earlier work",
        claimed_at: ago(3 * 3600),
        completed_at: ~U[2026-12-18 09:58:00.000000Z],
        time_spent_minutes: 47
      },
      Map.new(attrs)
    )
  end

  defp ago(seconds), do: DateTime.add(@now, -seconds)
  defp from_now(seconds), do: DateTime.add(@now, seconds)

  defp texts(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp text(html, selector), do: html |> texts(selector) |> Enum.join(" ")
  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()
  defp attribute(html, selector, name), do: html |> LazyHTML.query(selector) |> attrs(name)
  defp attrs(nodes, name), do: LazyHTML.attribute(nodes, name)

  defp in_locale(locale, fun), do: Gettext.with_locale(KanbanWeb.Gettext, locale, fun)

  defp expiry(at), do: at |> expiring() |> render() |> text("[data-live-panel-expiry]")

  describe "header" do
    test "LiveAgentPanel renders the header with plugin and version" do
      html = render(panel(cards: [card(), card(id: 2, identifier: "W2")]))

      assert text(html, "h2") == "Claude Code"

      assert text(html, "[data-live-panel-about]") ==
               "owner Ada Lovelace · plugin stride 1.98.0 · 2 tasks held"

      assert text(html, "[data-live-panel-signal]") == "Last signal 11:59 AM (just now)"

      assert attribute(html, "[data-live-panel-signal] time", "datetime") == [
               "2026-12-18T11:59:56.000000Z"
             ]
    end

    test "counts one held task in the singular" do
      assert panel() |> render() |> text("[data-live-panel-about]") =~ "1 task held"
    end

    test "Following in German fits the header, whose parts wrap on a narrow screen" do
      html = in_locale("de", fn -> render(panel(following: true), show_live_link: true) end)

      assert text(html, "#follow-agent-button") == "Gefolgt"

      # The header, and in it the row that holds the toggle and the page link.
      for row <- ["header", "header > div:has([data-live-panel-follow])"] do
        assert [style] = attribute(html, row, "style")
        assert style =~ "flex-wrap: wrap"
      end

      for shrinks <- [
            "header > div:has([data-live-panel-follow])",
            "[data-live-panel-follow]"
          ] do
        assert [style] = attribute(html, shrinks, "style")
        assert style =~ "min-width: 0"
      end

      # The long link is free to break onto more lines.
      assert [link] = attribute(html, "[data-live-panel-follow-preferences]", "style")
      refute link =~ "nowrap"
    end

    test "LiveAgentPanel renders no version when the client field is absent" do
      html = render(panel(header: header(plugin: nil, plugin_version: nil)))
      assert text(html, "[data-live-panel-about]") == "owner Ada Lovelace · 1 task held"
    end

    test "names a plugin that sent no version without a gap for it" do
      html = render(panel(header: header(plugin_version: nil)))

      assert text(html, "[data-live-panel-about]") ==
               "owner Ada Lovelace · plugin stride · 1 task held"
    end

    test "falls back to the owner's email, and shows no owner when there is none" do
      for {owner, shown} <- [
            {%{id: 7, name: nil, email: "ada@example.com"}, "owner ada@example.com · "},
            {%{id: 7, name: "", email: "ada@example.com"}, "owner ada@example.com · "},
            {%{id: 7, name: nil, email: nil}, ""},
            {nil, ""}
          ] do
        html = render(panel(header: header(owner: owner)))

        assert text(html, "[data-live-panel-about]") ==
                 shown <> "plugin stride 1.98.0 · 1 task held"
      end
    end

    test "shows the last signal with its age, and its date once it is a day old" do
      for {seconds, shown} <- [
            {30, "Last signal 11:59 AM (30s ago)"},
            {90, "Last signal 11:58 AM (1m ago)"},
            {86_399, "Last signal 12:00 PM (23h ago)"},
            {86_400, "Last signal Dec 17, 12:00 PM (1d ago)"}
          ] do
        html = render(panel(header: header(last_signal_at: ago(seconds))))
        assert text(html, "[data-live-panel-signal]") == shown
      end
    end

    test "shows no signal for an agent that never sent one" do
      html = render(panel(header: header(last_signal_at: nil)))
      assert count(html, "[data-live-panel-signal]") == 0
    end

    test "shows Stuck and Failed only when the agent is" do
      for stuck <- [true, false], failed <- [true, false] do
        html = render(panel(header: header(stuck: stuck, failed: failed)))

        assert count(html, "[data-live-panel-stuck]") == if(stuck, do: 1, else: 0)
        assert count(html, "[data-agent-failed]") == if(failed, do: 1, else: 0)
      end
    end
  end

  describe "header signal light (W3296)" do
    test "shows the light of each state beside the Last signal pill, with no age" do
      for {state, word} <- [
            active: "Active",
            quiet: "Quiet",
            silent: "Silent",
            failed: "Failed",
            waiting_for_you: "Waiting for you"
          ] do
        html = render(panel(header: header(signal: state)))

        assert count(html, "[data-signal-light]") == 1
        assert attribute(html, "[data-signal-light]", "data-signal") == [to_string(state)]
        assert text(html, "[data-signal-light-label]") == word
        assert count(html, "[data-signal-light-age]") == 0
        assert count(html, "[data-live-panel-signal]") == 1
      end
    end

    test "shows no light when the agent has no signal, or the header has no signal key" do
      assert count(render(panel(header: header(signal: nil))), "[data-signal-light]") == 0

      bare = header() |> Map.delete(:signal)
      assert count(render(panel(header: bare)), "[data-signal-light]") == 0
    end

    test "keeps the Last signal pill whatever the signal" do
      for signal <- [nil, :active, :silent] do
        html = render(panel(header: header(signal: signal)))
        assert text(html, "[data-live-panel-signal]") =~ "Last signal"
      end
    end

    test "shows Stuck only for a stuck agent with no signal" do
      legacy = render(panel(header: header(stuck: true, signal: nil)))
      assert count(legacy, "[data-live-panel-stuck]") == 1
      assert text(legacy, "[data-live-panel-stuck]") == "Stuck"

      for signal <- [:active, :quiet, :silent, :failed, :waiting_for_you] do
        html = render(panel(header: header(stuck: true, signal: signal)))
        assert count(html, "[data-live-panel-stuck]") == 0
        assert count(html, "[data-signal-light]") == 1
      end

      assert count(render(panel(header: header(stuck: false))), "[data-live-panel-stuck]") == 0
    end

    test "a stuck agent with no signal key at all still reads Stuck" do
      bare = header(stuck: true) |> Map.delete(:signal)
      assert count(render(panel(header: bare)), "[data-live-panel-stuck]") == 1
    end

    test "shows the Failed marker unless the light already says Failed" do
      with_signal = render(panel(header: header(failed: true, signal: :failed)))
      assert count(with_signal, "[data-agent-failed]") == 0
      assert text(with_signal, "[data-signal-light-label]") == "Failed"

      for signal <- [nil, :active, :quiet, :silent, :waiting_for_you] do
        html = render(panel(header: header(failed: true, signal: signal)))
        assert count(html, "[data-agent-failed]") == 1
      end

      assert count(render(panel(header: header(failed: false))), "[data-agent-failed]") == 0
    end

    test "renders every state, stuck and failed in every locale" do
      for locale <- @locales do
        in_locale(locale, fn ->
          for signal <- [nil, :active, :quiet, :silent, :failed, :waiting_for_you] do
            html = render(panel(header: header(signal: signal, stuck: true, failed: true)))
            assert count(html, "[data-live-agent-panel]") == 1
          end
        end)
      end
    end
  end

  describe "a card whose agent waits for its user" do
    @wait "[data-user-wait]"

    defp waiting(attrs \\ []) do
      wait = %{kind: :question, started_at: ago(240)}
      card([], [user_wait: wait] ++ attrs)
    end

    test "has the light and says for what and since when" do
      html = render(panel(cards: [waiting()]))

      assert text(html, "#{@wait} [data-signal-light-label]") == "Waiting for you"
      assert text(html, "#{@wait} [data-user-wait-reason]") == "Asked a question"
      assert text(html, "#{@wait} [data-user-wait-age]") == "4m ago"
      assert text(html, "#{@wait} [data-user-wait-hint]") == "Answer where the agent runs."
    end

    test "is the only card with the line, and a card with no wait has none" do
      assert count(render(panel(cards: [card()])), @wait) == 0
      assert count(render(panel(cards: [waiting(), card(id: 9)])), @wait) == 1
    end
  end

  describe "task cards" do
    test "shows the task, its goal and target, its claim, complexity and key files" do
      html = render(panel())

      assert text(html, "[data-live-panel-task-link]") == "W2519 Add the roster card"

      assert attribute(html, "[data-live-panel-task-link]", "href") == [
               "/boards/55/tasks/2519/edit"
             ]

      assert text(html, "[data-live-panel-goal]") == "G490"
      assert attribute(html, "[data-live-panel-goal]", "href") == ["/boards/56/goals/490"]
      assert text(html, "[data-live-panel-target]") == "Q4 Launch"
      assert attribute(html, "[data-live-panel-target]", "href") == ["/targets/12"]
      assert text(html, "[data-live-panel-target-status='at_risk']") == "At-risk"

      assert text(html, "[data-live-panel-facts]") ==
               "Claimed 11:38 AM (22m ago) · claim expires in 58m · Medium · 6 key files"
    end

    test "opens the task and the goal" do
      html = render(panel())

      assert texts(html, "[data-live-panel-open]") == ["Open task", "Open goal"]

      assert attribute(html, "[data-live-panel-open]", "href") ==
               ["/boards/55/tasks/2519/edit", "/boards/56/goals/490"]
    end

    test "labels every target status" do
      for {status, label} <- [
            complete: "Complete",
            on_track: "On-track",
            at_risk: "At-risk",
            missed: "Missed"
          ] do
        target = %{id: 12, name: "Q4 Launch", status: status}
        html = render(panel(cards: [card([], target: target)]))
        assert text(html, "[data-live-panel-target-status='#{status}']") == label
      end
    end

    test "outlines the chips whose fill is too pale to mark their edge" do
      target = %{id: 12, name: "Q4 Launch", status: :at_risk}
      html = render(panel(header: header(stuck: true), cards: [card([], target: target)]))

      for chip <- ["[data-live-panel-stuck]", "[data-live-panel-target-status]"] do
        assert [style] = attribute(html, chip, "style")
        assert style =~ "border: 1px solid var(--line);"
      end
    end

    test "LiveAgentPanel renders two task cards with their own trackers" do
      first =
        card([id: 1, identifier: "W1", title: "First"],
          steps: [%Step{name: "claim", status: :done}],
          hooks: [hook("before_doing")],
          log: [event("claim", "finished")]
        )

      second =
        card([id: 2, identifier: "W2", title: "Second"],
          steps: [%Step{name: "explorer", status: :current, started_at: ago(60)}],
          hooks: [hook("after_doing"), hook("before_review")],
          log: [event("explorer", "started"), event("planner", "skipped")]
        )

      html = render(panel(cards: [first, second]))

      assert attribute(html, "[data-live-panel-task]", "data-live-panel-task") == ["W1", "W2"]

      for {identifier, step, hooks, events} <- [{"W1", "claim", 1, 1}, {"W2", "explorer", 2, 2}] do
        section = "[data-live-panel-task='#{identifier}']"

        assert text(html, "#{section} [data-live-panel-task-link]") =~ identifier
        assert attribute(html, "#{section} li[data-step]", "data-step") == [step]
        assert count(html, "#{section} [data-hooks-list] ol > li") == hooks
        assert count(html, "#{section} [data-activity-log] > li") == events

        assert attribute(html, "#{section} [data-live-panel-part]", "data-live-panel-part") ==
                 ~w(steps hooks log)
      end
    end

    test "counts key files in the singular, the plural and none" do
      for {files, shown} <- [{0, "0 key files"}, {1, "1 key file"}, {2, "2 key files"}] do
        html = render(panel(cards: [card(key_file_count: files)]))
        assert text(html, "[data-live-panel-key-files]") == shown
      end
    end

    test "leaves out a claim and a complexity the task does not have" do
      html =
        render(panel(cards: [card(claimed_at: nil, claim_expires_at: nil, complexity: nil)]))

      assert text(html, "[data-live-panel-facts]") == "6 key files"
    end

    test "names the subagent that works the task" do
      html = render(panel(cards: [card([], via: "stride:task-runner")]))
      assert text(html, "[data-live-panel-facts]") =~ "6 key files · via stride:task-runner"
    end

    test "shows how long a task has waited for review in place of its claim's expiry" do
      html = expiring(ago(60), waiting_since: ago(300)) |> render()

      assert text(html, "[data-live-panel-waiting]") == "Waiting for review 11:55 AM (5m ago)"
      assert count(html, "[data-live-panel-expiry]") == 0
    end

    # A viewer who owns no board: release is in live_agent_panel/actions_test.exs.
    test "LiveAgentPanel renders Follow and Comment on task, and no release control by default" do
      html =
        render(panel(earlier_today: [earlier([])]),
          show_live_link: true,
          expanded_sections: @open,
          on_toggle: "toggle"
        )

      controls = texts(html, "a, button")

      assert controls == [
               "Follow",
               "Choose how you hear about agents you follow",
               "Open details",
               "W2519 Add the roster card",
               "G490",
               "Q4 Launch",
               "Open task",
               "Open goal",
               "Comment on task",
               "W2514",
               "As the apps see it"
             ]

      for word <- ~w(Release Pause Stop Active Quiet Silent) do
        refute text(html, "[data-live-agent-panel]") =~ word
      end

      assert count(html, "form, input, textarea") == 0
    end

    test "escapes a title and a name that hold markup" do
      html =
        render(
          panel(
            header: header(name: "<b>x</b>"),
            cards: [card(title: "<script>alert(1)</script>")]
          )
        )

      assert text(html, "h2") == "<b>x</b>"
      assert text(html, "[data-live-panel-task] h3") == "<script>alert(1)</script>"
      assert count(html, "script") == 0
    end
  end

  describe "heading levels" do
    @title "Add the roster card"

    defp section(opts) do
      (&LiveAgentPanel.task_section/1)
      |> render_component(Keyword.merge([card: card(), now: @now], opts))
      |> LazyHTML.from_fragment()
    end

    test "panel: the task title uses the level it is given" do
      for level <- [2, 3] do
        assert {level, texts(section(level: level), "h#{level}")} == {level, [@title]}
      end
    end

    test "panel: the default level is unchanged on the wall" do
      html = render(panel())

      assert texts(html, "h2") == ["Claude Code"]
      assert texts(html, "h3") == [@title, "As the apps see it"]
      assert texts(html, "h4") == ["Steps", "Hooks", "Activity"]
    end

    test "headings inside the panel follow the title's level" do
      html = section(level: 2)

      assert texts(html, "h3") == ["Steps", "Hooks", "Activity"]
      assert count(html, "h4") == 0
    end

    test "apps section: its toggle is inside a heading, open and closed" do
      for sections <- [MapSet.new(), @open] do
        html = render(panel(), expanded_sections: sections, on_toggle: "toggle_section")

        assert texts(html, "[data-live-panel-apps] > h3 > button[aria-expanded]") ==
                 ["As the apps see it"]
      end
    end

    test "panel: the title and its parts look the same at each level" do
      styles = fn level ->
        for tag <- ["h#{level}", "h#{level + 1}"],
            do: attribute(section(level: level), tag, "style")
      end

      assert [["margin: 0; font-size: 15px;" <> _], [_, _, _]] = styles.(2)
      assert styles.(2) == styles.(3)
    end
  end

  describe "a task without a goal or a goal without a target" do
    test "LiveAgentPanel renders a goal without a target" do
      html = render(panel(cards: [card([], target: nil)]))

      assert text(html, "[data-live-panel-goal]") == "G490"
      assert count(html, "[data-live-panel-target]") == 0
      assert count(html, "[data-live-panel-target-status]") == 0
      refute text(html, "[data-live-panel-card]") =~ "Target"
      assert texts(html, "[data-live-panel-open]") == ["Open task", "Open goal"]
    end

    test "a task with no goal shows neither, and no Open goal link" do
      html = render(panel(cards: [card([], goal: nil, target: nil)]))

      refute text(html, "[data-live-panel-card]") =~ "Goal"
      refute text(html, "[data-live-panel-card]") =~ "Target"
      assert texts(html, "[data-live-panel-open]") == ["Open task"]
      assert attribute(html, "a[href*='/goals/']", "href") == []
      assert attribute(html, "a[href*='/targets/']", "href") == []
    end

    test "one task's missing goal leaves the other task's goal in place" do
      html =
        render(
          panel(
            cards: [
              card([id: 1, identifier: "W1"], goal: nil, target: nil),
              card([id: 2, identifier: "W2"], [])
            ]
          )
        )

      assert count(html, "[data-live-panel-task='W1'] [data-live-panel-goal]") == 0
      assert text(html, "[data-live-panel-task='W2'] [data-live-panel-goal]") == "G490"
    end
  end

  describe "claim expiry" do
    test "counts down in hours, minutes and under a minute" do
      for {seconds, shown} <- [
            {2 * 3600 + 5 * 60 + 59, "claim expires in 2h 5m"},
            {3600, "claim expires in 1h 0m"},
            {3599, "claim expires in 59m"},
            {60, "claim expires in 1m"},
            {59, "claim expires in under a minute"},
            {1, "claim expires in under a minute"}
          ] do
        assert seconds |> from_now() |> expiry() == shown
      end
    end

    test "a claim at or past its expiry says how long ago it expired" do
      for {seconds, shown} <- [
            {0, "claim expired just now"},
            {59, "claim expired just now"},
            {60, "claim expired 1m ago"},
            {3 * 3600, "claim expired 3h ago"},
            {2 * 86_400, "claim expired 2d ago"}
          ] do
        assert seconds |> ago() |> expiry() == shown
      end
    end

    test "a task whose claim has expired keeps its whole card while the agent holds it" do
      html = ago(600) |> expiring() |> render()

      assert text(html, "[data-live-panel-task-link]") == "W2519 Add the roster card"
      assert texts(html, "[data-live-panel-open]") == ["Open task", "Open goal"]
      assert count(html, "[data-live-panel-part]") == 3
      assert count(html, "[data-live-panel-no-task]") == 0
    end

    test "only the expired claim of two reads as expired" do
      html =
        render(
          panel(
            cards: [
              card(id: 1, identifier: "W1", claim_expires_at: ago(120)),
              card(id: 2, identifier: "W2", claim_expires_at: from_now(120))
            ]
          )
        )

      assert texts(html, "[data-live-panel-expiry]") ==
               ["claim expired 2m ago", "claim expires in 2m"]
    end

    test "counts down in each locale's own words" do
      for {locale, shown} <- [
            {"de", "Übernahme läuft in 58 Min. ab"},
            {"en", "claim expires in 58m"},
            {"es", "la reclamación caduca en 58 min"},
            {"fr", "la prise en charge expire dans 58 min"},
            {"ja", "担当期限まであと58分"},
            {"pt", "a reivindicação expira em 58 min"},
            {"zh", "认领将在 58 分钟后过期"}
          ] do
        assert in_locale(locale, fn -> 3480 |> from_now() |> expiry() end) == shown
      end
    end

    test "the hour, last-minute and expired forms are distinct and filled in every locale" do
      english = expiry_forms("en")

      for locale <- @locales do
        forms = expiry_forms(locale)

        assert forms |> Enum.uniq() |> length() == 4, locale
        refute Enum.any?(forms, &(&1 =~ "%{")), locale

        if locale != "en" do
          for {form, source} <- Enum.zip(forms, english), do: assert(form != source, locale)
        end
      end
    end

    test "the hour form keeps both numbers, and the expired form its age, in every locale" do
      for locale <- @locales do
        [hours, _minutes, _last, expired] = expiry_forms(locale)

        assert hours =~ ~r/2.*5/u, locale
        assert expired =~ "7", locale
      end
    end

    defp expiry_forms(locale) do
      in_locale(locale, fn ->
        for at <- [from_now(7500), from_now(540), from_now(5), ago(420)], do: expiry(at)
      end)
    end
  end

  describe "no task held" do
    test "LiveAgentPanel renders Not working on a task with the last completed task" do
      last = earlier(completed_at: ago(7320))
      html = render(panel(cards: [], last_completed: last))

      assert text(html, "[data-live-panel-no-task] h3") == "Not working on a task"

      assert text(html, "[data-live-panel-last]") ==
               "Last completed: W2514 Earlier work · 9:58 AM (2h ago)"

      assert count(html, "[data-live-panel-task]") == 0
      refute text(html, "[data-live-panel-about]") =~ "held"
    end

    test "dates a last completed task from before today, and links no replay for it" do
      last = earlier(completed_at: ~U[2026-12-10 09:58:00.000000Z])
      html = render(panel(cards: [], last_completed: last))

      assert text(html, "[data-live-panel-last]") =~ "Dec 10, 9:58 AM (8d ago)"
      assert attribute(html, "a", "href") == ["/users/notifications"]
    end

    test "says only Not working on a task for an agent that completed none" do
      html = render(panel(cards: []))

      assert count(html, "[data-live-panel-no-task]") == 1
      assert count(html, "[data-live-panel-last]") == 0
    end

    test "does not say so beside a held task" do
      assert panel() |> render() |> count("[data-live-panel-no-task]") == 0
    end
  end

  describe "earlier today" do
    test "LiveAgentPanel renders Earlier today links to the replay route" do
      tasks = [
        earlier([]),
        earlier(id: 2511, identifier: "W2511", time_spent_minutes: 72)
      ]

      html = render(panel(earlier_today: tasks))
      key = AgentKey.encode({"Claude Code", "7"})

      assert texts(html, "[data-live-panel-earlier-task]") ==
               ["W2514 done 9:58 AM, 47m", "W2511 done 9:58 AM, 1h 12m"]

      assert attribute(html, "[data-live-panel-earlier-task] a", "href") ==
               ["/agents/live/#{key}/tasks/2514", "/agents/live/#{key}/tasks/2511"]
    end

    test "leaves out a time spent that was not recorded" do
      for minutes <- [nil, 0] do
        html = render(panel(earlier_today: [earlier(time_spent_minutes: minutes)]))
        assert texts(html, "[data-live-panel-earlier-task]") == ["W2514 done 9:58 AM"]
      end
    end

    test "appears once for an agent with two tasks, and not at all with nothing done" do
      two = [card(id: 1, identifier: "W1"), card(id: 2, identifier: "W2")]

      assert panel(cards: two, earlier_today: [earlier([])])
             |> render()
             |> count("[data-live-panel-earlier]") == 1

      assert panel() |> render() |> count("[data-live-panel-earlier]") == 0
    end
  end

  describe "as the apps see it" do
    test "LiveAgentPanel renders the apps section collapsed and its body when expanded" do
      toggle = "[data-live-panel-section-toggle='apps']"
      collapsed = render(panel(), apps_view: :no_entry, on_toggle: "toggle_section")

      assert text(collapsed, toggle) == "As the apps see it"
      assert attribute(collapsed, toggle, "aria-expanded") == ["false"]
      assert attribute(collapsed, toggle, "phx-click") == ["toggle_section"]
      assert attribute(collapsed, toggle, "phx-value-section") == ["apps"]
      assert text(collapsed, "[data-live-panel-apps]") == "As the apps see it"

      view = {:ok, %{entry: entry(), agents_working: 2, app: {:device, "1.0.0"}}}
      expanded = render(panel(), expanded_sections: @open, apps_view: view)

      assert attribute(expanded, toggle, "aria-expanded") == ["true"]
      assert text(expanded, "[data-apps-view-field='name']") =~ "Claude Code"
    end

    test "stays collapsed while another section is expanded" do
      html = render(panel(), expanded_sections: MapSet.new(["claims"]), apps_view: :no_entry)
      assert text(html, "[data-live-panel-apps]") == "As the apps see it"
    end

    test "shows the section's own messages, and nothing while it loads" do
      for {view, longer} <- [{:plan_locked, true}, {:no_entry, true}, {nil, false}] do
        html = render(panel(), expanded_sections: @open, apps_view: view)
        assert text(html, "[data-live-panel-apps]") != "As the apps see it" == longer
      end
    end

    test "is the last region of the panel" do
      html = render(panel(earlier_today: [earlier([])]))
      assert count(html, "[data-live-agent-panel] > [data-live-panel-apps]:last-child") == 1
    end
  end

  describe "inline and on the full page" do
    test "only the inline use links to the full page" do
      inline = render(panel(), show_live_link: true)
      key = AgentKey.encode({"Claude Code", "7"})

      assert text(inline, "[data-live-panel-link]") == "Open details"
      assert attribute(inline, "[data-live-panel-link]", "href") == ["/agents/live/#{key}"]
      assert panel() |> render() |> count("[data-live-panel-link]") == 0
    end

    test "both uses show the same panel apart from that link" do
      panel = panel(earlier_today: [earlier([])])
      inline = render(panel, show_live_link: true)
      full = render(panel)

      for region <-
            ~w(about signal task-link facts part open earlier apps) do
        selector = "[data-live-panel-#{region}]"
        assert texts(inline, selector) == texts(full, selector), region
        assert texts(full, selector) != [], region
      end
    end

    test "the link's key names the agent whatever its name holds" do
      for name <- ["a/b?c#d", "Ünï (cödé): 日本", "../../admin", "x%2Fy"] do
        html = render(panel(header: header(name: name)), show_live_link: true)

        assert ["/agents/live/" <> key] = attribute(html, "[data-live-panel-link]", "href")
        assert AgentKey.decode(key) == {:ok, {name, "7"}}
      end
    end

    test "an agent with no task links to its full page too" do
      html = render(panel(cards: []), show_live_link: true)
      assert count(html, "[data-live-panel-link]") == 1
    end

    test "counts to the current time when given none" do
      html = render(panel(header: header(last_signal_at: DateTime.utc_now())), now: nil)
      assert text(html, "[data-live-panel-signal]") =~ "(just now)"
    end
  end

  test "its own strings are translated in every locale" do
    strings =
      ["Steps", "Activity", "Last signal", "Open task", "Open goal", "Open details"] ++
        ["Not working on a task", "Last completed:", "Earlier today"]

    for locale <- @locales -- ["en"], string <- strings do
      translated = in_locale(locale, fn -> Gettext.gettext(KanbanWeb.Gettext, string) end)
      assert translated != string, "#{string} in #{locale}"
    end
  end

  test "the expired claim is translated in every locale and keeps its age" do
    expired = fn ->
      Gettext.gettext(KanbanWeb.Gettext, "claim expired %{age}", age: "AGE")
    end

    for locale <- @locales -- ["en"] do
      translated = in_locale(locale, expired)
      assert translated != "claim expired AGE", "untranslated in #{locale}"
      assert translated =~ "AGE", "age missing in #{locale}"
    end
  end

  defp hook(name) do
    %{
      hook: name,
      attempt: 1,
      state: "finished",
      running: false,
      started_at: ago(60),
      ended_at: @now,
      duration_ms: 48_000,
      failed_command: nil,
      timed_out: false
    }
  end

  # Each row is keyed by its event id, so every hand-built event needs its own.
  defp event(step, state) do
    %ActivityEvent{
      id: System.unique_integer([:positive]),
      step: step,
      state: state,
      occurred_at: ago(60)
    }
  end

  defp entry do
    %{
      name: "Claude Code",
      owner: %{id: 7, name: "Ada Lovelace"},
      status: :working,
      stuck: false,
      dormant: false,
      last_active_at: ago(60),
      current_task: nil,
      current_tasks: [],
      today: 3,
      last_7d: 11,
      via: []
    }
  end
end
