defmodule Kanban.Tasks.Reopening do
  @moduledoc """
  What a task or goal gives up when it is reopened, that is when its status
  leaves `:completed` (D525).

  Its last completion and the review of it no longer describe it, so the
  completing agent and person and the verdict, reviewer and time of the review
  are cleared. The next completion then credits whoever does it, and an old
  approval never stands for new work. First they are written to the task's
  history, as a `:completion` and a `:review` row dated when each happened.

  The rule applies to a move between columns (`Kanban.Tasks.Positioning`,
  `Kanban.Tasks.Goals`), to a goal that follows its children
  (`Kanban.Tasks.GoalPlacement`, `Kanban.Tasks.GoalStatus`) and to an edit
  (`Kanban.Tasks.Lifecycle`), and only when the stored status was `:completed`.
  A review that returns a task to Doing (`Kanban.Tasks.AgentWorkflow.Review`)
  does not apply it: the agent has to read that verdict and those notes.

  ## What stays

  The reviewer's notes, the completion's summary, notes and reports, the time
  spent and the assignee stay: the history does not hold them. The next completion
  by an agent writes its own and clears those it does not send
  (`forget_earlier_report/1`). `review_requested_at` stays because it only moves
  forward (`Kanban.Tasks.ReviewStamp`).

  ## The claim

  The claim the work was done under is cleared too, as an unclaim clears it
  except for the assignee. A claim that is still running stays: an agent that has
  not reported its work complete goes on working when a person completes its task
  by mistake and reopens it.

  ## A completion that did not finish the task

  A task a review sent back was never completed, but it still names the agent whose
  work was refused, which goes on with it. Once that agent releases the task
  (`give_up/1`) or a new claim takes it over (`take_over/1`), the completing agent
  and person are cleared the same way (D528): a person who then finishes the task
  by hand would otherwise finish it in that agent's name. The verdict and the notes
  stay for whoever works on the task next.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Changeset
  alias Kanban.Tasks.History
  alias Kanban.Tasks.Task

  @completion %{completed_by_agent: nil, completed_by_id: nil}
  @review %{review_status: nil, reviewed_by_id: nil, reviewed_at: nil}
  @claim %{claimed_at: nil, claim_expires_at: nil, claimed_by_agent: nil, last_signal_at: nil}

  # The verdicts that refuse a completion.
  @sent_back [:changes_requested, :rejected]

  # The parts of an agent's completion that it may leave out.
  @report [
    :completion_notes,
    :completed_by_agent,
    :review_report,
    :workflow_steps,
    :explorer_result,
    :reviewer_result
  ]

  @decided_by [
    :id,
    :status,
    :completed_at,
    :completed_by_agent,
    :completed_by_id,
    :review_status,
    :reviewed_by_id,
    :reviewed_at,
    :claimed_at,
    :claim_expires_at,
    :returned_to_doing_at,
    :completion_reported_at
  ]

  @doc """
  The fields to clear, as `update_all` or changeset changes, when `task`, read
  from the database, gets `status`. Empty unless that reopens it.
  """
  @spec cleared_fields(Task.t(), atom()) :: map()
  def cleared_fields(%Task{status: :completed} = task, status) when status != :completed do
    claim = if claim_running?(task), do: %{}, else: @claim
    @completion |> Map.merge(@review) |> Map.merge(claim)
  end

  def cleared_fields(%Task{}, _status), do: %{}

  @doc """
  As `cleared_fields/2`, and writes what they held to the task's history. Call it
  inside the transaction that then clears them.
  """
  @spec reopen(Task.t(), atom()) :: map()
  def reopen(%Task{} = task, status) do
    fields = cleared_fields(task, status)
    if fields != %{}, do: History.record_outcome(task)
    fields
  end

  @doc """
  Applies the rule to an edit that sets another status than completed. The stored
  row decides, read under its lock inside the update's own transaction, because
  the edited task may have been loaded before someone completed or reopened it.
  """
  @spec on_update(Changeset.t()) :: Changeset.t()
  def on_update(%Changeset{changes: %{status: status}} = changeset) when status != :completed do
    Changeset.prepare_changes(changeset, fn %{data: %{id: id}} = changeset ->
      query =
        from t in Task, where: t.id == ^id, select: struct(t, ^@decided_by), lock: "FOR UPDATE"

      case changeset.repo.one(query) do
        nil -> changeset
        stored -> force_changes(changeset, reopen(stored, status))
      end
    end)
  end

  def on_update(%Changeset{} = changeset), do: changeset

  @doc """
  The fields a release of `task` clears besides the claim: who completed it, when a
  review refused that completion. Empty otherwise, so a completion still on its way
  to Done keeps its agent. Writes them to the task's history: call it inside the
  transaction that clears them.
  """
  @spec give_up(Task.t()) :: map()
  def give_up(%Task{review_status: status} = task) when status in @sent_back, do: take_over(task)

  def give_up(%Task{}), do: %{}

  @doc """
  The fields a new claim of `task` clears: who completed it before. Writes them to
  the task's history, as `give_up/1` does.
  """
  @spec take_over(Task.t()) :: map()
  def take_over(%Task{} = task) do
    History.record_completion(task, task.completion_reported_at)
    @completion
  end

  @doc """
  Clears what an earlier completion left on the task and the new one, the cast
  `changeset`, does not send, and the notes of the earlier review, so that none of
  it is read as part of the new work. That is for a summary without a completer,
  as every agent's completion has one: a reopening leaves that, and so does a claim
  of a task that was released while it waited in Review. A task a review sent back
  has no completer either once it was released, but it still has its verdict and
  keeps those notes. Any other completion changes only what it sends.
  """
  @spec forget_earlier_report(Changeset.t()) :: Changeset.t()
  def forget_earlier_report(%Changeset{data: %{completed_by_id: nil} = task} = changeset)
      when not is_nil(task.completion_summary) and task.review_status not in @sent_back do
    unsent = Enum.reject(@report, &Map.has_key?(changeset.params, Atom.to_string(&1)))
    force_changes(changeset, Map.take(%Task{}, [:review_notes | unsent]))
  end

  def forget_earlier_report(%Changeset{} = changeset), do: changeset

  defp force_changes(changeset, fields) do
    Enum.reduce(fields, changeset, fn {field, value}, changeset ->
      Changeset.force_change(changeset, field, value)
    end)
  end

  # Still the agent's: unexpired, and not reported complete since it was claimed
  # or sent back to Doing.
  defp claim_running?(%Task{claimed_at: %DateTime{}, claim_expires_at: %DateTime{}} = task) do
    DateTime.after?(task.claim_expires_at, DateTime.utc_now()) and not reported_complete?(task)
  end

  defp claim_running?(%Task{}), do: false

  defp reported_complete?(%Task{completion_reported_at: nil}), do: false

  defp reported_complete?(%Task{completion_reported_at: reported_at} = task) do
    [task.claimed_at, task.returned_to_doing_at]
    |> Enum.reject(&is_nil/1)
    |> Enum.all?(&(DateTime.compare(reported_at, &1) != :lt))
  end
end
