defmodule KanbanWeb.TaskLive.ImportedFromComponent do
  @moduledoc """
  The "Imported from PAY-88" line under an imported task's title, and a
  collapsed panel with the issue's data that has no Stride field
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 12). A task with no import
  link renders an empty wrapper.

  The link is loaded through `Kanban.Imports.task_link_for/2`, which has
  already removed Jira email addresses and account ids. Everything else is
  untrusted Jira text: it is rendered escaped, keys stay strings, and the only
  link is the issue's own page (`Kanban.Imports.TaskLink.Display.browse_url/1`).
  Nesting is cut at four levels, each map or list at 50 entries, and each
  string value and Jira field name at 2,000 characters.

  Shown on the board's task view only. The task JSON API, the mobile apps and
  MCP deliberately do not return the unmapped data in Phase 1 (section 12),
  and the goal page does not mount the task view.
  """
  use KanbanWeb, :live_component

  alias Kanban.Imports
  alias Kanban.Imports.TaskLink.Display
  alias KanbanWeb.Duration

  @max_depth 4
  @max_items 50
  @max_chars 2_000

  @date ~r/\A\d{4}-\d{2}-\d{2}\z/
  @datetime ~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/

  @doc "The component's DOM id for the task `task_id`."
  @spec dom_id(integer()) :: String.t()
  def dom_id(task_id), do: "imported-from-#{task_id}"

  @impl true
  def update(%{task: task} = assigns, socket) do
    socket =
      socket
      |> assign(:id, assigns.id)
      |> assign(:current_scope, Map.get(assigns, :current_scope))

    {:ok, load_link(socket, task)}
  end

  # A re-render for the same task keeps the link it loaded; the link does not
  # change while the task is open.
  defp load_link(%{assigns: %{task_id: id, link: _link}} = socket, %{id: id}), do: socket

  defp load_link(socket, task) do
    link = Imports.task_link_for(socket.assigns.current_scope, task)

    assign(socket,
      task_id: task && task.id,
      link: link,
      browse_url: link && Display.browse_url(link)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-imported-from>
      <%= if @link do %>
        <p
          data-imported-from-line
          style="display: flex; flex-wrap: wrap; align-items: baseline; gap: 6px; margin: 6px 0 0; font-size: 12px; color: var(--ink-3);"
        >
          <.icon name="hero-arrow-down-tray" class="w-3 h-3 self-center" />
          <span>{gettext("Imported from")}</span>
          <a
            :if={@browse_url}
            href={@browse_url}
            target="_blank"
            rel="noopener noreferrer"
            data-imported-from-key
            style="font-family: var(--font-mono); text-decoration: underline;"
          >
            {@link.key}
          </a>
          <span
            :if={!@browse_url}
            data-imported-from-key
            style="font-family: var(--font-mono); color: var(--ink-2);"
          >
            {@link.key || gettext("Jira")}
          </span>
          <span aria-hidden="true">·</span>
          <.local_time value={@link.inserted_at} style={:short_date} />
        </p>

        <details
          :if={map_size(@link.unmapped) > 0}
          data-imported-from-panel
          style="margin: 10px 0 0; border: 1px solid var(--line); border-radius: 8px; background: var(--surface-sunken);"
        >
          <summary style="cursor: pointer; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--ink);">
            {gettext("Jira data not mapped to Stride")}
            <span style="margin-left: 6px; font-family: var(--font-mono); font-weight: 400; color: var(--ink-3);">
              {map_size(@link.unmapped)}
            </span>
          </summary>
          <div style="display: flex; flex-direction: column; gap: 8px; padding: 0 12px 10px;">
            <p style="margin: 0; font-size: 11.5px; font-style: italic; color: var(--ink-3);">
              {gettext("Email addresses and Jira account ids are hidden (%{marker}).",
                marker: Display.redacted()
              )}
            </p>
            <.entries map={@link.unmapped} depth={1} />
          </div>
        </details>
      <% end %>
    </div>
    """
  end

  attr :map, :map, required: true
  attr :depth, :integer, required: true

  defp entries(assigns) do
    {shown, hidden} = assigns.map |> Enum.sort_by(&elem(&1, 0)) |> Enum.split(@max_items)
    assigns = assign(assigns, shown: shown, hidden: length(hidden))

    ~H"""
    <dl
      data-imported-from-entries
      style="display: grid; grid-template-columns: minmax(0, max-content) minmax(0, 1fr); gap: 4px 12px; margin: 0; font-size: 12px;"
    >
      <%= for {key, value} <- @shown do %>
        <dt style="color: var(--ink-3); overflow-wrap: anywhere;">{label(key)}</dt>
        <dd style="margin: 0; min-width: 0; color: var(--ink-2); overflow-wrap: anywhere;">
          <.value value={value} key={key} depth={@depth} />
        </dd>
      <% end %>
    </dl>
    <.more count={@hidden} />
    """
  end

  attr :value, :any, required: true
  attr :key, :string, default: nil
  attr :depth, :integer, required: true

  defp value(assigns) do
    assigns = assign(assigns, :kind, kind(assigns.value, assigns.key, assigns.depth))

    ~H"""
    <%= case @kind do %>
      <% :too_deep -> %>
        <span style="font-style: italic; color: var(--ink-3);">
          {gettext("Nested data not shown")}
        </span>
      <% :map -> %>
        <.entries map={@value} depth={@depth + 1} />
      <% {:list, items, hidden} -> %>
        <ul style="margin: 0; padding-left: 16px; list-style: disc;">
          <li :for={item <- items}><.value value={item} depth={@depth + 1} /></li>
        </ul>
        <.more count={hidden} />
      <% {:date, date} -> %>
        <.local_time value={date} style={:date} />
      <% {:datetime, datetime} -> %>
        <.local_time value={datetime} style={:datetime} />
      <% {:text, text} -> %>
        <span style="white-space: pre-wrap;">{text}</span>
    <% end %>
    """
  end

  attr :count, :integer, required: true

  defp more(assigns) do
    ~H"""
    <span :if={@count > 0} style="font-size: 11.5px; font-style: italic; color: var(--ink-3);">
      {ngettext("and %{count} more", "and %{count} more", @count)}
    </span>
    """
  end

  defp kind(value, _key, depth) when (is_map(value) or is_list(value)) and depth >= @max_depth,
    do: :too_deep

  defp kind(map, _key, _depth) when map_size(map) == 0, do: {:text, "—"}
  defp kind(map, _key, _depth) when is_map(map), do: :map
  defp kind([], _key, _depth), do: {:text, "—"}

  defp kind(list, _key, _depth) when is_list(list) do
    {shown, hidden} = Enum.split(list, @max_items)
    {:list, shown, length(hidden)}
  end

  defp kind(seconds, "time_estimate_seconds", _depth) when is_integer(seconds) and seconds >= 0,
    do: {:text, seconds |> div(60) |> Duration.format_minutes()}

  defp kind(text, _key, _depth) when is_binary(text), do: text_kind(text)
  defp kind(true, _key, _depth), do: {:text, gettext("Yes")}
  defp kind(false, _key, _depth), do: {:text, gettext("No")}
  defp kind(nil, _key, _depth), do: {:text, "—"}
  defp kind(number, _key, _depth) when is_integer(number), do: {:text, Integer.to_string(number)}

  defp kind(number, _key, _depth) when is_float(number),
    do: {:text, :erlang.float_to_binary(number, [:compact, decimals: 2])}

  defp kind(_other, _key, _depth), do: {:text, "—"}

  defp text_kind(text) do
    cond do
      Regex.match?(@date, text) -> parsed(Date.from_iso8601(text), :date, text)
      Regex.match?(@datetime, text) -> parsed(DateTime.from_iso8601(text), :datetime, text)
      true -> {:text, truncate(text)}
    end
  end

  defp parsed({:ok, date}, :date, _text), do: {:date, date}
  defp parsed({:ok, datetime, _offset}, :datetime, _text), do: {:datetime, datetime}
  defp parsed(_error, _kind, text), do: {:text, truncate(text)}

  defp truncate(text) do
    if String.length(text) > @max_chars,
      do: String.slice(text, 0, @max_chars) <> "…",
      else: text
  end

  # The keys the import writes today get a translated label; any other key is
  # Jira's own field name and is shown as it is.
  defp label("story_points"), do: gettext("Story points")
  defp label("time_estimate_seconds"), do: gettext("Original estimate")
  defp label("due_date"), do: gettext("Due date")
  defp label("closed_sprint"), do: gettext("Closed sprint")
  defp label("resolution"), do: gettext("Resolution")
  defp label("environment"), do: gettext("Environment")
  defp label("refused_labels"), do: gettext("Labels not imported")
  defp label("refused"), do: gettext("Values not imported")
  defp label("parent_key"), do: gettext("Jira parent")
  defp label(key), do: truncate(key)
end
