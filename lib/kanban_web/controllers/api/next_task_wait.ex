defmodule KanbanWeb.API.NextTaskWait do
  @moduledoc """
  The `?wait=N` long-poll option of `GET /api/tasks/next` (W3010).

  Without `wait` the request goes straight to `TaskActions.next_task/2` and is
  answered exactly as before. With a valid `wait` (a whole number of seconds
  from 1 to 50) the request is held open by `Kanban.Tasks.await_next_task/4`
  until a task becomes claimable for the token or the wait runs out, which
  answers with the usual `:no_next_task` 404. Any other `wait` is a 422.

  Only the REST controller calls this module: the MCP `stride_next_task` tool
  keeps calling `TaskActions.next_task/2` and never waits.
  """

  alias Kanban.Tasks
  alias KanbanWeb.API.TaskActions

  @min_wait_seconds 1
  @max_wait_seconds 50

  # How long a token over its waiting cap is asked to back off.
  @over_cap_retry_after_ms 5_000

  @doc """
  Answers `GET /api/tasks/next`, waiting when `params["wait"]` asks for it.
  Returns a `TaskActions` result tuple.
  """
  def next_task(conn, params) do
    case parse_wait(params["wait"]) do
      :none -> TaskActions.next_task(conn, params)
      {:ok, seconds} -> await_next_task(conn, params, seconds)
      {:error, _reason} = error -> error
    end
  end

  @doc """
  Parses the `wait` query parameter. `nil` (absent) is `:none`; a decimal
  integer string from 1 to 50 is `{:ok, seconds}`; anything else — out of
  range, signed, fractional, trailing text, empty, or a list or map — is
  `{:error, :invalid_wait}`. The value is rejected rather than clamped so a
  client bug shows up instead of silently waiting a different time.
  """
  def parse_wait(nil), do: :none

  # Integer.parse/1 accepts a leading "+"; only plain digits are allowed.
  def parse_wait("+" <> _rest), do: {:error, :invalid_wait}

  def parse_wait(raw) when is_binary(raw) do
    case Integer.parse(raw) do
      {seconds, ""} when seconds in @min_wait_seconds..@max_wait_seconds -> {:ok, seconds}
      _ -> {:error, :invalid_wait}
    end
  end

  def parse_wait(_raw), do: {:error, :invalid_wait}

  defp await_next_task(conn, params, seconds) do
    %{current_board: board, current_user: user, api_token: api_token} = conn.assigns

    case Tasks.await_next_task(api_token.agent_capabilities || [], board.id, user.id,
           wait_ms: seconds * 1000,
           waiter_key: api_token.id
         ) do
      {:ok, task_or_nil} -> TaskActions.next_task_result(conn, params, task_or_nil)
      {:error, :too_many_waiters} -> {:error, {:rate_limited, @over_cap_retry_after_ms}}
    end
  end
end
