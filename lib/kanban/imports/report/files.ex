defmodule Kanban.Imports.Report.Files do
  @moduledoc """
  The files part of a run's report (`Kanban.Imports.Report`,
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 14.3 and 21.3): each
  staged Jira file in exactly one outcome, so the counts add up to the number
  of files and none is lost silently. The files that stay links to Jira, and
  those that failed, are listed with their issue's key and the reason.

  A file is, by the first rule that matches:

    1. `:restricted` when a restricted comment points at it, or may. It is
       only counted, never listed, not even by name;
    2. on an issue written as a task: `:copied` when the task was given it
       (even if it was removed in Stride since); `:waiting` when it failed
       and is to be tried again; `:failed` or `:linked` when the task's
       import link lists it with the reason `failed` or with another one;
       `:not_imported` when the task was deleted; else `:waiting`, for the
       copy that has not come to it yet;
    3. `:waiting` while its issue's board is being written;
    4. on an issue an agent rewrites, with the latest round of its group's
       rewrite: `:in_rewrite` until the bundle is frozen. After that
       `:failed` or `:linked` when the bundle lists it as not copied, and
       when the rewrite holds it, `:in_rewrite` until sign-off, and then
       `:copied` when a task that was written uses it, `:waiting` while it is
       still to be copied onto one, even when a limit refuses it for now
       (`Kanban.Imports.Rewrite.TaskFiles` tries it every day), or `:linked`
       with the reason `not_used` when no task does. Once signed off, a file
       of an issue no task was written from, or whose tasks were deleted
       since, is only `:waiting` or, on a dropped issue whose file another
       issue's task uses, `:copied`;
    5. `:board_deleted` when its issue's board was deleted since, and with it
       what says where the file went;
    6. `:not_imported` otherwise: its issue was left in Jira, dropped, held
       out, restricted and kept from the agent, or never written, or its tasks
       were deleted, so there is none to hold it.

  A bundle lists the files it holds without their Jira ids. They are in the
  order of the issue's staged files, less those it lists as not copied, so
  they are matched by that order.

  The files counted are those of the staged issues or, once staging is purged,
  those the report keeps of them (`Kanban.Imports.Report.Ledger`). No file can
  be copied onto an imported issue's task after that, so one still to be copied
  there is `:failed` then, and none can be tried again. A signed-off rewrite's
  files are held by Stride itself and stay `:waiting`.

  Names are untrusted Jira text, for the page to render escaped.
  """

  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Report.Classify
  alias Kanban.Imports.Report.FileSources
  alias Kanban.Imports.Report.Sources
  alias Kanban.Imports.Rewrite.Split
  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.TaskLink.Display

  @outcomes [
    :copied,
    :linked,
    :failed,
    :waiting,
    :in_rewrite,
    :board_deleted,
    :not_imported,
    :restricted
  ]

  @failed "failed"

  @typedoc "Where a staged file ended up."
  @type outcome ::
          :copied
          | :linked
          | :failed
          | :waiting
          | :in_rewrite
          | :board_deleted
          | :not_imported
          | :restricted

  @typedoc """
  A file that is not in Stride: its issue's key, its name, why, its page in
  Jira when there is one, and whether **Retry failed files** would try it
  again. `reason` is a code of
  `t:Kanban.Imports.Rewrite.SourceFiles.reason/0` as text, or `"not_used"`.
  """
  @type entry :: %{
          id: String.t(),
          key: String.t(),
          filename: String.t() | nil,
          reason: String.t(),
          url: String.t() | nil,
          retry?: boolean()
        }

  @typedoc """
  Any file with its outcome, as `all/3` gives it: the entry of a file not in
  Stride, with no reason for one that is. A restricted file has nothing but its
  issue's key.
  """
  @type file ::
          {outcome(),
           %{
             id: String.t() | nil,
             key: String.t(),
             filename: String.t() | nil,
             reason: String.t() | nil,
             url: String.t() | nil,
             retry?: boolean()
           }}

  @type t :: %{
          total: non_neg_integer(),
          counts: %{outcome() => non_neg_integer()},
          linked: [entry()],
          failed: [entry()],
          retryable: non_neg_integer()
        }

  @doc "Every outcome of a file, in the order the report shows them."
  @spec outcomes() :: [outcome()]
  def outcomes, do: @outcomes

  @doc """
  Every file of `run` with its outcome, from the `sources` and `issues` the
  rest of the report is built from. Reads the run's rows; writes nothing.
  """
  @spec all(Run.t(), Sources.t(), [Classify.issue()]) :: [file()]
  def all(%Run{} = run, sources, issues) do
    run |> FileSources.load(sources) |> classify(sources, issues)
  end

  @doc "The files part of the report, from every file of the run (`all/3`)."
  @spec summarize([file()]) :: t()
  def summarize(files) when is_list(files) do
    failed = entries(files, :failed)

    %{
      total: length(files),
      counts: counts(files),
      linked: entries(files, :linked),
      failed: failed,
      retryable: Enum.count(failed, & &1.retry?)
    }
  end

  defp counts(files) do
    found = Enum.frequencies_by(files, fn {outcome, _entry} -> outcome end)
    Map.new(@outcomes, &{&1, Map.get(found, &1, 0)})
  end

  defp entries(files, outcome),
    do: files |> Enum.filter(&match?({^outcome, _entry}, &1)) |> sort() |> Enum.map(&elem(&1, 1))

  @doc "`files` ordered by their issue's key, then by their Jira id."
  @spec sort([file()]) :: [file()]
  def sort(files),
    do: Enum.sort_by(files, fn {_outcome, file} -> {Split.key_order(file.key), file.id} end)

  defp classify(files, sources, issues) do
    issues = Map.new(issues, &{&1.key, &1})
    Enum.flat_map(files.items, &item_files(&1, Map.get(issues, &1.external_key), files, sources))
  end

  defp item_files(item, issue, files, sources) do
    {restricted, visible} = Enum.split_with(item.attachments, &(&1[:restricted?] == true))
    link = Map.get(files.links, item.external_id)

    Enum.map(restricted, fn _file -> {:restricted, unnamed(item.external_key)} end) ++
      for fate <- visible_files(visible, link, issue, files, sources),
          do: with_entry(fate, item.external_key, files.staged?)
  end

  defp unnamed(key),
    do: %{id: nil, key: key, filename: nil, reason: nil, url: nil, retry?: false}

  defp visible_files(visible, nil, issue, files, sources),
    do: unwritten(visible, issue, files, sources)

  defp visible_files(visible, link, _issue, files, _sources),
    do: Enum.map(visible, &imported(&1, link, files))

  # -- on a task of the run -------------------------------------------------------

  defp imported(file, %TaskLink{task_id: task_id} = link, files) do
    listed = link |> NotCopied.list() |> Enum.find(&(&1.id == file.external_id))

    cond do
      MapSet.member?(files.copied, {task_id, file.external_id}) -> {:copied, file, link}
      listed -> {listed_fate(listed, task_id, files.staged?), file, link}
      task_id -> {if(files.staged?, do: :waiting, else: @failed), file, link}
      true -> {:not_imported, file, link}
    end
  end

  defp listed_fate(%{retry?: true}, task_id, true) when is_integer(task_id), do: :waiting
  defp listed_fate(%{reason: reason}, _task_id, _staged?), do: reason

  # -- on an issue with no task of its own ------------------------------------------

  defp unwritten(visible, issue, files, sources) do
    link = %TaskLink{source_site: files.site}

    for {outcome, file} <- fates(visible, issue, files, sources), do: {outcome, file, link}
  end

  defp fates(visible, nil, _files, _sources), do: all(visible, :not_imported)
  defp fates(visible, %{outcome: :writing}, _files, _sources), do: all(visible, :waiting)

  defp fates(visible, issue, files, sources) do
    rewrite = Map.get(sources.rewrites, issue.group)

    case rewrite && files.rewrites[rewrite.id] do
      nil -> all(visible, before_bundle(issue))
      bundle -> visible |> bundled(issue.key, rewrite.status, bundle) |> on_task(issue, sources)
    end
  end

  # A signed-off rewrite wrote no task from this issue, or none is left.
  defp on_task(fates, %{key: key, outcome: outcome, group: group}, sources) do
    if sources.rewrites[group].status == :signed_off and
         not MapSet.member?(sources.live_source_keys, key),
       do: for({fate, file} <- fates, do: {off_task(fate, outcome), file}),
       else: fates
  end

  defp off_task(:waiting, _outcome), do: :waiting
  # Another issue's task uses it.
  defp off_task(:copied, :dropped), do: :copied
  defp off_task(_fate, _outcome), do: :not_imported

  defp all(visible, outcome), do: Enum.map(visible, &{outcome, &1})

  defp before_bundle(%{outcome: :awaiting_review}), do: :in_rewrite
  defp before_bundle(%{outcome: :board_deleted}), do: :board_deleted
  defp before_bundle(_issue), do: :not_imported

  # The held ids are used up in order; an issue the bundle left out has none.
  defp bundled(visible, key, status, bundle) do
    {fates, _left} =
      Enum.map_reduce(visible, Map.get(bundle.held, key, []), fn file, held ->
        case {Map.get(bundle.refused, FileSources.refused_key(key, file)), held} do
          {nil, []} -> {{:not_imported, file}, []}
          {nil, [id | rest]} -> {{held_fate(id, status, bundle), file}, rest}
          {reason, held} -> {{reason, file}, held}
        end
      end)

    fates
  end

  defp held_fate(id, :signed_off, bundle) do
    cond do
      MapSet.member?(bundle.waiting, id) -> :waiting
      MapSet.member?(bundle.used, id) -> :copied
      true -> "not_used"
    end
  end

  defp held_fate(_id, _open, _bundle), do: :in_rewrite

  # -- the entries ----------------------------------------------------------------

  # A reason is text; every other outcome is one of @outcomes.
  defp with_entry({reason, file, link}, key, staged?) when is_binary(reason) do
    outcome = if reason == @failed, do: :failed, else: :linked
    retry? = outcome == :failed and is_integer(link.task_id) and staged?

    {outcome, entry(file, link, key, reason, retry?)}
  end

  defp with_entry({outcome, file, link}, key, _staged?),
    do: {outcome, entry(file, link, key, nil, false)}

  defp entry(file, link, key, reason, retry?) do
    %{
      id: file.external_id,
      key: key,
      filename: file[:filename],
      reason: reason,
      url: Display.file_url(link, file.external_id),
      retry?: retry?
    }
  end
end
