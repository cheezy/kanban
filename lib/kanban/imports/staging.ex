defmodule Kanban.Imports.Staging do
  @moduledoc """
  Writes fetched issues into staging and empties it
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6.3 and 16.3).

  `upsert_page/3` writes one page of issues for a run in one transaction. It
  upserts on `(run_id, external_id)`, so a retried page replaces its rows and
  never duplicates them, and sets each row's `byte_size` to the length of its
  `data` encoded as JSON. In the same transaction it sums the run's
  `byte_size` and, when the total is over the staging limit, rolls the page
  back and returns `{:error, :staging_limit}`. A total exactly at the limit is
  accepted. The run's row is locked first, so two pages of one run are
  checked one after the other and cannot both pass on the same total.

  The limit is read from `config :kanban, Kanban.Imports, staging_limit_bytes:`
  every time it is asked for, so an operator can raise it; it defaults to
  500,000,000 bytes (500 MB).

  Nothing here authorizes: the caller has already been allowed to act on the
  run. The staged data is untrusted Jira text and is never logged.
  """

  import Ecto.Query

  alias Kanban.Imports.HiddenFiles
  alias Kanban.Imports.Item
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Repo

  @default_limit_bytes 500_000_000

  # Rows per INSERT, well under PostgreSQL's 65,535 bind parameters at
  # eleven columns a row.
  @chunk_size 1_000

  # The parts of an issue `mapping_items/1` leaves out.
  @large_data_keys [
    "body",
    "comments",
    "attachments",
    "links",
    "transitions",
    "hidden_file_ids",
    "hidden_file_marks"
  ]

  @replaced_fields [
    :key,
    :issue_type,
    :status_category,
    :epic_key,
    :parent_key,
    :data,
    :byte_size,
    :updated_at
  ]

  @typedoc """
  One issue of a page. `external_id` (the Jira issue id) and `data` (the
  normalised issue) are required; the other keys are optional.
  """
  @type item :: %{
          required(:external_id) => String.t(),
          required(:data) => map(),
          optional(:key) => String.t() | nil,
          optional(:issue_type) => String.t() | nil,
          optional(:status_category) => String.t() | nil,
          optional(:epic_key) => String.t() | nil,
          optional(:parent_key) => String.t() | nil
        }

  @typedoc """
  Where the fetch stands after a page: Jira's `nextPageToken` for the next
  page (nil after the last) and the run's progress map.
  """
  @type cursor :: %{page_token: String.t() | nil, progress: map()}

  @doc """
  Upserts one page of issues for `run` and checks the run's staged total
  against the limit, in one transaction.

  The run must still be `fetching`: a run that has been cancelled, failed or
  moved on stages nothing, so a page in flight when the importer pressed
  Cancel cannot bring back the rows Cancel purged. With a `cursor`, the run's
  `page_token` and `progress` are written in the same transaction, so a page
  and the token of the page after it commit together and a retried job
  resumes after the last page that committed.

  Returns `{:ok, staged_bytes}`, the run's total after the page, or
  `{:error, :staging_limit}` when the page would take the total over the
  limit, in which case nothing of the page (and no cursor) is written.
  Returns `{:error, :not_found}` when the run no longer exists and
  `{:error, :not_fetching}` when it is no longer fetching. An issue that
  appears twice in one page is written once, the later copy winning.
  """
  @spec upsert_page(Run.t(), [item()], cursor() | nil) ::
          {:ok, non_neg_integer()} | {:error, :staging_limit | :not_found | :not_fetching}
  def upsert_page(%Run{id: run_id}, items, cursor \\ nil) when is_list(items) do
    rows = build_rows(run_id, items)
    Repo.transact(fn -> stage_rows(run_id, rows, cursor) end)
  end

  defp stage_rows(run_id, rows, cursor) do
    with :ok <- lock_fetching_run(run_id),
         :ok <- insert_rows(rows),
         {:ok, total} <- run_id |> staged_bytes_for() |> check_limit(limit_bytes()),
         :ok <- write_cursor(run_id, cursor) do
      {:ok, total}
    end
  end

  @doc """
  The runs `imported` at or before `imported_cutoff` that still have staged
  items and no longer need them, oldest first.

  A run keeps its items while one of its rewrites is having its bundle built
  (`preparing`, moved there in the last two days), so a purge between a Rebuild
  and its job does not take the issues the bundle is built from. Two days cover
  the job's retries; a rewrite stuck for longer keeps nothing.
  """
  @spec expired_runs(DateTime.t()) :: [Run.t()]
  def expired_runs(%DateTime{} = imported_cutoff) do
    imported_cutoff |> expired() |> order_by([r], asc: r.id) |> Repo.all()
  end

  @doc """
  Whether `run` is still one of `expired_runs/1`, read again. The caller holds
  the lock of the run's row, so a Rebuild cannot start before the purge ends.
  """
  @spec expired?(Run.t(), DateTime.t()) :: boolean()
  def expired?(%Run{id: run_id}, %DateTime{} = imported_cutoff),
    do: imported_cutoff |> expired() |> where([r], r.id == ^run_id) |> Repo.exists?()

  defp expired(imported_cutoff) do
    building_since = DateTime.add(DateTime.utc_now(), -2, :day)

    building =
      from(w in Rewrite,
        where:
          w.run_id == parent_as(:run).id and w.status == :preparing and
            w.updated_at > ^building_since
      )

    from(r in Run,
      as: :run,
      where: r.status == :imported and r.imported_at <= ^imported_cutoff,
      where: not exists(building),
      where: exists(from(s in StagedItem, where: s.run_id == parent_as(:run).id))
    )
  end

  @doc """
  Deletes the staged items of every `failed`, `cancelled` or `undone` run and
  returns how many went. Those purge their own staging as they settle; this
  catches what a crash left.
  """
  @spec purge_ended() :: non_neg_integer()
  def purge_ended do
    ended = from(r in Run, where: r.status in [:failed, :cancelled, :undone], select: r.id)

    {count, _} = StagedItem |> where([s], s.run_id in subquery(ended)) |> Repo.delete_all()

    count
  end

  @doc "Deletes every staged item of `run`. Returns `{:ok, deleted_count}`."
  @spec purge(Run.t()) :: {:ok, non_neg_integer()}
  def purge(%Run{id: run_id}) do
    {count, _} = StagedItem |> where([s], s.run_id == ^run_id) |> Repo.delete_all()
    {:ok, count}
  end

  @doc """
  `run`'s staged items with only what `Kanban.Imports.Rewrite.Split` reads:
  `key`, `status_category`, `epic_key`, `parent_key`, and `kind`,
  `resolution`, `resolved_at`, `status` and `title` from `data`, which is never
  loaded whole (staging can hold 500 MB). `transitions` comes only with an issue
  that has a resolution and is not done in Jira, the only one Split reads it of.
  `restricted?` is true only for an issue Jira restricts to some people
  (`Kanban.Imports.Sources.JiraCloud.Normalize.restricted?/1`). Items with no
  key are left out, since Split has nothing to place them by. The title and the
  resolution are untrusted Jira text.

  `source` is where to read them: staging, or what the report keeps of it once
  it is purged (`Kanban.Imports.Report.Ledger.source/0`).
  """
  @spec split_items(Run.t(), Ecto.Queryable.t()) :: [StagedItem.t()]
  def split_items(%Run{id: run_id}, source \\ StagedItem) do
    source
    |> where([s], s.run_id == ^run_id and not is_nil(s.key))
    |> select([s], %{
      external_id: s.external_id,
      key: s.key,
      status_category: s.status_category,
      epic_key: s.epic_key,
      parent_key: s.parent_key,
      kind: fragment("?->>'kind'", s.data),
      resolution: fragment("?->>'resolution'", s.data),
      resolved_at: fragment("?->>'resolved_at'", s.data),
      transitions:
        fragment(
          "CASE WHEN ?->>'resolution' IS NOT NULL AND ? IS DISTINCT FROM 'done' THEN ?->'transitions' END",
          s.data,
          s.status_category,
          s.data
        ),
      status: fragment("?->'status'", s.data),
      title: fragment("?->>'title'", s.data),
      # The question mark of the key itself is escaped.
      restricted: fragment("?->'restricted\\?'", s.data)
    })
    |> Repo.all()
    |> Enum.map(&split_item(run_id, &1))
  end

  defp split_item(run_id, row) do
    %StagedItem{
      run_id: run_id,
      external_id: row.external_id,
      key: row.key,
      status_category: row.status_category,
      epic_key: row.epic_key,
      parent_key: row.parent_key,
      data: %{
        "kind" => row.kind,
        "resolution" => row.resolution,
        "resolved_at" => row.resolved_at,
        "transitions" => row.transitions,
        "status" => row.status,
        "title" => row.title,
        "restricted?" => row.restricted === true
      }
    }
  end

  @doc """
  What `fun` returns for each not-started issue of `run`, by key. `fun` gets
  the parts of `data` that `Kanban.Imports.Rewrite.Signals` reads: `"body"`,
  `"updated_at"`, `"estimate"` and `"time_estimate_seconds"`. The issues are
  streamed, so the descriptions are never all in memory. An issue with no known
  category is not started, as in Split. The data is untrusted Jira text.
  """
  @spec map_not_started(Run.t(), (map() -> result)) :: %{String.t() => result}
        when result: term()
  def map_not_started(%Run{id: run_id}, fun) when is_function(fun, 1) do
    query =
      from(s in StagedItem,
        where: s.run_id == ^run_id and not is_nil(s.key),
        where:
          is_nil(s.status_category) or s.status_category not in ["in_progress", "review", "done"],
        select:
          {s.key,
           %{
             "body" => fragment("?->>'body'", s.data),
             "updated_at" => fragment("?->>'updated_at'", s.data),
             "estimate" => fragment("?->'estimate'", s.data),
             "time_estimate_seconds" => fragment("?->'time_estimate_seconds'", s.data)
           }}
      )

    # `fun` runs inside the transaction, so a run near the staging limit may
    # hold it for longer than the 15 seconds a transaction gets by default.
    {:ok, results} =
      Repo.transact(
        fn ->
          {:ok, query |> Repo.stream() |> Map.new(fn {key, data} -> {key, fun.(data)} end)}
        end,
        timeout: to_timeout(minute: 1)
      )

    results
  end

  @doc """
  `run`'s staged items with their whole `data`, for
  `Kanban.Imports.Planner`, ordered by id. Items with no key are left out,
  as in `split_items/1`. This loads every staged issue in full (up to the
  staging limit); only the preview and the import job read it. The data is
  untrusted Jira text.
  """
  @spec plan_items(Run.t()) :: [StagedItem.t()]
  def plan_items(%Run{id: run_id}) do
    StagedItem
    |> where([s], s.run_id == ^run_id and not is_nil(s.key))
    |> order_by([s], asc: s.id)
    |> select(
      [s],
      struct(s, [
        :id,
        :run_id,
        :external_id,
        :key,
        :status_category,
        :epic_key,
        :parent_key,
        :data
      ])
    )
    |> Repo.all()
  end

  @doc """
  `run`'s staged items as `plan_items/1` gives them, but without the large
  parts of `data` the Mapping page never reads: the description, the
  comments, the files, the links and the history, which stays only where
  `split_items/1` has it, so both split alike. The page builds its lists
  from them, and a save checks against them. The data is untrusted Jira text.
  """
  @spec mapping_items(Run.t()) :: [StagedItem.t()]
  def mapping_items(%Run{id: run_id}) do
    StagedItem
    |> where([s], s.run_id == ^run_id and not is_nil(s.key))
    |> order_by([s], asc: s.id)
    |> select([s], %StagedItem{
      id: s.id,
      run_id: s.run_id,
      external_id: s.external_id,
      key: s.key,
      status_category: s.status_category,
      epic_key: s.epic_key,
      parent_key: s.parent_key,
      data:
        fragment(
          "? - CASE WHEN ?->>'resolution' IS NOT NULL AND ? IS DISTINCT FROM 'done' THEN ?::text[] ELSE ?::text[] END",
          s.data,
          s.data,
          s.status_category,
          ^(@large_data_keys -- ["transitions"]),
          ^@large_data_keys
        )
    })
    |> Repo.all()
  end

  @doc """
  The whole `data` of `run`'s staged items named in `keys`, by key, for one
  rewrite's bundle. A key with no staged item is missing from the map. The
  data is untrusted Jira text.
  """
  @spec items_data(Run.t(), [String.t()]) :: %{optional(String.t()) => map()}
  def items_data(%Run{id: run_id}, keys) when is_list(keys) do
    from(s in StagedItem, where: s.run_id == ^run_id and s.key in ^keys, select: {s.key, s.data})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  What the restricted comments on all of `run`'s staged issues may point at
  on another issue: `hidden_file_ids` and `hidden_file_marks` of each
  `Kanban.Imports.Item`, to compare files with
  (`Kanban.Imports.HiddenFiles.hidden?/3`).
  """
  @spec hidden_files(Run.t()) :: HiddenFiles.t()
  def hidden_files(%Run{id: run_id}) do
    from(s in StagedItem,
      where: s.run_id == ^run_id,
      where:
        fragment("jsonb_path_exists(?, '$.hidden_file_ids[0]')", s.data) or
          fragment("jsonb_path_exists(?, '$.hidden_file_marks[0]')", s.data),
      select: [
        fragment("jsonb_path_query_array(?, '$.hidden_file_ids[*]')", s.data),
        fragment("jsonb_path_query_array(?, '$.hidden_file_marks[*]')", s.data)
      ]
    )
    |> Repo.all()
    |> List.flatten()
    |> MapSet.new()
  end

  @doc """
  The staged issue `external_id` of `run` as a `Kanban.Imports.Item` holding
  only its attachments, or nil when it is not staged (any more) or cannot be
  decoded. The rest of its text is never loaded. The files' names are
  untrusted Jira text.
  """
  @spec files_item(Run.t(), String.t()) :: Item.t() | nil
  def files_item(%Run{id: run_id}, external_id) when is_binary(external_id) do
    from(s in StagedItem,
      where: s.run_id == ^run_id and s.external_id == ^external_id,
      select: %{
        "external_id" => s.external_id,
        "external_key" => s.key,
        "attachments" => fragment("?->'attachments'", s.data)
      }
    )
    |> Repo.one()
    |> Item.Decoder.decode()
    |> case do
      {:ok, item} -> item
      :error -> nil
    end
  end

  @doc """
  Every staged issue of `run` that has a file, as `files_item/2` gives it, in
  the order they were staged. The files' names are untrusted Jira text.
  `source` is as for `split_items/2`.
  """
  @spec files_items(Run.t(), Ecto.Queryable.t()) :: [Item.t()]
  def files_items(%Run{id: run_id}, source \\ StagedItem) do
    from(s in source,
      where: s.run_id == ^run_id,
      where: fragment("jsonb_path_exists(?, '$.attachments[0]')", s.data),
      order_by: [asc: s.id],
      select: %{
        "external_id" => s.external_id,
        "external_key" => s.key,
        "attachments" => fragment("?->'attachments'", s.data)
      }
    )
    |> Repo.all()
    |> Enum.flat_map(fn data ->
      case Item.Decoder.decode(data) do
        {:ok, item} -> [item]
        :error -> []
      end
    end)
  end

  @doc """
  `run`'s staged items as `Kanban.Imports.Item`s holding only the people
  they name (assignee, reporter, comment authors and changelog actors),
  for `Kanban.Imports.People.collect/1`. Only those parts of `data` are
  read, so the issues' text is never loaded. Items with no key, or that
  cannot be decoded, are left out. The people are untrusted Jira data.

  Nobody is named for a restricted comment, nor for a change of a comment, a
  file or logged time, which can be a restricted one's: the list would say who
  wrote what the archive (`Kanban.Imports.Archive.Line`) only marks.
  """
  @spec people_items(Run.t()) :: [Item.t()]
  def people_items(%Run{id: run_id}) do
    StagedItem
    |> where([s], s.run_id == ^run_id and not is_nil(s.key))
    |> order_by([s], asc: s.id)
    |> select([s], %{
      external_id: s.external_id,
      key: s.key,
      assignee: fragment("?->'assignee'", s.data),
      reporter: fragment("?->'reporter'", s.data),
      authors:
        fragment(
          ~S{jsonb_path_query_array(?, '$.comments[*] \? (@."restricted\?" == false).author')},
          s.data
        ),
      actors:
        fragment(
          ~S{jsonb_path_query_array(?, '$.transitions[*] \? (!(@.field like_regex "^[[:space:]]*(comment|attachment|worklogid|timespent|timeestimate)[[:space:]]*$" flag "i")).actor')},
          s.data
        )
    })
    |> Repo.all()
    |> Enum.flat_map(&people_item/1)
  end

  defp people_item(row) do
    data = %{
      "external_id" => row.external_id,
      "external_key" => row.key,
      "assignee" => row.assignee,
      "reporter" => row.reporter,
      "comments" => for(author <- List.wrap(row.authors), do: %{"author" => author}),
      "transitions" => for(actor <- List.wrap(row.actors), do: %{"actor" => actor})
    }

    case Item.Decoder.decode(data) do
      {:ok, item} -> [item]
      :error -> []
    end
  end

  @doc """
  An `Kanban.Imports.Item` in the shape of one issue of `upsert_page/3`:
  its id, key, type, status category, epic and parent keys as columns, and
  `data`, the item as JSON, so it reads back the same from the jsonb column
  (`Kanban.Imports.Item.Decoder` turns it back into an item).
  """
  @spec item_row(Item.t()) :: item()
  def item_row(%Item{} = item) do
    %{
      external_id: item.external_id,
      key: item.external_key,
      issue_type: item.source_type,
      status_category: status_category(item.status),
      epic_key: if(item.parent_kind == :epic, do: item.parent_external_key),
      parent_key: item.parent_external_key,
      data: item |> Jason.encode!() |> Jason.decode!()
    }
  end

  defp status_category(%{category: category}) when is_atom(category) and not is_nil(category),
    do: Atom.to_string(category)

  defp status_category(_status), do: nil

  @doc "The sum of `byte_size` over `run`'s staged items, in bytes."
  @spec staged_bytes(Run.t()) :: non_neg_integer()
  def staged_bytes(%Run{id: run_id}), do: staged_bytes_for(run_id)

  @doc "The staging limit per run, in bytes."
  @spec limit_bytes() :: pos_integer()
  def limit_bytes do
    :kanban
    |> Application.get_env(Kanban.Imports, [])
    |> Keyword.get(:staging_limit_bytes, @default_limit_bytes)
  end

  @doc "The `byte_size` a staged item's `data` is counted as: its JSON length."
  @spec encoded_size(map()) :: non_neg_integer()
  def encoded_size(data) when is_map(data) do
    data |> Jason.encode_to_iodata!() |> IO.iodata_length()
  end

  defp build_rows(run_id, items) do
    now = DateTime.utc_now(:second)

    items
    |> Enum.map(&build_row(run_id, &1, now))
    |> Enum.reverse()
    |> Enum.uniq_by(& &1.external_id)
    |> Enum.reverse()
  end

  defp build_row(run_id, %{external_id: external_id, data: data} = item, now)
       when is_binary(external_id) and external_id != "" and is_map(data) do
    %{
      run_id: run_id,
      external_id: external_id,
      key: Map.get(item, :key),
      issue_type: Map.get(item, :issue_type),
      status_category: Map.get(item, :status_category),
      epic_key: Map.get(item, :epic_key),
      parent_key: Map.get(item, :parent_key),
      data: data,
      byte_size: encoded_size(data),
      inserted_at: now,
      updated_at: now
    }
  end

  defp lock_fetching_run(run_id) do
    query = from(r in Run, where: r.id == ^run_id, select: r.status, lock: "FOR UPDATE")

    case Repo.one(query) do
      nil -> {:error, :not_found}
      :fetching -> :ok
      _other -> {:error, :not_fetching}
    end
  end

  defp insert_rows(rows) do
    rows
    |> Enum.chunk_every(@chunk_size)
    |> Enum.each(fn chunk ->
      Repo.insert_all(StagedItem, chunk,
        on_conflict: {:replace, @replaced_fields},
        conflict_target: [:run_id, :external_id]
      )
    end)
  end

  defp write_cursor(_run_id, nil), do: :ok

  defp write_cursor(run_id, %{page_token: token, progress: progress}) when is_map(progress) do
    Run
    |> where([r], r.id == ^run_id)
    |> Repo.update_all(
      set: [page_token: token, progress: progress, updated_at: DateTime.utc_now(:second)]
    )

    :ok
  end

  defp staged_bytes_for(run_id) do
    StagedItem
    |> where([s], s.run_id == ^run_id)
    |> select([s], coalesce(sum(s.byte_size), 0))
    |> Repo.one()
  end

  defp check_limit(total, limit) when total > limit, do: {:error, :staging_limit}
  defp check_limit(total, _limit), do: {:ok, total}
end
