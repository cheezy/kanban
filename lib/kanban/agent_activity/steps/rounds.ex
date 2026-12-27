defmodule Kanban.AgentActivity.Steps.Rounds do
  @moduledoc """
  Pure: splits one claim's events into the latest round of work and the rounds
  before it.

  A task sent back from Review to Doing keeps its claim, so one claim can hold
  several rounds. The latest one starts at the task's `returned_to_doing_at`,
  whether a review or a move on the board sent the task back. The task keeps only
  its last return, so the rounds before it are told apart by their submissions:
  work reported after a submission is the next round's.

  Rules:

    * A return from before the claim is an earlier claim's, and starts no round.
    * An event belongs to the round its `occurred_at` is in, whenever it arrives.
      One that names no time of its own has the time it was received.
    * The two times are compared at the event's own precision. A client may send
      whole seconds or milliseconds, and an event of the second the task came back
      in then belongs to the new round rather than being lost to the old one.
    * `before_review`, `review_gate` and `after_review` follow a submission. Until
      the new round has one, such an event is about the submission that was sent
      back: a task can come back while its `before_review` still runs. The new
      round's submission is its first `complete`, or its first `before_review`
      after other work.
  """

  alias Kanban.AgentActivity.ActivityEvent

  @submission_steps ~w(complete before_review)
  @review_steps ~w(review_gate after_review)
  @after_submission ["before_review" | @review_steps]
  @epoch ~U[1970-01-01 00:00:00.000000Z]

  @doc """
  The events of the claim that started at `claimed_at`, as `{earlier, latest}`:
  the events of each earlier round, oldest first, and those of the latest. With no
  `returned_at` in the claim, all of them are the latest round's.
  """
  @spec split([map()], DateTime.t(), DateTime.t() | nil) :: {[[map()]], [map()]}
  def split(events, %DateTime{} = claimed_at, returned_at) do
    events = Enum.filter(events, &in_claim?(&1, claimed_at))

    if returned_at != nil and DateTime.after?(returned_at, claimed_at),
      do: split_at_return(events, returned_at),
      else: {[], events}
  end

  @doc """
  The events of `events` in the round that `event`, which is not one of them, is
  in; `[]` when `event` is from before the claim. A `claimed_at` of nil is a
  claim nobody recorded, which every event is in.
  """
  @spec beside([map()], map(), DateTime.t() | nil, DateTime.t() | nil) :: [map()]
  def beside(events, event, claimed_at, returned_at) do
    {earlier, latest} = split([event | events], claimed_at || @epoch, returned_at)

    [latest | earlier]
    |> Enum.find([], &(event in &1))
    |> List.delete(event)
  end

  # Whether `at` is in a round before the one that started at `returned_at`.
  defp earlier?(at, returned_at), do: DateTime.before?(at, truncate_as(returned_at, at))

  defp in_claim?(event, claimed_at) do
    case Map.get(event, :occurred_at) do
      %DateTime{} = at -> not DateTime.before?(at, claimed_at)
      _other -> false
    end
  end

  defp split_at_return(events, returned_at) do
    {earlier, latest} = Enum.split_with(events, &earlier?(&1.occurred_at, returned_at))
    {last_submission, latest} = latest |> in_order() |> hand_back()
    {by_submission(earlier ++ last_submission), latest}
  end

  # The events after the return that are still about the submission before it, and
  # the new round's own.
  defp hand_back(latest) do
    {leading, latest} = Enum.split_while(latest, &after_submission?/1)
    {work, submitted} = Enum.split_while(latest, &(not submission?(&1)))
    {last_review, work} = Enum.split_with(work, &after_submission?/1)

    {leading ++ last_review, work ++ submitted}
  end

  defp submission?(event), do: Map.get(event, :step) in @submission_steps

  defp after_submission?(event), do: Map.get(event, :step) in @after_submission

  defp in_order(events),
    do: Enum.sort_by(events, &{DateTime.to_unix(&1.occurred_at, :microsecond), step_index(&1)})

  defp by_submission(events) do
    events
    |> in_order()
    |> Enum.chunk_while({[], false}, &add_to_round/2, &close_round/1)
  end

  # The round so far, newest event first, and whether it has been submitted.
  defp add_to_round(event, {round, submitted}) do
    submission = Map.get(event, :step) in (@submission_steps ++ @review_steps)

    if submitted and not submission,
      do: {:cont, Enum.reverse(round), {[event], false}},
      else: {:cont, {[event | round], submitted or submission}}
  end

  defp close_round({[], _submitted}), do: {:cont, []}
  defp close_round({round, _submitted}), do: {:cont, Enum.reverse(round), []}

  defp step_index(event),
    do: Enum.find_index(ActivityEvent.steps(), &(&1 == Map.get(event, :step)))

  defp truncate_as(time, %DateTime{microsecond: {0, _precision}}),
    do: DateTime.truncate(time, :second)

  defp truncate_as(time, %DateTime{microsecond: {us, _precision}}) when rem(us, 1000) == 0,
    do: DateTime.truncate(time, :millisecond)

  defp truncate_as(time, _at), do: time
end
