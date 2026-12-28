defmodule Kanban.Imports.Report.Sources do
  @moduledoc """
  The reads behind `Kanban.Imports.Report`: everything the report of a run
  is built from, loaded once. Nothing here authorizes or writes; the caller
  has already been allowed to read the run.

    * `items`: the run's staged issues as `Kanban.Imports.Staging.split_items/2`
      gives them, or, once staging is purged, what the report keeps of them
      (`Kanban.Imports.Report.Ledger`); `staged?` says which;
    * `rows`: the keys of `items` split by `Kanban.Imports.Paths.split_rows/2`,
      so each key is in exactly one list of one row;
    * `site`: the address of the run's Jira site, or nil when its connection
      was deleted;
    * `boards`: the destination boards from the run's progress, with the
      board's name while it still exists;
    * `task_link_keys` and `source_link_keys`: the Jira keys a task of this
      run was written for, directly or by a signed-off rewrite, tasks deleted
      since included;
    * `live_source_keys`: the `source_link_keys` that still have a task;
    * `rewrites`: the latest round of each group's rewrite, by group key,
      with the keys dropped with a reason and, while it is not closed, the
      keys its bundle has and the keys held out of it;
    * `left_choices`: the rows left in Jira on the Rewrite or import page;
    * `names`: the display names of the Stride users who left work in Jira;
    * `unmatched_people`: the people the issues name who matched no Stride
      user (`Kanban.Imports.Report.UnmatchedPeople`), by name, roles and
      issue count only; none once staging is purged, which is not to say that
      everyone was matched.

  Bundles, coverage and staged data are untrusted Jira text: they are
  decoded and compared, never logged, and never turned into atoms. No Jira
  email address or account id leaves this module.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Boards.Board
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Report.Ledger
  alias Kanban.Imports.Report.UnmatchedPeople
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.KeptDraft
  alias Kanban.Imports.Run
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo

  # A rewrite being built again still has the bundle from before.
  @unclosed_statuses [:preparing, :pending, :drafted]

  @typedoc "A key dropped with a reason, by the person signing or by the agent."
  @type drop :: %{reason: String.t(), by: :person | :agent}

  @typedoc "The latest round of a group's rewrite, as the report reads it."
  @type rewrite :: %{
          id: integer(),
          group_key: String.t(),
          epic_key: String.t() | nil,
          status: Rewrite.status(),
          reason: String.t() | nil,
          by_id: integer() | nil,
          at: DateTime.t() | nil,
          held_out_keys: [String.t()] | nil,
          drops: %{String.t() => drop()},
          bundled: MapSet.t(String.t()),
          held_out: [String.t()]
        }

  @typedoc "A destination board of the run."
  @type board :: %{
          key: String.t(),
          status: :pending | :written | :failed,
          board_id: integer() | nil,
          board_name: String.t() | nil,
          error: String.t() | nil
        }

  @type t :: %{
          staged?: boolean(),
          items: [StagedItem.t()],
          site: String.t() | nil,
          rows: [Paths.row()],
          boards: [board()],
          task_link_keys: MapSet.t(String.t()),
          source_link_keys: MapSet.t(String.t()),
          live_source_keys: MapSet.t(String.t()),
          rewrites: %{String.t() => rewrite()},
          left_choices: %{String.t() => map()},
          names: %{integer() => String.t()},
          unmatched_people: [UnmatchedPeople.person()]
        }

  @doc "Loads everything the report of `run` is built from."
  @spec load(Run.t()) :: t()
  def load(%Run{} = run) do
    issues = issues(run)
    rewrites = rewrites(run)
    left_choices = run |> Paths.left_choices() |> in_force(issues.rows)

    issues
    |> Map.merge(source_links(run))
    |> Map.merge(%{
      site: site(run),
      boards: boards(run),
      task_link_keys: task_link_keys(run),
      rewrites: rewrites,
      left_choices: left_choices,
      names: names(rewrites, left_choices),
      unmatched_people: UnmatchedPeople.list(run)
    })
  end

  @doc """
  Whether `run` still has the staging that `sources`, and all that was read
  after it, came from. Staging goes in one transaction and never comes back, so
  when it is still there each of those reads saw it whole.
  """
  @spec current?(t(), Run.t()) :: boolean()
  def current?(%{staged?: false}, %Run{}), do: true

  def current?(%{staged?: true}, %Run{id: run_id}),
    do: from(s in StagedItem, where: s.run_id == ^run_id) |> Repo.exists?()

  @doc """
  The keys of the issues any bundle of `run` held out for credential-shaped text,
  whatever became of the rewrite since, unless its board is deleted.
  """
  @spec held_out(Run.t()) :: MapSet.t(String.t())
  def held_out(%Run{id: run_id}) do
    from(r in Rewrite,
      where: r.run_id == ^run_id,
      where: not is_nil(r.bundle_json) or not is_nil(r.held_out_keys),
      select: map(r, [:bundle_json, :held_out_keys])
    )
    |> Repo.all()
    |> Enum.flat_map(&KeptDraft.ever_held_out/1)
    |> MapSet.new()
  end

  # The ledger is written in the transaction that empties staging, so an issue is
  # in one or the other.
  defp issues(run) do
    {staged?, items} =
      case Staging.split_items(run) do
        [] -> {false, Staging.split_items(run, Ledger.source())}
        items -> {true, items}
      end

    %{staged?: staged?, items: items, rows: Paths.split_rows(run, items)}
  end

  defp site(%Run{connection_id: nil}), do: nil

  defp site(%Run{connection_id: id}),
    do: from(c in Connection, where: c.id == ^id, select: c.site_url) |> Repo.one()

  # The page's rows decide which stored choices count: one whose row has nothing
  # left to leave is not carried out. A choice whose row is no longer staged is
  # kept.
  defp in_force(left_choices, rows) do
    lapsed = for %{left_in_jira: nil, id: id} <- rows, do: id
    Map.drop(left_choices, lapsed)
  end

  # -- boards -------------------------------------------------------------------

  defp boards(run) do
    entries = Importing.board_entries(run)
    ids = for %{board_id: id} <- entries, is_integer(id), do: id
    names = board_names(ids)

    Enum.map(entries, &Map.put(&1, :board_name, Map.get(names, &1.board_id)))
  end

  defp board_names([]), do: %{}

  defp board_names(ids) do
    from(b in Board, where: b.id in ^ids, select: {b.id, b.name})
    |> Repo.all()
    |> Map.new()
  end

  # -- links --------------------------------------------------------------------

  defp task_link_keys(%Run{id: run_id}) do
    from(l in TaskLink, where: l.run_id == ^run_id and not is_nil(l.key), select: l.key)
    |> Repo.all()
    |> MapSet.new()
  end

  # A link's task_id is nil once its task is deleted.
  defp source_links(%Run{id: run_id}) do
    links =
      from(l in SourceLink,
        join: r in Rewrite,
        on: r.id == l.rewrite_id,
        where: r.run_id == ^run_id and not is_nil(l.external_key),
        select: {l.external_key, l.task_id}
      )
      |> Repo.all()

    %{
      source_link_keys: MapSet.new(links, &elem(&1, 0)),
      live_source_keys: for({key, task_id} <- links, task_id, into: MapSet.new(), do: key)
    }
  end

  # -- rewrites -----------------------------------------------------------------

  # Ordered by round, so the latest round of a group wins in the map.
  defp rewrites(%Run{id: run_id}) do
    rows =
      from(r in Rewrite,
        where: r.run_id == ^run_id,
        order_by: [asc: r.round, asc: r.id],
        select: %{
          id: r.id,
          group_key: r.group_key,
          epic_key: r.epic_external_key,
          status: r.status,
          reason: r.left_in_jira_reason,
          by_id: r.left_in_jira_by_id,
          at: r.left_in_jira_at,
          held_out_keys: r.held_out_keys,
          person_drops: fragment("?->'review'->'dropped'", r.coverage),
          agent_drops: fragment("?->'report'->'dropped'", r.coverage)
        }
      )
      |> Repo.all()

    unclosed = for %{status: status, id: id} <- rows, status in @unclosed_statuses, do: id
    bundles = bundles(unclosed)

    Map.new(rows, fn row ->
      rewrite =
        row
        |> Map.drop([:person_drops, :agent_drops])
        |> Map.put(
          :drops,
          Map.merge(drops(row.agent_drops, :agent), drops(row.person_drops, :person))
        )
        |> Map.merge(Map.get(bundles, row.id, bundle_keys(nil)))

      {row.group_key, rewrite}
    end)
  end

  # Only a drop of a whole key with a reason counts; a drop of one source
  # id leaves the key where it is.
  defp drops(list, by) when is_list(list) do
    for %{"key" => key, "id" => nil, "reason" => reason} <- list,
        is_binary(key),
        is_binary(reason),
        String.trim(reason) != "",
        into: %{},
        do: {key, %{reason: reason, by: by}}
  end

  defp drops(_list, _by), do: %{}

  defp bundles([]), do: %{}

  defp bundles(ids) do
    from(r in Rewrite, where: r.id in ^ids, select: {r.id, r.bundle_json})
    |> Repo.all()
    |> Map.new(fn {id, json} -> {id, bundle_keys(json)} end)
  end

  # The keys a bundle has and those held out of it; none before the first one
  # is built.
  defp bundle_keys(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, bundle} when is_map(bundle) ->
        {items, held_out} = KeptDraft.keys(bundle)
        %{bundled: MapSet.new(items), held_out: held_out}

      _other ->
        bundle_keys(nil)
    end
  end

  defp bundle_keys(_json), do: %{bundled: MapSet.new(), held_out: []}

  # -- people -------------------------------------------------------------------

  defp names(rewrites, left_choices) do
    rewrites
    |> Map.values()
    |> Enum.concat(Map.values(left_choices))
    |> Enum.map(& &1.by_id)
    |> Paths.user_names()
  end
end
