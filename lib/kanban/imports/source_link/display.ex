defmodule Kanban.Imports.SourceLink.Display do
  @moduledoc """
  A rewritten task's source links as the task view shows them
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7 and 12): the
  "Written from PAY-88, PAY-91" line and the panel listing each Jira issue
  the task was written from, with the number of its lines the task cites.

  The links are those `Kanban.Imports.Rewrite.Writer` wrote at sign-off
  (`Kanban.Imports.SourceLink`). Every key and URL is untrusted Jira data:
  keys stay strings, and a URL is kept only when it is an `http` or `https`
  URL with a host, so the page never links to anything else.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Columns.Column
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.SourceLink
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @typedoc "One Jira issue a task was written from."
  @type source :: %{
          key: String.t() | nil,
          url: String.t() | nil,
          line_count: non_neg_integer()
        }

  @doc """
  The Jira issues `task` was written from, ordered by key, or `[]` when it
  was not written by a sign-off, its links belong to a rewrite of another
  board, or its column is not loaded.

  Shown to anyone who can see the task, like the import link
  (`Kanban.Imports.TaskLink.Display.task_link_for/2`): this checks no import
  rights. `scope` may be nil.
  """
  @spec source_links_for(Scope.t() | nil, Task.t() | term()) :: [source()]
  def source_links_for(_scope, %Task{id: task_id, column: %Column{board_id: board_id}})
      when is_integer(task_id) and is_integer(board_id) do
    from(l in SourceLink,
      join: r in Rewrite,
      on: r.id == l.rewrite_id,
      where: l.task_id == ^task_id and r.board_id == ^board_id,
      order_by: [asc: l.external_key, asc: l.external_id],
      select: %{key: l.external_key, url: l.external_url, lines: l.covered_lines}
    )
    |> Repo.all()
    |> Enum.map(&source/1)
  end

  def source_links_for(_scope, _task), do: []

  @doc """
  `url` when it is an `http` or `https` URL with a host, else nil.

      iex> Kanban.Imports.SourceLink.Display.safe_url("https://acme.atlassian.net/browse/PAY-88")
      "https://acme.atlassian.net/browse/PAY-88"

      iex> Kanban.Imports.SourceLink.Display.safe_url("javascript:alert(1)")
      nil
  """
  @spec safe_url(term()) :: String.t() | nil
  def safe_url(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        url

      _other ->
        nil
    end
  end

  def safe_url(_url), do: nil

  defp source(%{key: key, url: url, lines: lines}),
    do: %{key: key, url: safe_url(url), line_count: length(lines || [])}
end
