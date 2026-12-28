defmodule Kanban.Imports.Rewrite.KeptDraft do
  @moduledoc """
  What becomes of a draft when the bundle it was written from is built again
  (**Rebuild bundle**, `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 4).
  A pure function: it reads no row and writes none.

  The draft itself is never changed. Its coverage report is worked out again
  against the new bundle, so the page lists every new source id as uncovered
  and sign-off, which works it out the same way
  (`Kanban.Imports.Rewrite.Writer.Plan`), is refused until each is covered or
  dropped. The person's drops and the tasks they left out are kept: an issue
  they dropped as a whole stays dropped, with any text it has gained since.
  Their **Reviewed** ticks are cleared when the bundle is not the one they
  read, since an issue they ticked may now read differently, and kept when it
  is byte for byte the same.
  """

  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft

  @doc """
  The changes to store with `bundle_json`, the new bundle of `rewrite`, for
  the draft it holds: its `:coverage`, and `:stale`, whether the draft was
  written from another bundle than this one. `[]` when it holds no draft.
  `rewrite` still holds the bundle it had before, whose hash says whether the
  person's ticks stand.
  """
  @spec changes(Rewrite.t(), String.t()) :: keyword()
  def changes(%Rewrite{draft: %{} = draft} = rewrite, bundle_json) when is_binary(bundle_json) do
    coverage = rewrite.coverage || %{}
    sha256 = Rewrite.sha256_hex(bundle_json)

    [
      coverage:
        Map.merge(coverage, %{
          "report" => Coverage.compute(bundle_json, struct_of(draft, coverage)),
          "review" => coverage |> View.review() |> ticks_kept(rewrite.bundle_sha256 == sha256)
        }),
      stale: draft["bundle_sha256"] != sha256
    ]
  end

  def changes(%Rewrite{}, bundle_json) when is_binary(bundle_json), do: []

  @doc """
  Whether the goal the draft of `rewrite` brings was written from an epic that
  `bundle`, the decoded bundle built since, no longer has. Such a goal would
  be written from nothing the person can read, and unlike a task it cannot be
  left out. False for a draft written from this bundle, for a split epic,
  whose goal the import wrote, and for an epic the draft's coverage map does not
  name: the agent never had it, so the goal was written from its issues.
  """
  @spec epic_gone?(Rewrite.t(), map()) :: boolean()
  def epic_gone?(
        %Rewrite{stale: true, goal_id: nil, draft: %{"goal" => %{}}, epic_external_key: key} =
          rewrite,
        bundle
      )
      when is_binary(key) and is_map(bundle),
      do: key in named(rewrite.coverage) and key not in known(bundle)

  def epic_gone?(%Rewrite{}, bundle) when is_map(bundle), do: false

  @doc """
  The issues the draft of `rewrite` was written from that `bundle`, decoded,
  does not have: those that left the rewrite when the bundle was built again,
  and any the agent made up. By the index of the task that cites them, from the
  agent's coverage map, and under `:goal` the epic when it is gone
  (`epic_gone?/2`). A task with none is absent.
  """
  @spec missing(Rewrite.t(), map()) :: %{(non_neg_integer() | :goal) => [String.t()]}
  def missing(%Rewrite{} = rewrite, bundle) when is_map(bundle) do
    missing = missing_by_task(rewrite.coverage, known(bundle))

    if epic_gone?(rewrite, bundle),
      do: Map.put(missing, :goal, [rewrite.epic_external_key]),
      else: missing
  end

  defp missing_by_task(coverage, known) do
    cites = for {_index, key} = cite <- cited(coverage), key not in known, do: cite
    Enum.group_by(cites, &elem(&1, 0), &elem(&1, 1))
  end

  # Each task's index with each key it cites, once.
  defp cited(%{"coverage_map" => %{"tasks" => entries}}) do
    for %{"task_index" => index, "covers" => covers} <- list(entries),
        %{"key" => key} when is_binary(key) <- list(covers),
        uniq: true,
        do: {index, key}
  end

  defp cited(_coverage), do: []

  # Every key the agent's coverage map names: cited by a task, or dropped.
  defp named(%{"coverage_map" => map} = coverage) when is_map(map) do
    dropped = for %{"key" => key} <- list(map["dropped"]), do: key
    dropped ++ for {_index, key} <- cited(coverage), do: key
  end

  defp named(_coverage), do: []

  @doc "The keys of the issues `bundle`, decoded, has: its items, and those held out."
  @spec keys(map()) :: {items :: [String.t()], held_out :: [String.t()]}
  def keys(bundle) when is_map(bundle) do
    items = list(bundle["items"])
    {for(%{"key" => key} when is_binary(key) <- items, do: key), strings(bundle["held_out"])}
  end

  @doc """
  The keys of the issues any bundle of a rewrite held out, to be rewritten or
  only shown for context: those in `held_out_keys`, which has the ones of its
  earlier bundles, and those of the bundle it has now. Takes a rewrite or a map
  with the same two fields.
  """
  @spec ever_held_out(%{
          :held_out_keys => [String.t()] | nil,
          :bundle_json => String.t() | nil,
          optional(atom()) => term()
        }) :: [String.t()]
  def ever_held_out(%{held_out_keys: earlier, bundle_json: bundle_json}),
    do: Enum.uniq((earlier || []) ++ held_out(bundle_json))

  defp held_out(bundle_json) when is_binary(bundle_json) do
    case Jason.decode(bundle_json) do
      {:ok, bundle} when is_map(bundle) ->
        Enum.flat_map(["held_out", "context_held_out"], &strings(bundle[&1]))

      _not_a_bundle ->
        []
    end
  end

  defp held_out(nil), do: []

  defp strings(value), do: for(key when is_binary(key) <- list(value), do: key)

  defp known(bundle) do
    {items, held_out} = keys(bundle)
    MapSet.new(items ++ held_out)
  end

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp ticks_kept(review, true), do: review
  defp ticks_kept(review, false), do: %{review | "ticks" => []}

  # The stored draft as Kanban.Imports.RewriteDrafts had it when it computed
  # the first report.
  defp struct_of(draft, coverage) do
    %Draft{
      tasks: draft["tasks"] || [],
      coverage_map: coverage["coverage_map"] || %{},
      download_results: draft["download_results"] || []
    }
  end
end
