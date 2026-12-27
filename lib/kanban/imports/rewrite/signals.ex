defmodule Kanban.Imports.Rewrite.Signals do
  @moduledoc """
  The quality signals of the **Rewrite or import** page
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 6A.2): how thin the
  issues to rewrite are in Jira, per epic, so the importer sees where the
  rewrite needs the most review and what may be better left in Jira.

    * `:thin_description`: no description, or one under
      `min_description_length/0` characters, attached files, web addresses,
      table borders and the spaces around it aside;
    * `:no_acceptance_criteria`: nothing in the description that reads as
      acceptance criteria: no checklist, and no *Acceptance criteria*, *AC* or
      *Definition of done* heading (section 11.3 names the three), panels and
      table cells included. The design also counts a mapped acceptance-criteria
      field, but the mapping has no custom fields yet, so none is looked for;
    * `:stale`: not updated in Jira for `stale_days/0` days or more;
    * `:no_estimate`: neither story points nor a time estimate. Zero is an
      estimate, as it is for `Kanban.Imports.Mapping.Defaults`;
    * `:repeated_title`: the title of an issue in another epic or no-epic
      group has the same words and numbers, whatever their case, order,
      punctuation or articles. That other issue may be in any status;
    * `:many_sub_tasks`: `many_sub_tasks/0` sub-tasks or more, whatever their
      status: work already split up in Jira, which the rewrite may split
      another way.

  The first four are read from one issue (`issue_signals/2`), so a caller can
  drop each description as soon as it has been read; `by_row/4` adds the last
  two and counts them per row of `Kanban.Imports.Paths`. Only the issues a row
  would rewrite are counted. The epic itself is counted only when it is all the
  row has to rewrite (`epic_alone?/1`).

  Signals is a pure function over staged data. Titles and descriptions are
  untrusted Jira text: they are matched and compared, never returned or turned
  into an atom.
  """

  @signals [
    :thin_description,
    :no_acceptance_criteria,
    :stale,
    :no_estimate,
    :repeated_title,
    :many_sub_tasks
  ]

  @min_description_length 100
  @stale_days 180
  @many_sub_tasks 5

  # Dropped from a title before it is compared, unless nothing else is left.
  @articles ~w(a an the)

  @typedoc "One quality signal of section 6A.2."
  @type signal ::
          :thin_description
          | :no_acceptance_criteria
          | :stale
          | :no_estimate
          | :repeated_title
          | :many_sub_tasks

  @typedoc "How many of a row's issues have each signal, in `signals/0` order, none of them 0."
  @type counts :: [{signal(), pos_integer()}]

  @typedoc "The parts of a `t:Kanban.Imports.Paths.row/0` read here."
  @type row :: %{
          :id => String.t(),
          :epic_key => String.t() | nil,
          :import => [String.t()],
          :rewrite => [String.t()],
          optional(atom()) => term()
        }

  @doc "Every signal, in the order they are shown."
  @spec signals() :: [signal()]
  def signals, do: @signals

  @doc "The length, in characters, below which a description is thin."
  @spec min_description_length() :: pos_integer()
  def min_description_length, do: @min_description_length

  @doc "The days without an update after which an issue is stale."
  @spec stale_days() :: pos_integer()
  def stale_days, do: @stale_days

  @doc "The sub-tasks from which an issue has many."
  @spec many_sub_tasks() :: pos_integer()
  def many_sub_tasks, do: @many_sub_tasks

  @doc """
  Whether the epic itself is all `row` has to rewrite, so its signals are the
  epic's own.

      iex> Signals.epic_alone?(%{id: "P-1", epic_key: "P-1", import: [], rewrite: ["P-1"]})
      true
      iex> Signals.epic_alone?(%{id: "P-1", epic_key: "P-1", import: [], rewrite: ["P-1", "P-2"]})
      false
  """
  @spec epic_alone?(row()) :: boolean()
  def epic_alone?(%{epic_key: epic_key, rewrite: rewrite}), do: rewrite == [epic_key]

  @doc """
  The signals of one issue on its own, the first four of `signals/0`, from
  its staged `data` (`"body"`, `"updated_at"`, `"estimate"` and
  `"time_estimate_seconds"`). `as_of` is when it was fetched. An issue whose
  last update is not known is not called stale.

      iex> Signals.issue_signals(%{"body" => "Fix it", "estimate" => 2}, ~U[2026-12-01 12:00:00Z])
      [:thin_description, :no_acceptance_criteria]
  """
  @spec issue_signals(map(), DateTime.t()) :: [signal()]
  def issue_signals(data, %DateTime{} = as_of) when is_map(data) do
    body = text(data["body"])

    for {signal, true} <- [
          thin_description: thin?(body),
          no_acceptance_criteria: not acceptance_criteria?(body),
          stale: stale?(data["updated_at"], as_of),
          no_estimate: not estimated?(data)
        ],
        do: signal
  end

  @doc """
  The signals of each row, by row id: `issue_signals` holds what
  `issue_signals/2` gave for each issue, by key, `titles` every staged
  issue's title, by key, and `sub_tasks` how many staged sub-tasks an issue
  has, by key. A row with no signals is not in the map.
  """
  @spec by_row(
          [row()],
          %{String.t() => [signal()]},
          %{String.t() => String.t() | nil},
          %{String.t() => non_neg_integer()}
        ) :: %{String.t() => counts()}
  def by_row(rows, issue_signals, titles, sub_tasks)
      when is_list(rows) and is_map(issue_signals) and is_map(titles) and is_map(sub_tasks) do
    across = %{
      repeated_title: repeated_titles(rows, titles),
      many_sub_tasks: many_sub_tasks(sub_tasks)
    }

    for row <- rows,
        counts = row |> to_rewrite() |> count(issue_signals, across),
        counts != [],
        into: %{},
        do: {row.id, counts}
  end

  @doc """
  The keys of the issues whose title has the same words as one in another
  row. The epics' own titles are not compared.

      iex> rows = [
      ...>   %{id: "P-1", epic_key: "P-1", import: [], rewrite: ["P-2"]},
      ...>   %{id: "P-3", epic_key: "P-3", import: ["P-4"], rewrite: []}
      ...> ]
      iex> Signals.repeated_titles(rows, %{"P-2" => "Add a login page", "P-4" => "Login page: add"})
      MapSet.new(["P-2", "P-4"])
  """
  @spec repeated_titles([row()], %{String.t() => String.t() | nil}) :: MapSet.t(String.t())
  def repeated_titles(rows, titles) when is_list(rows) and is_map(titles) do
    rows
    |> Enum.flat_map(&titled_issues(&1, titles))
    |> Enum.group_by(& &1.words)
    |> Map.values()
    |> Enum.filter(&several_rows?/1)
    |> List.flatten()
    |> MapSet.new(& &1.key)
  end

  # -- one issue -----------------------------------------------------------------

  defp text(body) when is_binary(body), do: body
  defp text(_body), do: ""

  # The patterns below read untrusted text, and a match that backtracks too far
  # raises. So their repeats are bounded, or none can take what the next one does.

  defp thin?(body), do: body |> own_words() |> String.at(@min_description_length - 1) |> is_nil()

  # The description without what `Kanban.Imports.Text.Adf` writes for attached
  # files, web addresses and the borders of tables, none of which describes work.
  defp own_words(body) do
    body
    |> String.replace(~r/\[(?:image|file)(?:: [^\[\]\n]{0,300})?\] \(attached\)/u, " ")
    |> String.replace(~r{https?://[^\s)|]+}iu, " ")
    |> String.replace(~r/[\s|-]{2,}/u, " ")
    |> String.trim()
  end

  # Read line by line, and a table row cell by cell.
  defp acceptance_criteria?(body) do
    may_name_criteria?(body) and
      body |> String.split(["\n", "|"], trim: true) |> Enum.any?(&criteria?/1)
  end

  # Most descriptions hold none of these, and need no reading by line.
  defp may_name_criteria?(body) do
    body =~ ~r/(?<![\p{L}\p{N}])(?:acceptance|definition|acs?(?!\p{L}))|- \[/iu
  end

  defp criteria?(line) do
    # Adf starts every panel with this, whatever the panel says.
    line = String.replace(line, ~r/^[\h>]*\*\*Note:\*\*/u, "")
    {lead, words} = split_lead(line)

    checklist?(line) or label?(words) or (heading?(lead) and names_criteria?(title(lead, words)))
  end

  # What stands before the first word: quote and list marks, a number, an emoji,
  # `#` and `**`.
  defp split_lead(line) do
    [lead] = Regex.run(~r/^[^\p{L}\p{N}]{0,40}+(?:\d{1,3}[.)])?+[^\p{L}\p{N}]{0,40}+/u, line)
    {lead, binary_part(line, byte_size(lead), byte_size(line) - byte_size(lead))}
  end

  defp checklist?(line), do: line =~ ~r/^[\h>]*- \[[ x]\]/u

  defp heading?(lead), do: String.contains?(lead, ["#", "**"])

  # A Markdown heading takes the whole line, and a bold one what is in bold.
  defp title(lead, words) do
    if String.contains?(lead, "#"), do: words, else: words |> String.split("**", parts: 2) |> hd()
  end

  # The words anywhere in a heading, or "AC for ...". They may be in italics
  # (`_`), which `\b` does not see as the end of a word.
  defp names_criteria?(title) do
    title =~
      ~r/(?<![\p{L}\p{N}])(?:acceptance\h{1,3}criteri(?:a|on)|definition\h{1,3}of\h{1,3}done)(?![\p{L}\p{N}])|^acs?\h{1,3}for\b/iu
  end

  # The words, which may be numbered (AC1), alone at the start of a line or set
  # off from what follows by a colon, a bracket or a dash.
  defp label?(words) do
    words =~
      ~r/^(?:acceptance\h{1,3}criteri(?:a|on)(?:\h{1,3}for\b[^:：]{1,80}(?=[:：]))?|definition\h{1,3}of\h{1,3}done|acs?)(?:\h?[-#]?\h?\d{1,3})?_?(?:\h{0,3}(?:\*\*|[:：(]|[-–—]\h|(?<=\d)\.\h)|\h*$)/iu
  end

  defp stale?(updated_at, as_of) when is_binary(updated_at) do
    case DateTime.from_iso8601(updated_at) do
      {:ok, at, _offset} -> not DateTime.after?(at, DateTime.add(as_of, -@stale_days, :day))
      {:error, _reason} -> false
    end
  end

  defp stale?(_updated_at, _as_of), do: false

  defp estimated?(data),
    do: is_number(data["estimate"]) or is_number(data["time_estimate_seconds"])

  # -- rows ----------------------------------------------------------------------

  defp to_rewrite(row),
    do: if(epic_alone?(row), do: row.rewrite, else: List.delete(row.rewrite, row.epic_key))

  defp many_sub_tasks(sub_tasks) do
    for {key, count} <- sub_tasks, count >= @many_sub_tasks, into: MapSet.new(), do: key
  end

  defp count(keys, issue_signals, across) do
    counts =
      keys
      |> Enum.flat_map(&all_signals(&1, issue_signals, across))
      |> Enum.frequencies()

    for signal <- @signals, count = counts[signal], do: {signal, count}
  end

  defp all_signals(key, issue_signals, across) do
    Map.get(issue_signals, key, []) ++ for {signal, keys} <- across, key in keys, do: signal
  end

  # -- titles --------------------------------------------------------------------

  defp titled_issues(row, titles) do
    for key <- row.import ++ row.rewrite,
        key != row.epic_key,
        words = title_words(titles[key]),
        words != [],
        do: %{words: words, row_id: row.id, key: key}
  end

  defp several_rows?([first | others]), do: Enum.any?(others, &(&1.row_id != first.row_id))

  defp title_words(title) when is_binary(title) do
    words =
      title
      |> String.normalize(:nfkc)
      |> String.downcase()
      # A dot between digits stays, so release 1.2 is not release 2.1.
      |> String.split(~r/(?:[^\p{L}\p{M}\p{N}.]|(?<!\p{N})\.|\.(?!\p{N}))+/u, trim: true)
      |> Enum.uniq()
      |> Enum.sort()

    case words -- @articles do
      [] -> words
      kept -> kept
    end
  end

  defp title_words(_title), do: []
end
