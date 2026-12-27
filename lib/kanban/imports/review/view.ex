defmodule Kanban.Imports.Review.View do
  @moduledoc """
  What the Rewrite page (`KanbanWeb.ImportLive.Rewrite`) shows of one rewrite
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.6 and 6A.7), built
  from the stored bundle, draft and coverage by `build/2`. A pure function:
  it reads no row and writes none.

  The view holds the draft's goal and tasks with every agent-facing field in
  the order `fields/0` gives (and any other key the agent sent, after them),
  each Jira issue of the bundle with its text, the tasks that cite it and
  whether it was ticked as reviewed, the coverage report with the person's
  own marks applied (`uncovered/2`), the computed warnings, those about files
  worked out again (`Kanban.Imports.Rewrite.CitedFiles.refresh/5`), the
  reviewer's findings as the agent reported them, and the Jira assignees.

  The person's marks live in the rewrite's `coverage` under `"review"`
  (`review/1`): the Jira keys ticked as reviewed (`"ticks"`), the keys and
  source ids marked dropped with a reason (`"dropped"`) and the indexes of
  the tasks left out of the draft (`"left_out"`). A redraft replaces the
  whole `coverage`, so the marks belong to one draft version.

  Every string here is untrusted Jira or agent text: it is kept as a string,
  compared and shown escaped, never turned into an atom.
  """

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.CitedFiles
  alias Kanban.Imports.Rewrite.KeptDraft

  # The agent-facing fields of a task, in the order the page shows them:
  # the Task API fields (`Kanban.Tasks.Task` api changesets) and its embeds.
  @fields ~w(
    description why what where_context acceptance_criteria
    verification_steps testing_strategy key_files patterns_to_follow pitfalls
    out_of_scope security_considerations behaviour_test_matrix
    technical_details database_changes validation_rules integration_points
    technology_requirements required_capabilities telemetry_event
    metrics_to_track logging_requirements error_user_message error_on_failure
    dependencies estimated_files complexity type priority needs_review
    human_task
  )

  # Shown on the card itself rather than in the field list.
  @card_only ~w(title)

  @empty_review %{"ticks" => [], "dropped" => [], "left_out" => []}

  # The coverage report's lists of maps, shown as stored.
  @report_lists [:covered, :dropped_without_reason, :merges, :splits]

  @command ~r/^\s*(\$ |mix |npm |npx |yarn |git |curl |wget |bash |sh |zsh |make |docker |cd |rm |sudo |psql |node |python3? |ruby |go |cargo |chmod |cat |echo |export |ssh |scp )/m

  @typedoc "One agent-facing field of a task: its API name and its value."
  @type field :: {String.t(), term()}

  @typedoc "The person's marks on one draft version."
  @type review :: %{String.t() => list()}

  @typedoc """
  A task (or the goal, `index` nil) of the draft. `missing` has the keys it
  was written from that the bundle does not have (`KeptDraft`).
  """
  @type task_view :: %{
          index: non_neg_integer() | nil,
          task: map(),
          fields: [field()],
          covers: [map()],
          missing: [String.t()],
          left_out?: boolean(),
          findings: [map()],
          aimed?: boolean()
        }

  @typedoc "A Jira issue of the bundle."
  @type issue_view :: %{
          key: String.t() | nil,
          title: String.t() | nil,
          type: String.t() | nil,
          status: String.t() | nil,
          assignee: String.t() | nil,
          description: [map()],
          comments: [map()],
          truncated?: boolean(),
          citing: [non_neg_integer()],
          ticked?: boolean(),
          uncovered?: boolean(),
          dropped: [map()]
        }

  @type t :: %{
          rewrite: Rewrite.t(),
          status: Rewrite.status(),
          board: map() | nil,
          name: map(),
          drafted_by_agent: String.t() | nil,
          drafted_with: String.t() | nil,
          drafted_at: DateTime.t() | nil,
          send_back_note: String.t() | nil,
          goal: task_view() | nil,
          tasks: [task_view()],
          issues: [issue_view()],
          held_out: [String.t()],
          assignees: [%{name: String.t() | nil, keys: [String.t()]}],
          not_started: [String.t()],
          coverage: map(),
          findings: map() | nil,
          review: review(),
          ticked: non_neg_integer(),
          waiting_files: [map()]
        }

  @doc "The agent-facing task fields, in the order the page shows them."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc """
  Whether the view's draft can be signed off as it stands: the rewrite is
  `drafted`, every Jira issue is ticked as reviewed, nothing is left
  uncovered once the person's marks are applied, and at least one task is
  kept. It decides only whether the page offers **Sign off**: the sign-off
  itself checks all of it again (`Kanban.Imports.Rewrite.Writer`).
  """
  @spec signable?(t() | map()) :: boolean()
  def signable?(%{
        status: :drafted,
        issues: issues,
        tasks: [_ | _] = tasks,
        coverage: %{uncovered: %{"keys" => [], "ids" => []}}
      }),
      do: Enum.all?(issues, & &1.ticked?) and Enum.any?(tasks, &(not &1.left_out?))

  def signable?(_view), do: false

  @doc """
  The view of `rewrite` (with its board loaded) of `run`; see the moduledoc.
  The view's `rewrite` is `rewrite` with the run set and the bundle, draft
  and coverage cleared: it is what the page acts on, and carries the
  `draft_sha256` the person saw. `waiting_files` is empty here: the caller
  reads it (`Kanban.Imports.Rewrite.TaskFiles.waiting/1`).
  """
  @spec build(Rewrite.t(), Kanban.Imports.Run.t()) :: t()
  def build(%Rewrite{} = rewrite, run) do
    inputs = inputs(rewrite)

    rewrite
    |> header(run)
    |> Map.merge(draft_view(inputs))
    |> Map.merge(bundle_view(inputs))
  end

  defp inputs(%Rewrite{} = rewrite) do
    draft = map_or_empty(rewrite.draft)
    coverage = map_or_empty(rewrite.coverage)
    report = map_or_empty(coverage["report"])
    review = review(coverage)
    tasks = list(draft["tasks"])
    bundle = decode_bundle(rewrite.bundle_json)

    %{
      bundle: bundle,
      draft: draft,
      missing: KeptDraft.missing(rewrite, bundle),
      warnings:
        CitedFiles.refresh(report, coverage["coverage_map"], draft, bundle, review["left_out"]),
      report: report,
      review: review,
      tasks: tasks,
      findings: findings(coverage["reviewer_findings"]),
      uncovered: uncovered(report, review)
    }
  end

  defp header(%Rewrite{} = rewrite, run) do
    rewrite
    |> Map.take([:status, :drafted_by_agent, :drafted_with, :drafted_at, :send_back_note])
    |> Map.merge(%{
      rewrite: %{rewrite | run: run, bundle_json: nil, draft: nil, coverage: nil},
      board: loaded(rewrite.board),
      name: name(rewrite),
      waiting_files: []
    })
  end

  defp draft_view(%{review: review} = inputs) do
    %{
      goal: goal_view(inputs.draft["goal"], Map.get(inputs.missing, :goal, [])),
      tasks: task_views(inputs),
      coverage: coverage_view(inputs),
      findings: inputs.findings,
      review: review,
      ticked: length(review["ticks"])
    }
  end

  defp bundle_view(%{bundle: bundle} = inputs) do
    items = maps(bundle["items"])
    held_out = strings(bundle["held_out"])

    %{
      issues: Enum.map(items, &issue_view(&1, inputs)),
      held_out: held_out,
      assignees: assignees(items),
      not_started: items |> Enum.map(&string(&1["key"])) |> Kernel.++(held_out) |> Enum.uniq()
    }
  end

  @doc """
  The person's marks stored in `coverage`, each list empty when none is
  stored (or the stored value is not a list).
  """
  @spec review(map() | nil) :: review()
  def review(%{"review" => %{} = review}),
    do: Map.new(@empty_review, fn {name, empty} -> {name, list_or(review[name], empty)} end)

  def review(_coverage), do: @empty_review

  @doc """
  What is still uncovered once the person's marks are applied to the stored
  `report` (`Kanban.Imports.Rewrite.Coverage`, string keys), as
  `%{"keys" => keys, "ids" => [%{"key", "id"}]}`:

    * a key or source id cited only by tasks left out is uncovered again;
    * a key the person dropped is removed, with every one of its ids, and an
      id the person dropped is removed on its own.
  """
  @spec uncovered(map(), review()) :: %{String.t() => list()}
  def uncovered(report, review) when is_map(report) do
    base = map_or_empty(report["uncovered"])
    {keys, ids} = report["covered"] |> list() |> left_out_only(list(review["left_out"]))
    drops = person_drops(review)

    %{
      "keys" => uncovered_keys(base["keys"], keys, drops),
      "ids" => uncovered_ids(base["ids"], ids, drops)
    }
  end

  defp uncovered_keys(base, keys, drops), do: Enum.uniq(strings(base) ++ keys) -- drops.keys

  defp uncovered_ids(base, ids, drops),
    do: base |> maps() |> Kernel.++(ids) |> Enum.uniq() |> reject_dropped(drops)

  defp person_drops(review) do
    dropped = maps(review["dropped"])

    %{
      keys: for(%{"key" => key, "id" => nil} <- dropped, do: key),
      ids: for(%{"key" => key, "id" => id} <- dropped, is_binary(id), do: {key, id})
    }
  end

  defp reject_dropped(ids, drops),
    do: Enum.reject(ids, &(&1["key"] in drops.keys or {&1["key"], &1["id"]} in drops.ids))

  # The covered keys and ids whose citing tasks are all left out.
  defp left_out_only(_covered, []), do: {[], []}

  defp left_out_only(covered, left_out) do
    covered
    |> maps()
    |> Enum.map(&left_out_entry(&1, left_out))
    |> Enum.reduce({[], []}, fn {keys, ids}, {all_keys, all_ids} ->
      {all_keys ++ keys, all_ids ++ ids}
    end)
  end

  defp left_out_entry(entry, left_out) do
    key = string(entry["key"])
    ids = maps(entry["ids"])

    if all_left_out?(entry["task_indexes"], left_out),
      do: {[key], Enum.map(ids, &key_id(key, &1))},
      else: {[], for(id <- ids, all_left_out?(id["task_indexes"], left_out), do: key_id(key, id))}
  end

  defp all_left_out?(indexes, left_out),
    do: list(indexes) != [] and list(indexes) -- left_out == []

  defp key_id(key, %{"id" => id}), do: %{"key" => key, "id" => id}

  @doc """
  Whether `text` reads as a shell command, to highlight it: a line starting
  with a common command or a `$ ` prompt.
  """
  @spec command_line?(term()) :: boolean()
  def command_line?(text) when is_binary(text), do: Regex.match?(@command, text)
  def command_line?(_text), do: false

  @doc """
  The `{name, value}` pairs of a draft task map to show, in the order of
  `fields/0`, then any other key the agent sent, by name. `title` is shown
  on the card, and nil, blank and empty values are left out.
  """
  @spec task_fields(map()) :: [field()]
  def task_fields(task) when is_map(task) do
    task
    |> field_names()
    |> Enum.reject(&empty?(task[&1]))
    |> Enum.map(&{&1, task[&1]})
  end

  defp field_names(task) do
    other = task |> Map.keys() |> Enum.filter(&is_binary/1) |> Enum.sort()
    Enum.filter(@fields, &Map.has_key?(task, &1)) ++ ((other -- @fields) -- @card_only)
  end

  defp empty?(nil), do: true
  defp empty?(value) when is_binary(value), do: String.trim(value) == ""
  defp empty?(value) when is_list(value), do: value == []
  defp empty?(value) when is_map(value), do: map_size(value) == 0
  defp empty?(_value), do: false

  # -- the draft -----------------------------------------------------------------

  defp goal_view(%{} = goal, missing_epic),
    do: %{
      index: nil,
      task: goal,
      fields: task_fields(goal),
      covers: [],
      missing: missing_epic,
      left_out?: false,
      findings: [],
      aimed?: false
    }

  defp goal_view(_goal, _missing_epic), do: nil

  defp task_views(%{tasks: tasks} = inputs) do
    context = %{
      covers: covers_by_task(inputs.report),
      missing: inputs.missing,
      findings: finding_items(inputs.findings),
      left_out: inputs.review["left_out"]
    }

    tasks
    |> Enum.with_index()
    |> Enum.map(fn {task, index} -> task_view(map_or_empty(task), index, context) end)
  end

  defp task_view(task, index, context) do
    findings = Enum.filter(context.findings, &(&1["task_index"] == index))

    %{
      index: index,
      task: task,
      fields: task_fields(task),
      covers: Map.get(context.covers, index, []),
      missing: Map.get(context.missing, index, []),
      left_out?: index in context.left_out,
      findings: findings,
      aimed?: Enum.any?(findings, &(&1["kind"] == "instruction_aimed_at_agent"))
    }
  end

  # Task index => [%{"key" => key, "ids" => ids}], from the covered list.
  defp covers_by_task(report) do
    report["covered"]
    |> maps()
    |> Enum.flat_map(&entry_covers/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp entry_covers(entry) do
    ids = maps(entry["ids"])

    for index <- list(entry["task_indexes"]) do
      cited = for id <- ids, index in list(id["task_indexes"]), do: id["id"]
      {index, %{"key" => string(entry["key"]), "ids" => cited}}
    end
  end

  # -- the bundle ----------------------------------------------------------------

  defp issue_view(item, %{review: review, uncovered: uncovered} = inputs) do
    key = string(item["key"])

    item
    |> issue_text()
    |> Map.merge(%{
      key: key,
      citing: citing(inputs.report, key),
      ticked?: key in review["ticks"],
      uncovered?: uncovered?(uncovered, key),
      dropped: review["dropped"] |> maps() |> Enum.filter(&(&1["key"] == key))
    })
  end

  defp issue_text(item) do
    %{
      title: string(item["title"]),
      type: string(item["type"]),
      status: string(map_or_empty(item["status"])["name"]),
      assignee: string(item["assignee"]),
      description: maps(item["description"]),
      comments: maps(item["comments"]),
      truncated?: item["truncated"] == true
    }
  end

  defp uncovered?(uncovered, key),
    do: key in uncovered["keys"] or Enum.any?(uncovered["ids"], &(&1["key"] == key))

  defp citing(report, key) do
    case report["covered"] |> maps() |> Enum.find(&(&1["key"] == key)) do
      nil -> []
      entry -> list(entry["task_indexes"])
    end
  end

  # The assignees by display name (nil for unassigned, last), each with its
  # keys in the bundle's order.
  defp assignees(items) do
    items
    |> Enum.group_by(&string(&1["assignee"]), &string(&1["key"]))
    |> Enum.sort_by(&assignee_order/1)
    |> Enum.map(fn {name, keys} -> %{name: name, keys: keys} end)
  end

  defp assignee_order({name, _keys}), do: {is_nil(name), name}

  defp decode_bundle(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{} = bundle} -> bundle
      _invalid -> %{}
    end
  end

  defp decode_bundle(_json), do: %{}

  # -- coverage and findings -----------------------------------------------------

  defp coverage_view(%{report: report} = inputs) do
    @report_lists
    |> Map.new(&{&1, maps(report[Atom.to_string(&1)])})
    |> Map.merge(%{
      uncovered: inputs.uncovered,
      warnings: inputs.warnings,
      dropped: drops(inputs),
      unknown: map_or_empty(report["unknown"]),
      not_downloaded: not_downloaded(inputs.draft),
      file_names: CitedFiles.names(inputs.bundle)
    })
  end

  defp drops(%{report: report, review: review}),
    do: tagged(report["dropped"], "agent") ++ tagged(review["dropped"], "person")

  defp tagged(drops, by), do: drops |> maps() |> Enum.map(&Map.put(&1, "by", by))

  defp not_downloaded(draft),
    do: draft["download_results"] |> maps() |> Enum.reject(&(&1["result"] == "downloaded"))

  # The reviewer's findings as the agent reported them: `items` when they
  # have the plugin's shape, else the whole value as `raw` JSON text.
  defp findings(nil), do: nil

  defp findings(%{"findings" => items} = findings) when is_list(items) do
    if Enum.all?(items, &is_map/1),
      do: %{independent: boolean(findings["independent"]), items: items, raw: nil},
      else: raw_findings(findings)
  end

  defp findings(other), do: raw_findings(other)

  defp raw_findings(value),
    do: %{independent: nil, items: [], raw: Jason.encode!(value, pretty: true)}

  defp boolean(value) when is_boolean(value), do: value
  defp boolean(_value), do: nil

  defp finding_items(%{items: items}), do: items
  defp finding_items(_findings), do: []

  # -- helpers -------------------------------------------------------------------

  defp name(%Rewrite{group_key: "no_epic:" <> project} = rewrite),
    do: %{epic_key: nil, epic_title: nil, project: project, group_key: rewrite.group_key}

  defp name(%Rewrite{} = rewrite),
    do: %{
      epic_key: rewrite.epic_external_key,
      epic_title: nil,
      project: nil,
      group_key: rewrite.group_key
    }

  defp loaded(%Ecto.Association.NotLoaded{}), do: nil
  defp loaded(board), do: board

  defp map_or_empty(%{} = map) when not is_struct(map), do: map
  defp map_or_empty(_value), do: %{}

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp list_or(value, _empty) when is_list(value), do: value
  defp list_or(_value, empty), do: empty

  defp maps(value), do: value |> list() |> Enum.filter(&is_map/1)

  defp strings(value), do: value |> list() |> Enum.filter(&is_binary/1)

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil
end
