defmodule Kanban.Notifications.Events do
  @moduledoc """
  Turns task lifecycle, board membership, delivery-target and program status
  moments into `Kanban.Notifications.notify/3` calls. The three moments of a
  followed agent are worded in `Kanban.Notifications.FollowEvents` and called
  through here.

  Every function here is a side effect hung off a write that has already
  committed. They never raise and always return `:ok`: a failure is logged
  with the event and task (or board, target or program) id only, so it can
  never change the result of the write that triggered it.

  Notification titles carry only the task identifier and title. Completion
  notes, summaries and other agent free text are never copied in; the event
  wording itself is rendered (and translated) from the event type when the
  inbox or email shows it. The only free text stored is a reviewer's
  change-request notes and an agent's unclaim reason, which go in the body
  as plain text, trimmed and truncated to 500 characters.

  Dedupe keys make retries of the same event notify once:

    * review_requested and task_assigned use the task's `updated_at`, which
      has second precision, so two genuinely distinct events for one task in
      the same second (completion, review and re-completion within a second)
      collapse into one notification;
    * claim_expired uses `claim_expires_at` (a new claim gets a new key);
    * task_reviewed uses `reviewed_at`, which every review restamps, and
      the outcome, so a request for changes and an approval of the
      resubmitted work in the same second are two notifications;
    * task_unclaimed uses the released claim's `claimed_at` (`updated_at`
      for an in-progress task that was never claimed through the API);
    * goal_completed uses the goal's `completed_at`;
    * board_access_changed uses the membership row's id plus its
      `inserted_at` for an add or a removal, and its `updated_at` plus the
      new access for an access change (the time of the revocation for a
      re-save of the same level that still revoked tokens), so re-adding a
      removed user (a new row) notifies again;
    * target_status_changed uses the status and the watermark's
      `status_changed_at`, so one recorded change notifies once and a later
      slip (a new stamp) notifies again;
    * program_status_changed does the same with the program's watermark;
    * after_goal_failed uses the index of the first failing attempt in the
      current failure streak, so a streak notifies once and a failure after
      a later success, or after a person closed the goal, notifies again.

  Every function here must be called after the triggering write commits,
  except `goal_completed_after_commit/1`, which only enqueues a job and is
  safe inside a transaction.
  """

  import Ecto.Query, warn: false
  import Kanban.Notifications.EventSupport

  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.ChangesetText
  alias Kanban.Notifications
  alias Kanban.Notifications.FollowEvents
  alias Kanban.Notifications.GoalCompletedWorker
  alias Kanban.Plans
  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task

  @write_access [:owner, :modify]
  @body_max 500
  @board_access_changes [:added, :access_changed, :removed]

  @type board_access_change :: :added | :access_changed | :removed

  @doc """
  Notifies every board member with write access (owner or modify) that
  `task` is waiting in Review. The user whose token completed the task is
  included: they are usually the reviewer.

  The metadata keeps the submission's `review_requested_at`, which the push
  carries so that changes can be requested for that submission only. Each
  submission is notified once, a second one within the same second too.
  """
  @spec review_requested(Task.t()) :: :ok
  def review_requested(%Task{} = task) do
    safely(:review_requested, task, fn -> emit_review_requested(task) end)
  end

  @doc """
  Notifies `task`'s current assignee that the task was assigned to them.

  Nothing is sent when the task has no assignee or when `actor` assigned the
  task to themselves. A `nil` actor (a system change) still notifies.
  """
  @spec task_assigned(Task.t(), %{id: integer()} | nil) :: :ok
  def task_assigned(%Task{} = task, actor) do
    safely(:task_assigned, task, fn -> emit_task_assigned(task, actor) end)
  end

  @doc """
  Notifies a task's assigned user that their claim on it expired before the
  task was completed.
  """
  @spec claim_expired(Task.t()) :: :ok
  def claim_expired(%Task{assigned_to_id: nil}), do: :ok
  def claim_expired(%Task{claim_expires_at: nil}), do: :ok

  def claim_expired(%Task{} = task) do
    safely(:claim_expired, task, fn -> emit_claim_expired(task) end)
  end

  @doc """
  Notifies the user whose agent did `task`'s work that `reviewer` approved
  it or requested changes: the task's completer, else its assignee. Nothing
  is sent when that user is the reviewer, or when the task has no review.

  The outcome is stored as metadata and worded at display time; the review
  notes go in the body for a change request only, since an approval keeps
  any earlier request's notes on the task.
  """
  @spec task_reviewed(Task.t(), %{id: integer()}) :: :ok
  def task_reviewed(%Task{reviewed_at: nil}, _reviewer), do: :ok

  def task_reviewed(%Task{} = task, reviewer) do
    safely(:task_reviewed, task, fn -> emit_task_reviewed(task, reviewer) end)
  end

  @doc """
  Notifies the unclaiming user and `task`'s creator (once when they are the
  same user) that the task was released back to Ready, with `reason` when
  one was given. `task` is the task as it was before the unclaim.
  """
  @spec task_unclaimed(Task.t(), %{id: integer()}, term()) :: :ok
  def task_unclaimed(%Task{} = task, user, reason) do
    safely(:task_unclaimed, task, fn -> emit_task_unclaimed(task, user, reason) end)
  end

  @doc """
  Tells the assignee of `task`, the row as it was before the release, that
  `owner`, its board's owner, released their claim. Only the assignee is told;
  the metadata says who released it in kind, and there is no body.
  """
  @spec task_released_by_owner(Task.t(), %{id: integer()}) :: :ok
  def task_released_by_owner(%Task{} = task, owner) do
    safely(:task_unclaimed, task, fn -> emit_task_released_by_owner(task, owner) end)
  end

  @doc """
  Notifies `user` that their membership of `board` changed: they were
  `:added`, their access changed (`:access_changed`), or they were
  `:removed`.

  Nothing is sent when the `:actor` option is the affected user, or while
  paid plans are enforced and `board` is not paid (a removal notice carries
  no `board_id`, so `notify/3` cannot check it). Options:

    * `:actor` — the user who made the change (`nil` for a system change);
    * `:access` — the access level after an add or an access change;
    * `:tokens_revoked` — how many of the user's API tokens for the board
      the change revoked (a count only, never the tokens);
    * `:membership_id` and `:stamp` — the membership row's id and the
      timestamp used in the dedupe key.

  A removal notice is stored without a `board_id`, so it stays visible
  after the membership is gone, and names only the board.
  """
  @spec board_access_changed(Board.t(), %{id: integer()}, board_access_change(), keyword()) ::
          :ok
  def board_access_changed(%Board{} = board, %{id: _} = user, change, opts \\ [])
      when change in @board_access_changes do
    safely(:board_access_changed, board, fn ->
      emit_board_access_changed(board, user, change, opts)
    end)
  end

  @doc """
  Notifies `target`'s owner that its delivery status became `:at_risk` or
  `:missed`, as recorded by the target-status sweeper at `changed_at`.

  The notification names the target and its date only, never its goals, and
  links to the target page. Nothing is sent for a target without an owner.
  """
  @spec target_status_changed(DeliveryTarget.t(), :at_risk | :missed, DateTime.t()) :: :ok
  def target_status_changed(%DeliveryTarget{owner_id: owner_id} = target, status, changed_at)
      when status in [:at_risk, :missed] and is_integer(owner_id) do
    safely(:target_status_changed, target, fn ->
      emit_target_status_changed(target, status, changed_at)
    end)
  end

  def target_status_changed(%DeliveryTarget{}, _status, _changed_at), do: :ok

  @doc """
  Notifies `program`'s owner that its status became `:at_risk` or `:missed`,
  as recorded by the status sweeper at `changed_at`.

  The notification names the program and its date only, never its targets
  or goals, and links to the program page. Nothing is sent for a program
  without an owner.
  """
  @spec program_status_changed(Program.t(), :at_risk | :missed, DateTime.t()) :: :ok
  def program_status_changed(%Program{owner_id: owner_id} = program, status, changed_at)
      when status in [:at_risk, :missed] and is_integer(owner_id) do
    safely(:program_status_changed, program, fn ->
      emit_program_status_changed(program, status, changed_at)
    end)
  end

  def program_status_changed(%Program{}, _status, _changed_at), do: :ok

  @doc """
  Notifies a goal's creator and assignee that the goal reached Done. Does
  nothing unless the goal is actually completed.
  """
  @spec goal_completed(Task.t()) :: :ok
  def goal_completed(%Task{type: :goal, status: :completed, completed_at: %DateTime{}} = goal) do
    safely(:goal_completed, goal, fn -> emit_goal_completed(goal) end)
  end

  def goal_completed(%Task{}), do: :ok

  @doc """
  Enqueues `Kanban.Notifications.GoalCompletedWorker` for a completed goal.
  Safe inside a transaction: the job commits or rolls back with the move and
  only notifies once the move has committed.
  """
  @spec goal_completed_after_commit(Task.t()) :: :ok
  def goal_completed_after_commit(%Task{type: :goal, status: :completed, id: id} = goal) do
    safely(:goal_completed, goal, fn ->
      %{goal_id: id}
      |> GoalCompletedWorker.new()
      |> Oban.insert()
    end)
  end

  def goal_completed_after_commit(%Task{}), do: :ok

  @doc """
  Notifies a goal's creator and assignee that its after_goal hook failed,
  once per failure streak. Only the exit code and duration are included —
  never the hook's output, which is unreviewed agent-machine text.

  The followers of the agent that finished the goal are told too, once for the
  same streak, unless they got the goal's own notification
  (`Kanban.Notifications.FollowEvents.agent_goal_hook_failed/3`).
  """
  @spec after_goal_failed(Task.t(), map()) :: :ok
  def after_goal_failed(%Task{} = goal, attempt) when is_map(attempt) do
    streak_start = AfterGoalAttempt.streak_start(goal.after_goal_attempts)
    dedupe_key = "after_goal_failed:#{goal.id}:#{streak_start}"

    safely(:after_goal_failed, goal, fn ->
      emit_after_goal_failed(goal, attempt, dedupe_key)
    end)

    # Second, as it leaves out whoever the first one told.
    FollowEvents.agent_goal_hook_failed(goal, streak_start, dedupe_key)
  end

  @doc "See `Kanban.Notifications.FollowEvents.agent_hook_failed/2`."
  defdelegate agent_hook_failed(task, outcome), to: FollowEvents

  @doc "See `Kanban.Notifications.FollowEvents.agent_silent/1`."
  defdelegate agent_silent(task), to: FollowEvents

  @doc "See `Kanban.Notifications.FollowEvents.agent_waiting/2`."
  defdelegate agent_waiting(task_id, started_at), to: FollowEvents

  @doc "See `Kanban.Notifications.FollowEvents.agent_task_completed/1`."
  defdelegate agent_task_completed(task), to: FollowEvents

  @doc """
  Returns the users with owner or modify access to the board.
  """
  @spec write_access_members(pos_integer()) :: [Kanban.Accounts.User.t()]
  def write_access_members(board_id) do
    %Board{id: board_id}
    |> Boards.list_board_users()
    |> Enum.filter(&(&1.access in @write_access))
    |> Enum.map(& &1.user)
  end

  defp emit_review_requested(task) do
    board_id = board_id_for(task)
    recipients = write_access_members(board_id)

    # The submission's own time, which always moves on, and not `updated_at`,
    # which two submissions within one second share.
    asked_at = task.review_requested_at || task.updated_at
    dedupe_key = "review_requested:#{task.id}:#{unix(asked_at)}"

    attrs =
      task
      |> attrs(board_id, "/review", dedupe_key)
      |> Map.put(:metadata, submission(task))

    Notifications.notify(:review_requested, recipients, attrs)
  end

  # Which submission this is about, so that a push sent late still names it and
  # not a newer one.
  defp submission(%Task{review_requested_at: %DateTime{} = at}),
    do: %{"review_requested_at" => DateTime.to_iso8601(at)}

  defp submission(_task), do: %{}

  defp emit_task_assigned(%Task{assigned_to_id: nil}, _actor), do: :ok
  defp emit_task_assigned(%Task{assigned_to_id: id}, %{id: id}), do: :ok

  defp emit_task_assigned(%Task{assigned_to_id: assignee_id} = task, _actor) do
    board_id = board_id_for(task)
    url_path = "/boards/#{board_id}/tasks/#{task.id}/edit"
    dedupe_key = "task_assigned:#{task.id}:#{assignee_id}:#{unix(task.updated_at)}"

    Notifications.notify(
      :task_assigned,
      [%{id: assignee_id}],
      attrs(task, board_id, url_path, dedupe_key)
    )
  end

  defp emit_claim_expired(task) do
    board_id = board_id_for(task)
    dedupe_key = "claim_expired:#{task.id}:#{unix(task.claim_expires_at)}"

    Notifications.notify(
      :claim_expired,
      [%{id: task.assigned_to_id}],
      attrs(task, board_id, task_path(board_id, task), dedupe_key)
    )
  end

  defp emit_task_reviewed(task, reviewer) do
    case review_recipient(task, reviewer) do
      nil -> :ok
      recipient_id -> notify_task_reviewed(task, reviewer, recipient_id)
    end
  end

  defp notify_task_reviewed(task, reviewer, recipient_id) do
    board_id = board_id_for(task)
    outcome = outcome(task.review_status)
    dedupe_key = "task_reviewed:#{task.id}:#{unix(task.reviewed_at)}:#{outcome}"

    attrs =
      task
      |> attrs(board_id, task_path(board_id, task), dedupe_key)
      |> Map.merge(%{
        body: review_body(task),
        actor_name: actor_name(reviewer),
        metadata: %{"outcome" => outcome}
      })

    Notifications.notify(:task_reviewed, [%{id: recipient_id}], attrs)
  end

  # The completer, else the assignee — never the reviewer, and no further
  # fallback when the reviewer is the one who would be told.
  defp review_recipient(task, %{id: reviewer_id}) do
    case task.completed_by_id || task.assigned_to_id do
      ^reviewer_id -> nil
      id -> id
    end
  end

  defp outcome(:approved), do: "approved"
  defp outcome(:changes_requested), do: "changes_requested"

  defp review_body(%Task{review_status: :changes_requested, review_notes: notes}),
    do: body_text(notes)

  defp review_body(_task), do: nil

  defp emit_task_unclaimed(task, user, reason) do
    attrs =
      task
      |> unclaim_attrs(user)
      |> Map.put(:body, body_text(reason))

    Notifications.notify(:task_unclaimed, id_recipients([user.id, task.created_by_id]), attrs)
  end

  defp emit_task_released_by_owner(task, owner) do
    attrs =
      task
      |> unclaim_attrs(owner)
      |> Map.put(:metadata, %{"released_by_owner" => true})

    Notifications.notify(:task_unclaimed, id_recipients([task.assigned_to_id]), attrs)
  end

  # One key per claim, whichever way it was released. Claims made in the same
  # second share it (see the moduledoc).
  defp unclaim_attrs(task, actor) do
    board_id = board_id_for(task)
    dedupe_key = "task_unclaimed:#{task.id}:#{unix(claim_stamp(task))}"

    task
    |> attrs(board_id, task_path(board_id, task), dedupe_key)
    |> Map.put(:actor_name, actor_name(actor))
  end

  defp claim_stamp(%Task{claimed_at: nil, updated_at: updated_at}), do: updated_at
  defp claim_stamp(%Task{claimed_at: claimed_at}), do: claimed_at

  # Free text is stored as plain text (the inbox and email escape it),
  # trimmed and truncated; blank or non-string text stores no body. The cut
  # counts code points, not graphemes: one grapheme can carry any number of
  # combining marks, so a grapheme count would not bound the stored size.
  # Text with a NUL byte or invalid UTF-8 (which the body column cannot hold)
  # also stores no body, so the notification is still sent (D383). The
  # unclaim entry points refuse such a reason before it gets here.
  defp body_text(text) when is_binary(text) do
    if ChangesetText.storable?(text), do: trimmed_body(text), else: nil
  end

  defp body_text(_text), do: nil

  defp trimmed_body(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> truncate_codepoints(trimmed, @body_max)
    end
  end

  defp truncate_codepoints(text, max) do
    text
    |> String.codepoints()
    |> Enum.take(max)
    |> Enum.join()
  end

  # Never falls back to the email address.
  defp actor_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp actor_name(_user), do: nil

  # The board id is passed so a stale preloaded workspace cannot unlock it.
  defp emit_board_access_changed(board, %{id: user_id}, change, opts) do
    case Keyword.get(opts, :actor) do
      %{id: ^user_id} ->
        :ok

      actor ->
        if Plans.board_unlocked?(board.id),
          do: notify_board_access_changed(board, user_id, change, actor, opts),
          else: :ok
    end
  end

  defp notify_board_access_changed(board, user_id, change, actor, opts) do
    access = Keyword.get(opts, :access)

    attrs =
      board
      |> board_location(change)
      |> Map.merge(%{
        title: clip_title(board.name),
        actor_name: actor_name(actor),
        metadata: access_metadata(change, access, Keyword.get(opts, :tokens_revoked)),
        dedupe_key: board_access_key(board, user_id, change, access, opts)
      })

    Notifications.notify(:board_access_changed, [%{id: user_id}], attrs)
  end

  defp board_access_key(board, user_id, change, access, opts) do
    stamp = Keyword.get(opts, :stamp) || DateTime.utc_now()
    membership_id = Keyword.get(opts, :membership_id)

    "board_access_changed:#{board.id}:#{user_id}:#{membership_id}:#{change}:#{access}:#{unix_us(stamp)}"
  end

  # A removed user is no longer a member, so the notice carries no board_id
  # (which would hide it) and links to the board list, not the board.
  defp board_location(_board, :removed), do: %{board_id: nil, url_path: "/boards"}
  defp board_location(board, _change), do: %{board_id: board.id, url_path: "/boards/#{board.id}"}

  defp access_metadata(change, access, revoked) do
    %{"change" => Atom.to_string(change), "tokens_revoked" => revoked_count(revoked)}
    |> put_access(access)
  end

  defp revoked_count(count) when is_integer(count) and count > 0, do: count
  defp revoked_count(_count), do: 0

  defp put_access(metadata, access) when access in [:owner, :modify, :read_only],
    do: Map.put(metadata, "access", Atom.to_string(access))

  defp put_access(metadata, _access), do: metadata

  # Board-less: a target spans boards, and its owner may not be a member of
  # any of them. The status is worded (and translated) at display time.
  defp emit_target_status_changed(target, status, changed_at) do
    Notifications.notify(:target_status_changed, [%{id: target.owner_id}], %{
      title: clip_title(target.name),
      url_path: "/targets/#{target.id}",
      board_id: nil,
      metadata: %{
        "status" => Atom.to_string(status),
        "target_date" => Date.to_iso8601(target.target_date)
      },
      dedupe_key: "target_status:#{target.id}:#{status}:#{unix(changed_at)}"
    })
  end

  # Board-less like a target: a program spans targets on many boards.
  defp emit_program_status_changed(program, status, changed_at) do
    Notifications.notify(:program_status_changed, [%{id: program.owner_id}], %{
      title: clip_title(program.name),
      url_path: "/programs/#{program.id}",
      board_id: nil,
      metadata: %{
        "status" => Atom.to_string(status),
        "target_date" => Date.to_iso8601(program.target_date)
      },
      dedupe_key: "program_status:#{program.id}:#{status}:#{unix(changed_at)}"
    })
  end

  defp emit_goal_completed(goal) do
    board_id = board_id_for(goal)
    recipients = goal_recipients(goal)
    dedupe_key = "goal_completed:#{goal.id}:#{unix(goal.completed_at)}"

    Notifications.notify(
      :goal_completed,
      recipients,
      attrs(goal, board_id, task_path(board_id, goal), dedupe_key)
    )
  end

  defp emit_after_goal_failed(goal, attempt, dedupe_key) do
    board_id = board_id_for(goal)
    recipients = goal_recipients(goal)

    attrs =
      goal
      |> attrs(board_id, task_path(board_id, goal), dedupe_key)
      |> Map.merge(failure_details(attempt))

    Notifications.notify(:after_goal_failed, recipients, attrs)
  end

  defp goal_recipients(goal), do: id_recipients([goal.created_by_id, goal.assigned_to_id])

  # Only the numeric exit code and duration — never the hook's output. They
  # are stored as metadata; the inbox and email render (and translate) the
  # "Exit code …" line from it at display time.
  defp failure_details(%{"exit_code" => exit_code} = attempt) when is_integer(exit_code) do
    case Map.get(attempt, "duration_ms") do
      duration when is_integer(duration) ->
        %{metadata: %{"exit_code" => exit_code, "duration_ms" => duration}}

      _missing ->
        %{metadata: %{"exit_code" => exit_code}}
    end
  end

  defp failure_details(_attempt), do: %{}
end
