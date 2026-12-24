defmodule Kanban.Imports.Attachments do
  @moduledoc """
  Copies the Jira files of a board's imported issues onto the tasks they
  became (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 14.3, 16.3 and
  20), for `Kanban.Imports.Workers.AttachmentWorker`. The files of work an
  agent rewrites go another way (`Kanban.Imports.Rewrite.FileCopy`).

  `after_write/3` enqueues the job once a board has committed, when an issue
  on it has a file. `run/3` is one attempt. It:

    1. does nothing unless the run is still `importing` or `imported`;
    2. when the run was set to leave its files in Jira
       (`Kanban.Imports.FileChoice`), records each one it would have copied
       as `link_only`, asks nothing of Jira and stops. Otherwise checks the
       plan of the board once, before anything is asked of Jira: on one
       without attachments every file stays a link, with the reason `plan`.
       Either way a file another rule refuses keeps that rule's reason;
    3. goes over the board's tasks whose issue has files, in the order they
       were imported, and over each task's files oldest first, so the
       per-task limit keeps the earliest ones. After a file the quota has no
       room for, only the tasks before it that still have files to try are
       asked for. A file with an import attachment link or a recorded reason
       is settled and not looked at again;
    4. for each file, re-reads the run, the task and the rights of the run's
       creator (`Kanban.Imports.Fetch.connection_for/2`), passes over a file
       another job has copied by now, downloads it
       (`Kanban.Imports.FileDownload`) and stores it
       (`Kanban.Attachments.import_attachment/4`), which checks its contents
       against its type and writes the link with it, on the comment that shows
       it (`Kanban.Imports.Attachments.CommentMatch`) or else on the task. No
       transaction is open during the download;
    5. records why each file that stays a link was not copied
       (`Kanban.Imports.Attachments.NotCopied`), task by task. A file a
       restricted comment points at, or may, is only counted;
    6. tells the board to reload, once, when it copied anything.

  **A retry copies nothing twice**: the link commits with the attachment and
  is unique. What is left to do is read from the database each time; nothing
  is kept in the job. A file that fails for a passing cause is tried again in
  the next attempt, and keeps its place meanwhile: while it waits, a later
  file is not given the last room its task has. On the last attempt it is
  recorded as `failed`.

  A failed file someone asked to try again
  (`Kanban.Imports.Attachments.Retry`) counts as not settled. When the job
  gives up without having asked for it, it is not recorded as failed again:
  it goes on waiting, for another job of the board or for
  `Kanban.Imports.Attachments.Stranded` the next day.

  Staging is purged some time after the import; what was not settled by then
  is not asked for any more.

  Names, keys and addresses come from Jira: none is logged.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Attachments
  alias Kanban.Imports.Attachments.CommentMatch
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.FileChoice
  alias Kanban.Imports.FileDownload
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Plans
  alias Kanban.Repo

  require Logger

  # After this long an attempt gives its place in the two-job queue to
  # another job and goes on from what it settled.
  @pass_ms to_timeout(minute: 10)

  # Passing failures in a row after which Jira or the storage is taken to be
  # down, and the rest waits for the next attempt.
  @max_failures_in_a_row 3

  @typedoc """
  What the attempt counted: the files it copied and their bytes, those it
  recorded as links because a rule refused them (`linked`) or because they
  could not be copied (`failed`), and, once the board's files are settled,
  those a restricted comment points at, or may (`restricted`).
  """
  @type stats :: %{
          copied: non_neg_integer(),
          linked: non_neg_integer(),
          failed: non_neg_integer(),
          restricted: non_neg_integer(),
          bytes: non_neg_integer()
        }

  @type outcome :: :settled | :retry | :snoozed | :skipped

  @typedoc "What the job returns to Oban."
  @type result :: :ok | {:error, atom()} | {:snooze, pos_integer()}

  @none %{copied: 0, linked: 0, failed: 0, restricted: 0, bytes: 0}

  # -- after the board is written ----------------------------------------------------

  @doc """
  Enqueues the copy for the board the import job for `container_key` of `run`
  wrote, given the writer's `result` (`Kanban.Imports.Writer.write_board/3`),
  when an issue on it has a file. A retry whose board is already written does
  the same. Any other result does nothing. Returns `:ok`; a job that could
  not be enqueued is logged, because the board is written all the same.
  """
  @spec after_write(Run.t(), String.t(), term()) :: :ok
  def after_write(%Run{} = run, _container_key, {:ok, %{board: %{id: board_id}}}),
    do: enqueue(run, board_id)

  def after_write(%Run{} = run, container_key, {:ok, :already_written})
      when is_binary(container_key) do
    case Queries.run_board_id(run.id, container_key) do
      nil -> :ok
      board_id -> enqueue(run, board_id)
    end
  end

  def after_write(%Run{}, _container_key, _result), do: :ok

  defp enqueue(%Run{id: run_id}, board_id) do
    if run_id |> links_with_files(board_id) |> Repo.exists?(timeout: :infinity) do
      case AttachmentWorker.enqueue(run_id, board_id) do
        {:ok, _job} -> :ok
        {:error, _reason} -> log_not_enqueued(run_id, board_id)
      end
    else
      :ok
    end
  end

  defp log_not_enqueued(run_id, board_id),
    do: Logger.warning("Jira import run #{run_id}: files of board #{board_id} not enqueued")

  # The import links of the board's tasks whose issue is staged with a file.
  defp links_with_files(run_id, board_id) do
    from(l in TaskLink,
      join: s in StagedItem,
      on: s.run_id == l.run_id and s.external_id == l.external_id,
      where: l.run_id == ^run_id and l.board_id == ^board_id and not is_nil(l.task_id),
      where: fragment("jsonb_path_exists(?, '$.attachments[0]')", s.data),
      order_by: [asc: l.id],
      select: l.id
    )
  end

  # -- one attempt -------------------------------------------------------------------

  @doc """
  One attempt at the files of the board `board_id` of the run `run_id`; see
  the moduledoc. Options: `:attempt`, its number, from 1; `:last?`, whether no
  attempt follows; `:may_snooze?`, whether the job may still wait; and
  `:pass_ms`, how long the attempt goes on before it gives its place to
  another job, ten minutes unless given.
  """
  @spec run(integer(), integer(), keyword()) :: {result(), outcome(), stats()}
  def run(run_id, board_id, opts) when is_integer(run_id) and is_integer(board_id) do
    opts = Keyword.validate!(opts, [:last?, :may_snooze?, attempt: 1, pass_ms: @pass_ms])

    with {:ok, run} <- live_run(run_id),
         [_ | _] = link_ids <- link_ids(run_id, board_id) do
      link_ids |> SourceFiles.start_at(opts[:attempt]) |> copy(run, board_id, opts)
    else
      :stop -> {:ok, :skipped, @none}
      [] -> {:ok, :settled, @none}
    end
  end

  @doc """
  Records each file of the board that is not settled, with the reason it was
  not to be copied or as failed: for a job that crashed on its last attempt.
  A file someone asked to try again goes on waiting. Nothing happens to a run
  that has moved on.
  """
  @spec give_up(integer(), integer()) :: :ok
  def give_up(run_id, board_id) do
    with {:ok, run} <- live_run(run_id) do
      _stats = settle_all(link_ids(run_id, board_id), run, :given_up, @none)
    end

    :ok
  end

  @doc """
  Whether a file on one of the tasks with the import links `link_ids` is
  neither copied nor listed with a reason. A restricted file does not count:
  it never will be.
  """
  @spec unsettled?(Run.t(), [integer()]) :: boolean()
  def unsettled?(%Run{} = run, link_ids) when is_list(link_ids) do
    hidden = Staging.hidden_files(run)
    Enum.any?(link_ids, &(&1 |> todo(run, hidden) |> anything_to_do?()))
  end

  defp anything_to_do?(nil), do: false
  defp anything_to_do?(%{copy: copy, refused: refused}), do: copy != [] or refused != []

  defp live_run(run_id) do
    case Queries.get_run_by_id(run_id) do
      %Run{status: status} = run when status in [:importing, :imported] -> {:ok, run}
      _gone_or_moved -> :stop
    end
  end

  defp link_ids(run_id, board_id),
    do: run_id |> links_with_files(board_id) |> Repo.all(timeout: :infinity)

  defp copy(link_ids, run, board_id, opts) do
    pass = %{
      run: run,
      hidden: Staging.hidden_files(run),
      last?: opts[:last?] == true,
      # Why the pass ended before the last file: a verdict, :unavailable for
      # too many failures in a row, or nil; and whether it left a file to the
      # next attempt.
      ended: refusal(run, board_id),
      left?: false,
      # The import link of the first task the quota had no room for: from it
      # on, no file is asked for.
      full_from: nil,
      in_a_row: 0,
      deadline: System.monotonic_time(:millisecond) + opts[:pass_ms],
      stats: @none
    }

    pass = Enum.reduce_while(link_ids, pass, &next_task/2)
    if pass.stats.copied > 0, do: reload_board(board_id)
    settle(pass, link_ids, opts)
  end

  # What stops the whole pass before a request is sent.
  defp refusal(run, board_id) do
    with false <- FileChoice.link_only?(run),
         :ok <- Plans.check_board(board_id, :attachments, surface: :context),
         {:ok, access} <- Fetch.connection_for(run, :import) do
      Fetch.touch(access.connection)
      nil
    else
      true -> {:stop, :link_only}
      {:error, {:plan_required, _feature}} -> {:stop, :plan}
      {:error, _code} -> {:stop, :failed}
    end
  end

  # What Kanban.Imports.Writer.announce_written_board/2 sends too.
  defp reload_board(board_id) do
    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {Kanban.Columns, :columns_changed, board_id}
    )
  end

  # -- one task ----------------------------------------------------------------------

  defp next_task(_link_id, %{ended: ended} = pass) when ended != nil, do: {:halt, pass}

  defp next_task(link_id, pass) do
    case todo(link_id, pass.run, pass.hidden) do
      nil -> {:cont, pass}
      todo -> {:cont, copy_task(todo, pass)}
    end
  end

  # What is left to settle on one task, or nil when it is gone.
  defp todo(link_id, run, hidden) do
    with %TaskLink{task_id: task_id} = link when is_integer(task_id) <-
           Repo.get(TaskLink, link_id),
         %{} = item <- Staging.files_item(run, link.external_id) do
      item |> SourceFiles.hide(hidden) |> open_files(link, run)
    else
      _gone -> nil
    end
  end

  # The files with no import attachment link and no recorded reason: those to
  # copy, oldest first, and those refused without asking Jira. A restricted
  # one is never listed, not even by name, only counted. `asked` are the ids
  # someone asked to try again.
  defp open_files(item, link, run) do
    %{copy: copy, refused: reasons} = SourceFiles.plan([item], run)
    {settled, asked} = settled_and_asked(link)

    %{
      link: link,
      asked: asked,
      copy: copy |> Enum.map(& &1.attachment) |> not_settled(settled),
      refused: item.attachments |> not_settled(settled) |> refused(reasons),
      restricted: reasons |> Map.values() |> Enum.count(&(&1 == :restricted))
    }
  end

  defp settled_and_asked(link) do
    {asked, recorded} = link |> NotCopied.list() |> Enum.split_with(& &1.retry?)
    recorded = MapSet.new(recorded, & &1.id)
    {link |> NotCopied.copied_ids() |> MapSet.union(recorded), MapSet.new(asked, & &1.id)}
  end

  defp not_settled(files, settled), do: Enum.reject(files, &(&1.external_id in settled))

  defp refused(files, reasons) do
    for %{external_id: id} = file <- files,
        reasons[id] not in [nil, :restricted],
        do: note(file, reasons[id])
  end

  defp note(file, reason), do: %{id: file.external_id, filename: file[:filename], reason: reason}

  defp copy_task(todo, pass) do
    # waiting: the files that failed for a passing cause and will be tried
    # again, each of which keeps a place on the task.
    task = %{link: todo.link, notes: todo.refused, waiting: 0}
    {task, pass} = copy_files(todo.copy, task, pass)
    %{pass | stats: record(pass.stats, todo, task.notes)}
  end

  defp record(stats, %{link: link, restricted: restricted}, notes),
    do: stats |> count(list(link, notes)) |> Map.update!(:restricted, &(&1 + restricted))

  # Lists `notes` on the task's import link and returns those it lists: not a
  # file another job has copied meanwhile, and none on a link that is gone.
  defp list(_link, []), do: []

  defp list(link, notes) do
    case NotCopied.record(link.id, notes) do
      :ok ->
        copied = NotCopied.copied_ids(link)
        Enum.reject(notes, &(&1.id in copied))

      :gone ->
        []
    end
  end

  defp count(stats, notes) do
    {failed, linked} = Enum.split_with(notes, &(&1.reason == :failed))
    %{stats | failed: stats.failed + length(failed), linked: stats.linked + length(linked)}
  end

  defp copy_files([], task, pass), do: {task, pass}

  defp copy_files([file | rest] = files, task, pass) do
    case check(file, task, pass) do
      {:ok, access} ->
        {task, pass} = file |> copy_one(access, task.link) |> verdict(file, task, pass)
        if pass.ended, do: {task, pass}, else: copy_files(rest, task, pass)

      :copied ->
        copy_files(rest, task, pass)

      stop ->
        leave_files(stop, files, task, pass)
    end
  end

  # The task or the quota takes no more files: the rest are links, asking Jira
  # nothing, but for those another job has just stored.
  defp leave_files({:full, reason}, files, task, pass) do
    rest = not_settled(files, NotCopied.copied_ids(task.link))
    {Enum.reduce(rest, task, &add_note(&2, &1, reason)), pass}
  end

  # What room is left belongs to older files that are tried again.
  defp leave_files(:wait, _files, task, pass), do: {task, %{pass | left?: true}}
  defp leave_files(:gone, _files, task, pass), do: {task, pass}
  defp leave_files({:ended, ended}, _files, task, pass), do: {task, %{pass | ended: ended}}

  # -- one file ----------------------------------------------------------------------

  # The clock, the run, the task and its room, whether another job has copied
  # the file by now, and the rights are looked at again before every file.
  defp check(file, task, pass) do
    with :ok <- in_time(pass),
         {:ok, run} <- live_run(pass.run.id),
         :ok <- task_there(task.link),
         :ok <- not_copied(file, task.link),
         :ok <- quota(task.link, pass),
         :ok <- room(task, pass) do
      access(run)
    else
      :stop -> {:ended, :closed}
      other -> other
    end
  end

  defp in_time(pass) do
    if System.monotonic_time(:millisecond) >= pass.deadline,
      do: {:ended, {:snooze, 1}},
      else: :ok
  end

  defp task_there(%TaskLink{id: id, task_id: task_id}) do
    there? = from(l in TaskLink, where: l.id == ^id and l.task_id == ^task_id) |> Repo.exists?()
    if there?, do: :ok, else: :gone
  end

  defp not_copied(file, link),
    do: if(file.external_id in NotCopied.copied_ids(link), do: :copied, else: :ok)

  # The tasks before the one whose file the quota refused come round again at
  # the end of the pass, or in the next attempt; they come first in the order
  # of the list, and a file of theirs may be smaller and still fit.
  defp quota(%TaskLink{id: id}, %{full_from: from}) when is_integer(from) and id >= from,
    do: {:full, :quota}

  defp quota(_link, _pass), do: :ok

  defp room(task, pass) do
    case Attachments.import_room(task.link.task_id) do
      0 -> {:full, :too_many_files}
      room when room <= task.waiting and not pass.last? -> :wait
      _room -> :ok
    end
  end

  defp access(run) do
    case Fetch.connection_for(run, :import) do
      {:ok, access} -> {:ok, access}
      {:error, _code} -> {:ended, {:stop, :failed}}
    end
  end

  defp copy_one(file, access, link) do
    FileDownload.with_file(access.connection, file, fn path ->
      upload = %{path: path, filename: file[:filename], content_type: file[:mime_type]}

      source = %{
        uploaded_by_id:
          access |> FileDownload.uploaders([file]) |> FileDownload.uploader_id(file),
        uploaded_at: file[:created_at],
        comment_id: CommentMatch.comment_id(link, file)
      }

      with {:error, reason} <-
             Attachments.import_attachment(link, file.external_id, upload, source),
           do: {:error, {:store, reason}}
    end)
  end

  defp verdict({:ok, attachment}, _file, task, pass) do
    stats = %{
      pass.stats
      | copied: pass.stats.copied + 1,
        bytes: pass.stats.bytes + attachment.byte_size
    }

    {task, %{pass | stats: stats, in_a_row: 0}}
  end

  defp verdict({:error, reason}, file, task, pass) do
    case SourceFiles.classify(reason) do
      :held -> {task, %{pass | in_a_row: 0}}
      {:refused, reason} -> {add_note(task, file, reason), %{pass | in_a_row: 0}}
      {:stop, :quota} -> {add_note(task, file, :quota), quota_full(pass, task.link)}
      :transient -> transient(file, task, pass)
      ended -> {task, %{pass | ended: ended}}
    end
  end

  defp quota_full(pass, %TaskLink{id: id}),
    do: %{pass | in_a_row: 0, full_from: min(pass.full_from || id, id)}

  defp transient(file, task, %{last?: last?} = pass) do
    in_a_row = pass.in_a_row + 1
    ended = if in_a_row >= @max_failures_in_a_row, do: :unavailable
    task = if last?, do: add_note(task, file, :failed), else: task

    {%{task | waiting: task.waiting + 1},
     %{pass | in_a_row: in_a_row, ended: ended, left?: pass.left? or not last?}}
  end

  defp add_note(task, file, reason), do: %{task | notes: [note(file, reason) | task.notes]}

  # -- the end of the attempt ----------------------------------------------------------

  defp settle(%{ended: :closed} = pass, _link_ids, _opts), do: {:ok, :skipped, open(pass.stats)}

  # Nothing another file or attempt could change.
  defp settle(%{ended: {:stop, reason}} = pass, link_ids, _opts),
    do: {:ok, :settled, settle_all(link_ids, pass.run, reason, pass.stats)}

  defp settle(pass, link_ids, opts) do
    cond do
      match?({:snooze, _seconds}, pass.ended) and opts[:may_snooze?] ->
        {pass.ended, :snoozed, open(pass.stats)}

      pass.ended == nil and not pass.left? ->
        {:ok, :settled, pass.stats}

      pass.last? ->
        {:ok, :settled, settle_all(link_ids, pass.run, :given_up, pass.stats)}

      true ->
        {{:error, :files_unavailable}, :retry, open(pass.stats)}
    end
  end

  # Restricted files are counted once, when the board's files are settled.
  defp open(stats), do: %{stats | restricted: 0}

  # Records `reason` for every file that is left, and why a rule refuses it
  # where one does. Nothing is asked of Jira. `:given_up`, for a job out of
  # attempts, records them as failed but for those someone asked to try again.
  defp settle_all(link_ids, run, reason, stats) do
    hidden = Staging.hidden_files(run)

    Enum.reduce(link_ids, open(stats), fn link_id, stats ->
      case todo(link_id, run, hidden) do
        nil -> stats
        todo -> settle_task(todo, reason, stats)
      end
    end)
  end

  defp settle_task(todo, :given_up, stats) do
    settle_task(%{todo | copy: not_settled(todo.copy, todo.asked)}, :failed, stats)
  end

  defp settle_task(todo, reason, stats) do
    record(stats, todo, todo.refused ++ Enum.map(todo.copy, &note(&1, reason)))
  end
end
