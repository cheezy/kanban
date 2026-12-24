defmodule Kanban.Imports.Report.Sources do
  @moduledoc """
  The reads behind `Kanban.Imports.Report`: everything the report of a run
  is built from, loaded once. Nothing here authorizes or writes; the caller
  has already been allowed to read the run.

    * `rows`: the run's staged keys split by `Kanban.Imports.Paths.split_rows/2`,
      so each key is in exactly one list of one row;
    * `boards`: the destination boards from the run's progress, with the
      board's name while it still exists;
    * `task_link_keys` and `source_link_keys`: the Jira keys a task of this
      run was written for, directly or by a signed-off rewrite, tasks deleted
      since included;
    * `live_source_keys`: the `source_link_keys` that still have a task;
    * `rewrites`: the latest round of each group's rewrite, by group key,
      with the keys dropped with a reason and the keys held out of its
      bundle;
    * `left_choices`: the rows left in Jira on the Rewrite or import page;
    * `names`: the display names of the Stride users who left work in Jira;
    * `unmatched_people`: the people the issues name who match no Stride
      user, by name, roles and issue count only.

  Bundles, coverage and staged data are untrusted Jira text: they are
  decoded and compared, never logged, and never turned into atoms. No Jira
  email address or account id leaves this module.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.Boards.Board
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Paths
  alias Kanban.Imports.People
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @open_statuses [:pending, :drafted]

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
          drops: %{String.t() => drop()},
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

  @typedoc "A person the issues name who matches no Stride user."
  @type person :: %{name: String.t() | nil, roles: [People.role()], issues: pos_integer()}

  @type t :: %{
          rows: [Paths.row()],
          boards: [board()],
          task_link_keys: MapSet.t(String.t()),
          source_link_keys: MapSet.t(String.t()),
          live_source_keys: MapSet.t(String.t()),
          rewrites: %{String.t() => rewrite()},
          left_choices: %{String.t() => map()},
          names: %{integer() => String.t()},
          unmatched_people: [person()]
        }

  @doc "Loads everything the report of `run` is built from."
  @spec load(Run.t()) :: t()
  def load(%Run{} = run) do
    rewrites = rewrites(run)
    left_choices = Paths.left_choices(run)

    run
    |> source_links()
    |> Map.merge(%{
      rows: Paths.split_rows(run, Staging.split_items(run)),
      boards: boards(run),
      task_link_keys: task_link_keys(run),
      rewrites: rewrites,
      left_choices: left_choices,
      names: names(rewrites, left_choices),
      unmatched_people: unmatched_people(run)
    })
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
          person_drops: fragment("?->'review'->'dropped'", r.coverage),
          agent_drops: fragment("?->'report'->'dropped'", r.coverage)
        }
      )
      |> Repo.all()

    open_ids = for %{status: status, id: id} <- rows, status in @open_statuses, do: id
    held_out = held_out(open_ids)

    Map.new(rows, fn row ->
      rewrite =
        row
        |> Map.drop([:person_drops, :agent_drops])
        |> Map.merge(%{
          drops: Map.merge(drops(row.agent_drops, :agent), drops(row.person_drops, :person)),
          held_out: Map.get(held_out, row.id, [])
        })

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

  defp held_out([]), do: %{}

  defp held_out(ids) do
    from(r in Rewrite, where: r.id in ^ids, select: {r.id, r.bundle_json})
    |> Repo.all()
    |> Map.new(fn {id, json} -> {id, bundle_held_out(json)} end)
  end

  defp bundle_held_out(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{"held_out" => keys}} when is_list(keys) -> Enum.filter(keys, &is_binary/1)
      _other -> []
    end
  end

  defp bundle_held_out(_json), do: []

  # -- people -------------------------------------------------------------------

  defp names(rewrites, left_choices) do
    rewrites
    |> Map.values()
    |> Enum.concat(Map.values(left_choices))
    |> Enum.map(& &1.by_id)
    |> Paths.user_names()
  end

  defp unmatched_people(%Run{} = run) do
    case Repo.get(Workspace, run.workspace_id) do
      nil -> []
      workspace -> unmatched_people(run, workspace)
    end
  end

  defp unmatched_people(run, workspace) do
    people = run |> Staging.people_items() |> People.collect()
    importer = (is_integer(run.created_by_id) && Repo.get(User, run.created_by_id)) || %User{}

    workspace
    |> People.match(people, importer)
    |> Map.fetch!(:unmatched)
    |> Enum.map(&%{name: &1.name, roles: &1.roles, issues: &1.issues})
  end
end
