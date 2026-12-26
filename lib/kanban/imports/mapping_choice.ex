defmodule Kanban.Imports.MappingChoice do
  @moduledoc """
  The mapping an org-admin chose for a run on the Mapping page
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 10 and 11.5).

  A run keeps only what was changed, in `mapping`, and counts the changes in
  `mapping_version`. The preview, Import and the writer read it through
  `Kanban.Imports.Mapping.Overlay`, so what the preview shows is what Import
  writes. It can change only while the run is `fetched`: Import moves the run on,
  so the mapping cannot change under a job that writes.

  `save/5` trusts nothing but the values it is sent. The caller's role is read
  again (`Kanban.Imports.Paths.authorize_choice/3`), and what a value may become
  is worked out from the staged issues while the run's row is locked
  (`Kanban.Imports.Mapping.Validation`). A page also sends the version it was
  opened with, so one opened before another save is refused rather than
  overwriting it.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Edit
  alias Kanban.Imports.Mapping.Overlay
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.Mapping.Validation
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging

  @typedoc """
  Why a mapping was not saved: every reason the change breaks a rule,
  `:mapping_changed` when the mapping was saved from another page since, or
  a run error.
  """
  @type error ::
          {:refused, [Validation.reason()]}
          | :mapping_changed
          | :not_fetched
          | Imports.run_error()

  @doc """
  The run `run_id` and what the Mapping page lists for it, or a nil overview
  once the run is no longer `fetched`. `{:error, :not_found}` as for
  `Kanban.Imports.get_run/2`. Reads every staged issue, so call it from a task.
  """
  @spec load(Scope.t() | nil, integer()) ::
          {:ok, %{run: Run.t(), overview: Overview.t() | nil}} | {:error, :not_found}
  def load(scope, run_id) when is_integer(run_id) do
    with {:ok, run} <- Imports.get_run(scope, run_id), do: {:ok, %{run: run, overview: view(run)}}
  end

  defp view(%Run{status: :fetched} = run), do: run |> items() |> Overview.build(run.mapping)
  defp view(%Run{}), do: nil

  @doc """
  Stores `change` on `run`, provided its `mapping_version` is still `version`.

  Returns `{:ok, run}`. The version goes up by one, and the other open pages
  of the run are told (`Kanban.Imports.Fetch.broadcast/1`), only when the
  mapping really changed. Options: `:surface` (default `:context`).
  """
  @spec save(Scope.t() | nil, Run.t(), integer(), Validation.change(), keyword()) ::
          {:ok, Run.t()} | {:error, error()}
  def save(scope, %Run{} = run, version, change, opts \\ []) do
    with {:ok, _actor} <- Paths.authorize_choice(scope, run, opts),
         {:ok, saved} <- Queries.update_fetched_run(run, &change(&1, version, change)) do
      if saved.mapping_version != version, do: Fetch.broadcast(saved)
      {:ok, saved}
    end
  end

  defp change(%Run{mapping_version: version} = run, version, change) do
    staged = Staging.mapping_items(run)
    items = Planner.imported_items(run, staged)
    mapping = Overlay.build(items, run.mapping)

    with :ok <- Validation.check(change, mapping, Validation.type_rules(items)),
         edits = put(run, change, Overlay.defaults(items, run.mapping), mapping),
         :ok <- check_labels(change, mapping, {run, edits}, staged) do
      {:ok, edits}
    else
      {:error, reasons} -> {:error, {:refused, reasons}}
    end
  end

  defp change(%Run{}, _version, _change), do: {:error, :mapping_changed}

  defp put(run, change, defaults, mapping) do
    stored = Overlay.read!(run.mapping)

    case Edit.put(stored, change, defaults, mapping) do
      ^stored ->
        []

      edited ->
        [mapping: Mapping.to_stored(edited), mapping_version: run.mapping_version + 1]
    end
  end

  # Only the columns of the statuses decide which labels there are, and which
  # epics are imported with their issues (`Kanban.Imports.Rewrite.Split`).
  defp check_labels({:statuses, _columns}, before, {run, edits}, staged) do
    edited = struct!(run, edits)

    edited
    |> Planner.imported_items(staged)
    |> Overlay.build(edited.mapping)
    |> then(&Validation.check_labels(before, &1))
  end

  defp check_labels(_change, _before, _saved, _staged), do: :ok

  defp items(run), do: Planner.imported_items(run, Staging.mapping_items(run))
end
