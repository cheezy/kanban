defmodule KanbanWeb.ArchiveLive.Reload do
  @moduledoc """
  When the Archive view (`KanbanWeb.ArchiveLive.Index`) reloads its rows after
  a task broadcast on its board.

  Agents claim, move and complete board tasks all day, and the board topic
  carries every one of those changes. Reloading the archive on each of them
  made an open archive tab repeat its whole load over and over (D486), so:

    * `relevant?/2` reloads only for a task that is archived, or one the page
      already shows — a listed row that was unarchived or deleted, or the goal
      or duplicate a listed row names. `relevant?/3` drops a deleted task the
      page does not list.
    * `plan/1` coalesces a burst of relevant changes into one reload, sent to the
      calling process as `:reload_archive` after `:archive_reload_debounce_ms` (500 ms by default).
      A delay of 0, as in tests, reloads at once.

  The reload itself, and every board and permission check, stays in the
  LiveView.
  """

  @default_debounce_ms 500

  @doc """
  True when a broadcast task can change what the archive shows.

  ## Examples

      iex> relevant?([], %{id: 1, archived_at: ~U[2026-01-01 00:00:00Z]})
      true

      iex> relevant?([%{id: 2, parent_id: 1, duplicate_of_id: nil}], %{id: 1, archived_at: nil})
      true

      iex> relevant?([%{id: 2, parent_id: nil, duplicate_of_id: nil}], %{id: 1, archived_at: nil})
      false

  """
  @spec relevant?([map()], term()) :: boolean()
  def relevant?(_rows, %{archived_at: %DateTime{}}), do: true

  def relevant?(rows, task), do: listed?(rows, task)

  @doc """
  Like `relevant?/2`, for a broadcast event. A deleted task matters only when
  the page lists it or names it, so the view that deleted a row — and has
  already reloaded — does not reload again.

  ## Examples

      iex> relevant?([], %{id: 1, archived_at: ~U[2026-01-01 00:00:00Z]}, :task_deleted)
      false

      iex> relevant?([%{id: 1, parent_id: nil, duplicate_of_id: nil}], %{id: 1, archived_at: ~U[2026-01-01 00:00:00Z]}, :task_deleted)
      true

      iex> relevant?([], %{id: 1, archived_at: ~U[2026-01-01 00:00:00Z]}, :task_updated)
      true

  """
  @spec relevant?([map()], term(), atom()) :: boolean()
  def relevant?(rows, task, :task_deleted), do: listed?(rows, task)
  def relevant?(rows, task, _event), do: relevant?(rows, task)

  defp listed?(rows, %{id: id}) when not is_nil(id) do
    Enum.any?(rows, &(&1.id == id or &1.parent_id == id or &1.duplicate_of_id == id))
  end

  defp listed?(_rows, _task), do: false

  @doc """
  What to do with a relevant change, given the pending reload timer (or nil):

    * `:pending` — a reload is already scheduled and will pick the change up
    * `:now` — reload now (the debounce is 0)
    * `{:later, timer}` — a reload was scheduled; keep the timer until
      `:reload_archive` arrives
  """
  @spec plan(reference() | nil) :: :pending | :now | {:later, reference()}
  def plan(timer) when is_reference(timer), do: :pending

  def plan(nil) do
    case debounce_ms() do
      0 -> :now
      ms -> {:later, Process.send_after(self(), :reload_archive, ms)}
    end
  end

  @doc "The debounce in milliseconds, from `:archive_reload_debounce_ms`."
  @spec debounce_ms() :: non_neg_integer()
  def debounce_ms,
    do: Application.get_env(:kanban, :archive_reload_debounce_ms, @default_debounce_ms)
end
