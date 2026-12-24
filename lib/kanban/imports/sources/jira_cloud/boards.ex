defmodule Kanban.Imports.Sources.JiraCloud.Boards do
  @moduledoc """
  The Jira boards (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 6.1) and
  saved filters (its goal G597) a run can be scoped by, for
  `Kanban.Imports.Sources.JiraCloud.list_boards/1` and `list_filters/1`.
  Appendix A lists the requests.

  A board means everything its saved filter matches. The extra sub-filter a
  Kanban board may have, which hides released work unless a board admin
  changed it, is not read, so a board's count can be higher than what the
  board shows.

  `jql` is the filter's own query as Jira returns it, usually with an
  `ORDER BY`. It is another person's text, so it is only returned, never put
  in a query here. The count names the filter by its id instead
  (`filter = 10002`), joined with `JiraCloud.open_and_unrestricted/0`, so it
  means the same as the count of a project. The id must be a number and is
  not quoted: Jira could read a quoted one as another filter's name.

  A board or filter that cannot be used for one of the reasons in
  `t:skip_reason/0` goes in `skipped` and does not fail the listing. Anything
  else does, whichever request it comes from: a `401`, a `429`, a `5xx`, a
  redirect, a transport error, an answer that is not what Jira sends, or any
  error for a page of the list itself.
  """

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Client

  # The largest id this puts in a path or in JQL.
  @id ~r/\A[1-9][0-9]{0,17}\z/

  # How Jira answers for one board or filter the account may not see, or that
  # is gone. The 400 is for GET filter/{id}. None of these was seen on the test
  # site, so all three are taken to mean it.
  @unreadable [:forbidden, :not_found, {:http_status, 400}]

  @typedoc "A board, with the filter it shows and its open, unrestricted issue count."
  @type board :: %{
          id: String.t(),
          name: String.t(),
          type: String.t() | nil,
          filter_id: String.t(),
          jql: String.t(),
          open_count: non_neg_integer()
        }

  @typedoc "A saved filter, with its open, unrestricted issue count."
  @type filter :: %{
          id: String.t(),
          name: String.t(),
          favourite: boolean(),
          jql: String.t(),
          open_count: non_neg_integer()
        }

  @typedoc """
  Why a board or filter is not offered:

    * `:board_unreadable` - the account may not read the board's
      configuration, or the board is gone;
    * `:no_filter` - the board names no filter;
    * `:filter_unreadable` - the account may not see the filter (one shared
      only with a group it is not in, say), or the filter is gone, even if
      only since it was first read;
    * `:no_jql` - the filter has no query;
    * `:invalid_jql` - Jira refuses to run the filter's query, as when it
      names a deleted project, though the filter itself can be read.
  """
  @type skip_reason ::
          :board_unreadable | :no_filter | :filter_unreadable | :no_jql | :invalid_jql

  @typedoc "A board or filter that is not offered."
  @type skipped :: %{id: String.t(), name: String.t(), reason: skip_reason()}

  @doc "See `Kanban.Imports.Sources.JiraCloud.list_boards/1`."
  @spec list_boards(Connection.t()) ::
          {:ok, %{boards: [board()], skipped: [skipped()]}} | {:error, JiraCloud.list_error()}
  def list_boards(%Connection{} = conn) do
    pages = JiraCloud.fetch_pages(conn, "/rest/agile/1.0/board", orderBy: "name")

    with {:ok, boards, skipped} <- resolve(pages, &normalize_board/1, &resolve_board(conn, &1)) do
      {:ok, %{boards: boards, skipped: skipped}}
    end
  end

  @doc "See `Kanban.Imports.Sources.JiraCloud.list_filters/1`."
  @spec list_filters(Connection.t()) ::
          {:ok, %{filters: [filter()], skipped: [skipped()]}} | {:error, JiraCloud.list_error()}
  def list_filters(%Connection{} = conn) do
    # jql and favourite only come when asked for.
    params = [expand: "jql,favourite", orderBy: "id"]
    pages = JiraCloud.fetch_pages(conn, "/rest/api/3/filter/search", params)

    with {:ok, filters, skipped} <- resolve(pages, &normalize_filter/1, &resolve_filter(conn, &1)) do
      {:ok, %{filters: filters, skipped: skipped}}
    end
  end

  @doc "See `Kanban.Imports.Sources.JiraCloud.check_boards/2`."
  @spec check_boards(Connection.t(), [map()]) ::
          :ok | {:error, :boards_changed | JiraCloud.list_error()}
  def check_boards(%Connection{} = conn, boards) when is_list(boards) do
    with {:ok, _same} <- JiraCloud.map_all(boards, &same_filter(conn, &1)), do: :ok
  end

  # -- boards ------------------------------------------------------------------

  defp same_filter(conn, %{"id" => id, "filter_id" => filter_id}) do
    case board_filter_id(conn, %{id: id}) do
      {:ok, ^filter_id} -> {:ok, filter_id}
      {:error, _reason} = error -> error
      _another_or_none -> {:error, :boards_changed}
    end
  end

  defp normalize_board(board) do
    with {:ok, item} <- id_and_name(board) do
      type = if is_binary(board["type"]), do: board["type"]
      {:ok, Map.put(item, :type, type)}
    end
  end

  defp resolve_board(conn, board) do
    with {:ok, filter_id} <- board_filter_id(conn, board),
         {:ok, filter} <- read_filter(conn, filter_id),
         {:ok, jql} <- jql(filter),
         {:ok, count} <- open_count(conn, filter_id) do
      {:ok, Map.merge(board, %{filter_id: filter_id, jql: jql, open_count: count})}
    end
  end

  defp board_filter_id(conn, %{id: id}) do
    path = "/rest/agile/1.0/board/#{id}/configuration"

    with {:ok, configuration} <- read(conn, path, :board_unreadable) do
      case configuration do
        %{"filter" => %{"id" => filter_id}} when filter_id != nil -> id(filter_id)
        _no_filter -> {:skip, :no_filter}
      end
    end
  end

  # One board's or one filter's own answer, or the skip for one the account
  # may not read.
  defp read(conn, path, unreadable) do
    case Client.get(conn, path) do
      {:ok, answer} when is_map(answer) -> {:ok, answer}
      {:ok, _other} -> {:error, :invalid_response}
      {:error, reason} when reason in @unreadable -> {:skip, unreadable}
      {:error, _reason} = error -> error
    end
  end

  # -- filters -----------------------------------------------------------------

  defp normalize_filter(filter) do
    with {:ok, item} <- id_and_name(filter) do
      {:ok, Map.merge(item, %{favourite: filter["favourite"] == true, jql: filter["jql"]})}
    end
  end

  defp resolve_filter(conn, filter) do
    with {:ok, _jql} <- jql(%{"jql" => filter.jql}),
         {:ok, count} <- open_count(conn, filter.id) do
      {:ok, Map.put(filter, :open_count, count)}
    end
  end

  # -- both --------------------------------------------------------------------

  # Checks every fetched item with `normalize`, then resolves one after
  # another with `fun`, stopping at the first error. An item whose answer is
  # `{:skip, reason}` goes in the second list. Both lists are sorted by name,
  # ignoring case. An item two pages both hold, because the list changed
  # between the two requests, is kept once.
  defp resolve({:error, _reason} = error, _normalize, _fun), do: error

  defp resolve({:ok, raw}, normalize, fun) do
    with {:ok, items} <- JiraCloud.map_all(raw, normalize),
         {:ok, tagged} <- items |> once_each() |> JiraCloud.map_all(&tag(fun.(&1), &1)) do
      {:ok, tagged(tagged, :listed), tagged(tagged, :skipped)}
    end
  end

  defp once_each(items), do: Enum.uniq_by(items, & &1.id)

  defp tag({:ok, listed}, _item), do: {:ok, {:listed, listed}}

  defp tag({:skip, reason}, item),
    do: {:ok, {:skipped, %{id: item.id, name: item.name, reason: reason}}}

  defp tag({:error, _reason} = error, _item), do: error

  defp tagged(tagged, wanted) do
    items = for {^wanted, item} <- tagged, do: item
    Enum.sort_by(items, &{String.downcase(&1.name), String.to_integer(&1.id)})
  end

  defp open_count(conn, filter_id) do
    jql = "filter = #{filter_id} AND #{JiraCloud.open_and_unrestricted()}"

    case JiraCloud.approximate_count(conn, jql) do
      {:error, reason} when reason in [:forbidden, :not_found] -> {:skip, :filter_unreadable}
      {:error, :invalid_jql} -> refused_count(conn, filter_id)
      result -> result
    end
  end

  # Jira refuses the count both for a broken query and for a filter the
  # account can no longer see. Reading the filter again tells them apart.
  defp refused_count(conn, filter_id) do
    with {:ok, _filter} <- read_filter(conn, filter_id), do: {:skip, :invalid_jql}
  end

  defp read_filter(conn, filter_id),
    do: read(conn, "/rest/api/3/filter/#{filter_id}", :filter_unreadable)

  defp jql(%{"jql" => jql}) when is_binary(jql) do
    if String.trim(jql) == "", do: {:skip, :no_jql}, else: {:ok, jql}
  end

  defp jql(_filter), do: {:skip, :no_jql}

  defp id_and_name(%{"id" => id, "name" => name}) when is_binary(name) do
    with {:ok, id} <- id(id),
         name when name != "" <- String.trim(name) do
      {:ok, %{id: id, name: name}}
    else
      _invalid -> {:error, :invalid_response}
    end
  end

  defp id_and_name(_item), do: {:error, :invalid_response}

  # Jira sends a board's id as a number and a filter's as a string. Only an
  # id that passes goes in a path or in JQL.
  defp id(id) when is_integer(id), do: id |> Integer.to_string() |> id()

  defp id(id) when is_binary(id) do
    if Regex.match?(@id, id), do: {:ok, id}, else: {:error, :invalid_response}
  end

  defp id(_id), do: {:error, :invalid_response}
end
