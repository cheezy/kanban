defmodule Kanban.ImportsFixtures do
  @moduledoc """
  Test helpers for `Kanban.Imports`: Jira connections inserted straight
  through `Repo` with `Kanban.Imports.Connection.changeset/2`, so they write
  no audit row and make no request to Jira.
  """

  alias Kanban.Imports.Connection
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
end
