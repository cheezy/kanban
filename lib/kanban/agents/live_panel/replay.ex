defmodule Kanban.Agents.LivePanel.Replay do
  @moduledoc """
  One past claim of a task as a card, for the read-only replay page:
  `Kanban.Agents.LivePanel.replay/4`, which describes what it shows and to whom.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.Agents
  alias Kanban.Agents.Claims
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LivePanel.Cards
  alias Kanban.Agents.Queries
  alias Kanban.Agents.Rollup
  alias Kanban.Agents.Roster
  alias Kanban.Tasks.AgentName
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Timezone

  @default_timezone "Etc/UTC"

  @doc "See `Kanban.Agents.LivePanel.replay/4`."
  @spec replay(Scope.t() | nil, LivePanel.identity(), integer() | String.t(), keyword()) ::
          {:ok, Cards.card()} | :not_found
  def replay(%Scope{user: %User{}} = scope, {_name, _owner_key} = identity, task_id, opts) do
    with {:ok, id} <- LivePanel.parse_task_id(task_id),
         %{} = task <- Queries.fetch_task(scope, id) do
      replay_task(scope, identity, task, Keyword.get(opts, :timezone, @default_timezone))
    else
      _missing -> :not_found
    end
  end

  def replay(_scope, _identity, _task_id, _opts), do: :not_found

  defp replay_task(scope, identity, %{id: id} = task, timezone) do
    events = AgentActivity.list_for_tasks(scope, [id])

    with {:ok, entry} <- past_claim(task, identity, Map.get(events, id, [])),
         reads = Cards.read(scope, [task], Timezone.local_now(timezone)),
         [card] <- Cards.build_all([entry], events, reads) do
      {:ok, card}
    else
      _not_found -> :not_found
    end
  end

  # The agent's last claim of the task, with the name it worked under.
  defp past_claim(task, identity, events) do
    claims = claim_times(task)

    with {:ok, start, actor} <- find_claim(task, identity, events, claims) do
      ended =
        not holds?(task, identity) or start != List.last(claims) or released?(task, start)

      {:ok, %{task: task, window: {start, next_claim(claims, start)}, ended: ended, actor: actor}}
    end
  end

  # A released claim stays over when its creator holds the task again unclaimed.
  defp released?(task, start), do: start != nil and is_nil(task.claimed_at)

  # Whether the agent holds the task now, by the rule the cards of
  # `LivePanel.build/3` follow.
  defp holds?(task, identity),
    do: [task] |> Roster.held_tasks(identity) |> Claims.held_refs(nil, nil) != []

  # A claim made before claims were recorded has only the task's own time.
  defp claim_times(task) do
    case TaskClaim.claim_times(task.id) do
      [] -> List.wrap(task.claimed_at)
      times -> times
    end
  end

  defp find_claim(task, identity, events, claims) do
    cond do
      actor = own_name(Claims.recorded_claimer(task), identity) ->
        {:ok, List.last(claims), actor}

      actor = own_name(Claims.completer(task), identity) ->
        {:ok, completed_claim(claims, task), actor}

      event = last_own_event(events, identity) ->
        {:ok, claim_at(claims, event.occurred_at), event.agent_name}

      true ->
        :not_found
    end
  end

  # The name an actor worked under when its work counts under `identity`.
  defp own_name({name, _owner_key} = actor, identity),
    do: if(Rollup.rolled_identity(actor) == identity, do: name)

  defp own_name(nil, _identity), do: nil

  defp last_own_event(events, identity) do
    events
    |> Enum.filter(&(&1 |> event_actor() |> Rollup.rolled_identity() == identity))
    |> List.last()
  end

  # Completion times are stored to the second, so a claim in the same second
  # counts as made before it.
  defp completed_claim(claims, task) do
    case task.review_requested_at || task.completed_at do
      nil -> List.last(claims)
      at -> claim_at(claims, DateTime.add(at, 999_999, :microsecond))
    end
  end

  defp claim_at(claims, at),
    do: claims |> Enum.reject(&DateTime.after?(&1, at)) |> List.last()

  defp next_claim(claims, nil), do: List.first(claims)
  defp next_claim(claims, start), do: Enum.find(claims, &DateTime.after?(&1, start))

  # The name as the roster shows it, since an event keeps what the agent sent.
  defp event_actor(%ActivityEvent{agent_name: name, owner_id: owner_id}) do
    owner = owner_id && %{id: owner_id}
    {AgentName.sanitize(name), Agents.owner_key_for_owner(owner)}
  end
end
