defmodule Kanban.Imports.RestrictedOptIn do
  @moduledoc """
  The two opt-ins for restricted issues, those with a Jira security level or
  restricted to some people
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 12, 17 and 20). Without
  them a restricted issue is never fetched. They are separate choices, each
  confirmed on its own, and neither turns the other on:

    1. **Import them** (`save/4`), on the Scope page of a `draft` run. Everyone
       on the destination board can then read them. Stored as `"restricted"` in
       the run's `scope`, since it changes what Jira is asked
       (`Kanban.Imports.Scope.restricted?/1`).
    2. **Let the agent rewrite them** (`allow_rewrite/4`, taken back with
       `keep_out/3`), on the Rewrite or import page of a `fetched` run. The
       text and files of those that have not started then go to the team's
       agent and its model provider. Stored under `"restricted_rewrite"` in the
       run's `options`, with the keys of the issues it was made for, who chose
       it last, and when. It counts only with the first one (`rewrite_keys/1`).

  The second covers exactly the issues the importer was shown. One that would
  be rewritten and is not among them is held: not imported and not sent
  (`Kanban.Imports.Rewrite.Split`), and listed in the report. So an issue that
  joins later, as when the mapping changes, waits for its own confirmation.
  Restricted comments and their files are skipped whatever is chosen.

  Each opt-in writes one `import_restricted_opted_in` audit row in the
  transaction that stores it, with `rewrite_allowed` telling the two apart. A
  choice whose row cannot be stored is not made (`:not_recorded`). Storing a
  choice the run already holds, or taking one back, writes none.
  The caller's org-admin role is read again at each call; `save/4` leaves that
  to `Kanban.Imports.Scoping.save_scope/4`, its only caller.
  """

  alias Kanban.Accounts
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.Scope
  alias Kanban.Imports.Staging
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  @rewrite_key "restricted_rewrite"

  @typedoc """
  What the importer was shown and agreed to on the Scope page: the scope to
  store, and about how many restricted issues Jira said it brings.
  """
  @type confirmation :: %{scope: Scope.stored(), issue_count: non_neg_integer()}

  @typedoc """
  The rewrite opt-in of a run: who chose it last, when, and how many restricted
  issues go to the agent because of it (`summary/2`).
  """
  @type rewrite_choice :: %{
          by_id: integer() | nil,
          by_name: String.t() | nil,
          at: DateTime.t() | nil,
          issue_count: non_neg_integer()
        }

  @doc """
  Stores `scope`, which opts in to restricted issues, on the `draft` `run` for
  `actor`, whose role the caller has checked.

  A confirmation is for one exact scope: with `confirmed` for this `scope` the
  choice is audited and stored, and a scope the run holds already is kept
  without asking or auditing. Any other is `{:error, :unconfirmed}`, so a
  wider choice is never let in by an earlier answer. What the run holds is
  read under its lock, not from `run`. `:not_recorded` when the audit row could
  not be stored. Other errors as for `Kanban.Imports.Queries.update_draft_run/2`.
  """
  @spec save(Run.t(), Scope.stored(), {User.t(), Workspace.t()}, confirmation() | nil) ::
          {:ok, Run.t()}
          | {:error, :unconfirmed | :not_recorded | :not_draft | :workspace_archived}
  def save(%Run{} = run, %{} = scope, {%User{} = actor, %Workspace{} = workspace}, confirmed) do
    AfterCommit.after_commit(fn ->
      Queries.update_draft_run(run, &opt_in(&1, scope, {actor, workspace}, confirmed))
    end)
  end

  defp opt_in(%Run{scope: scope}, scope, _who, _confirmed), do: {:ok, []}

  defp opt_in(%Run{} = locked, scope, who, %{scope: scope, issue_count: count}) do
    with :ok <- audit(locked, who, count, false), do: {:ok, [scope: scope]}
  end

  defp opt_in(_locked, _scope, _who, _confirmed), do: {:error, :unconfirmed}

  @doc """
  The keys of the restricted issues of `run` that may go to the agent once they
  are to be rewritten: those the rewrite opt-in was made for, and none unless
  both opt-ins were made. Pure.
  """
  @spec rewrite_keys(Run.t()) :: MapSet.t(String.t())
  def rewrite_keys(%Run{options: %{@rewrite_key => %{"keys" => keys}}, scope: scope})
      when is_list(keys),
      do: if(Scope.restricted?(scope), do: MapSet.new(keys), else: MapSet.new())

  def rewrite_keys(%Run{}), do: MapSet.new()

  @doc "Whether any restricted issue of `run` may go to the agent (`rewrite_keys/1`). Pure."
  @spec rewrite?(Run.t()) :: boolean()
  def rewrite?(%Run{} = run), do: not (run |> rewrite_keys() |> Enum.empty?())

  @doc """
  Lets the agent rewrite the restricted issues `keys` of the `fetched` `run`,
  the ones the importer was shown as held (`summary/2`).

  The caller's role is read again (`:choose_paths`). `:unconfirmed` when `keys`
  are not exactly the issues held now, so none is sent that was not shown;
  `:nothing_restricted` when none is held and no choice was made, as when
  restricted issues were not imported; `:not_fetched` once Import was pressed;
  `:not_recorded` when the audit row could not be stored. A run that holds none
  back because it allows them already is returned as it is. Issues allowed
  before stay allowed. The run's other open pages are told. Options: `:surface`
  (default `:context`).

  An epic or group whose issues were all held can still have an earlier Leave
  in Jira stored, which its row does not show. That choice is dropped here, or
  the issues just allowed would not be sent after all.
  """
  @spec allow_rewrite(Accounts.Scope.t() | nil, Run.t(), [String.t()], keyword()) ::
          {:ok, Run.t()}
          | {:error,
             Imports.run_error()
             | :not_fetched
             | :nothing_restricted
             | :unconfirmed
             | :not_recorded}
  def allow_rewrite(scope, %Run{} = run, keys, opts \\ []) when is_list(keys) do
    with {:ok, who} <- rights(scope, run, opts) do
      # What was fetched does not change while the run is `fetched`.
      items = Staging.split_items(run)

      AfterCommit.after_commit(fn ->
        Queries.update_fetched_run(run, &allow(&1, items, keys, who))
      end)
      |> tell_pages()
    end
  end

  defp allow(%Run{} = locked, items, keys, who) do
    rows = Paths.split_rows(locked, items)
    held = held_keys(rows)

    cond do
      held == [] and rewrite?(locked) -> {:ok, []}
      held == [] -> {:error, :nothing_restricted}
      Enum.sort(held) != Enum.sort(keys) -> {:error, :unconfirmed}
      true -> put_rewrite(locked, who, held, rows)
    end
  end

  defp put_rewrite(locked, {actor, _workspace} = who, held, rows) do
    choice = %{
      "by_id" => actor.id,
      "at" => DateTime.utc_now(:second) |> DateTime.to_iso8601(),
      "keys" => locked |> rewrite_keys() |> MapSet.union(MapSet.new(held)) |> Enum.sort()
    }

    holding = for row <- held_rows(rows), do: row.id

    with :ok <- audit(locked, who, length(held), true) do
      options = Paths.put_back(locked.options || %{}, holding)
      {:ok, [options: Map.put(options, @rewrite_key, choice)]}
    end
  end

  @doc """
  Takes `allow_rewrite/4` back, so every restricted issue that has not started
  is held again. Checked as `allow_rewrite/4` is; taking back what was not
  chosen changes nothing and succeeds.
  """
  @spec keep_out(Accounts.Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Run.t()} | {:error, Imports.run_error() | :not_fetched}
  def keep_out(scope, %Run{} = run, opts \\ []) do
    with {:ok, _who} <- rights(scope, run, opts) do
      run
      |> Queries.update_fetched_options(&{:ok, Map.delete(&1, @rewrite_key)})
      |> tell_pages()
    end
  end

  @doc """
  What the Rewrite or import page shows for `run` and its `rows`: the keys held
  from the agent that it could be let have, and the rewrite opt-in when there is
  one, with the name of who chose it and how many issues go to the agent.

  An epic or group left in Jira sends nothing, so its issues are in neither.
  """
  @spec summary(Run.t(), [Paths.row()]) :: %{held: [String.t()], allowed: rewrite_choice() | nil}
  def summary(%Run{} = run, rows), do: %{held: held_keys(rows), allowed: allowed(run, rows)}

  defp held_keys(rows), do: rows |> held_rows() |> Enum.flat_map(& &1.restricted_held)

  defp held_rows(rows), do: Enum.filter(rows, &(&1.restricted_held != [] and going?(&1)))

  defp going?(row), do: is_nil(row.left_in_jira)

  defp allowed(run, rows) do
    if rewrite?(run) do
      choice = Paths.read_choice(run.options[@rewrite_key])
      names = Paths.user_names([choice.by_id])

      Map.merge(choice, %{
        by_name: Map.get(names, choice.by_id),
        issue_count: run |> rewrite_keys() |> sent_count(rows)
      })
    end
  end

  # Without its staged issues a run has no rows, and only the choice is left.
  defp sent_count(keys, []), do: MapSet.size(keys)

  defp sent_count(keys, rows) do
    rows
    |> Enum.filter(&going?/1)
    |> Enum.flat_map(& &1.rewrite)
    |> Enum.count(&MapSet.member?(keys, &1))
  end

  defp tell_pages({:ok, run}) do
    Fetch.broadcast(run)
    {:ok, run}
  end

  defp tell_pages(error), do: error

  defp rights(scope, run, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :choose_paths,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, {fresh.user, workspace}}
    end
  end

  # Counts and ids only: no key and no title of a restricted issue. A choice
  # never takes effect without its record.
  defp audit(run, {actor, workspace}, count, rewrite_allowed) do
    case AuditLog.record_event(:import_restricted_opted_in,
           user_id: actor.id,
           organization_id: workspace.organization_id,
           workspace_id: workspace.id,
           run_id: run.id,
           issue_count: count,
           rewrite_allowed: rewrite_allowed
         ) do
      :ok -> :ok
      :error -> {:error, :not_recorded}
    end
  end
end
