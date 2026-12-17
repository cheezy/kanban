defmodule KanbanWeb.API.TaskJSON do
  alias Kanban.Hooks.Environment
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.Task
  alias KanbanWeb.API.ErrorDocs
  alias KanbanWeb.API.LockedTaskFields
  alias KanbanWeb.API.SkillsVersion
  alias KanbanWeb.API.TaskAttachmentJSON
  alias KanbanWeb.API.TaskNestedJSON

  @doc """
  Task list view. Under `response_view=slim` (W2057) each row is the canonical
  compact summary instead of the full `data/1` render — a board-wide list of fat
  task objects is the largest response this API produces, and almost none of it
  is read when the caller is listing rather than reading.

  Clause order is load-bearing, for the same reason spelled out for `ack/1`
  below: `render/3` merges `conn.assigns`, so the assigns map always carries
  `conn`, `current_board` and friends, and the bare clause would match a
  `:slim`-carrying map just as happily. The slim clause must therefore come
  first. The bare clause is the fallthrough rather than an explicit `:full`
  match, mirroring `TaskController.view_for/1`: anything unrecognised resolves
  to full, because a fat response is a better failure than a crash.

  In paginated mode (W2224) the controller also assigns `page_meta`, and the
  response gains a `meta` block of `next_cursor` and `limit`. Those two
  clauses come before the legacy pair for the same merged-assigns reason; the
  legacy path never assigns `page_meta`, so its body stays byte-identical.
  """
  def index(%{tasks: tasks, response_view: :slim, page_meta: meta}) do
    %{data: Enum.map(tasks, &render_task_summary/1), meta: meta}
  end

  def index(%{tasks: tasks, page_meta: meta}) do
    %{data: for(task <- tasks, do: data(task)), meta: meta}
  end

  def index(%{tasks: tasks, response_view: :slim}) do
    %{data: Enum.map(tasks, &render_task_summary/1)}
  end

  def index(%{tasks: tasks}) do
    %{data: for(task <- tasks, do: data(task))}
  end

  @doc """
  Single-task view.

  Under a `fields` projection (W2076) the task renders as `id` and
  `identifier` plus exactly the requested allow-listed fields — the
  controller only ever threads a `fields` assign that
  `KanbanWeb.API.TaskFieldsProjection.resolve/1` validated, and never
  alongside `response_view` (the two parameters are mutually exclusive at
  the controller boundary).

  Under `response_view=slim` (W2074) the task renders as the same canonical
  compact summary the index and tree endpoints serve, because the full
  render — `review_report` included — is tens of KB and the single most
  expensive artifact a dispatcher session reads.

  Clause order is load-bearing for the same reason spelled out on `index/1`:
  the bare `%{task: task}` clause would match a `fields`- or
  `:slim`-carrying assigns map just as happily, so those clauses must come
  first. The `hook`/`hooks` clauses serve claim/complete responses, which
  never thread `response_view` or `fields`.

  `data.attachments` (W2516) appears only where `TaskActions` threads an
  `attachments` assign: the full show and the claim, over REST and MCP.
  """
  def show(%{task: task, fields: fields}) when is_list(fields) do
    %{data: task |> projectable_data() |> Map.take(fields)}
  end

  # (W2093) Slim carries the skills-version keys at the envelope root, exactly
  # as the full view does: the token-conscious agents most likely to adopt slim
  # are the population that sends skills_version on every next call, and
  # dropping the keys silently severed the operators' only in-band force-update
  # channel. The 11-key data summary is untouched; the fields= projection stays
  # deliberately data-only (it is the surgical read).
  def show(%{task: task, response_view: :slim} = assigns) do
    %{data: render_task_summary(task)}
    |> maybe_add_skills_version(assigns)
  end

  def show(%{task: task, hook: hook} = assigns) do
    %{data: data(task), hook: hook}
    |> maybe_add_claim_id(task)
    |> maybe_add_attachments(assigns)
    |> maybe_add_skills_version(assigns)
  end

  def show(%{task: task, hooks: hooks} = assigns) do
    %{data: data(task), hooks: hooks}
    |> maybe_add_skills_version(assigns)
  end

  # W2214: comment_count rides at the envelope root, and only when the caller
  # threads it (TaskActions.get_task/3, i.e. the full GET /api/tasks/:id and
  # MCP stride_get_task), so data/1 — shared by index, tree, claim and
  # complete — and the slim and fields views are untouched.
  def show(%{task: task} = assigns) do
    %{data: data(task)}
    |> maybe_add_attachments(assigns)
    |> maybe_add_skills_version(assigns)
    |> maybe_add_comment_count(assigns)
    |> maybe_add_discarded(assigns)
    |> maybe_echo_upload(assigns)
    |> LockedTaskFields.put_warnings(assigns)
  end

  # W2988: PUT /api/tasks/:id/changed_files echoes the diff the caller just
  # uploaded, taken from its own request rather than the task, so the upload
  # can be confirmed on a task not yet in Review without a stored diff being
  # served outside review.
  defp maybe_echo_upload(%{data: data} = body, %{uploaded_changed_files: files})
       when is_list(files),
       do: %{body | data: Map.put(data, :changed_files, files)}

  defp maybe_echo_upload(body, _assigns), do: body

  # W2985: PUT /api/tasks/:id/changed_files on a needs_review=false task stores
  # nothing; the flag rides at the envelope root, next to data, and only on
  # that response, so every other caller of show/1 and ack/1 is unchanged.
  defp maybe_add_discarded(body, %{discarded: true}), do: Map.put(body, :discarded, true)
  defp maybe_add_discarded(body, _assigns), do: body

  # W3169: the claim response names its claim (the TaskClaim row) at the
  # envelope root, next to hook. Only a claim sets the task's virtual claim_id,
  # so no other response gains the key.
  defp maybe_add_claim_id(body, %Task{claim_id: claim_id}) when is_integer(claim_id),
    do: Map.put(body, :claim_id, claim_id)

  defp maybe_add_claim_id(body, _task), do: body

  defp maybe_add_comment_count(body, %{comment_count: count}) when is_integer(count),
    do: Map.put(body, :comment_count, count)

  defp maybe_add_comment_count(body, _assigns), do: body

  # W2516: inside data, unlike comment_count; TaskActions decided visibility.
  defp maybe_add_attachments(%{data: data} = body, %{attachments: attachments})
       when is_list(attachments),
       do: %{
         body
         | data: Map.put(data, :attachments, TaskAttachmentJSON.attachments(attachments))
       }

  defp maybe_add_attachments(body, _assigns), do: body

  @doc """
  Task tree view. Under `response_view=slim` (W2057) the children render as
  compact summaries, but the root `task` keeps its full render in both views and
  `counts` is passed through untouched.

  That asymmetry is deliberate, and is the thing most likely to be "harmonised"
  away by a later reader: `/dependencies` and `/dependents` render the summary
  shape for their subject task as well as for their list — unconditionally, with
  no view gate at all — but `/tree` is the one response where the caller reads
  the goal's own planning fields — `why`, `what`, `acceptance_criteria`,
  `key_files` — alongside its children. The caller asked for that specific task
  and needs its detail; the children are navigational. Slimming the root would
  take away the detail the request was made for.

  Clause order is load-bearing here for the same reason as `index/1` above.
  """
  def tree(%{tree: tree, response_view: :slim}) do
    %{
      data: %{
        task: data(tree.task),
        children: Enum.map(tree.children, &render_task_summary/1),
        counts: tree.counts
      }
    }
  end

  def tree(%{tree: tree}) do
    %{
      data: %{
        task: data(tree.task),
        children: Enum.map(tree.children, &data/1),
        counts: tree.counts
      }
    }
  end

  @doc """
  Compact after_goal status view. Deliberately minimal — no `reviewer_result`
  or other large fields — so the response is never subject to output truncation.
  """
  def after_goal_status(%{goal: nil}) do
    %{after_goal_armed: false, goal_id: nil, goal_identifier: nil, env: %{}}
  end

  def after_goal_status(%{goal: %Task{} = goal, board: board}) do
    %{
      after_goal_armed: true,
      goal_id: goal.id,
      goal_identifier: goal.identifier,
      env: after_goal_env(goal, board)
    }
  end

  @doc """
  Acknowledgement view for `PUT /api/tasks/:id/changed_files`, selected only by
  an explicit `response_view=slim`.

  Deliberately minimal, for the same reason as `after_goal_status/1`: the whole
  point of that endpoint is to *receive* a diff, and the default `show/1` view
  echoes the very same diff straight back — up to 500 lines per file — into the
  caller's context, where an agent then re-sends it on every later request.
  Nothing reads the echo, so the slim view acknowledges the write with the
  task's identity and status fields and omits `changed_files` entirely.

  This changes only the echo, never the storage: the field is still persisted,
  and `GET /api/tasks/:id` still serves it in full.

  W2059 reuses this same view for `PATCH /api/tasks/:id/complete`, where the
  echoed payload (`reviewer_result` with its 25 `project_checks`, plus
  `explorer_result`, `review_report` and `workflow_steps`) is large enough to
  push the response past the harness truncation threshold — cutting the JSON
  mid-string so `after_goal` detection silently fails and the goal-completion
  push never fires. That is the root cause `D118` and `D119` work around.

  The `hooks`-bearing clause below exists because that endpoint MUST keep its
  envelope: `stride-hook.sh` reads `.hooks[].name`, `.hooks[].env` and, as the
  `GOAL_ID` fallback, `.data.parent_id`. Rendering the bare clause there would
  match (Elixir map patterns match subsets) and silently drop `hooks` and the
  skills-version keys — reintroducing the exact silent failure this change
  removes. The bare clause is deliberately left envelope-free for the
  changed_files endpoint, which passes no `hooks` and no `skills_version`.
  """
  def ack(%{task: %Task{} = task, hook: hook} = assigns) do
    %{data: ack_data(task), hook: hook}
    |> maybe_add_skills_version(assigns)
  end

  def ack(%{task: %Task{} = task, hooks: hooks} = assigns) do
    %{data: ack_data(task), hooks: hooks}
    |> maybe_add_skills_version(assigns)
  end

  def ack(%{task: %Task{} = task} = assigns) do
    maybe_add_discarded(%{data: ack_data(task)}, assigns)
  end

  @doc """
  Back-compatible alias for `ack/1`, kept because the view was introduced under
  this name by W2056 and is still referenced by name in its tests.
  """
  def changed_files_ack(assigns), do: ack(assigns)

  @doc """
  Canonical compact summary shape for a single task.

  It is rendered byte-for-byte by `GET /api/tasks/:id/dependencies` (both the
  subject task and every node of the dependency tree), `GET
  /api/tasks/:id/dependents` and the slim views, and with `column_id` added
  (`render_child_summary/1`) by the `child_tasks` entries of goal creation
  (single `POST /api/tasks` and `POST /api/tasks/batch`), so widening it
  widens all of them at once. It is deliberately narrower than `data/1`:
  anything added here is exposed on endpoints that were only ever meant to
  return a compact row.

  Unlike the other public functions in this module it is **not** a Phoenix
  template: it takes a task, not an assigns map, and is called directly rather
  than through `render/3`. `KanbanWeb.API.TaskController.render_task_summary/1`
  delegates here so that `KanbanWeb.API.BatchGoalCreation`, which calls it by
  that name, keeps resolving unchanged.

  (W2092) `type`, `parent_id`, and `claim_expires_at` are deliberate additions:
  they are the workflow-critical state the 11-step agent loop reads (goal
  detection, goal completion, claim-expiry monitoring) that agents previously
  could not get from any summary row. `needs_review` and `review_status` are
  just as deliberately **omitted**: the W2058 review-field presence guard keeps
  every review-scoped field out of the summary shape, and the sanctioned path
  for those two is the `fields=` projection (both are allow-listed below —
  `fields=status,needs_review` is the documented review-gate read), or a full
  fetch on a server predating W2076.
  """
  def render_task_summary(task) do
    %{
      id: task.id,
      identifier: task.identifier,
      title: task.title,
      type: task.type,
      status: task.status,
      priority: task.priority,
      complexity: task.complexity,
      dependencies: task.dependencies || [],
      created_by_agent: task.created_by_agent,
      parent_id: task.parent_id,
      claim_expires_at: task.claim_expires_at
    }
  end

  @doc """
  A `child_tasks` entry of goal creation (single `POST /api/tasks` and
  `POST /api/tasks/batch`): `render_task_summary/1` plus the child's
  `column_id`, so the caller learns where each new child landed without a
  second request (decided 2026-10-21). Only these entries carry it: the
  summary itself stays narrow, because the slim list and show views render it
  for every row.
  """
  def render_child_summary(task) do
    task |> render_task_summary() |> Map.put(:column_id, task.column_id)
  end

  @projectable_field_names ~w(id identifier title type status priority complexity
                              dependencies created_by_agent parent_id
                              claim_expires_at needs_review
                              review_status review_notes review_report
                              workflow_steps explorer_result reviewer_result
                              reviewed_at reviewed_by_id completed_at
                              completed_by_id completed_by_agent
                              completion_summary completion_notes
                              actual_complexity actual_files_changed
                              labels key_files)

  @doc """
  The `fields` projection allow-list (W2076): the single source of truth
  `KanbanWeb.API.TaskFieldsProjection.resolve/1` validates against.

  A deliberate literal, never derived from the Task schema — deriving it
  would silently expose future fields, and this list is the security
  boundary for the projection: only names already served by the full show
  response may appear here.

  `attachments` (W2516) is deliberately absent, so `fields=attachments` keeps
  the unknown-field 422: it is a plan-gated association, not scalar task
  state, and the fields path applies no plan gate, so it is never projected.
  """
  def projectable_field_names, do: @projectable_field_names

  # The renderer behind the fields projection: a string-keyed map covering
  # exactly @projectable_field_names, each value the same expression data/1
  # uses — except dependencies, which takes render_task_summary/1's
  # `|| []` normalisation so the summary-11 subset of a projection stays
  # byte-identical to response_view=slim. Like data/1 above, it is one flat
  # literal map — ABC size counts its 29 field reads, but there is no logic
  # to extract. `labels` (W2239) joined once the full show began serving it,
  # and renders through the same TaskNestedJSON.labels/1 data/1 uses;
  # `key_files` (D503) likewise renders through TaskNestedJSON.key_files/1.
  # credo:disable-for-next-line Credo.Check.Refactor.ABCSize
  defp projectable_data(%Task{} = task) do
    %{
      "id" => task.id,
      "identifier" => task.identifier,
      "title" => task.title,
      "type" => task.type,
      "status" => task.status,
      "priority" => task.priority,
      "complexity" => task.complexity,
      "dependencies" => task.dependencies || [],
      "created_by_agent" => task.created_by_agent,
      "parent_id" => task.parent_id,
      "claim_expires_at" => task.claim_expires_at,
      "needs_review" => task.needs_review,
      "review_status" => task.review_status,
      "review_notes" => task.review_notes,
      "review_report" => task.review_report,
      "workflow_steps" => task.workflow_steps,
      "explorer_result" => task.explorer_result,
      "reviewer_result" => task.reviewer_result,
      "reviewed_at" => task.reviewed_at,
      "reviewed_by_id" => task.reviewed_by_id,
      "completed_at" => task.completed_at,
      "completed_by_id" => task.completed_by_id,
      "completed_by_agent" => task.completed_by_agent,
      "completion_summary" => task.completion_summary,
      "completion_notes" => task.completion_notes,
      "actual_complexity" => task.actual_complexity,
      "actual_files_changed" => task.actual_files_changed,
      "labels" => TaskNestedJSON.labels(task),
      "key_files" => TaskNestedJSON.key_files(task)
    }
  end

  defp ack_data(%Task{} = task) do
    %{
      id: task.id,
      identifier: task.identifier,
      title: task.title,
      status: task.status,
      parent_id: task.parent_id,
      needs_review: task.needs_review,
      review_status: task.review_status,
      complexity: task.complexity,
      priority: task.priority
    }
  end

  # The GOAL_* env block the after_goal hook exports (mirrors the keys the
  # plugin's export_after_goal_env reads: GOAL_ID/GOAL_IDENTIFIER/GOAL_TITLE/
  # GOAL_DESCRIPTION), plus BOARD_* and HOOK_NAME. Values are strings — the hook
  # sources them into a shell env.
  defp after_goal_env(goal, board) do
    goal
    |> Environment.goal_env_vars()
    |> Map.merge(%{
      "BOARD_ID" => to_string(board.id),
      "BOARD_NAME" => board.name,
      "HOOK_NAME" => "after_goal"
    })
  end

  # credo:disable-for-next-line Credo.Check.Refactor.ABCSize
  defp data(%Task{} = task) do
    %{
      id: task.id,
      title: task.title,
      description: task.description,
      acceptance_criteria: task.acceptance_criteria,
      position: task.position,
      type: task.type,
      priority: task.priority,
      identifier: task.identifier,
      column_id: task.column_id,
      assigned_to_id: task.assigned_to_id,
      parent_id: task.parent_id,
      complexity: task.complexity,
      estimated_files: task.estimated_files,
      why: task.why,
      what: task.what,
      where_context: task.where_context,
      patterns_to_follow: task.patterns_to_follow,
      database_changes: task.database_changes,
      validation_rules: task.validation_rules,
      telemetry_event: task.telemetry_event,
      metrics_to_track: task.metrics_to_track,
      logging_requirements: task.logging_requirements,
      error_user_message: task.error_user_message,
      error_on_failure: task.error_on_failure,
      key_files: TaskNestedJSON.key_files(task),
      verification_steps: TaskNestedJSON.verification_steps(task),
      behaviour_test_matrix: TaskNestedJSON.behaviour_test_matrix(task),
      labels: TaskNestedJSON.labels(task),
      technology_requirements: task.technology_requirements,
      pitfalls: task.pitfalls,
      out_of_scope: task.out_of_scope,
      security_considerations: task.security_considerations,
      testing_strategy: task.testing_strategy,
      integration_points: task.integration_points,
      technical_details: task.technical_details,
      created_by_id: task.created_by_id,
      created_by_agent: task.created_by_agent,
      completed_at: task.completed_at,
      completed_by_id: task.completed_by_id,
      completed_by_agent: task.completed_by_agent,
      completion_summary: task.completion_summary,
      completion_notes: task.completion_notes,
      dependencies: task.dependencies,
      status: task.status,
      claimed_at: task.claimed_at,
      claim_expires_at: task.claim_expires_at,
      required_capabilities: task.required_capabilities,
      actual_complexity: task.actual_complexity,
      actual_files_changed: task.actual_files_changed,
      changed_files: ChangedFilesRetention.servable_changed_files(task),
      time_spent_minutes: task.time_spent_minutes,
      human_task: task.human_task,
      needs_review: task.needs_review,
      review_status: task.review_status,
      review_notes: task.review_notes,
      review_report: task.review_report,
      workflow_steps: task.workflow_steps,
      explorer_result: task.explorer_result,
      reviewer_result: task.reviewer_result,
      reviewed_at: task.reviewed_at,
      reviewed_by_id: task.reviewed_by_id,
      inserted_at: task.inserted_at,
      updated_at: task.updated_at
    }
  end

  # The directive fires only when the reported version is STRICTLY OLDER than
  # this server's (D267). It used to fire on anything not byte-equal to the
  # constant, which meant a NEWER version -- a plugin shipping ahead of the
  # server, or a server rollback -- and a merely whitespace-padded current one
  # were both told "Your local skills are outdated", and `/plugin update` could
  # never make either byte-equal. The directive was unsatisfiable, so any
  # automation gating on its absence stalled.
  #
  # `nil` and `""` stay exempt exactly as before; SkillsVersion.stale?/2 returns
  # false for both, so the exemption is now expressed once, in the comparison,
  # rather than as clauses here. The directive's SHAPE is unchanged -- only when
  # it fires. `your_version` still echoes what the caller sent, untrimmed, so
  # the response shows them the value they actually transmitted.
  defp maybe_add_skills_version(response, assigns) do
    current = KanbanWeb.API.AgentJSON.skills_version()
    response = Map.put(response, :current_skills_version, current)
    reported = assigns[:agent_skills_version]

    if SkillsVersion.stale?(reported, current) do
      Map.put(response, :skills_update_required, %{
        current_version: current,
        your_version: reported,
        action: "Run /plugin update stride to get the latest skills",
        reason: "Your local skills are outdated."
      })
    else
      response
    end
  end

  def error(%{changeset: changeset}) do
    errors = Ecto.Changeset.traverse_errors(changeset, &translate_changeset_error/1)

    # Add documentation links for fields with errors
    documentation = ErrorDocs.get_docs(:validation_error, fields: Map.keys(errors))

    %{
      errors: errors,
      documentation: documentation
    }
  end

  defp translate_changeset_error({msg, opts}) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", stringify_error_value(value))
    end)
  end

  defp stringify_error_value(value) when is_binary(value) or is_number(value) or is_atom(value),
    do: to_string(value)

  defp stringify_error_value(value), do: inspect(value)
end
