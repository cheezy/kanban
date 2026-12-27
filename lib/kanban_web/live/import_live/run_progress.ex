defmodule KanbanWeb.ImportLive.RunProgress do
  @moduledoc """
  The run page's progress blocks (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 4 and 18): the fetch's progress bar and, once Import is pressed,
  each destination board with where it is. Rendering only:
  `KanbanWeb.ImportLive.Show` loads the run, again on each of its broadcasts.
  The import report (`KanbanWeb.ImportLive.ReportSection`) names boards the
  same way, through `board_status_label/1` and `board_error_message/1`.
  """
  use KanbanWeb, :html

  alias Kanban.Imports

  @doc """
  The fetch's progress bar: the issues fetched so far against Jira's
  estimate of the total, full once the run is fetched. The counts are
  computed from `run` here, not in template locals, so LiveView tracks the
  block's changes.
  """
  attr :run, :map, required: true

  def fetch_progress(assigns) do
    {done, total} = progress_counts(assigns.run)
    width = if assigns.run.status == :fetched, do: 100, else: percent({done, total}) || 0

    assigns =
      assign(assigns, done: done, total: total, percent: percent({done, total}), width: width)

    ~H"""
    <div id="import-run-progress" style="margin-top: 14px;">
      <p
        id="import-run-count"
        style="margin: 0 0 8px; font-size: 13px; color: var(--ink); font-variant-numeric: tabular-nums;"
      >
        <%= if @total do %>
          {gettext("%{done} of about %{total} issues fetched", done: @done, total: @total)}
        <% else %>
          {ngettext("%{count} issue fetched", "%{count} issues fetched", @done)}
        <% end %>
      </p>
      <span
        role="progressbar"
        aria-valuemin="0"
        aria-valuemax="100"
        aria-valuenow={@percent}
        aria-label={gettext("Issues fetched")}
        style="display: block; width: 100%; height: 8px; border-radius: 4px; background: var(--surface-2); border: 1px solid var(--line); overflow: hidden;"
      >
        <span style={"display: block; height: 100%; width: #{@width}%; background: var(--st-doing);"}></span>
      </span>
    </div>
    """
  end

  @doc """
  The import's progress, once Import is pressed: how many destination boards
  are done, and each board with where it is, why a failed one failed, and
  **Open board** for a written one (`Kanban.Imports.import_boards/1`).
  Computed from `run` here, so LiveView tracks the block's changes, and
  updated live as the run's broadcasts merge its progress in. Renders
  nothing for a run with no boards yet.
  """
  attr :run, :map, required: true

  def board_progress(assigns) do
    boards = Imports.import_boards(assigns.run)
    done = Enum.count(boards, &(&1.status != :pending))
    total = length(boards)

    assigns =
      assign(assigns,
        boards: boards,
        done: done,
        total: total,
        width: if(total > 0, do: div(done * 100, total), else: 0)
      )

    ~H"""
    <div :if={@boards != []} id="import-run-board-progress" style="margin-top: 14px;">
      <p
        id="import-run-board-count"
        style="margin: 0 0 8px; font-size: 13px; color: var(--ink); font-variant-numeric: tabular-nums;"
      >
        {gettext("%{done} of %{total} boards done", done: @done, total: @total)}
      </p>
      <span
        role="progressbar"
        aria-valuemin="0"
        aria-valuemax="100"
        aria-valuenow={@width}
        aria-label={gettext("Boards imported")}
        style="display: block; width: 100%; height: 8px; border-radius: 4px; background: var(--surface-2); border: 1px solid var(--line); overflow: hidden;"
      >
        <span style={"display: block; height: 100%; width: #{@width}%; background: var(--st-doing);"}></span>
      </span>
      <ul
        id="import-run-boards"
        aria-label={gettext("Boards")}
        style="list-style: none; margin: 12px 0 0; padding: 0;"
      >
        <li
          :for={board <- @boards}
          :key={board.key}
          id={"import-board-#{KanbanWeb.ImportLive.Paths.dom_id(board.key)}"}
          data-status={board.status}
          style="display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 12px; padding: 8px 0; border-top: 1px solid var(--line); font-size: 13px; line-height: 1.5;"
        >
          <span style="font-weight: 600; color: var(--ink); overflow-wrap: anywhere;">
            {board.key}
          </span>
          <span style="color: var(--ink-2);">{board_status_label(board.status)}</span>
          <span
            :if={board.status == :failed}
            style="flex-basis: 100%; color: var(--ink);"
          >
            {board_error_message(board.error)}
          </span>
          <.link
            :if={board.status == :written and is_integer(board.board_id)}
            navigate={~p"/boards/#{board.board_id}"}
            id={"open-board-#{board.board_id}"}
            style="margin-left: auto; color: var(--color-primary);"
          >
            {gettext("Open board")}
          </.link>
        </li>
      </ul>
    </div>
    """
  end

  @doc false
  def board_status_label(:pending), do: gettext("Waiting")
  def board_status_label(:written), do: gettext("Written")
  def board_status_label(:failed), do: gettext("Not written")

  @doc false
  # Why a board was not written, from its fixed error code.
  def board_error_message("not_allowed"),
    do: gettext("The person who started this import can no longer import into this workspace.")

  def board_error_message("workspace_refused"),
    do: gettext("The workspace was archived or left before this board was written.")

  def board_error_message("connection_missing"),
    do: gettext("This import's Jira connection was deleted.")

  def board_error_message("not_importable"),
    do: gettext("An issue for this board cannot be written as a task.")

  def board_error_message("nothing_to_write"),
    do: gettext("Nothing was left to write to this board.")

  def board_error_message("invalid_row"),
    do: gettext("An issue for this board was refused when it was written.")

  def board_error_message(_code), do: gettext("This board could not be written.")

  @doc false
  # Whether any board of the run failed.
  def failed_boards?(run),
    do: run |> Imports.import_boards() |> Enum.any?(&(&1.status == :failed))

  @doc false
  # The issues fetched so far and Jira's estimate of the total (nil until
  # counted).
  def progress_counts(%{progress: progress}) when is_map(progress) do
    done = progress |> Map.get("done", 0) |> count()
    total = progress |> Map.get("total") |> count()
    {done, if(total > 0, do: total)}
  end

  def progress_counts(_run), do: {0, nil}

  @doc false
  def percent({_done, nil}), do: nil
  def percent({done, total}), do: min(100, div(done * 100, total))

  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_value), do: 0
end
