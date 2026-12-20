defmodule KanbanWeb.TargetLive.Show do
  @moduledoc """
  Read-only drill-down for a single delivery target at `/targets/:id`.

  Renders the `KanbanWeb.TargetProgressHeader` hero (aggregate percentage,
  segmented progress bar, status badge) followed by a table of
  `KanbanWeb.TargetGoalRow` rows — one per member goal — mirroring the Goal
  view (`KanbanWeb.GoalLive.Show`).

  Mounts inside the `:require_authenticated_user` live_session and loads the
  target via `Kanban.Targets.get_viewable_target/2`: the owner can always open
  it (so a freshly created, still-memberless target renders the hero at 0% with
  an empty table), and anyone else can open it when they can access the board
  of every member goal. It then loads its progress — `%{summary, goals}` — via
  `Kanban.Targets.get_target_progress/2`, which board-scopes every member-goal
  read. Any other caller, including one missing a single member board, is
  redirected back to `/boards` with the same "Target not found" flash a
  missing id gets, so the page never reveals that the target exists.

  A target in a program shows its owner a **Remove from program** button,
  which calls `Kanban.Programs.leave_program/2`, so a target can always be
  taken out of a program someone else owns.

  A non-owner reads the page only: `@owner?` (from `Kanban.Targets.owner?/2`)
  hides the Edit link, the Archive button and the Remove from program button. Hiding them is a convenience;
  `archive_target/2` and the edit page's `get_owned_target/2` refuse a
  non-owner on their own.

  Behind the `:target_dependencies` flag, a Depends on list and a Blocks list
  follow the hero, from `Kanban.Targets.dependency_overview/3`: each
  neighbour the viewer can see, with its status and estimate, and a count of
  those the viewer cannot see, whose names are never rendered. A warning shows
  when the target is due before a predecessor is estimated to finish. Both
  lists are read-only for everyone; the owner edits them on the Edit Target
  page. A second tab is not refreshed until it reloads.

  Under the hero, an at-risk target shows a **Why this target is at risk**
  section through `KanbanWeb.TargetRiskExplainer`: its stalled member goals,
  the silent, stuck or dormant agents stalling each, an estimate past the target date
  or the calendar-lag reason, and, behind `:target_dependencies`, the
  predecessor it waits on. It comes from this one target's rollup,
  `Kanban.Targets.DeliveryRollup.build_target/3` with the viewer's scope, never
  `build/2`. A target that is not at risk, an archived target, or one with no
  member goal the viewer can see shows no section.

  Each stalled goal in that section offers Reassign and Reprioritize to a
  viewer `Kanban.Tasks.can_intervene?/2` allows, with the same dialogs and
  time-boxed Undo as `/agents`. The events go to
  `KanbanWeb.AgentsLive.Interventions`, which resolves the goal id only against
  this page's stalled goals and commits through the `Kanban.Tasks` context ops
  that re-authorize every write, then reloads the section.

  All Ecto access lives in the `Kanban.Targets` context; this LiveView only
  derives the aggregate flow (a pure sum across the per-goal flows) for the
  hero's segmented bar.

  The Archive action renders only when the derived status is `:complete` and
  the target is not already archived, and delegates to
  `Kanban.Targets.archive_target/2`, which re-derives that status server-side —
  the hidden button is a UI affordance, never the gate. On success the page
  navigates back to `/boards`, since an archived target is filtered out of
  every active-target listing.

  An archived target remains a valid destination here: `get_viewable_target/2`
  deliberately ignores `archived_at`, so one drill-down serves both states and
  `KanbanWeb.TargetLive.Archived` links each of its rows straight to this page.
  When the target being viewed is archived the header says so — an indicator
  pill carrying the same `TimeAgo` age the archived listing shows — suppresses
  the Archive button (re-archiving would only re-stamp `archived_at`), and
  points its back-link at `/targets/archived` rather than `/boards`, returning
  the reader to the listing they arrived from. That listing needs only one
  accessible member goal, while this page needs all of them, so a member who
  can reach every board of a colleague's archived target lands on this
  drill-down, and one missing a board lands on the not-found flash.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.AgentsLive.Interventions, only: [is_intervention_event: 1]

  alias Kanban.FeatureFlags
  alias Kanban.Programs
  alias Kanban.Targets
  alias Kanban.Targets.AppDependencies
  alias Kanban.Targets.DeliveryRollup
  alias KanbanWeb.AgentsLive.Components.InterventionDialogs
  alias KanbanWeb.AgentsLive.Interventions
  alias KanbanWeb.TargetDependencyRow
  alias KanbanWeb.TargetGoalRow
  alias KanbanWeb.TargetProgressHeader
  alias KanbanWeb.TargetRiskExplainer
  alias KanbanWeb.TimeAgo

  @empty_flow %{done: 0, review: 0, doing: 0, ready: 0, backlog: 0, total: 0}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.current_scope
    timezone = socket.assigns.timezone

    case Targets.get_viewable_target(scope, id) do
      {:ok, target} ->
        {:ok,
         socket
         |> assign(reassign: nil, reprioritize: nil, undo: nil)
         |> assign_target_progress(scope, target, timezone)}

      {:error, :not_found} ->
        {:ok, target_not_found(socket)}
    end
  end

  # The button is gated on ownership and the derived :complete status, but that
  # gate is a UI affordance only — Targets.archive_target/2 re-checks ownership
  # AND completeness server-side, so a stale page (the target changed in another
  # tab) or an event forged by a read-only viewer is refused here rather than
  # trusted.
  @impl true
  def handle_event("archive_target", _params, socket) do
    case Targets.archive_target(socket.assigns.current_scope, socket.assigns.target.id) do
      {:ok, _target} -> {:noreply, target_archived(socket)}
      {:error, :not_complete} -> {:noreply, flash_error(socket, not_complete_message())}
      {:error, :not_found} -> {:noreply, target_not_found(socket)}
      {:error, %Ecto.Changeset{}} -> {:noreply, flash_error(socket, archive_failed_message())}
    end
  end

  # A program owned by someone else may hold the target; its owner can always
  # take it out. Programs.leave_program/2 re-checks target ownership, so a
  # forged event from a viewer is refused there.
  @impl true
  def handle_event("leave_program", _params, socket) do
    scope = socket.assigns.current_scope

    case Programs.leave_program(scope, socket.assigns.target.id) do
      {:ok, target} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Target removed from its program"))
         |> assign(:target, %{socket.assigns.target | program_id: target.program_id})}

      {:error, :not_found} ->
        {:noreply, target_not_found(socket)}
    end
  end

  # Reassign, Reprioritize and Undo, which live on this page alone since
  # W3183 took them off /agents. The goal id is
  # resolved only against the stalled goals of this page's rollup, and every
  # open and confirm re-authorizes through Tasks.can_intervene?/2.
  @impl true
  def handle_event(event, params, socket) when is_intervention_event(event) do
    Interventions.handle_event(event, params, socket,
      targets: & &1.assigns.risk_entries,
      reload: &reload_target/1
    )
  end

  # Clear the Undo affordance when its bounded window elapses; Interventions
  # ignores a stale timer from an earlier intervention.
  @impl true
  def handle_info({:clear_undo, token}, socket) do
    {:noreply, Interventions.clear_undo(socket, token)}
  end

  defp target_archived(socket) do
    socket
    |> put_flash(:info, gettext("Target archived successfully"))
    |> push_navigate(to: ~p"/boards")
  end

  # Shared by mount/3 and the archive event so both render the same message and
  # destination for a target that is missing or not the caller's.
  defp target_not_found(socket) do
    socket
    |> put_flash(:error, gettext("Target not found"))
    |> push_navigate(to: ~p"/boards")
  end

  defp flash_error(socket, message), do: put_flash(socket, :error, message)

  defp not_complete_message, do: gettext("Only a complete target can be archived")

  defp archive_failed_message, do: gettext("Failed to archive target")

  # Anchor status on the viewer's local instant (not the server's UTC clock)
  # so the target-detail badge agrees with the boards TargetsStrip and the
  # apps (AppTargets, through DeliveryRollup). See D123.
  #
  # An instant, not a bare local date: the completion estimate needs the time of
  # day to tell whether the remaining work fits inside the rest of the local day
  # (D212). The calendar day the status derives against comes from this same
  # value downstream, so the two cannot disagree.
  defp assign_target_progress(socket, scope, target, timezone) do
    now = Kanban.Timezone.local_now(timezone)
    progress = Targets.get_target_progress(scope, target, now)

    socket
    |> assign_dependencies(scope, target, now, progress.summary)
    |> assign_risk(scope, target, timezone, now)
    |> assign(:target, target)
    |> assign(:owner?, Targets.owner?(target, scope.user))
    |> assign(:archived?, not is_nil(target.archived_at))
    |> assign(:summary, progress.summary)
    |> assign(:goals, progress.goals)
    |> assign(:aggregate_flow, aggregate_flow(progress.goals))
    |> assign(:page_title, target.name)
  end

  # Behind :target_dependencies, checked with the current scope. The overview
  # carries only the neighbours the viewer can see, and a count of the rest.
  # The waiting-on names the predecessor that moved the estimate only when the
  # viewer can see it (W3164).
  defp assign_dependencies(socket, scope, target, now, summary) do
    case FeatureFlags.enabled?(scope, :target_dependencies) do
      true ->
        socket
        |> assign(:dependencies?, true)
        |> assign(:dependency_overview, Targets.dependency_overview(scope, target, now))
        |> assign(
          :waiting_on,
          scope |> AppDependencies.resolve_waiting_on([summary]) |> Map.get(target.id)
        )

      false ->
        assign(socket, dependencies?: false, dependency_overview: nil, waiting_on: nil)
    end
  end

  # The Why this target is at risk section reads this one target's rollup
  # through the Targets context's DeliveryRollup.build_target/3, never build/2,
  # which would build every target to show one. An archived target, or one with
  # no member goal the viewer can see, has no rollup (nil) and so no section; an
  # entry that is not at risk is filtered out by the explainer itself, exactly
  # as on /agents. The explainer keys waiting-on by target id, so the one value
  # assign_dependencies/5 resolved is wrapped in a one-key map.
  defp assign_risk(%{assigns: %{waiting_on: waiting_on}} = socket, scope, target, timezone, now) do
    socket
    |> assign_risk_entries(scope, target, timezone, now)
    |> assign(:risk_waiting_on, risk_waiting_on(target, waiting_on))
  end

  # The stalled goals the viewer may intervene on are computed with the entries,
  # so the controls and the section never disagree after a reload.
  defp assign_risk_entries(socket, scope, target, timezone, now) do
    entries = risk_entries(scope, target, timezone, now)

    assign(socket,
      risk_entries: entries,
      reassignable_goal_ids: Interventions.reassignable_goal_ids(scope, entries)
    )
  end

  # The reload after a reassign, reprioritize or undo. Those writes change the
  # goal's own priority, which the goal table's priority dot shows, so the
  # whole page's progress is rebuilt, not only the risk section. The dialog and Undo
  # assigns are left alone, so the Undo armed by the write survives the reload.
  defp reload_target(%{assigns: %{current_scope: scope, target: target, timezone: tz}} = socket) do
    assign_target_progress(socket, scope, target, tz)
  end

  defp risk_entries(_scope, %{archived_at: %DateTime{}}, _timezone, _now), do: []

  defp risk_entries(scope, target, timezone, now) do
    scope
    |> DeliveryRollup.build_target(target, timezone: timezone, now: now)
    |> List.wrap()
  end

  defp risk_waiting_on(_target, nil), do: %{}
  defp risk_waiting_on(target, waiting_on), do: %{target.id => waiting_on}

  # Sums the per-goal flow maps into one aggregate %{done, review, doing,
  # ready, backlog, total} for the hero's segmented bar. Pure derivation over
  # the list the context already returned — no query.
  defp aggregate_flow(goals) do
    Enum.reduce(goals, @empty_flow, fn %{flow: flow}, acc ->
      Map.new(acc, fn {key, value} -> {key, value + Map.get(flow, key, 0)} end)
    end)
  end
end
