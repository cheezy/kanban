defmodule Kanban.Imports.FileChoice do
  @moduledoc """
  Whether an import copies the Jira files of its issues or leaves them all in
  Jira (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 14.3).

  The Preview page offers the choice while the run is `fetched`. It is kept
  under `"files"` in the run's `options`: `"link_only"` for **Link to Jira
  only**, and no key at all for the default, which copies. Import moves the
  run past `fetched`, so the choice cannot change under a job that copies.

  Link to Jira only holds for the whole run: no file is downloaded for an
  issue imported as a task (`Kanban.Imports.Attachments`), nor for one that
  is rewritten (`Kanban.Imports.Rewrite.Freeze`). Both sort their files with
  `Kanban.Imports.Rewrite.SourceFiles.plan/2`, which refuses each one that
  would have been copied with the reason `:link_only`.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run

  @key "files"
  @link_only "link_only"

  @type choice :: :copy | :link_only

  @doc "Whether `run` leaves every file in Jira. Anything but that choice copies."
  @spec link_only?(Run.t()) :: boolean()
  def link_only?(%Run{options: %{@key => @link_only}}), do: true
  def link_only?(%Run{}), do: false

  @doc """
  Stores `choice` on `run`. The caller's role is checked as for the other
  choices about a fetched run (`Kanban.Imports.Paths.authorize_choice/3`),
  then the workspace and the run's status, under their locks
  (`Kanban.Imports.Queries.update_fetched_options/2`): `:not_fetched` once
  Import was pressed, `:stale` when the run is gone. The other open pages of
  the run are told (`Kanban.Imports.Fetch.broadcast/1`). Options: `:surface`
  (default `:context`).
  """
  @spec choose(Scope.t() | nil, Run.t(), choice(), keyword()) ::
          {:ok, Run.t()} | {:error, Imports.run_error() | :not_fetched}
  def choose(scope, %Run{} = run, choice, opts \\ []) when choice in [:copy, :link_only] do
    with {:ok, _actor} <- Paths.authorize_choice(scope, run, opts),
         {:ok, chosen} <- Queries.update_fetched_options(run, &{:ok, put(&1, choice)}) do
      Fetch.broadcast(chosen)
      {:ok, chosen}
    end
  end

  defp put(options, :link_only), do: Map.put(options, @key, @link_only)
  defp put(options, :copy), do: Map.delete(options, @key)
end
