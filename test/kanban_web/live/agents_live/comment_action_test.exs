defmodule KanbanWeb.AgentsLive.CommentActionTest do
  @moduledoc """
  Comment on task from the live agent panel, on `/agents` and on the agent's own
  page (W3305).
  """
  # Not async: the LiveViews read the test's database connection, and a
  # telemetry handler is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.Limits
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.TaskComment
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentKey
  alias KanbanWeb.TaskLive.CommentThreadComponent

  setup :register_and_log_in_user

  @agent "Claude"
  @button "[data-live-panel-comment]"
  @dialog "[data-comment-dialog]"
  @prompt "[data-comment-discard-prompt]"
  @taken [:kanban, :agents_live, :action_taken]
  @hosts [:wall, :page]

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A board someone else owns, with `user` on it under `access`.
  defp shared_team(user, access) do
    theirs = team(user_fixture())
    {:ok, _} = Boards.add_user_to_board(theirs.board, user, access, theirs.owner)
    theirs
  end

  defp claim(team) do
    task = task_fixture(team.cols["Ready"], %{title: "Build the importer"})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  # The panel of the team's agent, beside the wall or on its own page.
  defp open(conn, :wall, team) do
    key = AgentKey.encode({@agent, to_string(team.owner.id)})
    {:ok, view, _html} = live(conn, ~p"/agents")
    open_panel = ~s([data-wall-open-panel][data-wall-opener="#{key}"])

    # An agent with two tasks has two tiles, and either opens it.
    [id | _] =
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query(open_panel)
      |> LazyHTML.attribute("id")

    view |> element("##{id}") |> render_click()
    view
  end

  defp open(conn, :page, team) do
    key = AgentKey.encode({@agent, to_string(team.owner.id)})
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}")
    view
  end

  defp ask(view, task) do
    view |> element("#comment-task-button-#{task.id}") |> render_click()
    view
  end

  # Opens the dialog and has the thread refuse to delete a comment that is not there.
  defp refused(view, task) do
    if not has_element?(view, @dialog), do: ask(view, task)
    view |> with_target(thread(task)) |> render_click("delete_comment", %{"id" => "0"})
    assert has_element?(view, "#flash-error", "This comment no longer exists")
    view
  end

  defp thread(task), do: "#" <> CommentThreadComponent.dom_id(:agent_panel, task.id)
  defp composer(task), do: thread(task) <> "-composer"

  defp type(view, task, content) do
    view
    |> element(composer(task))
    |> render_change(%{"task_comment" => %{"content" => content}})

    view
  end

  defp submit(view, task, content) do
    view
    |> element(composer(task))
    |> render_submit(%{"task_comment" => %{"content" => content}})

    render(view)
    view
  end

  # Opens the edit of `comment` and types `content` without saving it.
  defp edit(view, task, comment, content) do
    view
    |> click(~s(#{thread(task)} button[phx-click="edit_comment"]))
    |> type_edit(task, comment, content)
  end

  defp type_edit(view, task, comment, content) do
    view
    |> element("#{thread(task)}-edit-#{comment.id}")
    |> render_change(%{"task_comment" => %{"content" => content}})

    view
  end

  defp save_edit(view, task, comment, content) do
    view
    |> element("#{thread(task)}-edit-#{comment.id}")
    |> render_submit(%{"task_comment" => %{"content" => content}})

    render(view)
    view
  end

  # The thread answers with a message to the page, which the next render shows.
  defp close(view) do
    view |> element("[data-comment-close]") |> render_click()
    render(view)
    view
  end

  defp click(view, selector) do
    view |> element(selector) |> render_click()
    render(view)
    view
  end

  defp comments(task),
    do: TaskComment |> where([c], c.task_id == ^task.id) |> Repo.all()

  defp comment!(user, task, content) do
    {:ok, comment} =
      user |> Scope.for_user() |> Tasks.create_comment(task, %{"content" => content})

    comment
  end

  # Removes the membership with no broadcast, so no page knows yet.
  defp drop_membership(board, user) do
    BoardUser
    |> where([bu], bu.board_id == ^board.id and bu.user_id == ^user.id)
    |> Repo.delete_all()
  end

  defp task_view(conn, team, task) do
    {:ok, view, _html} = live(conn, ~p"/boards/#{team.board.id}")
    render_hook(view, "view_task", %{"id" => to_string(task.id)})
    view
  end

  # Polls until `fun` is true, for a view another process updates.
  defp eventually?(fun, attempts \\ 40)
  defp eventually?(fun, 0), do: fun.()

  defp eventually?(fun, attempts) do
    if fun.() do
      true
    else
      Process.sleep(50)
      eventually?(fun, attempts - 1)
    end
  end

  for host <- @hosts do
    describe "comment on the #{host} panel" do
      @host host

      test "AgentsLive saves a comment from the panel and it shows in the task view", %{
        conn: conn,
        team: team
      } do
        member = user_fixture(%{name: "Ada"})
        {:ok, _} = Boards.add_user_to_board(team.board, member, :modify, team.owner)
        task = claim(team)
        other_tab = task_view(conn, team, task)
        view = open(conn, @host, team)

        refute has_element?(view, @dialog)
        ask(view, task)

        assert has_element?(view, "#app-shell [data-delayed-modal] #{@dialog}", task.identifier)
        assert has_element?(view, @dialog, "Build the importer")
        refute has_element?(view, "main [data-delayed-modal]")

        submit(view, task, "Please check @[Ada](user:#{member.id})")

        assert [%TaskComment{} = comment] = comments(task)
        assert has_element?(view, thread(task) <> " [data-comment]", "Please check")
        assert render(view) =~ "Comment added successfully"

        view_thread = "#" <> CommentThreadComponent.dom_id(:view, task.id)

        assert eventually?(fn ->
                 has_element?(other_tab, "#{view_thread} [data-comment]", "Please check")
               end)

        assert [%Notification{user_id: notified, metadata: metadata}] =
                 Notification |> where([n], n.event_type == :mentioned) |> Repo.all()

        assert notified == member.id
        assert metadata == %{"comment_id" => comment.id}
      end

      test "comment: success clears an earlier error", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> refused(task)

        submit(view, task, "Looks good")

        assert has_element?(view, "#flash-info", "Comment added successfully")
        refute has_element?(view, "#flash-error")
      end

      # Neither shows a message of its own.
      test "a saved edit and a deleted comment clear an earlier error", %{conn: conn, team: team} do
        task = claim(team)
        comment = comment!(team.owner, task, "Original")
        view = conn |> open(@host, team) |> refused(task)

        view |> edit(task, comment, "Rewritten") |> save_edit(task, comment, "Rewritten")
        refute has_element?(view, "#flash-error")

        view
        |> refused(task)
        |> click(~s(#{thread(task)} button[phx-click="delete_comment"]))

        refute has_element?(view, "#flash-error")
      end

      test "a comment or an edit refused as empty takes an earlier message away", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        comment = comment!(team.owner, task, "Original")
        view = conn |> open(@host, team) |> refused(task)

        submit(view, task, "   ")
        refute has_element?(view, "#flash-error")

        refused(view, task)
        view |> edit(task, comment, "   ") |> save_edit(task, comment, "   ")
        refute has_element?(view, "#flash-error")
        assert [%{content: "Original"}] = comments(task)
      end

      test "cancelling an edit or discarding it takes its message away", %{conn: conn, team: team} do
        task = claim(team)
        first = comment!(team.owner, task, "First")
        second = comment!(team.owner, task, "Second")

        edit_first =
          ~s(#{thread(task)} button[phx-click="edit_comment"][phx-value-id="#{first.id}"])

        edit_second = String.replace(edit_first, "#{first.id}", "#{second.id}")
        message = "Save or cancel the comment you are editing first."
        view = conn |> open(@host, team) |> ask(task)

        for ending <- [:cancel, :discard] do
          click(view, edit_first)
          type_edit(view, task, first, "Changed")
          click(view, edit_second)
          assert has_element?(view, "#flash-error", message)

          if ending == :cancel do
            click(view, ~s(#{thread(task)} button[phx-click="cancel_edit"]))
          else
            view |> close() |> click("[data-comment-discard]")
          end

          refute has_element?(view, "#flash-error")
        end
      end

      test "dismissing the kept text of a deleted comment takes its message away", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        comment = comment!(team.owner, task, "Original")
        view = conn |> open(@host, team) |> ask(task) |> edit(task, comment, "Rewritten")
        Repo.delete_all(TaskComment)
        save_edit(view, task, comment, "Rewritten")
        assert has_element?(view, "#flash-error", "This comment no longer exists")

        click(view, ~s(#{thread(task)} [phx-click="dismiss_edit"]))
        refute has_element?(view, "#flash-error")
      end

      test "a comment whose file cannot be stored shows both messages", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)
        file = %{name: "notes.txt", content: "notes", type: "text/plain"}

        view
        |> file_input(composer(task), :comment_attachments, [file])
        |> render_upload("notes.txt")

        # The task is full by the time the comment is sent, with no broadcast.
        limits = Application.get_env(:kanban, Limits, [])
        on_exit(fn -> Application.put_env(:kanban, Limits, limits) end)
        Application.put_env(:kanban, Limits, Keyword.put(limits, :max_files_per_task, 1))
        attachment_fixture(task, %{uploaded_by: team.owner})

        submit(view, task, "With a file")

        assert has_element?(view, "#flash-info", "Comment added successfully")
        assert has_element?(view, "#flash-error", "Could not upload notes.txt")
      end

      test "offers a read_only member the button and saves their comment", %{
        conn: conn,
        user: user
      } do
        theirs = shared_team(user, :read_only)
        task = claim(theirs)
        view = open(conn, @host, theirs)

        ask(view, task)
        # No file input, yet the draft is still followed.
        refute has_element?(view, composer(task) <> ~s( input[type="file"]))
        type(view, task, "A note")
        close(view)
        assert has_element?(view, @prompt)

        submit(view, task, "A note")

        assert [%TaskComment{content: "A note"}] = comments(task)
        refute has_element?(view, @prompt)
      end

      test "AgentsLive asks before discarding an unsaved draft", %{conn: conn, team: team} do
        task = claim(team)
        view = open(conn, @host, team)

        # Nothing typed, and only blanks typed, close at once.
        view |> ask(task) |> close()
        refute has_element?(view, @dialog)
        view |> ask(task) |> type(task, "  \n ") |> close()
        refute has_element?(view, @dialog)

        view |> ask(task) |> type(task, "Half a thought") |> close()
        assert has_element?(view, @prompt, "Discard your unsaved comment?")

        click(view, "[data-comment-keep]")
        refute has_element?(view, @prompt)
        assert has_element?(view, composer(task) <> " textarea", "Half a thought")

        # A reload of the thread keeps the draft.
        comment!(team.owner, task, "From elsewhere")

        assert eventually?(fn ->
                 has_element?(view, thread(task) <> " [data-comment]", "From elsewhere")
               end)

        assert has_element?(view, composer(task) <> " textarea", "Half a thought")

        view |> close() |> click("[data-comment-discard]")
        refute has_element?(view, @dialog)
        assert length(comments(task)) == 1

        ask(view, task)
        refute has_element?(view, composer(task) <> " textarea", "Half a thought")
      end

      test "asks before discarding a changed edit, not an unchanged one", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        comment = comment!(team.owner, task, "Original")
        view = open(conn, @host, team)
        edit = ~s(#{thread(task)} button[phx-click="edit_comment"])
        form = "#{thread(task)}-edit-#{comment.id}"

        view |> ask(task) |> click(edit) |> close()
        refute has_element?(view, @dialog)

        view |> ask(task) |> click(edit)

        view
        |> element(form)
        |> render_change(%{"task_comment" => %{"content" => "Rewritten"}})

        close(view)
        assert has_element?(view, @prompt)
      end

      test "saving an edit takes the question away once nothing is unsaved", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        comment = comment!(team.owner, task, "Original")
        view = conn |> open(@host, team) |> ask(task)
        TelemetryHelpers.attach_telemetry(@taken)

        view |> edit(task, comment, "Rewritten") |> close()
        assert has_element?(view, @prompt)

        save_edit(view, task, comment, "Rewritten")

        refute has_element?(view, @prompt)
        assert has_element?(view, @dialog)
        assert [%TaskComment{content: "Rewritten"}] = comments(task)
        # It is not a new comment.
        refute_received {:telemetry_event, @taken, _, _}

        # A new comment still being written keeps the question.
        view |> type(task, "Half a thought") |> edit(task, comment, "Again") |> close()
        save_edit(view, task, comment, "Again")

        assert has_element?(view, @prompt)
      end

      test "asks before discarding a staged file", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)

        view
        |> file_input(composer(task), :comment_attachments, [
          %{name: "notes.txt", content: "hello", type: "text/plain"}
        ])
        |> render_upload("notes.txt")

        close(view)

        assert has_element?(view, @prompt)
      end

      test "opening a comment while one is open keeps the open one and its text (D543)",
           %{conn: conn, team: team} do
        [task, other] = [claim(team), claim(team)]
        view = conn |> open(@host, team) |> ask(task) |> type(task, "Half a thought")

        assert has_element?(view, "#comment-task-button-#{other.id}")

        for %{id: id} <- [other, task] do
          render_click(view, "open_comment", %{"id" => id})
          assert has_element?(view, composer(task) <> " textarea", "Half a thought")
        end

        refute has_element?(view, thread(other))
      end

      test "a discard nobody was asked about keeps the text (D543)", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task) |> type(task, "Half a thought")

        render_click(view, "discard_comment", %{})
        assert has_element?(view, composer(task) <> " textarea", "Half a thought")

        # Nor after Keep editing took the question away.
        view |> close() |> click("[data-comment-keep]")
        render_click(view, "discard_comment", %{})
        assert has_element?(view, composer(task) <> " textarea", "Half a thought")
      end

      test "a dialog opened again starts with an empty draft", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task) |> type(task, "Left behind")
        entry = thread(task) <> " progress"

        view
        |> file_input(composer(task), :comment_attachments, [
          %{name: "notes.txt", content: "hello", type: "text/plain"}
        ])
        |> render_upload("notes.txt")

        assert has_element?(view, entry)

        # A second opening keeps the thread's component id.
        view |> close() |> click("[data-comment-discard]")
        ask(view, task)

        refute has_element?(view, composer(task) <> " textarea", "Left behind")
        refute has_element?(view, entry)
      end

      test "action_taken is emitted with action comment after a save", %{conn: conn, team: team} do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task)
        TelemetryHelpers.attach_telemetry(@taken)

        # The changeset refuses an empty comment, so nothing was done.
        submit(view, task, "   ")
        assert comments(task) == []
        refute_receive {:telemetry_event, @taken, _, _}

        submit(view, task, "Done")

        assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
        assert metadata == %{action: :comment, result: :ok}
        refute_receive {:telemetry_event, @taken, _, _}
      end

      test "keeps the dialog when the task is released or archived under it", %{
        conn: conn,
        user: user,
        team: team
      } do
        task = claim(team)
        view = conn |> open(@host, team) |> ask(task) |> type(task, "Before you go")
        scope = Scope.for_user(user)

        {:ok, released} = Tasks.release_task_as_owner(scope, task)
        {:ok, _archived} = Tasks.archive_task(released)
        send(view.pid, if(@host == :page, do: :refresh, else: :refresh_agents_data))
        render(view)

        assert has_element?(view, @dialog, task.identifier)
        assert has_element?(view, composer(task) <> " textarea", "Before you go")
        submit(view, task, "Before you go")
        assert [%TaskComment{}] = comments(task)
      end

      test "Agents page: a comment on a task deleted in another session keeps its text", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        comment!(team.owner, task, "Older comment")
        view = conn |> open(@host, team) |> ask(task) |> type(task, "Hard to write")

        {:ok, _deleted} =
          task.id |> Tasks.get_task!() |> Tasks.delete_task(user_fixture())

        submit(view, task, "Hard to write again")

        unsent = thread(task) <> "-unsent"
        assert render(view) =~ "Task not found"
        assert has_element?(view, unsent, "This task was deleted.")
        assert has_element?(view, unsent <> " textarea[readonly]", "Hard to write again")
        refute has_element?(view, composer(task))
        refute render(view) =~ "Older comment"

        # The page reloads after the deletion, and the dialog stays.
        send(view.pid, if(@host == :page, do: :refresh, else: :refresh_agents_data))
        render(view)
        assert has_element?(view, unsent <> " textarea", "Hard to write again")

        # The text on screen is asked about like any draft.
        close(view)
        assert has_element?(view, @prompt)
        assert has_element?(view, unsent <> " textarea", "Hard to write again")
        click(view, "[data-comment-discard]")
        refute has_element?(view, @dialog)
      end

      test "an edit of a comment deleted elsewhere keeps its text and is asked about", %{
        conn: conn,
        team: team
      } do
        task = claim(team)
        comment = comment!(team.owner, task, "Original")
        view = conn |> open(@host, team) |> ask(task) |> edit(task, comment, "Rewritten")

        {:ok, _} = team.owner |> Scope.for_user() |> Tasks.delete_comment(comment)

        kept = thread(task) <> "-unsent-edit"
        assert eventually?(fn -> has_element?(view, kept <> " textarea", "Rewritten") end)
        assert has_element?(view, kept, "This comment no longer exists")

        close(view)
        assert has_element?(view, @prompt)
      end

      test "closes the dialog of a member removed from the board", %{conn: conn, user: user} do
        theirs = shared_team(user, :modify)
        task = claim(theirs)
        view = conn |> open(@host, theirs) |> ask(task) |> type(task, "Unsent")

        {:ok, _} = Boards.remove_user_from_board(theirs.board, user, theirs.owner)

        # The full page leaves altogether; the inline one only drops the dialog.
        if @host == :page do
          assert_redirect(view, ~p"/agents")
        else
          assert eventually?(fn -> not has_element?(view, @dialog) end)
        end
      end

      test "shows a removed member nothing newer before the access change arrives", %{
        conn: conn,
        user: user
      } do
        theirs = shared_team(user, :modify)
        task = claim(theirs)
        view = conn |> open(@host, theirs) |> ask(task)
        drop_membership(theirs.board, user)

        comment!(theirs.owner, task, "Private")
        render(view)

        refute render(view) =~ "Private"
      end

      test "a thread read again for a removed member closes and shows nothing", %{
        conn: conn,
        user: user
      } do
        theirs = shared_team(user, :modify)
        task = claim(theirs)
        view = conn |> open(@host, theirs) |> ask(task)
        drop_membership(theirs.board, user)
        comment!(theirs.owner, task, "Private")

        # What any re-render of the page does to an open thread.
        Phoenix.LiveView.send_update(view.pid, CommentThreadComponent,
          id: CommentThreadComponent.dom_id(:agent_panel, task.id),
          refresh: true
        )

        render(view)

        refute render(view) =~ "Private"
        refute has_element?(view, @dialog)
      end

      test "opens nothing for a forged, unknown or lost task", %{conn: conn, user: user} do
        theirs = shared_team(user, :modify)
        task = claim(theirs)
        view = open(conn, @host, theirs)

        for params <- [%{}, %{"id" => "abc"}, %{"id" => task.id + 1000}, %{"id" => [1]}] do
          render_click(view, "open_comment", params)
          refute has_element?(view, @dialog)
        end

        render_click(view, "keep_comment", %{})
        render_click(view, "discard_comment", %{})

        drop_membership(theirs.board, user)
        render_click(view, "open_comment", %{"id" => task.id})
        refute has_element?(view, @dialog)
      end
    end
  end

  test "AgentsLive.Live refuses a forged comment from a non-member", %{conn: conn, user: user} do
    theirs = shared_team(user, :modify)
    task = claim(theirs)
    view = conn |> open(:page, theirs) |> ask(task)

    drop_membership(theirs.board, user)
    submit(view, task, "Let me in")

    assert render(view) =~ "You must be a board member to comment on this task"
    assert has_element?(view, composer(task) <> " textarea", "Let me in")
    assert comments(task) == []
  end

  test "Two viewers commenting on one task from the panel both appear", %{
    conn: conn,
    team: team
  } do
    watcher = user_fixture()
    {:ok, _} = Boards.add_user_to_board(team.board, watcher, :read_only, team.owner)
    task = claim(team)
    mine = conn |> open(:wall, team) |> ask(task)
    theirs = build_conn() |> log_in_user(watcher) |> open(:page, team) |> ask(task)

    submit(mine, task, "First viewer")
    submit(theirs, task, "Second viewer")

    for view <- [mine, theirs], content <- ["First viewer", "Second viewer"] do
      assert eventually?(fn ->
               has_element?(view, thread(task) <> " [data-comment]", content)
             end)
    end
  end

  test "a replay offers no comment and ignores a forged one", %{conn: conn, team: team} do
    task = claim(team)
    key = AgentKey.encode({@agent, to_string(team.owner.id)})
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}/tasks/#{task.id}")

    refute has_element?(view, @button)
    render_click(view, "open_comment", %{"id" => task.id})

    refute has_element?(view, @dialog)
  end

  test "the wall with no panel open opens no comment dialog", %{conn: conn, team: team} do
    task = claim(team)
    view = open(conn, :wall, team)

    # The click comes from the panel that has closed.
    view |> element("[data-wall-panel-close]") |> render_click()
    render_click(view, "open_comment", %{"id" => task.id})

    refute has_element?(view, @dialog)
  end

  test "closing the wall's panel keeps the open draft", %{conn: conn, team: team} do
    task = claim(team)
    view = conn |> open(:wall, team) |> ask(task) |> type(task, "Still here")

    view |> element("[data-wall-panel-close]") |> render_click()

    refute has_element?(view, "[data-wall-panel]")
    assert has_element?(view, composer(task) <> " textarea", "Still here")
  end
end
