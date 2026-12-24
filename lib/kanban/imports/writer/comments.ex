defmodule Kanban.Imports.Writer.Comments do
  @moduledoc """
  The comments of one imported board, written inside
  `Kanban.Imports.Writer`'s transaction (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 14.2, 14.6 and 20).

  Each goal and task gets its issue's comments, oldest first, each with the
  Jira `created` time as its `inserted_at`, put on the struct before the
  changeset, which does not cast it (section 14.6).

    * A **restricted** comment (visible only to a group or project role, or
      a Jira Service Management internal note) is skipped and counted. Its
      text was never fetched, and nothing of it reaches the board.
    * A comment that is **blank** after conversion, or whose text cannot be
      stored, is skipped and counted under `empty`, since the comment
      changeset refuses it and one such comment must not roll the board back.
    * A comment over the 10,000-codepoint cap is **shortened**, at a whole
      character, so that the prefix, the text and *(shortened on import,
      full text in Jira)* fit.

  People are not matched yet (section 15), so every comment has no author
  and starts with *Originally by Jane Doe:*. The prefix carries no date,
  unlike the wording of section 14.2: the comment's own time is the Jira
  time, which the board shows in the reader's time zone, and a date stored
  in English text could not be. `mentioned_user_ids` stays empty, so no
  mention notification is ever sent, and `edited_at` is not set.

  Nothing here notifies or broadcasts: rows are inserted through
  `Kanban.Tasks.TaskComment.changeset/2` and `Repo.insert_all/3`, never
  through `Kanban.Tasks.Comments`.
  """

  alias Ecto.Changeset
  alias Kanban.ChangesetText
  alias Kanban.Imports.Writer.Rows
  alias Kanban.Tasks.TaskComment

  @shortened_note "\n\n(shortened on import, full text in Jira)"
  @unknown_author "a Jira user"
  @name_max_length 255

  @typedoc """
  What a board's comments step wrote and skipped. `ids` says which task
  comment each written Jira comment became: by the issue's `external_id`,
  the Jira comment id to the comment's id.
  """
  @type counts :: %{
          written: non_neg_integer(),
          restricted: non_neg_integer(),
          empty: non_neg_integer(),
          shortened: non_neg_integer(),
          ids: %{String.t() => %{String.t() => integer()}}
        }

  @doc """
  What becomes of one Jira `comment`: `{:ok, content, shortened?}` with the
  text to store, or `{:skip, :restricted}` or `{:skip, :empty}`.
  """
  @spec content(map()) :: {:ok, String.t(), boolean()} | {:skip, :restricted | :empty}
  def content(%{restricted?: true}), do: {:skip, :restricted}

  def content(%{body: body} = comment) when is_binary(body) do
    if ChangesetText.storable?(body) and ChangesetText.visible?(body),
      do: fit(prefix(comment), body),
      else: {:skip, :empty}
  end

  def content(_comment), do: {:skip, :empty}

  defp prefix(comment), do: "Originally by #{author_name(comment)}:\n\n"

  defp author_name(%{author: %{name: name}}) when is_binary(name) do
    if ChangesetText.storable?(name) and ChangesetText.visible?(name),
      do: name |> String.trim() |> cut(@name_max_length),
      else: @unknown_author
  end

  defp author_name(_comment), do: @unknown_author

  # The comment changeset caps content in codepoints, not graphemes, so every
  # length here is counted in codepoints: a comment of combining marks or
  # multi-codepoint emoji is shortened rather than refused.
  defp fit(prefix, body) do
    max = TaskComment.content_max_length()

    if codepoints(prefix) + codepoints(body) <= max do
      {:ok, prefix <> body, false}
    else
      room = max - codepoints(prefix) - codepoints(@shortened_note)
      {:ok, prefix <> cut(body, room) <> @shortened_note, true}
    end
  end

  defp codepoints(text), do: text |> String.codepoints() |> length()

  # The longest run of whole graphemes from the start of `text` whose
  # codepoints fit in `room`, so a character is never split.
  defp cut(text, room) do
    text
    |> String.graphemes()
    |> Enum.reduce_while({[], 0}, fn grapheme, {kept, used} ->
      used = used + codepoints(grapheme)
      if used <= room, do: {:cont, {[grapheme | kept], used}}, else: {:halt, {kept, used}}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> IO.iodata_to_binary()
  end

  @doc """
  `comments` oldest first, by their Jira time, keeping Jira's order between
  equal times; a comment with no time goes last.
  """
  @spec oldest_first([map()]) :: [map()]
  def oldest_first(comments) when is_list(comments),
    do: Enum.sort_by(comments, &sort_key/1)

  defp sort_key(%{created_at: %DateTime{} = at}), do: {0, DateTime.to_unix(at, :microsecond)}
  defp sort_key(_comment), do: {1, 0}

  @doc """
  Writes the comments of every goal and task `entry`: `task_ids` maps an
  entry's `external_id` to its task's id, and `now` is the time of a
  comment Jira gave no time for. Every kept comment is validated by
  `Kanban.Tasks.TaskComment.changeset/2` before any is inserted.

  Returns `{:ok, t:counts/0}`, or `{:error, {:invalid_row, external_key, changeset}}`.
  """
  @spec insert_comments(Ecto.Repo.t(), [map()], %{String.t() => integer()}, DateTime.t()) ::
          {:ok, counts()} | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def insert_comments(repo, entries, task_ids, %DateTime{} = now) do
    {kept, counts} = sort_out(entries, task_ids)

    with {:ok, rows} <- Rows.validate_each(kept, &comment_row(&1, now)) do
      ids = Rows.insert_with_ids(repo, TaskComment, rows)
      {:ok, Map.merge(counts, %{written: length(ids), ids: jira_ids(kept, ids)})}
    end
  end

  defp jira_ids(kept, ids) do
    for {%{comment_id: comment_id} = row, id} when is_binary(comment_id) <- Enum.zip(kept, ids),
        reduce: %{} do
      acc -> Map.update(acc, row.external_id, %{comment_id => id}, &Map.put(&1, comment_id, id))
    end
  end

  defp sort_out(entries, task_ids) do
    counts = %{written: 0, restricted: 0, empty: 0, shortened: 0}

    {kept, counts} =
      for entry <- entries,
          comment <- oldest_first(entry.comments),
          reduce: {[], counts} do
        acc -> sort_one(entry, comment, task_ids, acc)
      end

    {Enum.reverse(kept), counts}
  end

  defp sort_one(entry, comment, task_ids, {kept, counts}) do
    case content(comment) do
      {:skip, reason} ->
        {kept, bump(counts, reason)}

      {:ok, content, shortened?} ->
        row = %{
          external_id: entry.external_id,
          external_key: entry.external_key,
          comment_id: comment[:external_id],
          task_id: Map.fetch!(task_ids, entry.external_id),
          content: content,
          at: comment.created_at
        }

        {[row | kept], if(shortened?, do: bump(counts, :shortened), else: counts)}
    end
  end

  defp bump(counts, key), do: Map.update!(counts, key, &(&1 + 1))

  defp comment_row(%{task_id: task_id, content: content, at: at}, now) do
    time = Rows.naive_second(at || now)

    %TaskComment{task_id: task_id, inserted_at: time, updated_at: time}
    |> TaskComment.changeset(%{content: content})
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, row} -> {:ok, Map.take(row, TaskComment.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end
end
