defmodule Kanban.Imports.Rewrite.FileCopy do
  @moduledoc """
  Copies the files of one rewrite's Jira issues into Stride and then freezes
  its bundle (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5, 14.3,
  16.3 and 20), for `Kanban.Imports.Workers.RewriteFileWorker`.

  `run/3` is one attempt. It:

    1. re-reads the run and the rewrite, and does nothing unless the rewrite
       is still `preparing` in a run that is `importing` or `imported`;
    2. re-checks that the run's creator may still import into the workspace
       and loads the connection's credential
       (`Kanban.Imports.Fetch.connection_for/2`). When that is refused no
       file is asked for, and the bundle is frozen with every file not yet
       copied listed as a link: a system move, like settling a run, so that a
       rewrite is not left `preparing` because its importer lost a role;
    3. downloads each file `Kanban.Imports.Rewrite.SourceFiles.plan/1` names
       and the rewrite does not hold yet, oldest first, to a temporary file
       (`Kanban.Imports.Sources.JiraCloud.Client.download/4`, over the pinned
       connection, any redirect an error), stores it
       (`Kanban.Attachments.store_rewrite_file/3`) and deletes the temporary
       file. Steps 1 and 2 are repeated before every file. Reading stops past
       the size Jira gave for the file, or the size limit, and a body shorter
       than that size is asked for again in the next attempt. Each attempt
       starts one file further on than the one before;
    4. freezes the bundle with the files the rewrite holds and the reason
       each other one was not copied (`Kanban.Imports.Rewrite.Freeze.freeze/3`),
       and tells the pages.

  A file that fails for a passing cause leaves the rewrite `preparing`, and
  the job tries again; a stored file is never asked for or stored twice. On
  the last attempt the bundle is frozen without it. No transaction is open
  while a file is downloaded or stored.

  Names, keys and addresses come from Jira: none is logged.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments
  alias Kanban.Attachments.Limits
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.People
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.Run
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Repo

  # After this long an attempt gives its place in the two-job queue to
  # another job and goes on from the files it stored.
  @pass_ms to_timeout(minute: 10)

  # Passing failures in a row after which Jira or the storage is taken to be
  # down, and the rest waits for the next attempt.
  @max_failures_in_a_row 3

  # A rewrite untouched this long whose job is gone is enqueued again.
  @stranded_after_s 3600

  @typedoc """
  What the attempt counted: the files it copied and their bytes, and, once
  the bundle is frozen, the files listed as links because a rule refused
  them (`linked`), those that could not be copied (`failed`) and those a
  restricted comment points at, or may (`restricted`), which the bundle
  never lists.
  """
  @type stats :: %{
          copied: non_neg_integer(),
          linked: non_neg_integer(),
          failed: non_neg_integer(),
          restricted: non_neg_integer(),
          bytes: non_neg_integer(),
          board_id: integer() | nil
        }

  @type outcome :: :frozen | :retry | :snoozed | :failed | :skipped

  @typedoc "What the job returns to Oban."
  @type result :: :ok | {:error, atom()} | {:snooze, pos_integer()}

  @none %{copied: 0, linked: 0, failed: 0, restricted: 0, bytes: 0, board_id: nil}

  @doc """
  One attempt at the files of the rewrite `rewrite_id` of the run `run_id`;
  see the moduledoc. Options: `:attempt`, its number, from 1; `:last?`,
  whether no attempt follows; `:may_snooze?`, whether the job may still wait
  (when it may not, and no attempt follows, the bundle is frozen with what
  there is); and `:pass_ms`, how long the attempt goes on before it gives its
  place to another job, ten minutes unless given.
  """
  @spec run(integer(), integer(), keyword()) :: {result(), outcome(), stats()}
  def run(run_id, rewrite_id, opts) when is_integer(run_id) and is_integer(rewrite_id) do
    opts = Keyword.validate!(opts, [:last?, :may_snooze?, attempt: 1, pass_ms: @pass_ms])

    case check(run_id, rewrite_id) do
      :stop -> {:ok, :skipped, @none}
      {:ok, run, rewrite, access} -> run |> Freeze.load(rewrite) |> copy(rewrite, access, opts)
    end
  end

  @doc """
  Freezes the rewrite with what it holds, every other file listed as failed:
  for a job that crashed on its last attempt, so that its rewrite is not left
  `preparing`. Nothing happens to one that has moved on.
  """
  @spec give_up(integer(), integer()) :: result()
  def give_up(run_id, rewrite_id) do
    case preparing(run_id, rewrite_id) do
      {:ok, run, rewrite} -> freeze_held(run, rewrite)
      :stop -> :ok
    end
  end

  defp freeze_held(run, rewrite) do
    with {:ok, group} <- Freeze.load(run, rewrite),
         :ok <- Freeze.freeze(rewrite, group) do
      Review.broadcast_updated(rewrite)
    else
      :moved -> :ok
      {:error, code} -> {:error, code}
    end
  end

  @doc """
  Enqueues the copy again for every rewrite left `preparing` for an hour
  before `now` whose run is still held in staging: its job was lost, killed
  on its last attempt or never enqueued. A rewrite whose job still waits
  gets no second one, and a second one beside a running job copies nothing
  twice. For the daily `Kanban.Imports.Workers.CleanupWorker`. Returns how
  many it enqueued.
  """
  @spec requeue_stranded(DateTime.t()) :: non_neg_integer()
  def requeue_stranded(%DateTime{} = now) do
    cutoff = DateTime.add(now, -@stranded_after_s)

    from(r in Rewrite,
      as: :rewrite,
      join: run in Run,
      on: run.id == r.run_id,
      where: r.status == :preparing and r.updated_at <= ^cutoff,
      where: run.status in [:importing, :imported],
      where: exists(from(s in StagedItem, where: s.run_id == parent_as(:rewrite).run_id)),
      select: struct(r, [:id, :run_id])
    )
    |> Repo.all()
    |> Enum.count(&match?({:ok, %Oban.Job{conflict?: false}}, RewriteFileWorker.enqueue(&1)))
  end

  # -- checks ---------------------------------------------------------------------

  defp check(run_id, rewrite_id) do
    with {:ok, run, rewrite} <- preparing(run_id, rewrite_id) do
      {:ok, run, rewrite, access(run)}
    end
  end

  defp preparing(run_id, rewrite_id) do
    with %Run{status: status} = run when status in [:importing, :imported] <-
           Queries.get_run_by_id(run_id),
         %Rewrite{status: :preparing} = rewrite <-
           Repo.get_by(Rewrite, id: rewrite_id, run_id: run_id) do
      {:ok, run, rewrite}
    else
      _gone_or_moved -> :stop
    end
  end

  defp access(run) do
    case Fetch.connection_for(run, :import) do
      {:ok, access} -> access
      {:error, _code} -> :refused
    end
  end

  # -- one pass over the files ------------------------------------------------------

  # Nothing another attempt could change: the rewrite stays preparing, logged.
  defp copy({:error, code}, rewrite, _access, _opts) do
    Freeze.log_failure(rewrite, code)
    {:ok, :failed, %{@none | board_id: rewrite.board_id}}
  end

  defp copy({:ok, group}, rewrite, access, opts) do
    plan = group.rewrite |> Bundle.sent_items() |> SourceFiles.plan()
    sources = plan.copy |> not_held(rewrite) |> start_at(opts[:attempt])

    pass = %{
      rewrite: rewrite,
      uploaders: uploaders(access, sources),
      reasons: plan.refused,
      held: [],
      in_a_row: 0,
      # Whether a file failed for a passing cause, and why the pass ended
      # before the last file: a verdict, or nil.
      transient?: false,
      ended: nil,
      deadline: System.monotonic_time(:millisecond) + opts[:pass_ms],
      stats: %{@none | board_id: rewrite.board_id}
    }

    sources
    |> copy_all(access, pass)
    |> settle(group, sources, opts)
  end

  defp not_held(sources, rewrite) do
    held = Freeze.stored(rewrite)
    Enum.reject(sources, &is_map_key(held, &1.attachment.external_id))
  end

  # Each attempt starts one file further on and comes back to the ones it
  # passed at the end, so files that keep failing, or one that raises, do not
  # stop every later file from being tried.
  defp start_at([], _attempt), do: []

  defp start_at(sources, attempt) do
    {first, rest} = Enum.split(sources, rem(attempt - 1, length(sources)))
    rest ++ first
  end

  defp copy_all([], _access, pass), do: pass
  defp copy_all(_sources, :refused, pass), do: %{pass | ended: {:stop, :failed}}

  defp copy_all(sources, access, pass) do
    Fetch.touch(access.connection)

    Enum.reduce_while(sources, pass, fn source, pass ->
      case next(source, pass) do
        %{ended: nil} = pass -> {:cont, pass}
        pass -> {:halt, pass}
      end
    end)
  end

  # The run, the rewrite and the rights are read again before every file, and
  # the clock looked at.
  defp next(source, pass) do
    if System.monotonic_time(:millisecond) >= pass.deadline,
      do: %{pass | ended: {:snooze, 1}},
      else: check_and_copy(source, pass)
  end

  defp check_and_copy(source, %{rewrite: rewrite} = pass) do
    case check(rewrite.run_id, rewrite.id) do
      :stop -> %{pass | ended: :closed}
      {:ok, _run, _rewrite, :refused} -> %{pass | ended: {:stop, :failed}}
      {:ok, _run, _rewrite, access} -> source |> copy_one(access, pass) |> note(source, pass)
    end
  end

  defp copy_one(%{key: key, attachment: attachment}, access, pass) do
    with_temporary_file(fn path ->
      with {:ok, _bytes} <- download(access.connection, attachment, path) do
        store(pass.rewrite, path, attachment, %{
          external_id: attachment.external_id,
          external_key: key,
          comment_external_id: attachment[:comment_external_id],
          uploaded_by_id: Map.get(pass.uploaders, email(attachment)),
          uploaded_at: attachment[:created_at]
        })
      end
    end)
  end

  defp download(connection, attachment, path) do
    size = attachment[:size]
    limit = min(size || Limits.max_file_bytes(), Limits.max_file_bytes())

    case Client.download(connection, attachment.external_id, path, limit) do
      {:ok, bytes} when is_integer(size) and bytes < size -> {:error, {:jira, :incomplete}}
      {:ok, bytes} -> {:ok, bytes}
      {:error, reason} -> {:error, {:jira, reason}}
    end
  end

  defp store(rewrite, path, attachment, source) do
    upload = %{
      path: path,
      filename: attachment[:filename],
      content_type: attachment[:mime_type]
    }

    with {:error, reason} <- Attachments.store_rewrite_file(rewrite, upload, source),
         do: {:error, {:store, reason}}
  end

  # Plug removes the file too when the job's process ends without getting here.
  defp with_temporary_file(fun) do
    case Plug.Upload.random_file("stride-jira") do
      {:ok, path} ->
        try do
          fun.(path)
        after
          Plug.Upload.delete(path)
        end

      _no_file ->
        {:error, {:jira, :unwritable}}
    end
  end

  # -- what one file came to ----------------------------------------------------------

  defp note({:ok, file}, source, pass) do
    stats = %{
      pass.stats
      | copied: pass.stats.copied + 1,
        bytes: pass.stats.bytes + file.byte_size
    }

    verdict(:held, source.attachment.external_id, %{pass | stats: stats})
  end

  defp note({:error, reason}, source, pass),
    do: reason |> SourceFiles.classify() |> verdict(source.attachment.external_id, pass)

  defp verdict(:held, id, pass), do: %{pass | held: [id | pass.held], in_a_row: 0}

  defp verdict({:refused, reason}, id, pass),
    do: %{pass | reasons: Map.put(pass.reasons, id, reason), in_a_row: 0}

  defp verdict(:transient, _id, pass) do
    in_a_row = pass.in_a_row + 1
    ended = if in_a_row >= @max_failures_in_a_row, do: {:stop, :failed}
    %{pass | transient?: true, in_a_row: in_a_row, ended: ended}
  end

  defp verdict(ended, _id, pass), do: %{pass | ended: ended}

  # -- the end of the attempt -----------------------------------------------------------

  defp settle(%{ended: :closed} = pass, _group, _sources, _opts), do: {:ok, :skipped, pass.stats}

  defp settle(pass, group, sources, opts) do
    cond do
      match?({:snooze, _seconds}, pass.ended) and opts[:may_snooze?] ->
        {pass.ended, :snoozed, pass.stats}

      pass.transient? and not opts[:last?] ->
        {{:error, :files_unavailable}, :retry, pass.stats}

      true ->
        freeze(pass, group, sources)
    end
  end

  # Every file the pass did not come to, or that failed, gets a reason.
  defp reasons(pass, sources) do
    rest = rest_reason(pass.ended)

    sources
    |> Map.new(&{&1.attachment.external_id, rest})
    |> Map.drop(pass.held)
    |> Map.merge(pass.reasons)
  end

  defp freeze(%{rewrite: rewrite} = pass, group, sources) do
    reasons = reasons(pass, sources)

    case Freeze.freeze(rewrite, group, reasons) do
      :ok ->
        Review.broadcast_updated(rewrite)
        {:ok, :frozen, counted(pass.stats, reasons)}

      :moved ->
        {:ok, :skipped, pass.stats}

      {:error, code} ->
        {{:error, code}, :retry, pass.stats}
    end
  end

  defp rest_reason({:stop, reason}), do: reason
  defp rest_reason(_ended), do: :failed

  defp counted(stats, reasons) do
    by_reason = reasons |> Map.values() |> Enum.frequencies()
    failed = Map.get(by_reason, :failed, 0)
    restricted = Map.get(by_reason, :restricted, 0)

    %{
      stats
      | failed: failed,
        restricted: restricted,
        linked: map_size(reasons) - failed - restricted
    }
  end

  # -- who uploaded it --------------------------------------------------------------------

  # The Stride user of each uploader, by the same email matching as assignees
  # (`Kanban.Imports.People.match/3`), read once for the pass.
  defp uploaders(:refused, _sources), do: %{}

  defp uploaders(%{workspace: workspace, creator: creator}, sources) do
    people =
      for %{attachment: %{author: %{email: email} = author}} <- sources,
          is_binary(email),
          uniq: true,
          do: Map.merge(author, %{roles: [], issues: 0})

    %{matched: matched} = People.match(workspace, people, creator)
    Map.new(matched, &{&1.person.email, &1.user_id})
  end

  defp email(%{author: %{email: email}}), do: email
  defp email(_attachment), do: nil
end
