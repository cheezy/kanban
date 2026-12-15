defmodule KanbanWeb.API.ImportRewriteJSON do
  @moduledoc """
  JSON rendering for the rewrite API (`KanbanWeb.API.ImportRewriteController`):
  the body of `GET /api/import_rewrites/:id` and the status and body of every
  refusal. The bundle itself is never rendered here: it is sent as the stored
  bytes.
  """

  alias Kanban.Boards.Board
  alias Kanban.Imports.Rewrite
  alias Kanban.Tasks.Task

  @doc "The body of `GET /api/import_rewrites/:id`."
  def show(%{access: %{rewrite: rewrite}}), do: %{data: rewrite(rewrite)}

  @doc """
  The rendered fields of one rewrite: its status, the bundle's SHA-256 (`nil`
  while it is `preparing`), the destination board, the goal of a split epic
  and any note from Send back.
  """
  def rewrite(%Rewrite{board: %Board{} = board} = rewrite) do
    %{
      id: rewrite.id,
      status: rewrite.status,
      bundle_sha256: rewrite.bundle_sha256,
      board: %{id: board.id, name: board.name},
      goal: goal(rewrite.goal),
      send_back_note: rewrite.send_back_note
    }
  end

  defp goal(%Task{} = goal), do: %{id: goal.id, identifier: goal.identifier}
  defp goal(_none), do: nil

  @doc """
  The status and body of a refusal from `Kanban.Imports.RewriteApi.fetch/4`,
  other than the rate limit, which `KanbanWeb.API.TaskErrors` renders. Every
  rewrite the token may not use, and every one that does not exist, gets the
  same `404` body.
  """
  @spec error(atom() | {:plan_required, :imports}) :: {Plug.Conn.status(), map()}
  def error(:not_found), do: {:not_found, %{error: "Rewrite not found"}}

  def error({:plan_required, :imports}) do
    {:forbidden,
     %{
       error: "plan_required",
       feature: "imports",
       message: "Jira imports are available to workspaces in an Organization."
     }}
  end

  def error(:not_ready) do
    {:conflict,
     %{
       error: "not_ready",
       message: "The rewrite's bundle is still being prepared. Try again later."
     }}
  end

  def error(:rewrite_closed) do
    {:conflict, %{error: "rewrite_closed", message: "The rewrite is signed off or left in Jira."}}
  end
end
