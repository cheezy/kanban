defmodule KanbanWeb.AgentsLive.Interventions do
  @moduledoc """
  The goal-level intervention logic behind the at-risk explainer — Reassign,
  Reprioritize and the time-boxed Undo — used by `KanbanWeb.TargetLive.Show`.
  `KanbanWeb.AgentsLive` showed the same controls until W3183 moved them to the
  target page alone; the module keeps its name and stays page-agnostic.

  Resolves a client-supplied goal id against the stalled goals the page shows,
  builds the dialog state from the context preview, commits the write through
  the `Kanban.Tasks` context ops (which re-authorize via `can_intervene?/2`),
  sets the success/failure flash, arms the Undo snapshot and its bounded clear
  timer, and reverts exactly the snapshotted set on Undo.

  The module is page-agnostic. A LiveView that uses it keeps one `handle_event/3` clause,
  guarded by `is_intervention_event/1`, that calls `handle_event/4` here with
  two options: `:targets`, a function from the socket to the rollup target
  entries the page shows (each with its `stalled_details`), and `:reload`, a
  function from the socket to the socket that refreshes the page after a
  successful write. It also keeps a `handle_info/2` clause for
  `{:clear_undo, token}` that calls `clear_undo/2`. The dialog markup lives in
  `KanbanWeb.AgentsLive.Components.InterventionDialogs`, and
  `reassignable_goal_ids/2` gives each page the goal ids whose controls it may
  render.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  # How long the Undo affordance for a reassign/reprioritize stays live before it
  # is cleared. Read at runtime (not a compile-time attr) so tests can shorten the
  # window; a bounded window keeps a stale prior-state snapshot from being
  # replayed indefinitely.
  @default_undo_window_ms 8_000

  @intervention_events ~w(open_reassign cancel_reassign confirm_reassign open_reprioritize
                          cancel_reprioritize confirm_reprioritize undo_intervention)

  @doc """
  True for the events `handle_event/4` handles, so a LiveView can delegate them
  in one guarded `handle_event/3` clause.
  """
  defguard is_intervention_event(event) when event in @intervention_events

  @doc """
  Handles one intervention event for the calling LiveView.

  `opts` takes `:targets`, a function from the socket to the rollup target
  entries the page shows, and `:reload`, a function from the socket to the
  socket that refreshes the page after a successful write. Returns
  `{:noreply, socket}`.
  """
  def handle_event("open_reassign", %{"goal-id" => goal_id}, socket, opts) do
    scope = socket.assigns.current_scope

    # Resolve the id against the goals actually on screen (client-supplied
    # payload); reassign_preview/2 then re-authorizes via can_intervene?/2, so a
    # forged goal-id or a non-owner is refused server-side, never trusting the
    # hidden control.
    with %Task{} = goal <- find_stalled_goal(page_targets(socket, opts), goal_id),
         {:ok, preview} <- Tasks.reassign_preview(scope, goal) do
      {:noreply, assign(socket, :reassign, build_reassign_state(preview))}
    else
      _ -> {:noreply, put_flash(socket, :error, not_allowed_to_reassign())}
    end
  end

  # A forged open event with no goal id is refused like any other forged id.
  def handle_event("open_reassign", _params, socket, _opts) do
    {:noreply, put_flash(socket, :error, not_allowed_to_reassign())}
  end

  def handle_event("cancel_reassign", _params, socket, _opts) do
    {:noreply, assign(socket, :reassign, nil)}
  end

  def handle_event(
        "confirm_reassign",
        %{"assigned_to_id" => raw_id},
        %{assigns: %{reassign: %{goal: goal}}} = socket,
        opts
      ) do
    case parse_assignee_id(raw_id) do
      :none ->
        {:noreply, put_flash(socket, :error, gettext("Choose a new owner first."))}

      assigned_to_id ->
        commit_reassign(socket, goal, assigned_to_id, reload(opts))
    end
  end

  # No dialog is open (stale/forged submit) — ignore.
  def handle_event("confirm_reassign", _params, socket, _opts), do: {:noreply, socket}

  def handle_event("open_reprioritize", %{"goal-id" => goal_id}, socket, opts) do
    scope = socket.assigns.current_scope

    # Resolve the id against the goals actually on screen (client-supplied
    # payload); reprioritize_preview/2 then re-authorizes via can_intervene?/2, so
    # a forged goal-id or a non-owner is refused server-side, never trusting the
    # hidden control.
    with %Task{} = goal <- find_stalled_goal(page_targets(socket, opts), goal_id),
         {:ok, preview} <- Tasks.reprioritize_preview(scope, goal) do
      {:noreply, assign(socket, :reprioritize, build_reprioritize_state(preview))}
    else
      _ -> {:noreply, put_flash(socket, :error, not_allowed_to_reprioritize())}
    end
  end

  def handle_event("open_reprioritize", _params, socket, _opts) do
    {:noreply, put_flash(socket, :error, not_allowed_to_reprioritize())}
  end

  def handle_event("cancel_reprioritize", _params, socket, _opts) do
    {:noreply, assign(socket, :reprioritize, nil)}
  end

  def handle_event(
        "confirm_reprioritize",
        %{"priority" => raw_priority},
        %{assigns: %{reprioritize: %{goal: goal}}} = socket,
        opts
      ) do
    case parse_priority(raw_priority) do
      :none ->
        {:noreply, put_flash(socket, :error, gettext("Choose a new priority first."))}

      priority ->
        commit_reprioritize(socket, goal, priority, reload(opts))
    end
  end

  # No dialog is open (stale/forged submit) — ignore.
  def handle_event("confirm_reprioritize", _params, socket, _opts), do: {:noreply, socket}

  def handle_event("undo_intervention", _params, %{assigns: %{undo: %{} = undo}} = socket, opts) do
    {:noreply, commit_undo(socket, undo, reload(opts))}
  end

  # The window elapsed (snapshot cleared) or a forged click with no snapshot — ignore.
  def handle_event("undo_intervention", _params, socket, _opts), do: {:noreply, socket}

  @doc """
  Clears the Undo affordance when its bounded window elapses. The token guards
  against a stale timer from an earlier intervention clearing a newer snapshot.
  """
  def clear_undo(%{assigns: %{undo: %{token: token}}} = socket, token),
    do: assign(socket, :undo, nil)

  def clear_undo(socket, _token), do: socket

  @doc """
  The ids of the stalled goals in `targets` that `scope` may intervene on, so a
  page renders Reassign and Reprioritize only where `Tasks.can_intervene?/2`
  allows. The write path re-checks each id, so this set is presentation only.
  """
  @spec reassignable_goal_ids(Kanban.Accounts.Scope.t() | nil, [map()]) :: MapSet.t()
  def reassignable_goal_ids(scope, targets) do
    for target <- targets,
        detail <- target.stalled_details,
        Tasks.can_intervene?(scope, detail.goal),
        into: MapSet.new(),
        do: detail.goal.id
  end

  # Read lazily, so an event that never resolves a goal never touches the
  # page's rollup assign.
  defp page_targets(socket, opts), do: Keyword.fetch!(opts, :targets).(socket)

  defp reload(opts), do: Keyword.fetch!(opts, :reload)

  defp not_allowed_to_reassign, do: gettext("You are not allowed to reassign this goal.")

  defp not_allowed_to_reprioritize, do: gettext("You are not allowed to reprioritize this goal.")

  @doc false
  def commit_reassign(socket, goal, assigned_to_id, reload) do
    scope = socket.assigns.current_scope

    case Tasks.reassign_goal_unstarted(scope, goal, assigned_to_id) do
      {:ok, result} -> {:noreply, reassign_succeeded(socket, goal, result, reload)}
      {:error, reason} -> {:noreply, reassign_failed(socket, reason)}
    end
  end

  # The pre-write goal + preview children still carry each task's original owner,
  # so they seed the per-task undo snapshot (matched by id against the moved set).
  defp reassign_succeeded(socket, goal, %{moved: moved, skipped: skipped}, reload) do
    restorations =
      intervention_restorations([goal | socket.assigns.reassign.children], moved, :assigned_to_id)

    socket
    |> assign(:reassign, nil)
    |> put_flash(:info, reassign_flash(moved, skipped))
    |> arm_undo(:reassign, goal, restorations)
    |> reload.()
  end

  defp reassign_failed(socket, :unauthorized) do
    socket
    |> assign(:reassign, nil)
    |> put_flash(:error, not_allowed_to_reassign())
  end

  defp reassign_failed(socket, :assignee_not_on_board) do
    put_flash(socket, :error, gettext("That user is not a member of this board."))
  end

  defp reassign_failed(socket, _changeset) do
    put_flash(socket, :error, gettext("Could not reassign the goal. Please try again."))
  end

  @doc """
  Resolves a client-supplied goal id against the stalled goals in `targets`,
  the rollup entries the page shows, so a forged payload can only ever name a
  goal the page already shows. Returns `nil` for an id that is not a whole
  integer or names no stalled goal there. Authorization is still re-checked by
  `Tasks.can_intervene?/2` afterward.
  """
  def find_stalled_goal(targets, goal_id) when is_binary(goal_id) do
    case Integer.parse(goal_id) do
      {id, ""} ->
        targets
        |> Enum.flat_map(& &1.stalled_details)
        |> Enum.map(& &1.goal)
        |> Enum.find(&(&1.id == id))

      _ ->
        nil
    end
  end

  def find_stalled_goal(_targets, _goal_id), do: nil

  @doc false
  def build_reassign_state(%{goal: goal, children: children, members: members}) do
    %{goal: goal, children: children, member_options: member_options(members)}
  end

  # A disabled account keeps its board membership but cannot be assigned work
  # (D385), so it is not offered as the goal's new owner.
  defp member_options(members) do
    for %{user: user} <- members, is_nil(user.disabled_at), do: {user_label(user), user.id}
  end

  defp user_label(%{name: name}) when is_binary(name) and name != "", do: name
  defp user_label(%{email: email}), do: email

  @doc false
  def parse_assignee_id(""), do: :none

  def parse_assignee_id(raw_id) do
    case Integer.parse(raw_id) do
      {id, ""} -> id
      _ -> :none
    end
  end

  defp reassign_flash(moved, []) do
    ngettext("Reassigned %{count} task.", "Reassigned %{count} tasks.", length(moved))
  end

  defp reassign_flash(moved, skipped) do
    ids = Enum.map_join(skipped, ", ", & &1.identifier)

    moved_msg = ngettext("Reassigned %{count} task.", "Reassigned %{count} tasks.", length(moved))

    skipped_msg =
      ngettext(
        "Skipped %{count} task already claimed: %{ids}.",
        "Skipped %{count} tasks already claimed: %{ids}.",
        length(skipped),
        ids: ids
      )

    moved_msg <> " " <> skipped_msg
  end

  @doc false
  def commit_reprioritize(socket, goal, priority, reload) do
    scope = socket.assigns.current_scope

    case Tasks.reprioritize_goal_unstarted(scope, goal, priority) do
      {:ok, result} -> {:noreply, reprioritize_succeeded(socket, goal, result, reload)}
      {:error, reason} -> {:noreply, reprioritize_failed(socket, reason)}
    end
  end

  # The pre-write goal + preview children still carry each task's original
  # priority, so they seed the per-task undo snapshot (matched by id to the moved
  # set).
  defp reprioritize_succeeded(socket, goal, %{moved: moved, skipped: skipped}, reload) do
    restorations =
      intervention_restorations([goal | socket.assigns.reprioritize.children], moved, :priority)

    socket
    |> assign(:reprioritize, nil)
    |> put_flash(:info, reprioritize_flash(moved, skipped))
    |> arm_undo(:reprioritize, goal, restorations)
    |> reload.()
  end

  defp reprioritize_failed(socket, :unauthorized) do
    socket
    |> assign(:reprioritize, nil)
    |> put_flash(:error, not_allowed_to_reprioritize())
  end

  defp reprioritize_failed(socket, :invalid_priority) do
    put_flash(socket, :error, gettext("That is not a valid priority."))
  end

  defp reprioritize_failed(socket, _changeset) do
    put_flash(socket, :error, gettext("Could not reprioritize the goal. Please try again."))
  end

  @doc false
  def build_reprioritize_state(%{goal: goal, children: children}) do
    %{goal: goal, children: children}
  end

  # The priority selector is constrained to these four values; the context op
  # re-validates the submitted string, so no atom is ever built from user input.
  @doc false
  def parse_priority(""), do: :none
  def parse_priority(priority), do: priority

  defp reprioritize_flash(moved, []) do
    ngettext("Reprioritized %{count} task.", "Reprioritized %{count} tasks.", length(moved))
  end

  defp reprioritize_flash(moved, skipped) do
    ids = Enum.map_join(skipped, ", ", & &1.identifier)

    moved_msg =
      ngettext("Reprioritized %{count} task.", "Reprioritized %{count} tasks.", length(moved))

    skipped_msg =
      ngettext(
        "Skipped %{count} task already claimed: %{ids}.",
        "Skipped %{count} tasks already claimed: %{ids}.",
        length(skipped),
        ids: ids
      )

    moved_msg <> " " <> skipped_msg
  end

  # Builds the per-task undo snapshot from the pre-write goal + preview children
  # (which still carry each task's ORIGINAL value) matched by id against the set
  # the op actually moved, so the undo restores each task to *its own* prior
  # `field` value — not one flattened goal-level value.
  defp intervention_restorations(prior_tasks, moved, field) do
    prior_by_id = Map.new(prior_tasks, &{&1.id, Map.fetch!(&1, field)})

    Enum.map(moved, fn task ->
      %{id: task.id, identifier: task.identifier, prior: Map.get(prior_by_id, task.id)}
    end)
  end

  # Snapshots the per-task restorations (id + identifier + that task's own prior
  # value) and schedules the bounded-window clear. A fresh token per arming lets
  # the timed clear ignore snapshots superseded by a later intervention.
  defp arm_undo(socket, op, goal, restorations) do
    token = make_ref()
    Process.send_after(self(), {:clear_undo, token}, undo_window_ms())

    assign(socket, :undo, %{op: op, goal_id: goal.id, restorations: restorations, token: token})
  end

  # Reverts exactly the snapshotted moved set to each task's own prior value via
  # the set-scoped undo context op (never the goal's broader current not-started
  # set, so a task that did not move is untouched). The op re-checks
  # can_intervene?/2 and board scope and re-reads under a row lock, so a
  # now-unauthorized user or a since-claimed task is refused/skipped rather than
  # force-reverted. Anything from the moved set the op could not restore (claimed
  # since — moved out of the not-started columns, so the op never sees it) is
  # surfaced, not silently dropped.
  @doc false
  def commit_undo(socket, %{op: op, goal_id: goal_id, restorations: restorations}, reload) do
    scope = socket.assigns.current_scope
    # Re-read the goal fresh: the snapshot's struct holds the pre-intervention
    # field value, so building the revert changeset from it would be an empty
    # (no-op) change. The fresh row carries the intervention's new value, so
    # setting it back to its prior is a real update.
    goal = Tasks.get_task!(goal_id)

    case undo_op(op, scope, goal, restorations) do
      {:ok, result} -> undo_succeeded(socket, result, restorations, reload)
      {:error, reason} -> undo_failed(socket, reason)
    end
  end

  # `restored` is what the undo op actually re-read and reverted; any task from
  # the moved snapshot missing from it was claimed since and is surfaced.
  defp undo_succeeded(socket, %{moved: restored}, restorations, reload) do
    restored_ids = MapSet.new(restored, & &1.id)
    unrestorable = Enum.reject(restorations, &MapSet.member?(restored_ids, &1.id))

    socket
    |> assign(:undo, nil)
    |> put_flash(:info, undo_flash(restored, unrestorable))
    |> reload.()
  end

  defp undo_failed(socket, reason) do
    socket
    |> assign(:undo, nil)
    |> put_flash(:error, undo_error_flash(reason))
  end

  defp undo_op(:reassign, scope, goal, restorations),
    do: Tasks.undo_reassignment(scope, goal, restorations)

  defp undo_op(:reprioritize, scope, goal, restorations),
    do: Tasks.undo_reprioritization(scope, goal, restorations)

  defp undo_flash(restored, []) do
    ngettext(
      "Undone: restored %{count} task.",
      "Undone: restored %{count} tasks.",
      length(restored)
    )
  end

  defp undo_flash(restored, unrestorable) do
    ids = Enum.map_join(unrestorable, ", ", & &1.identifier)

    restored_msg =
      ngettext(
        "Undone: restored %{count} task.",
        "Undone: restored %{count} tasks.",
        length(restored)
      )

    unrestorable_msg =
      ngettext(
        "Could not restore %{count} task claimed since: %{ids}.",
        "Could not restore %{count} tasks claimed since: %{ids}.",
        length(unrestorable),
        ids: ids
      )

    restored_msg <> " " <> unrestorable_msg
  end

  defp undo_error_flash(:unauthorized),
    do: gettext("You are no longer allowed to undo this change.")

  defp undo_error_flash(_reason), do: gettext("Could not undo the change. Please try again.")

  defp undo_window_ms, do: Application.get_env(:kanban, :undo_window_ms, @default_undo_window_ms)
end
