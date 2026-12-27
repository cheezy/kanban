defmodule KanbanWeb.ImportLive.MappingPeopleParts do
  @moduledoc """
  The People tab of the Mapping page (`KanbanWeb.ImportLive.Mapping`): the
  people of the import who match nobody here, each with **Invite** or the reason
  there is none. Names and addresses are untrusted Jira text and are rendered
  escaped. The parts use tokens that resolve only inside `.stride-screen`.
  """
  use KanbanWeb, :html

  alias KanbanWeb.ImportLive.MappingMessages

  # The most people shown at once. The search finds the others.
  @limit 50

  attr :people, :map, required: true, doc: "what `load_people/3` returned, or nil"
  attr :query, :string, required: true
  attr :failed, :boolean, required: true

  def people(assigns) do
    assigns = assign_rows(assigns)

    ~H"""
    <section
      id="mapping-people"
      aria-labelledby="mapping-tab-people"
      style="background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; max-width: 720px;"
    >
      <p style="margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55;">
        {gettext(
          "Invite the people your Jira issues name who are not in your Organization yet. Whoever accepts before you choose Import is matched to their issues."
        )}
      </p>
      <p
        :if={@failed}
        id="mapping-people-failed"
        role="alert"
        style="margin: 10px 0 0; font-size: 13px; color: var(--st-blocked); line-height: 1.55;"
      >
        {gettext("The people could not be loaded. Reload the page to try again.")}
      </p>
      <p
        :if={is_nil(@people) and not @failed}
        id="mapping-people-loading"
        role="status"
        style="margin: 10px 0 0; font-size: 13px; color: var(--ink-2);"
      >
        {gettext("Reading the fetched issues…")}
      </p>

      <div :if={@people}>
        <p
          id="mapping-people-matched"
          style="margin: 10px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
        >
          {matched(@people)}
        </p>
        <.unmatched
          :if={@people.rows != []}
          rows={@rows}
          found={@found}
          query={@query}
        />
      </div>
    </section>
    """
  end

  defp assign_rows(%{people: nil} = assigns), do: assign(assigns, rows: [], found: 0)

  defp assign_rows(%{people: %{rows: rows}, query: query} = assigns) do
    query = query |> String.trim() |> String.downcase()
    found = Enum.filter(rows, &(holds?(&1.person.name, query) or holds?(&1.person.email, query)))
    assign(assigns, rows: Enum.take(found, @limit), found: length(found))
  end

  defp holds?(nil, query), do: query == ""
  defp holds?(text, query), do: text |> String.downcase() |> String.contains?(query)

  defp matched(%{people: []}), do: gettext("The issues name nobody.")

  defp matched(%{rows: []}),
    do: gettext("Everyone the issues name was matched to a Stride user.")

  defp matched(%{matched: count}) do
    ngettext(
      "%{count} person is matched already.",
      "%{count} people are matched already.",
      count
    )
  end

  attr :rows, :list, required: true, doc: "the rows that match the search"
  attr :found, :integer, required: true, doc: "how many match, shown or not"
  attr :query, :string, required: true

  defp unmatched(assigns) do
    ~H"""
    <div id="mapping-people-notice" style={note_style()}>
      <p style="margin: 6px 0 0;">
        {gettext(
          "The addresses come from Jira and are not verified: whoever holds the mailbox can accept. Accepting takes a seat in your Organization, as a guest of this workspace."
        )}
      </p>
      <p style="margin: 6px 0 0;">
        {gettext(
          "Only so many invitations go out an hour. The others wait and are sent by themselves, also after Import."
        )}
      </p>
    </div>
    <.form
      for={%{}}
      as={:people}
      id="mapping-people-search"
      phx-change="search_people"
      phx-submit="search_people"
      style="margin-top: 12px;"
    >
      <.input
        type="search"
        id="mapping-people-query"
        name="people[query]"
        value={@query}
        label={gettext("Find a person")}
        phx-debounce="200"
        autocomplete="off"
      />
    </.form>
    <p
      id="mapping-people-count"
      role="status"
      style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink-2);"
    >
      {count(length(@rows), @found)}
    </p>
    <ul style="list-style: none; margin: 10px 0 0; padding: 0; display: flex; flex-direction: column;">
      <li
        :for={row <- @rows}
        :key={row.id}
        id={"mapping-person-#{row.id}"}
        data-state={row.state}
        tabindex="-1"
        style="display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 14px; padding: 10px 0; border-top: 1px solid var(--line);"
      >
        <div style="min-width: 0; flex: 1 1 260px; overflow-wrap: anywhere;">
          <p style="margin: 0; font-size: 14px; font-weight: 600; color: var(--ink);">
            {name(row.person)}
          </p>
          <p :if={row.person.email} style={note_style()}>{row.person.email}</p>
          <p style={note_style()}>
            {roles(row.person)} · {pngettext(
              "Jira",
              "%{count} issue",
              "%{count} issues",
              row.person.issues
            )}
          </p>
        </div>
        <%!-- The button goes once it is used, so the focus moves to its row. --%>
        <.button
          :if={row.state == :invitable}
          type="button"
          id={"mapping-person-invite-#{row.id}"}
          phx-click={
            JS.push("invite", value: %{id: row.id}) |> JS.focus(to: "#mapping-person-#{row.id}")
          }
          aria-label={gettext("Invite %{name}", name: name(row.person))}
        >
          {gettext("Invite")}
        </.button>
        <p
          :if={row.state != :invitable}
          class="mapping-person-state"
          style="margin: 0; flex: 0 1 240px; font-size: 13px; color: var(--ink); line-height: 1.5;"
        >
          {MappingMessages.person_state(row.state)}
        </p>
      </li>
    </ul>
    """
  end

  defp note_style,
    do: "margin: 2px 0 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.5;"

  defp count(shown, found) when shown < found do
    gettext("Showing the first %{shown} of %{found} people. Search to find the others.",
      shown: shown,
      found: found
    )
  end

  defp count(_shown, found),
    do: ngettext("%{count} person not matched", "%{count} people not matched", found)

  defp name(%{name: nil}), do: gettext("A Jira person with no name")
  defp name(%{name: name}), do: name

  defp roles(%{roles: roles}), do: Enum.map_join(roles, ", ", &MappingMessages.role/1)
end
