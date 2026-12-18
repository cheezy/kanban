defmodule Kanban.AgentActivity.ActivityEvent do
  @moduledoc """
  One activity event (`agent_activity_events`): a claim holder's report that a
  step of the Stride workflow started, finished, failed or was skipped (Live
  Agent View design, sections 2, 11.2 and 14.2).

  This module is the one place the stored step vocabulary lives (`steps/0`, in
  workflow order) together with its hook subset (`hook_steps/0`). `heartbeat`
  is accepted by the activity endpoint but is never a stored step. The six
  middle steps share their names with `Kanban.Tasks.WorkflowSteps`'
  canonical names; only this table's `step` is constrained, never
  `WorkflowSteps`' own `name` field.

  `result_steps/0` holds the steps stored only from a `*_result` payload,
  never reported live: today `after_goal`, recorded on the goal by
  `Kanban.AgentActivity.ResultOutcomes`. They are hook runs, so they may carry
  `attempt` and `failed_command`, but they are not in `steps/0`, so the
  activity endpoint refuses them and the step tracker never sees them.

  `task_id`, `board_id` and `owner_id` are never cast: the caller sets them on
  the struct from the task and the authenticated token. `reason` and
  `failed_command` come from agent machines, so both are capped at 200
  characters, counted in code points to agree with a JSON Schema `maxLength`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Tasks.WorkflowSteps

  @type t :: %__MODULE__{}

  @steps ~w(claim before_doing explorer planner implementation reviewer after_doing complete before_review review_gate after_review)
  @hook_steps ~w(before_doing after_doing before_review after_review)
  @result_steps ~w(after_goal)
  @states ~w(started finished failed skipped)
  @sources ~w(live result_payload)
  @extra_reason_codes ~w(timed_out)

  @text_max 200
  @client_max 40
  @agent_name_max 255

  schema "agent_activity_events" do
    belongs_to :task, Kanban.Tasks.Task
    belongs_to :board, Kanban.Boards.Board
    belongs_to :owner, Kanban.Accounts.User

    field :agent_name, :string
    field :step, :string
    field :state, :string
    field :reason, :string
    field :reason_code, :string
    field :duration_ms, :integer
    field :attempt, :integer
    field :failed_command, :string
    field :source, :string, default: "live"
    field :client_plugin, :string
    field :client_version, :string
    field :clock_skew, :boolean, default: false
    field :occurred_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @doc "The stored steps, in workflow order. `heartbeat` is not one of them."
  @spec steps() :: [String.t()]
  def steps, do: @steps

  @doc "The steps that are hook runs and so may carry `attempt` and `failed_command`."
  @spec hook_steps() :: [String.t()]
  def hook_steps, do: @hook_steps

  @doc "The hook steps stored only from a `*_result` payload, never reported live."
  @spec result_steps() :: [String.t()]
  def result_steps, do: @result_steps

  @doc "The states an event may report."
  @spec states() :: [String.t()]
  def states, do: @states

  @doc "Where an event came from: a live report or a `*_result` payload."
  @spec sources() :: [String.t()]
  def sources, do: @sources

  @doc """
  The allowed `reason_code` values: `WorkflowSteps.skip_reason_codes/0` as
  strings, plus `timed_out` for a hook that timed out.
  """
  @spec reason_codes() :: [String.t()]
  def reason_codes do
    Enum.map(WorkflowSteps.skip_reason_codes(), &Atom.to_string/1) ++ @extra_reason_codes
  end

  @doc """
  Casts an event's reported fields.

  `task_id`, `board_id` and `owner_id` are never cast; set them on the struct.
  """
  @spec changeset(%__MODULE__{}, map()) :: Ecto.Changeset.t()
  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :agent_name,
      :step,
      :state,
      :reason,
      :reason_code,
      :duration_ms,
      :attempt,
      :failed_command,
      :source,
      :client_plugin,
      :client_version,
      :clock_skew,
      :occurred_at
    ])
    |> validate_required([:step, :state, :source, :occurred_at, :task_id, :board_id])
    |> validate_vocabulary()
    |> validate_lengths()
    |> validate_number(:duration_ms, greater_than_or_equal_to: 0)
    |> validate_number(:attempt, greater_than: 0)
    |> validate_hook_only([:attempt, :failed_command])
    |> validate_failed_hook_only()
    |> validate_result_source()
    |> db_constraints()
  end

  defp validate_vocabulary(changeset) do
    changeset
    |> validate_inclusion(:step, @steps ++ @result_steps)
    |> validate_inclusion(:state, @states)
    |> validate_inclusion(:source, @sources)
    |> validate_inclusion(:reason_code, reason_codes())
  end

  defp validate_lengths(changeset) do
    changeset
    |> validate_length(:reason, max: @text_max, count: :codepoints)
    |> validate_length(:failed_command, max: @text_max, count: :codepoints)
    |> validate_length(:agent_name, max: @agent_name_max, count: :codepoints)
    |> validate_length(:client_plugin, max: @client_max, count: :codepoints)
    |> validate_length(:client_version, max: @client_max, count: :codepoints)
  end

  defp validate_hook_only(changeset, fields) do
    case hook_step?(changeset) do
      true -> changeset
      false -> Enum.reduce(fields, changeset, &refuse_off_hook/2)
    end
  end

  defp refuse_off_hook(field, changeset) do
    case get_field(changeset, field) do
      nil -> changeset
      _value -> add_error(changeset, field, "is only allowed on a hook step")
    end
  end

  # failed_command and timed_out describe a hook run that failed, so both
  # need state failed; timed_out also needs a hook step.
  defp validate_failed_hook_only(changeset) do
    failed? = get_field(changeset, :state) == "failed"
    hook? = hook_step?(changeset)

    changeset
    |> refuse_unless_failed(failed?)
    |> refuse_timed_out(failed? and hook?)
  end

  defp hook_step?(changeset), do: get_field(changeset, :step) in (@hook_steps ++ @result_steps)

  # A result-only step comes from a payload, never from a live report.
  defp validate_result_source(changeset) do
    result_step? = get_field(changeset, :step) in @result_steps

    case result_step? and get_field(changeset, :source) != "result_payload" do
      true -> add_error(changeset, :source, "must be result_payload for this step")
      false -> changeset
    end
  end

  defp refuse_unless_failed(changeset, true), do: changeset

  defp refuse_unless_failed(changeset, false) do
    case get_field(changeset, :failed_command) do
      nil -> changeset
      _value -> add_error(changeset, :failed_command, "is only allowed when state is failed")
    end
  end

  defp refuse_timed_out(changeset, true), do: changeset

  defp refuse_timed_out(changeset, false) do
    case get_field(changeset, :reason_code) do
      "timed_out" ->
        add_error(changeset, :reason_code, "timed_out is only allowed on a failed hook step")

      _code ->
        changeset
    end
  end

  defp db_constraints(changeset) do
    changeset
    |> check_constraint(:step, name: :agent_activity_events_step_check)
    |> check_constraint(:state, name: :agent_activity_events_state_check)
    |> check_constraint(:source, name: :agent_activity_events_source_check)
    |> check_constraint(:duration_ms, name: :agent_activity_events_duration_ms_check)
    |> check_constraint(:attempt, name: :agent_activity_events_attempt_check)
    |> check_constraint(:attempt, name: :agent_activity_events_hook_fields_check)
    |> check_constraint(:source, name: :agent_activity_events_after_goal_source_check)
    |> unique_constraint(:attempt, name: :agent_activity_events_result_payload_attempt_index)
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:board_id)
    |> foreign_key_constraint(:owner_id)
  end
end
