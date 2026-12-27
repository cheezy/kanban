defmodule KanbanWeb.ImportLive.PreviewSamples do
  @moduledoc """
  The sample cards of one destination board on the **Preview** page
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 18): the samples
  `Kanban.Imports.Planner.Samples` picks, by column, each as the card the board
  would show and with an *Imported from* line that opens its Jira issue.

  A card is built the way the board builds one: `card/1` makes an unsaved
  `Kanban.Tasks.Task` of the sample and gives it to
  `KanbanWeb.BoardLive.TaskCardData`, and `KanbanWeb.TaskCard` renders it. It is
  read-only and has no button. Its text is untrusted Jira text and is rendered
  escaped, and the only link is the issue's page, built from the connection's
  site and the key by `Kanban.Imports.TaskLink.Display.browse_url/1`.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Planner.Samples
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.TaskLink.Display
  alias Kanban.Tasks.Task
  alias KanbanWeb.BoardLive.ColumnActions
  alias KanbanWeb.BoardLive.Goals
  alias KanbanWeb.BoardLive.TaskCardData
  alias KanbanWeb.ImportedFromLine
  alias KanbanWeb.TaskCard

  attr :samples, :list, required: true, doc: "the board's `Samples.sample()`s"
  attr :site, :string, default: nil, doc: "the Jira site's address, or nil"
  attr :id, :string, required: true, doc: "the prefix of the DOM ids"

  @doc "The sample cards of a board, by column. Nothing for a board with none."
  def samples(assigns) do
    assigns = assign(assigns, :columns, by_column(assigns.samples))

    ~H"""
    <div :if={@samples != []} id={@id} class="board-samples" style="margin-top: 16px;">
      <h3 style="margin: 0 0 4px; font-size: 13px; font-weight: 600; color: var(--ink);">
        {gettext("Sample cards")}
      </h3>
      <p style="margin: 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.5; text-wrap: pretty;">
        {gettext(
          "Up to %{max} cards as the board will show them: the first of each type in each column. People are matched during Import, so no card shows an assignee. A goal's description is left out too.",
          max: Samples.max_per_board()
        )}
      </p>
      <div
        :for={{column, samples} <- @columns}
        :key={column}
        data-sample-column={column}
        style="margin-top: 12px;"
      >
        <h4
          id={"#{@id}-#{column}"}
          style="margin: 0 0 6px; font-size: 12px; font-weight: 600; color: var(--ink-2);"
        >
          {column_label(column)}
        </h4>
        <ul
          role="list"
          aria-labelledby={"#{@id}-#{column}"}
          style="list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 200px), 1fr)); gap: 12px; align-items: start;"
        >
          <li
            :for={sample <- samples}
            :key={sample.key}
            data-sample={sample.key}
            style="min-width: 0;"
          >
            <TaskCard.task_card
              task={card(sample)}
              column={ColumnActions.column_status(column)}
              read_only
            />
            <ImportedFromLine.imported_from_line key={sample.key} url={browse_url(@site, sample.key)} />
            <p
              :if={sample.archived?}
              data-sample-archived
              style="margin: 4px 0 0; font-size: 12px; color: var(--ink-2); line-height: 1.45;"
            >
              {gettext("Import archives this one, so the board will not show it.")}
            </p>
            <p
              :if={sample.goal_elsewhere}
              data-sample-goal-elsewhere
              style="margin: 4px 0 0; font-size: 12px; color: var(--ink-2); line-height: 1.45; overflow-wrap: anywhere;"
            >
              {gettext(
                "Its epic %{key} becomes a goal on the board %{project}, so this task has no goal.",
                key: sample.goal_elsewhere.key,
                project: sample.goal_elsewhere.project
              )}
            </p>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  @doc "The translated name of a column Import writes to."
  @spec column_label(String.t()) :: String.t()
  def column_label("Backlog"), do: gettext("Backlog")
  def column_label("Doing"), do: gettext("Doing")
  def column_label("Review"), do: gettext("Review")
  def column_label("Done"), do: gettext("Done")

  @doc """
  The card map `KanbanWeb.TaskCard.task_card/1` renders for `sample`, built by
  the board's own rules. The identifiers stand in for the database ids an
  unsaved task has not got.
  """
  @spec card(Samples.sample()) :: map()
  def card(sample) do
    sample
    |> task()
    |> TaskCardData.task_card_data(MapSet.new(), progress(sample), goals(sample.goal))
  end

  defp task(sample) do
    Task
    |> struct(sample.attrs)
    |> struct(
      id: sample.identifier,
      identifier: sample.identifier,
      title: title(sample.attrs.title),
      parent_id: sample.goal && sample.goal.identifier,
      dependencies: sample.dependencies,
      labels: Enum.map(sample.labels, &label/1)
    )
  end

  # `KanbanWeb.LabelChip` shows it, and takes a color only from its own list.
  defp label(%{name: nil, color: color}),
    do: %{id: nil, name: gettext("Label hidden"), color: color}

  defp label(%{name: name, color: color}), do: %{id: nil, name: name, color: color}

  defp title(nil), do: gettext("Title hidden: it looks like it holds a credential.")
  defp title(title), do: title

  defp progress(%{children: nil}), do: %{}
  defp progress(%{identifier: identifier, children: children}), do: %{identifier => children}

  # The board colors each goal by its database id, which does not exist yet.
  defp goals(nil), do: %{}

  defp goals(%{identifier: identifier, title: title}) do
    chip = %{
      identifier: identifier,
      short: title(title),
      color: Goals.goal_accent_color(nil),
      ink: Goals.goal_accent_ink(nil)
    }

    %{identifier => chip}
  end

  # The columns that have a sample, in the board's order.
  defp by_column(samples) do
    grouped = Enum.group_by(samples, & &1.column)
    for column <- Mapping.columns(), in_column = grouped[column], do: {column, in_column}
  end

  defp browse_url(site, key), do: Display.browse_url(%TaskLink{source_site: site, key: key})
end
