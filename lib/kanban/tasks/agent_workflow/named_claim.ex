defmodule Kanban.Tasks.AgentWorkflow.NamedClaim do
  @moduledoc """
  The claim a completion names with the optional `claim_id` its claim response
  returned (D506). An agent whose claim was released must not complete the task
  under a claim another agent of the same member made since, and only the claim
  id tells the two apart.

  A completion that names no claim, or a null one, is not checked here: agents
  and plugins that send no `claim_id` complete as they always did.

  A named claim is held to the rule an activity report is
  (`Kanban.Tasks.ClaimHolder`), expiry included. Every way of not holding it is
  the one `:not_claim_holder`, so the refusal never tells whether someone else
  holds the task now, or who.

  Not a public entry point: `Kanban.Tasks.AgentWorkflow.Completion` calls it.
  """

  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow.Support
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task

  @doc """
  `:ok` when `params` name no claim or one `user` holds now. It reads the
  task's row itself, so called under the row's lock its answer holds until the
  commit.

  Otherwise `{:error, :not_authorized}` without write access to the board,
  `{:error, :not_claim_holder}`, or `{:error, changeset}` with an error on
  `:claim_id` when it is not an integer.
  """
  @spec check(Task.t(), %{id: integer()}, map()) ::
          :ok | {:error, :not_authorized | :not_claim_holder | Ecto.Changeset.t()}
  def check(%Task{} = task, user, params) do
    case Map.get(params, "claim_id", params[:claim_id]) do
      nil -> :ok
      claim_id when is_integer(claim_id) -> check_held(task, user, claim_id)
      _not_an_id -> {:error, invalid(task)}
    end
  end

  defp check_held(%Task{id: id, column: column}, user, claim_id) do
    if Support.board_write_access?(column.board_id, user) do
      Task |> Repo.get(id) |> Repo.preload(:column) |> held_by(user, claim_id)
    else
      {:error, :not_authorized}
    end
  end

  # Deleted since it was read.
  defp held_by(nil, _user, _claim_id), do: {:error, :not_claim_holder}

  defp held_by(%Task{} = task, user, claim_id) do
    with {:error, _why} <- ClaimHolder.check(task, user, claim_id, DateTime.utc_now()),
         do: {:error, :not_claim_holder}
  end

  defp invalid(task) do
    task
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.add_error(:claim_id, "must be an integer")
  end
end
