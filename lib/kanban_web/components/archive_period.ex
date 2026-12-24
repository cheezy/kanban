defmodule KanbanWeb.ArchivePeriod do
  @moduledoc """
  The words people read about how long archived tasks are kept
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.4; D14): the Archive
  page's header and pending lines, each archived row's state, and the period
  sentence the archive prompts and the board move card carry.

  Every retention string lives here, so the Archive page, the board's bulk
  bar and task card, and the workspace move card say the same thing. Dates
  go through `KanbanWeb.LocalTime` in styles with the year. The data comes
  from `Kanban.Archives.RetentionStatus`.
  """
  use KanbanWeb, :html

  alias Kanban.Archives.RetentionStatus
  alias KanbanWeb.LocalTime

  @doc """
  "Archived tasks are deleted N days after they are archived.", or `nil` when
  `days` is `nil` or `:infinity` (nothing is deleted).
  """
  @spec sentence(RetentionStatus.days() | nil) :: String.t() | nil
  def sentence(days) when is_integer(days) and days > 0 do
    ngettext(
      "Archived tasks are deleted %{count} day after they are archived.",
      "Archived tasks are deleted %{count} days after they are archived.",
      days
    )
  end

  def sentence(_kept_forever), do: nil

  @doc "`base` with the period sentence after it when archived tasks are deleted."
  @spec confirm(String.t(), RetentionStatus.days() | nil) :: String.t()
  def confirm(base, days) do
    case sentence(days) do
      nil -> base
      sentence -> base <> " " <> sentence
    end
  end

  @doc """
  The move card's line: the Organization's period and when it starts to
  apply to a moved board (D11).
  """
  @spec move_line(RetentionStatus.days()) :: String.t()
  def move_line(days) when is_integer(days) and days > 0 do
    ngettext(
      "Archived tasks in this Organization are deleted %{count} day after they are archived.",
      "Archived tasks in this Organization are deleted %{count} days after they are archived.",
      days
    ) <>
      " " <>
      gettext(
        "This period starts to apply to a moved board 7 days after the move. Until then, its archived tasks are kept at least as long as before."
      )
  end

  def move_line(:infinity), do: gettext("This Organization keeps archived tasks forever.")

  @doc "The text of a row's retention state."
  @spec row_state_text(RetentionStatus.row_state()) :: String.t()
  def row_state_text({:deleted_after, datetime}),
    do: gettext("Deleted on or after %{date}", date: LocalTime.format(datetime, :short_date))

  def row_state_text(:kept_goal), do: gettext("Kept while a task in this goal is open")
  def row_state_text(:kept_dependency), do: gettext("Kept while another task depends on it")
  def row_state_text(:kept_link), do: gettext("Kept while a task linked to it is kept")
  def row_state_text(:kept_forever), do: gettext("Kept forever")

  @doc "The row state's kind, for a `data-` attribute."
  @spec row_state_kind(RetentionStatus.row_state()) :: String.t()
  def row_state_kind({:deleted_after, _datetime}), do: "deleted_after"
  def row_state_kind(state) when is_atom(state), do: Atom.to_string(state)

  @doc """
  The Archive page's header lines: the period in force and, with a waiting
  change, when the new period starts.
  """
  attr :status, RetentionStatus, required: true

  def period_header(assigns) do
    ~H"""
    <div
      data-archive-retention
      style="padding: 6px 28px 0; display: flex; flex-direction: column; gap: 2px; font-size: 12.5px; color: var(--ink-2);"
    >
      <p data-archive-retention-period style="margin: 0;">
        {sentence(@status.days) || gettext("Archived tasks on this board are kept forever.")}
      </p>
      <p :if={@status.pending} data-archive-retention-pending style="margin: 0;">
        {pending_text(@status.pending)}
      </p>
    </div>
    """
  end

  defp pending_text(%{days: days, effective_at: effective_at}) do
    ngettext(
      "From %{date}, archived tasks will be deleted %{count} day after they are archived.",
      "From %{date}, archived tasks will be deleted %{count} days after they are archived.",
      days,
      date: LocalTime.format(effective_at, :date)
    )
  end
end
