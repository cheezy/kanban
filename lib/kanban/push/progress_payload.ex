defmodule Kanban.Push.ProgressPayload do
  @moduledoc """
  What one message about a followed goal's progress carries, before a platform
  adapter turns it into a Live Activity update for an iPhone or an FCM data
  message for an Android device
  (docs/plans/NATIVE-MOBILE-APPS-1.1-PLAN.md §2.2).

  It holds the goal's id and identifier, its counts
  (`t:Kanban.Tasks.GoalCounts.counts/0`), whether it is finished, the time the
  counts were read and, only where the recipient's Organization allows titles,
  the goal's title. The message passes through Apple and Google, so it never
  carries a task's title, a note or anything else.

  Build it right before it is sent, with `Kanban.Organizations.hide_titles?/1`
  read then: a title is dropped or kept here, so a payload kept for later would
  ignore a setting that changed meanwhile. The title and the identifier are made
  safe and capped as every push's are (`Kanban.Push.PayloadBuilder`), so the
  encoded message stays under the 4 KB both services accept.

  Inspecting a payload shows only the goal's id and the event.
  """

  alias Kanban.Push.PayloadBuilder
  alias Kanban.Tasks.GoalCounts

  # The longest a follow lasts (Kanban.Push.GoalProgress): a message that could
  # not be delivered by then tells nobody anything.
  @ttl_seconds 12 * 60 * 60

  # Apple keeps an ended Live Activity on the lock screen for at most four hours.
  @dismiss_after_hours 4

  @derive {Inspect, only: [:goal_id, :event]}
  @enforce_keys [
    :event,
    :goal_id,
    :identifier,
    :total,
    :completed,
    :doing,
    :review,
    :blocked,
    :finished,
    :at
  ]
  defstruct @enforce_keys ++ [:title, :dismiss_at]

  @type event :: :update | :end

  @type t :: %__MODULE__{
          event: event(),
          goal_id: integer(),
          identifier: String.t(),
          title: String.t() | nil,
          total: non_neg_integer(),
          completed: non_neg_integer(),
          doing: non_neg_integer(),
          review: non_neg_integer(),
          blocked: non_neg_integer(),
          finished: boolean(),
          at: DateTime.t(),
          dismiss_at: DateTime.t() | nil
        }

  @typedoc "The goal: a `Kanban.Tasks.Task`, or a map with these keys of one."
  @type goal :: %{
          required(:id) => integer(),
          required(:identifier) => String.t() | nil,
          required(:title) => String.t() | nil,
          required(:status) => atom(),
          optional(atom()) => term()
        }

  @doc """
  The payload that shows `goal` with `counts`.

  Options:

    * `:hide_titles` (required) - whether the recipient's Organization hides
      titles. Leaving it out raises, so a title is never sent by mistake.
    * `:at` - when the counts were read; now unless it is given.
  """
  @spec update(goal(), GoalCounts.counts(), keyword()) :: t()
  def update(goal, counts, opts), do: build(:update, goal, counts, opts)

  @doc """
  The last payload of a follow, with the goal's final `counts`.

  Takes the options of `update/3`, and `:dismiss_at`, when the iPhone removes
  the ended Live Activity from the lock screen: four hours after `:at` unless it
  is given, the longest Apple allows. A time that has passed removes it at once.
  """
  @spec finish(goal(), GoalCounts.counts(), keyword()) :: t()
  def finish(goal, counts, opts) do
    payload = build(:end, goal, counts, opts)

    %{payload | dismiss_at: opts[:dismiss_at] || default_dismissal(payload.at)}
  end

  @doc """
  The collapse id, one for each goal, so a newer message about it replaces an
  older one.
  """
  @spec collapse_id(t()) :: String.t()
  def collapse_id(%__MODULE__{goal_id: goal_id}), do: "goal_progress:#{goal_id}"

  @doc "How many seconds after `:at` the message is no longer worth delivering."
  @spec ttl_seconds() :: pos_integer()
  def ttl_seconds, do: @ttl_seconds

  @doc """
  The goal's state as the apps read it, ready to encode: the Live Activity's
  `content-state`. `"at"` is a whole number of UNIX seconds, and `"title"` is
  left out when titles are hidden or the goal has none.
  """
  @spec state(t()) :: %{String.t() => String.t() | integer() | boolean()}
  def state(%__MODULE__{} = payload) do
    put_title(
      %{
        "goal_id" => payload.goal_id,
        "identifier" => payload.identifier,
        "total" => payload.total,
        "completed" => payload.completed,
        "doing" => payload.doing,
        "review" => payload.review,
        "blocked" => payload.blocked,
        "finished" => payload.finished,
        "at" => DateTime.to_unix(payload.at)
      },
      payload.title
    )
  end

  @doc """
  The data of the Android message: `state/1` with every value as a string, plus
  `"kind"`, `"event"` and `"collapse_id"`.
  """
  @spec string_data(t()) :: %{String.t() => String.t()}
  def string_data(%__MODULE__{} = payload) do
    payload
    |> state()
    |> Map.new(fn {key, value} -> {key, to_string(value)} end)
    |> Map.merge(%{
      "kind" => "goal_progress",
      "event" => Atom.to_string(payload.event),
      "collapse_id" => collapse_id(payload)
    })
  end

  defp build(event, goal, counts, opts) do
    %{total: total, completed: completed, doing: doing, review: review, blocked: blocked} = counts

    %__MODULE__{
      event: event,
      goal_id: goal.id,
      identifier: identifier(goal),
      title: title(goal, Keyword.fetch!(opts, :hide_titles)),
      total: total,
      completed: completed,
      doing: doing,
      review: review,
      blocked: blocked,
      finished: goal.status == :completed and total > 0,
      at: Keyword.get_lazy(opts, :at, &DateTime.utc_now/0)
    }
  end

  defp identifier(%{identifier: identifier, id: id}) when is_binary(identifier),
    do: PayloadBuilder.cut_identifier(identifier) || "##{id}"

  defp identifier(%{id: id}), do: "##{id}"

  # Only a literal false shows the title; anything but a boolean raises.
  defp title(_goal, true), do: nil

  defp title(%{title: title}, false) when is_binary(title),
    do: PayloadBuilder.cut_title(title)

  defp title(%{title: nil}, false), do: nil

  defp put_title(state, nil), do: state
  defp put_title(state, title), do: Map.put(state, "title", title)

  defp default_dismissal(at), do: DateTime.add(at, @dismiss_after_hours, :hour)
end
