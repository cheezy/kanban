defmodule Kanban.LegalHolds.ClaimStateRevisionsTest do
  @moduledoc """
  A task's `claimed_by_agent` and `last_signal_at` (W3167), and the wait for
  the user (`user_wait_kind`, `user_wait_started_at`, W3374), are claim state,
  not content: the revision trigger excludes them beside `claimed_at` and
  `claim_expires_at`, so setting any on a held task succeeds and keeps no
  revision, while a content column on the same task is still kept.
  """
  # async: false: the held-board fixture takes locks held until the sandbox
  # rolls back, and the concurrent writers share the test's connection.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.LegalHolds.Revision
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    task = task_fixture(column_fixture(board), %{description: "Held description"})
    %{board: board} = held_board_fixture(board, user)

    %{user: user, board: board, task: task}
  end

  defp revisions_during(fun) do
    last = Revision |> select([r], coalesce(max(r.id), 0)) |> Repo.one()
    fun.()
    Revision |> where([r], r.id > ^last) |> order_by([r], r.id) |> Repo.all()
  end

  defp set_claim_state(task_id, agent, signal_at) do
    from(t in Task, where: t.id == ^task_id)
    |> Repo.update_all(set: [claimed_by_agent: agent, last_signal_at: signal_at])
  end

  test "a claim's agent and signal on a held task are written and keep no revision",
       %{user: user, task: task} do
    now = DateTime.utc_now()

    assert revisions_during(fn ->
             task
             |> Ecto.Changeset.change(%{
               status: :in_progress,
               claimed_at: DateTime.truncate(now, :second),
               claim_expires_at: now |> DateTime.add(3600) |> DateTime.truncate(:second),
               assigned_to_id: user.id,
               claimed_by_agent: "ai_agent:claude-opus"
             })
             |> Repo.update!()

             {1, _} = set_claim_state(task.id, "ai_agent:claude-opus", now)
             {1, _} = set_claim_state(task.id, nil, nil)
           end) == []

    reloaded = Repo.get!(Task, task.id)
    assert reloaded.claimed_by_agent == nil
    assert reloaded.last_signal_at == nil
  end

  test "a held task with an expired claim takes a signal without a revision",
       %{task: task} do
    past = DateTime.utc_now(:second) |> DateTime.add(-7200)

    {1, _} =
      from(t in Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [claimed_at: past, claim_expires_at: DateTime.add(past, 3600)])

    now = DateTime.utc_now()
    assert revisions_during(fn -> {1, _} = set_claim_state(task.id, "ai_agent:x", now) end) == []
    assert Repo.get!(Task, task.id).last_signal_at == now
  end

  test "Two concurrent writes of last_signal_at on one held task both succeed",
       %{task: task} do
    # In the sandbox both writers share the test's connection, so this pins
    # that neither write is refused as a content revision, not row locking.
    first = DateTime.utc_now()
    second = DateTime.add(first, 1)

    revisions =
      revisions_during(fn ->
        [first, second]
        |> Enum.map(fn signal_at ->
          Elixir.Task.async(fn -> set_claim_state(task.id, "ai_agent:x", signal_at) end)
        end)
        |> Enum.map(&Elixir.Task.await/1)
        |> Enum.each(&assert({1, _} = &1))
      end)

    assert revisions == []
    assert Repo.get!(Task, task.id).last_signal_at in [first, second]
  end

  test "an agent's wait for its user starts and ends on a held task without a revision",
       %{task: task} do
    set = fn fields ->
      {1, _} = from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: fields)
    end

    now = DateTime.utc_now()

    assert revisions_during(fn ->
             set.(user_wait_kind: :question, user_wait_started_at: now)
             assert Repo.get!(Task, task.id).user_wait_started_at == now
             set.(user_wait_kind: nil, user_wait_started_at: nil)
           end) == []
  end

  test "a content column on the same held task still keeps a revision", %{task: task} do
    [revision] =
      revisions_during(fn ->
        from(t in Task, where: t.id == ^task.id)
        |> Repo.update_all(
          set: [description: "Changed while held", last_signal_at: DateTime.utc_now()]
        )
      end)

    assert revision.before == %{"description" => "Held description"}
  end
end
