defmodule KanbanWeb.API.Me.TaskControllerTest do
  @moduledoc """
  Tests for `GET /api/me/tasks/:id`, `POST /api/me/tasks/:id/comments`,
  `POST /api/me/tasks/:id/move_to_backlog` and `POST /api/me/tasks`
  (`KanbanWeb.API.Me.TaskController`), W2760.
  """
  # async: false - some tests switch the global :plans_enforced application env on.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [order_by: 2, where: 2, where: 3]
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Devices.Nonce
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskHistory
  alias KanbanWeb.API.Me.Idempotent

  @forbidden %{"error" => "Forbidden", "message" => "This needs write access to the board."}
  @not_found %{"error" => "Not Found"}
  @locales ~w(de en es fr ja pt zh)

  setup do
    user = user_fixture(%{name: "Sam Rivera"})
    scope = user_scope_fixture(user)
    {_phone, phone} = device_with_tokens_fixture(scope, %{device_class: :phone})
    board = ai_optimized_board_fixture(user)

    %{user: user, scope: scope, board: board, cols: columns(board), phone: phone.access_token}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp authed(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp api_get(token, path), do: token |> authed() |> get(path)

  defp post_json(token, path, body) do
    token
    |> authed()
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end

  defp comment(token, task_id, body),
    do: post_json(token, "/api/me/tasks/#{task_id}/comments", body)

  defp move(token, task_id), do: post_json(token, "/api/me/tasks/#{task_id}/move_to_backlog", %{})
  defp capture(token, body), do: post_json(token, "/api/me/tasks", body)

  defp capture(token, body, key) do
    token
    |> authed()
    |> put_req_header("content-type", "application/json")
    |> with_key(key)
    |> post("/api/me/tasks", Jason.encode!(body))
  end

  # A list is the header sent once per value, as a client that repeats it does.
  defp with_key(conn, keys) when is_list(keys) do
    headers = Enum.map(keys, &{"idempotency-key", &1})
    %{conn | req_headers: headers ++ conn.req_headers}
  end

  defp with_key(conn, key), do: put_req_header(conn, "idempotency-key", key)

  defp add_comments!(scope, task, count) do
    for n <- 1..count do
      {:ok, comment} = Tasks.create_comment(scope, task, %{"content" => "comment #{n}"})
      comment
    end
  end

  defp member_token(board, owner, access, attrs \\ %{}) do
    member = user_fixture()
    {:ok, _} = Boards.add_user_to_board(board, member, access, owner)
    {_device, tokens} = device_with_tokens_fixture(user_scope_fixture(member), attrs)
    {member, tokens.access_token}
  end

  defp token_with_locale(scope, locale) do
    {_device, tokens} = device_with_tokens_fixture(scope, %{locale: locale})
    tokens.access_token
  end

  defp translated(locale, error) do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      KanbanWeb.CoreComponents.translate_error(error)
    end)
  end

  defp into_org_workspace!(user, board) do
    organization = organization_fixture()
    organization_member_fixture(organization, user)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, user)
    board |> Ecto.Changeset.change(workspace_id: workspace.id) |> Repo.update!()
    workspace
  end

  defp capture_body(board, attrs \\ %{}) do
    Map.merge(%{"board_id" => board.id, "type" => "work", "title" => "Captured"}, attrs)
  end

  describe "GET /api/me/tasks/:id" do
    test "shows a task with its last 20 comments", ctx do
      task =
        task_fixture(ctx.cols["Ready"], %{
          description: "Why it matters",
          acceptance_criteria: "One\nTwo",
          security_considerations: ["Never log the token"],
          key_files: [%{file_path: "lib/a.ex", note: "Edit", position: 0}]
        })

      comments = add_comments!(ctx.scope, task, 21)

      assert %{"data" => data} =
               ctx.phone |> api_get("/api/me/tasks/#{task.id}") |> json_response(200)

      assert data["id"] == task.id
      assert data["identifier"] == task.identifier
      assert data["title"] == task.title
      assert data["type"] == "work"
      assert data["board_id"] == ctx.board.id
      assert data["column"] == %{"id" => ctx.cols["Ready"].id, "name" => "Ready"}
      assert data["description"] == "Why it matters"
      assert data["acceptance_criteria"] == "One\nTwo"
      assert data["security_considerations"] == ["Never log the token"]

      assert data["key_files"] == [
               %{"file_path" => "lib/a.ex", "note" => "Edit", "position" => 0}
             ]

      assert data["created_via"] == nil
      assert data["archived_at"] == nil

      # 21 comments: the last 20, oldest first, the first one left out.
      assert data["has_more_comments"] == true

      assert Enum.map(data["comments"], & &1["id"]) ==
               comments |> Enum.drop(1) |> Enum.map(& &1.id)

      assert %{"content" => "comment 2", "author_name" => "Sam Rivera"} = hd(data["comments"])

      # Exactly 20 comments: all of them, and nothing more.
      other = task_fixture(ctx.cols["Ready"])
      add_comments!(ctx.scope, other, 20)

      assert %{"data" => %{"comments" => twenty, "has_more_comments" => false}} =
               ctx.phone |> api_get("/api/me/tasks/#{other.id}") |> json_response(200)

      assert length(twenty) == 20
    end

    test "a read-only member reads the task, and an archived task shows archived_at", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, archived} = Tasks.archive_task(task)
      {_reader, token} = member_token(ctx.board, ctx.user, :read_only)

      assert %{"data" => %{"archived_at" => archived_at}} =
               token |> api_get("/api/me/tasks/#{archived.id}") |> json_response(200)

      assert archived_at
    end

    test "answers no-store", ctx do
      task = task_fixture(ctx.cols["Ready"])
      conn = api_get(ctx.phone, "/api/me/tasks/#{task.id}")
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end
  end

  describe "GET /api/me/tasks/:id and the task's attachments (W3445)" do
    defp attachments(token, task_id) do
      %{"data" => data} = token |> api_get("/api/me/tasks/#{task_id}") |> json_response(200)
      data["attachments"]
    end

    test "the detail lists attachments", ctx do
      task = task_fixture(ctx.cols["Ready"])

      photo =
        attachment_fixture(task, %{
          filename: "sync button.png",
          content_type: "image/png",
          byte_size: 2_048,
          uploaded_by: ctx.user,
          inserted_at: ~N[2026-12-30 14:05:09]
        })

      assert attachments(ctx.phone, task.id) == [
               %{
                 "id" => photo.id,
                 "filename" => "sync button.png",
                 "content_type" => "image/png",
                 "byte_size" => 2_048,
                 "sha256" => photo.sha256,
                 "comment_id" => nil,
                 "uploaded_at" => "2026-12-30T14:05:09Z",
                 "uploaded_by_name" => "Sam Rivera"
               }
             ]
    end

    test "a task with none answers an empty list", ctx do
      task = task_fixture(ctx.cols["Ready"])
      # Another task's file is not this one's.
      attachment_fixture(task_fixture(ctx.cols["Ready"]))

      assert attachments(ctx.phone, task.id) == []
    end

    test "they are listed oldest first, and by id within one second", ctx do
      task = task_fixture(ctx.cols["Ready"])
      at = fn second -> NaiveDateTime.new!(~D[2026-12-30], Time.new!(9, 0, second)) end

      newest = attachment_fixture(task, %{inserted_at: at.(30)})
      oldest = attachment_fixture(task, %{inserted_at: at.(10)})
      second = attachment_fixture(task, %{inserted_at: at.(20)})
      third = attachment_fixture(task, %{inserted_at: at.(20)})

      assert ctx.phone |> attachments(task.id) |> Enum.map(& &1["id"]) ==
               [oldest.id, second.id, third.id, newest.id]
    end

    test "a file on a comment is listed with that comment's id", ctx do
      task = task_fixture(ctx.cols["Ready"])
      [comment] = add_comments!(ctx.scope, task, 1)
      attachment_fixture(task, %{comment: comment})

      assert [%{"comment_id" => comment_id}] = attachments(ctx.phone, task.id)
      assert comment_id == comment.id
    end

    test "who added it is their name, else their email address", ctx do
      task = task_fixture(ctx.cols["Ready"])
      unnamed = user_fixture()
      attachment_fixture(task, %{uploaded_by: ctx.user})
      attachment_fixture(task, %{uploaded_by: unnamed})

      assert ctx.phone |> attachments(task.id) |> Enum.map(& &1["uploaded_by_name"]) ==
               ["Sam Rivera", unnamed.email]
    end

    test "nobody is named once the account that added it is deleted", ctx do
      task = task_fixture(ctx.cols["Ready"])
      leaver = user_fixture(%{name: "Lee Verne"})
      attachment_fixture(task, %{uploaded_by: leaver})
      assert [%{"uploaded_by_name" => "Lee Verne"}] = attachments(ctx.phone, task.id)

      Repo.delete!(leaver)

      assert [%{"uploaded_by_name" => nil}] = attachments(ctx.phone, task.id)
    end

    test "no storage path and no byte of the file is in the answer", ctx do
      task = task_fixture(ctx.cols["Ready"])
      file = stored_attachment_fixture(task, "the bytes themselves", %{uploaded_by: ctx.user})

      conn = api_get(ctx.phone, "/api/me/tasks/#{task.id}")

      assert conn |> response(200) =~ file.filename
      refute conn.resp_body =~ file.storage_key
      refute conn.resp_body =~ "storage"
      refute conn.resp_body =~ "the bytes themselves"
      refute conn.resp_body =~ Base.encode64("the bytes themselves")
    end

    test "a member who cannot read the board gets 404, with or without files", ctx do
      task = task_fixture(ctx.cols["Ready"])
      attachment_fixture(task)
      {_device, stranger} = device_with_tokens_fixture(user_scope_fixture(user_fixture()), %{})

      assert stranger.access_token
             |> api_get("/api/me/tasks/#{task.id}")
             |> json_response(404) == @not_found
    end

    test "one read lists them, however many there are", ctx do
      few = task_fixture(ctx.cols["Ready"])
      many = task_fixture(ctx.cols["Ready"])
      attachment_fixture(few, %{uploaded_by: ctx.user})
      for _ <- 1..5, do: attachment_fixture(many, %{uploaded_by: user_fixture()})

      count = fn task ->
        {listed, sql} = sql_of(fn -> attachments(ctx.phone, task.id) end)
        {length(listed), length(sql), Enum.count(sql, &(&1 =~ ~s(FROM "task_attachments")))}
      end

      assert {1, queries, 1} = count.(few)
      assert {5, ^queries, 1} = count.(many)
    end

    test "a board outside the plan lists none and counts no refusal", ctx do
      task = task_fixture(ctx.cols["Ready"])
      attachment_fixture(task)
      enforce_plans()
      attach_telemetry([:kanban, :plan, :feature_refused])

      assert attachments(ctx.phone, task.id) == []
      refute_received {:telemetry_event, _event, _measurements, _metadata}

      into_org_workspace!(ctx.user, ctx.board)
      assert [_kept] = attachments(ctx.phone, task.id)
    end

    test "a new task has none, and a repeated capture lists what it has by now", ctx do
      body = capture_body(ctx.board)
      key = Ecto.UUID.generate()

      assert %{"data" => %{"id" => id, "attachments" => []}} =
               ctx.phone |> capture(body, key) |> json_response(201)

      file = Task |> Repo.get!(id) |> attachment_fixture()

      assert %{"data" => %{"id" => ^id, "attachments" => [%{"id" => file_id}]}} =
               ctx.phone |> capture(body, key) |> json_response(201)

      assert file_id == file.id
    end
  end

  describe "a task on an unseen board answers 404" do
    test "on every task route, for a foreign, missing or malformed id", ctx do
      owner = user_fixture()
      foreign_board = ai_optimized_board_fixture(owner)
      foreign = task_fixture(columns(foreign_board)["Ready"])

      for id <- [foreign.id, 9_999_999_999, "abc", "0", "99999999999999999999"] do
        assert ctx.phone |> api_get("/api/me/tasks/#{id}") |> json_response(404) == @not_found
        assert ctx.phone |> comment(id, %{content: "hi"}) |> json_response(404) == @not_found
        assert ctx.phone |> move(id) |> json_response(404) == @not_found
      end

      assert Tasks.list_comments(foreign) == []
      assert Repo.reload!(foreign).column_id == columns(foreign_board)["Ready"].id
    end

    test "a public board the person is not a member of is not theirs", ctx do
      owner = user_fixture()
      public = ai_optimized_board_fixture(owner)
      public |> Ecto.Changeset.change(read_only: true) |> Repo.update!()
      task = task_fixture(columns(public)["Ready"])

      assert ctx.phone |> api_get("/api/me/tasks/#{task.id}") |> json_response(404) == @not_found

      assert ctx.phone |> capture(capture_body(public)) |> json_response(404) == @not_found
    end

    test "a missing id and a task on an unseen board run the same queries on every route", ctx do
      foreign = task_fixture(columns(ai_optimized_board_fixture(user_fixture()))["Ready"])
      missing = foreign.id + 1_000_000
      seen = task_fixture(ctx.cols["Ready"])

      requests = [
        &api_get(ctx.phone, "/api/me/tasks/#{&1}"),
        &comment(ctx.phone, &1, %{content: "hi"}),
        &move(ctx.phone, &1)
      ]

      # A first request warms the token's last-used write, which would
      # otherwise run once on whichever request comes first.
      api_get(ctx.phone, "/api/me/tasks/#{seen.id}")

      for request <- requests do
        {missing_conn, missing_sql} = sql_of(fn -> request.(missing) end)
        {foreign_conn, foreign_sql} = sql_of(fn -> request.(foreign.id) end)
        {_seen_conn, seen_sql} = sql_of(fn -> request.(seen.id) end)

        assert json_response(missing_conn, 404) == @not_found
        assert missing_conn.resp_body == foreign_conn.resp_body
        # The same queries, so the same count, in the same order.
        assert foreign_sql == missing_sql

        # Non-vacuous: a task the person can see does go on to more reads.
        assert length(seen_sql) > length(missing_sql)
      end
    end

    test "capture into a board the person cannot see answers 404", ctx do
      foreign_board = ai_optimized_board_fixture(user_fixture())

      for board_id <- [foreign_board.id, 9_999_999_999] do
        assert ctx.phone
               |> capture(%{"board_id" => board_id, "type" => "work", "title" => "x"})
               |> json_response(404) == @not_found
      end

      refute Repo.get_by(Task, title: "x")
    end
  end

  describe "POST /api/me/tasks/:id/comments" do
    test "comments on a task the person can see", ctx do
      task = task_fixture(ctx.cols["Ready"])

      conn =
        comment(ctx.phone, task.id, %{
          "content" => "Keep the old column",
          "task_id" => 1,
          "author_user_id" => 1,
          "author_agent_name" => "Forged"
        })

      assert %{"data" => data} = json_response(conn, 201)
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      assert %{
               "task_id" => task_id,
               "content" => "Keep the old column",
               "author_name" => "Sam Rivera",
               "author_agent_name" => nil
             } = data

      assert task_id == task.id

      # Stored as the web stores it: by the person, with the text as sent.
      assert [stored] = Tasks.list_comments(task)
      assert stored.id == data["id"]
      assert stored.content == "Keep the old column"
      assert stored.author_user_id == ctx.user.id
      assert stored.author_agent_name == nil
    end

    test "a read-only member may comment, as on the web", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {reader, token} = member_token(ctx.board, ctx.user, :read_only)

      assert %{"data" => %{"content" => "Me too"}} =
               token |> comment(task.id, %{content: "Me too"}) |> json_response(201)

      assert [%{author_user_id: author}] = Tasks.list_comments(task)
      assert author == reader.id
    end

    test "a blank comment answers 422", ctx do
      task = task_fixture(ctx.cols["Ready"])
      blank = %{"errors" => %{"content" => ["can't be blank"]}}

      for body <- [%{content: ""}, %{content: "   "}, %{content: "​"}, %{}] do
        assert ctx.phone |> comment(task.id, body) |> json_response(422) == blank
      end

      assert %{"errors" => %{"content" => ["should be at most 10000 character(s)"]}} =
               ctx.phone
               |> comment(task.id, %{content: String.duplicate("a", 10_001)})
               |> json_response(422)

      assert %{"errors" => %{"content" => ["is invalid"]}} =
               ctx.phone |> comment(task.id, %{content: 42}) |> json_response(422)

      assert Tasks.list_comments(task) == []
    end

    test "Pull the Rug: a task deleted before the comment answers 404", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, _} = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())

      assert ctx.phone |> comment(task.id, %{content: "Too late"}) |> json_response(404) ==
               @not_found
    end

    test "Pull the Rug: a task deleted, or the person removed, after the lookup answers 404",
         ctx do
      gone = task_fixture(ctx.cols["Ready"])

      conn =
        pull_the_rug(
          fn -> {:ok, _} = Tasks.delete_task(gone, Kanban.AccountsFixtures.user_fixture()) end,
          fn -> comment(ctx.phone, gone.id, %{content: "Too late"}) end
        )

      assert json_response(conn, 404) == @not_found
      refute Repo.get(Task, gone.id)

      # The comment policy refuses a person removed in between; that is a 404
      # too, never a 403 that says the task is there.
      {member, token} = member_token(ctx.board, ctx.user, :modify)
      kept = task_fixture(ctx.cols["Ready"])

      conn =
        pull_the_rug(
          fn ->
            BoardUser
            |> Repo.get_by!(board_id: ctx.board.id, user_id: member.id)
            |> Repo.delete!()
          end,
          fn -> comment(token, kept.id, %{content: "Too late"}) end
        )

      assert json_response(conn, 404) == @not_found
      assert Tasks.list_comments(kept) == []
    end

    test "a mention's push and notification never carry the comment text", ctx do
      task = task_fixture(ctx.cols["Ready"])
      member = user_fixture(%{name: "Riley"})
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)

      secret = "the vendor contract number"

      assert %{"data" => %{"mentioned_user_ids" => [mentioned]}} =
               ctx.phone
               |> comment(task.id, %{content: "@[Riley](user:#{member.id}) #{secret}"})
               |> json_response(201)

      assert mentioned == member.id

      notifications = Repo.all(Kanban.Notifications.Notification)
      assert Enum.any?(notifications, &(&1.user_id == member.id and &1.event_type == :mentioned))

      for notification <- notifications do
        refute inspect(notification) =~ secret
      end

      jobs = Repo.all(Oban.Job)
      assert jobs != []

      for job <- jobs do
        refute inspect(job.args) =~ secret
      end
    end
  end

  describe "POST /api/me/tasks/:id/move_to_backlog" do
    test "moves a released task to Backlog", ctx do
      in_backlog = task_fixture(ctx.cols["Backlog"])
      task = task_fixture(ctx.cols["Ready"])
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      conn = move(ctx.phone, task.id)

      assert %{"data" => %{"moved" => true, "task" => card}} = json_response(conn, 200)
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
      assert card["id"] == task.id
      assert card["status"] == "open"

      moved = Repo.reload!(task)
      assert moved.column_id == ctx.cols["Backlog"].id
      assert moved.position > Repo.reload!(in_backlog).position
      assert card["position"] == moved.position

      assert Repo.get_by(TaskHistory,
               task_id: task.id,
               type: :move,
               from_column: "Ready",
               to_column: "Backlog"
             )

      assert_receive {Kanban.Tasks, :task_moved, %Task{id: task_id}}
      assert task_id == task.id

      # A retry moves nothing.
      assert %{"data" => %{"moved" => false, "task" => %{"id" => ^task_id}}} =
               ctx.phone |> move(task.id) |> json_response(200)

      assert Repo.reload!(task).position == moved.position
    end

    test "a task released by an agent's unclaim moves back", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)
      assert claimed.column_id == ctx.cols["Doing"].id
      {:ok, released} = Tasks.unclaim_task(claimed, ctx.user, "Needs a decision")
      assert released.column_id == ctx.cols["Ready"].id

      assert %{"data" => %{"moved" => true}} =
               ctx.phone |> move(task.id) |> json_response(200)

      assert Repo.reload!(task).column_id == ctx.cols["Backlog"].id
    end

    test "an expired claim moves back from Doing and is cleared; a live one stays", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)

      # A live claim is not the phone's to move.
      assert %{"error" => "not_movable"} = ctx.phone |> move(task.id) |> json_response(422)
      assert Repo.reload!(task).column_id == ctx.cols["Doing"].id

      claimed
      |> Ecto.Changeset.change(claim_expires_at: DateTime.utc_now(:second) |> DateTime.add(-60))
      |> Repo.update!()

      assert %{"data" => %{"moved" => true, "task" => %{"status" => "open"}}} =
               ctx.phone |> move(task.id) |> json_response(200)

      assert %Task{
               status: :open,
               claimed_at: nil,
               claim_expires_at: nil,
               assigned_to_id: nil
             } = moved = Repo.reload!(task)

      assert moved.column_id == ctx.cols["Backlog"].id

      assert Repo.get_by(TaskHistory, task_id: task.id, type: :move, from_column: "Doing")
    end

    test "refuses a task outside Ready, a goal and an archived task", ctx do
      doing = task_fixture(ctx.cols["Doing"])
      goal = task_fixture(ctx.cols["Ready"], %{type: :goal})
      archived = task_fixture(ctx.cols["Ready"])
      {:ok, _} = Tasks.archive_task(archived)

      not_movable = %{
        "error" => "not_movable",
        "message" =>
          "Only work and defect tasks in Ready, or in Doing with an expired claim, can be moved to Backlog."
      }

      assert ctx.phone |> move(doing.id) |> json_response(422) == not_movable
      assert ctx.phone |> move(goal.id) |> json_response(422) == not_movable
      assert ctx.phone |> move(archived.id) |> json_response(404) == @not_found

      assert Repo.reload!(doing).column_id == ctx.cols["Doing"].id
      assert Repo.reload!(goal).column_id == ctx.cols["Ready"].id
    end

    test "a read-only member is refused with 403 Forbidden", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {_reader, token} = member_token(ctx.board, ctx.user, :read_only)

      assert token |> move(task.id) |> json_response(403) == @forbidden
      assert Repo.reload!(task).column_id == ctx.cols["Ready"].id
    end

    test "Backlog's WIP limit and a missing Backlog column refuse the move", ctx do
      task = task_fixture(ctx.cols["Ready"])
      task_fixture(ctx.cols["Backlog"])
      ctx.cols["Backlog"] |> Ecto.Changeset.change(wip_limit: 1) |> Repo.update!()

      assert ctx.phone |> move(task.id) |> json_response(422) == %{
               "error" => "wip_limit_reached",
               "message" => "Backlog has no room for this task under its WIP limit."
             }

      ctx.cols["Backlog"] |> Ecto.Changeset.change(name: "Ideas", wip_limit: 0) |> Repo.update!()

      assert ctx.phone |> move(task.id) |> json_response(422) == %{
               "error" => "no_backlog_column",
               "message" => "This board has no Backlog column."
             }

      assert Repo.reload!(task).column_id == ctx.cols["Ready"].id
    end
  end

  describe "POST /api/me/tasks" do
    test "captures a work task into Backlog with created_via mobile", ctx do
      task_fixture(ctx.cols["Backlog"])
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      conn =
        capture(ctx.phone, capture_body(ctx.board, %{"description" => "One sentence about it."}))

      assert %{"data" => data} = json_response(conn, 201)
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      assert %{
               "title" => "Captured",
               "type" => "work",
               "status" => "open",
               "created_via" => "mobile",
               "description" => "One sentence about it.",
               "comments" => [],
               "has_more_comments" => false
             } = data

      assert data["column"] == %{"id" => ctx.cols["Backlog"].id, "name" => "Backlog"}

      task = Repo.get!(Task, data["id"])
      assert task.created_via == :mobile
      assert task.created_by_id == ctx.user.id
      assert task.column_id == ctx.cols["Backlog"].id
      assert task.identifier == data["identifier"]
      assert task.position == 1

      assert_receive {Kanban.Tasks, :task_created, %Task{id: created_id}}
      assert created_id == task.id
    end

    test "captures a defect, and ignores every field the app form does not have", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      other = user_fixture()

      body =
        capture_body(ctx.board, %{
          "type" => "defect",
          "parent_id" => goal.id,
          "identifier" => "W1",
          "status" => "completed",
          "column_id" => ctx.cols["Ready"].id,
          "assigned_to_id" => other.id,
          "created_via" => "web",
          "needs_review" => true,
          "position" => 0,
          "created_by_id" => other.id
        })

      assert %{"data" => %{"id" => id, "type" => "defect"}} =
               ctx.phone |> capture(body) |> json_response(201)

      task = Repo.get!(Task, id)
      assert task.parent_id == nil
      assert task.identifier != "W1"
      assert task.status == :open
      assert task.column_id == ctx.cols["Backlog"].id
      assert task.assigned_to_id == nil
      assert task.created_via == :mobile
      assert task.needs_review == false
      assert task.created_by_id == ctx.user.id
    end

    test "refuses type goal on capture", ctx do
      assert ctx.phone
             |> capture(capture_body(ctx.board, %{"type" => "goal"}))
             |> json_response(422) == %{"errors" => %{"type" => ["is invalid"]}}

      refute Repo.get_by(Task, title: "Captured")
    end

    test "refuses a body without board_id, type or title", ctx do
      assert %{"errors" => errors} =
               ctx.phone |> capture(%{"description" => "x"}) |> json_response(422)

      assert errors == %{
               "board_id" => ["can't be blank"],
               "type" => ["can't be blank"],
               "title" => ["can't be blank"]
             }

      assert %{"errors" => %{"board_id" => ["is invalid"]}} =
               ctx.phone
               |> capture(capture_body(ctx.board, %{"board_id" => "x"}))
               |> json_response(422)
    end

    test "a title at the 255 limit is captured and one over it is refused", ctx do
      at_limit = String.duplicate("t", 255)

      assert %{"data" => %{"title" => ^at_limit}} =
               ctx.phone
               |> capture(capture_body(ctx.board, %{"title" => at_limit}))
               |> json_response(201)

      assert %{"errors" => %{"title" => ["should be at most 255 character(s)"]}} =
               ctx.phone
               |> capture(capture_body(ctx.board, %{"title" => at_limit <> "t"}))
               |> json_response(422)
    end

    test "a read-only member is refused with 403 Forbidden", ctx do
      {_reader, token} = member_token(ctx.board, ctx.user, :read_only)

      assert token |> capture(capture_body(ctx.board)) |> json_response(403) == @forbidden
      refute Repo.get_by(Task, title: "Captured")
    end

    test "Backlog's WIP limit and a missing Backlog column refuse the capture", ctx do
      task_fixture(ctx.cols["Backlog"])
      ctx.cols["Backlog"] |> Ecto.Changeset.change(wip_limit: 1) |> Repo.update!()

      assert %{"error" => "wip_limit_reached"} =
               ctx.phone |> capture(capture_body(ctx.board)) |> json_response(422)

      ctx.cols["Backlog"] |> Ecto.Changeset.change(name: "Ideas", wip_limit: 0) |> Repo.update!()

      assert %{"error" => "no_backlog_column"} =
               ctx.phone |> capture(capture_body(ctx.board)) |> json_response(422)

      refute Repo.get_by(Task, title: "Captured")
    end
  end

  describe "POST /api/me/tasks with an Idempotency-Key (W3443)" do
    @key "4f8e2a6c-1b3d-4e5f-8a7b-9c0d1e2f3a4b"
    @reused %{
      "error" => "idempotency_key_reused",
      "message" => "This Idempotency-Key was already used for another task. Send a new key."
    }

    defp captured, do: Task |> where([t], t.created_via == :mobile) |> order_by(:id) |> Repo.all()
    defp captured_count, do: length(captured())
    defp nonces, do: Repo.all(Nonce)

    # Runs `fun` once, in the test process, right after its first query on
    # `device_nonces`: the request has found no stored result and not yet
    # claimed the key.
    defp after_first_lookup(fun) do
      test_pid = self()
      handler_id = "first-nonce-lookup-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid and metadata[:source] == "device_nonces" do
            :telemetry.detach(handler_id)
            fun.()
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)
    end

    # A whole capture from another process, answered before this returns.
    defp capture_meanwhile(token, body, key) do
      test_pid = self()

      after_first_lookup(fn ->
        request = Elixir.Task.async(fn -> capture(token, body, key) end)
        response = Elixir.Task.await(request)
        send(test_pid, {:meanwhile, response.status, Jason.decode!(response.resp_body)})
      end)
    end

    test "a repeated capture answers with the first task", ctx do
      body = capture_body(ctx.board, %{"description" => "One sentence about it."})
      first = ctx.phone |> capture(body, @key) |> json_response(201)
      assert first["data"]["title"] == "Captured"

      # The answer was lost: the app sends the same task again, and again.
      repeat = capture(ctx.phone, body, @key)
      assert json_response(repeat, 201) == first
      assert get_resp_header(repeat, "cache-control") == ["private, no-store"]
      assert ctx.phone |> capture(body, @key) |> json_response(201) == first

      assert [%Task{id: id}] = captured()
      assert id == first["data"]["id"]
    end

    test "only one task and one telemetry event exist after the repeat", ctx do
      attach_telemetry([:kanban, :task, :creation])
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      %{"data" => %{"id" => id}} =
        ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      assert_received {:telemetry_event, [:kanban, :task, :creation], %{count: 1},
                       %{task_id: ^id}}

      refute_received {:telemetry_event, [:kanban, :task, :creation], _, _}
      assert_received {Kanban.Tasks, :task_created, %Task{id: ^id}}
      refute_received {Kanban.Tasks, :task_created, _}

      assert captured_count() == 1
      assert TaskHistory |> where(task_id: ^id) |> Repo.aggregate(:count) == 1
      assert length(nonces()) == 1
    end

    test "the nonce row holds the task's id and a digest, never its title or text", ctx do
      body = capture_body(ctx.board, %{"title" => "Zebra", "description" => "Giraffe"})
      %{"data" => %{"id" => id}} = ctx.phone |> capture(body, @key) |> json_response(201)

      assert [%Nonce{kind: :idempotency, response_status: 201, response_body: stored} = row] =
               nonces()

      assert %{"task_id" => ^id, "request_sha256" => _digest} = stored
      assert map_size(stored) == 2

      text = row |> Map.from_struct() |> Map.delete(:__meta__) |> inspect(limit: :infinity)
      for secret <- ["Zebra", "Giraffe", @key], do: refute(text =~ secret)
    end

    test "a repeat with the fields in another order or an ignored key is the same task", ctx do
      first = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      again =
        capture_body(ctx.board, %{
          "board_id" => to_string(ctx.board.id),
          "description" => nil,
          "status" => "completed"
        })

      assert ctx.phone |> capture(again, @key) |> json_response(201) == first
      assert captured_count() == 1
    end

    test "a call with no key makes a task each time", ctx do
      first = ctx.phone |> capture(capture_body(ctx.board)) |> json_response(201)
      second = ctx.phone |> capture(capture_body(ctx.board)) |> json_response(201)

      refute first["data"]["id"] == second["data"]["id"]
      assert captured_count() == 2
      assert nonces() == []
    end

    test "a call with no key after one with a key makes its own task", ctx do
      first = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)
      second = ctx.phone |> capture(capture_body(ctx.board)) |> json_response(201)

      refute first["data"]["id"] == second["data"]["id"]
      assert length(nonces()) == 1
    end

    test "another key makes another task from the same body", ctx do
      first = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)
      second = ctx.phone |> capture(capture_body(ctx.board), "another") |> json_response(201)

      refute first["data"]["id"] == second["data"]["id"]
      assert captured_count() == 2
    end

    test "a changed body with the same key is refused", ctx do
      other_board = ai_optimized_board_fixture(ctx.user)
      body = capture_body(ctx.board, %{"description" => "First"})
      assert ctx.phone |> capture(body, @key) |> json_response(201)

      for change <- [
            %{"title" => "Captured again"},
            %{"title" => "captured"},
            %{"description" => "Second"},
            %{"description" => nil},
            %{"type" => "defect"},
            %{"board_id" => other_board.id}
          ] do
        assert ctx.phone |> capture(Map.merge(body, change), @key) |> json_response(409) ==
                 @reused,
               inspect(change)
      end
    end

    test "the refusal makes no task", ctx do
      first = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)
      [row] = nonces()

      other = capture_body(ctx.board, %{"title" => "Something else"})
      assert ctx.phone |> capture(other, @key) |> json_response(409) == @reused

      assert captured_count() == 1
      refute Repo.get_by(Task, title: "Something else")

      # The first task still answers its own retry, and a new key sends the other.
      assert nonces() == [row]
      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201) == first
      assert ctx.phone |> capture(other, "another") |> json_response(201)
    end

    test "text moved between the title and the description is a changed body", ctx do
      # Both read "Sync fails offline" when the fields are run together.
      body = capture_body(ctx.board, %{"title" => "Sync fails", "description" => " offline"})
      assert ctx.phone |> capture(body, @key) |> json_response(201)

      moved = capture_body(ctx.board, %{"title" => "Sync", "description" => " fails offline"})
      assert ctx.phone |> capture(moved, @key) |> json_response(409) == @reused
    end

    test "two devices may use the same key", ctx do
      {_tablet, tablet} = device_with_tokens_fixture(ctx.scope, %{device_class: :tablet})

      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      # The other device's body is its own: a changed one is not refused.
      other = capture_body(ctx.board, %{"title" => "From the tablet"})

      assert %{"data" => %{"title" => "From the tablet"}} =
               tablet.access_token |> capture(other, @key) |> json_response(201)

      assert length(nonces()) == 2
    end

    test "each device gets its own task", ctx do
      {_tablet, tablet} = device_with_tokens_fixture(ctx.scope, %{device_class: :tablet})
      body = capture_body(ctx.board)

      phone_task = ctx.phone |> capture(body, @key) |> json_response(201)
      tablet_task = tablet.access_token |> capture(body, @key) |> json_response(201)
      refute phone_task["data"]["id"] == tablet_task["data"]["id"]

      assert ctx.phone |> capture(body, @key) |> json_response(201) == phone_task
      assert tablet.access_token |> capture(body, @key) |> json_response(201) == tablet_task
      assert captured_count() == 2
    end

    test "a device of another account never gets the first person's task", ctx do
      {member, member_phone} = member_token(ctx.board, ctx.user, :modify)
      body = capture_body(ctx.board)

      mine = ctx.phone |> capture(body, @key) |> json_response(201)
      theirs = member_phone |> capture(body, @key) |> json_response(201)

      refute theirs["data"]["id"] == mine["data"]["id"]
      assert Repo.get!(Task, theirs["data"]["id"]).created_by_id == member.id
    end

    test "a stranger with the key and body gets the board's 404", ctx do
      {_device, stranger} = device_with_tokens_fixture(user_scope_fixture(user_fixture()))
      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      assert stranger.access_token
             |> capture(capture_body(ctx.board), @key)
             |> json_response(404) == @not_found

      assert captured_count() == 1
    end

    test "an empty, malformed or repeated key is a 400 and makes no task", ctx do
      for key <- ["", String.duplicate("k", 256), "has space", "tab\t", ["one", "two"]] do
        assert ctx.phone |> capture(capture_body(ctx.board), key) |> json_response(400) ==
                 %{"error" => "Bad Request", "message" => Idempotent.bad_key_message()},
               inspect(key)
      end

      assert captured() == []
      assert nonces() == []
    end

    test "the longest and the shortest key are accepted", ctx do
      for key <- [String.duplicate("k", 255), "k"] do
        first = ctx.phone |> capture(capture_body(ctx.board), key) |> json_response(201)
        assert ctx.phone |> capture(capture_body(ctx.board), key) |> json_response(201) == first
      end

      assert captured_count() == 2
    end

    test "a refused capture leaves the key unused for the corrected one", ctx do
      # Refused by the cast, by the task's own fields and by the WIP limit.
      task_fixture(ctx.cols["Backlog"])

      for title <- ["", String.duplicate("t", 256)] do
        assert %{"errors" => %{"title" => [_]}} =
                 ctx.phone
                 |> capture(capture_body(ctx.board, %{"title" => title}), @key)
                 |> json_response(422)
      end

      full = ctx.cols["Backlog"] |> Ecto.Changeset.change(wip_limit: 1) |> Repo.update!()

      assert %{"error" => "wip_limit_reached"} =
               ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(422)

      assert nonces() == []
      full |> Ecto.Changeset.change(wip_limit: 0) |> Repo.update!()

      corrected = capture_body(ctx.board, %{"title" => "Corrected"})

      assert %{"data" => %{"title" => "Corrected"}} =
               ctx.phone |> capture(corrected, @key) |> json_response(201)

      assert captured_count() == 1
    end

    test "a repeat is answered though Backlog filled up, was renamed or went read-only", ctx do
      {member, token} = member_token(ctx.board, ctx.user, :modify)
      first = token |> capture(capture_body(ctx.board), @key) |> json_response(201)

      ctx.cols["Backlog"] |> Ecto.Changeset.change(wip_limit: 1) |> Repo.update!()
      assert token |> capture(capture_body(ctx.board), @key) |> json_response(201) == first

      BoardUser
      |> Repo.get_by!(board_id: ctx.board.id, user_id: member.id)
      |> Ecto.Changeset.change(access: :read_only)
      |> Repo.update!()

      # They may still read the task, and no other one is made for them.
      assert token |> capture(capture_body(ctx.board), @key) |> json_response(201) == first
      assert token |> capture(capture_body(ctx.board), "another") |> json_response(403)

      ctx.cols["Backlog"]
      |> Repo.reload!()
      |> Ecto.Changeset.change(name: "Ideas")
      |> Repo.update!()

      renamed = token |> capture(capture_body(ctx.board), @key) |> json_response(201)
      assert renamed["data"]["id"] == first["data"]["id"]
      assert captured_count() == 1
    end

    test "a repeat after the task was deleted is a 404 and makes no other", ctx do
      %{"data" => %{"id" => id}} =
        ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      {:ok, _deleted} = Task |> Repo.get!(id) |> Tasks.delete_task(ctx.user)

      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(404) ==
               @not_found

      assert captured() == []
    end

    test "a repeat after the task moved and changed answers with it as it is now", ctx do
      %{"data" => %{"id" => id}} =
        ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      task = Repo.get!(Task, id)
      add_comments!(ctx.scope, task, 1)
      {:ok, _moved} = Tasks.move_task(task, ctx.cols["Ready"], 0)
      Task |> Repo.get!(id) |> Ecto.Changeset.change(title: "Renamed") |> Repo.update!()

      assert %{
               "data" => %{
                 "id" => ^id,
                 "title" => "Renamed",
                 "column" => %{"name" => "Ready"},
                 "comments" => [%{"content" => "comment 1"}]
               }
             } = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      assert captured_count() == 1
    end

    test "a repeat after the task moved to a board the person cannot see is a 404", ctx do
      %{"data" => %{"id" => id}} =
        ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      hidden = ai_optimized_board_fixture(user_fixture())
      column = Repo.get_by!(Column, board_id: hidden.id, name: "Backlog")
      Task |> Repo.get!(id) |> Ecto.Changeset.change(column_id: column.id) |> Repo.update!()

      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(404) ==
               @not_found

      assert captured_count() == 1
    end

    test "a repeat by a person who lost the board is a 404, changed body or not", ctx do
      {member, token} = member_token(ctx.board, ctx.user, :modify)
      assert token |> capture(capture_body(ctx.board), @key) |> json_response(201)

      BoardUser |> Repo.get_by!(board_id: ctx.board.id, user_id: member.id) |> Repo.delete!()

      assert token |> capture(capture_body(ctx.board), @key) |> json_response(404) == @not_found
      assert captured_count() == 1

      # A changed body is refused without a word about the first task.
      changed = capture_body(ctx.board, %{"title" => "Other"})
      assert token |> capture(changed, @key) |> json_response(409) == @reused
    end

    test "a key past its 24 hours makes a new task", ctx do
      first = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)
      Repo.update_all(Nonce, set: [expires_at: DateTime.add(DateTime.utc_now(:second), -1)])

      second = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)
      refute second["data"]["id"] == first["data"]["id"]

      # The key now answers with the second.
      assert ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201) == second
      assert length(nonces()) == 1
    end

    test "two calls at once make one task", ctx do
      answers =
        1..2
        |> Enum.map(fn _n ->
          Elixir.Task.async(fn ->
            response = capture(ctx.phone, capture_body(ctx.board), @key)
            {response.status, Jason.decode!(response.resp_body)}
          end)
        end)
        |> Enum.map(&Elixir.Task.await(&1, 10_000))

      assert [{201, first}, {201, first}] = answers
      assert [%Task{id: id}] = captured()
      assert first["data"]["id"] == id
    end

    test "the second call gets the first task or a clear retry answer", ctx do
      attach_telemetry([:kanban, :task, :creation])

      # The first call commits after the second found no stored result and
      # before it claims the key, so the claim itself sends it the first task.
      capture_meanwhile(ctx.phone, capture_body(ctx.board), @key)
      second = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      assert_received {:meanwhile, 201, ^second}
      assert captured_count() == 1
      assert_received {:telemetry_event, [:kanban, :task, :creation], _, _}
      refute_received {:telemetry_event, [:kanban, :task, :creation], _, _}
    end

    test "the second of two calls gets the first task though it took the last WIP place", ctx do
      ctx.cols["Backlog"] |> Ecto.Changeset.change(wip_limit: 1) |> Repo.update!()

      capture_meanwhile(ctx.phone, capture_body(ctx.board), @key)
      second = ctx.phone |> capture(capture_body(ctx.board), @key) |> json_response(201)

      assert_received {:meanwhile, 201, ^second}
      assert captured_count() == 1
    end

    test "two calls at once with one key and two bodies make one task and refuse one", ctx do
      capture_meanwhile(ctx.phone, capture_body(ctx.board), @key)
      other = capture_body(ctx.board, %{"title" => "Other"})

      assert ctx.phone |> capture(other, @key) |> json_response(409) == @reused
      assert_received {:meanwhile, 201, %{"data" => %{"title" => "Captured"}}}
      assert [%Task{title: "Captured"}] = captured()
    end
  end

  describe "Every Locale" do
    test "validation errors come back in the device's locale", ctx do
      task = task_fixture(ctx.cols["Ready"])

      # Non-vacuous: German really is translated.
      assert translated("de", {"can't be blank", [validation: :required]}) ==
               "darf nicht leer sein"

      for locale <- @locales do
        token = token_with_locale(ctx.scope, locale <> "-XX")
        blank = translated(locale, {"can't be blank", [validation: :required]})

        assert token |> comment(task.id, %{content: ""}) |> json_response(422) ==
                 %{"errors" => %{"content" => [blank]}},
               locale

        assert token
               |> capture(capture_body(ctx.board, %{"title" => ""}))
               |> json_response(422) == %{"errors" => %{"title" => [blank]}},
               locale

        invalid = translated(locale, {"is invalid", [validation: :inclusion]})

        assert token
               |> capture(capture_body(ctx.board, %{"type" => "goal"}))
               |> json_response(422) == %{"errors" => %{"type" => [invalid]}},
               locale

        too_long =
          translated(locale, {"should be at most %{count} character(s)", [count: 255]})

        assert token
               |> capture(capture_body(ctx.board, %{"title" => String.duplicate("t", 256)}))
               |> json_response(422) == %{"errors" => %{"title" => [too_long]}},
               locale
      end
    end

    test "an unknown language falls back to English", ctx do
      task = task_fixture(ctx.cols["Ready"])
      token = token_with_locale(ctx.scope, "ko-KR")

      assert token |> comment(task.id, %{content: ""}) |> json_response(422) ==
               %{"errors" => %{"content" => ["can't be blank"]}}
    end
  end

  describe "first action on a decision" do
    setup do
      attach_telemetry([:kanban, :decision, :acted_on])
      :ok
    end

    defp released_task!(ctx) do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)
      {:ok, released} = Tasks.unclaim_task(claimed, ctx.user, "Needs a decision")
      released
    end

    test "a reply on a released task emits acted_on via the device's platform", ctx do
      task = released_task!(ctx)

      assert ctx.phone |> comment(task.id, %{content: "On it"}) |> json_response(201)

      assert_receive {:telemetry_event, [:kanban, :decision, :acted_on], %{count: 1},
                      %{kind: :released, action: :reply, via: :ios, task_id: task_id}}

      assert task_id == task.id

      assert ctx.phone |> comment(task.id, %{content: "Again"}) |> json_response(201)
      refute_receive {:telemetry_event, [:kanban, :decision, :acted_on], _, _}
    end

    test "a move to Backlog of a released task emits acted_on with action move", ctx do
      task = released_task!(ctx)

      assert %{"data" => %{"moved" => true}} =
               ctx.phone |> move(task.id) |> json_response(200)

      assert_receive {:telemetry_event, [:kanban, :decision, :acted_on], _,
                      %{kind: :released, action: :move, via: :ios}}
    end

    test "a reply on a task that is no decision emits nothing", ctx do
      task = task_fixture(ctx.cols["Backlog"])
      # A decision on the same board that the reply does not touch.
      released = released_task!(ctx)

      assert ctx.phone |> comment(task.id, %{content: "Hello"}) |> json_response(201)
      refute_receive {:telemetry_event, [:kanban, :decision, :acted_on], _, _}
      assert Repo.aggregate(Kanban.Decisions.DecisionAction, :count) == 0

      # The same route on the decision itself does count, via the phone.
      assert ctx.phone |> comment(released.id, %{content: "On it"}) |> json_response(201)

      assert_receive {:telemetry_event, [:kanban, :decision, :acted_on], _,
                      %{kind: :released, action: :reply, via: :ios, task_id: task_id}}

      assert task_id == released.id
    end
  end

  describe "plans" do
    test "a board outside the plan is served, the app being open to every plan", ctx do
      task = task_fixture(ctx.cols["Ready"])
      enforce_plans()

      assert ctx.phone |> api_get("/api/me/tasks/#{task.id}") |> json_response(200)
      assert ctx.phone |> comment(task.id, %{content: "hi"}) |> json_response(201)
      assert ctx.phone |> move(task.id) |> json_response(200)
      assert ctx.phone |> capture(capture_body(ctx.board)) |> json_response(201)
    end

    test "under enforcement, a task in the person's Organization is served", ctx do
      into_org_workspace!(ctx.user, ctx.board)
      task = task_fixture(ctx.cols["Ready"])
      enforce_plans()

      assert ctx.phone |> api_get("/api/me/tasks/#{task.id}") |> json_response(200)
      assert ctx.phone |> comment(task.id, %{content: "hi"}) |> json_response(201)
      assert ctx.phone |> move(task.id) |> json_response(200)
      assert ctx.phone |> capture(capture_body(ctx.board)) |> json_response(201)
    end
  end

  describe "authentication" do
    test "an agent API token and no token are refused", ctx do
      task = task_fixture(ctx.cols["Ready"])

      {:ok, {_api_token, plain}} =
        ApiTokens.create_api_token(ctx.user, ctx.board, %{name: "Agent"})

      for token <- [plain, "made-up"] do
        assert token |> api_get("/api/me/tasks/#{task.id}") |> json_response(401)
        assert token |> move(task.id) |> json_response(401)
        assert token |> capture(capture_body(ctx.board)) |> json_response(401)
      end

      assert build_conn() |> get("/api/me/tasks/#{task.id}") |> json_response(401)
      assert Repo.reload!(task).column_id == ctx.cols["Ready"].id
    end
  end

  describe "contract" do
    test "matches the documented schemas", ctx do
      task =
        task_fixture(ctx.cols["Ready"], %{
          key_files: [%{file_path: "lib/a.ex", note: "Edit", position: 0}]
        })

      add_comments!(ctx.scope, task, 1)
      attachment_fixture(task, %{uploaded_by: ctx.user})
      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      detail = ctx.phone |> api_get("/api/me/tasks/#{task.id}") |> json_response(200)
      assert_schema(spec, detail, "MeTaskDetailResponse")
      assert_schema(spec, detail["data"], "MeTaskDetail")
      assert_schema(spec, detail["data"]["column"], "MeColumnRef")
      assert_schema(spec, hd(detail["data"]["key_files"]), "MeKeyFile")
      assert_schema(spec, hd(detail["data"]["comments"]), "TaskComment")
      assert_schema(spec, hd(detail["data"]["attachments"]), "MeTaskAttachment")

      commented = ctx.phone |> comment(task.id, %{content: "hi"}) |> json_response(201)
      assert_schema(spec, commented, "TaskCommentEnvelope")
      assert_schema(spec, commented["data"], "TaskComment")

      moved = ctx.phone |> move(task.id) |> json_response(200)
      assert_schema(spec, moved, "MeMoveToBacklogResponse")
      assert_schema(spec, moved["data"], "MeMoveToBacklogResult")
      assert_schema(spec, moved["data"]["task"], "MeTaskCard")

      captured = ctx.phone |> capture(capture_body(ctx.board)) |> json_response(201)
      assert_schema(spec, captured, "MeTaskDetailResponse")
      assert_schema(spec, captured["data"], "MeTaskDetail")

      doing = task_fixture(ctx.cols["Doing"])
      refusal = ctx.phone |> move(doing.id) |> json_response(422)
      assert_schema(spec, refusal, "MeTaskRefusal")
    end
  end

  # Runs `request`, calling `pull` once inside it, right after the app's task
  # lookup (the request's first query on tasks), so the change lands between
  # the lookup and the action. Returns the request's result.
  defp pull_the_rug(pull, request) do
    test_pid = self()
    pulled = :counters.new(1, [])
    handler_id = "me-task-rug-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata[:source] == "tasks" and
             :counters.get(pulled, 1) == 0 do
          :counters.add(pulled, 1, 1)
          pull.()
        end
      end,
      nil
    )

    try do
      result = request.()
      assert :counters.get(pulled, 1) == 1, "the rug was never pulled"
      result
    after
      :telemetry.detach(handler_id)
    end
  end

  # The SQL text of every query the test process ran inside `fun`, in order.
  defp sql_of(fun) do
    test_pid = self()
    handler_id = "me-task-sql-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, %{query: sql}, _config ->
        if self() == test_pid, do: send(test_pid, {:sql, handler_id, sql})
      end,
      nil
    )

    try do
      {fun.(), collect_sql(handler_id, [])}
    after
      :telemetry.detach(handler_id)
    end
  end

  defp collect_sql(handler_id, acc) do
    receive do
      {:sql, ^handler_id, sql} -> collect_sql(handler_id, [sql | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp assert_schema(spec, value, schema) do
    properties = get_in(spec, ["components", "schemas", schema, "properties"])

    assert value |> Map.keys() |> MapSet.new() == properties |> Map.keys() |> MapSet.new(),
           "#{schema} does not match the rendered keys"

    for {key, rendered} <- value do
      assert type_allowed?(rendered, properties[key]),
             "#{schema}.#{key} is #{inspect(rendered)}, not #{inspect(properties[key])}"
    end
  end

  # A property with a $ref is checked by its own schema; anyOf allows any branch.
  defp type_allowed?(_value, %{"$ref" => _}), do: true

  defp type_allowed?(value, %{"anyOf" => branches}),
    do: Enum.any?(branches, &type_allowed?(value, &1))

  defp type_allowed?(value, %{"type" => types} = property) do
    types |> List.wrap() |> Enum.any?(&json_type?(value, &1)) and
      (not Map.has_key?(property, "enum") or value in property["enum"])
  end

  defp json_type?(nil, "null"), do: true
  defp json_type?(value, "string"), do: is_binary(value)
  defp json_type?(value, "integer"), do: is_integer(value)
  defp json_type?(value, "boolean"), do: is_boolean(value)
  defp json_type?(value, "array"), do: is_list(value)
  defp json_type?(value, "object"), do: is_map(value)
  defp json_type?(_value, _type), do: false
end
