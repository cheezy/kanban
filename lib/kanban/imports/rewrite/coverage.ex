defmodule Kanban.Imports.Rewrite.Coverage do
  @moduledoc """
  The computed half of a rewrite's coverage report
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.6, 6A.7 and 16A.4,
  and decision 22): what Stride itself works out from the coverage map of a
  validated draft (`Kanban.Imports.Rewrite.Draft`) and the bundle the draft
  is checked against. It runs when the draft is received
  (`Kanban.Imports.RewriteDrafts`), when the bundle of a drafted rewrite is
  built again (`Kanban.Imports.Rewrite.KeptDraft`) and at sign-off
  (`Kanban.Imports.Rewrite.Writer.Plan`), against the bundle stored then.

  `compute/3` reports:

    * `covered`: each Jira key of the bundle's items a task cites, with the
      citing task indexes, and each of its source ids a task cites;
    * `uncovered`: every key and source id no task cites and the agent did
      not drop with a reason. An issue held out of the bundle for
      credential-shaped text (`held_out`) is uncovered until it is dropped
      with a reason: the agent never saw its text, so citing it covers
      nothing. Dropping a key with a reason accounts for all of its ids;
      dropping one id accounts for that id only;
    * `dropped`: the agent's drops that name a key or id of the bundle and
      give a reason;
    * `dropped_without_reason`: drops with a missing or blank reason. They
      drop nothing, so what they name stays uncovered unless a task cites
      it;
    * `unknown`: keys and ids cited or dropped that the bundle does not
      hold. A source id belongs to one issue: the same paragraph in two
      issues has the same id, so an id cited under the wrong key is unknown
      and covers nothing;
    * `merges` (one task citing several keys) and `splits` (one key cited
      by several tasks), so the person signing sees the change in shape;
    * `warnings`, the five computed ones: `thin_citation` (an issue with
      description or comment prose cited only by its key, none of its ids),
      `wide_task` (a task citing more than `wide_task_keys/0` keys),
      `no_shared_terms` (a task whose title, description and acceptance
      criteria share no word, after removing common words, with the text
      of the issues it cites), and two of
      `Kanban.Imports.Rewrite.CitedFiles`, for files sign-off copies onto no
      task: `file_not_downloaded` (cited, with the citing task indexes, but
      never downloaded by the agent or not listed in the bundle) and
      `file_not_cited` (listed, but neither cited nor marked not needed with
      a reason).

  The check proves citation, not delivery: a task can cite a paragraph it
  ignores. The warnings point at the citations most likely to be empty, and
  the person signing decides. The reviewer agent's findings are the agent's
  own claim and are never read here, so nothing they say clears a warning
  or covers anything.

  Only the bundle's `items` and `held_out` are checked: context-only items
  are read but not covered. A source file is never uncovered: one left out
  is a warning, and does not stop a sign-off.

  The report holds keys, ids, task indexes and the agent's drop reasons,
  never the bundle's Jira text, and every value is JSON-encodable, so it
  can be stored in `Kanban.Imports.Rewrite`'s `coverage`; a stored copy
  reads back with string keys.

  The wide-task limit is a config value:
  `config :kanban, Kanban.Imports.Rewrite.Coverage, wide_task_keys: 5`.

  Coverage is a pure function: it reads no row and writes none. Every
  string it reads is untrusted, and is compared, never turned into an atom.
  """

  alias Kanban.Imports.Rewrite.CitedFiles
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Imports.Rewrite.SourceIds
  alias Kanban.Imports.Rewrite.Split

  @default_wide_task_keys 5

  # Common English words, and the words every Jira issue and Stride task
  # uses, which would make any task share a term with any issue.
  @stop_words MapSet.new(~w(
    the and for are but not you all any can had has have her his him how its
    may new now old one our out own see she too two was way who why yes yet
    use used using with this that these those then than them they their there
    what when where which while will would could should shall must might into
    onto from upon over under about above after again also been being both
    does done each even ever every just like make made many more most much
    need needs only other same some such very well were your able across
    before below between during further here once since still through till
    until unless want wants issue issues story stories task tasks ticket
    tickets epic epics bug bugs jira subtask subtasks item items work please
  ))

  @type key_ref :: %{key: String.t(), id: String.t() | nil}

  @typedoc "The coverage report. See the moduledoc for each list."
  @type report :: %{
          covered: [
            %{
              key: String.t(),
              task_indexes: [non_neg_integer()],
              ids: [%{id: String.t(), task_indexes: [non_neg_integer()]}]
            }
          ],
          uncovered: %{keys: [String.t()], ids: [%{key: String.t(), id: String.t()}]},
          held_out: [String.t()],
          dropped: [%{key: String.t(), id: String.t() | nil, reason: String.t()}],
          dropped_without_reason: [key_ref()],
          unknown: %{keys: [String.t()], ids: [%{key: String.t(), id: String.t()}]},
          merges: [%{task_index: non_neg_integer(), keys: [String.t()]}],
          splits: [%{key: String.t(), task_indexes: [non_neg_integer()]}],
          warnings: [map()]
        }

  @doc """
  The most Jira keys one task may cite before it is a `wide_task`.

      iex> Kanban.Imports.Rewrite.Coverage.wide_task_keys()
      5
  """
  @spec wide_task_keys() :: pos_integer()
  def wide_task_keys do
    :kanban
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:wide_task_keys, @default_wide_task_keys)
  end

  @doc """
  The coverage report of `draft` against `bundle_json`, the stored bundle
  bytes (`Kanban.Imports.Rewrite`'s `bundle_json`).

  Options: `:wide_task_keys`, defaulting to `wide_task_keys/0`. Any other
  option raises.
  """
  @spec compute(String.t(), Draft.t(), keyword()) :: report()
  def compute(bundle_json, %Draft{} = draft, opts \\ []) when is_binary(bundle_json) do
    opts = Keyword.validate!(opts, wide_task_keys: wide_task_keys())
    bundle = read_bundle(bundle_json)
    {map, tasks} = draft_inputs(draft)
    cites = citations(map, length(tasks), bundle)

    bundle
    |> lists(cites, drops(map, bundle))
    |> Map.put(:warnings, warnings(bundle, cites, draft, opts[:wide_task_keys]))
  end

  defp draft_inputs(%Draft{coverage_map: map, tasks: tasks}),
    do: {if(is_map(map), do: map, else: %{}), list(tasks)}

  defp lists(bundle, cites, drops) do
    %{
      covered: covered(bundle, cites),
      uncovered: %{
        keys: uncovered_keys(bundle, cites, drops),
        ids: uncovered_ids(bundle, cites, drops)
      },
      held_out: sort_keys(bundle.held_out),
      dropped: Enum.reverse(drops.dropped),
      dropped_without_reason: Enum.reverse(drops.without_reason),
      unknown: unknown(cites, drops),
      merges: merges(cites),
      splits: splits(bundle, cites)
    }
  end

  @doc """
  Whether `report` leaves nothing uncovered: every key and source id is
  cited by a task or dropped with a reason. Works on a report as
  `compute/3` returns it, or as stored, with string keys.
  """
  @spec complete?(report() | map()) :: boolean()
  def complete?(%{uncovered: %{keys: [], ids: []}}), do: true
  def complete?(%{"uncovered" => %{"keys" => [], "ids" => []}}), do: true
  def complete?(_report), do: false

  # -- the bundle ----------------------------------------------------------------

  # The keys of the items in bundle order, each key's source ids in bundle
  # order (description, then comments) and its text, and the held-out keys.
  defp read_bundle(bundle_json) do
    decoded = Jason.decode!(bundle_json)
    items = bundle_items(decoded)
    keys = Enum.map(items, & &1["key"])

    %{
      keys: keys,
      items: MapSet.new(keys),
      ids: Map.new(items, &item_ids/1),
      text: Map.new(items, &item_text/1),
      held_out: held_out_keys(decoded),
      files: CitedFiles.listed_ids(decoded)
    }
  end

  defp bundle_items(decoded),
    do: decoded |> Map.get("items") |> list() |> Enum.filter(&item?/1)

  defp item_ids(item), do: {item["key"], item |> item_sources() |> Enum.map(& &1["id"])}

  defp item_text(item),
    do: {item["key"], [item["title"] | item |> item_sources() |> Enum.map(& &1["text"])]}

  defp held_out_keys(decoded),
    do: decoded |> Map.get("held_out") |> list() |> Enum.filter(&is_binary/1) |> MapSet.new()

  defp item?(%{"key" => key}) when is_binary(key), do: true
  defp item?(_item), do: false

  defp item_sources(item) do
    paragraphs = item |> Map.get("comments") |> list() |> Enum.flat_map(&comment_paragraphs/1)

    (list(item["description"]) ++ paragraphs)
    |> Enum.filter(&match?(%{"id" => id} when is_binary(id), &1))
  end

  defp comment_paragraphs(%{"paragraphs" => paragraphs}), do: list(paragraphs)
  defp comment_paragraphs(_comment), do: []

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp item_key?(bundle, key), do: MapSet.member?(bundle.items, key)
  defp held_out?(bundle, key), do: MapSet.member?(bundle.held_out, key)
  defp item_id?(bundle, key, id), do: id in Map.get(bundle.ids, key, [])

  # -- citations -----------------------------------------------------------------

  # Every task index's cited keys, every key's citing tasks, every cited
  # {key, id}'s tasks, and the citations the bundle does not hold. A cited
  # held-out key covers nothing and is not unknown either: it is ignored.
  defp citations(map, task_count, bundle) do
    empty = %{key_tasks: %{}, task_keys: %{}, id_tasks: %{}, unknown_keys: [], unknown_ids: []}

    map
    |> Map.get("tasks")
    |> list()
    |> Enum.filter(&in_draft?(&1, task_count))
    |> Enum.flat_map(&task_covers/1)
    |> Enum.reduce(empty, &cite(&1, &2, bundle))
  end

  defp in_draft?(%{"task_index" => index}, count)
       when is_integer(index) and index >= 0 and index < count,
       do: true

  defp in_draft?(_entry, _count), do: false

  defp task_covers(%{"task_index" => index} = entry) do
    entry
    |> Map.get("covers")
    |> list()
    |> Enum.flat_map(fn
      %{"key" => key} = cover when is_binary(key) -> [{index, key, cover_ids(cover)}]
      _cover -> []
    end)
  end

  defp cover_ids(cover), do: cover |> Map.get("ids") |> list() |> Enum.filter(&is_binary/1)

  defp cite({index, key, ids}, acc, bundle) do
    cond do
      item_key?(bundle, key) -> cite_item(acc, index, key, ids, bundle)
      held_out?(bundle, key) -> acc
      true -> %{acc | unknown_keys: [key | acc.unknown_keys]}
    end
  end

  defp cite_item(acc, index, key, ids, bundle) do
    {known, unknown} = Enum.split_with(ids, &item_id?(bundle, key, &1))

    %{
      acc
      | key_tasks: add_to(acc.key_tasks, key, index),
        task_keys: add_to(acc.task_keys, index, key)
    }
    |> cite_ids(index, key, known)
    |> Map.update!(:unknown_ids, &(Enum.map(unknown, fn id -> {key, id} end) ++ &1))
  end

  defp cite_ids(acc, index, key, ids),
    do: %{acc | id_tasks: Enum.reduce(ids, acc.id_tasks, &add_to(&2, {key, &1}, index))}

  defp add_to(map, key, value),
    do: Map.update(map, key, MapSet.new([value]), &MapSet.put(&1, value))

  # -- drops ---------------------------------------------------------------------

  # The agent's drops: with a reason they account for what they name;
  # without one they are reported and drop nothing. A drop naming nothing
  # usable (a key or id that is not a string) is ignored, so what it meant
  # to drop stays uncovered.
  defp drops(map, bundle) do
    empty = %{
      dropped: [],
      without_reason: [],
      keys: MapSet.new(),
      ids: MapSet.new(),
      unknown_keys: [],
      unknown_ids: []
    }

    map |> Map.get("dropped") |> list() |> Enum.reduce(empty, &drop(&1, &2, bundle))
  end

  defp drop(%{"key" => key} = entry, acc, bundle) when is_binary(key) do
    case Map.get(entry, "id") do
      id when is_nil(id) or is_binary(id) -> drop_target(acc, {key, id}, reason(entry), bundle)
      _id -> acc
    end
  end

  defp drop(_entry, acc, _bundle), do: acc

  defp reason(%{"reason" => reason}) when is_binary(reason) do
    case String.trim(reason) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp reason(_entry), do: nil

  # An id under a key the bundle does not hold is reported by its key only;
  # a held-out key has no ids, so an id under it is unknown.
  defp drop_target(acc, {key, id} = ref, reason, bundle) do
    case drop_kind(bundle, key, id) do
      :key -> record_drop(acc, :keys, key, ref, reason)
      :id -> record_drop(acc, :ids, ref, ref, reason)
      :unknown_id -> %{acc | unknown_ids: [ref | acc.unknown_ids]}
      :unknown_key -> %{acc | unknown_keys: [key | acc.unknown_keys]}
    end
  end

  defp drop_kind(bundle, key, id) do
    cond do
      not (item_key?(bundle, key) or held_out?(bundle, key)) -> :unknown_key
      is_nil(id) -> :key
      item_id?(bundle, key, id) -> :id
      true -> :unknown_id
    end
  end

  defp record_drop(acc, _set, _target, {key, id}, nil),
    do: %{acc | without_reason: [%{key: key, id: id} | acc.without_reason]}

  defp record_drop(acc, set, target, {key, id}, reason) do
    acc
    |> Map.update!(set, &MapSet.put(&1, target))
    |> Map.update!(:dropped, &[%{key: key, id: id, reason: reason} | &1])
  end

  # -- the lists -----------------------------------------------------------------

  defp covered(bundle, cites) do
    bundle.keys
    |> Enum.filter(&Map.has_key?(cites.key_tasks, &1))
    |> Enum.map(fn key ->
      %{
        key: key,
        task_indexes: indexes(cites.key_tasks[key]),
        ids:
          for id <- bundle.ids[key], tasks = cites.id_tasks[{key, id}], tasks != nil do
            %{id: id, task_indexes: indexes(tasks)}
          end
      }
    end)
  end

  # Item keys first, then held-out keys, each in key order.
  defp uncovered_keys(bundle, cites, drops) do
    item_keys =
      Enum.reject(bundle.keys, &(Map.has_key?(cites.key_tasks, &1) or key_dropped?(drops, &1)))

    item_keys ++ (bundle.held_out |> Enum.reject(&key_dropped?(drops, &1)) |> sort_keys())
  end

  # An uncovered key lists all its ids too: one key drop clears them all.
  defp uncovered_ids(bundle, cites, drops) do
    for key <- bundle.keys,
        not key_dropped?(drops, key),
        id <- bundle.ids[key],
        not Map.has_key?(cites.id_tasks, {key, id}),
        not MapSet.member?(drops.ids, {key, id}),
        do: %{key: key, id: id}
  end

  defp key_dropped?(drops, key), do: MapSet.member?(drops.keys, key)

  defp unknown(cites, drops) do
    keys = (cites.unknown_keys ++ drops.unknown_keys) |> Enum.uniq() |> sort_keys()

    ids =
      (cites.unknown_ids ++ drops.unknown_ids)
      |> Enum.uniq()
      |> Enum.sort_by(fn {key, id} -> {Split.key_order(key), id} end)
      |> Enum.map(fn {key, id} -> %{key: key, id: id} end)

    %{keys: keys, ids: ids}
  end

  defp merges(cites) do
    for {index, keys} <- Enum.sort(cites.task_keys), MapSet.size(keys) > 1 do
      %{task_index: index, keys: sort_keys(keys)}
    end
  end

  defp splits(bundle, cites) do
    for key <- bundle.keys,
        tasks = cites.key_tasks[key],
        tasks != nil and MapSet.size(tasks) > 1,
        do: %{key: key, task_indexes: indexes(tasks)}
  end

  defp indexes(set), do: set |> Enum.sort()
  defp sort_keys(keys), do: Enum.sort_by(keys, &Split.key_order/1)

  # -- warnings ------------------------------------------------------------------

  defp warnings(bundle, cites, draft, limit) do
    thin_citations(bundle, cites) ++
      wide_tasks(cites, limit) ++
      no_shared_terms(bundle, cites, list(draft.tasks)) ++
      CitedFiles.warnings(
        draft.coverage_map,
        draft.download_results,
        bundle.files,
        draft.tasks |> list() |> length()
      )
  end

  # Cited, has prose, and none of its ids is cited. An id drop is not a
  # citation.
  defp thin_citations(bundle, cites) do
    for key <- bundle.keys,
        tasks = cites.key_tasks[key],
        tasks != nil,
        ids = bundle.ids[key],
        ids != [],
        not Enum.any?(ids, &Map.has_key?(cites.id_tasks, {key, &1})),
        do: %{type: "thin_citation", key: key, task_indexes: indexes(tasks)}
  end

  defp wide_tasks(cites, limit) do
    for {index, keys} <- Enum.sort(cites.task_keys), MapSet.size(keys) > limit do
      %{type: "wide_task", task_index: index, key_count: MapSet.size(keys), limit: limit}
    end
  end

  # An issue side with no terms has nothing to share, so it never warns; a
  # task side with no terms does.
  defp no_shared_terms(bundle, cites, tasks) do
    for {index, keys} <- Enum.sort(cites.task_keys),
        issue_terms = keys |> Enum.flat_map(&bundle.text[&1]) |> terms(),
        MapSet.size(issue_terms) > 0,
        tasks |> Enum.at(index) |> task_terms() |> MapSet.disjoint?(issue_terms),
        do: %{type: "no_shared_terms", task_index: index, keys: sort_keys(keys)}
  end

  defp task_terms(task) when is_map(task) do
    criteria =
      case task["acceptance_criteria"] do
        lines when is_list(lines) -> lines
        text -> [text]
      end

    terms([task["title"], task["description"] | criteria])
  end

  defp task_terms(_task), do: MapSet.new()

  # The words of `texts`: Jira keys removed (a key both sides name is not a
  # shared term), normalised, split on anything that is not a letter or a
  # digit, short words, numbers and common words dropped, and a plural "s"
  # folded so "exports" matches "export".
  defp terms(texts) do
    texts
    |> Enum.filter(&is_binary/1)
    |> Enum.flat_map(&words/1)
    |> MapSet.new()
  end

  defp words(text) do
    text
    |> String.replace(~r/\b[A-Z][A-Z0-9_]+-\d+\b/u, " ")
    |> SourceIds.normalise()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> Enum.reject(&common?/1)
    |> Enum.map(&fold_plural/1)
  end

  defp common?(word),
    do: String.length(word) < 3 or word =~ ~r/^\p{N}+$/u or MapSet.member?(@stop_words, word)

  defp fold_plural(word) do
    if String.length(word) > 3 and String.ends_with?(word, "s") and
         not String.ends_with?(word, "ss"),
       do: String.slice(word, 0..-2//1),
       else: word
  end
end
