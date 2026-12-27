defmodule Kanban.Imports.Report.Classify do
  @moduledoc """
  Gives each staged key of a run exactly one outcome, for
  `Kanban.Imports.Report`. Pure: it reads only what
  `Kanban.Imports.Report.Sources.load/1` loaded.

  The keys come from the run's split rows, where each key is in exactly one
  list (`import`, `rewrite` or `restricted_held`) of exactly one row, and each
  key is classified once, by the first rule that matches.

  The lists say where the run's mapping places a key now. What the run has
  already done with it wins over that, so a key whose list changes is never said
  to be unwritten once it was written. Its trace is, first to last: a task of
  this run that links to it (`:imported`), a signed-off task that cites it
  (`:rewritten`), a signed-off drop of it with a reason (`:dropped`), and its
  place in a bundle not closed yet (`:held_out` or `:awaiting_review`).

  A restricted issue kept from the agent (`row.restricted_held`) is what its
  trace says, else `:restricted_not_sent`: Import never writes it.

  A key imported directly (`row.import`) is:

    1. `:imported` when a task of this run links to it (even if the task
       was deleted since);
    2. `:failed` when its board failed;
    3. `:board_deleted` when its board was written and deleted since, which
       deletes the links to its tasks too, even to one moved to another board
       before then;
    4. `:writing` while its board is still being written;
    5. what the rest of its trace says;
    6. `:not_written` otherwise.

  A key to rewrite (`row.rewrite`) is `:imported` when a task of this run links
  to it. Otherwise, with the latest round of its group's rewrite, it is:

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

  A key imported directly is on the board of its own project, the part of the
  key before the dash, which for a child need not be its epic's. An epic is on
  the board most of the row's children imported directly are on, its own on a
  tie, as `Kanban.Imports.Mapping.Graph.goal_boards/3` places its goal. That
  rule also leaves out children that no task is written for, which only the
  mapped issues tell, so an epic can be looked up on another board than its goal
  goes to; its task link settles it once the goal is written. A key to rewrite
  is on its row's board.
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

  @typedoc "One staged key with its outcome, its row's id and its board's project."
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
    rewrite = Map.get(sources.rewrites, row.id)
    left = Map.get(sources.left_choices, row.id)
    board = Map.get(boards, row.project)

    imported(row, boards, rewrite, sources) ++
      issues(row, :rewrite, &to_rewrite(&1, rewrite, left, board, sources)) ++
      issues(row, :restricted_held, &(trace(&1, rewrite, sources) || :restricted_not_sent))
  end

  # The issues of one of the row's lists, each with its outcome.
  defp issues(row, list, outcome) do
    for key <- Map.fetch!(row, list), do: issue(row, key, row.project, outcome.(key))
  end

  defp issue(row, key, project, outcome),
    do: %{key: key, outcome: outcome, group: row.id, project: project}

  # The keys imported directly, each by the board it is written to.
  defp imported(row, boards, rewrite, sources) do
    epic_project = epic_project(row)

    for key <- row.import do
      project = if key == row.epic_key, do: epic_project, else: project_of(key)
      outcome = key |> trace(rewrite, sources) |> or_from_board(Map.get(boards, project))
      issue(row, key, project, outcome)
    end
  end

  # The project whose board most of the epic's children go to.
  defp epic_project(%{epic_key: epic_key, project: own} = row) do
    row.import
    |> List.delete(epic_key)
    |> Enum.frequencies_by(&project_of/1)
    |> Enum.min_by(fn {key, count} -> {-count, key != own, key} end, fn -> {own, 0} end)
    |> elem(0)
  end

  defp project_of(key), do: key |> String.split("-", parts: 2) |> hd()

  defp linked?(key, sources), do: MapSet.member?(sources.task_link_keys, key)

  # What the run has already done with `key`, whichever list it is in now.
  defp trace(key, rewrite, sources) do
    cond do
      linked?(key, sources) -> :imported
      MapSet.member?(sources.source_link_keys, key) -> :rewritten
      true -> in_rewrite(key, rewrite)
    end
  end

  defp in_rewrite(key, %{status: :signed_off, drops: drops}),
    do: if(is_map_key(drops, key), do: :dropped)

  defp in_rewrite(key, %{held_out: held_out, bundled: bundled}) do
    cond do
      key in held_out -> :held_out
      MapSet.member?(bundled, key) -> :awaiting_review
      true -> nil
    end
  end

  defp in_rewrite(_key, nil), do: nil

  # A board that failed, went or is being written says more of a key imported
  # directly than its place in a rewrite does.
  defp or_from_board(:imported, _board), do: :imported

  defp or_from_board(trace, board) do
    case from_board(board) do
      :not_written -> trace || :not_written
      outcome -> outcome
    end
  end

  defp to_rewrite(key, rewrite, left, board, sources) do
    if linked?(key, sources),
      do: :imported,
      else: rewritten(key, rewrite, left, board, sources)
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
