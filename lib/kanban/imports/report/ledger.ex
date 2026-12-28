defmodule Kanban.Imports.Report.Ledger do
  @moduledoc """
  What a run's report keeps of its issues once their staging is purged
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 17 and 21.3), so the
  report still accounts for every issue and file.

  `write/1` runs in the transaction that purges the staging: 14 days after an
  import (`Kanban.Imports.Retention`), or at once when every board failed
  (`Kanban.Imports.Importing`). A run that failed while fetching, or was
  cancelled, imported nothing and has no ledger; undoing an import deletes it
  (`delete/1`).

  The rows have the columns the report reads of staging, so
  `Kanban.Imports.Staging` reads them with the same queries (`source/0`). A read
  of a whole row fails, as there is no `issue_type` or `byte_size`. They hold
  what places an issue in the report, and nothing else of it: its key, title,
  kind, status, resolution, the moves of its status, its epic's and parent's
  keys, and each file's id, name and address. Never a description, a comment, a
  person or a custom field.
  Where an issue ended is not kept: the report still works that out from the
  run's boards, links and rewrites, so it stays true.

  A restricted issue loses its title and its files' names, and so does an issue
  or a file whose title or name looks like a credential. A file a restricted
  comment points at is only counted, so nothing of it is kept, not even its id.
  The addresses of a restricted issue's other files stay, because they tell
  which of them its rewrite's bundle left out; a download never shows them.

  The ledger of an import that failed on every board has nothing to undo, so it
  goes by age instead (`purge_failed/1`, run by `Kanban.Imports.Retention`).

  The rows are untrusted Jira text and are never logged. Nothing here
  authorizes.
  """

  import Ecto.Query, only: [from: 2, where: 3]

  alias Kanban.Imports.Report.SafeText
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Repo

  @source {"import_report_items", StagedItem}

  # Rows per INSERT, well under PostgreSQL's 65,535 bind parameters.
  @chunk_size 1_000

  # A counted file that is never named. The decoder needs an id and an address.
  @unnamed_file %{"external_id" => "restricted", "url" => "", "restricted?" => true}

  @doc "The ledger as a queryable for `Kanban.Imports.Staging`'s reads."
  @spec source() :: {String.t(), module()}
  def source, do: @source

  @doc """
  Writes the ledger of `run` from its staged issues and returns how many rows
  it wrote. For the transaction that purges them.
  """
  @spec write(Run.t()) :: {:ok, non_neg_integer()}
  def write(%Run{} = run) do
    files = files(run)
    now = DateTime.utc_now(:second)

    count =
      run
      |> Staging.split_items()
      |> Enum.chunk_every(@chunk_size)
      |> Enum.reduce(0, fn items, count ->
        {written, _rows} = Repo.insert_all(@source, Enum.map(items, &row(&1, files, now)))
        count + written
      end)

    {:ok, count}
  end

  @doc "Deletes the ledger of `run` and returns how many rows went."
  @spec delete(Run.t()) :: {:ok, non_neg_integer()}
  def delete(%Run{id: run_id}) do
    {count, _rows} = @source |> where([i], i.run_id == ^run_id) |> Repo.delete_all()
    {:ok, count}
  end

  @doc """
  Deletes the ledgers written by `cutoff` of runs that failed, and returns how
  many rows went.
  """
  @spec purge_failed(DateTime.t()) :: non_neg_integer()
  def purge_failed(%DateTime{} = cutoff) do
    failed = from(r in Run, where: r.status == :failed, select: r.id)

    {count, _rows} =
      @source
      |> where([i], i.inserted_at <= ^cutoff and i.run_id in subquery(failed))
      |> Repo.delete_all()

    count
  end

  defp row(%StagedItem{} = item, files, now) do
    %{
      run_id: item.run_id,
      external_id: item.external_id,
      key: item.key,
      status_category: item.status_category,
      epic_key: item.epic_key,
      parent_key: item.parent_key,
      data: data(item.data, Map.get(files, item.external_id, [])),
      inserted_at: now,
      updated_at: now
    }
  end

  defp data(%{"restricted?" => true} = data, files),
    do: placed(data, nil, Enum.map(files, &Map.put(&1, "filename", nil)))

  defp data(data, files), do: placed(data, SafeText.text(data["title"]), files)

  defp placed(data, title, files) do
    Map.merge(data, %{
      "title" => title,
      "transitions" => status_moves(data["transitions"]),
      "attachments" => files
    })
  end

  # Without the person who made each move.
  defp status_moves(moves) when is_list(moves),
    do: for(%{"field" => "status"} = move <- moves, do: Map.delete(move, "actor"))

  defp status_moves(_none), do: nil

  # Each issue's files by the issue's Jira id, in Jira's order.
  defp files(run) do
    hidden = Staging.hidden_files(run)

    for item <- Staging.files_items(run), into: %{} do
      %{attachments: attachments} = SourceFiles.hide(item, hidden)
      {item.external_id, Enum.map(attachments, &file/1)}
    end
  end

  defp file(%{restricted?: true}), do: @unnamed_file

  defp file(file) do
    %{
      "external_id" => file.external_id,
      "filename" => SafeText.raw_file_name(file.filename),
      "url" => file.url,
      "restricted?" => false
    }
  end
end
