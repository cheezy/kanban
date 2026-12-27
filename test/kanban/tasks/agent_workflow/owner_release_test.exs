defmodule Kanban.Tasks.AgentWorkflow.OwnerReleaseTest do
  # async: false - the Organization cases and the audit rows are shared state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WebhooksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.ColumnLockHelpers
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Webhooks.DeliveryWorker
  alias Kanban.Webhooks.Endpoint

  setup :setup_board

  # `other` is a :modify member whose agent holds the task.
  setup ctx do
    {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.other, :modify, ctx.user)
    task = create_open_task(ctx.ready, ctx.user, %{"title" => "Secret title"})
    claimed = claim_for(task, ctx.other, ctx.board)

    %{claimed: claimed, owner_scope: Scope.for_user(ctx.user)}
  end

  defp release(ctx), do: Tasks.release_task_as_owner(ctx.owner_scope, ctx.claimed)

  defp release_by(user, task) do
    user |> Scope.for_user() |> Tasks.release_task_as_owner(task)
  end

  defp member(ctx, access) do
    user = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, user, access, ctx.user)
    user
  end

  defp released_audit, do: AuditLog.list_events(action: :task_released_by_owner)

  defp unclaim_notifications do
    Notification
    |> where([n], n.event_type == :task_unclaimed)
    |> Repo.all()
  end

  defp stored(ctx), do: Repo.get!(Task, ctx.claimed.id)

  defp assert_still_claimed(ctx) do
    task = stored(ctx)
    assert task.status == :in_progress
    assert task.assigned_to_id == ctx.other.id
    assert task.column_id == ctx.doing.id
    assert task.claimed_at == ctx.claimed.claimed_at
  end

  defp assert_nothing_recorded do
    assert released_audit() == []
    assert unclaim_notifications() == []
  end

  describe "release_task_as_owner/2" do
    test "releases another member's claimed task to the end of Ready", ctx do
      waiting = create_open_task(ctx.ready, ctx.user)

      assert {:ok, released} = release(ctx)

      task = stored(ctx)
      assert released.id == task.id
      assert task.status == :open
      assert task.column_id == ctx.ready.id
      assert task.position > Repo.get!(Task, waiting.id).position
      assert task.assigned_to_id == nil
      assert task.claimed_at == nil
      assert task.claim_expires_at == nil
      assert task.claimed_by_agent == nil
      assert task.last_signal_at == nil
    end

    test "writes task_released_by_owner with ids only", ctx do
      attach_telemetry([:kanban, :audit, :task_released_by_owner])

      assert {:ok, _} = release(ctx)

      expected = %{
        user_id: ctx.user.id,
        board_id: ctx.board.id,
        task_id: ctx.claimed.id,
        assignee_user_id: ctx.other.id
      }

      assert [event] = released_audit()
      assert event.organization_id == nil
      refute inspect(event.metadata) =~ "Secret title"
      refute inspect(event.metadata) =~ "Test Agent"

      assert_receive {:telemetry_event, [:kanban, :audit, :task_released_by_owner], _, metadata}
      assert Map.take(metadata, Map.keys(expected)) == expected
      refute inspect(metadata) =~ "Secret title"
    end

    test "lists the row in the Organization's audit log, for an org-admin who is no member",
         ctx do
      admin = user_fixture()
      organization = organization_fixture()
      move_board_to_organization(ctx.board, organization)
      organization_member_fixture(organization, admin, :org_admin)

      assert {:ok, _} = release_by(admin, ctx.claimed)

      assert [event] =
               AuditLog.list_events(
                 organization_id: organization.id,
                 action: :task_released_by_owner
               )

      assert event.actor_user_id == admin.id
    end

    test "tells only the assignee that the board owner released it", ctx do
      assert {:ok, _} = release(ctx)

      assert [notification] = unclaim_notifications()
      assert notification.user_id == ctx.other.id
      assert notification.metadata == %{"released_by_owner" => true}
      assert notification.body == nil

      assert KanbanWeb.NotificationLabels.detail(notification) ==
               "Released by the board owner"
    end

    test "emits the board broadcast, agent event, webhook and telemetry of an unclaim", ctx do
      webhook_endpoint_fixture(ctx.board, event_types: Endpoint.event_types())
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      attach_telemetry([:kanban, :task, :unclaimed])
      task_id = ctx.claimed.id

      assert {:ok, _} = release(ctx)

      assert_receive {:task_updated, %Task{id: ^task_id, status: :open}}

      assert_receive {:agent_event,
                      %{kind: :unclaim, task_id: ^task_id, agent_name: "Test Agent"}}

      assert_receive {:telemetry_event, [:kanban, :task, :unclaimed], %{count: 1}, metadata}

      assert metadata == %{
               task_id: task_id,
               board_id: ctx.board.id,
               user_id: ctx.user.id,
               has_reason: false
             }

      assert [%{args: %{"event" => "task.unclaimed"}}] = all_enqueued(worker: DeliveryWorker)
    end

    test "by the assignee owner writes no audit row", ctx do
      task = create_open_task(ctx.ready, ctx.user)
      own = claim_for(task, ctx.user, ctx.board)

      assert {:ok, released} = Tasks.release_task_as_owner(ctx.owner_scope, own)

      assert released.status == :open
      assert released.column_id == ctx.ready.id
      assert released.assigned_to_id == nil
      assert released_audit() == []
      assert [notification] = unclaim_notifications()
      assert notification.user_id == ctx.user.id
      refute Map.has_key?(notification.metadata || %{}, "released_by_owner")
    end

    test "refuses a modify member as not_authorized", ctx do
      modifier = member(ctx, :modify)

      assert {:error, :not_authorized} = release_by(modifier, ctx.claimed)

      assert_still_claimed(ctx)
      assert_nothing_recorded()
    end

    test "refuses the assignee, a read-only member and a non-member", ctx do
      for user <- [ctx.other, member(ctx, :read_only), user_fixture()] do
        assert {:error, :not_authorized} = release_by(user, ctx.claimed)
      end

      assert_still_claimed(ctx)
      assert_nothing_recorded()
    end

    test "reads the owner's access live, so a downgraded owner is refused", ctx do
      second_owner = member(ctx, :modify)

      Kanban.Boards.BoardUser
      |> where([bu], bu.board_id == ^ctx.board.id and bu.user_id == ^ctx.user.id)
      |> Repo.update_all(set: [access: :modify])

      assert {:error, :not_authorized} = release(ctx)

      assert {:error, :not_authorized} = release_by(second_owner, ctx.claimed)

      assert_still_claimed(ctx)
    end

    test "takes the board from the task's column, never from the caller", ctx do
      stranger = user_fixture()
      own_board = ai_optimized_board_fixture(stranger)
      own_column = own_board |> Kanban.Columns.list_columns() |> hd()
      forged = %{ctx.claimed | column_id: own_column.id, column: own_column}

      assert {:error, :not_authorized} = release_by(stranger, forged)

      assert_still_claimed(ctx)
    end

    test "answers not_authorized for a missing task or a scope with no user", ctx do
      assert {:error, :not_authorized} =
               Tasks.release_task_as_owner(ctx.owner_scope, %Task{id: -1})

      assert {:error, :not_authorized} = Tasks.release_task_as_owner(nil, ctx.claimed)
      assert_still_claimed(ctx)
    end

    test "refuses an unclaimed task as not_claimed", ctx do
      open = create_open_task(ctx.ready, ctx.user)

      assert {:error, :not_claimed} = Tasks.release_task_as_owner(ctx.owner_scope, open)
      assert_nothing_recorded()
    end

    test "refuses a task in Review, which unclaim_task/3 would release", ctx do
      ColumnLockHelpers.relocate!(ctx.claimed.id, ctx.review.id)

      assert {:error, :not_claimed} = release(ctx)
      assert stored(ctx).column_id == ctx.review.id
      assert stored(ctx).assigned_to_id == ctx.other.id
      assert_nothing_recorded()
    end

    test "refuses the owner's own task in Review", ctx do
      task = create_open_task(ctx.ready, ctx.user)
      own = claim_for(task, ctx.user, ctx.board)
      ColumnLockHelpers.relocate!(own.id, ctx.review.id)

      assert {:error, :not_claimed} = Tasks.release_task_as_owner(ctx.owner_scope, own)
      assert Repo.get!(Task, own.id).assigned_to_id == ctx.user.id
    end

    test "refuses a completed or archived task as not_claimed", ctx do
      now = DateTime.truncate(DateTime.utc_now(), :second)

      for fields <- [
            [status: :completed, completed_at: now],
            [archived_at: now]
          ] do
        Task |> where([t], t.id == ^ctx.claimed.id) |> Repo.update_all(set: fields)

        assert {:error, :not_claimed} = release(ctx)

        Task
        |> where([t], t.id == ^ctx.claimed.id)
        |> Repo.update_all(set: [status: :in_progress, completed_at: nil, archived_at: nil])
      end

      assert_nothing_recorded()
    end

    test "reports a board with no Ready column", ctx do
      ctx.ready |> Ecto.Changeset.change(name: "Queue") |> Repo.update!()

      assert {:error, :column_not_found} = release(ctx)
      assert_still_claimed(ctx)
    end

    test "reports a board with no Ready column for the owner's own claim", ctx do
      task = create_open_task(ctx.ready, ctx.user)
      own = claim_for(task, ctx.user, ctx.board)
      ctx.ready |> Ecto.Changeset.change(name: "Queue") |> Repo.update!()

      assert {:error, :column_not_found} = Tasks.release_task_as_owner(ctx.owner_scope, own)
      assert Repo.get!(Task, own.id).assigned_to_id == ctx.user.id
    end
  end

  describe "release_task_as_owner/2 of a blocked task (D530)" do
    setup ctx do
      %{dependency: create_open_task(ctx.ready, ctx.user)}
    end

    defp block(task, dependencies \\ []) do
      identifiers = Enum.map(dependencies, & &1.identifier)
      set_fields(task, status: :blocked, dependencies: identifiers)
    end

    defp set_fields(task, fields),
      do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: fields)

    defp next_task(ctx), do: AgentQueries.get_next_task([], ctx.board.id, ctx.user.id)

    test "release: a blocked task held in Doing goes to Ready", ctx do
      block(ctx.claimed, [ctx.dependency])

      assert {:ok, released} = release(ctx)

      task = stored(ctx)
      assert released.status == :blocked
      assert task.status == :blocked
      assert task.column_id == ctx.ready.id
      assert task.assigned_to_id == nil
      assert task.claimed_at == nil
      assert task.claim_expires_at == nil
      assert task.claimed_by_agent == nil
      assert task.last_signal_at == nil
      assert [_event] = released_audit()
      assert next_task(ctx).id == ctx.dependency.id

      # The dependency's completion unblocks it, as it does any task in Ready.
      set_fields(ctx.dependency, status: :completed, column_id: ctx.done.id)
      Dependencies.unblock_dependent_tasks(ctx.dependency.identifier, ctx.board.id)
      assert stored(ctx).status == :open
      assert next_task(ctx).id == ctx.claimed.id
    end

    test "release: a blocked task whose dependencies are done becomes claimable", ctx do
      set_fields(ctx.dependency, status: :completed, column_id: ctx.done.id)
      block(ctx.claimed, [ctx.dependency])

      assert {:ok, %Task{status: :open}} = release(ctx)
      assert next_task(ctx).id == ctx.claimed.id
    end

    test "release: a task whose dependencies finished while it was held becomes claimable",
         ctx do
      block(ctx.claimed, [ctx.dependency])
      set_fields(ctx.dependency, status: :completed, column_id: ctx.done.id)
      Dependencies.unblock_dependent_tasks(ctx.dependency.identifier, ctx.board.id)
      assert_still_claimed(ctx)

      assert {:ok, %Task{status: :open}} = release(ctx)
      assert next_task(ctx).id == ctx.claimed.id
    end

    test "release: a task somebody set to Blocked by hand stays Blocked", ctx do
      block(ctx.claimed)

      assert {:ok, %Task{status: :blocked}} = release(ctx)
      assert stored(ctx).column_id == ctx.ready.id
    end

    test "release: a blocked task nobody holds is refused", ctx do
      block(ctx.claimed, [ctx.dependency])
      set_fields(ctx.claimed, claimed_at: nil, assigned_to_id: nil, claimed_by_agent: nil)

      assert {:error, :not_claimed} = release(ctx)
      assert stored(ctx).status == :blocked
      assert stored(ctx).column_id == ctx.doing.id
      assert_nothing_recorded()
    end

    test "releases the owner's own blocked task", ctx do
      own = ctx.ready |> create_open_task(ctx.user) |> claim_for(ctx.user, ctx.board)
      block(own, [ctx.dependency])

      assert {:ok, released} = Tasks.release_task_as_owner(ctx.owner_scope, own)

      assert released.status == :blocked
      assert released.column_id == ctx.ready.id
      assert released.assigned_to_id == nil
      assert released_audit() == []
    end

    test "tells a member who is not the owner nothing", ctx do
      block(ctx.claimed, [ctx.dependency])

      for user <- [ctx.other, member(ctx, :read_only), user_fixture()] do
        assert {:error, :not_authorized} = release_by(user, ctx.claimed)
      end

      assert stored(ctx).assigned_to_id == ctx.other.id
    end

    test "clears the completion a review refused", ctx do
      block(ctx.claimed, [ctx.dependency])

      set_fields(ctx.claimed,
        review_status: :changes_requested,
        completed_by_id: ctx.other.id,
        completed_by_agent: "Test Agent"
      )

      assert {:ok, %Task{status: :blocked}} = release(ctx)
      assert stored(ctx).completed_by_id == nil
      assert stored(ctx).completed_by_agent == nil
      assert stored(ctx).review_status == :changes_requested
    end
  end

  # The claim as the live panel's card shows it.
  defp shown(task) do
    %{
      claimed_at: TaskClaim.latest_claims([task.id])[task.id],
      assigned_to_id: task.assigned_to_id
    }
  end

  describe "release_task_as_owner/3 of a task whose assignee changed (D531)" do
    # As the task's edit form does it: the claim time stays.
    defp assign_to(task, user_id) do
      {:ok, updated} =
        Task |> Repo.get!(task.id) |> Tasks.update_task(%{"assigned_to_id" => user_id})

      assert updated.claimed_at == task.claimed_at
      updated
    end

    defp release_shown(ctx, shown, task \\ nil),
      do: Tasks.release_task_as_owner(ctx.owner_scope, task || ctx.claimed, shown)

    # Reassigns as a concurrent writer would, after the release read the task.
    defp reassign_under_lock(ctx, task, user_id) do
      ColumnLockHelpers.on_column_lock(ctx.ready.id, fn ->
        Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [assigned_to_id: user_id])
      end)
    end

    test "release: an unchanged claim and assignee is released", ctx do
      assert {:ok, %Task{status: :open}} = release_shown(ctx, shown(ctx.claimed))
      assert stored(ctx).assigned_to_id == nil
      assert [_event] = released_audit()
    end

    test "release: a changed assignee is refused", ctx do
      shown = shown(ctx.claimed)
      new_holder = member(ctx, :modify)
      assign_to(ctx.claimed, new_holder.id)
      before = stored(ctx)

      assert {:error, :claim_changed} = release_shown(ctx, shown)
      assert stored(ctx) == before
      assert before.assigned_to_id == new_holder.id
      assert_nothing_recorded()

      # Only the owner is told that the holder changed.
      assert {:error, :not_authorized} =
               new_holder |> Scope.for_user() |> Tasks.release_task_as_owner(ctx.claimed, shown)
    end

    test "release: a task given to the owner is refused when another holder was shown", ctx do
      shown = shown(ctx.claimed)
      assign_to(ctx.claimed, ctx.user.id)

      assert {:error, :claim_changed} = release_shown(ctx, shown)
      assert stored(ctx).assigned_to_id == ctx.user.id
      assert_nothing_recorded()
    end

    test "release: a removed assignee is refused as changed", ctx do
      shown = shown(ctx.claimed)
      assign_to(ctx.claimed, nil)

      assert {:error, :claim_changed} = release_shown(ctx, shown)
      assert stored(ctx).column_id == ctx.doing.id
      assert_nothing_recorded()
    end

    test "release: nobody shown is a claim of its own, not an unchecked one", ctx do
      nobody = %{shown(ctx.claimed) | assigned_to_id: nil}

      assert {:error, :claim_changed} = release_shown(ctx, nobody)
      assert_still_claimed(ctx)

      assign_to(ctx.claimed, nil)
      assert {:ok, %Task{status: :open}} = release_shown(ctx, nobody)
    end

    test "release: a confirmation of no claim releases nothing", ctx do
      none = %{claimed_at: nil, assigned_to_id: ctx.other.id}

      assert {:error, :claim_changed} = release_shown(ctx, none)
      assert_still_claimed(ctx)
    end

    test "release: an assignee changed back to the same person is released", ctx do
      shown = shown(ctx.claimed)
      assign_to(ctx.claimed, member(ctx, :modify).id)
      assign_to(ctx.claimed, ctx.other.id)

      assert {:ok, %Task{status: :open}} = release_shown(ctx, shown)
    end

    test "release: an assignee changed under the lock is refused", ctx do
      new_holder = member(ctx, :modify)
      reassign_under_lock(ctx, ctx.claimed, new_holder.id)

      assert {:error, :claim_changed} = release_shown(ctx, shown(ctx.claimed))
      assert stored(ctx).column_id == ctx.doing.id
      assert stored(ctx).status == :in_progress
      assert_nothing_recorded()
    end

    test "release: the owner's own task given away under the lock is refused", ctx do
      own = ctx.ready |> create_open_task(ctx.user) |> claim_for(ctx.user, ctx.board)
      reassign_under_lock(ctx, own, ctx.other.id)

      assert {:error, :claim_changed} = release_shown(ctx, shown(own), own)
      assert Repo.get!(Task, own.id).column_id == ctx.doing.id
      assert_nothing_recorded()
    end

    test "an unclaim whose assignee changed under the lock still answers not_claimed", ctx do
      reassign_under_lock(ctx, ctx.claimed, member(ctx, :modify).id)

      assert {:error, :not_claimed} = Tasks.unclaim_task(ctx.claimed, ctx.other)
      assert stored(ctx).column_id == ctx.doing.id
    end
  end

  # The sandbox never commits, so a second database session cannot see these
  # rows. Each race is driven with a stale struct, or by a write made right
  # after the path takes its column lock, before it re-reads the task.
  describe "an owner release racing the agent's complete" do
    test "leaves the task released when the release lands first", ctx do
      assert {:ok, _} = release(ctx)

      assert {:error, :invalid_status} =
               AgentWorkflow.complete_task(ctx.claimed, ctx.other, valid_complete_params())

      task = stored(ctx)
      assert task.status == :open
      assert task.column_id == ctx.ready.id
      assert task.completed_by_id == nil
    end

    test "leaves the task completed when the complete lands first", ctx do
      {:ok, _task, _hooks} =
        AgentWorkflow.complete_task(ctx.claimed, ctx.other, valid_complete_params())

      completed = stored(ctx)

      assert {:error, :not_claimed} = release(ctx)
      assert stored(ctx) == completed
      assert released_audit() == []
    end

    test "refuses a release whose task moved after it was checked", ctx do
      ColumnLockHelpers.on_column_lock(ctx.ready.id, fn ->
        ColumnLockHelpers.relocate!(ctx.claimed.id, ctx.review.id)
      end)

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      assert {:error, :not_claimed} = release(ctx)
      refute_receive {:task_updated, _}, 50
      assert_nothing_recorded()
    end

    test "refuses a complete whose task was released after it was checked", ctx do
      task_id = ctx.claimed.id

      ColumnLockHelpers.on_column_lock(ctx.review.id, fn ->
        Task
        |> where([t], t.id == ^task_id)
        |> Repo.update_all(set: [status: :open, assigned_to_id: nil, claimed_at: nil])
      end)

      assert {:error, :invalid_status} =
               AgentWorkflow.complete_task(ctx.claimed, ctx.other, valid_complete_params())

      assert stored(ctx).completed_by_id == nil
    end

    test "refuses a task held under another claim than the one confirmed", ctx do
      shown = shown(ctx.claimed)
      earlier = %{shown | claimed_at: DateTime.add(shown.claimed_at, -1, :microsecond)}

      assert {:error, :claim_changed} =
               Tasks.release_task_as_owner(ctx.owner_scope, ctx.claimed, earlier)

      assert_still_claimed(ctx)
      assert_nothing_recorded()

      # Whether the claim changed is told to the owner only.
      assert {:error, :not_authorized} =
               ctx.other
               |> Scope.for_user()
               |> Tasks.release_task_as_owner(ctx.claimed, earlier)

      assert {:ok, %Task{status: :open}} =
               Tasks.release_task_as_owner(ctx.owner_scope, ctx.claimed, shown)
    end

    test "answers not_claimed, without raising, when the task is deleted meanwhile", ctx do
      task_id = ctx.claimed.id

      ColumnLockHelpers.on_column_lock(ctx.ready.id, fn ->
        Task |> where([t], t.id == ^task_id) |> Repo.delete_all()
      end)

      assert {:error, :not_claimed} = release(ctx)
      assert_nothing_recorded()
    end
  end
end
