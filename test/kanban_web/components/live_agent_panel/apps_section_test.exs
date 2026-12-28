defmodule KanbanWeb.LiveAgentPanel.AppsSectionTest do
  @moduledoc """
  Unit tests for `KanbanWeb.LiveAgentPanel.AppsSection.body/1`, the body of the
  live agent panel's "As the apps see it" section. The section's heading and
  collapse belong to `KanbanWeb.LiveAgentPanel` and are tested in
  `KanbanWeb.LiveAgentPanelTest`.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.LiveAgentPanel.AppsSection

  defp apps_entry(overrides \\ %{}) do
    Map.merge(
      %{
        name: "Claude",
        owner: %{id: 7, name: "Ada Lovelace"},
        status: :working,
        stuck: false,
        dormant: false,
        last_active_at: ~U[2026-11-11 04:56:00Z],
        current_task: %{identifier: "W42", title: "Do the thing"},
        current_tasks: [
          %{
            identifier: "W42",
            title: "Do the thing",
            column: :doing,
            claimed_at: ~U[2026-11-11 04:56:00Z]
          },
          %{identifier: "W43", title: "Check the thing", column: :review, claimed_at: nil}
        ],
        today: 3,
        last_7d: 11,
        via: ["stride:task-runner", "subagent"]
      },
      overrides
    )
  end

  defp apps_ok(entry, working \\ 2, app \\ {:device, "1.0.0 (42)"}),
    do: {:ok, %{entry: entry, agents_working: working, app: app}}

  defp version_line(app) do
    apps_entry()
    |> apps_ok(2, app)
    |> render_body()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-apps-view-version]")
    |> LazyHTML.text()
    |> String.trim()
  end

  defp render_body(apps_view) do
    assigns = %{apps_view: apps_view}

    rendered_to_string(~H"""
    <AppsSection.body apps_view={@apps_view} />
    """)
  end

  defp field(html, marker) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([data-apps-view-field="#{marker}"]))
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  describe "body/1 with an entry" do
    test "LiveAgentPanel.AppsSection renders plan_locked, no_entry and an entry at its new path" do
      for {view, marker} <- [
            {:plan_locked, "data-apps-view-plan-locked"},
            {:no_entry, "data-apps-view-no-entry"},
            {apps_ok(apps_entry()), "data-apps-view-entry"}
          ] do
        html = render_body(view)

        for each <- ~w(plan-locked no-entry entry) do
          assert html =~ "data-apps-view-#{each}" == (marker == "data-apps-view-#{each}")
        end
      end
    end

    test "renders labelled values for an entry" do
      html = render_body(apps_ok(apps_entry()))

      for label <-
            ~w(Name Owner Status Stuck Dormant Via Today) ++
              ["Current task", "Current tasks", "Last 7 days", "Last active", "Agents working"] do
        assert html =~ ~s(>#{label}</dt>)
      end

      assert field(html, "name") == "Claude"
      assert field(html, "owner") == "Ada Lovelace"
      assert field(html, "status") == "Working"
      assert field(html, "stuck") == "No"
      assert field(html, "dormant") == "No"
      assert field(html, "current_task") == "W42 Do the thing"
      assert field(html, "current_tasks") =~ "W42 Do the thing · Doing ·"
      assert field(html, "current_tasks") =~ "W43 Check the thing · Review · Never"
      assert field(html, "via") == "stride:task-runner, subagent"
      assert field(html, "today") == "3"
      assert field(html, "last_7d") == "11"
      assert field(html, "agents_working") == "2"
      assert html =~ "overflow-wrap: anywhere"

      refute html =~ "%{"
      refute html =~ ":working"
      refute html =~ ~s("name":)
    end

    test "renders an entry with empty current_tasks and via" do
      entry =
        apps_entry(%{
          owner: nil,
          status: :idle,
          stuck: true,
          dormant: true,
          current_task: nil,
          current_tasks: [],
          via: [],
          last_active_at: nil
        })

      html = render_body(apps_ok(entry, 0))

      assert field(html, "owner") == "None"
      assert field(html, "status") == "Idle"
      assert field(html, "stuck") == "Yes"
      assert field(html, "current_task") == "None"
      assert field(html, "current_tasks") == "None"
      assert field(html, "via") == "None"
      assert field(html, "last_active") == "Never"
      assert field(html, "agents_working") == "0"
      refute html =~ "data-apps-view-task"
      refute html =~ "data-apps-view-utc"
    end

    test "renders local time with UTC beside it" do
      KanbanWeb.LocalTime.put_timezone("America/Toronto")
      entry = apps_entry(%{current_tasks: [hd(apps_entry().current_tasks)]})
      view = apps_ok(entry)

      en = render_body(view)
      assert field(en, "last_active") == "Nov 10, 11:56 PM (2026-11-11T04:56:00Z)"
      assert field(en, "current_tasks") =~ "Nov 10, 11:56 PM (2026-11-11T04:56:00Z)"
      assert length(Regex.scan(~r/data-apps-view-utc/, en)) == 2

      de = Gettext.with_locale(KanbanWeb.Gettext, "de", fn -> render_body(view) end)

      assert field(de, "last_active") == "10. Nov., 23:56 (2026-11-11T04:56:00Z)"
      assert de =~ "Zuletzt aktiv"
    end

    test "escapes agent names and task titles" do
      entry =
        apps_entry(%{
          name: "<script>x</script>",
          current_task: %{identifier: "W42", title: "<b>bold</b>"}
        })

      html = render_body(apps_ok(entry))

      refute html =~ "<script>x</script>"
      refute html =~ "<b>bold</b>"
      assert html =~ "&lt;script&gt;"
    end
  end

  describe "the app version line (W3416)" do
    test "names the version of the viewer's own device" do
      assert version_line({:device, "1.0.0 (42)"}) ==
               "What version 1.0.0 (42) of the Stride app gets, the one on your most recently used device."
    end

    test "says that it is the released app's for a viewer with no device" do
      assert version_line({:released, "1.0.0"}) ==
               "What the released Stride app, version 1.0.0, gets. You are not signed in to it on any device."
    end

    test "says so when the device reported no version" do
      assert version_line({:device, nil}) ==
               "What the Stride app on your most recently used device gets. It has not said which version it is."
    end

    test "escapes a version a modified app reported" do
      html = render_body(apps_ok(apps_entry(), 2, {:device, "<b>1</b>"}))

      assert html =~ "&lt;b&gt;1&lt;/b&gt;"
      refute html =~ "<b>1</b>"
    end

    test "every locale has the label" do
      apps = [{:device, "1.0.0"}, {:device, nil}, {:released, "1.0.0"}]

      untranslated =
        for locale <- Gettext.known_locales(KanbanWeb.Gettext) -- ["en"],
            app <- apps,
            Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> version_line(app) end) ==
              version_line(app),
            do: {locale, app}

      assert untranslated == []
    end
  end

  describe "body/1 without an entry" do
    test "a viewer whose plan lacks the apps still sees the locked message" do
      html = render_body(:plan_locked)

      assert html =~ "data-apps-view-plan-locked"
      assert html =~ "include the Stride apps, so they show nothing for this agent."
      refute html =~ "data-apps-view-entry"
      refute html =~ "data-apps-view-no-entry"
    end

    test "renders the no_entry message" do
      html = render_body(:no_entry)

      assert html =~ "data-apps-view-no-entry"
      assert html =~ "list this agent."
      refute html =~ "data-apps-view-entry"
      refute html =~ "data-apps-view-plan-locked"
    end

    test "renders nothing before the view is loaded" do
      html = render_body(nil)

      refute html =~ "data-apps-view-"
      assert String.trim(html) == ""
    end
  end
end
