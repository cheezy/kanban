defmodule Kanban.Imports.Attachments.Retry do
  @moduledoc """
  **Retry failed files** on the run page
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 14.3 and 21).

  `retry_failed_files/3` marks the files listed as `failed` on the import
  links of the run's tasks to be tried again
  (`Kanban.Imports.Attachments.NotCopied`) and enqueues
  `Kanban.Imports.Workers.AttachmentWorker` once for each board that has one.
  The job tries exactly the files that are not settled: those copied, and
  those left as links for another reason, are not asked for. A marked file
  stays listed on its task until it is copied or refused, so nothing is lost
  when the staged data is purged before the job comes to it.

  The person's account and org-admin role are re-read first
  (`Kanban.Imports.reload/2` and `authorize/4`, as the `:import` action);
  `created_by_id` on the run grants them nothing. The job itself acts with
  the rights of the run's creator and the run's connection, as the first copy
  did, so when that person may no longer import, or the connection or its
  token is gone, nothing is marked and the reason is returned.

  Each link is changed in a transaction of its own, so this never holds the
  rows of two tasks while someone deletes them. The jobs are enqueued in one
  transaction that holds the run's row against **Undo import**: an undo that
  committed first leaves nothing to enqueue, and a later one cancels the
  jobs. Should the server stop between the two steps, the daily
  `Kanban.Imports.Attachments.Stranded` enqueues the boards.

  A file of a deleted task, of an issue no longer staged, or listed as failed
  in a rewrite's frozen bundle cannot be retried and is left as it is.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Imports
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @open_statuses [:importing, :imported]

  @typedoc """
  Why no file is tried again: a run error, or `{:copy_refused, code}` when the
  job could not ask Jira for a file (`t:Kanban.Imports.Fetch.error_code/0`).
  """
  @type error :: Imports.run_error() | {:copy_refused, Fetch.error_code()}

  @doc """
  Tries the failed files of `run` again: see the moduledoc.

  Returns `{:ok, count}` with how many files are tried again, 0 when none
  could be, or an error: a refusal, `:workspace_archived`,
  `:invalid_transition` for a run that is neither `importing` nor `imported`,
  `{:copy_refused, code}`, or `:stale` when it was undone meanwhile. Options:
  `:surface` (default `:context`).
  """
  @spec retry_failed_files(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, error()}
  def retry_failed_files(scope, %Run{} = run, opts \\ []) do
    with :ok <- rights(scope, run, opts),
         {:ok, open} <- open(Queries.get_run_by_id(run.id)),
         :ok <- source(open),
         do: retry(open)
  end

  defp retry(run) do
    {count, board_ids} = mark_failed(run)

    with {:ok, current} <- enqueue(run, board_ids), do: tell_run_page(current, count)
  end

  defp tell_run_page(_run, 0), do: {:ok, 0}

  defp tell_run_page(run, count) do
    Fetch.broadcast(run)
    {:ok, count}
  end

  defp rights(scope, run, opts) do
    surface = Keyword.get(opts, :surface, :context)

    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <- Imports.authorize(fresh, workspace, :import, surface: surface, run_id: run.id),
         do: not_archived(workspace)
  end

  defp not_archived(%Workspace{archived_at: nil}), do: :ok
  defp not_archived(%Workspace{}), do: {:error, :workspace_archived}

  defp open(%Run{status: status} = run) when status in @open_statuses, do: {:ok, run}
  defp open(_moved_or_gone), do: {:error, :invalid_transition}

  # What the job checks before it asks Jira for anything.
  defp source(run) do
    with {:error, code} <- Fetch.check_source(run), do: {:error, {:copy_refused, code}}
  end

  # How many failed files are to be tried again now, and the boards of their
  # tasks.
  defp mark_failed(run) do
    marked =
      for {link_id, board_id} <- failed_links(run),
          count = NotCopied.retry_failed(link_id),
          count > 0,
          do: {count, board_id}

    {marked |> Enum.map(&elem(&1, 0)) |> Enum.sum(),
     marked |> Enum.map(&elem(&1, 1)) |> Enum.uniq()}
  end

  defp failed_links(%Run{id: run_id}) do
    from(l in TaskLink,
      join: s in StagedItem,
      on: s.run_id == l.run_id and s.external_id == l.external_id,
      where: l.run_id == ^run_id and not is_nil(l.task_id),
      where:
        fragment(
          "?->(?::text) @> ?",
          l.unmapped,
          ^NotCopied.key(),
          ^[%{"reason" => "failed"}]
        ),
      order_by: [asc: l.id],
      select: {l.id, l.board_id}
    )
    |> Repo.all()
  end

  defp enqueue(run, board_ids) do
    Repo.transact(fn ->
      with {:ok, current} <- hold(run), :ok <- enqueue_each(current, board_ids) do
        {:ok, current}
      end
    end)
  end

  # Undo locks the row FOR UPDATE, which this holds off; a job storing a file
  # takes the same lock as this one, so neither waits for the other.
  defp hold(%Run{id: run_id}) do
    case from(r in Run, where: r.id == ^run_id, lock: "FOR KEY SHARE") |> Repo.one() do
      %Run{status: status} = run when status in @open_statuses -> {:ok, run}
      _undone_or_gone -> {:error, :stale}
    end
  end

  # A board whose job still waits gets no second one: it takes these files.
  defp enqueue_each(run, board_ids) do
    Enum.each(board_ids, fn board_id ->
      {:ok, _job} = AttachmentWorker.enqueue(run.id, board_id)
    end)
  end
end
