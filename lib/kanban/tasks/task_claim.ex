defmodule Kanban.Tasks.TaskClaim do
  @moduledoc """
  The claim history of a task: one row per agent claim, holding the task and
  the moment it was claimed, to the microsecond.

  A task's own claim fields describe only its current claim: an unclaim or a
  released claim (`Kanban.Tasks.ClaimRelease`) clears `claimed_at`, and a
  claim writes no `task_history` row. This table keeps every claim, so
  "was this task claimed after this moment?" has an answer after the claim
  has ended. `Kanban.Decisions.Sources` asks it to clear a released decision
  once the task is claimed again, however that claim ends.

  `Kanban.Tasks.AgentWorkflow` claiming is the only claim writer, and it
  records the row inside its claim transaction (`record/2`), which returns the
  row's id so the claim response can name the claim (`claim_id`). Rows carry
  no user and are deleted with their task.
  """

  use Ecto.Schema

  import Ecto.Query, only: [from: 2]

  alias Kanban.Repo
  alias Kanban.Tasks.Task

  schema "task_claims" do
    belongs_to :task, Task
    field :claimed_at, :utc_datetime_usec
  end

  @doc """
  Records that the task with `task_id` was claimed at `claimed_at` and
  returns `{:ok, id}`, the id of the row it wrote. Run it in the claim's
  transaction, so a claim that rolls back leaves no row.
  """
  @spec record(integer(), DateTime.t()) :: {:ok, integer()}
  def record(task_id, %DateTime{} = claimed_at) when is_integer(task_id) do
    {1, [%{id: id}]} =
      Repo.insert_all(__MODULE__, [%{task_id: task_id, claimed_at: usec(claimed_at)}],
        returning: [:id]
      )

    {:ok, id}
  end

  @doc """
  The latest claim of each of `task_ids` that was ever claimed, as
  `%{task_id => claimed_at}`. One query; none for an empty list.
  """
  @spec latest_claims([integer()]) :: %{integer() => DateTime.t()}
  def latest_claims([]), do: %{}

  def latest_claims(task_ids) when is_list(task_ids) do
    from(c in __MODULE__,
      where: c.task_id in ^task_ids,
      group_by: c.task_id,
      select: {c.task_id, max(c.claimed_at)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  When the task with `task_id` was claimed, every claim, oldest first.
  `Kanban.Agents.LivePanel.replay/3` uses it to find where one claim of a
  past task ends.
  """
  @spec claim_times(integer()) :: [DateTime.t()]
  def claim_times(task_id) when is_integer(task_id) do
    from(c in __MODULE__,
      where: c.task_id == ^task_id,
      order_by: [c.claimed_at, c.id],
      select: c.claimed_at
    )
    |> Repo.all()
  end

  @doc """
  The id of the latest claim of the task with `task_id`, or `nil` when it was
  never claimed. Claims of one task are serialized by the claim's row lock and
  each writes its row inside that transaction, so the highest id is the
  latest claim. `Kanban.Tasks.ClaimHolder` compares a request's `claim_id`
  with it.
  """
  @spec latest_id(integer()) :: integer() | nil
  def latest_id(task_id) when is_integer(task_id) do
    from(c in __MODULE__, where: c.task_id == ^task_id, select: max(c.id))
    |> Repo.one()
  end

  @doc """
  The id of the claim `task` was read under: the latest one no later than its
  `claimed_at`, so a claim made since then is not taken for it. A task keeps
  its `claimed_at` to the second, so of two claims made in one second this is
  the later. A task with no `claimed_at`, its claim already released, answers
  as `latest_id/1` does.
  """
  @spec id_of(Task.t()) :: integer() | nil
  def id_of(%Task{id: task_id, claimed_at: nil}), do: latest_id(task_id)

  def id_of(%Task{id: task_id, claimed_at: at}) do
    next_second = at |> DateTime.truncate(:second) |> DateTime.add(1) |> usec()

    from(c in __MODULE__,
      where: c.task_id == ^task_id and c.claimed_at < ^next_second,
      select: max(c.id)
    )
    |> Repo.one()
  end

  @doc """
  Whether the task with `task_id` was claimed strictly after `at`.
  """
  @spec claimed_after?(integer(), DateTime.t()) :: boolean()
  def claimed_after?(task_id, %DateTime{} = at) when is_integer(task_id) do
    from(c in __MODULE__, where: c.task_id == ^task_id and c.claimed_at > ^usec(at))
    |> Repo.exists?()
  end

  # `:utc_datetime_usec` refuses a second-precision DateTime, so widen it.
  defp usec(%DateTime{microsecond: {value, _precision}} = at),
    do: %{at | microsecond: {value, 6}}
end
