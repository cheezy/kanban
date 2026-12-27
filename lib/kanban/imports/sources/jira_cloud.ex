defmodule Kanban.Imports.Sources.JiraCloud do
  @moduledoc """
  The Jira Cloud import source (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 5.1, 6.1 and 16.2). Requests go through
  `Kanban.Imports.Sources.JiraCloud.Client`, which owns the pinning, the
  redirect refusal, the error tags and the rate-limit handling, so a `429`
  from any call here comes back as `{:error, {:retry_after, seconds}}`.

  Implemented so far: `test_connection/1`, the projects and epics the Scope
  page offers (`list_projects/1` and `list_epics/2`, which are also the
  `list_containers/1` and `list_groupings/2` callbacks) and the boards and
  saved filters it can offer (`list_boards/1` and `list_filters/1`, in
  `Kanban.Imports.Sources.JiraCloud.Boards`), each with its count of open
  issues from Jira's approximate-count endpoint, and `restricted_count/2`.
  The other `Kanban.Imports.Source` callbacks come with later tasks.

  JQL is only ever built here from project and issue keys that match
  `project_key?/1` or the issue-key pattern, quoted, and from filter ids that
  are all digits, never from a name or other free text. The JQL an importer
  types is `Kanban.Imports.Scope`'s to wrap and
  `Kanban.Imports.Sources.JiraCloud.JqlCheck`'s to ask Jira about. Issues with a security
  level set (restricted issues) are left out of every list and open count, and
  counted on their own by `restricted_count/2`: an import skips them unless its
  scope opts in (section 20).
  """

  @behaviour Kanban.Imports.Source

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud.Boards
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Sources.JiraCloud.Normalize

  # Jira project keys start with a letter and hold capitals, digits and
  # underscores (at least two characters, at most 255).
  @project_key ~r/\A[A-Z][A-Z0-9_]{1,254}\z/
  @issue_key ~r/\A([A-Z][A-Z0-9_]{1,254})-([1-9][0-9]{0,17})\z/

  @page_size 50
  @search_page_size 100
  # A site answering every page with "there is more" stops here.
  @max_pages 200

  @open_and_unrestricted "statusCategory != Done AND level is EMPTY"

  @typedoc "A project the account can read, with its open, unrestricted issue count."
  @type project :: %{key: String.t(), name: String.t(), open_count: non_neg_integer()}

  @typedoc "An unrestricted epic, with the open, unrestricted issues under it."
  @type epic :: %{
          key: String.t(),
          name: String.t(),
          project_key: String.t(),
          status: String.t() | nil,
          status_category: String.t() | nil,
          open_count: non_neg_integer()
        }

  @typedoc """
  Why a listing failed: a `Client` error (a `429` is `{:retry_after,
  seconds}`), `:invalid_key` when a key given to it is not a project key
  (nothing is sent), or `:invalid_jql` when Jira refuses the query with a
  `400`.
  """
  @type list_error :: Client.error() | :invalid_key | :invalid_jql

  @doc """
  Checks the connection with `GET /rest/api/3/myself` and
  `GET /rest/api/3/serverInfo`.

  Returns `{:ok, %{site: title, account: display_name}}`, so the importer
  can see which site and which account the token belongs to. Returns
  `{:error, :not_cloud}` when the site's `deploymentType` is not `Cloud`
  (Data Center comes in Phase 4), `{:error, :invalid_response}` when either
  answer lacks what is needed, and any `Client` error otherwise, such as
  `:unauthorized` for a 401 (a wrong or scoped token) or `:forbidden` for a
  403. Nothing is written.
  """
  @impl true
  @spec test_connection(Connection.t()) ::
          {:ok, %{site: String.t(), account: String.t()}}
          | {:error, Client.error() | :not_cloud}
  def test_connection(%Connection{} = conn) do
    with {:ok, myself} <- Client.get(conn, "/rest/api/3/myself"),
         {:ok, account} <- display_name(myself),
         {:ok, server_info} <- Client.get(conn, "/rest/api/3/serverInfo"),
         {:ok, site} <- cloud_site(server_info, conn) do
      {:ok, %{site: site, account: account}}
    end
  end

  @impl true
  @spec list_containers(Connection.t()) :: {:ok, [project()]} | {:error, list_error()}
  def list_containers(%Connection{} = conn), do: list_projects(conn)

  @impl true
  @spec list_groupings(Connection.t(), [String.t()]) :: {:ok, [epic()]} | {:error, list_error()}
  def list_groupings(%Connection{} = conn, project_keys), do: list_epics(conn, project_keys)

  @doc """
  The projects the account can read, sorted by key, each with its key, name
  and count of open (status category not Done), unrestricted issues.

  Pages through `GET /rest/api/3/project/search` until Jira says the page is
  the last, then sends one approximate-count request per project, one after
  another, stopping at the first error. Returns `{:error, :invalid_response}`
  when a page or a project is not what Jira sends (a key that is not a
  project key, or an empty page before the last, included) or there are more
  than #{@max_pages} pages, and any `Client` error, such as
  `{:retry_after, seconds}` for a `429`.
  """
  @spec list_projects(Connection.t()) :: {:ok, [project()]} | {:error, list_error()}
  def list_projects(%Connection{} = conn) do
    with {:ok, projects} <- fetch_projects(conn) do
      add_open_counts(conn, projects, &project_jql/1)
    end
  end

  @doc """
  The unrestricted epics in the given projects, sorted by project key, then
  by the number after the dash (so `STRA-2` comes before `STRA-10`), each
  with its key, name (the summary), status and count of open, unrestricted
  issues under it.

  Every key must pass `project_key?/1`, or the answer is
  `{:error, :invalid_key}` and nothing is sent; `[]` is `{:ok, []}` with
  nothing sent. Searches with `POST /rest/api/3/search/jql`, following
  `nextPageToken` until there is none, then sends one approximate-count
  request per epic. Returns `{:error, :invalid_jql}` when Jira refuses the
  query, `{:error, :invalid_response}` for an answer that is not what Jira
  sends (a repeated page token included), and any `Client` error otherwise.
  """
  @spec list_epics(Connection.t(), [String.t()]) :: {:ok, [epic()]} | {:error, list_error()}
  def list_epics(%Connection{}, []), do: {:ok, []}

  def list_epics(%Connection{} = conn, project_keys) when is_list(project_keys) do
    with {:ok, keys} <- check_keys(project_keys),
         {:ok, epics} <- fetch_epics(conn, keys) do
      add_open_counts(conn, epics, &epic_jql/1)
    end
  end

  @doc """
  The boards the account can see, sorted by name, each with its id, name,
  type (such as `"scrum"`), the id and JQL of its saved filter, and the count
  of open, unrestricted issues the filter matches.

  Pages through `GET /rest/agile/1.0/board` as `list_projects/1` does, then
  reads each board's configuration and filter and sends one approximate-count
  request, one board after another. Private boards are not asked for. A board
  that cannot be used is in `skipped` with its id, name and one of the reasons
  in `t:Kanban.Imports.Sources.JiraCloud.Boards.skip_reason/0`, such as a
  filter the account may not see. Any other error stops the listing and is
  returned as for `list_projects/1`; so does a list of more than
  #{@max_pages} pages, as `:invalid_response`.
  """
  @spec list_boards(Connection.t()) ::
          {:ok, %{boards: [Boards.board()], skipped: [Boards.skipped()]}}
          | {:error, list_error()}
  defdelegate list_boards(conn), to: Boards

  @doc """
  Whether `boards`, stored as `%{"id" => id, "filter_id" => filter_id}`, still
  show those filters: `:ok`, `{:error, :boards_changed}` when one shows
  another filter, none, or can no longer be opened, or an error as for
  `list_boards/1`. One request per board, until the first that changed.
  """
  @spec check_boards(Connection.t(), [map()]) :: :ok | {:error, :boards_changed | list_error()}
  defdelegate check_boards(conn, boards), to: Boards

  @doc """
  The saved filters the account can see, sorted by name: its own, its
  favourites (`favourite: true`) and those shared with it, each with its id,
  name, JQL and count of open, unrestricted issues.

  Pages through `GET /rest/api/3/filter/search`, which leaves out a filter
  the account may not see, then sends one approximate-count request per
  filter. A filter with no JQL, whose JQL Jira refuses, or that is gone by
  the time it is counted, is in `skipped` as for `list_boards/1`, and errors
  and the page limit are the same.
  """
  @spec list_filters(Connection.t()) ::
          {:ok, %{filters: [Boards.filter()], skipped: [Boards.skipped()]}}
          | {:error, list_error()}
  defdelegate list_filters(conn), to: Boards

  @doc """
  How many issues in the given projects have a security level set. The Scope
  page shows the count, so the importer knows what is left out without the
  opt-in. An issue limited with *Restrict to* may not be in it.

  Keys are checked as in `list_epics/2`; `[]` is `{:ok, 0}` with nothing
  sent.
  """
  @spec restricted_count(Connection.t(), [String.t()]) ::
          {:ok, non_neg_integer()} | {:error, list_error()}
  def restricted_count(%Connection{}, []), do: {:ok, 0}

  def restricted_count(%Connection{} = conn, project_keys) when is_list(project_keys) do
    with {:ok, keys} <- check_keys(project_keys) do
      approximate_count(conn, "#{in_projects(keys)} AND level is not EMPTY")
    end
  end

  @doc """
  Whether `key` is a Jira project key: a capital letter, then at least one
  more capital, digit or underscore. Only keys that pass are put in JQL.
  """
  @spec project_key?(term()) :: boolean()
  def project_key?(key) when is_binary(key), do: Regex.match?(@project_key, key)
  def project_key?(_key), do: false

  @doc """
  The JQL every open count here (`list_projects/1`, `list_epics/2`,
  `list_boards/1` and `list_filters/1`) ends with: open work (status category
  not Done) that is not restricted (no security level). The fetch's query
  (`Kanban.Imports.Scope.to_jql/1`) writes the same two clauses itself when the
  scope asks for no done work and has not opted in to restricted issues, so a
  change here needs the same change there. `restricted_count/2` counts the
  restricted ones, open or done.
  """
  @spec open_and_unrestricted() :: String.t()
  def open_and_unrestricted, do: @open_and_unrestricted

  @doc """
  Whether `key` is a Jira issue key: a project key, a dash, then a number
  from 1 with no leading zero. Only keys that pass are put in JQL.
  """
  @spec issue_key?(term()) :: boolean()
  def issue_key?(key) when is_binary(key), do: Regex.match?(@issue_key, key)
  def issue_key?(_key), do: false

  # -- test_connection/1 -----------------------------------------------------

  defp display_name(%{"displayName" => name}) when is_binary(name) and name != "",
    do: {:ok, name}

  defp display_name(_myself), do: {:error, :invalid_response}

  defp cloud_site(%{"deploymentType" => "Cloud"} = server_info, conn) do
    case server_info do
      %{"serverTitle" => title} when is_binary(title) and title != "" -> {:ok, title}
      _untitled -> {:ok, conn.site_url}
    end
  end

  defp cloud_site(_server_info, _conn), do: {:error, :not_cloud}

  # -- projects --------------------------------------------------------------

  defp fetch_projects(conn) do
    with {:ok, raw} <- fetch_pages(conn, "/rest/api/3/project/search", orderBy: "key"),
         {:ok, projects} <- map_all(raw, &normalize_project/1) do
      {:ok, Enum.sort_by(projects, & &1.key)}
    end
  end

  defp normalize_project(%{"key" => key, "name" => name}) when is_binary(name) do
    with true <- project_key?(key),
         name when name != "" <- String.trim(name) do
      {:ok, %{key: key, name: name}}
    else
      _invalid -> {:error, :invalid_response}
    end
  end

  defp normalize_project(_project), do: {:error, :invalid_response}

  defp project_jql(%{key: key}), do: "project = #{quote_key(key)} AND #{@open_and_unrestricted}"

  # -- pages by startAt --------------------------------------------------------

  # Every value of a list Jira pages by `startAt`, in order. Public for the
  # boards and filters (`Kanban.Imports.Sources.JiraCloud.Boards`).
  @doc false
  @spec fetch_pages(Connection.t(), String.t(), keyword()) ::
          {:ok, [term()]} | {:error, Client.error()}
  def fetch_pages(conn, path, params), do: fetch_pages(conn, path, params, 0, [], 1)

  defp fetch_pages(_conn, _path, _params, _start_at, _acc, page) when page > @max_pages,
    do: {:error, :invalid_response}

  defp fetch_pages(conn, path, params, start_at, acc, page) do
    page_params = [startAt: start_at, maxResults: @page_size] ++ params

    with {:ok, body} <- Client.get(conn, path, params: page_params),
         {:ok, values, last?} <- values_page(body, start_at) do
      acc = [values | acc]

      if last?,
        do: {:ok, flatten_pages(acc)},
        else: fetch_pages(conn, path, params, start_at + length(values), acc, page + 1)
    end
  end

  # The last page is the one Jira marks isLast or (without isLast) the one that
  # reaches total. An empty page that says there is more is refused: paging
  # cannot go on from it, and ending there would pass a short list as whole.
  defp values_page(%{"values" => values} = body, start_at) when is_list(values) do
    case {values, last_page?(body, start_at + length(values))} do
      {[], false} -> {:error, :invalid_response}
      {values, last?} -> {:ok, values, last?}
    end
  end

  defp values_page(_body, _start_at), do: {:error, :invalid_response}

  defp last_page?(%{"isLast" => last?}, _read) when is_boolean(last?), do: last?
  defp last_page?(%{"total" => total}, read) when is_integer(total), do: read >= total
  defp last_page?(_no_hint, _read), do: true

  # -- epics -----------------------------------------------------------------

  defp fetch_epics(conn, keys) do
    jql = "#{in_projects(keys)} AND issuetype = Epic AND level is EMPTY ORDER BY key ASC"

    with {:ok, issues} <- search(conn, jql, nil, [], 1),
         {:ok, epics} <- map_all(Enum.filter(issues, &open_epic?/1), &normalize_epic/1) do
      {:ok, sort_epics(epics)}
    end
  end

  # By project key, then by the number after the dash as a number.
  defp sort_epics(epics) do
    epics
    |> Enum.sort_by(&{&1.project_key, &1.number})
    |> Enum.map(&Map.delete(&1, :number))
  end

  defp search(_conn, _jql, _token, _acc, page) when page > @max_pages,
    do: {:error, :invalid_response}

  defp search(conn, jql, token, acc, page) do
    with {:ok, answer} <- search_request(conn, jql, token),
         {:ok, issues, next} <- search_page(answer, token) do
      continue_search(conn, jql, next, [issues | acc], page)
    end
  end

  defp continue_search(_conn, _jql, nil, acc, _page), do: {:ok, flatten_pages(acc)}
  defp continue_search(conn, jql, next, acc, page), do: search(conn, jql, next, acc, page + 1)

  defp search_request(conn, jql, token) do
    body = %{
      "jql" => jql,
      "fields" => ["summary", "status", "issuetype", "security", "issuerestriction"],
      "maxResults" => @search_page_size
    }

    body = if token, do: Map.put(body, "nextPageToken", token), else: body

    conn
    |> Client.post("/rest/api/3/search/jql", body)
    |> jql_result()
  end

  # A token Jira already sent would loop forever, so it is an error. Public
  # for the fetch (`Kanban.Imports.Sources.JiraCloud.Issues`), which pages the
  # same endpoint.
  @doc false
  @spec search_page(term(), String.t() | nil) ::
          {:ok, [map()], String.t() | nil} | {:error, :invalid_response}
  def search_page(%{"issues" => issues} = answer, token) when is_list(issues) do
    case answer do
      %{"isLast" => true} -> {:ok, issues, nil}
      %{"nextPageToken" => ^token} -> {:error, :invalid_response}
      %{"nextPageToken" => next} when is_binary(next) and next != "" -> {:ok, issues, next}
      _no_token -> {:ok, issues, nil}
    end
  end

  def search_page(_answer, _token), do: {:error, :invalid_response}

  # The JQL asks for epics without a security level. The hierarchy level keeps
  # anything else out whatever the site calls its epic type, and the fetch's own
  # rule leaves out one limited with *Restrict to*, which JQL cannot ask about.
  defp open_epic?(issue), do: epic?(issue) and not Normalize.restricted?(issue["fields"])

  defp epic?(%{"fields" => %{"issuetype" => %{"hierarchyLevel" => 1}}}), do: true
  defp epic?(_issue), do: false

  defp normalize_epic(%{"key" => key, "fields" => fields})
       when is_binary(key) and is_map(fields) do
    case Regex.run(@issue_key, key) do
      [^key, project_key, number] ->
        epic = %{
          key: key,
          name: epic_name(fields["summary"], key),
          project_key: project_key,
          number: String.to_integer(number)
        }

        {:ok, Map.merge(epic, status(fields["status"]))}

      _not_an_issue_key ->
        {:error, :invalid_response}
    end
  end

  defp normalize_epic(_issue), do: {:error, :invalid_response}

  defp status(%{} = status) do
    %{
      status: string_or_nil(status["name"]),
      status_category: string_or_nil(get_in(status, ["statusCategory", "key"]))
    }
  end

  defp status(_status), do: %{status: nil, status_category: nil}

  defp epic_name(summary, key) when is_binary(summary) do
    case String.trim(summary) do
      "" -> key
      name -> name
    end
  end

  defp epic_name(_summary, key), do: key

  defp string_or_nil(value) when is_binary(value), do: value
  defp string_or_nil(_value), do: nil

  defp epic_jql(%{key: key}), do: "parent = #{quote_key(key)} AND #{@open_and_unrestricted}"

  # -- counts and JQL ----------------------------------------------------------

  # One request per item, one after another, stopping at the first error.
  defp add_open_counts(conn, items, jql_fun) do
    map_all(items, fn item ->
      with {:ok, count} <- approximate_count(conn, jql_fun.(item)) do
        {:ok, Map.put(item, :open_count, count)}
      end
    end)
  end

  # Public for the fetch's total (`Kanban.Imports.Sources.JiraCloud.Issues`)
  # and the counts of boards and filters.
  @doc false
  @spec approximate_count(Connection.t(), String.t()) ::
          {:ok, non_neg_integer()} | {:error, list_error()}
  def approximate_count(conn, jql) do
    conn
    |> Client.post("/rest/api/3/search/approximate-count", %{"jql" => jql})
    |> jql_result()
    |> case do
      {:ok, %{"count" => count}} when is_integer(count) and count >= 0 -> {:ok, count}
      {:ok, _other} -> {:error, :invalid_response}
      error -> error
    end
  end

  # Jira answers a JQL query it cannot run with a 400; its message stays in
  # the body, which the Client never returns.
  @doc false
  @spec jql_result({:ok, term()} | {:error, term()}) :: {:ok, term()} | {:error, term()}
  def jql_result({:error, {:http_status, 400}}), do: {:error, :invalid_jql}
  def jql_result(result), do: result

  defp check_keys(keys) do
    if Enum.all?(keys, &project_key?/1),
      do: {:ok, Enum.uniq(keys)},
      else: {:error, :invalid_key}
  end

  defp in_projects(keys), do: "project in (#{Enum.map_join(keys, ", ", &quote_key/1)})"

  # Only called with keys that matched a key pattern, so the quotes cannot
  # be closed from inside.
  defp quote_key(key), do: ~s("#{key}")

  defp flatten_pages(pages_newest_first) do
    pages_newest_first
    |> Enum.reverse()
    |> Enum.concat()
  end

  # `fun` on each item in order, stopping at the first error. Public for the
  # boards and filters.
  @doc false
  @spec map_all([item], (item -> {:ok, mapped} | {:error, reason})) ::
          {:ok, [mapped]} | {:error, reason}
        when item: term(), mapped: term(), reason: term()
  def map_all(items, fun) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, mapped} -> {:cont, {:ok, [mapped | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, mapped} -> {:ok, Enum.reverse(mapped)}
      error -> error
    end
  end
end
