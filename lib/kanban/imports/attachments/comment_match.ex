defmodule Kanban.Imports.Attachments.CommentMatch do
  @moduledoc """
  The task comment a copied Jira file belongs to
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 14.3).

  When an issue is fetched,
  `Kanban.Imports.Sources.JiraCloud.Normalize.Files` gives a file the Jira id
  of the comment whose media node names it by its `alt`, provided the name is
  unique on the issue and one visible comment alone shows it. When the board
  is written, the issue's import link keeps which task comment each Jira
  comment became (`Kanban.Imports.Writer.Links`). This joins the two.

  A file no comment shows, or whose comment was not written, was since
  deleted or is not on the link's task, belongs to the task: `nil`.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.Item
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo
  alias Kanban.Tasks.TaskComment

  @doc "The id of the comment on the task of `link` that shows `file`, or nil."
  @spec comment_id(TaskLink.t(), Item.attachment()) :: integer() | nil
  def comment_id(%TaskLink{task_id: task_id, snapshot: %{"comments" => %{} = comments}}, %{
        comment_external_id: external_id
      })
      when is_integer(task_id) and is_binary(external_id) do
    case comments do
      %{^external_id => id} when is_integer(id) -> on_task(id, task_id)
      _not_written -> nil
    end
  end

  def comment_id(%TaskLink{}, _file), do: nil

  defp on_task(id, task_id) do
    from(c in TaskComment, where: c.id == ^id and c.task_id == ^task_id, select: c.id)
    |> Repo.one()
  end
end
