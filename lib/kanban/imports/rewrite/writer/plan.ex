defmodule Kanban.Imports.Rewrite.Writer.Plan do
  @moduledoc """
  What a sign-off of a drafted rewrite writes, worked out from the locked
  row before any board lock is taken (`Kanban.Imports.Rewrite.Writer`,
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7 and 16.4). A pure
  function: it reads no row and writes none.

  `build/1` refuses a draft that cannot be signed off yet:

    * `:uncovered`: coverage is computed again against the bundle stored now
      (`Kanban.Imports.Rewrite.Coverage.compute/3`), and with the person's
      marks applied (`Kanban.Imports.Review.View.uncovered/2`: drops, and
      tasks left out) some key or source id is still uncovered;
    * `:unticked`: an issue of the bundle is not ticked as reviewed;
    * `:nothing_to_write`: every task is left out;
    * `{:issues_gone, index}`: the bundle was built again since the draft was
      written (`stale`), and a kept task cites only issues it no longer
      holds, so the task would be written from nothing the person can read.
      It can be left out, or the draft sent back. `index` is `:goal` when
      the draft brings a goal and its epic is no longer there
      (`Kanban.Imports.Rewrite.KeptDraft.epic_gone?/2`): a goal cannot be
      left out, so the draft has to be sent back or discarded;
    * `{:invalid_task, index, changeset}`: a kept task depends on a task left
      out, or the dependencies, with the Jira *blocks* links between kept
      tasks, make a cycle. The rewrite stays `drafted` and the page shows
      the error on that task, so the person can leave it out too or send
      the draft back.

  Otherwise it returns the plan. Every task is named by its index in the
  draft, so a task left out needs no renumbering:

    * `goal`: the draft's goal attributes, nil for a split epic, whose goal
      exists;
    * `tasks`: `{index, attrs}` of every kept task, in draft order;
    * `dependencies`: each kept index to the kept indexes it waits on, the
      draft's own and those its Jira *blocks* links add
      (`Kanban.Imports.Rewrite.Draft.Graph.jira_edges/3`, placed only on kept
      tasks);
    * `labels`: each label once, `%{key, name}`, by
      `Kanban.Imports.Mapping.label_key/1`, the first name seen winning;
      `task_labels` maps `:goal` and each kept index to its label keys;
    * `links`: each kept index to the Jira issues it covers, as
      `%{external_id, external_key, covered_lines}`, one per issue, from the
      coverage map; a key that is not an issue of the bundle is skipped, and
      only source ids of that issue are kept;
    * `files`: each source file the agent downloaded to the draft indexes,
      a left-out one included, whose coverage entry cites it
      (`Kanban.Imports.Rewrite.CitedFiles`). A cited file it never
      downloaded is not here, so it is not copied; the coverage report flags
      it. `Kanban.Imports.Rewrite.TaskFiles.assign/3` drops the left-out
      indexes, and the ids, which are the agent's, that are not the
      rewrite's files;
    * `dropped`: the person's drops, for the audit row.

  Every string is untrusted agent or Jira text: compared, never turned
  into an atom.
  """

  alias Ecto.Changeset
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.CitedFiles
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Imports.Rewrite.Draft.Graph
  alias Kanban.Imports.Rewrite.KeptDraft
  alias Kanban.Tasks.Task

  @type index :: non_neg_integer()

  @type t :: %__MODULE__{
          goal: map() | nil,
          tasks: [{index(), map()}],
          dependencies: %{index() => [index()]},
          labels: [%{key: String.t(), name: String.t()}],
          task_labels: %{(index() | :goal) => [String.t()]},
          links: %{
            index() => [
              %{
                external_id: String.t() | nil,
                external_key: String.t(),
                covered_lines: [String.t()]
              }
            ]
          },
          files: %{integer() => [index()]},
          dropped: [map()]
        }

  defstruct goal: nil,
            tasks: [],
            dependencies: %{},
            labels: [],
            task_labels: %{},
            links: %{},
            files: %{},
            dropped: []

  @type refusal ::
          :uncovered
          | :unticked
          | :nothing_to_write
          | {:issues_gone, index() | :goal}
          | {:invalid_task, index(), Changeset.t()}

  @doc """
  The plan for signing off `rewrite`, the locked row; see the moduledoc.
  """
  @spec build(Rewrite.t()) :: {:ok, t()} | {:error, refusal()}
  def build(%Rewrite{} = rewrite) do
    inputs = inputs(rewrite)

    with :ok <- check_covered(inputs),
         :ok <- check_ticked(inputs),
         {:ok, kept} <- kept_and_held(rewrite, inputs),
         {:ok, dependencies} <- dependencies(inputs, kept) do
      {:ok, plan(inputs, kept, dependencies)}
    end
  end

  # -- the inputs ----------------------------------------------------------------

  defp inputs(%Rewrite{} = rewrite) do
    draft = map(rewrite.draft)
    coverage = map(rewrite.coverage)
    tasks = list(draft["tasks"])
    review = View.review(coverage)

    rewrite.bundle_json
    |> bundle()
    |> bundle_inputs()
    |> Map.merge(%{
      bundle_json: rewrite.bundle_json || "",
      goal: new_goal(rewrite, draft),
      tasks: tasks,
      coverage_map: map(coverage["coverage_map"]),
      download_results: draft["download_results"],
      review: review,
      left_out: left_out(review, length(tasks))
    })
  end

  # Nil for a split epic, whose goal the import already wrote.
  defp new_goal(%Rewrite{goal_id: nil}, draft), do: map_or_nil(draft["goal"])
  defp new_goal(_rewrite, _draft), do: nil

  defp bundle_inputs(bundle),
    do: %{
      bundle: bundle,
      items: bundle_items(bundle),
      listed_files: CitedFiles.listed_ids(bundle)
    }

  defp bundle(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, bundle} -> map(bundle)
      _invalid -> %{}
    end
  end

  defp bundle(_json), do: %{}

  defp bundle_items(bundle),
    do: for(%{"key" => key} = item when is_binary(key) <- list(bundle["items"]), do: item)

  defp left_out(review, task_count) do
    for index <- review["left_out"],
        is_integer(index) and index >= 0 and index < task_count,
        uniq: true,
        do: index
  end

  # -- what sign-off requires ----------------------------------------------------

  # Computed again against the bundle stored now, never read from the stored
  # report, with the person's marks applied as the page applies them.
  defp check_covered(inputs) do
    draft = %Draft{tasks: inputs.tasks, coverage_map: inputs.coverage_map}

    report =
      inputs.bundle_json
      |> Coverage.compute(draft)
      |> Jason.encode!()
      |> Jason.decode!()

    case View.uncovered(report, inputs.review) do
      %{"keys" => [], "ids" => []} -> :ok
      _uncovered -> {:error, :uncovered}
    end
  end

  defp check_ticked(%{items: items, review: review}) do
    keys = Enum.map(items, & &1["key"])
    if keys -- review["ticks"] == [], do: :ok, else: {:error, :unticked}
  end

  defp kept_and_held(rewrite, inputs) do
    with {:ok, kept} <- kept(inputs),
         :ok <- check_issues_held(rewrite, inputs, kept),
         do: {:ok, kept}
  end

  defp kept(%{tasks: tasks, left_out: left_out}) do
    case Enum.to_list(0..(length(tasks) - 1)//1) -- left_out do
      [] -> {:error, :nothing_to_write}
      kept -> {:ok, kept}
    end
  end

  # A task that cites nothing is the person's to judge, as in any draft.
  defp check_issues_held(%Rewrite{stale: true} = rewrite, inputs, kept) do
    held = MapSet.new(inputs.items, & &1["key"])
    covers = covers_by_task(inputs.coverage_map)
    gone_task = Enum.find(kept, &gone?(Map.get(covers, &1, []), held))

    cond do
      KeptDraft.epic_gone?(rewrite, inputs.bundle) -> {:error, {:issues_gone, :goal}}
      is_nil(gone_task) -> :ok
      true -> {:error, {:issues_gone, gone_task}}
    end
  end

  defp check_issues_held(_rewrite, _inputs, _kept), do: :ok

  defp gone?([], _held), do: false
  defp gone?(covers, held), do: not Enum.any?(covers, &MapSet.member?(held, &1["key"]))

  # -- dependencies --------------------------------------------------------------

  defp dependencies(inputs, kept) do
    kept_set = MapSet.new(kept)
    {draft_edges, _errors} = Graph.dependencies(inputs.tasks)

    jira_edges =
      Graph.jira_edges(inputs.bundle_json, kept_map(inputs, kept_set), length(inputs.tasks))

    with :ok <- check_left_out_blockers(draft_edges, kept_set),
         kept_edges = Enum.filter(draft_edges, &MapSet.member?(kept_set, elem(&1, 0))),
         :ok <- check_cycles(length(inputs.tasks), kept_edges, jira_edges) do
      {:ok, blockers(kept, kept_edges ++ jira_edges)}
    end
  end

  # The coverage map with only the kept tasks' entries, so a Jira link is
  # placed on kept tasks only.
  defp kept_map(%{coverage_map: map}, kept_set) do
    Map.put(map, "tasks", Enum.filter(list(map["tasks"]), &kept_entry?(&1, kept_set)))
  end

  defp kept_entry?(%{"task_index" => index}, kept_set), do: MapSet.member?(kept_set, index)
  defp kept_entry?(_entry, _kept_set), do: false

  defp check_left_out_blockers(edges, kept_set) do
    case Enum.find(edges, fn {dependent, blocker} ->
           MapSet.member?(kept_set, dependent) and not MapSet.member?(kept_set, blocker)
         end) do
      nil -> :ok
      {dependent, _blocker} -> invalid(dependent, "depends on a task that is left out")
    end
  end

  defp check_cycles(task_count, draft_edges, jira_edges) do
    case Graph.cycle_errors(task_count, draft_edges, jira_edges) do
      [] -> :ok
      [%{index: index} | _more] -> invalid(index || 0, "depend on each other in a cycle")
    end
  end

  defp invalid(index, message) do
    changeset =
      %Task{}
      |> Changeset.change()
      |> Changeset.add_error(:dependencies, message)
      |> Map.put(:action, :insert)

    {:error, {:invalid_task, index, changeset}}
  end

  defp blockers(kept, edges) do
    by_dependent = Enum.group_by(edges, &elem(&1, 0), &elem(&1, 1))
    Map.new(kept, &{&1, by_dependent |> Map.get(&1, []) |> Enum.uniq() |> Enum.sort()})
  end

  # -- the plan ------------------------------------------------------------------

  defp plan(inputs, kept, dependencies) do
    tasks = Enum.map(kept, &{&1, map(Enum.at(inputs.tasks, &1))})
    names = owner_labels(inputs.goal, tasks)

    %__MODULE__{
      goal: inputs.goal,
      tasks: tasks,
      dependencies: dependencies,
      labels: labels(names),
      task_labels: label_keys(names),
      links: links(inputs, kept),
      files: files(inputs),
      dropped: inputs.review["dropped"]
    }
  end

  # `{owner, [{key, name}]}` for the goal (when new) and each kept task, in
  # draft order.
  defp owner_labels(goal, tasks) do
    owners = if goal, do: [{:goal, goal} | tasks], else: tasks
    Enum.map(owners, fn {owner, attrs} -> {owner, label_names(attrs)} end)
  end

  # `{key, name}` of each label of `attrs`, once per key.
  defp label_names(attrs) do
    attrs
    |> label_strings()
    |> Enum.map(&{String.downcase(&1), &1})
    |> Enum.uniq_by(&elem(&1, 0))
  end

  # The label names, trimmed and cut as the import cuts them, none blank.
  defp label_strings(attrs) do
    for name <- list(attrs["labels"]),
        is_binary(name),
        name = name |> String.trim() |> Mapping.shorten_label(),
        name != "",
        do: name
  end

  defp label_keys(names),
    do: Map.new(names, fn {owner, list} -> {owner, Enum.map(list, &elem(&1, 0))} end)

  defp labels(names) do
    names
    |> Enum.flat_map(&elem(&1, 1))
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.map(fn {key, name} -> %{key: key, name: name} end)
  end

  defp links(%{coverage_map: map, items: items}, kept) do
    items = Map.new(items, &{&1["key"], &1})
    covers = covers_by_task(map)
    Map.new(kept, &{&1, task_links(Map.get(covers, &1, []), items)})
  end

  # The downloaded files, each with every task citing it: `TaskFiles.assign/3`
  # passes over the tasks left out, which it has no written id for.
  defp files(inputs) do
    inputs.coverage_map
    |> CitedFiles.split(inputs.download_results, inputs.listed_files)
    |> Map.fetch!(:downloaded)
  end

  # Each task index to the covers its entries cite, in map order.
  defp covers_by_task(map) do
    map["tasks"]
    |> list()
    |> Enum.flat_map(&entry_covers/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp entry_covers(%{"task_index" => index, "covers" => covers})
       when is_integer(index) and is_list(covers),
       do: for(%{"key" => key} = cover <- covers, is_binary(key), do: {index, cover})

  defp entry_covers(_entry), do: []

  # One link per issue of the bundle the covers cite, in citation order.
  defp task_links(covers, items) do
    by_key = Enum.group_by(covers, & &1["key"])

    for key <- covers |> Enum.map(& &1["key"]) |> Enum.uniq(),
        Map.has_key?(items, key),
        do: link(Map.fetch!(items, key), key, Map.fetch!(by_key, key))
  end

  defp link(item, key, covers) do
    %{
      external_id: string(item["external_id"]),
      external_key: key,
      covered_lines: cited_lines(covers, item |> source_ids() |> MapSet.new())
    }
  end

  # The ids the covers cite that are the issue's own, once each.
  defp cited_lines(covers, known) do
    for cover <- covers,
        id <- list(cover["ids"]),
        is_binary(id) and MapSet.member?(known, id),
        uniq: true,
        do: id
  end

  # The ids of an issue's description and comment paragraphs.
  defp source_ids(item) do
    description = for %{"id" => id} <- list(item["description"]), do: id

    comments =
      for %{"paragraphs" => paragraphs} <- list(item["comments"]),
          %{"id" => id} <- list(paragraphs),
          do: id

    description ++ comments
  end

  defp map(%{} = value) when not is_struct(value), do: value
  defp map(_value), do: %{}

  defp map_or_nil(%{} = value) when not is_struct(value), do: value
  defp map_or_nil(_value), do: nil

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp string(value) when is_binary(value), do: value
  defp string(value) when is_integer(value), do: Integer.to_string(value)
  defp string(_value), do: nil
end
