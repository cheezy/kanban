defmodule KanbanWeb.TargetDependencyRow do
  @moduledoc """
  Rows and the warning for a delivery target's dependencies, shared by the
  Edit Target page (`KanbanWeb.TargetLive.Form`) and the target page
  (`KanbanWeb.TargetLive.Show`).

  `target_dependency_row/1` renders one neighbouring target: its name (a link
  to the target page when `navigate` is set), its "Due." date and, when a
  status summary is given, its "Est." date with slip chip and its status
  badge, then an optional action button (Add or Remove). It follows the
  layout and tokens of `KanbanWeb.ProgramTargetManageRow` and takes the
  status and estimate styling from `KanbanWeb.StripCardStyle`, as
  `KanbanWeb.ProgramTargetRow` does.

  `dependency_warning/1` renders when the target is due before one or more
  of its predecessors is estimated to finish.

  Pure presentation: it loads no data, and a hidden button is never the gate.
  The event handlers re-check every action through `Kanban.Targets`.
  """
  use KanbanWeb, :html

  import KanbanWeb.StripCardStyle

  alias Kanban.Targets.Status

  @doc """
  Renders one dependency row.

  ## Attrs

    * `target` - the neighbouring `Kanban.Targets.DeliveryTarget`. Required.
    * `summary` - its `t:Kanban.Targets.Progress.target_summary/0`. When
      `nil`, the estimate and status cells are left out.
    * `event` - the `phx-click` event the action button emits. The button
      renders only when both `event` and `label` are set.
    * `label` - the action button's text, already translated.
    * `navigate` - when true, the name links to the target page.
  """
  attr :target, :map, required: true
  attr :summary, :map, default: nil
  attr :event, :string, default: nil
  attr :label, :string, default: nil
  attr :navigate, :boolean, default: false

  def target_dependency_row(assigns) do
    assigns = derive_assigns(assigns)

    ~H"""
    <div
      data-dependency-row
      data-target-id={@target.id}
      style={[
        "display: grid; grid-template-columns: minmax(0, 1fr) auto auto auto auto;",
        "align-items: center; gap: 12px;",
        "padding: 6px 14px; border-bottom: 1px solid var(--line);"
      ]}
    >
      <span data-target-col="name" style={name_style()}>
        <.link
          :if={@navigate}
          navigate={~p"/targets/#{@target}"}
          style="color: var(--ink); text-decoration: none;"
        >
          {@target.name}
        </.link>
        <span :if={not @navigate} style="color: var(--ink);">{@target.name}</span>
      </span>

      <span
        data-target-col="due"
        style="font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono); white-space: nowrap;"
      >
        {gettext("Due. %{date}", date: format_date(@target.target_date))}
      </span>

      <span
        data-target-col="estimate"
        style="display: inline-flex; align-items: center; gap: 6px; white-space: nowrap;"
      >
        <span
          :if={@estimate}
          style={estimated_date_style(@slipped?)}
          title={estimated_date_title(@slipped?, @target.target_date)}
          data-estimated-date
          data-estimate-slipped={@slipped?}
        >
          {gettext("Est. %{date}", date: format_date(@estimate))}
        </span>
        <span :if={@slipped?} style={slip_chip_style()} data-estimate-slip-chip>
          {gettext("Slipped")}
        </span>
      </span>

      <span data-target-col="status">
        <span :if={@status} style={badge_style(@token)} data-target-status={@status}>{@label_text}</span>
      </span>

      <span style="display: inline-flex; justify-content: flex-end;">
        <.button
          :if={@event && @label}
          type="button"
          style="height: 1.5rem; min-height: 1.5rem; padding: 0 0.625rem; font-size: 0.6875rem;"
          phx-click={@event}
          phx-value-target_id={@target.id}
        >
          {@label}
        </.button>
      </span>
    </div>
    """
  end

  @doc """
  Renders the warning that `target` is due before each of `late` is
  estimated to finish. Renders nothing when `late` is empty.

  ## Attrs

    * `target` - the `Kanban.Targets.DeliveryTarget` being viewed. Required.
    * `late` - the late predecessors' `t:Kanban.Targets.Progress.target_summary/0`
      maps, as `Kanban.Targets.dependency_overview/3` returns them. Required.
  """
  attr :target, :map, required: true
  attr :late, :list, required: true

  def dependency_warning(assigns) do
    ~H"""
    <div
      :if={@late != []}
      data-dependency-warning
      role="status"
      style={[
        "display: flex; align-items: flex-start; gap: 8px; margin-bottom: 12px;",
        "padding: 8px 12px; border-radius: 8px;",
        "background: var(--st-doing-soft); border: 1px solid var(--line);",
        "color: var(--st-doing); font-size: 12.5px;"
      ]}
    >
      <.icon name="hero-exclamation-triangle" class="h-4 w-4 shrink-0" />
      <ul style="margin: 0; padding: 0; list-style: none;">
        <li :for={summary <- @late} data-late-predecessor={summary.target.id}>
          {gettext(
            "This target is due %{date}, before %{name} is estimated to finish (%{estimate})",
            date: format_date(@target.target_date),
            name: summary.target.name,
            estimate: format_date(summary.estimated_completion_date)
          )}
        </li>
      </ul>
    </div>
    """
  end

  defp name_style do
    [
      "min-width: 0; font-size: 12.5px; font-weight: 500;",
      "overflow: hidden; text-overflow: ellipsis; white-space: nowrap;"
    ]
  end

  defp derive_assigns(%{summary: nil} = assigns) do
    assigns
    |> assign(:estimate, nil)
    |> assign(:slipped?, false)
    |> assign(:status, nil)
    |> assign(:token, nil)
    |> assign(:label_text, nil)
  end

  defp derive_assigns(%{summary: summary, target: target} = assigns) do
    {token, label_text} = status_badge(summary.status)
    estimate = Map.get(summary, :estimated_completion_date)

    assigns
    |> assign(:estimate, estimate)
    |> assign(:slipped?, Status.slipped?(estimate, target.target_date))
    |> assign(:status, summary.status)
    |> assign(:token, token)
    |> assign(:label_text, label_text)
  end
end
