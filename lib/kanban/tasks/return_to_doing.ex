defmodule Kanban.Tasks.ReturnToDoing do
  @moduledoc """
  What every return of a task from Review to Doing does to its claim, whether a
  review verdict sends it back (`Kanban.Tasks.AgentWorkflow.Review`) or a person
  moves it on the board (`Kanban.Tasks.Positioning`, `Kanban.Tasks.BulkActions`).

  The agent holds the task under the same claim and works again. Its claim gets
  a fresh hour, because the review can outlast the claim's hour and an expired
  claim would answer the agent's heartbeats with `claim_expired`, and it is no
  longer between tasks, so its session rows end.
  """

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Tasks.AgentWorkflow.Claiming
  alias Kanban.Tasks.Task

  @doc """
  The fields a return writes: `returned_to_doing_at`, which the agent's silence
  counts from, and for a claimed task the `claim_expires_at` of a claim made now.
  """
  @spec updates(Task.t()) :: map()
  def updates(%Task{claimed_at: claimed_at}) do
    now = DateTime.utc_now()
    returned = %{returned_to_doing_at: now}

    if claimed_at,
      do: Map.put(returned, :claim_expires_at, expires_at(now)),
      else: returned
  end

  defp expires_at(now) do
    now
    |> DateTime.truncate(:second)
    |> DateTime.add(Claiming.claim_duration_seconds(), :second)
  end

  @doc """
  Ends the claiming agent's session rows after a board move into `column` that
  returned the task: `moved` has a `returned_to_doing_at` that `before` has not.
  Any other move ends nothing. Call it after the move has committed.
  """
  @spec end_sessions(Task.t(), Task.t(), Column.t()) :: :ok
  def end_sessions(%Task{returned_to_doing_at: at}, %Task{returned_to_doing_at: at}, _column),
    do: :ok

  def end_sessions(_before, %Task{} = moved, %Column{} = column) do
    if Columns.named?(column, "Doing"),
      do: {:ok, _ended} = Sessions.end_for_claim(%{moved | column: column})

    :ok
  end
end
