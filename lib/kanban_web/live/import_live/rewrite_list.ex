defmodule KanbanWeb.ImportLive.RewriteList do
  @moduledoc """
  The run page's list of rewrites (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 4, 6A.5 and 18): each epic or no-epic group with not-started work,
  with its state, its board, and, while it is `pending` or `drafted`, the
  command that runs it in the team's agent (`Kanban.Imports.AgentCommands`)
  and **Leave in Jira**; a `drafted` rewrite links to its Rewrite page
  (`KanbanWeb.ImportLive.Rewrite`), where the draft is reviewed, and a
  `pending` one too, so a draft sent back stays readable. A rewrite whose
  bundle was built with a mapping that has changed since says **Rebuild
  needed**, and a draft written from a bundle built again since says so.
  **Rebuild bundle** and **Discard draft** are
  `KanbanWeb.ImportLive.RewriteActions`. Rendering only: `KanbanWeb.ImportLive.Show` loads
  the rewrites (`Kanban.Imports.list_rewrites/2`) and handles the events.

  The commands are shown for one agent runtime at a time, chosen in a row of
  tabs (`select_runtime`). The page keeps the choice, so it survives a reload
  of the rewrites; it is not remembered between visits.
  """
  use KanbanWeb, :html

  alias Kanban.Imports.AgentCommands
  alias Kanban.Tasks.CredentialShapes
  alias KanbanWeb.UserLive.ConfirmationComponents

  # The states an agent can (re)draft and a reviewer can leave in Jira.
  @open_statuses [:pending, :drafted]

  @doc "Whether a rewrite in `status` can be run by the agent or left in Jira."
  @spec open?(atom()) :: boolean()
  def open?(status), do: status in @open_statuses

  @doc """
  The list. Renders nothing when the run has no rewrite. `rewrites` are
  `t:Kanban.Imports.Rewrites.view/0`s; `runtime` is the runtime whose
  commands it shows.
  """
  attr :rewrites, :list, required: true
  attr :run_id, :integer, required: true
  attr :runtime, :atom, required: true

  def rewrite_list(assigns) do
    {:ok, %{plugin: plugin}} = AgentCommands.entry(assigns.runtime)
    pending_ids = for %{status: :pending, id: id} <- assigns.rewrites, do: id

    assigns =
      assign(assigns,
        plugin: plugin,
        all_command:
          if(length(pending_ids) > 1, do: AgentCommands.command(assigns.runtime, pending_ids))
      )

    ~H"""
    <section
      :if={@rewrites != []}
      id="import-run-rewrites"
      aria-labelledby="import-run-rewrites-title"
      style="margin-top: 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; max-width: 720px;"
    >
      <h2
        id="import-run-rewrites-title"
        style="margin: 0; font-size: 15px; font-weight: 600; color: var(--ink);"
      >
        {gettext("Rewrites")}
      </h2>
      <div
        role="tablist"
        aria-label={gettext("Coding agents")}
        style="display: flex; flex-wrap: wrap; gap: 6px; margin-top: 10px;"
      >
        <button
          :for={runtime <- AgentCommands.runtimes()}
          :key={runtime}
          type="button"
          role="tab"
          id={"rewrite-runtime-#{runtime}"}
          aria-selected={to_string(runtime == @runtime)}
          aria-controls="rewrite-runtime-panel"
          phx-click="select_runtime"
          phx-value-runtime={runtime}
          style={ConfirmationComponents.tab_style(runtime == @runtime)}
        >
          {runtime_name(runtime)}
        </button>
      </div>

      <div
        role="tabpanel"
        id="rewrite-runtime-panel"
        aria-labelledby={"rewrite-runtime-#{@runtime}"}
      >
        <p style="margin: 10px 0 0; font-size: 13px; color: var(--ink-2); line-height: 1.55;">
          {gettext(
            "An agent rewrites each epic's not-started issues into Stride tasks. Run a command in %{runtime}, in your repository, with the %{plugin} plugin installed.",
            runtime: runtime_name(@runtime),
            plugin: @plugin
          )}
        </p>

        <div
          :if={@all_command}
          style="display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; margin-top: 12px;"
        >
          <span style="font-size: 13px; color: var(--ink);">
            {gettext("Every pending rewrite:")}
          </span>
          <code
            id="rewrite-command-all"
            style="flex: 1 1 220px; min-width: 0; padding: 6px 8px; border-radius: 6px; background: var(--surface-2); border: 1px solid var(--line); font-size: 12.5px; color: var(--ink); overflow-wrap: anywhere;"
          >{@all_command}</code>
          <%!-- The runtime is in the id: "Copied!" goes when the command changes. --%>
          <ConfirmationComponents.copy_button
            id={"copy-rewrite-command-all-#{@runtime}"}
            target="rewrite-command-all"
          />
        </div>

        <ul
          id="import-run-rewrite-list"
          aria-label={gettext("Rewrites")}
          style="list-style: none; margin: 12px 0 0; padding: 0;"
        >
          <li
            :for={rewrite <- @rewrites}
            :key={rewrite.id}
            id={"import-rewrite-#{rewrite.id}"}
            data-status={rewrite.status}
            style="display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 12px; padding: 10px 0; border-top: 1px solid var(--line); font-size: 13px; line-height: 1.5;"
          >
            <span
              class="rewrite-name"
              style="font-weight: 600; color: var(--ink); overflow-wrap: anywhere;"
            >
              {rewrite_name(rewrite)}
            </span>
            <span class="rewrite-status" style="color: var(--ink-2);">
              {status_label(rewrite.status)}
            </span>
            <span
              :if={rewrite.rebuild_needed}
              id={"rebuild-needed-#{rewrite.id}"}
              style="font-weight: 600; color: var(--st-blocked);"
            >
              {gettext("Rebuild needed: the mapping has changed")}
            </span>
            <span
              :if={rewrite.stale and rewrite.status == :drafted}
              id={"stale-draft-#{rewrite.id}"}
              style="color: var(--ink-2);"
            >
              {gettext("Drafted before the bundle was rebuilt: check it again")}
            </span>
            <.link
              navigate={~p"/boards/#{rewrite.board_id}"}
              class="rewrite-board"
              style="margin-left: auto; color: var(--color-primary); overflow-wrap: anywhere;"
            >
              {rewrite.board_name}
            </.link>
            <.link
              :if={rewrite.status in [:drafted, :pending]}
              navigate={~p"/imports/#{@run_id}/rewrites/#{rewrite.id}"}
              id={"review-rewrite-#{rewrite.id}"}
              style="flex-basis: 100%; color: var(--color-primary);"
            >
              {if rewrite.status == :drafted,
                do: gettext("Review the draft"),
                else: gettext("Open the rewrite")}
            </.link>

            <div
              :if={open?(rewrite.status)}
              style="flex-basis: 100%; display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; margin-top: 6px;"
            >
              <code
                id={"rewrite-command-#{rewrite.id}"}
                style="flex: 1 1 220px; min-width: 0; padding: 6px 8px; border-radius: 6px; background: var(--surface-2); border: 1px solid var(--line); font-size: 12.5px; color: var(--ink); overflow-wrap: anywhere;"
              >{AgentCommands.command(@runtime, [rewrite.id])}</code>
              <ConfirmationComponents.copy_button
                id={"copy-rewrite-command-#{rewrite.id}-#{@runtime}"}
                target={"rewrite-command-#{rewrite.id}"}
              />
              <KanbanWeb.ImportLive.RewriteActions.buttons
                rewrite={rewrite}
                name={rewrite_name(rewrite)}
              />
              <.button
                type="button"
                id={"leave-rewrite-#{rewrite.id}"}
                phx-click="confirm_leave_rewrite"
                phx-value-rewrite={rewrite.id}
              >
                {gettext("Leave in Jira")}
              </.button>
            </div>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  @doc """
  The name of a rewrite, or of a row of the Rewrite or import page: its epic's
  key and title, or its project's no-epic group. A title that looks like it holds
  a credential is hidden, as it is on the preview's sample cards.
  """
  @spec rewrite_name(map()) :: String.t()
  def rewrite_name(%{epic_key: nil, project: project}) when is_binary(project),
    do: gettext("%{project}: issues with no epic", project: project)

  def rewrite_name(%{epic_key: key, epic_title: title}) when is_binary(title) and title != "" do
    if CredentialShapes.match?(title),
      do: gettext("%{key} (title hidden: it looks like it holds a credential)", key: key),
      else: "#{key} #{title}"
  end

  def rewrite_name(%{epic_key: key}) when is_binary(key), do: key
  def rewrite_name(%{group_key: group_key}), do: group_key

  @doc "A rewrite state as the run page shows it."
  @spec status_label(atom()) :: String.t()
  def status_label(:preparing), do: gettext("Preparing")
  def status_label(:pending), do: gettext("Waiting for the agent")
  def status_label(:drafted), do: gettext("Draft ready for review")
  def status_label(:signed_off), do: gettext("Signed off")
  def status_label(:left_in_jira), do: gettext("Left in Jira")

  @doc "The name of an agent runtime: a product's name, so not translated."
  @spec runtime_name(AgentCommands.runtime()) :: String.t()
  def runtime_name(:claude_code), do: "Claude Code"
  def runtime_name(:codex_cli), do: "Codex CLI"
  def runtime_name(:copilot_cli), do: "GitHub Copilot CLI"
  def runtime_name(:gemini_cli), do: "Gemini CLI"
  def runtime_name(:opencode), do: "OpenCode"
  def runtime_name(:pi), do: "Pi"

  @doc "The names of every runtime that can run a rewrite, separated by commas."
  @spec runtime_names() :: String.t()
  def runtime_names, do: Enum.map_join(AgentCommands.runtimes(), ", ", &runtime_name/1)
end
