defmodule Kanban.Imports.Rewrite.Draft do
  @moduledoc """
  Validates a draft an agent submits for one epic's rewrite
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 6A.8, 10.7, 16.6
  and 16A.4), without writing anything. A draft is untrusted input from an
  agent: it is checked in full here, and only a person's sign-off writes it.

  `validate/2` takes the rewrite and the decoded request body, with string
  keys:

    * `"bundle_sha256"`, the hash of the bundle the draft was written from;
    * `"send_back_note_sha256"`, the SHA-256 of the Send back note the draft
      was written with, when there was one;
    * `"goals"`, the goal-and-tasks shape of `POST /api/tasks/batch` for one
      goal: a list holding exactly one goal, whose `"tasks"` are the draft's
      tasks. A task's `"dependencies"` are indexes into that list;
    * `"coverage_map"`, the section 16A.4 map: `"tasks"` (each with its
      `"task_index"`, the `"covers"` it cites by Jira `"key"` and source
      `"ids"`, and the `"files"` it takes), `"dropped"` and
      `"files_not_needed"`;
    * `"download_results"`, one entry per file in the manifest, each with its
      `"file_id"` and its `"result"`: `downloaded`, `skipped` (by a cap),
      `failed` or `not_fetched` (**Rewrite without files**).

  Other keys, such as the reviewer's findings and the agent's name, are left
  to the caller, but count toward the size cap and are scanned for
  credentials like everything else.

  The checks run in this order, and the first refusal wins:

    1. `{:error, :draft_too_large}`: more than 200 tasks, or more than
       2 MiB of JSON. Checked first, because fetching the bundle again cannot
       fix it, and it bounds the cost of every later check.
    2. `{:error, :stale_bundle}`: the draft names a hash that is not the
       rewrite's current `bundle_sha256`.
    3. `{:error, :stale_note}`: the rewrite holds a note from Send back, and
       the draft's `"send_back_note_sha256"` is not that note's hash
       (`Kanban.Imports.Rewrite.answers_note?/2`).
    4. `{:error, {:invalid_draft, errors}}`, every error found, in this order:
       the hash and the goals shape; any credential-shaped string or key
       anywhere in the body (`Kanban.Imports.Rewrite.Draft.Credentials`); the
       shape of the download results; the goal through
       `Kanban.Tasks.Task.api_create_changeset/2`; each task through the
       two-level hierarchy rule and the same changeset; the shape of the
       coverage map (`Kanban.Imports.Rewrite.Draft.Shape`); the index
       dependencies (out of range, self, not an index); and the cycles, found within
       the draft's own dependencies together with those its Jira *blocks*
       links add at sign-off (`Kanban.Imports.Rewrite.Draft.Graph`), because a
       changeset checks cycles only for a task that already has an id.

  For a split epic (`goal_id` set) the goal already exists, so the draft's
  goal fields are ignored and only its tasks are taken. They are still
  scanned for credentials.

  Each error is `%{index: task_index | nil, field: path, message: message}`.
  `field` is a JSON path such as `goals[0].tasks[2].verification_steps[0].step_type`,
  built from fixed names, schema fields, list positions and, in a credential
  error, the plain lowercase map keys on the way to the value (any other key,
  or one that is itself credential-shaped, is written `[key]`). `message` is
  fixed text: a changeset message that would quote the draft (an unknown
  capability, or the keys of a map field with a wrong value) is replaced with
  a fixed one, and any message that is still credential-shaped becomes
  `is invalid`. So no credential in the draft reaches an error.

  The coverage map is checked for shape and range only. Whether it covers the
  bundle is the coverage check of section 6A.6
  (`Kanban.Imports.Rewrite.Coverage`), and what the agent says it covered is
  never trusted here: the map is used only to place the Jira links on tasks.

  The draft returned is the sanitised one: the keys Stride sets when it
  writes a task (`identifier`, `position`, `column_id`, `parent_id`,
  `created_by_id`, `created_by_agent`) are dropped from the goal and from
  every task, and the goal's `type` is `goal`, so sign-off writes only what
  was validated.

  Draft is a pure function: it reads no row and writes none.
  """

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Draft.Credentials
  alias Kanban.Imports.Rewrite.Draft.Graph
  alias Kanban.Imports.Rewrite.Draft.Shape
  alias Kanban.Tasks.CredentialShapes
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.Task.HierarchyValidations
  alias Kanban.Tasks.TaskType

  @max_tasks 200
  @max_bytes 2 * 1024 * 1024

  # Set by Stride when the draft is written, never taken from the agent.
  @server_keys ~w(identifier position column_id parent_id created_by_id created_by_agent)

  @typedoc "One validation error. `index` is the task's index, or nil."
  @type error :: %{index: non_neg_integer() | nil, field: String.t(), message: String.t()}

  @typedoc """
  A valid draft: the goal (nil for a split epic, whose goal exists), the task
  maps in index order, the coverage map, the download results, the bundle
  hash, and the `{dependent, blocker}` task index pairs the Jira *blocks*
  links add at sign-off.
  """
  @type t :: %__MODULE__{
          goal: map() | nil,
          tasks: [map()],
          coverage_map: map(),
          download_results: [map()],
          bundle_sha256: String.t(),
          jira_dependencies: [{non_neg_integer(), non_neg_integer()}]
        }

  defstruct [
    :goal,
    :bundle_sha256,
    tasks: [],
    coverage_map: %{},
    download_results: [],
    jira_dependencies: []
  ]

  @doc """
  The most tasks a draft may hold.

      iex> Kanban.Imports.Rewrite.Draft.max_tasks()
      200
  """
  @spec max_tasks() :: pos_integer()
  def max_tasks, do: @max_tasks

  @doc """
  The most bytes of JSON a draft may take.

      iex> Kanban.Imports.Rewrite.Draft.max_bytes()
      2_097_152
  """
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  Validates `params`, the decoded draft, against `rewrite`. Writes nothing.

  Returns `{:ok, draft}`, or `{:error, reason}` where `reason` is
  `:draft_too_large`, `:stale_bundle`, `:stale_note` or
  `{:invalid_draft, errors}`; see the moduledoc for the order.
  """
  @spec validate(Rewrite.t(), map()) ::
          {:ok, t()}
          | {:error, :draft_too_large | :stale_bundle | :stale_note | {:invalid_draft, [error()]}}
  def validate(%Rewrite{} = rewrite, params) when is_map(params) do
    with :ok <- check_size(params),
         :ok <- check_hash(rewrite, params),
         :ok <- check_note(rewrite, params) do
      check_draft(rewrite, params)
    end
  end

  # -- size and hash -------------------------------------------------------------

  defp check_size(params) do
    cond do
      task_count(params) > @max_tasks -> {:error, :draft_too_large}
      encoded_size(params) > @max_bytes -> {:error, :draft_too_large}
      true -> :ok
    end
  end

  # Every goal's tasks count, so two goals cannot hold twice the cap.
  defp task_count(%{"goals" => goals}) when is_list(goals),
    do: Enum.reduce(goals, 0, &(&2 + goal_task_count(&1)))

  defp task_count(_params), do: 0

  defp goal_task_count(%{"tasks" => tasks}) when is_list(tasks), do: length(tasks)
  defp goal_task_count(_goal), do: 0

  defp encoded_size(params), do: params |> Jason.encode_to_iodata!() |> IO.iodata_length()

  # A missing hash is not stale: it is reported with the other errors.
  defp check_hash(%Rewrite{bundle_sha256: current}, %{"bundle_sha256" => hash})
       when is_binary(hash) do
    if hash == current, do: :ok, else: {:error, :stale_bundle}
  end

  defp check_hash(_rewrite, _params), do: :ok

  defp check_note(rewrite, params) do
    if Rewrite.answers_note?(rewrite, params["send_back_note_sha256"]),
      do: :ok,
      else: {:error, :stale_note}
  end

  # -- the draft -----------------------------------------------------------------

  defp check_draft(rewrite, params) do
    {goal, tasks, shape_errors} = goal_and_tasks(params)
    {coverage_errors, jira_edges} = coverage_and_links(rewrite, params, tasks, shape_errors)

    [
      body_errors(params, shape_errors),
      goal_and_task_errors(rewrite, goal, tasks),
      coverage_errors,
      graph_errors(tasks, jira_edges)
    ]
    |> Enum.concat()
    |> result(fn -> draft(rewrite, params, goal, tasks, jira_edges) end)
  end

  defp goal_and_task_errors(rewrite, goal, tasks),
    do: goal_errors(rewrite, goal) ++ task_errors(tasks)

  # The coverage map's errors, and the Jira edges it places.
  defp coverage_and_links(rewrite, params, tasks, shape_errors) do
    coverage_errors = coverage_errors(params, tasks, shape_errors)
    {coverage_errors, jira_edges(rewrite, params, tasks, shape_errors, coverage_errors)}
  end

  defp result([], build_draft), do: {:ok, build_draft.()}
  defp result(errors, _build_draft), do: {:error, {:invalid_draft, errors}}

  # The checks of the body as a whole: the hash is named, the goals have their
  # shape, no string is credential-shaped, and each file has a result.
  defp body_errors(params, shape_errors) do
    Enum.concat([
      hash_errors(params),
      shape_errors,
      Credentials.errors(params),
      Shape.download_errors(params["download_results"])
    ])
  end

  # A task index is checked against the tasks only when they are usable.
  defp coverage_errors(params, tasks, []),
    do: Shape.coverage_errors(params["coverage_map"], length(tasks))

  defp coverage_errors(params, _tasks, _shape_errors),
    do: Shape.coverage_errors(params["coverage_map"], nil)

  # The index dependencies' own errors, then the cycles the valid ones make
  # with the Jira links.
  defp graph_errors(tasks, jira_edges) do
    task_count = length(tasks)
    {draft_edges, dependency_errors} = Graph.dependencies(tasks)
    dependency_errors ++ Graph.cycle_errors(task_count, draft_edges, jira_edges)
  end

  defp draft(%Rewrite{goal_id: goal_id}, params, goal, tasks, jira_edges) do
    %__MODULE__{
      goal: if(is_nil(goal_id), do: sanitised_goal(goal)),
      tasks: Enum.map(tasks, &sanitised_task/1),
      coverage_map: params["coverage_map"],
      download_results: params["download_results"],
      bundle_sha256: params["bundle_sha256"],
      jira_dependencies: jira_edges
    }
  end

  # What sign-off may write: the validated fields, never a server-set key.
  defp sanitised_goal(goal),
    do: goal |> Map.drop(["tasks" | @server_keys]) |> Map.put("type", "goal")

  defp sanitised_task(task), do: Map.drop(task, ["tasks" | @server_keys])

  # The Jira links are placed on tasks through the coverage map, so they are
  # read only when the goals and the map are both well formed, and only for
  # the draft's own task indexes.
  defp jira_edges(%Rewrite{bundle_json: bundle_json}, params, tasks, [], []) do
    task_count = length(tasks)
    Graph.jira_edges(bundle_json, params["coverage_map"], task_count)
  end

  defp jira_edges(_rewrite, _params, _tasks, _shape_errors, _coverage_errors), do: []

  defp hash_errors(%{"bundle_sha256" => hash}) when is_binary(hash), do: []

  defp hash_errors(_params),
    do: [
      error(
        nil,
        "bundle_sha256",
        "is required: the hash of the bundle the draft was written from"
      )
    ]

  defp goal_and_tasks(%{"goals" => [goal]}) when is_map(goal) do
    case Map.get(goal, "tasks") do
      [_ | _] = tasks -> {goal, tasks, []}
      _tasks -> {goal, [], [error(nil, "goals[0].tasks", "must be a list of at least one task")]}
    end
  end

  defp goal_and_tasks(_params),
    do: {nil, [], [error(nil, "goals", "must be a list holding exactly one goal")]}

  # -- the goal ------------------------------------------------------------------

  # A split epic's goal exists, so its fields are ignored.
  defp goal_errors(%Rewrite{goal_id: goal_id}, _goal) when not is_nil(goal_id), do: []
  defp goal_errors(_rewrite, nil), do: []

  defp goal_errors(_rewrite, goal) do
    attrs =
      goal
      |> Map.drop(["tasks", "dependencies" | @server_keys])
      |> Map.merge(%{"position" => 1, "type" => "goal"})

    goal_dependency_errors(goal) ++
      label_errors(goal, "goals[0]", nil) ++
      changeset_errors(attrs, "goals[0]", nil)
  end

  defp goal_dependency_errors(goal) do
    case Map.get(goal, "dependencies") do
      empty when empty in [nil, []] ->
        []

      _deps ->
        [
          error(
            nil,
            "goals[0].dependencies",
            "must be empty: a rewritten goal depends on no task"
          )
        ]
    end
  end

  # -- the tasks -----------------------------------------------------------------

  defp task_errors(tasks) do
    tasks
    |> Enum.with_index()
    |> Enum.flat_map(fn {task, index} -> one_task_errors(task, index) end)
  end

  defp one_task_errors(task, index) when is_map(task) do
    path = task_path(index)

    attrs =
      task
      |> Map.drop(["tasks", "dependencies" | @server_keys])
      |> TaskType.blank_to_nil()
      |> Map.put("position", index + 1)

    hierarchy_errors(task, index) ++
      label_errors(task, path, index) ++
      changeset_errors(attrs, path, index)
  end

  defp one_task_errors(_task, index), do: [error(index, task_path(index), "must be an object")]

  defp hierarchy_errors(task, index) do
    case HierarchyValidations.child_task_error([task]) do
      nil -> []
      {_position, field, message} -> [error(index, "#{task_path(index)}.#{field}", message)]
    end
  end

  # Labels are names, resolved against the board at sign-off.
  defp label_errors(attrs, path, index) do
    case Map.get(attrs, "labels") do
      nil ->
        []

      labels when is_list(labels) ->
        if Enum.all?(labels, &is_binary/1),
          do: [],
          else: [error(index, "#{path}.labels", "must be a list of label names")]

      _labels ->
        [error(index, "#{path}.labels", "must be a list of label names")]
    end
  end

  # Builds the changeset only, so nothing can be inserted.
  defp changeset_errors(attrs, path, index) do
    %Task{}
    |> Task.api_create_changeset(attrs)
    |> Ecto.Changeset.traverse_errors(&interpolate/1)
    |> flatten(path)
    |> Enum.map(fn {field, message} -> error(index, field, fixed_message(message)) end)
  end

  # Two task validators quote the input they refuse
  # (`Kanban.Tasks.Task.Capabilities` and the string-map check in
  # `Kanban.Tasks.Task.MapFieldValidations`). Their messages are replaced with
  # fixed text, and any other message that is credential-shaped is too, so a
  # draft's text never comes back in an error.
  defp fixed_message("invalid capabilit" <> _rest), do: "must list only known capabilities"

  defp fixed_message("all values must be strings or arrays of strings" <> _rest),
    do: "all values must be strings or arrays of strings"

  defp fixed_message(message) do
    if CredentialShapes.match?(message), do: "is invalid", else: message
  end

  defp interpolate({message, opts}) do
    Enum.reduce(opts, message, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> interpolation(value) end)
    end)
  end

  defp interpolation(value) when is_binary(value) or is_number(value) or is_atom(value),
    do: to_string(value)

  defp interpolation(value), do: inspect(value)

  # traverse_errors nests an embed's errors: a map per field, a list per
  # embedded row.
  defp flatten(errors, path) when is_map(errors) do
    errors
    |> Enum.sort_by(fn {field, _value} -> to_string(field) end)
    |> Enum.flat_map(fn {field, value} -> flatten(value, "#{path}.#{field}") end)
  end

  defp flatten(values, path) when is_list(values) do
    if Enum.all?(values, &is_binary/1) do
      Enum.map(values, &{path, &1})
    else
      values
      |> Enum.with_index()
      |> Enum.flat_map(fn {value, position} -> flatten(value, "#{path}[#{position}]") end)
    end
  end

  defp task_path(index), do: "goals[0].tasks[#{index}]"

  defp error(index, field, message), do: %{index: index, field: field, message: message}
end
