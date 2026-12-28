defmodule KanbanWeb.API.TaskParamFilter do
  @moduledoc """
  Mass-assignment protection for the task API.

  Extracted from `KanbanWeb.API.TaskController` (W1443). Strips server-controlled
  and workflow-only fields that an API client may not set directly on create or
  update, detects forbidden cross-column moves, and emits the monitored
  mass-assignment audit log lines. These are security controls — the forbidden
  field lists, the column-change fail-closed detection, and the audit log
  message strings must stay byte-identical.

  The functions are conn-free: filters are pure `params -> {safe, rejected}`
  transforms, `column_change_attempted?/2` is a pure predicate, and the
  `log_*_mass_assignment` functions take primitive actor/field values so the
  controller keeps its own telemetry emission and response assembly.

  The *text* of an update refusal lives here too (`forbidden_update_message/1`),
  beside the forbidden-field list it explains — the message's job is to name
  which endpoint does write the field, so it drifts into inaccuracy the moment
  it is maintained apart from the list. The controller still owns the HTTP
  shape: status code, `ErrorDocs` wiring and JSON rendering.
  """

  require Logger

  # String keys an API client may NOT mass-assign on POST /api/tasks (or
  # /api/tasks/batch). status defaults to :open via the schema, identifier and
  # position are generated server-side, and the workflow/audit fields can only
  # be set by the dedicated workflow endpoints.
  #
  # created_by_id is forbidden although the changeset casts it: the server sets
  # it after this filter, to the token's user on a goal or single task
  # (`TaskCreation.build_task_params_with_creator/4`) and to the goal's creator
  # on a child task (`Kanban.Tasks.GoalCreation`, D591). created_by_agent is not
  # in this list, because a client may name the agent: on a goal, a single task
  # or a child, the name it sends is kept (D137).
  #
  # parent_id is forbidden here even though the changeset casts it: a parent
  # link is only ever a goal id the server found itself, either the new goal's
  # (GoalCreation.prepare_child_task_attrs/5) or the one it resolved on the
  # token's board from parent_goal (Kanban.Tasks.ParentGoal, W3311). That is why
  # parent_goal, an identifier and not an id, is allowed through here. A
  # client-supplied parent_id would otherwise link the new task under a goal on
  # another board (cross-board IDOR) and, via assignment inheritance, copy that
  # goal's assigned_to_id — an indirect write of the forbidden assigned_to_id
  # field (D153).
  @forbidden_api_create_fields ~w(
    status
    identifier
    position
    claimed_at
    claim_expires_at
    claimed_by_agent
    last_signal_at
    user_wait_kind
    user_wait_started_at
    completed_at
    completed_by_id
    completed_by_agent
    completion_summary
    completion_notes
    actual_complexity
    actual_files_changed
    time_spent_minutes
    review_status
    review_notes
    review_report
    reviewed_by_id
    reviewed_at
    review_requested_at
    returned_to_doing_at
    completion_reported_at
    completion_announced_at
    workflow_steps
    explorer_result
    reviewer_result
    archived_at
    assigned_to_id
    parent_id
    created_by_id
  )

  # String keys (since params arrive from JSON as strings) that an API client
  # may NOT mass-assign via PATCH /api/tasks/:id. These flow through the
  # dedicated workflow endpoints (claim/complete/mark_reviewed) instead.
  # Defense in depth: the controller filters and logs; Task.api_update_changeset/2
  # also enforces the allow-list at the changeset layer.
  #
  # (D227) This list must stay the exact complement of what
  # `Task.api_update_changeset/2` casts — otherwise a field on NEITHER list is
  # silently discarded with a 200, which is the defect D227 removed for the
  # fields that were already here. `changed_files`, `after_goal_*`, `archive_*`,
  # `target_id` and `duplicate_of_id` were exactly that: real schema fields, on
  # no list, dropped uncast, reported as success. `changed_files` was the sharp
  # one — D227's own report is about a completion note that made a false claim
  # ABOUT `changed_files`, so it is the field a correcting agent reaches for
  # first. `task_controller_test.exs` derives the two sets from the schema and
  # fails if any field falls into the gap again. `parent_goal` is the one entry
  # that is not a schema field: POST /api/tasks accepts it, so a PATCH naming it
  # is an attempt to reparent the task and is refused rather than ignored.
  @forbidden_api_update_fields ~w(
    status
    identifier
    parent_id
    column_id
    position
    assigned_to_id
    claimed_at
    claim_expires_at
    claimed_by_agent
    last_signal_at
    user_wait_kind
    user_wait_started_at
    completed_at
    completed_by_id
    completed_by_agent
    completion_summary
    completion_notes
    actual_complexity
    actual_files_changed
    time_spent_minutes
    review_status
    review_notes
    review_report
    reviewed_by_id
    reviewed_at
    review_requested_at
    returned_to_doing_at
    completion_reported_at
    completion_announced_at
    workflow_steps
    explorer_result
    reviewer_result
    created_by_id
    created_by_agent
    created_via
    archived_at
    changed_files
    after_goal_status
    after_goal_result
    after_goal_attempts
    archive_reason
    archive_note
    archived_by_id
    target_id
    duplicate_of_id
    parent_goal
  )

  @doc """
  The fields an API client may not mass-assign via `PATCH /api/tasks/:id`.

  Exposed so tests can enumerate the list rather than restate it — a hand-copied
  copy drifts the moment a field is added here, and the symptom is a caller
  being told, inaccurately, where to go instead. See
  `forbidden_update_message/1`, which partitions this list in place.
  """
  def forbidden_api_update_fields, do: @forbidden_api_update_fields

  @doc """
  The fields an API client may not set via `POST /api/tasks`.

  Exposed, like `forbidden_api_update_fields/0`, so tests can enumerate the
  list rather than restate it — `docs/TASK-WRITING-GUIDE.md` names every one,
  and its test fails when the two drift.
  """
  def forbidden_api_create_fields, do: @forbidden_api_create_fields

  # (D227) The rejection message for a refused PATCH. Its whole job is to tell a
  # caller where the field IS written, so a reason naming the wrong endpoint is
  # worse than a vague one — it sends them somewhere that rejects them again for
  # a different reason. The partition lives here, beside the list it partitions,
  # so the two cannot drift apart.
  #
  # `assigned_to_id` sits with the claim fields because the claim endpoint
  # writes it alongside `claimed_at`/`claim_expires_at`. `review_report` sits
  # with the completion fields because the COMPLETION changeset casts it
  # (`AgentWorkflow.Completion.reported_changeset/2`) — despite the name, `mark_reviewed`
  # does not write it. `review_requested_at` is stamped by the completion
  # changeset too (and by a board drag into Review), as is
  # `completion_reported_at`, never by a caller. `completion_announced_at` is
  # stamped just before the followers are told: by the completion, or when a
  # person finishes a task whose agent completed it but never reached Done.
  # `claimed_by_agent` sits with the claim fields because the claim endpoint
  # writes it (W3168). `last_signal_at` is deliberately NOT here yet: the claim
  # sets it, but the signal workflow that keeps it current does not exist, so
  # it takes the catch-all reason until that workflow names its own endpoint.
  # `returned_to_doing_at` takes it too: a board drag stamps it as well as a
  # review that asks for changes.
  @claim_and_completion_update_fields ~w(
    status assigned_to_id claimed_at claim_expires_at claimed_by_agent completed_at
    completed_by_id completed_by_agent completion_summary completion_notes
    actual_complexity actual_files_changed time_spent_minutes review_report
    workflow_steps explorer_result reviewer_result review_requested_at
    completion_reported_at completion_announced_at
  )

  # The verdict itself has NO API writer. `mark_reviewed/2` refuses with
  # `:review_not_performed` when `review_status` is nil, so naming it here would
  # be the exact mistake this partition exists to avoid: a human records the
  # verdict in the board UI review form.
  @review_verdict_update_fields ~w(review_status review_notes)

  # Attribution, unlike the verdict, IS stamped by the workflow —
  # `AgentWorkflow.Review`'s `move_to_done` and `move_to_doing` write
  # `reviewed_by_id`, and the board UI form writes both.
  @review_attribution_update_fields ~w(reviewed_at reviewed_by_id)

  # Fields with a dedicated write endpoint of their own. Named individually
  # because "server-managed" would be useless here: the caller has somewhere
  # specific to go, and these are the fields agents actually try to send.
  @dedicated_endpoint_update_fields %{
    "changed_files" => "PUT /api/tasks/:id/changed_files, its sole writer",
    "after_goal_status" => "PATCH /api/tasks/:id/after_goal",
    "after_goal_result" => "PATCH /api/tasks/:id/after_goal",
    "after_goal_attempts" => "PATCH /api/tasks/:id/after_goal",
    "user_wait_kind" => "POST /api/tasks/:id/activity",
    "user_wait_started_at" => "POST /api/tasks/:id/activity"
  }

  @doc """
  Explains why `field` cannot be set through `PATCH /api/tasks/:id`.

  The remainder of the forbidden list — `identifier`, `parent_id`, `position`,
  `created_by_*`, `archived_at` — is deliberately NOT restated: it falls to the
  catch-all clause, so a field added to `@forbidden_api_update_fields` acquires
  the honest vague reason rather than a confidently wrong one. The controller
  test PATCHes every member of the list and pins the reason each receives, so a
  new field cannot reach the catch-all unnoticed.
  """
  def forbidden_update_message(field) do
    "#{field} cannot be changed via PATCH /api/tasks/:id — #{forbidden_update_reason(field)}. " <>
      "The request was rejected in full and no field was changed."
  end

  defp forbidden_update_reason(field) when field in @claim_and_completion_update_fields do
    "it is written by the claim and complete workflow endpoints"
  end

  defp forbidden_update_reason(field) when field in @review_verdict_update_fields do
    "it is the review verdict, recorded by a human reviewing the task in the board UI; " <>
      "there is no API route that sets it"
  end

  defp forbidden_update_reason(field) when field in @review_attribution_update_fields do
    "it is review attribution, stamped by the server when a review is recorded"
  end

  defp forbidden_update_reason(field)
       when is_map_key(@dedicated_endpoint_update_fields, field) do
    "it has its own endpoint: #{@dedicated_endpoint_update_fields[field]}"
  end

  defp forbidden_update_reason("parent_goal") do
    "it is only accepted by POST /api/tasks, when a task is created; " <>
      "a task cannot be moved to another goal through the API"
  end

  defp forbidden_update_reason(_field) do
    "it is server-managed; it is set at creation or by a dedicated action"
  end

  @doc """
  True when `task_params` attempts to move the task to a different column (or
  carries an unparseable `column_id`, which is treated as an attempt — fail
  closed). Column moves must go through the workflow endpoints.
  """
  def column_change_attempted?(%{"column_id" => new_id}, task) do
    case parse_id(new_id) do
      {:ok, int_id} -> int_id != task.column_id
      :error -> true
    end
  end

  def column_change_attempted?(_task_params, _task), do: false

  @doc """
  Splits `task_params` into the safe subset (allowed fields only) and the list
  of forbidden update-field names that were present in the original payload.
  Always also strips `column_id` (column moves happen via the workflow
  endpoints, and the upstream `column_change_attempted?/2` check has already
  produced 403 for substantive column changes).
  """
  def filter_forbidden_update_fields(task_params) do
    rejected = Enum.filter(@forbidden_api_update_fields, &Map.has_key?(task_params, &1))
    safe_params = Map.drop(task_params, @forbidden_api_update_fields)
    {safe_params, rejected}
  end

  @doc """
  Strips the create-path forbidden fields and returns `{safe_params, rejected}`.
  Unlike the update filter, this keeps `column_id` (the create flow legitimately
  honors it after `verify_column_ownership`). Non-map input passes through.
  """
  def filter_forbidden_create_fields(task_params) when is_map(task_params) do
    rejected = Enum.filter(@forbidden_api_create_fields, &Map.has_key?(task_params, &1))
    safe_params = Map.drop(task_params, @forbidden_api_create_fields)
    {safe_params, rejected}
  end

  def filter_forbidden_create_fields(other), do: {other, []}

  @doc """
  Filters a list of child task maps (from `POST /api/tasks` with `tasks: [...]`
  or `POST /api/tasks/batch`). Returns the cleaned list plus a deduplicated list
  of any forbidden field names that appeared across children.
  """
  def filter_child_tasks(child_tasks) when is_list(child_tasks) do
    {safe_children, rejected_lists} =
      Enum.map_reduce(child_tasks, [], fn child, acc ->
        {safe, rejected} = filter_forbidden_create_fields(child)
        {safe, acc ++ rejected}
      end)

    {safe_children, Enum.uniq(rejected_lists)}
  end

  def filter_child_tasks(other), do: {other, []}

  @doc """
  The id of the authenticated API user on `conn`, or `nil` when there is none.
  The actor id both mass-assignment audit log lines carry.
  """
  def actor_user_id(conn), do: conn.assigns[:current_user] && conn.assigns.current_user.id

  @doc """
  Emits the monitored update-path mass-assignment audit log line. No-op when no
  forbidden field was rejected. The controller emits the companion telemetry
  event separately.
  """
  def log_update_mass_assignment(_task_id, [], _actor_user_id), do: :ok

  def log_update_mass_assignment(task_id, rejected_fields, actor_user_id) do
    Logger.info("API mass-assignment attempt rejected",
      task_id: task_id,
      rejected_fields: field_names(rejected_fields),
      actor_user_id: actor_user_id
    )
  end

  @doc """
  Emits the monitored create-path mass-assignment audit log line. No-op when no
  forbidden field was rejected on the goal or any child. The controller emits
  the companion telemetry event separately.
  """
  def log_create_mass_assignment([], [], _actor_user_id), do: :ok

  def log_create_mass_assignment(goal_fields, child_fields, actor_user_id) do
    Logger.info("API mass-assignment attempt rejected on create",
      rejected_fields: field_names(goal_fields ++ child_fields),
      actor_user_id: actor_user_id
    )
  end

  # As text, because Logger's formatter leaves a list out of the line (D591).
  # Names from the lists above only, never a value the client sent.
  defp field_names(fields), do: fields |> Enum.uniq() |> Enum.join(",")

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int_id, ""} -> {:ok, int_id}
      _ -> :error
    end
  end

  defp parse_id(_), do: :error
end
