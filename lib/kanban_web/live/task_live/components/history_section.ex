defmodule KanbanWeb.TaskLive.Components.HistorySection do
  @moduledoc """
  Renders the task history / audit trail. Always rendered (handles its own
  empty state).
  """
  use KanbanWeb, :html

  alias KanbanWeb.TaskActivityLog

  attr :histories, :list, required: true

  def history_section(assigns) do
    ~H"""
    <div>
      <h4 class="text-sm font-semibold text-base-content opacity-80 mb-2">
        {gettext("History")}
      </h4>
      <%= if Enum.empty?(@histories) do %>
        <p class="text-base-content opacity-60 text-sm">{gettext("No history available")}</p>
      <% else %>
        <div class="space-y-3 max-h-48 overflow-y-auto">
          <%= for history <- @histories do %>
            <div class="flex items-start gap-2 text-sm">
              <div class="mt-0.5">
                <%= case history.type do %>
                  <% :creation -> %>
                    <.icon name="hero-plus-circle" class="w-4 h-4 text-[var(--st-done)]" />
                  <% :move -> %>
                    <.icon name="hero-arrow-right-circle" class="w-4 h-4 text-[var(--st-ready)]" />
                  <% :priority_change -> %>
                    <.icon
                      name="hero-exclamation-circle"
                      class="w-4 h-4 text-[var(--stride-orange-ink)]"
                    />
                  <% :assignment -> %>
                    <.icon name="hero-user-circle" class="w-4 h-4 text-[var(--stride-violet)]" />
                  <% :completion -> %>
                    <.icon name="hero-check-circle" class="w-4 h-4 text-[var(--st-done)]" />
                  <% :review -> %>
                    <.icon name="hero-eye" class="w-4 h-4 text-[var(--stride-violet)]" />
                <% end %>
              </div>
              <div class="flex-1">
                <p class="text-base-content">
                  <%= case history.type do %>
                    <% :creation -> %>
                      <span class="font-semibold">{gettext("Created")}</span>
                    <% :move -> %>
                      <span class="font-semibold">{gettext("Moved")}</span>
                      {gettext("from")}
                      <span class="font-semibold">{history.from_column}</span> {gettext("to")}
                      <span class="font-semibold">{history.to_column}</span>
                    <% :priority_change -> %>
                      <span class="font-semibold">{gettext("Priority changed")}</span>
                      {gettext("from")}
                      <span class="font-semibold">{history.from_priority}</span> {gettext("to")}
                      <span class="font-semibold">{history.to_priority}</span>
                    <% :assignment -> %>
                      <%= cond do %>
                        <% history.from_user_id == nil && history.to_user_id != nil -> %>
                          <span class="font-semibold">{gettext("Assigned to")}</span>
                          <span class="font-semibold text-[var(--stride-violet)]">
                            {history_user_name(history.to_user)}
                          </span>
                        <% history.from_user_id != nil && history.to_user_id == nil -> %>
                          <span class="font-semibold">{gettext("Unassigned from")}</span>
                          <span class="font-semibold text-[var(--stride-violet)]">
                            {history_user_name(history.from_user)}
                          </span>
                        <% true -> %>
                          <span class="font-semibold">{gettext("Reassigned")}</span>
                          {gettext("from")}
                          <span class="font-semibold text-[var(--stride-violet)]">
                            {history_user_name(history.from_user)}
                          </span>
                          {gettext("to")}
                          <span class="font-semibold text-[var(--stride-violet)]">
                            {history_user_name(history.to_user)}
                          </span>
                      <% end %>
                    <% type when type in [:completion, :review] -> %>
                      <TaskActivityLog.outcome entry={history} />
                  <% end %>
                </p>
                <p class="text-xs text-base-content opacity-60">
                  <.local_time value={history.inserted_at} />
                </p>
              </div>
            </div>
          <% end %>
        </div>
      <% end %>
    </div>
    """
  end

  # An assignment history row's user is nil once that user is deleted (the
  # foreign keys nilify), so the name falls back as in TaskActivityLog.
  defp history_user_name(%{name: name}) when is_binary(name), do: name
  defp history_user_name(_user), do: gettext("Unknown")
end
