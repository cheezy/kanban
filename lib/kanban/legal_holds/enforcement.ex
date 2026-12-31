defmodule Kanban.LegalHolds.Enforcement do
  @moduledoc """
  Refuses a delete on a board under an active legal hold and turns the
  database guard's `KLH01` into `{:error, :legal_hold}`
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §7.1, §7.2).

  Every delete the application offers runs through here:

    * `guard/2` checks `Kanban.LegalHolds.held_board?/1` first and refuses
      at once when the board is held, so a person gets a clear answer.
    * `run/2` runs the delete in its own transaction, or under a savepoint
      when the caller already has one open, and maps a `KLH01` raised by the
      guard trigger (`Kanban.LegalHolds.Guards`) to `{:error, :legal_hold}`.
      The trigger is the guarantee: a hold placed after the check is still
      refused. Every other error is re-raised unchanged.

  The delete function must return `{:ok, value}` or `{:error, reason}`, as
  `Repo.transact/1` expects; an `{:error, _}` rolls its writes back. It must
  not open a transaction of its own: a nested `Repo.transaction` is not a
  savepoint in Ecto, so a `KLH01` raised inside one would abort the caller's
  transaction. The savepoint here is what keeps that transaction usable.

  A refusal records `legal_hold_deletion_refused` and emits
  `[:kanban, :legal_hold, :deletion_refused]`. The audit event is written
  after the rollback, since one written in the aborted statement would roll
  back with it. With no outer transaction it is written directly; inside
  one, a supervised task writes it on its own connection and is waited for,
  so the record survives even if the outer transaction later rolls back. That
  wait is bounded: a lock the caller holds (its users or Organization row,
  which the insert's foreign keys need) fails the insert after a short
  `lock_timeout`, and then, or on a timeout or crash, a log line with the ids
  stands in for the record it says was not written. The
  event names the actor, the row and the board by id, and the holds by id;
  never the matter name or reason (§11.2, §12.2).
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.Guards
  alias Kanban.Repo

  require Logger

  @entity_types [:task, :comment, :attachment, :label, :column, :board]
  @refusal_code Guards.refusal_code()
  @savepoint "legal_hold_enforcement"
  @record_timeout_ms 5_000
  @lock_timeout_ms 2_000

  @typedoc "What a refusal names: who tried, which row, and on which board."
  @type context :: %{
          required(:user_id) => pos_integer() | nil,
          required(:entity_type) => :task | :comment | :attachment | :label | :column | :board,
          required(:entity_id) => pos_integer(),
          required(:board_id) => pos_integer()
        }

  @typedoc "What a refusal records: see `refusal/1`."
  @type refusal :: %{entity_type: atom(), metadata: keyword()}

  @typedoc "A delete: `{:ok, value}` or `{:error, reason}`."
  @type delete_fun :: (-> {:ok, term()} | {:error, term()})

  @doc "The six kinds of row a refusal can name."
  @spec entity_types() :: [atom()]
  def entity_types, do: @entity_types

  @doc """
  Refuses with `{:error, :legal_hold}` when `ctx.board_id` is held, and runs
  `fun` through `run/2` otherwise.
  """
  @spec guard(context(), delete_fun()) :: {:ok, term()} | {:error, term()}
  def guard(%{board_id: board_id} = ctx, fun) when is_function(fun, 0) do
    if Coverage.held_board?(board_id), do: refuse(ctx), else: run(ctx, fun)
  end

  @doc """
  Runs `fun` in a transaction (a savepoint inside the caller's) and returns its
  result. A `KLH01` from the guard trigger rolls `fun`'s writes back and
  returns `{:error, :legal_hold}`; any other exception is re-raised.
  """
  @spec run(context(), delete_fun()) :: {:ok, term()} | {:error, term()}
  def run(%{entity_type: type} = ctx, fun) when type in @entity_types and is_function(fun, 0) do
    if Repo.in_transaction?(), do: under_savepoint(ctx, fun), else: own_transaction(ctx, fun)
  end

  @doc """
  True when `error` is the guard trigger's `KLH01` refusal, matched by
  SQLSTATE. For a caller that must stop quietly on a refusal rather than
  record one, as the nightly retention job does when a hold is placed
  during its run (§7.2).
  """
  @spec refusal?(term()) :: boolean()
  def refusal?(%Postgrex.Error{postgres: %{pg_code: @refusal_code}}), do: true
  def refusal?(_error), do: false

  @doc """
  Records a refusal (the telemetry event and the audit event) and returns
  `{:error, :legal_hold}`.
  """
  @spec refuse(context()) :: {:error, :legal_hold}
  def refuse(ctx), do: ctx |> refusal() |> refuse_as()

  @doc """
  What refusing `ctx` now would record, with the holds and the Organization
  as they are now. For a caller that refuses inside a transaction it then
  rolls back, and records the refusal with `refuse_as/1` after that: by then
  the hold may have been released.
  """
  @spec refusal(context()) :: refusal()
  def refusal(%{entity_type: type} = ctx) when type in @entity_types,
    do: %{entity_type: type, metadata: metadata(ctx)}

  @doc "Records a refusal read by `refusal/1`, as `refuse/1` does."
  @spec refuse_as(refusal()) :: {:error, :legal_hold}
  def refuse_as(%{entity_type: type, metadata: metadata}) do
    Kanban.Telemetry.emit([:kanban, :legal_hold, :deletion_refused], %{count: 1}, %{
      entity_type: type
    })

    record(metadata)
    {:error, :legal_hold}
  end

  defp own_transaction(ctx, fun) do
    Repo.transact(fun)
  rescue
    error in Postgrex.Error -> refusal_or_reraise(error, ctx, __STACKTRACE__)
  end

  defp under_savepoint(ctx, fun) do
    Repo.query!("SAVEPOINT #{@savepoint}")
    result = fun.()
    close_savepoint(result)
    result
  rescue
    error ->
      stacktrace = __STACKTRACE__
      rollback_savepoint()
      refusal_or_reraise(error, ctx, stacktrace)
  end

  defp close_savepoint({:ok, _value}), do: Repo.query!("RELEASE SAVEPOINT #{@savepoint}")
  defp close_savepoint(_error), do: rollback_savepoint()

  defp rollback_savepoint do
    Repo.query!("ROLLBACK TO SAVEPOINT #{@savepoint}")
    Repo.query!("RELEASE SAVEPOINT #{@savepoint}")
  end

  # Matched by SQLSTATE, never by message, as AuditLog.purge_before/1 matches KAP01.
  defp refusal_or_reraise(error, ctx, stacktrace) do
    if refusal?(error), do: refuse(ctx), else: reraise(error, stacktrace)
  end

  # Read after the rollback on the caller's connection, so a hold placed
  # earlier in the caller's own transaction is named too.
  defp metadata(ctx) do
    [
      user_id: ctx.user_id,
      organization_id: organization_id(ctx.board_id),
      entity_type: Atom.to_string(ctx.entity_type),
      entity_id: ctx.entity_id,
      board_id: ctx.board_id,
      hold_ids: Coverage.covering_hold_ids(ctx.board_id)
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp organization_id(board_id) do
    from(b in Board,
      join: w in assoc(b, :workspace),
      where: b.id == ^board_id,
      select: w.organization_id
    )
    |> Repo.one()
  end

  # Inside the caller's transaction the row would roll back with it, so a
  # supervised task writes it on its own connection. Dropping $callers stops
  # the task borrowing the caller's connection (through a sandbox allowance
  # or the ownership proxy), which would put the row back in that transaction.
  defp record(metadata) do
    if Repo.in_transaction?() do
      task =
        Task.Supervisor.async_nolink(Kanban.TaskSupervisor, fn ->
          Process.delete(:"$callers")
          write_bounded(metadata)
        end)

      outcome = Task.yield(task, record_timeout_ms()) || Task.shutdown(task, :brutal_kill)
      log_lost_record(outcome, metadata)
    else
      metadata |> write() |> direct_outcome() |> log_lost_record(metadata)
    end
  end

  # The direct write in the shape the supervised task's yield returns, so a
  # failed insert is logged with its ids on either path.
  defp direct_outcome(:ok), do: {:ok, {:ok, :written}}
  defp direct_outcome(:error), do: {:ok, {:error, :not_written}}

  # The insert takes KEY SHARE locks on the actor's users row and the
  # Organization row (its foreign keys). A caller whose open transaction holds
  # either FOR UPDATE would block it until the yield gave up, and a killed task
  # does not cancel its query, so the row could still commit after being
  # logged as lost. lock_timeout makes a blocked insert fail and roll back
  # inside the yield, so the log line below is true when it is written.
  defp write_bounded(metadata) do
    Repo.transaction(fn ->
      Repo.query!("SET LOCAL lock_timeout = #{lock_timeout_ms()}")
      with :error <- write(metadata), do: Repo.rollback(:not_written)
    end)
  end

  # A refusal whose record could not be written still leaves a trace: a log
  # line with the ids and entity_type only, never the matter or reason.
  defp log_lost_record({:ok, {:ok, _result}}, _metadata), do: :ok

  defp log_lost_record(outcome, metadata) do
    ids = Keyword.take(metadata, [:entity_type, :entity_id, :board_id, :user_id])

    Logger.error(
      "legal_hold_deletion_refused record lost (#{outcome_kind(outcome)}): #{inspect(ids)}"
    )
  end

  # Configurable only so a test can force each timeout.
  defp record_timeout_ms, do: config(:record_timeout_ms, @record_timeout_ms)
  defp lock_timeout_ms, do: config(:lock_timeout_ms, @lock_timeout_ms)

  defp config(key, default),
    do: :kanban |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)

  defp outcome_kind({:ok, {:error, _reason}}), do: "not written"
  defp outcome_kind(nil), do: "timeout"
  defp outcome_kind({:exit, _reason}), do: "exit"

  defp write(metadata), do: AuditLog.record_event(:legal_hold_deletion_refused, metadata)
end
