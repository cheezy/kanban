defmodule KanbanWeb.ArchiveLive.Filters do
  @moduledoc """
  Pure, in-memory filtering and input coercion for the Archive view.

  Each `apply_*` function is a list transform over already-loaded,
  board-scoped rows — no Ecto, no `current_scope`. `KanbanWeb.ArchiveLive.Index`
  composes them in `recompute_rows/1`, and its event handlers use the
  `parse_*` coercers to turn untrusted chip/input values into the filter
  model. Extracted from the LiveView to keep that module under the size cap and
  to make the filtering logic unit-testable in isolation.

  The reason/assignee/date/search dimensions are independent, so the
  composition order in the caller does not affect the result.
  """
  require Logger

  @valid_reasons [:completed]

  @doc "The archive reasons the chip row can filter by."
  @spec valid_reasons() :: [atom()]
  def valid_reasons, do: @valid_reasons

  # --- Chip counts and the assignee dropdown -------------------------------

  @doc """
  The count behind each reason chip: `:all` plus one entry per
  `valid_reasons/0` reason, counted over the unfiltered rows.
  """
  @spec counts([map()]) :: %{atom() => non_neg_integer()}
  def counts(all_rows) do
    Enum.reduce(@valid_reasons, %{all: length(all_rows)}, fn reason, acc ->
      Map.put(acc, reason, Enum.count(all_rows, &reason_matches?(&1, reason)))
    end)
  end

  @doc """
  The distinct assignees of the already-loaded, board-scoped rows, as plain
  `%{id, name}` maps sorted by name so the dropdown order is deterministic.
  Rows with no assignee (or an unloaded association) are skipped.
  """
  @spec assignees([map()]) :: [%{id: integer(), name: String.t()}]
  def assignees(all_rows) do
    all_rows
    |> Enum.map(& &1.assigned_to)
    |> Enum.filter(&match?(%{id: _}, &1))
    |> Enum.uniq_by(& &1.id)
    |> Enum.map(fn user -> %{id: user.id, name: assignee_name(user)} end)
    |> Enum.sort_by(&String.downcase(&1.name))
  end

  @doc "True when any row has no assignee."
  @spec has_unassigned?([map()]) :: boolean()
  def has_unassigned?(all_rows), do: Enum.any?(all_rows, &is_nil(&1.assigned_to))

  # Mirrors ArchiveRow.user_name/1: name -> email -> "?".
  defp assignee_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp assignee_name(%{email: email}) when is_binary(email), do: email
  defp assignee_name(_), do: "?"

  # --- Row filters ----------------------------------------------------------

  @doc """
  Filter by archive reason, using each row's effective reason
  (`Kanban.Archives.effective_reason/1`), so a reasonless row counts as
  `:completed` only when its task completed.
  """
  def apply_reason(rows, :all), do: rows
  def apply_reason(rows, reason), do: Enum.filter(rows, &reason_matches?(&1, reason))

  @doc "Filter by assignee — `:all`, `:unassigned` (nil), or an integer user id."
  def apply_assignee(rows, :all), do: rows

  def apply_assignee(rows, :unassigned) do
    Enum.filter(rows, &is_nil(&1.assigned_to))
  end

  def apply_assignee(rows, id) when is_integer(id) do
    Enum.filter(rows, fn task -> match?(%{id: ^id}, task.assigned_to) end)
  end

  @doc """
  Filter rows whose task title contains the search query (case-insensitive
  substring). A blank query is a no-op that returns every row. The query is
  untrusted free text — kept a string and matched with `String.contains?/2`,
  never coerced with `String.to_atom`.
  """
  def apply_search(rows, ""), do: rows

  def apply_search(rows, query) do
    needle = String.downcase(query)
    Enum.filter(rows, fn task -> String.contains?(String.downcase(task.title), needle) end)
  end

  @doc """
  Filter rows by the `archived_at` date within an inclusive `[from, to]` range.
  Both bounds are `Date.t() | nil`; a nil bound is open-ended, and both nil is a
  no-op that returns every row. When a bound is set, rows whose `archived_at` is
  nil are excluded rather than raising.

  The day a row was archived on is its local calendar day in `zone` (the
  viewer's timezone, default `"Etc/UTC"`), so a row archived late in the
  evening west of UTC counts towards that evening's date, not the next UTC
  day. A zone the time zone database rejects falls back to the UTC day.
  """
  def apply_date_range(rows, from, to, zone \\ "Etc/UTC")

  def apply_date_range(rows, nil, nil, _zone), do: rows

  def apply_date_range(rows, from, to, zone) do
    Enum.filter(rows, fn task ->
      case task.archived_at do
        %DateTime{} = at -> date_in_range?(Kanban.Timezone.local_date(at, zone), from, to)
        _ -> false
      end
    end)
  end

  defp date_in_range?(date, from, to) do
    (is_nil(from) or Date.compare(date, from) != :lt) and
      (is_nil(to) or Date.compare(date, to) != :gt)
  end

  @doc "True when a row's effective reason is the given reason bucket."
  def reason_matches?(task, target), do: Kanban.Archives.effective_reason(task) == target

  # --- Input coercion -------------------------------------------------------

  @doc """
  Coerce the reason chip's phx-value into the `:filter` model. Unknown values
  log a warning and degrade to `:all`; never `String.to_atom`.
  """
  def parse_reason("all"), do: :all

  def parse_reason(raw) when is_binary(raw) do
    case Enum.find(@valid_reasons, fn r -> Atom.to_string(r) == raw end) do
      nil ->
        Logger.warning("ArchiveLive: unknown filter reason #{inspect(raw)} — defaulting to :all")
        :all

      reason ->
        reason
    end
  end

  def parse_reason(_), do: :all

  @doc """
  Coerce the assignee chip's phx-value into the `:assignee_filter` model. Parse
  ids with `Integer.parse` and string-compare the `"all"`/`"unassigned"`
  sentinels; never `String.to_atom`. Unparseable input degrades to `:all`.
  """
  def parse_assignee("all"), do: :all
  def parse_assignee("unassigned"), do: :unassigned

  def parse_assignee(raw) when is_binary(raw) do
    case Integer.parse(raw) do
      {id, ""} -> id
      _ -> :all
    end
  end

  def parse_assignee(_), do: :all

  @doc """
  Coerce an inbound date string into a `Date.t()`, or nil when absent/invalid.
  Never raises — an unparseable bound becomes nil (open-ended for `apply_date_range/3`).
  """
  def parse_date(value) when is_binary(value) and value != "" do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  def parse_date(_), do: nil
end
