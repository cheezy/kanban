defmodule Kanban.Imports.Sources.JiraCloud.Issues do
  @moduledoc """
  Reads a run's issues from Jira Cloud for the fetch
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6.3 and 16.3; Appendix A).

  `plan/3` reads what every page needs once per job: the JQL from the run's
  stored scope (`Kanban.Imports.Scope.to_jql/1`, ordered by key so a resumed
  fetch sees the same order), the context `Normalize.issue/2` reads (the
  site's field catalogue, priority order and statuses), and, when asked, the
  approximate total for the progress bar.

  `page/3` reads one page of `POST /rest/api/3/search/jql` with every field
  and the changelog, normalises each issue into a `Kanban.Imports.Item`, and
  completes the lists `/search/jql` cuts short: an issue whose embedded
  comments or changelog hold fewer entries than their `total` (past 20
  comments or 40 changelog entries) has them read from its own comment and
  changelog endpoints. Only the newest 500 comments are kept (section 6.3).
  Older ones are read as well, up to the 5,000 Jira Cloud lets an issue have,
  for one purpose: which attachments a restricted comment points at, or may,
  is decided again once they are read. A comment that was not read counts as
  one that may point at any file of its issue. An issue with a security level
  is left out, as the JQL already asks, unless the scope opted in to those
  (`Kanban.Imports.Scope.restricted?/1`).

  Requests go through `Kanban.Imports.Sources.JiraCloud.Client`, so a `429`
  from any of them comes back as `{:error, {:retry_after, seconds}}` and no
  error carries the credential or Jira's text.
  """

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Item
  alias Kanban.Imports.Scope
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Sources.JiraCloud.Normalize
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Activity
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Files

  @page_size 100
  @list_page_size 100
  # Comments kept per issue, newest first (section 6.3).
  @max_comments 500
  # Comments read per issue, newest first: as many as Jira Cloud lets one have.
  @max_read_comments 5_000
  # A list that keeps saying "there is more" stops here.
  @max_list_pages 200
  # The field catalogue, the priorities and the statuses.
  @plan_calls 3

  @typedoc """
  What every page of one fetch job needs, from `plan/3`. `restricted?` says
  whether issues with a security level are kept.
  """
  @type plan :: %{jql: String.t(), context: Normalize.context(), restricted?: boolean()}

  @typedoc "Requests made and comments read for one page, for telemetry."
  @type stats :: %{api_calls: non_neg_integer(), comments: non_neg_integer()}

  @doc """
  Builds the fetch's plan for `stored_scope` (a run's `scope`).

  With `count?: true` it also asks the approximate-count endpoint how many
  issues the query selects. Returns `{:ok, plan, total, api_calls}`, `total`
  being nil when not counted, `{:error, :invalid_scope}` for a scope with no
  project, or a client error.
  """
  @spec plan(Connection.t(), map(), keyword()) ::
          {:ok, plan(), non_neg_integer() | nil, non_neg_integer()} | {:error, term()}
  def plan(%Connection{} = conn, stored_scope, opts \\ []) do
    with {:ok, jql} <- Scope.to_jql(stored_scope),
         {:ok, context} <- context(conn) do
      plan = %{
        jql: jql <> " ORDER BY key ASC",
        context: context,
        restricted?: Scope.restricted?(stored_scope)
      }

      conn |> maybe_count(jql, opts[:count?] == true) |> planned(plan)
    end
  end

  defp planned({:ok, total, calls}, plan), do: {:ok, plan, total, @plan_calls + calls}
  defp planned({:error, _reason} = error, _plan), do: error

  @doc """
  Reads the page after `token` (nil for the first) and normalises its
  issues.

  Returns `{:ok, items, next_token, stats}`, `next_token` being nil after the
  last page, `{:error, :invalid_response}` for an answer that is not what
  Jira sends (a repeated page token included), `{:error, :invalid_jql}` when
  Jira refuses the query, or a client error.
  """
  @spec page(Connection.t(), plan(), String.t() | nil) ::
          {:ok, [Item.t()], String.t() | nil, stats()} | {:error, term()}
  def page(%Connection{} = conn, plan, token) do
    with {:ok, issues, next} <- search(conn, plan.jql, token),
         {:ok, items, stats} <- items(conn, issues, plan) do
      {:ok, items, next, add_calls(stats, 1)}
    end
  end

  # -- the plan -------------------------------------------------------------------

  defp context(conn) do
    with {:ok, catalogue} <- conn |> Client.get("/rest/api/3/field") |> list(),
         {:ok, priorities} <- priorities(conn),
         {:ok, statuses} <- conn |> Client.get("/rest/api/3/status") |> list() do
      {:ok,
       Normalize.context(
         site_url: conn.site_url,
         field_catalogue: catalogue,
         priorities: priorities,
         statuses: statuses
       )}
    end
  end

  defp priorities(conn) do
    case Client.get(conn, "/rest/api/3/priority/search", params: [maxResults: 100]) do
      {:ok, %{"values" => values}} when is_list(values) -> {:ok, values}
      {:ok, _other} -> {:error, :invalid_response}
      {:error, _reason} = error -> error
    end
  end

  defp maybe_count(_conn, _jql, false), do: {:ok, nil, 0}

  defp maybe_count(conn, jql, true) do
    with {:ok, count} <- JiraCloud.approximate_count(conn, jql), do: {:ok, count, 1}
  end

  defp list({:ok, values}) when is_list(values), do: {:ok, values}
  defp list({:ok, _other}), do: {:error, :invalid_response}
  defp list({:error, _reason} = error), do: error

  # -- a page -----------------------------------------------------------------------

  defp search(conn, jql, token) do
    body =
      maybe_token(
        %{
          "jql" => jql,
          "fields" => ["*all"],
          "expand" => "changelog",
          "maxResults" => @page_size
        },
        token
      )

    with {:ok, answer} <-
           conn |> Client.post("/rest/api/3/search/jql", body) |> JiraCloud.jql_result() do
      JiraCloud.search_page(answer, token)
    end
  end

  defp maybe_token(body, nil), do: body
  defp maybe_token(body, token), do: Map.put(body, "nextPageToken", token)

  defp items(conn, issues, plan) do
    issues
    |> Enum.reduce_while(
      {:ok, [], %{api_calls: 0, comments: 0}},
      &add_item(conn, plan, &1, &2)
    )
    |> reverse_items()
  end

  defp add_item(conn, plan, issue, {:ok, items, stats}) do
    conn |> item(issue, plan) |> collect(items, stats)
  end

  defp collect({:ok, nil, calls}, items, stats),
    do: {:cont, {:ok, items, add_calls(stats, calls)}}

  defp collect({:ok, item, calls}, items, stats),
    do: {:cont, {:ok, [item | items], item_stats(stats, item, calls)}}

  defp collect({:error, _reason} = error, _items, _stats), do: {:halt, error}

  defp reverse_items({:ok, items, stats}), do: {:ok, Enum.reverse(items), stats}
  defp reverse_items(error), do: error

  defp item_stats(stats, item, calls) do
    %{api_calls: stats.api_calls + calls, comments: stats.comments + length(item.comments)}
  end

  defp add_calls(stats, calls), do: %{stats | api_calls: stats.api_calls + calls}

  # A restricted issue is not imported without the opt-in (section 20), so it
  # is dropped here whatever the query said.
  defp item(conn, issue, %{context: context, restricted?: keep?}) do
    case Normalize.issue(issue, context) do
      {:ok, %Item{restricted?: true}} when not keep? -> {:ok, nil, 0}
      {:ok, %Item{} = item} -> complete(conn, issue, item, context)
      {:error, _reason} = error -> error
    end
  end

  defp complete(conn, issue, item, context) do
    with {:ok, item, comment_calls} <- complete_comments(conn, issue, item),
         {:ok, item, changelog_calls} <- complete_changelog(conn, issue, item, context) do
      {:ok, item, comment_calls + changelog_calls}
    end
  end

  # -- lists /search/jql cut short ------------------------------------------------

  defp complete_comments(conn, issue, item) do
    case issue |> get_in(["fields", "comment"]) |> cut_short("comments") do
      {:cut_short, total} -> read_comments(conn, issue, item, total)
      :complete -> {:ok, item, 0}
    end
  end

  # Older comments than are kept are read too: a restricted one may point at a
  # file, of this issue or another. The pages may still end short of the
  # `total` the search gave, and a restricted comment then be missing.
  defp read_comments(conn, issue, item, total) do
    path = "/rest/api/3/issue/#{item.external_id}/comment"
    start_at = max(total - @max_read_comments, 0)

    with {:ok, comments, calls} <- list_pages(conn, path, :comments, start_at, [], 0) do
      {:ok, with_comments(item, comments, issue["fields"], length(comments) >= total), calls}
    end
  end

  defp with_comments(%Item{attachments: attachments} = item, comments, fields, complete?) do
    item
    |> struct!(Files.elsewhere(attachments, comments, fields))
    |> struct!(
      comments: comments |> Enum.take(-@max_comments) |> Activity.comments(),
      attachments: Files.mark(attachments, comments, fields, complete?)
    )
  end

  defp complete_changelog(conn, issue, item, context) do
    case cut_short(issue["changelog"], "histories") do
      {:cut_short, _total} -> read_changelog(conn, item, context)
      :complete -> {:ok, item, 0}
    end
  end

  defp read_changelog(conn, item, context) do
    path = "/rest/api/3/issue/#{item.external_id}/changelog"

    with {:ok, histories, calls} <- list_pages(conn, path, :changelog, 0, [], 0) do
      transitions = Activity.transitions(histories, context.status_categories)
      {:ok, %{item | transitions: transitions}, calls}
    end
  end

  # An embedded list is cut short when its total is more than it holds.
  defp cut_short(%{"total" => total} = list, key) when is_integer(total) do
    case list[key] do
      held when is_list(held) and total > length(held) -> {:cut_short, total}
      _complete -> :complete
    end
  end

  defp cut_short(_list, _key), do: :complete

  defp list_pages(_conn, _path, _kind, _start_at, _acc, page) when page >= @max_list_pages,
    do: {:error, :invalid_response}

  defp list_pages(conn, path, kind, start_at, acc, page) do
    params = [startAt: start_at, maxResults: @list_page_size]

    with {:ok, body} <- Client.get(conn, path, params: params),
         {:ok, values, next} <- list_page(kind, body, start_at) do
      continue_list(conn, path, kind, next, [values | acc], page + 1)
    end
  end

  defp continue_list(_conn, _path, _kind, :last, acc, pages), do: {:ok, flatten(acc), pages}

  defp continue_list(conn, path, kind, start_at, acc, pages),
    do: list_pages(conn, path, kind, start_at, acc, pages)

  # A comment page is the last when it is empty or reaches the total; a
  # changelog page says so with isLast.
  defp list_page(:comments, %{"comments" => values} = body, start_at) when is_list(values) do
    next = start_at + length(values)
    {:ok, values, last_or(values == [] or next >= total(body, next), next)}
  end

  defp list_page(:changelog, %{"values" => values} = body, start_at) when is_list(values) do
    {:ok, values, last_or(values == [] or body["isLast"] == true, start_at + length(values))}
  end

  defp list_page(_kind, _body, _start_at), do: {:error, :invalid_response}

  defp last_or(true, _next), do: :last
  defp last_or(false, next), do: next

  defp total(%{"total" => total}, _fallback) when is_integer(total), do: total
  defp total(_body, fallback), do: fallback

  defp flatten(pages_newest_first), do: pages_newest_first |> Enum.reverse() |> Enum.concat()
end
