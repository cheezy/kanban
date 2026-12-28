defmodule KanbanWeb.API.Me.AgentRowText do
  @moduledoc """
  What an agent is doing, in front of its task's title, for the app versions that show
  nothing else of it (W3413): "Implementing · Add the member table".

  Those versions print `current_task` as "identifier · title" and use it for nothing
  else, so the title is the one place a state can reach them without a release.
  `Kanban.Devices.AppPolicy.agent_text?/1` says which versions they are; a newer one gets
  the plain title and shows the state from fields of its own.

  The task is the agent's first in Doing in the order of the wall on `/agents`
  (`Kanban.Agents.Wall`), and its state is the first of these that holds: the agent waits
  for its user, its latest hook failed, it is Silent, or the step it is in. "+2 more" at
  the end counts its other tasks in Doing. An agent none of whose tasks in Doing reports
  live keeps its `current_task` as it is.

  An agent with no task in Doing has a row of its own too (W3414), the first of these:

    * its task in Review that has waited longest, "Waiting for review" in front of the
      title, else one whose reviewer asked for changes, else one that waits for nothing,
      with its plain title. "+1 more" counts the others in the same state.
    * "Between tasks", with what its newest session runs
    * "Finished today", with how many, as its `today` counts them

  The last two have no task, so the phrase is in the place of the identifier: the app
  prints the two with " · " between them.

  Only the agent's owner can answer it, and the row names no owner. So a wait reads
  "Needs your permission" to the owner and "Needs permission", as on `/agents`, to others.

  The text holds the name of a step or a hook and the kind of a wait, never a failing
  command, a reason or what was asked, and no time, which would go stale on the phone.
  """

  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.Agents.Agent
  alias Kanban.Agents.Wall
  alias KanbanWeb.AgentStepChip
  alias KanbanWeb.SignalLight
  alias KanbanWeb.UserWaitLine

  @separator " · "

  # An agent writes its task's title. Its line breaks and other control characters become
  # a space, and the marks that turn the reading direction go, as they would turn what
  # follows the title too.
  @breaks ~r/[\p{Cc}\p{Zl}\p{Zp}]+/u
  @direction_marks ~r/[\x{202A}-\x{202E}\x{2066}-\x{2069}]/u

  @typedoc "Whom the text is for; the user is nil where nobody is signed in."
  @type reader :: %{locale: String.t(), user_id: pos_integer() | nil}

  @doc """
  The `current_task` of `agent` with its state in front of the title, in the reader's
  locale. The reader's `user_id` tells whether the agent is their own.
  """
  @spec current_task(Agent.t(), reader()) :: %{identifier: String.t(), title: String.t()} | nil
  def current_task(%Agent{current_task: nil} = agent, %{locale: locale}) do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      agent.current_tasks
      |> Enum.filter(&(&1.column == :review))
      |> Enum.group_by(&review_state/1)
      |> no_doing(agent)
    end)
  end

  def current_task(%Agent{} = agent, %{locale: locale, user_id: user_id}) do
    own? = agent.owner_key == to_string(user_id)

    doing =
      [agent] |> Wall.tiles() |> Enum.filter(&match?(%{kind: :task, column: :doing}, &1))

    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      if Enum.any?(doing, &state(&1, own?)), do: text(doing, own?), else: agent.current_task
    end)
  end

  defp text([first | others], own?), do: row(first, state(first, own?), others)

  defp row(task, state, others) do
    title =
      [state, one_line(task.title), more(length(others))]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(@separator)

    %{identifier: task.identifier, title: title}
  end

  # As `Kanban.Agents.Wall` has it, a task without `awaiting_review` waits. A hook that
  # failed does not change that, as the reviewer can still decide.
  defp review_state(task) do
    cond do
      Map.get(task, :awaiting_review, true) -> :waiting
      Map.get(task, :changes_requested, false) -> :changes_requested
      true -> :decided
    end
  end

  defp no_doing(%{waiting: tasks}, _agent), do: review_row(tasks, gettext("Waiting for review"))

  defp no_doing(%{changes_requested: tasks}, _agent),
    do: review_row(tasks, gettext("Changes requested"))

  defp no_doing(%{decided: tasks}, _agent), do: review_row(tasks, nil)

  defp no_doing(_no_review, %Agent{between_tasks: [session | _]}),
    do: %{identifier: gettext("Between tasks"), title: activity(session.activity)}

  defp no_doing(_no_review, %Agent{today: today}) when today > 0,
    do: %{identifier: gettext("Finished today"), title: Integer.to_string(today)}

  defp no_doing(_no_review, _agent), do: nil

  defp review_row(tasks, state) do
    [first | others] = Enum.sort_by(tasks, &{waiting_since(&1), &1.id})
    row(first, state, others)
  end

  # In seconds, as on the wall; nil sorts after every number.
  defp waiting_since(task) do
    case Map.get(task, :waiting_since) || task.claimed_at do
      %DateTime{} = at -> DateTime.to_unix(at)
      nil -> nil
    end
  end

  # An activity is the name of a hook, which no locale translates.
  defp activity(nil), do: gettext("Working")

  defp activity(activity),
    do: pgettext("app agent row", "Running %{activity}", activity: activity)

  # A task that does not report live has none, nor has one that is stuck with no light: the
  # app's pill says Stuck, and a step beside it would say that the task moves.
  defp state(%{need: :answer, user_wait: %{kind: kind}}, true), do: wait(kind)
  defp state(%{need: :answer, user_wait: %{kind: kind}}, false), do: UserWaitLine.reason(kind)
  defp state(%{live_reporting: false}, _own?), do: nil
  defp state(%{need: :failure, last_hook_outcome: %{hook: hook}}, _own?), do: failed(hook)
  defp state(%{signal: :silent}, _own?), do: SignalLight.state_label(:silent)
  defp state(%{need: :silence}, _own?), do: nil
  defp state(%{step: step}, _own?), do: AgentStepChip.step_label(:doing, step)

  defp wait(:permission), do: pgettext("app agent row", "Needs your permission")
  defp wait(:question), do: pgettext("app agent row", "Has a question for you")
  defp wait(_kind), do: SignalLight.state_label(:waiting_for_you)

  defp failed(hook), do: gettext("%{hook} failed", hook: hook)

  defp more(0), do: nil
  defp more(count), do: pgettext("app agent row", "+%{count} more", count: count)

  defp one_line(title) do
    title
    |> String.replace_invalid()
    |> String.replace(@direction_marks, "")
    |> String.replace(@breaks, " ")
    |> String.trim()
  end
end
