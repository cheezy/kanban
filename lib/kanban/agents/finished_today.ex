defmodule Kanban.Agents.FinishedToday do
  @moduledoc """
  The wall's Finished today list: one row for each task the Completed count of its
  second card counts, newest first.

  Pure: `rows/1` turns the tasks of `Kanban.Agents.Metrics.completed_today/3`, the
  one rule for what was completed today, into rows. It leaves no task out, so the
  list is always as long as the count: an archived task is in both.

  ## What a row says

    * **Who completed it**: the agent recorded on the completion, a subagent under
      its parent (`Kanban.Agents.Rollup`), or the person recorded there. A card a
      person moves to Done by hand records nobody, so both are nil.
    * **How long it took**: from the claim to the completion, by the task's own
      times and never by the minutes an agent reports. For a reviewed task the
      completion is the approval, so the wait for the review is part of it. It is nil
      without a claim time, or when the claim is not before the completion.
    * **How it ended**: approved, with no review needed, or still waiting for a
      review. It is nil when the last review asked for changes or rejected the work,
      as none of the three is true then.
  """

  alias Kanban.Agents.Claims
  alias Kanban.Agents.Rollup

  @limit 10

  @type ending :: :approved | :no_review | :waiting

  @typedoc "One row. `person` is the owner map of the person who completed the task."
  @type row :: %{
          id: integer(),
          identifier: String.t(),
          title: String.t(),
          agent: {name :: String.t(), owner_key :: String.t()} | nil,
          person: map() | nil,
          duration_ms: pos_integer() | nil,
          ending: ending() | nil
        }

  @doc "How many rows show until the viewer asks for the rest."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc """
  The rows of `tasks`, each with a `completed_at`, newest first and the higher id
  first at equal times.
  """
  @spec rows([map()]) :: [row()]
  def rows(tasks) do
    tasks
    |> Enum.sort_by(&{DateTime.to_unix(&1.completed_at, :microsecond), &1.id}, :desc)
    |> Enum.map(&row/1)
  end

  defp row(task) do
    agent = agent(Claims.completer(task))

    %{
      id: task.id,
      identifier: task.identifier,
      title: task.title,
      agent: agent,
      person: if(is_nil(agent), do: task.completed_by),
      duration_ms: duration_ms(task),
      ending: ending(task)
    }
  end

  defp agent(nil), do: nil
  defp agent(identity), do: Rollup.rolled_identity(identity)

  defp duration_ms(%{claimed_at: nil}), do: nil

  defp duration_ms(%{claimed_at: claimed_at, completed_at: completed_at}) do
    case DateTime.diff(completed_at, claimed_at, :millisecond) do
      ms when ms > 0 -> ms
      _not_after -> nil
    end
  end

  defp ending(%{review_status: :approved}), do: :approved
  defp ending(%{needs_review: false}), do: :no_review
  defp ending(%{review_status: status}) when status in [nil, :pending], do: :waiting
  defp ending(_sent_back), do: nil
end
