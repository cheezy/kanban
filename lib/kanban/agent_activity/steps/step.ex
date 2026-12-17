defmodule Kanban.AgentActivity.Steps.Step do
  @moduledoc """
  One entry of the step tracker `Kanban.AgentActivity.Steps.build/3` returns.

  `status` is `:done`, `:current`, `:skipped`, `:failed` or `:pending` (not
  reached). `inferred` is true when the step's start or end was worked out from
  its neighbours rather than reported, as Implementation usually is.
  """

  @type status :: :done | :current | :skipped | :failed | :pending

  @type t :: %__MODULE__{
          name: String.t(),
          status: status(),
          started_at: DateTime.t() | nil,
          ended_at: DateTime.t() | nil,
          duration_ms: non_neg_integer() | nil,
          attempt: pos_integer() | nil,
          reason: String.t() | nil,
          reason_code: String.t() | nil,
          inferred: boolean()
        }

  @enforce_keys [:name, :status]
  defstruct name: nil,
            status: :pending,
            started_at: nil,
            ended_at: nil,
            duration_ms: nil,
            attempt: nil,
            reason: nil,
            reason_code: nil,
            inferred: false
end
