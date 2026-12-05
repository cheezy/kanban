defmodule KanbanWeb.TaskLive.Components.ChangedFilesSection do
  @moduledoc """
  The Changed files section of the task detail view: the diff panel while the
  task's diff may be shown, the note that diffs are removed once the review is
  over (W2988), or, for a task on a board whose Organization refuses code
  diffs, the note that the Organization turned diffs off (W2991).

  Split out of `KanbanWeb.TaskLive.ViewComponent` to keep that module under the
  module-size guidance in `AGENTS.md`, following `TaskDetailAside` (W2006).
  """
  use KanbanWeb, :html

  import KanbanWeb.ReviewReportHelpers.ChangedFiles, only: [changed_file_paths: 1]

  import KanbanWeb.ReviewReportHelpers.Panels,
    only: [changed_files_panel_visible?: 1, changed_files_removed_note_visible?: 1]

  alias KanbanWeb.ReviewDiffPanel
  alias KanbanWeb.SectionHead

  attr :task, :map, required: true
  attr :diffs_refused?, :boolean, default: false
  attr :selected_changed_file, :any, default: nil
  attr :target, :any, default: nil

  def changed_files_section(assigns) do
    ~H"""
    <%= cond do %>
      <% @diffs_refused? -> %>
        <SectionHead.section_head title={gettext("Changed files")} />
        <p
          data-changed-files-refused-note
          style="margin: 0; font-size: 12.5px; color: var(--ink-2);"
        >
          {gettext("Your Organization has turned off code diffs, so Stride stores none for review.")}
        </p>
      <% changed_files_panel_visible?(@task) -> %>
        <SectionHead.section_head title={gettext("Changed files")} />
        <ReviewDiffPanel.review_diff_panel
          files={changed_file_paths(@task)}
          selected_file={@selected_changed_file}
          on_file_click="select_changed_file"
          target={@target}
        />
      <% changed_files_removed_note_visible?(@task) -> %>
        <SectionHead.section_head title={gettext("Changed files")} />
        <p
          data-changed-files-removed-note
          style="margin: 0; font-size: 12.5px; color: var(--ink-2);"
        >
          {gettext("Diffs are removed once the review is over.")}
        </p>
      <% true -> %>
    <% end %>
    """
  end
end
