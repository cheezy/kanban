defmodule KanbanWeb.ImportLive.ScopeRestricted do
  @moduledoc """
  What the Scope page (`KanbanWeb.ImportLive.Scope`) shows about restricted
  issues, those with a Jira security level or restricted to some people: the
  choice to import them, how many have a security level (the only ones Jira can
  count), and the confirmation that says who will be able to read them before
  the choice is saved (`Kanban.Imports.RestrictedOptIn`). Sending them to
  the agent is another choice, on the Rewrite or import page.

  Rendering only: the page holds the choice and handles the events.
  """
  use KanbanWeb, :html

  @doc "Whether issues with a security level are imported, for the page's notes."
  @spec note(%{draft?: boolean(), restricted: boolean()}) :: String.t()
  def note(%{draft?: true}),
    do:
      gettext("Issues with a security level are skipped, unless you choose below to import them.")

  def note(%{restricted: true}), do: gettext("Issues with a security level are imported too.")
  def note(_run), do: gettext("Issues with a security level are skipped.")

  @doc "The choice itself, inside the page's form."
  attr :chosen, :boolean, required: true

  def choice(assigns) do
    ~H"""
    <section
      id="scope-restricted-section"
      aria-labelledby="scope-restricted-title"
      style="background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; margin-bottom: 16px; max-width: 720px;"
    >
      <h2
        id="scope-restricted-title"
        style="margin: 0 0 10px; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Restricted issues")}
      </h2>
      <div class="stride-import-files">
        <.input
          type="checkbox"
          id="scope-restricted-choice"
          name="scope[restricted]"
          value={@chosen}
          label={gettext("Import issues with a security level too")}
          aria-describedby="scope-restricted-note"
        />
      </div>
      <p
        id="scope-restricted-note"
        style="margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
      >
        {gettext(
          "Everyone on the destination board will be able to read them, whoever can see them in Jira. Restricted comments are still skipped."
        )} {restrict_to_text()}
      </p>
    </section>
    """
  end

  # Jira counts issues by security level only.
  defp restrict_to_text do
    gettext(
      "Issues limited with Restrict to in a team-managed project are imported too, and Jira's count can leave them out."
    )
  end

  @doc "How many restricted issues the chosen projects have, and what becomes of them."
  attr :count, :integer, required: true
  attr :chosen, :boolean, required: true

  def count(assigns) do
    ~H"""
    <p
      id="scope-restricted"
      style="margin: 6px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;"
    >
      {if @chosen, do: imported_text(@count), else: skipped_text(@count)}
    </p>
    """
  end

  defp skipped_text(count) do
    ngettext(
      "%{count} restricted issue in the chosen projects is skipped: issues with a security level are not imported.",
      "%{count} restricted issues in the chosen projects are skipped: issues with a security level are not imported.",
      count
    )
  end

  defp imported_text(count) do
    ngettext(
      "%{count} issue in the chosen projects has a security level. It is imported if it is part of this choice.",
      "%{count} issues in the chosen projects have a security level. Those that are part of this choice are imported.",
      count
    )
  end

  @doc """
  The confirmation of the choice, with about how many issues it brings
  (`t:Kanban.Imports.RestrictedOptIn.confirmation/0`).
  """
  attr :count, :integer, required: true

  def confirm(assigns) do
    ~H"""
    <.modal
      id="confirm-restricted-modal"
      label={gettext("Import restricted issues?")}
      show
      on_cancel={JS.push("cancel_restricted")}
    >
      <div style="display: flex; flex-direction: column; gap: 14px;">
        <h2 style="margin: 0; font-size: 17px; font-weight: 600; color: var(--ink);">
          {gettext("Import restricted issues?")}
        </h2>
        <p
          id="confirm-restricted-warning"
          style="margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55;"
        >
          {ngettext(
            "About %{count} issue in this choice has a security level in Jira. After Import, everyone on the destination board will be able to read it.",
            "About %{count} issues in this choice have a security level in Jira. After Import, everyone on the destination board will be able to read them.",
            @count
          )}
        </p>
        <p
          id="confirm-restricted-uncounted"
          style="margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55;"
        >
          {restrict_to_text()}
        </p>
        <p style="margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;">
          {gettext(
            "This does not send work that has not started to the agent. You choose that separately, on the Rewrite or import page."
          )}
        </p>
        <div style="display: flex; flex-wrap: wrap; gap: 10px;">
          <.button
            type="button"
            id="confirm-restricted"
            variant="primary"
            phx-click="confirm_restricted"
            phx-disable-with={gettext("Saving…")}
          >
            {gettext("Import them too")}
          </.button>
          <.button type="button" id="cancel-restricted" phx-click="cancel_restricted">
            {gettext("Keep skipping them")}
          </.button>
        </div>
      </div>
    </.modal>
    """
  end
end
