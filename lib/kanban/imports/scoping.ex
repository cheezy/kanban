defmodule Kanban.Imports.Scoping do
  @moduledoc """
  What the Scope page of a draft run reads from Jira and saves
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6 and 18). The page calls
  them through the delegates in `Kanban.Imports`: `save_scope/4`,
  `list_scope_projects/3`, `list_scope_boards/3`, `list_scope_filters/3`,
  `scope_choices/4` and `scope_total/4`.

  Every function but `max_issues/0` takes the caller's scope and the run, and
  re-reads the person's account and role for the run's workspace first
  (`Kanban.Imports.reload/2`, then `authorize/4` for `:start_run`, with the
  run's id on a refusal's audit row). The run's connection is then loaded with
  its token, which never leaves the call. Jira and client errors come back as
  `{:source, reason}`.

  Typed JQL is asked about before it is saved or counted, in two steps. Jira
  parses the text on its own
  (`Kanban.Imports.Sources.JiraCloud.JqlCheck`), then counts the whole query
  the run would send (`Kanban.Imports.Scope.to_jql/1`): Jira can read a query
  that names a project it does not have, but refuses to run it.
  """

  alias Ecto.Changeset
  alias Kanban.Accounts
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.RestrictedOptIn
  alias Kanban.Imports.Run
  alias Kanban.Imports.Scope
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.JqlCheck

  # Issues per run (section 6.3).
  @default_max_issues 20_000

  @typedoc """
  Why Jira was not asked, or did not answer with what was wanted: a refusal,
  a missing connection, or `{:source, reason}`.
  """
  @type source_error :: Imports.connection_error() | Imports.run_error()

  @doc """
  The most issues one run may fetch: `config :kanban, Kanban.Imports,
  max_issues:`, #{@default_max_issues} by default.
  """
  @spec max_issues() :: pos_integer()
  def max_issues do
    :kanban
    |> Application.get_env(Imports, [])
    |> Keyword.get(:max_issues, @default_max_issues)
  end

  @doc """
  Saves what a `draft` run will fetch: `attrs` as
  `Kanban.Imports.Scope.changeset/1` takes them.

  Typed JQL is checked with Jira first, and nothing is saved when Jira
  refuses it: `{:error, {:jql, reason}}`
  (`t:Kanban.Imports.Sources.JiraCloud.JqlCheck.refusal/0`), with Jira's
  messages in the language of `opts[:locale]`. Any other choice sends no
  request, unless it opts in to restricted issues. The scope is written only
  while the run is still `draft`.

  A choice that opts in to restricted issues (`Kanban.Imports.Scope.restricted?/1`)
  and is not the one the run already holds has to be confirmed first
  (`Kanban.Imports.RestrictedOptIn.save/4`). Nothing is saved, and
  `{:error, {:confirm_restricted, confirmation}}` says what to confirm: the
  scope, and about how many restricted issues Jira says it brings. The same
  call with `confirmed: confirmation` then saves it and writes the audit row.
  When Jira cannot count them, nothing is saved either.

  Returns `{:ok, run}`, `{:error, changeset}` for an invalid selection,
  `{:error, :not_draft}`, `{:error, :workspace_archived}`, a refusal
  (`t:Kanban.Imports.run_error/0`), or, for a choice Jira is asked about, an
  error as for `list_projects/3`. Options: `:surface` (default `:context`),
  `:locale` (default `"en"`) and `:confirmed`.
  """
  @spec save_scope(Accounts.Scope.t() | nil, Run.t(), map(), keyword()) ::
          {:ok, Run.t()}
          | {:error,
             Changeset.t()
             | JqlCheck.refusal()
             | source_error()
             | :not_draft
             | {:confirm_restricted, RestrictedOptIn.confirmation()}}
  def save_scope(scope, %Run{} = run, attrs, opts \\ []) when is_map(attrs) do
    with {:ok, stored} <- with_rights(scope, run, opts, &checked(&1, run, attrs, opts)),
         do: store(scope, run, stored, opts)
  end

  # Jira can take a while to check the choice, so the role is read again.
  defp store(scope, run, stored, opts) do
    with_rights(scope, run, opts, fn workspace ->
      if Scope.restricted?(stored),
        do: store_restricted(workspace, run, stored, {scope.user, opts[:confirmed]}),
        else: Queries.update_draft_scope(run, stored)
    end)
  end

  defp store_restricted(workspace, run, stored, {actor, confirmed}) do
    case RestrictedOptIn.save(run, stored, {actor, workspace}, confirmed) do
      {:error, :unconfirmed} -> to_confirm(workspace, run, stored)
      result -> result
    end
  end

  defp to_confirm(workspace, run, stored) do
    with {:ok, connection} <- run_connection(workspace, run),
         {:ok, jql} <- Scope.restricted_jql(stored),
         {:ok, count} <- connection |> JiraCloud.approximate_count(jql) |> source_result() do
      {:error, {:confirm_restricted, %{scope: stored, issue_count: count}}}
    end
  end

  @doc """
  The Jira projects the run's connection can read, each with its count of
  open, unrestricted issues (`Kanban.Imports.Sources.JiraCloud.list_projects/1`).

  Returns `{:ok, projects}`, `{:error, :connection_not_found}` when the run
  has no connection or its connection is gone, `{:error, {:source, reason}}`
  when Jira or the client refuses (no usable token gives `{:source,
  :token_missing}`), or a refusal.
  """
  @spec list_projects(Accounts.Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, [JiraCloud.project()]} | {:error, source_error()}
  def list_projects(scope, %Run{} = run, opts \\ []),
    do: with_source(scope, run, opts, &JiraCloud.list_projects/1)

  @doc """
  The boards the run's connection can see, and those it cannot use
  (`Kanban.Imports.Sources.JiraCloud.list_boards/1`). Errors as for
  `list_projects/3`.
  """
  @spec list_boards(Accounts.Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, %{boards: [JiraCloud.Boards.board()], skipped: [JiraCloud.Boards.skipped()]}}
          | {:error, source_error()}
  def list_boards(scope, %Run{} = run, opts \\ []),
    do: with_source(scope, run, opts, &JiraCloud.list_boards/1)

  @doc """
  The saved filters the run's connection can see, and those it cannot use
  (`Kanban.Imports.Sources.JiraCloud.list_filters/1`). Errors as for
  `list_projects/3`.
  """
  @spec list_filters(Accounts.Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, %{filters: [JiraCloud.Boards.filter()], skipped: [JiraCloud.Boards.skipped()]}}
          | {:error, source_error()}
  def list_filters(scope, %Run{} = run, opts \\ []),
    do: with_source(scope, run, opts, &JiraCloud.list_filters/1)

  @doc """
  What the Scope page shows for the chosen projects: their epics with open
  counts, and how many of their issues are restricted (skipped, unless the
  importer opts in to them).
  Returns `{:ok, %{epics: epics, restricted_count: count}}`, or an error as
  for `list_projects/3` (a key that is not a project key gives
  `{:source, :invalid_key}`, and nothing is sent).
  """
  @spec choices(Accounts.Scope.t() | nil, Run.t(), [String.t()], keyword()) ::
          {:ok, %{epics: [JiraCloud.epic()], restricted_count: non_neg_integer()}}
          | {:error, source_error()}
  def choices(scope, %Run{} = run, project_keys, opts \\ []) when is_list(project_keys) do
    with_source(scope, run, opts, fn connection ->
      with {:ok, epics} <- JiraCloud.list_epics(connection, project_keys),
           {:ok, count} <- JiraCloud.restricted_count(connection, project_keys) do
        {:ok, %{epics: epics, restricted_count: count}}
      end
    end)
  end

  @doc """
  About how many issues the selection `attrs` would fetch, the chosen done
  work included, and the most a run may (`max_issues/0`). Jira's count is
  approximate. An issue that two chosen boards both hold is counted once.

  Nothing is saved. Returns `{:ok, %{count: count, limit: limit, warnings:
  warnings}}`, with what Jira warned about typed JQL that it runs all the same
  (none for any other choice), or the errors of `save_scope/4` that are not
  about saving. `{:error, :boards_changed}` is for a chosen board that shows
  another filter in Jira than the one in `attrs`, or can no longer be opened:
  the boards have to be listed again.
  """
  @spec total(Accounts.Scope.t() | nil, Run.t(), map(), keyword()) ::
          {:ok, %{count: non_neg_integer(), limit: pos_integer(), warnings: [String.t()]}}
          | {:error, Changeset.t() | JqlCheck.refusal() | source_error() | :boards_changed}
  def total(scope, %Run{} = run, attrs, opts \\ []) when is_map(attrs) do
    with_rights(scope, run, opts, fn workspace ->
      with {:ok, connection} <- run_connection(workspace, run),
           {:ok, counted} <- counted(connection, attrs, opts) do
        {:ok, %{count: counted.count, limit: max_issues(), warnings: counted.warnings}}
      end
    end)
  end

  # -- checking a selection ----------------------------------------------------

  # The selection as it is stored; only typed JQL needs Jira for that.
  defp checked(workspace, run, attrs, opts) do
    case Scope.changeset(attrs) do
      %Changeset{params: %{"by" => "jql"}} ->
        with {:ok, connection} <- run_connection(workspace, run),
             {:ok, counted} <- counted(connection, attrs, opts) do
          {:ok, counted.stored}
        end

      _another_way ->
        Scope.new(attrs)
    end
  end

  defp counted(connection, attrs, opts) do
    with {:ok, warnings} <- parsed(connection, Scope.changeset(attrs), opts),
         {:ok, stored} <- current(connection, attrs),
         {:ok, jql} <- Scope.to_jql(stored) do
      connection |> JiraCloud.approximate_count(jql) |> count_result(stored, warnings)
    end
  end

  # The selection as it is stored, while its boards still show their filters.
  defp current(connection, attrs) do
    with {:ok, stored} <- attrs |> Scope.new() |> new_result(),
         :ok <- boards_unchanged(connection, stored),
         do: {:ok, stored}
  end

  # A board is fetched by the filter it had when it was listed.
  defp boards_unchanged(connection, %{"by" => "boards", "boards" => boards}) do
    case JiraCloud.check_boards(connection, boards) do
      {:error, reason} when reason != :boards_changed -> {:error, {:source, reason}}
      result -> result
    end
  end

  defp boards_unchanged(_connection, _stored), do: :ok

  # Text Jira accepted on its own but Stride will not put in parentheses.
  defp new_result({:error, %Changeset{params: %{"by" => "jql"}} = changeset}) do
    if Keyword.has_key?(changeset.errors, :jql),
      do: {:error, {:jql, {:refused, []}}},
      else: {:error, changeset}
  end

  defp new_result(result), do: result

  # Jira is asked before Scope.new/1 is, so that it is Jira's message a broken
  # query is refused with.
  defp parsed(connection, %Changeset{params: %{"by" => "jql"} = params}, opts) do
    case JqlCheck.check(connection, params["jql"], Keyword.get(opts, :locale, "en")) do
      {:error, {:jql, _reason}} = refused -> refused
      result -> source_result(result)
    end
  end

  defp parsed(_connection, _changeset, _opts), do: {:ok, []}

  defp count_result({:ok, count}, stored, warnings),
    do: {:ok, %{stored: stored, count: count, warnings: warnings}}

  # Jira read the query, perhaps with a warning, but will not run it.
  defp count_result({:error, :invalid_jql}, %{"by" => "jql"}, warnings),
    do: {:error, {:jql, {:refused, warnings}}}

  defp count_result(error, _stored, _warnings), do: source_result(error)

  # -- rights and the connection ---------------------------------------------

  defp with_source(scope, run, opts, fun) do
    with_rights(scope, run, opts, fn workspace ->
      with {:ok, connection} <- run_connection(workspace, run),
           do: connection |> fun.() |> source_result()
    end)
  end

  # The role is checked as :start_run: the run's draft is still being set up.
  defp with_rights(scope, run, opts, fun) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :start_run,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      fun.(workspace)
    end
  end

  defp run_connection(_workspace, %Run{connection_id: nil}), do: {:error, :connection_not_found}

  defp run_connection(workspace, %Run{connection_id: id}) do
    case Queries.load_credential(workspace, id) do
      {:ok, connection} -> {:ok, connection}
      {:error, :not_found} -> {:error, :connection_not_found}
      {:error, :token_missing} -> {:error, {:source, :token_missing}}
    end
  end

  defp source_result({:ok, result}), do: {:ok, result}
  defp source_result({:error, reason}), do: {:error, {:source, reason}}
end
