defmodule Kanban.Tasks.ClaimHolder do
  @moduledoc """
  Whether a user still holds the claim a request names: the one check behind an
  activity report (`Kanban.AgentActivity`) and a completion that names its
  claim (`Kanban.Tasks.AgentWorkflow.NamedClaim`). Also which claimed task can be
  released.

  A claim is named by the `claim_id` its claim response returned
  (`Kanban.Tasks.TaskClaim`). The user alone cannot tell two agents of one
  member apart; the claim's id can.
  """

  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @claimed_columns ["doing", "review"]

  @type refusal :: :not_claim_holder | :claim_released | :claim_expired

  @doc """
  The names, lowercase, of the columns a held claim's task can be in.
  """
  @spec claimed_columns() :: [String.t()]
  def claimed_columns, do: @claimed_columns

  @doc """
  Checks that `user` holds the claim `claim_id` of `task` at `now`. Needs the
  task's `:column` loaded. In this order:

    * `:not_claim_holder` when `claim_id` is not the task's latest claim;
    * `:claim_released` when the task is not held: unassigned, unclaimed,
      completed, or out of Doing and Review;
    * `:not_claim_holder` when another user holds it;
    * `:claim_expired` when its `claim_expires_at` second has passed.
  """
  @spec check(Task.t(), %{id: integer()}, integer() | nil, DateTime.t()) ::
          :ok | {:error, refusal()}
  def check(%Task{} = task, user, claim_id, now) do
    latest = TaskClaim.latest_id(task.id)

    cond do
      is_nil(claim_id) or claim_id != latest -> {:error, :not_claim_holder}
      not held?(task) -> {:error, :claim_released}
      task.assigned_to_id != user.id -> {:error, :not_claim_holder}
      expired?(task, now) -> {:error, :claim_expired}
      true -> :ok
    end
  end

  @doc """
  Whether anyone holds a claim of `task` (with `:column` loaded) that has not
  expired at `now`, by the two rules `check/4` uses.
  """
  @spec live?(Task.t(), DateTime.t()) :: boolean()
  def live?(%Task{} = task, now), do: held?(task) and not expired?(task, now)

  @doc """
  Whether `task`, unarchived and in the column named `column_name`, is one a board
  owner can release: claimed, in Doing and not completed. The task's edit form can
  set a held task to Blocked or Open, and it is held all the same. The release
  (`Kanban.Tasks.AgentWorkflow.OwnerRelease`) and the live panel's button
  (`KanbanWeb.LiveAgentPanel.Actions`) both ask this, so they cannot disagree
  (D530).
  """
  @spec releasable?(%{status: atom(), claimed_at: DateTime.t() | nil}, String.t()) :: boolean()
  def releasable?(%{claimed_at: nil}, _column_name), do: false
  def releasable?(%{status: :completed}, _column_name), do: false
  def releasable?(%{}, column_name), do: Columns.named?(%{name: column_name}, "Doing")

  @doc """
  Whether somebody holds `task`: assigned, claimed, not completed, and in Doing
  or Review. Needs its `:column` loaded.
  """
  @spec held?(Task.t()) :: boolean()
  def held?(%Task{assigned_to_id: nil}), do: false
  def held?(%Task{claimed_at: nil}), do: false
  def held?(%Task{status: :completed}), do: false

  def held?(%Task{column: %Column{name: name}}),
    do: Columns.normalize_name(name) in @claimed_columns

  @doc """
  Whether the `claim_expires_at` second of `task` has passed at `now`. It is
  stored to the second, and the claim query frees a task only once
  `claim_expires_at < now`, so the two are compared at that precision. A task
  with none has not expired.
  """
  @spec expired?(Task.t(), DateTime.t()) :: boolean()
  def expired?(%Task{claim_expires_at: nil}, _now), do: false

  def expired?(%Task{claim_expires_at: %DateTime{} = expires_at}, now),
    do: DateTime.before?(expires_at, DateTime.truncate(now, :second))
end
