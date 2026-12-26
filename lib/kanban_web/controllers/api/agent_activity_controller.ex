defmodule KanbanWeb.API.AgentActivityController do
  @moduledoc """
  The two agent activity endpoints of the Live Agent View:

    * `POST /api/tasks/:id/activity` (`create/2`): the claim holder's
      activity report of heartbeats, workflow step events and hook outcomes
      (`attempt`, and `failed_command` on a failed hook), which are stored
      after redaction (`Kanban.AgentActivity`), and the start and end of a
      wait for the user (`Kanban.AgentActivity.UserWait`). A hook field on a
      non-hook step is `422 invalid_event`.
    * `POST /api/agent_sessions/signal` (`signal/2`): a session's signal
      between tasks, while it runs `after_review`, `after_goal` or a retro
      and holds no claim (`Kanban.AgentActivity.Sessions`, design section
      11.5).

  The checks run cheapest first. For an activity report: the per-token rate
  limit (`429 rate_limited` with `Retry-After`, surface `:agent_activity`),
  the live board write access every task write makes first
  (`KanbanWeb.API.BoardWriteAccess`, `403`), the task on the token's board
  (`404`), then the context's body validation (`422 invalid_event`) and
  claim-holder check (`409 not_claim_holder`, `claim_released` or
  `claim_expired`). An accepted report answers `202` with `{accepted: n,
  directive: null}` and extends the claim 60 minutes, or keeps it for four hours
  from the start of a wait for the user.

  For a session signal: its own per-token rate limit (surface
  `:agent_session`), the same board write access check, the body validation
  (`422 invalid_signal`, `Kanban.AgentActivity.SessionSignal`), then the
  write, which refuses a 21st live session key for one token (`429
  too_many_sessions`) and a workspace token, which has no board of its own
  (`403 board_token_required`). The agent name is resolved as a claim
  resolves it (`KanbanWeb.API.AgentAttribution.work_agent/2`). An accepted
  signal answers `202` with `{directive: null}` and emits
  `[:kanban, :api, :agent_session_signal_recorded]`. A signal holds no claim,
  so it never answers a claim code, and no response echoes a request field.

  The `409`, `422` and `429` bodies carry the code in `error` with a
  `message`, as the design's error table names them; the `403` and `404`
  bodies are the ones every task endpoint already renders
  (`KanbanWeb.API.TaskErrors`).
  """

  use KanbanWeb, :controller

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.Sessions
  alias Kanban.AgentActivity.SessionSignal
  alias Kanban.RateLimit
  alias KanbanWeb.API.AgentAttribution
  alias KanbanWeb.API.TaskActions
  alias KanbanWeb.API.TaskErrors

  plug :rate_limit, :agent_activity when action == :create
  plug :rate_limit, :agent_session when action == :signal
  plug KanbanWeb.API.BoardWriteAccess when action in [:create, :signal]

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

  def signal(conn, params) do
    token = conn.assigns.api_token

    with {:ok, signal} <- SessionSignal.validate(params),
         :ok <- record_signal(token, signal) do
      conn
      |> put_status(:accepted)
      |> json(%{directive: nil})
    else
      {:error, reason} -> render_error(conn, reason)
    end
  end

  defp record_signal(token, signal) do
    attrs = %{signal | agent_name: AgentAttribution.work_agent(token, signal.agent_name)}

    with {:ok, kind, _session} <- Sessions.record_signal(token, attrs) do
      emit_signal_recorded(kind, signal.activity)
    end
  end

  # A signal from an agent holding a claim in Doing is ignored: it is answered
  # like any other, but records nothing and emits nothing.
  defp emit_signal_recorded(:ignored, _activity), do: :ok

  defp emit_signal_recorded(_kind, activity) do
    Kanban.Telemetry.emit(
      [:kanban, :api, :agent_session_signal_recorded],
      %{count: 1},
      %{activity: activity_tag(activity)}
    )

    :ok
  end

  defp activity_tag("after_review"), do: :after_review
  defp activity_tag("after_goal"), do: :after_goal
  defp activity_tag(nil), do: :none

  defp fetch_task(id_or_identifier, board) do
    case TaskActions.fetch_task(id_or_identifier, board, lean: true) do
      {:ok, task} -> {:ok, task}
      {:error, _} -> {:error, :not_found}
    end
  end

  defp rate_limit(conn, surface) do
    case RateLimit.check(surface, identity: "token:#{conn.assigns.api_token.id}") do
      :ok -> conn
      {:error, {:rate_limited, ms}} -> conn |> rate_limited(surface, ms) |> halt()
    end
  end

  defp rate_limited(conn, surface, retry_after_ms) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(div(retry_after_ms, 1000) + 1))
    |> put_status(:too_many_requests)
    |> json(%{
      error: "rate_limited",
      message:
        "Too many #{rate_limited_noun(surface)} for this token. Retry after the number of seconds in the Retry-After header."
    })
  end

  defp rate_limited_noun(:agent_activity), do: "activity reports"
  defp rate_limited_noun(:agent_session), do: "session signals"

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
      message: "The claim has expired. Stop work on this task; another agent may claim it."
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

  defp render_error(conn, {:invalid_signal, errors}), do: invalid_signal(conn, errors)

  # Unreachable after SessionSignal's validation, which checks every stored
  # field; answered the same way, with messages only and no submitted value.
  defp render_error(conn, %Ecto.Changeset{} = changeset) do
    errors =
      Ecto.Changeset.traverse_errors(changeset, fn {message, _opts} -> message end)
      |> Map.new(fn {field, messages} -> {Atom.to_string(field), messages} end)

    invalid_signal(conn, errors)
  end

  defp render_error(conn, :too_many_sessions) do
    conn
    |> put_status(:too_many_requests)
    |> json(%{
      error: "too_many_sessions",
      message:
        "This token already has #{Sessions.max_live_sessions()} live sessions. A session ends when it claims a task or stops signalling."
    })
  end

  defp render_error(conn, :board_required) do
    conn
    |> put_status(:forbidden)
    |> json(%{
      error: "board_token_required",
      message: "Session signals need a board token; a workspace token has no board of its own."
    })
  end

  # The token was deleted after it authenticated this request: the body every
  # unknown token gets, so nothing about the token's state is told.
  defp render_error(conn, :token_not_found) do
    conn
    |> put_status(:unauthorized)
    |> json(%{error: "Invalid API token"})
  end

  defp render_error(conn, reason), do: TaskErrors.render_error(conn, reason)

  defp invalid_signal(conn, errors) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      error: "invalid_signal",
      message: "The session signal has invalid fields.",
      errors: errors
    })
  end
end
