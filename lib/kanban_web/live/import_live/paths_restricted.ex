defmodule KanbanWeb.ImportLive.PathsRestricted do
  @moduledoc """
  What the Rewrite or import page (`KanbanWeb.ImportLive.Paths`) shows about
  the restricted issues that have not started: how many are kept from the agent,
  or who let it have them, and the confirmation that says where their text goes
  (`Kanban.Imports.RestrictedOptIn`).

  Rendering only: the page holds the choice and handles the events.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.RestrictedOptIn
  alias KanbanWeb.ImportLive.Paths

  @doc """
  The section, for a run that has something to choose. `restricted` is
  `Kanban.Imports.RestrictedOptIn.summary/2`.
  """
  attr :restricted, :map, required: true
  attr :editable?, :boolean, required: true

  def section(assigns) do
    ~H"""
    <section
      :if={@restricted.held != [] or @restricted.allowed}
      id="paths-restricted"
      data-allowed={@restricted.allowed && "true"}
      aria-labelledby="paths-restricted-title"
      style="background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; margin-bottom: 16px; max-width: 720px;"
    >
      <h2
        id="paths-restricted-title"
        style="margin: 0 0 10px; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Restricted issues")}
      </h2>
      <div style="display: flex; flex-direction: column; gap: 8px; font-size: 13px; color: var(--ink); line-height: 1.55; overflow-wrap: anywhere;">
        <p :if={@restricted.allowed} id="paths-restricted-allowed" style="margin: 0;">
          {allowed_text(@restricted.allowed)}
        </p>
        <p :if={@restricted.held != []} id="paths-restricted-held" style="margin: 0;">
          {held_text(length(@restricted.held))}
        </p>
      </div>
      <div :if={@editable?} style="display: flex; flex-wrap: wrap; gap: 10px; margin-top: 12px;">
        <.button
          :if={@restricted.held != []}
          type="button"
          id="allow-restricted"
          phx-click="confirm_restricted"
        >
          {gettext("Let the agent rewrite them")}
        </.button>
        <.button
          :if={@restricted.allowed}
          type="button"
          id="keep-restricted-out"
          phx-click="keep_restricted_out"
          phx-disable-with={gettext("Saving…")}
        >
          {gettext("Take back")}
        </.button>
      </div>
    </section>
    """
  end

  defp held_text(count) do
    ngettext(
      "%{count} restricted issue that has not started is not imported and not sent to the agent. The report lists it under Left in Jira.",
      "%{count} restricted issues that have not started are not imported and not sent to the agent. The report lists them under Left in Jira.",
      count
    )
  end

  @doc """
  Who let the agent have the restricted issues, how many go to it, and when. The
  count is 0 once those issues are left in Jira, or the mapping took them out of
  the work to rewrite.
  """
  @spec allowed_text(RestrictedOptIn.rewrite_choice()) :: String.t()
  def allowed_text(%{issue_count: 0}) do
    gettext(
      "Some restricted issues may go to your team's agent and its model provider, but none of them is among the work to rewrite now, so none is sent."
    )
  end

  def allowed_text(%{by_name: name, at: %DateTime{} = at, issue_count: count})
      when is_binary(name) do
    ngettext(
      "%{name} let %{count} restricted issue go to your team's agent and its model provider on %{time}.",
      "%{name} let %{count} restricted issues go to your team's agent and its model provider on %{time}.",
      count,
      name: name,
      time: KanbanWeb.LocalTime.format(at, :datetime)
    )
  end

  def allowed_text(%{issue_count: count}) do
    ngettext(
      "%{count} restricted issue goes to your team's agent and its model provider.",
      "%{count} restricted issues go to your team's agent and its model provider.",
      count
    )
  end

  @doc "How many of a row's issues are kept from the agent, when any is."
  attr :count, :integer, required: true

  def row_note(assigns) do
    ~H"""
    <p
      :if={@count > 0}
      class="path-restricted"
      style="margin: 4px 0 0; font-size: 12.5px; color: var(--ink-2); line-height: 1.5;"
    >
      {ngettext(
        "%{count} restricted issue is not sent to the agent",
        "%{count} restricted issues are not sent to the agent",
        @count
      )}
    </p>
    """
  end

  @doc """
  The confirmation, naming the first of the `keys` to send. `changed?` when they
  are not the ones it opened with.
  """
  attr :keys, :list, required: true
  attr :changed?, :boolean, required: true

  def confirm(assigns) do
    {shown, more} = Paths.confirm_keys(assigns.keys)
    assigns = assign(assigns, shown: shown, more: more)

    ~H"""
    <.modal
      id="allow-restricted-modal"
      label={gettext("Let the agent rewrite restricted issues?")}
      show
      on_cancel={JS.push("cancel_restricted")}
    >
      <div style="display: flex; flex-direction: column; gap: 14px;">
        <h2 style="margin: 0; font-size: 17px; font-weight: 600; color: var(--ink);">
          {gettext("Let the agent rewrite restricted issues?")}
        </h2>
        <div role="alert">
          <p
            :if={@changed?}
            id="allow-restricted-changed"
            style="margin: 0; font-size: 13px; font-weight: 600; color: var(--ink); line-height: 1.55;"
          >
            {gettext(
              "The list of restricted issues has changed. Nothing was saved. Check it and confirm again."
            )}
          </p>
        </div>
        <p
          id="allow-restricted-warning"
          style="margin: 0; font-size: 13px; color: var(--ink); line-height: 1.55;"
        >
          {ngettext(
            "The text and files of %{count} restricted issue will go to your team's agent and its model provider. Everyone on the destination board will be able to read the tasks written from it.",
            "The text and files of %{count} restricted issues will go to your team's agent and its model provider. Everyone on the destination board will be able to read the tasks written from them.",
            length(@keys)
          )}
        </p>
        <p style="margin: 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;">
          {gettext(
            "Restricted comments and their files are never sent, nor are restricted issues that are started or done. You can take this back until Import is pressed."
          )}
        </p>
        <ul
          id="allow-restricted-issues"
          aria-label={gettext("Restricted issues to send")}
          style="list-style: none; margin: 0; padding: 8px 10px; max-height: 220px; overflow-y: auto; border: 1px solid var(--line); border-radius: 8px; display: flex; flex-wrap: wrap; gap: 4px 12px; font-size: 12.5px; color: var(--ink); font-variant-numeric: tabular-nums;"
        >
          <li :for={key <- @shown} :key={key}>{key}</li>
        </ul>
        <p
          :if={@more > 0}
          id="allow-restricted-more"
          style="margin: -6px 0 0; font-size: 12.5px; color: var(--ink-2);"
        >
          {ngettext("and %{count} more", "and %{count} more", @more)}
        </p>
        <div style="display: flex; flex-wrap: wrap; gap: 10px;">
          <.button
            type="button"
            id="confirm-allow-restricted"
            variant="primary"
            phx-click="allow_restricted"
            phx-disable-with={gettext("Saving…")}
          >
            {gettext("Send them to the agent")}
          </.button>
          <.button type="button" id="cancel-allow-restricted" phx-click="cancel_restricted">
            {gettext("Keep them out")}
          </.button>
        </div>
      </div>
    </.modal>
    """
  end
end
