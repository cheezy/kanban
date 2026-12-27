defmodule Kanban.Imports.Sources.JiraCloud.Normalize do
  @moduledoc """
  Turns one Jira Cloud issue, as the search endpoint returns it with
  `fields=*all` and `expand=changelog`, into a `Kanban.Imports.Item`
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 8, 9.1, 10.3 and 20).

  Build a context once per run with `context/1` (the site, the field
  catalogue and the site's priority list), then call `issue/2` for each
  issue. The mapping:

    * identity comes from Jira's own `id` and `key`, checked for shape;
      `external_url` is the site plus `/browse/` plus that key, never a URL
      from the issue;
    * `kind` comes from the issue type's hierarchy level (sub-tasks are
      level -1, epics 1, types above epic 2 or more);
    * the status category `new`, `indeterminate` and `done` reads as
      `:todo`, `:in_progress` and `:done`, and an *In Progress* status whose
      name holds the whole word *review*, *QA*, *testing* or *verify* reads
      as `:review` (section 10.3);
    * the description and comments are converted with
      `Kanban.Imports.Text.Adf.to_text/1`;
    * story points are read from the first story-point field the issue fills
      (`Kanban.Imports.Sources.JiraCloud.Fields.story_points_fields/1`);
    * `parent_external_id` is the epic of an issue, or the parent of a
      sub-task. A sub-task's epic is not on the sub-task: it is its
      parent's parent;
    * an issue with a security level set is `restricted?`, and so is one with
      an entry in `issuerestriction`, the *Restrict to* field of a
      team-managed project, where a query on `level` cannot be relied on; so
      is a comment with a visibility or a service-desk internal note, and a file
      only such a comment points at
      (`Kanban.Imports.Sources.JiraCloud.Normalize.Files`);
    * every time is converted to UTC with its offset applied
      (`Kanban.Imports.Sources.JiraCloud.Normalize.Values.utc/1`);
    * every field the mapping does not read is kept in `fields`, by id,
      with its catalogue name and type, less restricted text and email
      addresses (`Kanban.Imports.Sources.JiraCloud.Normalize.Unmapped`).

  Everything in an issue is untrusted: no value becomes an atom except
  through a fixed table, and no URL is taken from it.
  """

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Item
  alias Kanban.Imports.Sources.JiraCloud
  alias Kanban.Imports.Sources.JiraCloud.Fields
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Activity
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Files
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Unmapped
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Values
  alias Kanban.Imports.Text.Adf

  @categories %{"new" => :todo, "indeterminate" => :in_progress, "done" => :done}
  @review_name ~r/\b(review|qa|testing|verify)\b/iu
  @link_types %{
    "Blocks" => :blocks,
    "Duplicate" => :duplicates,
    "Relates" => :relates,
    "Cloners" => :clones
  }

  @typedoc "What `issue/2` needs from the run, built by `context/1`."
  @type context :: %{
          site_url: String.t(),
          container_ref: String.t() | nil,
          story_points_fields: [String.t()],
          sprint_field: String.t() | nil,
          priority_ranks: %{optional(String.t()) => pos_integer()},
          status_categories: %{optional(String.t()) => Item.category()},
          field_index: Fields.index()
        }

  @doc """
  Builds the context `issue/2` reads.

  Options:

    * `:site_url` (required) — the connection's site; it is normalised with
      `Kanban.Imports.Connection.normalize_site/1`
    * `:container_ref` — the chosen project or board the issues came from;
      without it, each item's project key is used
    * `:field_catalogue` — the decoded `GET /rest/api/3/field` response
    * `:priorities` — the `values` of `GET /rest/api/3/priority/search`, in
      the site's order
    * `:statuses` — the decoded `GET /rest/api/3/status` response, which gives
      each status in a changelog its category

  Raises `ArgumentError` for an unknown option or a site that is not an
  Atlassian Cloud site; the connection has already checked it, so either
  is a bug.
  """
  @spec context(keyword()) :: context()
  def context(opts) do
    opts =
      Keyword.validate!(opts, [
        :site_url,
        container_ref: nil,
        field_catalogue: [],
        priorities: [],
        statuses: []
      ])

    catalogue = opts[:field_catalogue]

    %{
      site_url: site_url!(opts[:site_url]),
      container_ref: Values.string(opts[:container_ref]),
      story_points_fields: Fields.story_points_fields(catalogue),
      sprint_field: Fields.sprint_field(catalogue),
      priority_ranks: Fields.priority_ranks(opts[:priorities]),
      status_categories: status_categories(opts[:statuses]),
      field_index: Fields.index(catalogue)
    }
  end

  @doc """
  Normalises one issue. Returns `{:error, :invalid_response}` when the issue
  has no numeric `id`, no well-formed `key` or no `fields` map.
  """
  @spec issue(term(), context()) :: {:ok, Item.t()} | {:error, :invalid_response}
  def issue(%{"id" => id, "key" => key, "fields" => %{} = fields} = issue, %{} = ctx) do
    if Values.numeric_id(id) && JiraCloud.issue_key?(key) do
      {:ok, build(issue, fields, ctx)}
    else
      {:error, :invalid_response}
    end
  end

  def issue(_issue, _ctx), do: {:error, :invalid_response}

  defp build(issue, fields, ctx) do
    attrs =
      [
        identity(issue, fields, ctx),
        text(fields),
        status(fields),
        priority(fields, ctx),
        estimate(fields, ctx),
        people(fields),
        hierarchy(fields),
        times(fields),
        releases(fields, ctx),
        links(fields),
        activity(issue, fields, ctx),
        %{fields: Unmapped.fields(fields, ctx.field_index)}
      ]
      |> Enum.reduce(&Map.merge(&2, &1))

    struct!(Item, attrs)
  end

  # -- identity ---------------------------------------------------------------

  defp identity(%{"id" => id, "key" => key}, fields, ctx) do
    %{
      external_id: id,
      external_key: key,
      external_url: ctx.site_url <> "/browse/" <> key,
      container_ref: ctx.container_ref || project_key(key),
      kind: kind(fields["issuetype"]),
      source_type: name(fields["issuetype"]),
      restricted?: restricted?(fields)
    }
  end

  @doc """
  Whether only some people may see the issue with these raw `fields`: it has a
  security level, or an entry in `issuerestriction` (see the module
  documentation). A value in a shape not known here counts as a restriction, so
  a change in Jira's answer cannot open an issue.
  """
  @spec restricted?(map()) :: boolean()
  def restricted?(%{} = fields),
    do: fields["security"] != nil or restricted_to?(fields["issuerestriction"])

  # An issue nobody restricted has an empty map in `issuerestrictions`.
  # `shouldDisplay` only says whether Jira shows the field.
  defp restricted_to?(%{} = restriction),
    do: restriction |> Map.delete("shouldDisplay") |> filled?()

  defp restricted_to?(restriction), do: filled?(restriction)

  defp filled?(%{} = map), do: map |> Map.values() |> Enum.any?(&filled?/1)
  defp filled?(list) when is_list(list), do: Enum.any?(list, &filled?/1)
  defp filled?(value), do: value not in [nil, "", false]

  defp project_key(key), do: String.replace(key, ~r/-[0-9]+\z/, "")

  defp kind(%{"hierarchyLevel" => 1}), do: :epic
  defp kind(%{"subtask" => true}), do: :subtask
  defp kind(%{"hierarchyLevel" => -1}), do: :subtask
  defp kind(%{"hierarchyLevel" => level}) when is_integer(level) and level >= 2, do: :initiative
  defp kind(%{}), do: :issue
  defp kind(_issuetype), do: nil

  defp name(%{"name" => name}) when is_binary(name), do: name
  defp name(_value), do: nil

  # -- text and status --------------------------------------------------------

  defp text(fields) do
    %{
      title: Values.string(fields["summary"]),
      body: Adf.to_text(fields["description"]),
      resolution: name(fields["resolution"]),
      labels: strings(fields["labels"])
    }
  end

  defp status(%{"status" => %{} = status}) do
    name = name(status)
    category = category(status["statusCategory"], name)
    %{status: %{id: Values.string(status["id"]), name: name, category: category}}
  end

  defp status(_fields), do: %{status: nil}

  # The category of each status the site has, by id, under the same rule as an
  # issue's own status.
  defp status_categories(statuses) do
    for %{"id" => id} = status when is_binary(id) <- statuses,
        category = category(status["statusCategory"], name(status)),
        into: %{},
        do: {id, category}
  end

  defp category(%{"key" => key}, name) when is_binary(key) do
    case Map.get(@categories, key) do
      :in_progress -> review_or_in_progress(name)
      category -> category
    end
  end

  defp category(_category, _name), do: nil

  defp review_or_in_progress(name) when is_binary(name) do
    if Regex.match?(@review_name, name), do: :review, else: :in_progress
  end

  defp review_or_in_progress(_name), do: :in_progress

  # -- priority and estimate --------------------------------------------------

  defp priority(%{"priority" => %{} = priority}, ctx) do
    id = Values.string(priority["id"])
    %{priority: %{id: id, name: name(priority), rank: Map.get(ctx.priority_ranks, id)}}
  end

  defp priority(_fields, _ctx), do: %{priority: %{id: nil, name: nil, rank: 0}}

  defp estimate(fields, ctx) do
    %{
      estimate: Enum.find_value(ctx.story_points_fields, &number(fields[&1])),
      time_estimate_seconds: seconds(fields["timeoriginalestimate"])
    }
  end

  defp number(value) when is_number(value), do: value
  defp number(_value), do: nil

  defp seconds(value) when is_integer(value) and value >= 0, do: value
  defp seconds(_value), do: nil

  # -- people, hierarchy and times --------------------------------------------

  defp people(fields) do
    %{
      assignee: Values.person(fields["assignee"]),
      reporter: Values.person(fields["reporter"]),
      creator: Values.person(fields["creator"])
    }
  end

  defp hierarchy(%{"parent" => %{"id" => id} = parent}) do
    key = parent["key"]

    %{
      parent_external_id: Values.numeric_id(id),
      parent_external_key: if(JiraCloud.issue_key?(key), do: key),
      parent_kind: parent |> Map.get("fields") |> parent_kind()
    }
  end

  defp hierarchy(_fields), do: %{}

  defp parent_kind(%{"issuetype" => issuetype}), do: kind(issuetype)
  defp parent_kind(_fields), do: nil

  defp times(fields) do
    %{
      created_at: Values.utc(fields["created"]),
      updated_at: Values.utc(fields["updated"]),
      resolved_at: Values.utc(fields["resolutiondate"]),
      due_date: Values.date(fields["duedate"])
    }
  end

  # -- releases and sprint ----------------------------------------------------

  defp releases(fields, ctx) do
    %{
      components: releases(fields["components"]),
      fix_versions: releases(fields["fixVersions"]),
      sprint: sprint(ctx.sprint_field && fields[ctx.sprint_field])
    }
  end

  defp releases(values) when is_list(values) do
    for %{} = value <- values,
        do: %{name: name(value), release_date: Values.date(value["releaseDate"])}
  end

  defp releases(_values), do: []

  # The issue's current sprint, else the latest one it was in.
  defp sprint([_ | _] = sprints) do
    sprints = Enum.filter(sprints, &is_map/1)

    case Enum.find(sprints, &(&1["state"] == "active")) || List.last(sprints) do
      nil -> nil
      sprint -> sprint_attrs(sprint)
    end
  end

  defp sprint(_sprints), do: nil

  defp sprint_attrs(sprint) do
    %{
      name: name(sprint),
      state: Values.string(sprint["state"]),
      start_date: Values.utc(sprint["startDate"]),
      end_date: Values.utc(sprint["endDate"])
    }
  end

  # -- links ------------------------------------------------------------------

  defp links(%{"issuelinks" => links}) when is_list(links) do
    %{links: links |> Enum.map(&link/1) |> Enum.reject(&is_nil/1)}
  end

  defp links(_fields), do: %{links: []}

  defp link(%{"outwardIssue" => %{} = other} = link), do: link(link, other, :outward)
  defp link(%{"inwardIssue" => %{} = other} = link), do: link(link, other, :inward)
  defp link(_link), do: nil

  defp link(link, other, direction) do
    case Values.numeric_id(other["id"]) do
      nil ->
        nil

      id ->
        key = other["key"]

        %{
          type: link |> Map.get("type") |> link_type(),
          direction: direction,
          external_id: id,
          external_key: if(JiraCloud.issue_key?(key), do: key)
        }
    end
  end

  defp link_type(%{"name" => name}) when is_binary(name), do: Map.get(@link_types, name, name)
  defp link_type(_type), do: nil

  # -- activity and other fields ----------------------------------------------

  defp activity(issue, fields, ctx) do
    comments = comment_list(fields)
    attachments = Activity.attachments(fields["attachment"], ctx.site_url)

    attachments
    |> Files.elsewhere(comments, fields)
    |> Map.merge(%{
      comments: Activity.comments(comments),
      attachments: Files.mark(attachments, comments, fields, all_comments?(fields["comment"])),
      transitions: issue |> changelog_histories() |> Activity.transitions(ctx.status_categories)
    })
  end

  defp comment_list(%{"comment" => %{"comments" => comments}}), do: comments
  defp comment_list(_fields), do: []

  # A search page cuts a long comment list short, and its total says so.
  defp all_comments?(%{"comments" => comments, "total" => total})
       when is_list(comments) and is_integer(total),
       do: length(comments) >= total

  defp all_comments?(%{"comments" => comments}), do: is_list(comments)
  defp all_comments?(_comment), do: false

  defp changelog_histories(%{"changelog" => %{"histories" => histories}}), do: histories
  defp changelog_histories(_issue), do: []

  defp strings(values) when is_list(values), do: Enum.filter(values, &is_binary/1)
  defp strings(_values), do: []

  defp site_url!(site) do
    case Connection.normalize_site(site) do
      {:ok, site_url} -> site_url
      :error -> raise ArgumentError, "expected an Atlassian Cloud site URL in :site_url"
    end
  end
end
