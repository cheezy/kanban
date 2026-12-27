defmodule Kanban.Imports.Paths do
  @moduledoc """
  The choice made on the **Rewrite or import** page (`/imports/:id/paths`)
  of a fetched run (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.2,
  6A.3 and 17).

  `list_paths/2` reads the run's staged items (only the fields the split
  needs, `Kanban.Imports.Staging.split_items/1`) and returns one row per
  entry of `Kanban.Imports.Rewrite.Split`: one per epic and one per
  project's issues with no epic, with the counts, the path and the
  not-started keys that would be rewritten. While the run is `fetched` it also
  gives each row's quality signals (`Kanban.Imports.Rewrite.Signals`).
  Not-started work is never imported directly; an org-admin may only leave it
  in Jira. Restricted issues that have not started are neither, until an
  org-admin lets the agent have them (`Kanban.Imports.RestrictedOptIn`).

  `leave_in_jira/5` records that choice for one row, with a required reason,
  the user who made it and when, in the run's `options` under
  `"left_in_jira"`:

      %{"left_in_jira" => %{
          "STRA-1" => %{"epic_key" => "STRA-1", "project" => "STRA",
                        "reason" => "...", "by_id" => 7, "at" => "2026-12-13T10:00:00Z"},
          "no_epic:STRA" => %{"epic_key" => nil, "project" => "STRA", ...}}}

  A row is named by its epic key, or `"no_epic:<project>"` for a project's
  issues with no epic; a Jira key never holds a colon, so the two never
  collide. `undo_leave/4` puts a row back. Both are allowed only while the
  run is `fetched` (Import has not been pressed), and re-read the caller's
  org-admin role at call time (`Kanban.Imports.reload/2`, then
  `Kanban.Imports.authorize/4` as `:choose_paths`), so `created_by_id` on
  the run grants nothing and someone demoted since the page opened is
  refused with an `import_action_refused` audit row. The run's other open pages
  are told of each choice (`Kanban.Imports.Fetch.broadcast/1`).

  The reason is free text. It is stored on the run only; the
  `import_rewrite_left_in_jira` audit row that carries it as
  `left_in_jira_reason` is written when Import creates the rewrite (design
  section 21.2), and it never reaches telemetry. Row ids and keys come from
  untrusted Jira text and are compared as strings, never turned into atoms.
  """

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.RestrictedOptIn
  alias Kanban.Imports.Rewrite.Signals
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging

  @options_key "left_in_jira"
  @no_epic_prefix "no_epic:"

  # Long enough for a sentence or two of why; the audit log keeps up to 2,000.
  @reason_max 500

  @typedoc """
  What the page shows for one epic or no-epic group. Its `path` is `:closed`
  only when nothing of the row is written: a run that imports all closed work
  writes it, archived, so the path is `:import`. `restricted_held` has the
  restricted issues kept from the agent, which no path writes.
  """
  @type row :: %{
          id: String.t(),
          epic_key: String.t() | nil,
          epic_title: String.t() | nil,
          project: String.t(),
          path: Split.path(),
          counts: Split.counts(),
          import: [String.t()],
          rewrite: [String.t()],
          restricted_held: [String.t()],
          leavable?: boolean(),
          left_in_jira: left() | nil
        }

  @typedoc """
  A run with its rows, the quality signals of each row that has any, by row id,
  and what is chosen about its restricted issues.
  """
  @type page :: %{
          run: Run.t(),
          rows: [row()],
          signals: %{String.t() => Signals.counts()},
          restricted: %{held: [String.t()], allowed: RestrictedOptIn.rewrite_choice() | nil}
        }

  @typedoc "A row left in Jira: the reason, who chose it and when."
  @type left :: %{
          reason: String.t(),
          by_id: integer() | nil,
          by_name: String.t() | nil,
          at: DateTime.t() | nil
        }

  @typedoc """
  Why a choice was not saved: a reason that is blank or too long, a row that
  is not in the run's split or has nothing to rewrite, a run that is no
  longer `fetched`, or a run error (`t:Kanban.Imports.run_error/0`).
  """
  @type error ::
          :reason_required
          | :reason_too_long
          | :unknown_group
          | :not_fetched
          | Imports.run_error()

  @doc "The longest reason `leave_in_jira/5` accepts, in characters."
  @spec reason_max() :: pos_integer()
  def reason_max, do: @reason_max

  @doc """
  The run `run_id` with its rows, in the order of
  `Kanban.Imports.Rewrite.Split.split/2`, and the quality signals of their
  not-started issues (`Kanban.Imports.Rewrite.Signals`) by row id. The signals
  help choose what to leave in Jira, so they are read only while that choice is
  open: `signals` is empty for a run that is not `fetched`. `restricted` is
  `Kanban.Imports.RestrictedOptIn.summary/2`.
  `{:error, :not_found}` for anyone who cannot import into the scope's
  destination workspace (`Kanban.Imports.get_run/2`). Writes nothing.
  """
  @spec list_paths(Scope.t() | nil, integer()) ::
          {:ok, page()} | {:error, :not_found}
  def list_paths(scope, run_id) when is_integer(run_id) do
    with {:ok, run} <- Imports.get_run(scope, run_id) do
      items = Staging.split_items(run)
      rows = run |> split_rows(items) |> with_names()

      {:ok,
       %{
         run: run,
         rows: rows,
         signals: signals(run, rows, items),
         restricted: RestrictedOptIn.summary(run, rows)
       }}
    end
  end

  # An issue's age is counted from the fetch, the last time Jira was asked.
  defp signals(%Run{status: :fetched} = run, rows, items) do
    as_of = run.last_fetched_at || DateTime.utc_now(:second)
    issue_signals = Staging.map_not_started(run, &Signals.issue_signals(&1, as_of))
    titles = Map.new(items, &{&1.key, &1.data["title"]})
    Signals.by_row(rows, issue_signals, titles, sub_task_counts(items))
  end

  defp signals(_run, _rows, _items), do: %{}

  defp sub_task_counts(items) do
    items
    |> Enum.filter(&(&1.data["kind"] == "subtask"))
    |> Enum.frequencies_by(& &1.parent_key)
  end

  @doc """
  Leaves the not-started work of the row `group` (see the moduledoc) in
  Jira, with `reason`, recording the caller and the time in the run's
  `options`. For a row that also holds started or done work, only the
  not-started work stays in Jira.

  Checked in this order: the caller's role (`:choose_paths`), the reason
  (trimmed; blank gives `:reason_required`, over `reason_max/0` characters
  `:reason_too_long`), the row (it must be in the run's split and have work
  to rewrite, else `:unknown_group`), then, in one transaction, the
  workspace under a share lock on its row (`:workspace_archived`) and the
  run's status under a lock on the run (`:not_fetched`, or `:stale` when it
  is gone). Leaving a row already left replaces its reason.
  Options: `:surface` (default `:context`).
  """
  @spec leave_in_jira(Scope.t() | nil, Run.t(), String.t(), String.t() | nil, keyword()) ::
          {:ok, Run.t()} | {:error, error()}
  def leave_in_jira(scope, %Run{} = run, group, reason, opts \\ []) when is_binary(group) do
    with {:ok, actor} <- authorize_choice(scope, run, opts),
         {:ok, id, choice} <- build_choice(run, group, reason, actor) do
      store_choice(run, id, choice)
    end
  end

  defp store_choice(run, id, choice), do: store(run, &put_left(&1, id, choice))

  # The run's other open pages are told, since the choice changes the preview.
  defp store(run, change) do
    with {:ok, chosen} <- Queries.update_fetched_options(run, &{:ok, change.(&1)}) do
      Fetch.broadcast(chosen)
      {:ok, chosen}
    end
  end

  # The reason is checked before the row, so a blank reason never loads the
  # staged items.
  defp build_choice(run, group, reason, %User{id: user_id}) do
    with {:ok, reason} <- validate_reason(reason),
         {:ok, row} <- leavable_row(run, group) do
      {:ok, row.id,
       %{
         "epic_key" => row.epic_key,
         "project" => row.project,
         "reason" => reason,
         "by_id" => user_id,
         "at" => DateTime.utc_now(:second) |> DateTime.to_iso8601()
       }}
    end
  end

  @doc """
  Puts the row `group` back, so its not-started work is rewritten again.
  The role and the run's status are checked as for `leave_in_jira/5`;
  putting back a row that is not left changes nothing and succeeds.
  Options: `:surface` (default `:context`).
  """
  @spec undo_leave(Scope.t() | nil, Run.t(), String.t(), keyword()) ::
          {:ok, Run.t()} | {:error, Imports.run_error() | :not_fetched}
  def undo_leave(scope, %Run{} = run, group, opts \\ []) when is_binary(group) do
    with {:ok, _actor} <- authorize_choice(scope, run, opts),
         do: store(run, &put_back(&1, [group]))
  end

  @doc """
  The id of a Split entry: its epic key, or `"no_epic:<project>"` for a
  project's issues with no epic.
  """
  @spec group_id(%{epic_key: String.t() | nil, project: String.t()}) :: String.t()
  def group_id(%{epic_key: epic_key}) when is_binary(epic_key), do: epic_key
  def group_id(%{project: project}), do: @no_epic_prefix <> project

  # -- rows ---------------------------------------------------------------------

  @doc """
  The rows of `run` for `staged_items`, its staged items (at least the
  fields `Kanban.Imports.Rewrite.Split` reads, and `data["title"]` for an
  epic's title), with each row left in Jira read from the run's `options`. A row
  with nothing to rewrite, as a changed mapping can leave an epic, is not left.
  Pure: who left a row is given as `by_id` only, and `by_name` is nil. The
  Rewrite or import page and the preview both read their rows from here,
  so the two show the same epics.
  """
  @spec split_rows(Run.t(), [StagedItem.t()]) :: [row()]
  def split_rows(%Run{} = run, staged_items) when is_list(staged_items) do
    titles = epic_titles(staged_items)
    left = left_choices(run)
    closed = closed_path(run)

    run
    |> Split.split(staged_items)
    |> Enum.map(&row(&1, titles, left, closed))
  end

  # Work closed without being done is written, archived, only when the run
  # imports all closed work.
  defp closed_path(run),
    do: if(Imports.Scope.chosen(run.scope).closed_work == "all", do: :import, else: :closed)

  defp with_names(rows) do
    names =
      rows
      |> Enum.flat_map(&List.wrap(&1.left_in_jira))
      |> Enum.map(& &1.by_id)
      |> user_names()

    Enum.map(rows, &with_name(&1, names))
  end

  defp row(entry, titles, left, closed) do
    id = group_id(entry)

    %{
      id: id,
      epic_key: entry.epic_key,
      epic_title: entry.epic_key && Map.get(titles, entry.epic_key),
      project: entry.project,
      path: if(entry.path == :closed, do: closed, else: entry.path),
      counts: entry.counts,
      import: entry.import,
      rewrite: entry.rewrite,
      restricted_held: entry.restricted_held,
      leavable?: leavable?(entry),
      left_in_jira: if(leavable?(entry), do: left |> Map.get(id) |> with_by_name())
    }
  end

  defp leavable?(%{path: path}), do: path in [:rewrite, :import_and_rewrite]

  defp epic_titles(items) do
    for %{key: key, data: %{"kind" => "epic", "title" => title}} <- items,
        is_binary(title),
        into: %{},
        do: {key, title}
  end

  @doc """
  The rows of `run` left in Jira, by row id, read from the run's `options`:
  the reason, who chose it (`by_id`) and when. Pure: entries with no reason
  are left out.
  """
  @spec left_choices(Run.t()) :: %{
          String.t() => %{reason: String.t(), by_id: integer() | nil, at: DateTime.t() | nil}
        }
  def left_choices(%Run{options: %{@options_key => left}}) when is_map(left) do
    for {id, %{"reason" => reason} = choice} <- left,
        is_binary(id),
        is_binary(reason),
        into: %{} do
      {id, choice |> read_choice() |> Map.put(:reason, reason)}
    end
  end

  def left_choices(_run), do: %{}

  @doc """
  Who made a choice stored in a run's `options`, and when: its `"by_id"` and
  `"at"`, each nil when it is not what this app stores.
  """
  @spec read_choice(map()) :: %{by_id: integer() | nil, at: DateTime.t() | nil}
  def read_choice(%{} = choice),
    do: %{by_id: integer(choice["by_id"]), at: datetime(choice["at"])}

  defp with_by_name(nil), do: nil
  defp with_by_name(left), do: Map.put(left, :by_name, nil)

  defp with_name(%{left_in_jira: nil} = row, _names), do: row

  defp with_name(%{left_in_jira: left} = row, names),
    do: %{row | left_in_jira: %{left | by_name: Map.get(names, left.by_id)}}

  @doc """
  The display names of the Stride users `ids` (integers; anything else is
  ignored), by id: the user's name, else their Stride account's email.
  A user who no longer exists is left out.
  """
  @spec user_names([term()]) :: %{integer() => String.t()}
  def user_names(ids) do
    ids
    |> Enum.filter(&is_integer/1)
    |> Enum.uniq()
    |> Accounts.list_users_by_ids()
    |> Map.new(&{&1.id, display_name(&1)})
  end

  defp display_name(%User{name: name}) when is_binary(name) and name != "", do: name
  defp display_name(%User{email: email}), do: email

  defp integer(value) when is_integer(value), do: value
  defp integer(_value), do: nil

  defp datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      {:error, _reason} -> nil
    end
  end

  defp datetime(_value), do: nil

  # -- writes -------------------------------------------------------------------

  @doc """
  The caller, read again, when they may choose how the fetched `run` is
  imported (`:choose_paths`): the check behind this module's choices and
  `Kanban.Imports.FileChoice`. Options: `:surface` (default `:context`).
  """
  @spec authorize_choice(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, User.t()} | {:error, Imports.run_error()}
  def authorize_choice(scope, %Run{} = run, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :choose_paths,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, fresh.user}
    end
  end

  @doc """
  Checks a Leave in Jira `reason`, here and on the run page
  (`Kanban.Imports.Rewrites`): `{:ok, trimmed}`, `{:error, :reason_required}`
  for a missing or blank one, or `{:error, :reason_too_long}` past
  `reason_max/0` characters.
  """
  @spec validate_reason(term()) ::
          {:ok, String.t()} | {:error, :reason_required | :reason_too_long}
  def validate_reason(reason) when is_binary(reason) do
    case String.trim(reason) do
      "" -> {:error, :reason_required}
      trimmed -> check_length(trimmed)
    end
  end

  def validate_reason(_reason), do: {:error, :reason_required}

  defp check_length(reason) do
    if String.length(reason) > @reason_max,
      do: {:error, :reason_too_long},
      else: {:ok, reason}
  end

  defp leavable_row(run, group) do
    run
    |> Split.split(Staging.split_items(run))
    |> Enum.find(&(group_id(&1) == group and leavable?(&1)))
    |> case do
      nil -> {:error, :unknown_group}
      entry -> {:ok, %{id: group, epic_key: entry.epic_key, project: entry.project}}
    end
  end

  defp put_left(options, id, choice) do
    left = options |> Map.get(@options_key) |> as_map() |> Map.put(id, choice)
    Map.put(options, @options_key, left)
  end

  @doc """
  The `options` of a run with the rows `ids` no longer left in Jira; ids that
  are not left change nothing. Pure, for a change that another module stores.
  """
  @spec put_back(map(), [String.t()]) :: map()
  def put_back(options, ids) when is_map(options) and is_list(ids) do
    case options do
      %{@options_key => %{} = left} -> %{options | @options_key => Map.drop(left, ids)}
      _none -> options
    end
  end

  defp as_map(%{} = map), do: map
  defp as_map(_other), do: %{}
end
