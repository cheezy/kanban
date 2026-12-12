defmodule Kanban.Imports.Source do
  @moduledoc """
  The behaviour every import source implements
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 16.2).

  It exists so the import pipeline never depends on a source's raw shape:
  mapping, preview and writing see only what these callbacks return, and a
  Trello or CSV source can be added later without touching them. Jira Cloud
  (`Kanban.Imports.Sources.JiraCloud`) is the only source today.

  Every callback takes the `Kanban.Imports.Connection` holding the site and
  credential. An implementation never logs the credential, never puts it in
  telemetry metadata and never returns it inside an error.

  Only `c:test_connection/1` is implemented so far. The other callbacks are
  optional until the task that implements each one for Jira Cloud removes it
  from `@optional_callbacks`. `c:fetch_page/3` returns plain maps until the
  common item struct (`Kanban.Imports.Item`, section 8) exists.
  """

  @typedoc "The connection to read from."
  @type conn :: Kanban.Imports.Connection.t()

  @typedoc "What to import: containers, groupings and filters (section 6)."
  @type scope :: map()

  @doc """
  Checks the connection and returns the site's title and the name of the
  account the credential belongs to, so the importer can see they connected
  the right site with the right account.
  """
  @callback test_connection(conn()) ::
              {:ok, %{site: String.t(), account: String.t()}} | {:error, term()}

  @doc "The containers (for Jira, projects and boards) the account can read."
  @callback list_containers(conn()) :: {:ok, [map()]} | {:error, term()}

  @doc "The groupings (for Jira, epics) in the given containers."
  @callback list_groupings(conn(), container_refs :: [String.t()]) ::
              {:ok, [map()]} | {:error, term()}

  @doc "How many items `scope` selects, in total and by status category."
  @callback count(conn(), scope()) ::
              {:ok, %{total: non_neg_integer(), by_category: map()}} | {:error, term()}

  @doc "One page of normalised items, and the cursor of the next page (nil after the last)."
  @callback fetch_page(conn(), scope(), cursor :: term() | nil) ::
              {:ok, [map()], next_cursor :: term() | nil} | {:error, term()}

  @doc "Every comment on one item."
  @callback fetch_comments(conn(), external_id :: String.t()) :: {:ok, [map()]} | {:error, term()}

  @doc "The fields the items in `scope` carry, for mapping (section 11)."
  @callback field_catalog(conn(), scope()) :: {:ok, [map()]} | {:error, term()}

  @doc "The columns of a board, in order."
  @callback board_layout(conn(), container_ref :: String.t()) ::
              {:ok, [map()]} | {:error, :not_a_board}

  # Each entry is removed by the task that implements it for Jira Cloud.
  @optional_callbacks list_containers: 1,
                      list_groupings: 2,
                      count: 2,
                      fetch_page: 3,
                      fetch_comments: 2,
                      field_catalog: 2,
                      board_layout: 2
end
