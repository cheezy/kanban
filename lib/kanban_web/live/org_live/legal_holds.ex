defmodule KanbanWeb.OrgLive.LegalHolds do
  @moduledoc """
  The org-admin Legal holds page at `/org/legal-holds` (W2882,
  `docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6, §13): every hold of the
  Organization, active ones first with any pending release and its date, then
  released ones, each with its matter name, what it covers, who placed it and
  when, and the boards, tasks and revisions it keeps. **Place a hold** is
  disabled at the Organization's limit of active holds.

  The Organization comes from `current_organization`, which the
  `:require_org_admin` gate assigns from the signed-in user's own membership;
  it is never read from params. The holds are read through `Kanban.LegalHolds`
  with a scope built from the signed-in user, which checks the role again, so
  a refused read is audited as `permission_denied` and redirects to
  `/boards`. The page has no event that changes anything; any event re-reads
  the actor and their role first (`KanbanWeb.OrgLive.OrgAdminCheck`). The
  reason is never loaded here.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.OrgLive.OrgAdminCheck, only: [with_org_admin: 2, refuse: 1]
  import KanbanWeb.UserLive.SettingsComponents, only: [settings_card: 1]

  on_mount {KanbanWeb.UserAuth, :require_org_admin}

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.LegalHolds
  alias KanbanWeb.OrgLive.LegalHoldsView

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, gettext("Legal holds"))
      |> assign(:organization, socket.assigns.current_organization)
      |> assign(:max_active_holds, LegalHolds.max_active_holds())

    {:ok, load(socket, socket.assigns.current_scope.user)}
  end

  # The page sends no event of its own; anything that arrives is checked
  # against the actor's current role first and changes nothing.
  @impl true
  def handle_event(_event, _params, socket),
    do: with_org_admin(socket, fn _actor -> {:noreply, socket} end)

  defp load(socket, %User{} = actor) do
    actor
    |> Scope.for_user()
    |> LegalHolds.list_holds()
    |> assign_rows(socket)
  end

  defp assign_rows({:ok, rows}, socket) do
    {active, released} = Enum.split_with(rows, &is_nil(&1.hold.released_at))

    assign(socket,
      active: active,
      released: released,
      at_limit?: length(active) >= socket.assigns.max_active_holds
    )
  end

  defp assign_rows({:error, :unauthorized}, socket) do
    socket
    |> assign(active: [], released: [], at_limit?: false)
    |> refuse()
  end

  attr :row, :map, required: true

  defp hold_row(assigns) do
    ~H"""
    <li
      id={"legal-hold-#{@row.hold.id}"}
      data-hold-state={if @row.hold.released_at, do: "released", else: "active"}
      class="flex flex-col gap-1"
      style="padding: 12px 0; border-bottom: 1px solid var(--line);"
    >
      <div class="flex flex-wrap items-center gap-2">
        <.link
          id={"legal-hold-link-#{@row.hold.id}"}
          navigate={~p"/org/legal-holds/#{@row.hold.id}"}
          class="underline"
          style="font-size: 13px; font-weight: 600; color: var(--ink); overflow-wrap: anywhere;"
        >
          {@row.hold.matter_name}
        </.link>
        <span
          :if={@row.pending_release}
          id={"legal-hold-pending-#{@row.hold.id}"}
          style={[
            "font-size: 10.5px; font-weight: 600; padding: 1px 6px; border-radius: 4px;",
            "background: var(--st-doing-soft); color: var(--ink); border: 1px solid var(--line);"
          ]}
        >
          {gettext("Release pending: %{date}",
            date: LegalHoldsView.date(@row.pending_release.effective_at)
          )}
        </span>
      </div>
      <div
        class="flex flex-wrap items-center gap-x-3 gap-y-1"
        style="font-size: 12px; color: var(--ink-2);"
      >
        <span data-hold-scope style="overflow-wrap: anywhere;">
          {LegalHoldsView.scope_label(@row.hold.scope_type, @row.scope_name)}
        </span>
        <span data-hold-placed style="overflow-wrap: anywhere;">
          {gettext("Placed by %{person}", person: LegalHoldsView.person(@row.placed_by_email))} ·
          <.local_time value={@row.hold.placed_at} style={:date} />
        </span>
        <span :if={@row.hold.released_at} data-hold-released>
          {gettext("Released")} · <.local_time value={@row.hold.released_at} style={:date} />
        </span>
      </div>
      <p data-hold-counts style="margin: 0; font-size: 12px; color: var(--ink-2);">
        {LegalHoldsView.counts(@row)}
      </p>
    </li>
    """
  end
end
