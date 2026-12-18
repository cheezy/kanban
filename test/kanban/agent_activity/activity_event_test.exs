defmodule Kanban.AgentActivity.ActivityEventTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.Boards
  alias Kanban.Tasks
  alias Kanban.Tasks.WorkflowSteps

  # A struct with the ids set, so changeset tests need no database rows.
  defp changeset(attrs) do
    base = %{step: "explorer", state: "started", occurred_at: DateTime.utc_now()}
    ActivityEvent.changeset(%ActivityEvent{task_id: 1, board_id: 1}, Map.merge(base, attrs))
  end

  defp task_on_board do
    user = user_fixture()
    board = board_fixture(user)
    task = board |> column_fixture() |> task_fixture()
    %{user: user, board: board, task: task}
  end

  describe "vocabulary" do
    test "steps are the stored workflow steps in order, with no heartbeat" do
      assert ActivityEvent.steps() ==
               ~w(claim before_doing explorer planner implementation reviewer after_doing complete before_review review_gate after_review)

      refute "heartbeat" in ActivityEvent.steps()
    end

    test "hook_steps is the hook subset of steps" do
      assert ActivityEvent.hook_steps() == ~w(before_doing after_doing before_review after_review)
      assert ActivityEvent.hook_steps() -- ActivityEvent.steps() == []
    end

    test "states and sources" do
      assert ActivityEvent.states() == ~w(started finished failed skipped)
      assert ActivityEvent.sources() == ~w(live result_payload)
    end

    test "reason_codes are WorkflowSteps.skip_reason_codes/0 plus timed_out" do
      expected = Enum.map(WorkflowSteps.skip_reason_codes(), &Atom.to_string/1) ++ ["timed_out"]
      assert ActivityEvent.reason_codes() == expected
    end
  end

  describe "changeset/2" do
    test "accepts a skipped explorer with a known reason_code" do
      cs =
        changeset(%{state: "skipped", reason: "small task", reason_code: "decision_matrix_skip"})

      assert cs.valid?
    end

    test "accepts timed_out on a failed hook" do
      assert changeset(%{step: "after_doing", state: "failed", reason_code: "timed_out"}).valid?
    end

    test "refuses a reason_code outside the vocabulary" do
      assert %{reason_code: ["is invalid"]} = errors_on(changeset(%{reason_code: "small_task"}))
    end

    test "refuses a reason of 201 characters and accepts 200" do
      assert changeset(%{reason: String.duplicate("a", 200)}).valid?
      refute changeset(%{reason: String.duplicate("a", 201)}).valid?
    end

    test "counts reason length in code points, so 200 multi-byte characters pass" do
      assert changeset(%{reason: String.duplicate("é", 200)}).valid?
      assert changeset(%{reason: String.duplicate("😀", 200)}).valid?
      assert %{reason: [_]} = errors_on(changeset(%{reason: String.duplicate("é", 201)}))
    end

    test "accepts after_goal only with source result_payload (W3277)" do
      assert ActivityEvent.result_steps() == ~w(after_goal)
      refute "after_goal" in ActivityEvent.steps()

      outcome = %{step: "after_goal", state: "failed", attempt: 2, failed_command: "git push"}
      assert changeset(Map.put(outcome, :source, "result_payload")).valid?

      assert %{source: ["must be result_payload for this step"]} =
               errors_on(changeset(Map.put(outcome, :source, "live")))
    end

    test "refuses an unknown step and an unknown state" do
      assert %{step: ["is invalid"]} = errors_on(changeset(%{step: "deploy"}))
      assert %{step: ["is invalid"]} = errors_on(changeset(%{step: "heartbeat"}))
      assert %{state: ["is invalid"]} = errors_on(changeset(%{state: "paused"}))
    end

    test "refuses an unknown source" do
      assert %{source: ["is invalid"]} = errors_on(changeset(%{source: "guess"}))
    end

    test "refuses a negative duration_ms and accepts zero" do
      assert %{duration_ms: [_]} = errors_on(changeset(%{duration_ms: -1}))
      assert changeset(%{duration_ms: 0}).valid?
    end

    test "refuses an attempt below one on a hook step" do
      assert %{attempt: [_]} = errors_on(changeset(%{step: "after_doing", attempt: 0}))
    end

    test "refuses attempt and failed_command on a non-hook step" do
      errors =
        errors_on(
          changeset(%{step: "explorer", state: "failed", attempt: 1, failed_command: "mix test"})
        )

      assert errors.attempt == ["is only allowed on a hook step"]
      assert errors.failed_command == ["is only allowed on a hook step"]
    end

    test "refuses failed_command unless the state is failed" do
      for state <- ["started", "finished", "skipped"] do
        errors =
          errors_on(changeset(%{step: "after_doing", state: state, failed_command: "mix test"}))

        assert errors.failed_command == ["is only allowed when state is failed"]
      end
    end

    test "refuses timed_out unless the event is a failed hook step" do
      for attrs <- [
            %{step: "after_doing", state: "finished", reason_code: "timed_out"},
            %{step: "reviewer", state: "failed", reason_code: "timed_out"}
          ] do
        assert errors_on(changeset(attrs)).reason_code == [
                 "timed_out is only allowed on a failed hook step"
               ]
      end
    end

    test "accepts attempt and failed_command on a hook step" do
      cs =
        changeset(%{
          step: "after_doing",
          state: "failed",
          attempt: 2,
          failed_command: "mix credo --strict"
        })

      assert cs.valid?
    end

    test "refuses a failed_command over 200 characters" do
      long = String.duplicate("x", 201)
      cs = changeset(%{step: "after_doing", state: "failed", failed_command: long})
      assert %{failed_command: [_]} = errors_on(cs)
    end

    test "refuses client fields over 40 characters" do
      errors = errors_on(changeset(%{client_plugin: String.duplicate("p", 41)}))
      assert %{client_plugin: [_]} = errors
    end

    test "accepts an event with every optional field nil" do
      cs =
        ActivityEvent.changeset(%ActivityEvent{task_id: 1, board_id: 1}, %{
          step: "claim",
          state: "finished",
          occurred_at: DateTime.utc_now()
        })

      assert cs.valid?
      assert Ecto.Changeset.get_field(cs, :source) == "live"
      assert Ecto.Changeset.get_field(cs, :clock_skew) == false
    end

    test "requires step, state, occurred_at and the task and board ids" do
      errors = errors_on(ActivityEvent.changeset(%ActivityEvent{}, %{}))

      for field <- [:step, :state, :occurred_at, :task_id, :board_id] do
        assert errors[field] == ["can't be blank"], "#{field} should be required"
      end
    end
  end

  describe "the table" do
    test "stores an event with every column" do
      %{user: user, task: task, board: board} = task_on_board()

      event =
        activity_event_fixture(
          task,
          %{
            agent_name: "Claude",
            step: "after_doing",
            state: "failed",
            reason: "credo",
            reason_code: "timed_out",
            duration_ms: 48_000,
            attempt: 1,
            failed_command: "mix credo --strict",
            source: "result_payload",
            client_plugin: "stride",
            client_version: "1.96.0",
            clock_skew: true
          },
          user
        )

      stored = Repo.get!(ActivityEvent, event.id)
      assert stored.board_id == board.id
      assert stored.owner_id == user.id
      assert stored.attempt == 1
      assert stored.source == "result_payload"
      assert %DateTime{microsecond: {_, 6}} = stored.inserted_at
    end

    test "the database refuses attempt on a non-hook step even without the changeset" do
      %{task: task, board: board} = task_on_board()

      assert {:error, cs} =
               %ActivityEvent{
                 task_id: task.id,
                 board_id: board.id,
                 step: "explorer",
                 state: "started",
                 attempt: 1,
                 occurred_at: DateTime.utc_now()
               }
               |> Ecto.Changeset.change()
               |> Ecto.Changeset.check_constraint(:attempt,
                 name: :agent_activity_events_hook_fields_check
               )
               |> Repo.insert()

      assert %{attempt: ["is invalid"]} = errors_on(cs)
    end

    test "deleting a task deletes its activity events" do
      %{user: user, task: task} = task_on_board()
      event = activity_event_fixture(task)

      assert {:ok, _} = Tasks.delete_task(task, user)
      refute Repo.get(ActivityEvent, event.id)
    end

    test "deleting a board deletes its activity events" do
      %{user: user, board: board, task: task} = task_on_board()
      event = activity_event_fixture(task)

      assert {:ok, _} = Boards.delete_board(board, user)
      refute Repo.get(ActivityEvent, event.id)
    end

    test "deleting the owner nils owner_id and keeps the event" do
      %{task: task} = task_on_board()
      owner = user_fixture()
      event = activity_event_fixture(task, %{}, owner)

      Repo.delete!(owner)

      assert %ActivityEvent{owner_id: nil} = Repo.get!(ActivityEvent, event.id)
    end
  end
end
