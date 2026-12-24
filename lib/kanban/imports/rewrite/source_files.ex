defmodule Kanban.Imports.Rewrite.SourceFiles do
  @moduledoc """
  Which files of some Jira issues are copied, and what a failed copy means
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 14.3 and 20), for
  the files of a rewrite's issues (`Kanban.Imports.Rewrite.FileCopy`) and
  those of issues imported as tasks (`Kanban.Imports.Attachments`).

  `hide/2` marks the files a restricted comment on another issue points at.
  `plan/2` sorts the attachments of some items into the files to copy and
  the ones refused before anything is asked of Jira: all of them, for a run
  set to leave its files in Jira. `classify/1` turns what
  the copy got for one file into what it does next.

  The reasons a file is not copied are fixed codes. `t:reason/0` lists them;
  all but `:restricted` are what a bundle's `files_not_copied`, and an
  imported task's, show. A restricted file is never listed anywhere: only
  counted.

  Every function is pure. Names and types come from Jira and are untrusted:
  nothing here logs one or makes an atom of it.
  """

  alias Kanban.Attachments.ContentType
  alias Kanban.Attachments.Filename
  alias Kanban.Attachments.Limits
  alias Kanban.Imports.FileChoice
  alias Kanban.Imports.HiddenFiles
  alias Kanban.Imports.Item
  alias Kanban.Imports.Rewrite.Bundle.Entry
  alias Kanban.Imports.Run

  @typedoc """
  Why a file is not copied:

    * `:restricted` — a restricted comment points at it, or may;
    * `:bad_name` — it has no name Stride can store;
    * `:empty` — it has no bytes;
    * `:type_not_stored` — its type is not one Stride stores;
    * `:type_mismatch` — its name or contents do not match its type;
    * `:too_large` — it is over the size limit, or larger than Jira said;
    * `:too_many_files` — its task has as many files as a task may have; a
      rewrite's file, on no task yet, never gets it;
    * `:link_only` — the import was set to leave its files in Jira
      (`Kanban.Imports.FileChoice`);
    * `:plan` — the workspace's plan does not include attachments;
    * `:quota` — the organization's storage is full;
    * `:failed` — Jira refused it, or it could not be read or stored.
  """
  @type reason ::
          :restricted
          | :bad_name
          | :empty
          | :type_not_stored
          | :type_mismatch
          | :too_large
          | :too_many_files
          | :link_only
          | :plan
          | :quota
          | :failed

  @typedoc "A file to copy: the attachment, and the key of the issue it is on."
  @type source :: %{key: String.t(), attachment: Item.attachment()}

  @typedoc "The files to copy, oldest first, and why each other one is not, by id."
  @type plan :: %{copy: [source()], refused: %{optional(String.t()) => reason()}}

  @typedoc """
  What to do after one file: `:held` (the rewrite, or the task, was given it
  before), `{:refused, reason}` (leave this one out and go on),
  `{:stop, reason}` (no other file would do better), `:transient` (worth
  another attempt), `{:snooze, seconds}` (Jira asked to wait) or `:closed`
  (the rewrite takes no more files, or the import was undone).
  """
  @type verdict ::
          :held
          | {:refused, reason()}
          | {:stop, reason()}
          | :transient
          | {:snooze, pos_integer()}
          | :closed

  # What the jobs that copy files try at most (their max_attempts).
  @attempts 10

  @store_reasons %{
    too_large: :too_large,
    type_not_allowed: :type_not_stored,
    type_mismatch: :type_mismatch,
    empty: :empty,
    too_many_files: :too_many_files
  }

  @doc """
  `item` with each file that is in `hidden`
  (`Kanban.Imports.Staging.hidden_files/1`) marked restricted. A restricted
  comment may point at a file of another issue, whose own marks say nothing of
  it.
  """
  @spec hide(Item.t(), HiddenFiles.t()) :: Item.t()
  def hide(%Item{external_id: issue_id} = item, hidden) do
    attachments =
      for file <- item.attachments do
        if HiddenFiles.hidden?(file, issue_id, hidden),
          do: %{file | restricted?: true, comment_external_id: nil},
          else: file
      end

    %{item | attachments: attachments}
  end

  @doc """
  The plan for `items`: the ones a rewrite's bundle sends
  (`Kanban.Imports.Rewrite.Bundle.sent_items/1`), or one imported issue.
  """
  @spec plan([Item.t()]) :: plan()
  def plan(items) when is_list(items) do
    sources = Enum.flat_map(items, &sources/1)

    %{copy: to_copy(sources), refused: refused(sources)}
  end

  @doc """
  The plan for `items` as `run` was set to treat files: as `plan/1`, but with
  nothing to copy when it leaves them in Jira. A file another rule refuses
  keeps that rule's reason.
  """
  @spec plan([Item.t()], Run.t()) :: plan()
  def plan(items, %Run{} = run) when is_list(items) do
    plan = plan(items)
    if FileChoice.link_only?(run), do: leave_in_jira(plan), else: plan
  end

  defp leave_in_jira(%{copy: copy, refused: refused}) do
    left = Map.new(copy, &{&1.attachment.external_id, :link_only})
    %{copy: [], refused: Map.merge(refused, left)}
  end

  defp to_copy(sources) do
    copy = for {source, nil} <- sources, do: source
    Enum.sort_by(copy, &age/1)
  end

  defp refused(sources) do
    for {%{attachment: %{external_id: id}}, reason} when reason != nil <- sources,
        into: %{},
        do: {id, reason}
  end

  defp sources(%Item{} = item) do
    visible = item |> Entry.visible_files() |> MapSet.new(& &1.external_id)

    for attachment <- item.attachments do
      source = %{key: item.external_key, attachment: attachment}

      if attachment.external_id in visible,
        do: {source, refusal(attachment)},
        else: {source, :restricted}
    end
  end

  # What the store would refuse for the name, type or size Jira gives, so no
  # request is spent on it. The store checks them all again, and like it this
  # judges the cleaned name.
  defp refusal(attachment) do
    case Filename.sanitize(attachment[:filename]) do
      {:ok, name} ->
        attachment[:mime_type]
        |> ContentType.normalize(name)
        |> refusal(name, attachment[:size])

      {:error, _reason} ->
        :bad_name
    end
  end

  defp refusal(type, name, size) do
    cond do
      size == 0 -> :empty
      not ContentType.allowed?(type) -> :type_not_stored
      not ContentType.extension_matches?(type, name) -> :type_mismatch
      is_integer(size) and size > Limits.max_file_bytes() -> :too_large
      true -> nil
    end
  end

  @doc """
  `list` for the attempt with this number, from 1: each starts a tenth of the
  list further on, at least one entry, and comes back to the ones it passed at
  the end. Entries that keep failing, however many in a row, or one that
  raises, then do not stop every later one from being tried within the ten
  attempts of a copy job.
  """
  @spec start_at([entry], pos_integer()) :: [entry] when entry: term()
  def start_at([], _attempt), do: []

  def start_at(list, attempt) when is_list(list) do
    count = length(list)
    step = ceil(count / @attempts)
    {first, rest} = Enum.split(list, rem((attempt - 1) * step, count))
    rest ++ first
  end

  # Oldest first, so a full quota keeps the earliest files; one with no time
  # goes last.
  defp age(%{attachment: %{external_id: id, created_at: created_at}}),
    do: {unix(created_at), String.length(id), id}

  defp unix(%DateTime{} = at), do: DateTime.to_unix(at)
  defp unix(_at), do: :none

  @doc """
  What to do about an error from Jira
  (`{:jira, t:Kanban.Imports.Sources.JiraCloud.Client.error/0}`,
  `download/4`'s own, and `:incomplete` for a body shorter than the size Jira
  gave) or from `Kanban.Attachments.store_rewrite_file/3` or
  `Kanban.Attachments.import_attachment/4` (`{:store, reason}`).

  A redirect is refused for its file, never followed. `:unsafe_url` is worth
  another attempt, because a site whose name does not resolve for a moment
  gives it too, and nothing was sent.
  """
  @spec classify({:jira | :store, term()}) :: verdict()
  def classify({:jira, {:retry_after, seconds}}), do: {:snooze, seconds}

  def classify({:jira, reason}) when reason in [:unauthorized, :token_missing],
    do: {:stop, :failed}

  def classify({:jira, :body_too_large}), do: {:refused, :too_large}

  def classify({:jira, reason}) when reason in [:unsafe_url, :unwritable, :incomplete],
    do: :transient

  def classify({:jira, {:transport, _reason}}), do: :transient

  # A request timeout, too early, and Jira's own failures.
  def classify({:jira, {:http_status, status}}) when status in [408, 425] or status >= 500,
    do: :transient

  def classify({:jira, _refused}), do: {:refused, :failed}

  def classify({:store, closed}) when closed in [:rewrite_closed, :import_closed], do: :closed
  def classify({:store, :already_copied}), do: :held
  def classify({:store, {:plan_required, _feature}}), do: {:stop, :plan}
  def classify({:store, :quota_exceeded}), do: {:stop, :quota}

  def classify({:store, reason}) when is_map_key(@store_reasons, reason),
    do: {:refused, Map.fetch!(@store_reasons, reason)}

  def classify({:store, %Ecto.Changeset{errors: errors}}) do
    cond do
      Keyword.has_key?(errors, :external_id) -> :held
      Keyword.has_key?(errors, :filename) -> {:refused, :bad_name}
      true -> {:refused, :failed}
    end
  end

  # :not_found (the uploader has just gone), :unreadable and
  # :storage_unavailable.
  def classify({:store, _transient}), do: :transient
end
