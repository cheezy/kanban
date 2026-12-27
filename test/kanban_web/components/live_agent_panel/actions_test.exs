defmodule KanbanWeb.LiveAgentPanel.ActionsTest do
  # A DataCase for the comment dialog, whose thread is a live component that
  # reads the database when rendered.
  use Kanban.DataCase, async: true
  use Gettext, backend: KanbanWeb.Gettext

  import Ecto.Query, only: [where: 3]
  import Kanban.AgentWorkflowHelpers
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.LiveAgentPanel.Actions

  @locales ~w(de es fr ja pt zh)
  @release "[data-live-panel-release]"

  defp card(task \\ []) do
    %{
      task:
        Map.merge(
          %{
            id: 2519,
            board_id: 55,
            identifier: "W2519",
            title: "Add the roster card",
            column: "Doing",
            status: :in_progress,
            claimed_at: ~U[2026-12-18 11:38:00Z]
          },
          Map.new(task)
        ),
      goal: %{id: 490, board_id: 56, identifier: "G490"}
    }
  end

  defp actions(card, owner_board_ids, commentable \\ false) do
    (&Actions.actions/1)
    |> render_component(card: card, owner_board_ids: owner_board_ids, commentable: commentable)
    |> LazyHTML.from_fragment()
  end

  defp dialog(release \\ []) do
    release =
      Map.merge(
        %{
          task_id: 2519,
          identifier: "W2519",
          title: "Add the roster card",
          agent_name: "Claude Code",
          opening: 3
        },
        Map.new(release)
      )

    (&Actions.release_dialog/1)
    |> render_component(release: release)
    |> LazyHTML.from_fragment()
  end

  defp texts(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp attribute(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  describe "actions/1" do
    test "Actions renders Release task for an owner" do
      html = actions(card(), MapSet.new([55]))

      assert texts(html, "a, button") == ["Open task", "Open goal", "Release task"]
      assert attribute(html, @release, "id") == ["release-task-button-2519"]
      assert attribute(html, @release, "type") == ["button"]

      # Focus is pushed before the dialog opens, so closing it returns here.
      [click] = attribute(html, @release, "phx-click")
      assert [["push_focus", _], ["push", %{"event" => "open_release"}]] = Jason.decode!(click)
    end

    test "Actions hides Release task for a modify member" do
      # A modify member owns other boards, or none, but not the task's.
      for owned <- [nil, MapSet.new(), MapSet.new([56])] do
        assert texts(actions(card(), owned), "a, button") == ["Open task", "Open goal"]
      end
    end

    test "hides Release task for a task the server would refuse" do
      for task <- [[column: "Review"], [claimed_at: nil], [status: :completed]] do
        assert texts(actions(card(task), MapSet.new([55])), "button") == []
      end
    end

    test "button: shown for a blocked task held in Doing" do
      html = actions(card(status: :blocked), MapSet.new([55]))

      assert texts(html, @release) == ["Release task"]
      assert texts(actions(card(status: :blocked), MapSet.new([56])), @release) == []
    end

    test "offers Release task in a Doing column however its name is cased" do
      html = actions(card(column: " doing "), MapSet.new([55]))

      assert texts(html, @release) == ["Release task"]
    end
  end

  test "delayed modal: after a release the focus goes to a control that still exists" do
    release = %{task_id: 7, identifier: "W7", title: "Task", agent_name: "Claude", opening: 1}

    html =
      (&Actions.release_dialog/1)
      |> render_component(release: release)
      |> LazyHTML.from_fragment()

    [click] = html |> LazyHTML.query("[data-release-confirm]") |> LazyHTML.attribute("phx-click")

    # Before the server takes the button that opened the dialog away.
    assert [
             ["dispatch", %{"event" => "stride:focus-in-place", "to" => to}],
             ["push", %{"event" => "release_task"}]
           ] = Jason.decode!(click)

    assert to == "#wall-side, #agent-live-view"
  end

  describe "actions/1 and release_task_as_owner/2 (D530)" do
    setup :setup_board

    setup ctx do
      task = create_open_task(ctx.ready, ctx.user)
      %{claimed: claim_for(task, ctx.user, ctx.board), scope: Scope.for_user(ctx.user)}
    end

    test "button and release agree for every status and column", ctx do
      claimed_at = ctx.claimed.claimed_at

      offered =
        for column <- Columns.list_columns(ctx.board),
            status <- Ecto.Enum.values(Task, :status),
            claimed_at <- [claimed_at, nil] do
          state = [status: status, column_id: column.id, claimed_at: claimed_at]
          held = [{:assigned_to_id, ctx.user.id} | state]
          Task |> where([t], t.id == ^ctx.claimed.id) |> Repo.update_all(set: held)

          shown = [
            board_id: ctx.board.id,
            column: column.name,
            status: status,
            claimed_at: claimed_at
          ]

          button = texts(actions(card(shown), MapSet.new([ctx.board.id])), @release)
          release = Tasks.release_task_as_owner(ctx.scope, ctx.claimed)

          assert button != [] == match?({:ok, _task}, release), inspect(shown)
          if button == [], do: assert(release == {:error, :not_claimed})
          if button != [], do: {column.name, status, claimed_at != nil}
        end

      assert offered |> Enum.reject(&is_nil/1) |> Enum.sort() == [
               {"Doing", :blocked, true},
               {"Doing", :in_progress, true},
               {"Doing", :open, true}
             ]
    end
  end

  describe "comment on task" do
    defp comment_dialog(comment) do
      comment =
        Map.merge(
          %{
            task_id: 2519,
            board_id: 55,
            identifier: "W2519",
            title: "Add the roster card",
            opening: 3,
            confirming?: true
          },
          Map.new(comment)
        )

      # The thread renders here too, with no viewer and an unknown task; only
      # the dialog's own markup is read.
      (&Actions.comment_dialog/1)
      |> render_component(comment: comment, current_scope: nil)
      |> LazyHTML.from_fragment()
    end

    test "Actions renders Comment on task for a read_only member" do
      # A read_only member owns no board here, so only the comment is offered.
      html = actions(card(), MapSet.new(), true)

      assert texts(html, "a, button") == ["Open task", "Open goal", "Comment on task"]
      assert attribute(html, "[data-live-panel-comment]", "id") == ["comment-task-button-2519"]

      [click] = attribute(html, "[data-live-panel-comment]", "phx-click")
      assert [["push_focus", _], ["push", %{"event" => "open_comment"}]] = Jason.decode!(click)
    end

    test "offers no comment unless the card is commentable" do
      html =
        (&Actions.actions/1)
        |> render_component(card: card())
        |> LazyHTML.from_fragment()

      assert texts(html, "[data-live-panel-comment]") == []
    end

    test "the dialog's close controls ask the thread, and the title stays plain text" do
      html = comment_dialog(title: "<b>bold</b>")

      assert texts(html, "[data-comment-title]") == ["<b>bold</b>"]
      assert html |> LazyHTML.query("b") |> Enum.empty?()

      [cancel] = attribute(html, "[data-delayed-modal]", "data-cancel")

      assert [["push", %{"event" => "request_close", "target" => target}]] =
               Jason.decode!(cancel)

      assert target == "#comment-thread-agent_panel-2519"
      assert attribute(html, "[data-comment-close]", "phx-target") == [target]
    end

    test "Keep editing puts the focus back in the text, or on Close without one (D547)" do
      html = comment_dialog([])
      [keep] = attribute(html, "[data-comment-keep]", "phx-click")

      assert Jason.decode!(keep) == [
               ["focus", %{"to" => "[data-comment-close]"}],
               [
                 "focus",
                 %{
                   "to" => "#comment-thread-agent_panel-2519 textarea:not(:placeholder-shown)"
                 }
               ],
               ["push", %{"event" => "keep_comment"}]
             ]
    end

    test "the discard prompt takes the focus, so it is scrolled into view" do
      [mounted] = attribute(comment_dialog([]), "[data-comment-keep]", "phx-mounted")

      assert [["focus", _]] = Jason.decode!(mounted)
    end

    test "the dialog is translated in every locale" do
      for locale <- @locales do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          body = comment_dialog([]) |> texts("[data-comment-dialog]") |> Enum.join()

          for message <- ["Comment on task", "Discard your unsaved comment?", "Keep editing"] do
            refute body =~ message, "#{locale}: #{message}"
          end

          assert body =~ gettext("Comment on task")
          assert body =~ gettext("Discard your unsaved comment?")
          assert body =~ gettext("Keep editing")
          assert body =~ gettext("Discard")
        end)
      end
    end
  end

  describe "release_dialog/1" do
    test "Actions renders the confirmation with the task and agent" do
      html = dialog()

      assert attribute(html, "[role=dialog]", "aria-label") == ["Release task"]
      assert texts(html, "[data-release-title]") == ["Add the roster card"]
      assert texts(html, "[data-release-agent]") == ["Agent: Claude Code"]

      body = texts(html, "[data-release-dialog]") |> Enum.join()
      assert body =~ "W2519"

      assert body =~
               "The task goes back to Ready and the agent is told to stop on its next signal."

      # Cancel comes before the destructive button.
      assert texts(html, "[data-release-dialog] button") == ["Cancel", "Release task"]
      assert attribute(html, "[data-release-confirm]", "phx-value-id") == ["2519"]
      assert attribute(html, "[data-release-confirm]", "class") == ["btn btn-error"]
      assert attribute(html, "[data-delayed-modal]", "id") == ["release-task-2519-3"]
    end

    test "renders the title and the agent name as plain text" do
      html = dialog(title: "<img src=x onerror=alert(1)>", agent_name: "<b>bold</b>")

      assert texts(html, "[data-release-title]") == ["<img src=x onerror=alert(1)>"]
      assert texts(html, "[data-release-agent]") == ["Agent: <b>bold</b>"]
      assert html |> LazyHTML.query("img, b") |> Enum.empty?()
    end

    test "lets a long translation and a long name wrap" do
      html = dialog()

      [buttons] = attribute(html, "[data-release-dialog] > div", "class")
      assert "flex-wrap" in String.split(buttons)

      for selector <- ["p:has([data-release-title])", "[data-release-agent]"] do
        assert [style] = attribute(html, selector, "style")
        assert style =~ "overflow-wrap: anywhere"
      end
    end

    test "is translated in every locale" do
      # Not "Cancel", which "Cancelar" contains.
      english = [
        "Release task",
        "The task goes back to Ready and the agent is told to stop on its next signal."
      ]

      for locale <- @locales do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          body = dialog() |> texts("[data-release-dialog]") |> Enum.join()

          for message <- english, do: refute(body =~ message, "#{locale}: #{message}")
          assert body =~ gettext("Release task")
          assert body =~ gettext("Agent: %{name}", name: "Claude Code")
        end)
      end
    end
  end
end
