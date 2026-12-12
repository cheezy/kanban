defmodule Kanban.ImportsFixtures do
  @moduledoc """
  Test helpers for `Kanban.Imports`: Jira connections inserted straight
  through `Repo` with `Kanban.Imports.Connection.changeset/2`, and runs
  inserted in any status, so they write no audit row and make no request to
  Jira.
  """

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Run
  alias Kanban.Repo

  @doc """
  Valid connection attributes, merged with `overrides`. The token is unique
  per call.
  """
  def connection_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        source: :jira_cloud,
        site_url: "https://acme.atlassian.net",
        email: "ana@acme.example",
        api_token: "jira-api-token-#{System.unique_integer([:positive])}"
      },
      Map.new(overrides)
    )
  end

  @doc """
  Inserts a connection for `workspace`, created by `creator` (or by nobody).
  """
  def connection_fixture(workspace, creator \\ nil, overrides \\ %{}) do
    %Connection{workspace_id: workspace.id, created_by_id: creator && creator.id}
    |> Connection.changeset(connection_attrs(overrides))
    |> Repo.insert!()
  end

  @doc """
  Inserts a run for `workspace` straight through `Repo`, in any `status`
  (default `:draft`), so a test can start a run anywhere in its state
  machine. Writes no audit row. `overrides` may set `status`,
  `connection_id`, `created_by_id`, `scope` and `options`.
  """
  def run_fixture(workspace, overrides \\ %{}) do
    %Run{workspace_id: workspace.id}
    |> struct!(Map.new(overrides))
    |> Repo.insert!()
  end

  @doc """
  The Jira client's host resolver in tests: the recorded fixtures' site is
  public, one site resolves to a private address, two public hosts that are
  not single-label `*.atlassian.net` names exercise the client's own host
  rule, and every other host is unknown.
  """
  def resolve("example-site.atlassian.net"), do: {:ok, [{93, 184, 216, 34}]}
  def resolve("foreign-site.example"), do: {:ok, [{93, 184, 216, 36}]}
  def resolve("nested.example-site.atlassian.net"), do: {:ok, [{93, 184, 216, 37}]}
  def resolve("internal-site.atlassian.net"), do: {:ok, [{10, 0, 0, 1}]}
  def resolve(_host), do: {:error, :nxdomain}
end
