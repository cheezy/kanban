defmodule Kanban.Imports.Undo.Changes do
  @moduledoc """
  What **Undo import** would delete, and what has changed in Stride on it
  since the import (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 13.7).
  Read-only: `Kanban.Imports.Undo` shows it in the confirmation and reads it
  again under the run's lock before it deletes anything.

  The boards are the run's `import_run_boards` rows that were written, in
  the run's workspace, in name order. Every task on them counts, archived
  ones too, since they go with the board.

  A change is counted by kind, never listed by name:

    * `tasks_added`: tasks not written by the import or a sign-off (every
      task those write has `created_via: :import`);
    * `tasks_edited`: imported or signed-off tasks saved after they were
      written: an imported task's `updated_at` is its import link's time, a
      signed-off task's is its `inserted_at`. A split epic's goal re-placed
      by a sign-off counts as edited, which only asks for the typed name
      where it was not strictly needed;
    * `tasks_moved_away`: tasks the import or a sign-off wrote that are now on
      a board the run did not create. They are not deleted: they stay there,
      with their files;
    * `comments`: comments with an author. The import writes comments with
      no author (`Kanban.Imports.Writer.Comments`);
    * `files`: task files uploaded in Stride. A file copied from Jira onto an
      imported task has an import attachment link, so it is not counted. One
      copied at sign-off has none, but carries its Jira upload time, which is
      before its task was written, so a file older than its task is not
      counted either. One whose Jira time is later than that counts, which
      only asks for the typed name where it was not strictly needed;
    * `agent_completions`: tasks an agent completed;
    * `api_tokens` and `webhook_endpoints`: those of the boards;
    * `members`: board members other than the owner and the assignees of
      imported or signed-off tasks. The import adds the assignees of the
      issues it imports directly. A signed-off task is written unassigned, so
      somebody in Stride gave it to its assignee, and that already counts as
      an edit of the task.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Webhooks.Endpoint

  @kinds [
    :tasks_added,
    :tasks_edited,
    :tasks_moved_away,
    :comments,
    :files,
    :agent_completions,
    :api_tokens,
    :webhook_endpoints,
    :members
  ]

  @typedoc "A board the run created, with how many tasks are on it."
  @type board :: %{id: integer(), name: String.t(), task_count: non_neg_integer()}

  @typedoc "How many of each kind of change were made in Stride since the import."
  @type counts :: %{
          tasks_added: non_neg_integer(),
          tasks_edited: non_neg_integer(),
          tasks_moved_away: non_neg_integer(),
          comments: non_neg_integer(),
          files: non_neg_integer(),
          agent_completions: non_neg_integer(),
          api_tokens: non_neg_integer(),
          webhook_endpoints: non_neg_integer(),
          members: non_neg_integer()
        }

  @doc "The kinds of change, in the order the confirmation lists them."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc """
  The boards `run` created, in its workspace, by name then id, each with
  its task count.
  """
  @spec boards(Run.t()) :: [board()]
  def boards(%Run{id: run_id, workspace_id: workspace_id}) do
    boards =
      from(rb in RunBoard,
        join: b in Board,
        on: b.id == rb.board_id,
        where: rb.run_id == ^run_id and rb.status == :written and b.workspace_id == ^workspace_id,
        order_by: [asc: b.name, asc: b.id],
        select: %{id: b.id, name: b.name}
      )
      |> Repo.all()

    counts = task_counts(Enum.map(boards, & &1.id))
    Enum.map(boards, &Map.put(&1, :task_count, Map.get(counts, &1.id, 0)))
  end

  @doc """
  What has changed in Stride on `board_ids`, the boards of `run`, since they
  were written.
  """
  @spec counts(Run.t(), [integer()]) :: counts()
  def counts(%Run{}, []), do: Map.new(@kinds, &{&1, 0})

  def counts(%Run{} = run, board_ids) when is_list(board_ids) do
    tasks = board_tasks(board_ids)

    %{
      tasks_added:
        count(from(t in tasks, where: is_nil(t.created_via) or t.created_via != :import)),
      tasks_edited: tasks_edited(tasks),
      tasks_moved_away: tasks_moved_away(run, board_ids),
      comments: comments(tasks),
      files: files(tasks),
      agent_completions: count(from(t in tasks, where: not is_nil(t.completed_by_agent))),
      api_tokens: count(from(k in ApiToken, where: k.board_id in ^board_ids)),
      webhook_endpoints: count(from(e in Endpoint, where: e.board_id in ^board_ids)),
      members: members(board_ids)
    }
  end

  defp members(board_ids) do
    imported =
      from(t in Task,
        join: c in Column,
        on: c.id == t.column_id,
        where: c.board_id == parent_as(:member).board_id,
        where: t.assigned_to_id == parent_as(:member).user_id and t.created_via == :import
      )

    from(u in BoardUser,
      as: :member,
      where: u.board_id in ^board_ids and u.access != :owner and not exists(imported)
    )
    |> count()
  end

  @doc "Whether any change was made in Stride."
  @spec any?(counts()) :: boolean()
  def any?(counts) when is_map(counts), do: Enum.any?(@kinds, &(Map.get(counts, &1, 0) > 0))

  defp task_counts([]), do: %{}

  defp task_counts(board_ids) do
    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id in ^board_ids,
      group_by: c.board_id,
      select: {c.board_id, count(t.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp board_tasks(board_ids) do
    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: c.board_id in ^board_ids
    )
  end

  defp tasks_edited(tasks) do
    from(t in tasks,
      left_join: l in TaskLink,
      on: l.task_id == t.id,
      where: t.created_via == :import,
      where: t.updated_at > coalesce(l.inserted_at, t.inserted_at)
    )
    |> count()
  end

  # A goal a sign-off wrote is named by its rewrite alone.
  defp tasks_moved_away(%Run{id: run_id}, board_ids) do
    goals = from(r in Rewrite, where: r.run_id == ^run_id, select: r.goal_id)

    signed_off =
      from(s in SourceLink,
        join: r in assoc(s, :rewrite),
        where: r.run_id == ^run_id,
        select: s.task_id
      )

    written =
      from(l in TaskLink,
        where: l.run_id == ^run_id,
        select: l.task_id,
        union_all: ^signed_off,
        union_all: ^goals
      )

    from(t in Task,
      join: c in Column,
      on: c.id == t.column_id,
      where: t.id in subquery(written) and c.board_id not in ^board_ids
    )
    |> count()
  end

  defp files(tasks) do
    from(t in tasks,
      join: a in TaskAttachment,
      on: a.task_id == t.id,
      left_join: l in AttachmentLink,
      on: l.task_attachment_id == a.id,
      where: is_nil(l.id) and a.inserted_at >= t.inserted_at
    )
    |> count()
  end

  defp comments(tasks) do
    from(m in TaskComment,
      where: m.task_id in subquery(task_ids(tasks)),
      where: not is_nil(m.author_user_id) or not is_nil(m.author_agent_name)
    )
    |> count()
  end

  defp task_ids(tasks), do: from(t in tasks, select: t.id)

  defp count(query), do: Repo.aggregate(query, :count)
end
