defmodule KanbanWeb.API.AgentActivityController do
  @moduledoc """
  `POST /api/tasks/:id/activity`: the claim holder's activity report, which
  accepts heartbeats only in this phase (`Kanban.AgentActivity`).

  The checks run cheapest first: the per-token rate limit (`429
  rate_limited` with `Retry-After`), the live board write access every task
  write makes first (`KanbanWeb.API.BoardWriteAccess`, `403`), the task on
  the token's board (`404`), then the context's body validation (`422
  invalid_event`) and claim-holder check (`409 not_claim_holder`,
  `claim_released` or `claim_expired`). An accepted report answers `202`
  with `{accepted: n, directive: null}` and extends the claim 60 minutes.

  The `409`, `422` and `429` bodies carry the code in `error` with a
  `message`, as the design's error table names them; the `403` and `404`
  bodies are the ones every task endpoint already renders
  (`KanbanWeb.API.TaskErrors`).
  """

  use KanbanWeb, :controller

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.RateLimit
  alias KanbanWeb.API.TaskActions
  alias KanbanWeb.API.TaskErrors

  plug :rate_limit when action == :create
  plug KanbanWeb.API.BoardWriteAccess when action == :create

  def create(conn, %{"id" => id_or_identifier} = params) do
    %{current_board: board, current_user: user} = conn.assigns
    scope = Scope.for_user(user)

    with {:ok, task} <- fetch_task(id_or_identifier, board),
         {:ok, result} <- AgentActivity.record_events(scope, task, params) do
      conn
      |> put_status(:accepted)
      |> json(result)
    else
      {:error, reason} -> render_error(conn, reason)
    end
  end

  defp fetch_task(id_or_identifier, board) do
    case TaskActions.fetch_task(id_or_identifier, board, lean: true) do
      {:ok, task} -> {:ok, task}
      {:error, _} -> {:error, :not_found}
    end
  end

  defp rate_limit(conn, _opts) do
    case RateLimit.check(:agent_activity, identity: "token:#{conn.assigns.api_token.id}") do
      :ok -> conn
      {:error, {:rate_limited, retry_after_ms}} -> conn |> rate_limited(retry_after_ms) |> halt()
    end
  end

  defp rate_limited(conn, retry_after_ms) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(div(retry_after_ms, 1000) + 1))
    |> put_status(:too_many_requests)
    |> json(%{
      error: "rate_limited",
      message:
        "Too many activity reports for this token. Retry after the number of seconds in the Retry-After header."
    })
  end

  defp render_error(conn, :not_claim_holder) do
    conn
    |> put_status(:conflict)
    |> json(%{
      error: "not_claim_holder",
      message:
        "This token does not hold the task's current claim. Send the claim_id the claim returned."
    })
  end

  defp render_error(conn, :claim_released) do
    conn
    |> put_status(:conflict)
    |> json(%{
      error: "claim_released",
      message:
        "The claim has ended (unclaimed, released or finished). Stop reporting on this task."
    })
  end

  defp render_error(conn, :claim_expired) do
    conn
    |> put_status(:conflict)
    |> json(%{
      error: "claim_expired",
      message:
        "The claim expired after 60 minutes without a heartbeat. Stop work on this task; another agent may claim it."
    })
  end

  defp render_error(conn, {:invalid_event, errors}) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      error: "invalid_event",
      message: "The activity report has invalid fields.",
      errors: errors
    })
  end

  defp render_error(conn, reason), do: TaskErrors.render_error(conn, reason)
end
