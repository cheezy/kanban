defmodule Kanban.Imports.Report.Classify do
  @moduledoc """
  Gives each staged key of a run exactly one outcome, for
  `Kanban.Imports.Report`. Pure: it reads only what
  `Kanban.Imports.Report.Sources.load/1` loaded.

  The keys come from the run's split rows, where each key is in exactly one
  list (`import`, `rewrite` or `restricted_held`) of exactly one row, and each
  key is classified once, by the first rule that matches.

  A restricted issue kept from the agent (`row.restricted_held`) is always
  `:restricted_not_sent`: Import never writes it.

  A key imported directly (`row.import`) is:

    1. `:imported` when a task of this run links to it (even if the task
       was deleted since);
    2. `:failed` when its board failed;
    3. `:board_deleted` when its board was written and deleted since, which
       deletes the links to its tasks too, even to one moved to another board
       before then;
    4. `:writing` while its board is still being written;
    5. `:not_written` otherwise.

  A key to rewrite (`row.rewrite`), with the latest round of its group's
  rewrite, is:

    1. `:left_in_jira` when the rewrite was left in Jira, or when there is no
       rewrite and the row was left in Jira on the Rewrite or import page.
       Left wins over a failed board: the work was never going to be written;
    2. once signed off: `:rewritten` when a written task cites it, even if
       the task was deleted or purged since, else `:dropped` when it was dropped whole with a reason, else
       `:not_written`. Rewritten wins over dropped, since its text is in
       Stride. A drop of one source id never changes the outcome;
    3. while the rewrite is waiting for the agent or for review:
       `:held_out` when the bundle held it out for credential-shaped text,
       else `:awaiting_review`. Marks on an open draft are not final, so they
       do not count as dropped yet;
    4. with no rewrite: `:failed`, `:board_deleted`, `:writing` or
       `:not_written` from its board, as for a key imported directly. A
       deleted board deletes its rewrites.

  A key's board is its row's project, the part of the key before the dash.
  An epic whose goal was placed on another project's board is still
  `:imported` through its task link; only the `:failed`, `:board_deleted` and
  `:writing` rules read the project.
  """

  @outcomes [
    :imported,
    :rewritten,
    :awaiting_review,
    :held_out,
    :dropped,
    :left_in_jira,
    :restricted_not_sent,
    :failed,
    :board_deleted,
    :writing,
    :not_written
  ]

  @typedoc "Where a staged key ended up."
  @type outcome ::
          :imported
          | :rewritten
          | :awaiting_review
          | :held_out
          | :dropped
          | :left_in_jira
          | :restricted_not_sent
          | :failed
          | :board_deleted
          | :writing
          | :not_written

  @typedoc "One staged key with its outcome, its row's id and its project."
  @type issue :: %{key: String.t(), outcome: outcome(), group: String.t(), project: String.t()}

  @doc "Every outcome, in the order the report shows them."
  @spec outcomes() :: [outcome()]
  def outcomes, do: @outcomes

  @doc """
  One issue per staged key in `sources.rows`, in split order, each with
  exactly one outcome.
  """
  @spec classify(map()) :: [issue()]
  def classify(%{rows: rows} = sources) do
    boards = Map.new(sources.boards, &{&1.key, &1})
    Enum.flat_map(rows, &classify_row(&1, boards, sources))
  end

  defp classify_row(row, boards, sources) do
    board = Map.get(boards, row.project)
    rewrite = Map.get(sources.rewrites, row.id)
    left = Map.get(sources.left_choices, row.id)

    issues(row, :import, &imported(&1, board, sources)) ++
      issues(row, :rewrite, &rewritten(&1, rewrite, left, board, sources)) ++
      issues(row, :restricted_held, fn _key -> :restricted_not_sent end)
  end

  # The issues of one of the row's lists, each with its outcome.
  defp issues(row, list, outcome) do
    for key <- Map.fetch!(row, list),
        do: %{key: key, outcome: outcome.(key), group: row.id, project: row.project}
  end

  defp imported(key, board, sources) do
    if MapSet.member?(sources.task_link_keys, key), do: :imported, else: from_board(board)
  end

  defp rewritten(_key, %{status: :left_in_jira}, _left, _board, _sources), do: :left_in_jira
  defp rewritten(_key, nil, %{}, _board, _sources), do: :left_in_jira

  defp rewritten(key, %{status: :signed_off, drops: drops}, _left, _board, sources) do
    cond do
      MapSet.member?(sources.source_link_keys, key) -> :rewritten
      Map.has_key?(drops, key) -> :dropped
      true -> :not_written
    end
  end

  defp rewritten(key, %{status: status, held_out: held_out}, _left, _board, _sources)
       when status in [:pending, :drafted] do
    if key in held_out, do: :held_out, else: :awaiting_review
  end

  defp rewritten(_key, %{status: :preparing}, _left, _board, _sources), do: :awaiting_review
  defp rewritten(_key, nil, nil, board, _sources), do: from_board(board)

  defp from_board(%{status: :failed}), do: :failed
  defp from_board(%{status: :written, board_name: nil}), do: :board_deleted
  defp from_board(%{status: :pending}), do: :writing
  defp from_board(_board), do: :not_written
end
