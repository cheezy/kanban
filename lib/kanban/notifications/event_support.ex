defmodule Kanban.Notifications.EventSupport do
  @moduledoc """
  What `Kanban.Notifications.Events` and
  `Kanban.Notifications.FollowEvents` share: the attributes of a task-bound
  notification, its recipients and dedupe timestamps, and `safely/3`, which
  keeps an event from failing the write that triggered it.
  """

  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task

  require Logger

  @title_max 255

  @doc "The recipients for a list of user ids, without nils or repeats."
  def id_recipients(ids) do
    ids
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.map(&%{id: &1})
  end

  @doc "The app path of a task's page."
  def task_path(board_id, task), do: "/boards/#{board_id}/tasks/#{task.id}/edit"

  @doc "The `notify/3` attributes every task-bound event shares."
  def attrs(task, board_id, url_path, dedupe_key) do
    %{
      title: title(task),
      url_path: url_path,
      board_id: board_id,
      task_id: task.id,
      dedupe_key: dedupe_key
    }
  end

  @doc "A task's identifier and title, the only task text a title carries."
  def title(task) do
    [task.identifier, task.title]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(": ")
    |> clip_title()
  end

  @doc "A title cut to the length a notification holds."
  def clip_title(text), do: String.slice(text, 0, @title_max)

  @doc "The id of the board a task's column is on."
  # Read the board from the database: a :column preloaded before a move in
  # the same update would be stale.
  def board_id_for(%Task{column_id: column_id}) do
    Column
    |> where([c], c.id == ^column_id)
    |> select([c], c.board_id)
    |> Repo.one!()
  end

  @doc "A timestamp in whole seconds, for a dedupe key."
  def unix(%DateTime{} = datetime), do: DateTime.to_unix(datetime)

  def unix(%NaiveDateTime{} = datetime) do
    datetime
    |> DateTime.from_naive!("Etc/UTC")
    |> DateTime.to_unix()
  end

  @doc "A timestamp in microseconds, for a dedupe key."
  # Microseconds, so two revoking re-saves of the same access level (stamped
  # with the time of the revocation) never share a key.
  def unix_us(%DateTime{} = datetime), do: DateTime.to_unix(datetime, :microsecond)

  def unix_us(%NaiveDateTime{} = datetime) do
    datetime
    |> DateTime.from_naive!("Etc/UTC")
    |> DateTime.to_unix(:microsecond)
  end

  @doc "Runs an event, logging instead of raising or returning its failure."
  def safely(event, subject, fun) do
    case fun.() do
      {:error, reason} -> log_failure(event, subject_label(subject), describe(reason))
      _ok -> :ok
    end
  rescue
    exception -> log_failure(event, subject_label(subject), inspect(exception.__struct__))
  catch
    # An exit (a dead or timed-out process) or a throw. Its value can carry
    # query text, so only the kind is logged.
    kind, _value -> log_failure(event, subject_label(subject), "#{kind}")
  end

  defp subject_label(%Board{id: id}), do: "board #{id}"
  defp subject_label(%DeliveryTarget{id: id}), do: "target #{id}"
  defp subject_label(%Program{id: id}), do: "program #{id}"
  defp subject_label(%Task{id: id}), do: "task #{id}"

  defp describe(%Ecto.Changeset{errors: errors}) do
    errors
    |> Keyword.keys()
    |> inspect()
  end

  defp describe(reason), do: inspect(reason)

  # Ids and an error kind only — never titles or exception messages, which
  # can carry task or board text.
  defp log_failure(event, subject, reason) do
    Logger.warning("notification #{event} not emitted for #{subject}: #{reason}")
    :ok
  end
end
