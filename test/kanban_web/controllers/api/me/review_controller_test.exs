defmodule KanbanWeb.API.Me.ReviewControllerTest do
  # async: false - some tests switch the global :plans_enforced application env on.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Repo
  alias Kanban.Tasks

  @requested_at ~U[2026-11-18 09:30:00Z]

  setup do
    user = user_fixture()
    scope = user_scope_fixture(user)
    {phone_device, phone} = device_with_tokens_fixture(scope, %{device_class: :phone})
    {_tablet, tablet} = device_with_tokens_fixture(scope, %{device_class: :tablet})
    board = board_fixture(user)
    review = column_fixture(board, %{name: "Review", position: 1})

    %{
      user: user,
      board: board,
      review: review,
      phone: phone.access_token,
      phone_device: phone_device,
      tablet: tablet.access_token
    }
  end

  defp get_review(token, id) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> get("/api/me/reviews/#{id}")
  end

  defp pending_task!(column, attrs \\ %{}) do
    {:ok, task} =
      column
      |> task_fixture(%{title: "Show the member list"})
      |> Tasks.update_task(%{needs_review: true, completed_by_agent: "Claude"})

    task
    |> Ecto.Changeset.change(Map.merge(%{review_requested_at: @requested_at}, attrs))
    |> Repo.update!()
  end

  defp entry(path, diff), do: %{"path" => path, "diff" => diff, "diff_url" => nil}

  defp added(n), do: Enum.map_join(1..n//1, "\n", &"+line #{&1}")

  defp reviewed_attrs do
    %{
      completion_summary: "Added the member list.",
      time_spent_minutes: 45,
      acceptance_criteria: "Members are listed",
      security_considerations: ["Only members see the list"],
      changed_files: [
        entry("lib/kanban/organizations.ex", "+one\n+two"),
        entry("lib/kanban_web/live/org_live/show.ex", "@@ -1,2 +1,2 @@\n-old\n+new\n ctx")
      ],
      reviewer_result: %{
        "status" => "changes_requested",
        "patterns" => %{"status" => "failed", "note" => "The query is in the LiveView."},
        "testing_strategy" => %{"status" => "passed"},
        "issues" => [
          %{
            "severity" => "important",
            "category" => "pattern",
            "file" => "lib/kanban_web/live/org_live/show.ex",
            "line" => 2
          }
        ],
        "acceptance_criteria" => [
          %{"criterion" => "Members are listed", "status" => "met", "evidence" => "a test"}
        ],
        "security_considerations" => %{
          "status" => "passed",
          "considerations" => [
            %{"consideration" => "Only members see the list", "status" => "mitigated"}
          ]
        },
        "project_checks" => [%{"status" => "met"}],
        "behaviour_test_matrix" => %{
          "rows" => [
            %{
              "category" => "Happy path",
              "behaviour" => "Lists members",
              "test_name" => "lists",
              "type" => "integration",
              "status" => "passing"
            }
          ]
        }
      }
    }
  end

  defp with_goal!(task, column) do
    goal = column |> task_fixture(%{title: "Organization console"})
    task |> Ecto.Changeset.change(parent_id: goal.id) |> Repo.update!()
    goal
  end

  defp dependent!(column, task, status) do
    column
    |> task_fixture(%{title: "Waits on #{task.identifier}"})
    |> Ecto.Changeset.change(%{dependencies: [task.identifier], status: status})
    |> Repo.update!()
  end

  defp into_org_workspace!(user, board) do
    organization = organization_fixture()
    organization_member_fixture(organization, user)
    workspace = org_workspace_fixture(organization)

    board
    |> Ecto.Changeset.change(workspace_id: workspace.id)
    |> Repo.update!()
  end

  describe "GET /api/me/reviews and web /review list the same reviews (W2751)" do
    import Phoenix.LiveViewTest

    defp api_ids(token) do
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> get("/api/me/reviews")
      |> json_response(200)
      |> Map.fetch!("data")
      |> Enum.map(& &1["task_id"])
    end

    defp web_ids(user) do
      {:ok, _view, html} = build_conn() |> log_in_user(user) |> live(~p"/review")

      ~r/data-review-queue-item-id="(\d+)"/
      |> Regex.scan(html, capture: :all_but_first)
      |> Enum.map(fn [id] -> String.to_integer(id) end)
    end

    defp waiting!(column, minutes_ago, attrs \\ %{}) do
      at = DateTime.add(~U[2026-11-18 12:00:00Z], -minutes_ago * 60)
      pending_task!(column, Map.put(attrs, :review_requested_at, at))
    end

    test "the same items in the same order, without archived or other people's tasks", ctx do
      other_review = user_fixture() |> board_fixture() |> column_fixture(%{name: "Review"})
      _other = waiting!(other_review, 90)

      second_review = ctx.user |> board_fixture() |> column_fixture(%{name: "Review"})
      oldest = waiting!(ctx.review, 60)
      middle = waiting!(second_review, 30)
      newest = waiting!(ctx.review, 5)
      _archived = waiting!(ctx.review, 45, %{archived_at: ~U[2026-11-18 11:50:00Z]})

      assert web_ids(ctx.user) == [oldest.id, middle.id, newest.id]
      assert api_ids(ctx.phone) == web_ids(ctx.user)
    end

    test "under enforcement the app keeps plan-locked boards and the web order", ctx do
      org_board = ctx.user |> board_fixture() |> then(&into_org_workspace!(ctx.user, &1))
      org_review = column_fixture(org_board, %{name: "Review"})

      locked = waiting!(ctx.review, 50)
      first = waiting!(org_review, 40)
      second = waiting!(org_review, 10)

      enforce_plans()

      web = web_ids(ctx.user)
      assert web == [locked.id, first.id, second.id]
      assert api_ids(ctx.phone) == web
    end
  end

  describe "GET /api/me/reviews/:task_id" do
    test "returns the review for a pending task the person can review", ctx do
      task = pending_task!(ctx.review, reviewed_attrs())
      goal = with_goal!(task, ctx.review)
      held = dependent!(ctx.review, task, :blocked)
      _done = dependent!(ctx.review, task, :completed)

      data = ctx.phone |> get_review(task.id) |> json_response(200) |> Map.fetch!("data")

      assert data["task"] == %{
               "id" => task.id,
               "identifier" => task.identifier,
               "title" => "Show the member list",
               "priority" => "medium",
               "completed_by_agent" => "Claude",
               "time_spent_minutes" => 45,
               "board" => %{"id" => ctx.board.id, "name" => ctx.board.name},
               "goal" => %{
                 "id" => goal.id,
                 "identifier" => goal.identifier,
                 "title" => goal.title
               },
               "attachments" => []
             }

      assert data["summary"] == "Added the member list."

      assert Enum.map(data["verdicts"], &{&1["section"], &1["status"]}) == [
               {"acceptance_criteria", "failed"},
               {"testing_strategy", "passed"},
               {"patterns", "failed"},
               {"pitfalls", "not_assessed"},
               {"security_considerations", "passed"}
             ]

      assert %{"note" => "The query is in the LiveView."} = Enum.at(data["verdicts"], 2)

      assert data["acceptance_criteria"] == [
               %{"criterion" => "Members are listed", "status" => "met", "evidence" => "a test"}
             ]

      assert [%{"consideration" => "Only members see the list", "status" => "mitigated"}] =
               data["security_considerations"]

      assert data["security_findings"] == %{"critical" => 0, "important" => 0, "minor" => 0}
      assert data["project_checks"] == %{"met" => 1, "not_met" => 0, "not_applicable" => 0}
      assert data["exploratory"] == %{"count" => nil, "note" => "see_notes_on_web"}

      assert [%{"behaviour" => "Lists members", "type" => "integration"}] =
               data["behaviour_matrix"]

      assert data["files"] == [
               %{
                 "index" => 1,
                 "path" => "lib/kanban_web/live/org_live/show.ex",
                 "additions" => 1,
                 "deletions" => 1,
                 "truncated" => false,
                 "flagged" => true,
                 "flag_reason" => "issue"
               },
               %{
                 "index" => 0,
                 "path" => "lib/kanban/organizations.ex",
                 "additions" => 2,
                 "deletions" => 0,
                 "truncated" => false,
                 "flagged" => false,
                 "flag_reason" => nil
               }
             ]

      assert data["size"] == %{
               "files" => 2,
               "files_unknown" => false,
               "changed_lines" => 4,
               "truncated" => false,
               "large_change" => false
             }

      assert data["approvable_here"] == true
      assert data["approvable_here_reason"] == nil
      assert data["review_requested_at"] == "2026-11-18T09:30:00Z"
      assert data["waiting_since"] == "2026-11-18T09:30:00Z"

      assert data["holds_up"] == [
               %{"id" => held.id, "identifier" => held.identifier, "title" => held.title}
             ]

      refute Map.has_key?(data, "completion_notes")
      refute inspect(data) =~ "diff_url"
    end

    test "a large change is approvable on a tablet and not on a phone", ctx do
      task = pending_task!(ctx.review, %{changed_files: [entry("lib/a.ex", added(501))]})

      phone = ctx.phone |> get_review(task.id) |> json_response(200) |> Map.fetch!("data")
      tablet = ctx.tablet |> get_review(task.id) |> json_response(200) |> Map.fetch!("data")

      assert phone["approvable_here"] == false
      assert phone["approvable_here_reason"] == "too_large_for_phone"
      assert phone["size"]["large_change"] == true
      assert tablet["approvable_here"] == true
      assert tablet["approvable_here_reason"] == nil
    end

    # ctx.board in an Organization whose policy has `attrs`, set again on each call.
    defp limited!(ctx, attrs) do
      organization = organization_fixture()
      security_policy_fixture(organization, attrs)
      move_board_to_organization(ctx.board, organization)
    end

    defp shown(token, task) do
      token |> get_review(task.id) |> json_response(200) |> Map.fetch!("data")
    end

    # Whether the review answer says this device may approve, and whether the
    # server then takes the first step of the approval from it.
    defp shown_and_enforced(token, task) do
      data = shown(token, task)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> token)
        |> put_req_header("content-type", "application/json")
        |> post(
          "/api/me/reviews/#{task.id}/approval_challenge",
          Jason.encode!(%{"review_fingerprint" => data["review_fingerprint"]})
        )

      enforced = if conn.status == 422, do: json_response(conn, 422)

      if enforced do
        assert enforced["error"] == "too_large_for_phone"
        assert enforced["device_limits"] == data["device_limits"]
        assert data["size"]["large_change"]
      end

      {data["approvable_here"], conn.status}
    end

    test "approvable_here agrees with what approval then does", ctx do
      five = pending_task!(ctx.review, %{changed_files: files(5)})
      eleven = pending_task!(ctx.review, %{changed_files: files(11)})

      # Each kind of device with both changes, under the policy just set.
      answers = fn attrs ->
        limited!(ctx, attrs)
        for token <- [ctx.phone, ctx.tablet], do: Enum.map([five, eleven], &ask(token, &1))
      end

      assert answers.(%{}) == [[:yes, :no], [:yes, :yes]]
      assert answers.(%{phone_max_files: 5, tablet_max_files: 10}) == [[:yes, :no], [:yes, :no]]
      assert answers.(%{phone_max_files: 4, tablet_max_files: 4}) == [[:no, :no], [:no, :no]]
      assert answers.(%{phone_max_lines: 4, tablet_max_lines: 5}) == [[:no, :no], [:yes, :no]]
      assert answers.(%{phone_max_files: 0, tablet_max_lines: 0}) == [[:no, :no], [:no, :no]]

      # Raised: only a phone that passed the check has it.
      raised = %{phone_max_files: 11}
      assert answers.(raised) == [[:yes, :no], [:yes, :yes]]
      check_device_fixture(ctx.phone_device)
      assert answers.(raised) == [[:yes, :yes], [:yes, :yes]]
    end

    defp files(n), do: Enum.map(1..n, &entry("lib/f#{&1}.ex", "+line"))

    # :yes and :no are answers that agree; anything else is the disagreement.
    defp ask(token, task) do
      case shown_and_enforced(token, task) do
        {true, 201} -> :yes
        {false, 422} -> :no
        disagreement -> disagreement
      end
    end

    test "the review answer carries the device's limits and who set them", ctx do
      task = pending_task!(ctx.review)

      assert shown(ctx.phone, task)["device_limits"] == %{
               "max_files" => 10,
               "max_files_set_by" => "stride",
               "max_changed_lines" => 500,
               "max_changed_lines_set_by" => "stride"
             }

      assert shown(ctx.tablet, task)["device_limits"] == %{
               "max_files" => nil,
               "max_files_set_by" => nil,
               "max_changed_lines" => nil,
               "max_changed_lines_set_by" => nil
             }

      limited!(ctx, %{phone_max_files: 4, phone_max_lines: 900, tablet_max_lines: 800})

      assert shown(ctx.phone, task)["device_limits"] == %{
               "max_files" => 4,
               "max_files_set_by" => "organization",
               "max_changed_lines" => 500,
               "max_changed_lines_set_by" => "stride"
             }

      assert shown(ctx.tablet, task)["device_limits"] == %{
               "max_files" => nil,
               "max_files_set_by" => nil,
               "max_changed_lines" => 800,
               "max_changed_lines_set_by" => "organization"
             }
    end

    test "the limits are those of the task's board, not of the person's Organization", ctx do
      own = organization_fixture()
      organization_member_fixture(own, ctx.user)
      security_policy_fixture(own, %{phone_max_files: 1})
      task = pending_task!(ctx.review, %{changed_files: files(5)})

      assert shown(ctx.phone, task)["approvable_here"]

      limited!(ctx, %{phone_max_files: 3})
      assert %{"approvable_here" => false, "device_limits" => limits} = shown(ctx.phone, task)
      assert limits["max_files"] == 3
    end

    test "a pending task with no review verdicts answers with empty verdicts", ctx do
      task = pending_task!(ctx.review)

      data = ctx.phone |> get_review(task.id) |> json_response(200) |> Map.fetch!("data")

      assert data["verdicts"] == []
      assert data["files"] == []
      assert data["task"]["goal"] == nil
    end

    test "the task lists its attachments, oldest first, without their bytes (W3445)", ctx do
      task = pending_task!(ctx.review)
      newer = attachment_fixture(task, %{inserted_at: ~N[2026-12-30 15:00:00]})

      older =
        stored_attachment_fixture(task, "the bytes themselves", %{
          filename: "before.png",
          content_type: "image/png",
          uploaded_by: user_fixture(%{name: "Sam Rivera"}),
          inserted_at: ~N[2026-12-30 14:00:00]
        })

      conn = get_review(ctx.phone, task.id)
      %{"data" => %{"task" => %{"attachments" => listed}}} = json_response(conn, 200)

      assert Enum.map(listed, & &1["id"]) == [older.id, newer.id]

      assert %{
               "filename" => "before.png",
               "content_type" => "image/png",
               "byte_size" => 20,
               "uploaded_at" => "2026-12-30T14:00:00Z",
               "uploaded_by_name" => "Sam Rivera"
             } = hd(listed)

      refute conn.resp_body =~ older.storage_key
      refute conn.resp_body =~ "the bytes themselves"
    end

    test "a task with no attachments lists none, whatever other tasks have (W3445)", ctx do
      task = pending_task!(ctx.review)
      attachment_fixture(pending_task!(ctx.review))

      assert %{"data" => %{"task" => %{"attachments" => []}}} =
               ctx.phone |> get_review(task.id) |> json_response(200)
    end

    test "a board outside the plan lists no attachments, and one inside it does (W3445)", ctx do
      task = pending_task!(ctx.review)
      attachment_fixture(task)
      enforce_plans()

      assert %{"data" => %{"task" => %{"attachments" => []}}} =
               ctx.phone |> get_review(task.id) |> json_response(200)

      into_org_workspace!(ctx.user, ctx.board)

      assert %{"data" => %{"task" => %{"attachments" => [_file]}}} =
               ctx.phone |> get_review(task.id) |> json_response(200)
    end

    test "the attachments are one read, and the queue reads none (W3445)", ctx do
      attach_telemetry([:kanban, :repo, :query])
      task = pending_task!(ctx.review)
      for _ <- 1..3, do: attachment_fixture(task, %{uploaded_by: user_fixture()})
      attachment_reads()

      assert ctx.phone |> get_review(task.id) |> json_response(200)
      assert attachment_reads() == 1

      queue =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> ctx.phone)
        |> get("/api/me/reviews")

      assert [_task] = json_response(queue, 200)["data"]
      assert attachment_reads() == 0
    end

    # How many reads of attachments ran since the last call.
    defp attachment_reads(count \\ 0) do
      receive do
        {:telemetry_event, [:kanban, :repo, :query], _measurements, %{query: sql}} ->
          read? = sql =~ ~r/\ASELECT .* FROM "task_attachments"/
          attachment_reads(if read?, do: count + 1, else: count)
      after
        0 -> count
      end
    end

    test "answers 404 for a task on a board the person can't see", ctx do
      other = user_fixture()
      other_board = board_fixture(other)
      other_review = column_fixture(other_board, %{name: "Review"})
      unseen = pending_task!(other_review)

      assert ctx.phone |> get_review(unseen.id) |> json_response(404) == %{"error" => "Not Found"}
    end

    test "answers 404 for a read-only member, a task not in Review, and ids that are not one",
         ctx do
      owner = user_fixture()
      shared = board_fixture(owner)
      shared_review = column_fixture(shared, %{name: "Review"})
      {:ok, _} = Boards.add_user_to_board(shared, ctx.user, :read_only, owner)
      read_only = pending_task!(shared_review)

      doing = column_fixture(ctx.board, %{name: "Doing"})
      not_in_review = pending_task!(doing)

      not_pending =
        ctx.review
        |> pending_task!()
        |> Ecto.Changeset.change(needs_review: false)
        |> Repo.update!()

      for id <- [
            read_only.id,
            not_in_review.id,
            not_pending.id,
            "abc",
            "0",
            "99999999999999999999"
          ] do
        assert ctx.phone |> get_review(id) |> json_response(404) == %{"error" => "Not Found"},
               "expected 404 for #{inspect(id)}"
      end
    end

    test "still serves a free board when plans are enforced, the app being open to all", ctx do
      task = pending_task!(ctx.review)

      assert ctx.phone |> get_review(task.id) |> json_response(200)

      enforce_plans()

      assert ctx.phone |> get_review(task.id) |> json_response(200)
    end

    test "under enforcement, a board in the person's Organization is served", ctx do
      task = pending_task!(ctx.review)
      into_org_workspace!(ctx.user, ctx.board)
      enforce_plans()

      assert %{"data" => %{"task" => %{"id" => id}}} =
               ctx.phone |> get_review(task.id) |> json_response(200)

      assert id == task.id
    end

    test "under enforcement, a person outside an Organization is looked up like any other",
         ctx do
      enforce_plans()

      assert %{"error" => "Not Found"} = ctx.phone |> get_review(123_456) |> json_response(404)
    end

    test "an agent API token and a made-up token are refused", ctx do
      task = pending_task!(ctx.review)

      {:ok, {_api_token, agent_token}} =
        ApiTokens.create_api_token(ctx.user, ai_optimized_board_fixture(ctx.user), %{
          name: "Agent"
        })

      for token <- [agent_token, "not-a-device-token"] do
        assert token |> get_review(task.id) |> json_response(401)
      end
    end

    test "matches the documented response schema", ctx do
      task = pending_task!(ctx.review, reviewed_attrs())
      with_goal!(task, ctx.review)
      dependent!(ctx.review, task, :open)
      attachment_fixture(task, %{uploaded_by: ctx.user})

      data = ctx.phone |> get_review(task.id) |> json_response(200) |> Map.fetch!("data")
      spec = KanbanWeb.API.OpenApiSpec.path() |> File.read!() |> Jason.decode!()

      for {value, schema} <- [
            {data, "ReviewDetail"},
            {data["task"], "ReviewTask"},
            {hd(data["task"]["attachments"]), "MeTaskAttachment"},
            {data["task"]["board"], "ReviewBoard"},
            {data["task"]["goal"], "ReviewGoal"},
            {hd(data["verdicts"]), "ReviewVerdict"},
            {hd(data["acceptance_criteria"]), "ReviewAcceptanceCriterion"},
            {hd(data["security_considerations"]), "ReviewSecurityConsideration"},
            {data["security_findings"], "ReviewSeverityCounts"},
            {data["project_checks"], "ReviewProjectChecks"},
            {data["exploratory"], "ReviewExploratory"},
            {hd(data["behaviour_matrix"]), "ReviewBehaviourRow"},
            {hd(data["files"]), "ReviewFile"},
            {data["size"], "ReviewSize"},
            {data["device_limits"], "DeviceLimits"},
            {hd(data["holds_up"]), "ReviewHeldTask"}
          ] do
        properties = get_in(spec, ["components", "schemas", schema, "properties"])

        assert value |> Map.keys() |> MapSet.new() == properties |> Map.keys() |> MapSet.new(),
               "#{schema} does not match the rendered keys"

        for {key, rendered} <- value do
          assert type_allowed?(rendered, properties[key]),
                 "#{schema}.#{key} is #{inspect(rendered)}, not #{inspect(properties[key])}"
        end
      end
    end
  end

  # A property with a $ref is checked by its own schema in the loop above.
  defp type_allowed?(_value, %{"$ref" => _}), do: true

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
