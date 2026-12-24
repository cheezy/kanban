defmodule KanbanWeb.ImportLive.ScopeParts do
  @moduledoc """
  The parts of the Scope page (`KanbanWeb.ImportLive.Scope`) for choosing work
  by Jira board, saved filter or JQL, and the count of what is chosen
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6.1 and 6.3).

  The tabs are radio buttons of the page's form, so the chosen one is part of
  every change and submit and comes back with the form after a reconnect. All
  of them render inside that form, the closed ones `hidden`, since a reconnect
  brings back only what the page had in it.

  Names, queries and messages from Jira are only ever text here.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.Jql
  alias Kanban.Imports.Scope

  @card "background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; margin-bottom: 16px; max-width: 720px;"
  @heading "margin: 0 0 10px; font-size: 15px; font-weight: 600; color: var(--ink);"
  @note "margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
  @alert "margin: 0; font-size: 13px; color: var(--st-blocked); line-height: 1.55; overflow-wrap: anywhere;"

  attr :by, :string, required: true

  @doc "The tabs: by project, board, filter or JQL."
  def ways(assigns) do
    ~H"""
    <fieldset id="scope-ways" style="border: 0; margin: 0 0 16px; padding: 0; max-width: 720px;">
      <legend class="sr-only">{gettext("Choose work by")}</legend>
      <div style="display: flex; flex-wrap: wrap; gap: 4px; border-bottom: 1px solid var(--line);">
        <label
          :for={way <- Scope.ways()}
          :key={way}
          id={"scope-way-#{way}"}
          class="has-[:focus-visible]:outline has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-offset-[-2px]"
          style={way_style(way == @by)}
        >
          <input
            type="radio"
            name="scope[by]"
            value={way}
            checked={way == @by}
            class="sr-only"
          />
          {way_label(way)}
        </label>
      </div>
    </fieldset>
    """
  end

  defp way_style(chosen?) do
    "position: relative; padding: 8px 14px; font-size: 13px; cursor: pointer; margin-bottom: -1px; " <>
      if chosen?,
        do: "font-weight: 600; color: var(--ink); border-bottom: 2px solid var(--ink);",
        else: "font-weight: 500; color: var(--ink-2); border-bottom: 2px solid transparent;"
  end

  defp way_label("projects"), do: gettext("Projects")
  defp way_label("boards"), do: gettext("Boards")
  defp way_label("filters"), do: gettext("Filters")
  defp way_label("jql"), do: gettext("JQL")

  attr :field, :atom, required: true
  attr :chosen, :list, required: true, doc: "the keys chosen"
  attr :shown, :list, required: true, doc: "the keys to name as shown, chosen or not"

  @doc "The choice of a list that is not on the page, held for the form to send."
  def held(assigns) do
    ~H"""
    <input :for={key <- @shown} type="hidden" name={"scope[#{@field}_shown][]"} value={key} />
    <input :for={key <- @chosen} type="hidden" name={"scope[#{@field}][]"} value={key} />
    """
  end

  attr :way, :string, required: true
  attr :names, :list, required: true

  @doc "The choices that Jira did not list, and so are no longer ticked."
  def dropped(assigns) do
    assigns = assign(assigns, alert: @alert)

    ~H"""
    <p
      :if={@names != []}
      id={"scope-#{@way}-dropped"}
      role="alert"
      style={@alert <> " margin-bottom: 10px;"}
    >
      {gettext(
        "Jira did not list these, so they are no longer chosen: %{names}. Saving takes them out of this import.",
        names: joined(@names)
      )}
    </p>
    """
  end

  attr :way, :string, required: true, values: ~w(boards filters)
  attr :list, :map, required: true, doc: "items, skipped, error and loading"
  attr :dropped, :list, required: true, doc: "names no longer chosen, as Jira did not list them"
  attr :chosen, :list, required: true, doc: "the ids chosen"
  attr :open?, :boolean, required: true, doc: "whether this is the open tab"

  @doc "The boards or saved filters Jira listed, and those that cannot be used."
  def refs(assigns) do
    assigns = assign(assigns, card: @card, heading: @heading, note: @note, alert: @alert)

    ~H"""
    <section
      id={"scope-#{@way}"}
      aria-labelledby={"scope-#{@way}-title"}
      hidden={!@open?}
      style={@card}
    >
      <h2 id={"scope-#{@way}-title"} style={@heading}>{way_label(@way)}</h2>
      <p id={"scope-#{@way}-note"} style={@note <> " margin-bottom: 10px;"}>{refs_note(@way)}</p>

      <p :if={@list.loading} id={"scope-#{@way}-loading"} role="status" style={@note}>
        {refs_loading(@way)}
      </p>

      <div :if={@list.error} id={"scope-#{@way}-error"}>
        <p role="alert" style={@alert <> " margin-bottom: 10px;"}>{@list.error}</p>
        <.button type="button" id={"retry-#{@way}"} phx-click="retry_list">
          {gettext("Try again")}
        </.button>
      </div>

      <.dropped way={@way} names={@dropped} />

      <p :if={@list.items == []} id={"scope-no-#{@way}"} style={@note}>{refs_none(@way)}</p>

      <ul
        :if={@list.items not in [nil, []]}
        style="list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px;"
      >
        <li :for={item <- @list.items} :key={item.id} id={"scope-#{@way}-#{item.id}"}>
          <label style="display: flex; align-items: flex-start; gap: 10px; cursor: pointer;">
            <input type="hidden" name={"scope[#{@way}_shown][]"} value={item.id} />
            <input
              type="checkbox"
              class="checkbox checkbox-sm"
              name={"scope[#{@way}][]"}
              value={item.id}
              checked={item.id in @chosen}
              style="margin-top: 2px; flex-shrink: 0;"
            />
            <span style="flex: 1; min-width: 0; font-size: 13px; color: var(--ink); line-height: 1.45; overflow-wrap: anywhere;">
              {item.name}
            </span>
            <span
              class="scope-count"
              style="flex-shrink: 0; font-size: 12px; color: var(--ink-2); white-space: nowrap; font-variant-numeric: tabular-nums;"
            >
              {ngettext("%{count} open issue", "%{count} open issues", item.open_count)}
            </span>
          </label>
        </li>
      </ul>

      <div :if={@list.skipped != []} id={"scope-#{@way}-skipped"} style="margin-top: 12px;">
        <h3 style="margin: 0 0 6px; font-size: 13px; font-weight: 600; color: var(--ink);">
          {refs_skipped(@way)}
        </h3>
        <ul style="list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 6px;">
          <li
            :for={item <- @list.skipped}
            :key={item.id}
            id={"scope-#{@way}-skipped-#{item.id}"}
            style={@note <> " overflow-wrap: anywhere;"}
          >
            <span style="color: var(--ink);">{item.name}</span> {skip_reason(item.reason)}
          </li>
        </ul>
      </div>
    </section>
    """
  end

  defp refs_note("boards"),
    do:
      gettext(
        "A board brings every issue its saved filter matches, which can be more than the board shows. The board's columns are not copied."
      )

  defp refs_note("filters"),
    do:
      gettext(
        "The saved filters this Jira account can see: its own, its favourites and those shared with it."
      )

  defp refs_loading("boards"), do: gettext("Loading boards from Jira…")
  defp refs_loading("filters"), do: gettext("Loading filters from Jira…")

  defp refs_none("boards"), do: gettext("This Jira account has no boards that can be used.")
  defp refs_none("filters"), do: gettext("This Jira account has no filters that can be used.")

  defp refs_skipped("boards"), do: gettext("Boards that cannot be used")
  defp refs_skipped("filters"), do: gettext("Filters that cannot be used")

  defp skip_reason(:board_unreadable), do: gettext("This Jira account cannot open the board.")
  defp skip_reason(:no_filter), do: gettext("The board has no saved filter.")

  defp skip_reason(:filter_unreadable),
    do: gettext("This Jira account cannot see the saved filter.")

  defp skip_reason(:no_jql), do: gettext("The saved filter has no query.")
  defp skip_reason(:invalid_jql), do: gettext("Jira cannot run the saved filter's query.")

  attr :jql, :string, required: true
  attr :refusal, :any, required: true, doc: "nil, or why the query cannot be used"
  attr :warnings, :list, required: true, doc: "what Jira warned about a query it runs"
  attr :open?, :boolean, required: true, doc: "whether this is the open tab"

  @doc "The JQL box, with why the query in it was refused, or what Jira warned about it."
  def jql(assigns) do
    assigns =
      assign(assigns, card: @card, heading: @heading, note: @note, alert: @alert)

    ~H"""
    <section id="scope-jql" aria-labelledby="scope-jql-title" hidden={!@open?} style={@card}>
      <h2 id="scope-jql-title" style={@heading}>{gettext("JQL")}</h2>
      <.input
        type="textarea"
        id="scope-jql-query"
        name="scope[jql]"
        value={@jql}
        label={gettext("Jira query")}
        rows="4"
        phx-debounce="blur"
        spellcheck="false"
        autocapitalize="off"
        aria-invalid={@refusal && "true"}
        aria-describedby={if @refusal, do: "scope-jql-error scope-jql-note", else: "scope-jql-note"}
        style="font-family: var(--font-mono); font-size: 13px;"
      />
      <div :if={@refusal} id="scope-jql-error" role="alert" style="margin: 0 0 10px;">
        <p style={@alert <> " font-weight: 600;"}>{refusal_title(@refusal)}</p>
        <p :for={message <- refusal_messages(@refusal)} class="scope-jql-message" style={@alert}>
          {message}
        </p>
      </div>
      <div :if={@warnings != []} id="scope-jql-warnings" role="status" style="margin: 0 0 10px;">
        <p style={@note <> " font-weight: 600; color: var(--ink);"}>
          {gettext("Jira runs this query, with a warning:")}
        </p>
        <p
          :for={message <- @warnings}
          class="scope-jql-message"
          style={@note <> " color: var(--ink); overflow-wrap: anywhere;"}
        >
          {message}
        </p>
      </div>
      <p id="scope-jql-note" style={@note}>
        {gettext(
          "The query is checked by Jira when you leave the box. The choice of done work below is added to it, and an ORDER BY is not used."
        )}
      </p>
    </section>
    """
  end

  defp refusal_title(:blank), do: gettext("Type a query first.")

  defp refusal_title(:only_order),
    do: gettext("An ORDER BY alone chooses no issues. Type a condition before it.")

  defp refusal_title(:too_long),
    do:
      ngettext(
        "The query is too long. Keep it to %{count} character.",
        "The query is too long. Keep it to %{count} characters.",
        Jql.max_length()
      )

  defp refusal_title(:unreadable),
    do: gettext("The query holds characters that cannot be used. Type it again.")

  defp refusal_title({:refused, []}),
    do: gettext("Jira cannot run this query. Check it in Jira.")

  defp refusal_title({:refused, _messages}), do: gettext("Jira cannot run this query:")

  defp refusal_messages({:refused, messages}), do: messages
  defp refusal_messages(_reason), do: []

  attr :total, :any,
    required: true,
    doc: "nil, :loading, {:ok, %{count, limit, warnings}} or {:error, message}"

  @doc "About how many issues the choice fetches, and the warning when that is too many."
  def total(assigns) do
    assigns = assign(assigns, note: @note, alert: @alert)

    ~H"""
    <div id="scope-fetch-total" style="margin-top: 6px;">
      <p :if={@total == :loading} id="scope-total-loading" role="status" style={@note}>
        {gettext("Counting the chosen issues…")}
      </p>
      <p
        :if={match?({:ok, _total}, @total)}
        id="scope-total-count"
        role="status"
        style={@note <> " font-variant-numeric: tabular-nums;"}
      >
        {ngettext(
          "Fetches about %{count} issue, the chosen done work included.",
          "Fetches about %{count} issues, the chosen done work included.",
          elem(@total, 1).count
        )}
      </p>
      <p :if={over_limit?(@total)} id="scope-limit" role="alert" style={@alert}>
        {limit_message(elem(@total, 1).limit)}
      </p>
      <div :if={match?({:error, _message}, @total)} id="scope-total-error">
        <p role="alert" style={@alert}>{elem(@total, 1)}</p>
      </div>
      <%!-- Also for too many: it may have become less in Jira since. --%>
      <div
        :if={over_limit?(@total) or match?({:error, _message}, @total)}
        style="margin-top: 8px;"
      >
        <.button type="button" id="retry-total" phx-click="retry_total">
          {gettext("Count again")}
        </.button>
      </div>
    </div>
    """
  end

  @doc "Whether a counted total is more than one run may fetch."
  @spec over_limit?(term()) :: boolean()
  def over_limit?({:ok, %{count: count, limit: limit}}), do: count > limit
  def over_limit?(_not_counted), do: false

  @doc "What Jira warned about the counted query."
  @spec warnings(term()) :: [String.t()]
  def warnings({:ok, %{warnings: warnings}}), do: warnings
  def warnings(_not_counted), do: []

  @doc "The message for a choice of more issues than `limit`."
  @spec limit_message(pos_integer()) :: String.t()
  def limit_message(limit) do
    ngettext(
      "One import can fetch at most %{count} issue. Choose less, by project, epic or date, and import the rest separately.",
      "One import can fetch at most %{count} issues. Choose less, by project, epic or date, and import the rest separately.",
      limit
    )
  end

  attr :saved, :map, required: true, doc: "Kanban.Imports.Scope.chosen/1 of the run's scope"

  @doc "The saved choice of a run past its draft."
  def saved(assigns) do
    assigns = assign(assigns, card: @card, heading: @heading)

    ~H"""
    <section id="scope-saved" aria-labelledby="scope-saved-title" style={@card}>
      <h2 id="scope-saved-title" style={@heading}>{way_label(@saved.by)}</h2>
      <p
        id={"scope-saved-#{@saved.by}"}
        style={
          "margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55; overflow-wrap: anywhere;" <>
            if(@saved.by == "jql", do: " font-family: var(--font-mono);", else: "")
        }
      >
        {saved_choice(@saved)}
      </p>
    </section>
    """
  end

  defp saved_choice(%{by: "projects", projects: []}), do: gettext("No projects were chosen.")
  defp saved_choice(%{by: "projects"} = saved), do: joined(saved.projects ++ saved.epics)
  defp saved_choice(%{by: "boards", boards: boards}), do: boards |> names() |> joined()
  defp saved_choice(%{by: "filters", filters: filters}), do: filters |> names() |> joined()
  defp saved_choice(%{by: "jql", jql: jql}), do: jql

  defp names(refs), do: Enum.map(refs, & &1["name"])
  defp joined(names), do: Enum.join(names, gettext(", "))
end
