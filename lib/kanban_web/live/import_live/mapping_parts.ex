defmodule KanbanWeb.ImportLive.MappingParts do
  @moduledoc """
  The parts of the Mapping page (`KanbanWeb.ImportLive.Mapping`): the tabs, the
  table of a status, type or priority tab, and the labels with their editor. The
  People tab is in `KanbanWeb.ImportLive.MappingPeopleParts`. Every Jira name is
  untrusted text and is rendered escaped. The parts use tokens that resolve only
  inside `.stride-screen`.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Mapping
  alias Kanban.Labels.Label
  alias KanbanWeb.ImportLive.MappingForm
  alias KanbanWeb.ImportLive.MappingMessages
  alias KanbanWeb.LabelChip

  @tabs [:status, :types, :priority, :labels, :people]

  attr :run_id, :integer, required: true
  attr :tab, :atom, required: true
  attr :drafts, :map, required: true

  def tabs(assigns) do
    assigns = assign(assigns, :tabs, @tabs)

    ~H"""
    <nav
      id="mapping-tabs"
      aria-label={gettext("What to map")}
      style="display: flex; flex-wrap: wrap; gap: 4px; margin-bottom: 14px; max-width: 720px; border-bottom: 1px solid var(--line);"
    >
      <.link
        :for={tab <- @tabs}
        id={"mapping-tab-#{tab}"}
        patch={~p"/imports/#{@run_id}/mapping?#{[tab: tab]}"}
        aria-current={tab == @tab && "page"}
        style={[
          "padding: 8px 12px; font-size: 13px; font-weight: 500; margin-bottom: -1px;",
          if(tab == @tab,
            do: "color: var(--ink); border-bottom: 2px solid var(--color-primary);",
            else: "color: var(--ink-2); border-bottom: 2px solid transparent;"
          )
        ]}
      >
        {tab_label(tab)}
        <span :if={Map.get(@drafts, tab, %{}) != %{}} class="mapping-unsaved">
          {gettext("(not saved)")}
        </span>
      </.link>
    </nav>
    """
  end

  defp tab_label(:status), do: gettext("Status")
  defp tab_label(:types), do: gettext("Types")
  defp tab_label(:priority), do: gettext("Priority")
  defp tab_label(:labels), do: gettext("Labels")
  defp tab_label(:people), do: gettext("People")

  attr :errors, :list, required: true

  def errors(assigns) do
    ~H"""
    <ul
      :if={@errors != []}
      id="mapping-errors"
      role="alert"
      style="list-style: none; margin: 12px 0 0; padding: 0; display: flex; flex-direction: column; gap: 4px; font-size: 13px; line-height: 1.55; color: var(--st-blocked); overflow-wrap: anywhere;"
    >
      <li :for={error <- @errors}>{error}</li>
    </ul>
    """
  end

  attr :tab, :atom, required: true, doc: "`:status`, `:types` or `:priority`"
  attr :overview, :map, required: true
  attr :version, :integer, required: true
  attr :drafts, :map, required: true
  attr :errors, :list, required: true
  attr :loading, :boolean, required: true

  def table_form(assigns) do
    assigns = assign(assigns, :rows, MappingForm.rows(assigns.tab, assigns.overview))

    ~H"""
    <section
      id={"mapping-#{@tab}"}
      aria-labelledby={"mapping-tab-#{@tab}"}
      style="background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; max-width: 720px;"
    >
      <.intro tab={@tab} />
      <p
        :if={@rows == []}
        id="mapping-empty"
        style="margin: 10px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
      >
        {empty(@tab)}
      </p>

      <.form
        :if={@rows != []}
        for={%{}}
        as={:mapping}
        id="mapping-form"
        phx-change="change"
        phx-submit="save"
      >
        <input type="hidden" name="mapping[version]" value={@version} />
        <fieldset disabled={@loading} style="border: 0; margin: 0; padding: 0; min-width: 0;">
          <ul style="list-style: none; margin: 10px 0 0; padding: 0; display: flex; flex-direction: column;">
            <li
              :for={row <- @rows}
              :key={row.id}
              id={"mapping-row-#{row.id}"}
              data-value={row.value}
              style="display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 14px; padding: 10px 0; border-top: 1px solid var(--line);"
            >
              <div style="min-width: 0; flex: 1 1 260px;">
                <p
                  id={"mapping-name-#{row.id}"}
                  style="margin: 0; font-size: 14px; font-weight: 600; color: var(--ink); overflow-wrap: anywhere;"
                >
                  {row_name(row, @rows)}
                </p>
                <p style="margin: 2px 0 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.5;">
                  {row_details(@tab, row)}
                </p>
              </div>
              <div style="flex: 0 1 200px; min-width: 150px;">
                <p
                  :if={fixed?(@tab, row)}
                  style="margin: 0; font-size: 13px; font-weight: 500; color: var(--ink);"
                >
                  {value_label(@tab, row.value)}
                </p>
                <.input
                  :if={!fixed?(@tab, row)}
                  type="select"
                  id={"mapping-value-#{row.id}"}
                  name={"mapping[rows][#{row.id}]"}
                  value={Map.get(@drafts, row.id, row.value)}
                  options={
                    for value <- MappingForm.values(@tab, row), do: {value_label(@tab, value), value}
                  }
                  aria-labelledby={"mapping-name-#{row.id}"}
                />
              </div>
            </li>
          </ul>

          <.stories :if={@tab == :types} stories={@overview.stories} drafts={@drafts} />
          <.errors errors={@errors} />
          <div style="margin-top: 14px;">
            <.button id="mapping-save" variant="primary" phx-disable-with={gettext("Saving…")}>
              {gettext("Save")}
            </.button>
          </div>
        </fieldset>
      </.form>
    </section>
    """
  end

  attr :tab, :atom, required: true

  defp intro(assigns) do
    ~H"""
    <p style="margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55;">
      {intro_text(@tab)}
    </p>
    <p
      :if={@tab == :status}
      id="mapping-no-ready"
      style="margin: 6px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
    >
      {gettext("Ready is not offered: an agent could claim the work before anyone has looked at it.")}
    </p>
    """
  end

  defp intro_text(:status), do: gettext("Choose the column the issues in each Jira status go to.")
  defp intro_text(:types), do: gettext("Choose what each Jira issue type becomes.")
  defp intro_text(:priority), do: gettext("Choose the priority each Jira priority becomes.")

  defp empty(:status), do: gettext("The issues imported directly have no status.")
  defp empty(:types), do: gettext("The issues imported directly have no type.")
  defp empty(:priority), do: gettext("The issues imported directly have no priority.")

  attr :stories, :map, required: true
  attr :drafts, :map, required: true

  defp stories(assigns) do
    ~H"""
    <div style="padding: 12px 0 0; border-top: 1px solid var(--line);">
      <.input
        type="checkbox"
        id="mapping-stories"
        name="mapping[stories]"
        value={Map.get(@drafts, "stories", to_string(@stories.on?))}
        label={gettext("Stories with sub-tasks become goals")}
        aria-describedby="mapping-stories-note"
      />
      <p
        id="mapping-stories-note"
        style="margin: 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.55;"
      >
        {gettext(
          "Any issue with sub-tasks and no epic above it becomes a goal, and its sub-tasks become the goal's tasks. Otherwise it stays a task beside them."
        )} {ngettext(
          "This import has %{count} such issue.",
          "This import has %{count} such issues.",
          @stories.count
        )}
      </p>
    </div>
    """
  end

  # A type that can become only one thing shows it, with nothing to choose.
  defp fixed?(:types, %{allowed: [_only]}), do: true
  defp fixed?(_tab, _row), do: false

  # Each project a Jira team manages has its own statuses, so two statuses of
  # one name are common. Their projects tell them apart.
  defp row_name(%{projects: [_ | _] = projects} = row, rows) do
    if Enum.count(rows, &(&1.name == row.name)) > 1,
      do: "#{row.name} (#{Enum.join(projects, ", ")})",
      else: row.name
  end

  defp row_name(row, _rows), do: row.name

  defp row_details(:status, row), do: details(row, MappingMessages.category(row.category))
  defp row_details(:types, row), do: details(row, MappingMessages.type_note(row.rule))
  defp row_details(:priority, row), do: issue_count(row.count)

  defp details(row, nil), do: issue_count(row.count)
  defp details(row, note), do: "#{issue_count(row.count)} · #{note}"

  # "%{count} issue" alone is translated as a problem, for code reviews.
  defp issue_count(count), do: pngettext("Jira", "%{count} issue", "%{count} issues", count)

  defp value_label(:status, value), do: MappingMessages.column(value)
  defp value_label(:types, value), do: MappingMessages.type(value)
  defp value_label(:priority, value), do: MappingMessages.priority(value)

  # -- labels ------------------------------------------------------------------

  attr :labels, :list, required: true, doc: "the rows that match the search"
  attr :found, :integer, required: true, doc: "how many match, shown or not"
  attr :total, :integer, required: true
  attr :query, :string, required: true
  attr :editing, :string, required: true, doc: "the id of the row being edited, or nil"
  attr :label_form, :map, required: true
  attr :merge_into, :map, required: true, doc: "the row the edited label could merge into, or nil"
  attr :errors, :list, required: true
  attr :loading, :boolean, required: true

  def labels(assigns) do
    ~H"""
    <section
      id="mapping-labels"
      aria-labelledby="mapping-tab-labels"
      style="background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; max-width: 720px;"
    >
      <p style="margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55;">
        {gettext(
          "Rename a label, choose its color, or give it another label's name to merge the two."
        )}
      </p>
      <p
        :if={@total == 0}
        id="mapping-empty"
        style="margin: 10px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
      >
        {gettext("The issues imported directly bring no labels.")}
      </p>

      <div :if={@total > 0}>
        <.form
          for={%{}}
          as={:search}
          id="mapping-label-search"
          phx-change="search"
          phx-submit="search"
          style="margin-top: 12px;"
        >
          <.input
            type="search"
            id="mapping-label-query"
            name="search[query]"
            value={@query}
            label={gettext("Find a label")}
            phx-debounce="200"
            autocomplete="off"
          />
        </.form>
        <p
          id="mapping-label-count"
          role="status"
          style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink-2);"
        >
          {label_count(length(@labels), @found)}
        </p>
        <.errors :if={is_nil(@editing)} errors={@errors} />

        <ul style="list-style: none; margin: 10px 0 0; padding: 0; display: flex; flex-direction: column;">
          <li
            :for={label <- @labels}
            :key={label.id}
            id={"mapping-label-#{label.id}"}
            data-into={label.into}
            style="padding: 10px 0; border-top: 1px solid var(--line);"
          >
            <.label_row label={label} loading={@loading} editing={@editing == label.id} />
            <.label_editor
              :if={@editing == label.id}
              form={@label_form}
              merge_into={@merge_into}
              errors={@errors}
              loading={@loading}
            />
          </li>
        </ul>
      </div>
    </section>
    """
  end

  defp label_count(shown, found) when shown < found do
    gettext("Showing the first %{shown} of %{found} labels. Search to find the others.",
      shown: shown,
      found: found
    )
  end

  defp label_count(_shown, found), do: ngettext("%{count} label", "%{count} labels", found)

  attr :label, :map, required: true
  attr :loading, :boolean, required: true
  attr :editing, :boolean, required: true

  # A name that looks like it holds a credential is hidden, as it is on the
  # preview's sample cards.
  defp label_row(assigns) do
    assigns =
      assign(assigns,
        name: label_name(assigns.label),
        jira_name: shown(assigns.label.jira_name, assigns.label.secret_jira?)
      )

    ~H"""
    <div style="display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 14px;">
      <div style="min-width: 0; flex: 1 1 260px;">
        <LabelChip.label_chip
          name={if @label.secret?, do: gettext("Label hidden"), else: @label.name}
          color={@label.color}
        />
        <p style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.5; overflow-wrap: anywhere;">
          {issue_count(@label.count)}
          <span :if={@label.into} class="mapping-label-into">
            · {gettext("%{name} in Jira, merged into this label", name: @jira_name)}
          </span>
          <span :if={is_nil(@label.into) and @label.name != @label.jira_name}>
            · {gettext("%{name} in Jira", name: @jira_name)}
          </span>
          <span :if={@label.merged != []} class="mapping-label-merged">
            · {gettext("Also holds %{names}", names: merged_names(@label.merged))}
          </span>
        </p>
        <p
          :if={@label.secret?}
          class="mapping-label-secret"
          style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink); line-height: 1.5;"
        >
          {gettext(
            "The name looks like it holds a credential. Import writes it as it stands unless you give the label another name."
          )}
        </p>
      </div>
      <.button
        :if={is_nil(@label.into) and not @editing}
        type="button"
        id={"mapping-label-edit-#{@label.id}"}
        phx-click="edit_label"
        phx-value-id={@label.id}
        disabled={@loading}
        aria-label={gettext("Edit the label %{name}", name: @name)}
      >
        {gettext("Edit")}
      </.button>
      <.button
        :if={@label.into}
        type="button"
        id={"mapping-label-separate-#{@label.id}"}
        phx-click="separate_label"
        phx-value-id={@label.id}
        disabled={@loading}
        aria-label={gettext("Separate the label %{name}", name: @jira_name)}
      >
        {gettext("Separate")}
      </.button>
    </div>
    """
  end

  defp label_name(label), do: shown(label.name, label.secret?)

  defp merged_names(names), do: Enum.map_join(names, ", ", &shown(&1, is_nil(&1)))

  defp shown(_name, true), do: MappingMessages.hidden_name()
  defp shown(name, false), do: name

  attr :form, :map, required: true
  attr :merge_into, :map, required: true
  attr :errors, :list, required: true
  attr :loading, :boolean, required: true

  defp label_editor(assigns) do
    assigns =
      assign(assigns,
        colors: Enum.map(Label.colors(), &{LabelChip.color_label(&1), Atom.to_string(&1)}),
        max: Mapping.label_max_length()
      )

    ~H"""
    <.form
      for={@form}
      id="mapping-label-form"
      phx-change="change_label"
      phx-submit="save_label"
      style="margin-top: 10px;"
    >
      <fieldset disabled={@loading} style="border: 0; margin: 0; padding: 0; min-width: 0;">
        <div style="display: flex; flex-wrap: wrap; gap: 6px 14px;">
          <div style="flex: 1 1 260px; min-width: 0;">
            <.input
              field={@form[:name]}
              type="text"
              label={gettext("Name")}
              autocomplete="off"
              aria-describedby="mapping-label-hint"
              phx-mounted={JS.focus()}
            />
          </div>
          <div style="flex: 0 1 180px; min-width: 140px;">
            <.input field={@form[:color]} type="select" label={gettext("Color")} options={@colors} />
          </div>
        </div>
        <p
          id="mapping-label-hint"
          style="margin: 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.55;"
        >
          {gettext(
            "Up to %{count} characters. Type another label's name to merge this one into it.",
            count: @max
          )}
        </p>
        <.errors errors={@errors} />
        <div style="display: flex; flex-wrap: wrap; gap: 10px; margin-top: 12px;">
          <.button
            :if={@merge_into}
            type="button"
            id="mapping-label-merge"
            variant="primary"
            phx-click="merge_label"
            phx-disable-with={gettext("Saving…")}
          >
            {gettext("Merge into %{name}", name: label_name(@merge_into))}
          </.button>
          <.button
            id="mapping-label-save"
            variant={if @merge_into, do: nil, else: "primary"}
            phx-disable-with={gettext("Saving…")}
          >
            {gettext("Save")}
          </.button>
          <.button type="button" id="mapping-label-cancel" phx-click="cancel_label">
            {gettext("Cancel")}
          </.button>
        </div>
      </fieldset>
    </.form>
    """
  end
end
