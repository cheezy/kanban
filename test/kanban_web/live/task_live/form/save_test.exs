defmodule KanbanWeb.TaskLive.Form.SaveTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures

  alias Kanban.Boards
  alias Kanban.Repo
  alias Kanban.Schemas.Task.BehaviourTestRow
  alias Kanban.Tasks
  alias KanbanWeb.TaskLive.Form.Save
  alias KanbanWeb.TaskLive.FormComponent

  defp form_socket(user, board, column) do
    {:ok, socket} =
      FormComponent.update(
        %{
          current_scope: %{user: user},
          task: %Tasks.Task{column_id: column.id},
          board: board,
          action: :new_task,
          column_id: column.id,
          patch: "/boards/#{board.id}"
        },
        %Phoenix.LiveView.Socket{}
      )

    Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
  end

  describe "save/2" do
    test "creates the task for a member with modify access and tells the board" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:noreply, socket} =
               user |> form_socket(board, column) |> Save.save(%{"title" => "Saved here"})

      assert socket.assigns.flash["info"] == "Task created successfully"
      assert %Tasks.Task{id: id} = Repo.get_by(Tasks.Task, title: "Saved here")
      assert_received {FormComponent, {:saved, %Tasks.Task{id: ^id}}}
    end

    test "a crafted save cannot stamp created_via (W2760)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:noreply, _socket} =
               user
               |> form_socket(board, column)
               |> Save.save(%{"title" => "Not captured", "created_via" => "mobile"})

      assert %Tasks.Task{created_via: nil} = Repo.get_by(Tasks.Task, title: "Not captured")
    end

    test "a crafted save cannot archive a task or name an original (W3201)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      original = Kanban.TasksFixtures.task_fixture(column)

      assert {:noreply, _socket} =
               user
               |> form_socket(board, column)
               |> Save.save(%{
                 "title" => "Not archived",
                 "archived_at" => "1999-01-01T00:00:00Z",
                 "archive_reason" => "duplicate",
                 "archive_note" => "forged",
                 "archived_by_id" => user.id,
                 "duplicate_of_id" => original.id
               })

      assert %Tasks.Task{
               archived_at: nil,
               archive_reason: nil,
               archive_note: nil,
               archived_by_id: nil,
               duplicate_of_id: nil
             } = Repo.get_by(Tasks.Task, title: "Not archived")
    end

    test "refuses a read-only member and saves nothing (D110)" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert {:noreply, socket} =
               reader |> form_socket(board, column) |> Save.save(%{"title" => "Not saved"})

      assert socket.assigns.flash["error"] ==
               "You do not have permission to modify tasks on this board"

      refute Repo.get_by(Tasks.Task, title: "Not saved")
      refute_received {FormComponent, _}
    end
  end

  describe "save/2 writes only the form's fields (D592)" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      stranger = user_fixture()

      %{
        user: user,
        board: board,
        column: column_fixture(board),
        stranger: stranger,
        target: Kanban.TargetsFixtures.delivery_target_fixture(stranger)
      }
    end

    # Saves `params` as a new task and as an edit of a stored one, and returns
    # both as they are stored.
    defp save_both(ctx, params, type \\ :work) do
      {:noreply, new_socket} =
        ctx.user |> form_socket(ctx.board, ctx.column) |> Save.save(Map.put(params, "type", type))

      refute new_socket.assigns.error_message
      assert_received {FormComponent, {:saved, created}}

      stored = Kanban.TasksFixtures.task_fixture(ctx.column, %{type: type})
      {:ok, edited} = save_edit(ctx, stored, params)
      [Repo.reload!(created), edited]
    end

    defp save_edit(ctx, task, params) do
      {:noreply, socket} = ctx |> edit_socket(task) |> Save.save(params)
      refute socket.assigns.error_message
      assert_received {FormComponent, {:saved, _task}}
      {:ok, Repo.reload!(task)}
    end

    defp edit_socket(ctx, task) do
      {:ok, socket} =
        FormComponent.update(
          %{
            current_scope: %{user: ctx.user},
            task: Tasks.get_task!(task.id),
            board: ctx.board,
            action: :edit_task,
            patch: "/boards/#{ctx.board.id}"
          },
          %Phoenix.LiveView.Socket{}
        )

      Map.update!(socket, :assigns, &Map.put(&1, :flash, %{}))
    end

    test "save: a forged created_by_id is ignored on create and on edit", ctx do
      saved = save_both(ctx, %{"title" => "T", "created_by_id" => ctx.stranger.id})
      assert Enum.map(saved, & &1.created_by_id) == [nil, nil]
    end

    test "save: a forged completed_by_id is ignored on create and on edit", ctx do
      params = %{"title" => "T", "status" => "completed", "completed_by_id" => ctx.stranger.id}
      saved = save_both(ctx, params)

      assert Enum.map(saved, &{&1.status, &1.completed_by_id}) ==
               [completed: nil, completed: nil]
    end

    test "save: a forged target_id on a goal is ignored on create and on edit", ctx do
      saved = save_both(ctx, %{"title" => "T", "target_id" => ctx.target.id}, :goal)
      assert Enum.map(saved, &{&1.type, &1.target_id}) == [goal: nil, goal: nil]
    end

    test "save: forged claimed_at and claim_expires_at are ignored", ctx do
      params = %{
        "title" => "T",
        "claimed_at" => "2020-01-01T00:00:00Z",
        "claim_expires_at" => "2099-01-01T00:00:00Z"
      }

      saved = save_both(ctx, params)
      assert Enum.map(saved, &{&1.claimed_at, &1.claim_expires_at}) == [{nil, nil}, {nil, nil}]
    end

    test "save: an edit keeps the goal's existing target", ctx do
      goal = Kanban.TasksFixtures.task_fixture(ctx.column, %{type: :goal})
      goal = goal |> Ecto.Changeset.change(target_id: ctx.target.id) |> Repo.update!()

      {:ok, edited} = save_edit(ctx, goal, %{"title" => "Renamed", "target_id" => ""})
      assert {edited.title, edited.target_id} == {"Renamed", ctx.target.id}
    end

    test "save: params with atom keys are filtered the same way", ctx do
      params = %{title: "Atoms", created_by_id: ctx.stranger.id}

      assert {:noreply, _socket} =
               ctx.user |> form_socket(ctx.board, ctx.column) |> Save.save(params)

      assert %Tasks.Task{created_by_id: nil} = Repo.get_by(Tasks.Task, title: "Atoms")
      assert Save.permit(params) == %{"title" => "Atoms"}
    end

    test "save: a submission with no known field saves nothing new", ctx do
      task = Kanban.TasksFixtures.task_fixture(ctx.column)
      before = Repo.reload!(task)
      forged = %{"created_by_id" => ctx.stranger.id, "identifier" => "W999", "nonsense" => "x"}

      {:ok, edited} = save_edit(ctx, task, forged)
      assert edited == before

      {:noreply, socket} = ctx.user |> form_socket(ctx.board, ctx.column) |> Save.save(forged)
      assert %{title: [_required]} = errors_on(socket.assigns.form.source)
      refute_received {FormComponent, _}
    end

    for type <- [:work, :defect, :goal] do
      test "save: every field the form shows is still saved (#{type})", ctx do
        values = field_values(ctx, unquote(type))

        shown = Save.form_fields() -- ["label_ids", "type"]
        assert values |> Map.keys() |> Enum.sort() == Enum.sort(shown)

        params = Map.new(values, fn {field, value} -> {field, submitted(value)} end)

        for saved <- save_both(ctx, params, unquote(type)), {field, value} <- values do
          assert {field, stored(saved, field)} == {field, value}
        end
      end
    end

    # What each field holds once it is saved. A goal has no parent.
    defp field_values(ctx, type) do
      parent = Kanban.TasksFixtures.task_fixture(ctx.column, %{type: :goal})
      dependency = Kanban.TasksFixtures.task_fixture(ctx.column)

      texts =
        Map.new(
          ~w(title description acceptance_criteria estimated_files why what where_context
             patterns_to_follow database_changes validation_rules telemetry_event
             metrics_to_track logging_requirements error_user_message error_on_failure
             created_by_agent completed_by_agent completion_summary actual_files_changed),
          &{&1, "The #{&1}"}
        )

      lists =
        Map.new(
          ~w(technology_requirements pitfalls out_of_scope security_considerations),
          &{&1, ["One of #{&1}"]}
        )

      texts
      |> Map.merge(lists)
      |> Map.merge(section_values())
      |> Map.merge(%{
        "priority" => :high,
        "status" => :blocked,
        "complexity" => :large,
        "actual_complexity" => :small,
        "time_spent_minutes" => 42,
        "needs_review" => true,
        "human_task" => true,
        "column_id" => ctx.column.id,
        "assigned_to_id" => ctx.user.id,
        "parent_id" => if(type != :goal, do: parent.id),
        "dependencies" => [dependency.identifier],
        "required_capabilities" => ["testing"]
      })
    end

    defp section_values do
      %{
        "testing_strategy" => %{"unit_tests" => ["A test"]},
        "integration_points" => %{"external_apis" => ["An API"]},
        "technical_details" => %{"a" => 1},
        "key_files" => [%{file_path: "lib/a.ex", note: "why", position: 0}],
        "verification_steps" => [
          %{step_type: "command", step_text: "mix test", expected_result: "ok", position: 0}
        ],
        "behaviour_test_matrix" =>
          for {category, position} <- Enum.with_index(BehaviourTestRow.categories()) do
            %{category: category, behaviour: "Works", test_name: "works", position: position}
          end
      }
    end

    defp submitted(%{"a" => _} = details), do: Jason.encode!(details)
    defp submitted([%{} | _] = rows), do: Enum.map(rows, &stringify/1)
    defp submitted(value) when is_atom(value) and not is_boolean(value), do: to_string(value)
    defp submitted(value), do: value

    defp stringify(row), do: Map.new(row, fn {key, value} -> {to_string(key), value} end)

    @embeds %{
      "key_files" => ~w(file_path note position)a,
      "verification_steps" => ~w(step_type step_text expected_result position)a,
      "behaviour_test_matrix" => ~w(category behaviour test_name position)a
    }

    defp stored(task, field) when is_map_key(@embeds, field),
      do:
        task |> Map.get(String.to_existing_atom(field)) |> Enum.map(&Map.take(&1, @embeds[field]))

    defp stored(task, field), do: Map.get(task, String.to_existing_atom(field))
  end

  describe "form_fields/0 (D592)" do
    @form_sources ["lib/kanban_web/live/task_live/form_component.html.heex"] ++
                    Path.wildcard("lib/kanban_web/live/task_live/form/*.ex")

    test "is exactly the list of task fields the form has an input for" do
      inputs =
        for path <- @form_sources,
            [_match | names] <-
              Regex.scan(~r/(?<!\w)(?:f|form)\[:(\w+)\]|name="task\[(\w+)\]/, File.read!(path)),
            uniq: true,
            do: List.last(names)

      assert Enum.sort(inputs) == Enum.sort(Save.form_fields())
    end
  end
end
