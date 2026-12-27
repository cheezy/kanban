defmodule KanbanWeb.API.ImportRewriteJSON do
  @moduledoc """
  JSON rendering for the rewrite API (`KanbanWeb.API.ImportRewriteController`):
  the body of `GET /api/import_rewrites/:id`, the body of an accepted
  `POST /api/import_rewrites/:id/draft`, and the status and body of every
  refusal. The bundle itself is never rendered here: it is sent as the stored
  bytes.
  """

  alias Kanban.Boards.Board
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Tasks.Task
  alias KanbanWeb.Plugs.ImportDraftBody

  @doc "The body of `GET /api/import_rewrites/:id`."
  def show(%{access: %{rewrite: rewrite}}), do: %{data: rewrite(rewrite)}

  @doc """
  The rendered fields of one rewrite: its status, the bundle's SHA-256 (`nil`
  while it is `preparing`, also when it still holds the bundle that is being
  replaced), the destination board, the goal of a split epic and the note
  from Send back until the next draft answers it.
  """
  def rewrite(%Rewrite{board: %Board{} = board} = rewrite) do
    %{
      id: rewrite.id,
      status: rewrite.status,
      bundle_sha256: served_sha256(rewrite),
      board: %{id: board.id, name: board.name},
      goal: goal(rewrite.goal),
      send_back_note: rewrite.send_back_note
    }
  end

  defp served_sha256(%Rewrite{status: :preparing}), do: nil
  defp served_sha256(%Rewrite{bundle_sha256: sha256}), do: sha256

  defp goal(%Task{} = goal), do: %{id: goal.id, identifier: goal.identifier}
  defp goal(_none), do: nil

  @doc """
  The status and body of a refusal from `Kanban.Imports.RewriteApi.fetch/4`,
  other than the rate limit, which `KanbanWeb.API.TaskErrors` renders. Every
  rewrite the token may not use, and every one that does not exist, gets the
  same `404` body.
  """
  @spec error(atom() | {:plan_required, :imports} | {:invalid_draft, [map()]}) ::
          {Plug.Conn.status(), map()}
  def error(:not_found), do: {:not_found, %{error: "Rewrite not found"}}

  # An unknown or malformed file id, another rewrite's file, one the bundle
  # does not list, or a stored object that is gone: one body, so ids reveal
  # nothing.
  def error(:file_not_found), do: {:not_found, %{error: "File not found"}}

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

  def error(:run_not_imported) do
    {:conflict,
     %{
       error: "run_not_imported",
       message: "The import run is not in the imported state, so its rewrites take no drafts."
     }}
  end

  def error(:stale_bundle) do
    {:conflict,
     %{
       error: "stale_bundle",
       message:
         "The draft names a bundle that is not the current one. Fetch the bundle again and redraft."
     }}
  end

  def error(:stale_note) do
    {:conflict,
     %{
       error: "stale_note",
       message:
         "The rewrite was sent back with a note this draft does not answer: its send_back_note_sha256 is not the note's SHA-256. Fetch the rewrite and its bundle again and redraft with the note."
     }}
  end

  def error(:draft_too_large) do
    {:request_entity_too_large,
     %{
       error: "draft_too_large",
       message: "The draft is over the size or task cap.",
       max_bytes: ImportDraftBody.max_bytes(),
       max_tasks: Draft.max_tasks()
     }}
  end

  def error({:invalid_draft, errors}) when is_list(errors) do
    {:unprocessable_entity,
     %{
       error: "invalid_draft",
       message: "The draft is not valid. Fix every error listed and submit it again.",
       errors: Enum.map(errors, &Map.take(&1, [:index, :field, :message]))
     }}
  end

  @doc """
  The body of an accepted `POST /api/import_rewrites/:id/draft`: the
  rewrite, now `drafted`, with the stored draft's hash and time, the task
  count, the coverage report and whether it leaves nothing uncovered.
  """
  def draft(%{result: %{rewrite: rewrite} = result}) do
    %{
      data:
        rewrite
        |> rewrite()
        |> Map.merge(%{
          draft_sha256: rewrite.draft_sha256,
          drafted_at: rewrite.drafted_at,
          task_count: result.task_count,
          coverage: result.report,
          coverage_complete: result.complete
        })
    }
  end
end
