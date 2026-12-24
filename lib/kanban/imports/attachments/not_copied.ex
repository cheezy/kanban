defmodule Kanban.Imports.Attachments.NotCopied do
  @moduledoc """
  The Jira files of an imported issue that were not copied onto its task,
  each with its reason (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section
  14.3). They stay links to Jira.

  They are kept under `"files_not_copied"` in the unmapped data of the
  issue's import link (`Kanban.Imports.TaskLink`), one map per file:

      %{"id" => "10019", "filename" => "shot.png", "reason" => "too_large"}

  `reason` is a code of `t:Kanban.Imports.Rewrite.SourceFiles.reason/0`, never
  `:restricted`: a restricted file is not listed anywhere. `filename` is
  untrusted Jira text, cleaned and cut as an upload's name is
  (`Kanban.Attachments.Filename`), or nil when nothing is left of it. The
  address Jira gave is not kept: `Kanban.Imports.TaskLink.Display.file_url/2` builds the file's page
  from the site and the id.

  A `failed` file someone asked to try again
  (`Kanban.Imports.Attachments.Retry`) has `"retry" => true` too. It is no
  longer settled, so the copy asks for it, but it stays listed until it is
  copied or refused: when the copy never comes to it, the task still says
  the file is missing.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments.Filename
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo

  @key "files_not_copied"
  @failed "failed"

  @typedoc "A file that was not copied, as the copy notes it."
  @type entry :: %{id: String.t(), filename: String.t() | nil, reason: SourceFiles.reason()}

  @typedoc """
  A file that was not copied, as the link lists it. `retry?` is whether it is
  to be tried again.
  """
  @type listed :: %{
          id: String.t(),
          filename: String.t() | nil,
          reason: String.t(),
          retry?: boolean()
        }

  @doc "The key of a link's unmapped data that lists the files."
  @spec key() :: String.t()
  def key, do: @key

  @doc """
  The files `link` lists, or those in its scrubbed unmapped data. Anything
  that is not an entry is left out.
  """
  @spec list(TaskLink.t()) :: [listed()]
  def list(%TaskLink{unmapped: %{@key => entries}}) when is_list(entries) do
    for %{"id" => id, "reason" => reason} = entry when is_binary(id) and is_binary(reason) <-
          entries,
        do: %{
          id: id,
          filename: text(entry["filename"]),
          reason: reason,
          retry?: entry["retry"] == true
        }
  end

  def list(%TaskLink{}), do: []

  defp text(name) when is_binary(name), do: name
  defp text(_name), do: nil

  @doc """
  Lists `entries` on the link with id `link_id`, in place of what it said of
  the same files before, and drops every file its task was given meanwhile.

  The link's row is locked while it is read and written, so of two jobs
  neither loses what the other wrote. Returns `:gone` when the link was
  deleted.
  """
  @spec record(integer(), [entry()]) :: :ok | :gone
  def record(link_id, entries) when is_integer(link_id) and is_list(entries) do
    {:ok, result} =
      Repo.transact(fn ->
        from(l in TaskLink, where: l.id == ^link_id, lock: "FOR UPDATE")
        |> Repo.one()
        |> write(entries)
      end)

    result
  end

  defp write(nil, _entries), do: {:ok, :gone}

  defp write(link, entries) do
    with {:ok, _link} <- replace(link, listed_with(link, entries)), do: {:ok, :ok}
  end

  defp replace(link, listed) do
    link
    |> TaskLink.changeset(%{unmapped: put_in_unmapped(listed, link.unmapped)})
    |> Repo.update()
  end

  defp listed_with(link, entries) do
    ids = Enum.map(entries, & &1.id)
    copied = copied_ids(link)
    kept = link |> list() |> Enum.reject(&(&1.id in ids))

    for %{id: id} = entry <- kept ++ entries, id not in copied, do: to_map(entry)
  end

  defp put_in_unmapped([], unmapped), do: Map.delete(unmapped, @key)
  defp put_in_unmapped(listed, unmapped), do: Map.put(unmapped, @key, listed)

  defp to_map(%{retry?: true} = entry),
    do: entry |> Map.delete(:retry?) |> to_map() |> Map.put("retry", true)

  defp to_map(%{id: id, filename: filename, reason: reason}),
    do: %{"id" => id, "filename" => stored_name(filename), "reason" => to_string(reason)}

  # As an upload's name is stored: no control characters or bidi overrides,
  # and at most 255 characters.
  defp stored_name(name) do
    case Filename.sanitize(name) do
      {:ok, name} -> name
      {:error, _reason} -> nil
    end
  end

  @doc """
  Marks the files the link with id `link_id` lists as `failed` to be tried
  again, and returns how many were not marked yet. Every other entry stays as
  it is. The link's row is locked meanwhile, as in `record/2`.
  """
  @spec retry_failed(integer()) :: non_neg_integer()
  def retry_failed(link_id) when is_integer(link_id) do
    {:ok, count} =
      Repo.transact(fn ->
        from(l in TaskLink, where: l.id == ^link_id, lock: "FOR UPDATE")
        |> Repo.one()
        |> mark_failed()
      end)

    count
  end

  defp mark_failed(nil), do: {:ok, 0}

  defp mark_failed(link) do
    {marked, count} =
      link
      |> list()
      |> Enum.map_reduce(0, fn
        %{reason: @failed, retry?: false} = entry, count -> {%{entry | retry?: true}, count + 1}
        entry, count -> {entry, count}
      end)

    with {:ok, _link} <- replace(link, Enum.map(marked, &to_map/1)), do: {:ok, count}
  end

  @doc """
  The Jira ids of the files the task of `link` was given, those since removed
  in Stride included.
  """
  @spec copied_ids(TaskLink.t()) :: MapSet.t(String.t())
  def copied_ids(%TaskLink{task_id: nil}), do: MapSet.new()

  def copied_ids(%TaskLink{} = link) do
    from(l in AttachmentLink,
      where: l.task_id == ^link.task_id and l.board_id == ^link.board_id,
      where: l.source_site == ^link.source_site,
      select: l.external_id
    )
    |> Repo.all()
    |> MapSet.new()
  end
end
