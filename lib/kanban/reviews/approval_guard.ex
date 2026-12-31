defmodule Kanban.Reviews.ApprovalGuard do
  @moduledoc """
  The large-change check of an approval made in the app: check 5 of
  `Kanban.Reviews.Approval`
  (`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` §7.6).

  The server decides here, from the task, the device and the Organization's
  policy as they are now (`Kanban.Reviews.MobileLimits.for_board/2`). What an
  app showed, or what a challenge found a minute earlier, gives no right:
  `check/2` runs for the challenge and again for the approval, and
  `recheck_locked/2` runs once more under the approval's row locks with the
  device read again. So a limit lowered, a board moved to another Organization
  or a device check removed while the review was open decides the approval. A
  policy saved after that last read does not stop it: the approval came first.

  `recheck_locked/2` reads the policy without locking it. Saving a policy can
  hold its row while it waits for task rows, and the approval already holds one, so
  a lock here could leave the two waiting for each other.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Devices.Device
  alias Kanban.Repo
  alias Kanban.Reviews.Audit
  alias Kanban.Reviews.MobileGuard
  alias Kanban.Reviews.MobileLimits
  alias Kanban.Tasks.Task

  @type refusal :: {:too_large_for_phone, MobileGuard.size(), MobileLimits.t()}

  @doc """
  Whether `device` may approve `task` (with its `:column` loaded), read now:
  `{:ok, limits}` with the limits that allowed it, or
  `{:error, {:too_large_for_phone, size, limits}}` with the limits that refused
  it. The reason keeps its name on a tablet, because app 1.0 knows no other.
  """
  @spec check(Task.t(), Device.t()) :: {:ok, MobileLimits.t()} | {:error, refusal()}
  def check(%Task{column: %{board_id: board_id}} = task, %Device{} = device) do
    limits = MobileLimits.for_board(board_id, device)
    size = MobileGuard.size(task)

    case MobileGuard.check(size, limits) do
      :ok -> {:ok, limits}
      {:error, reason} -> {:error, {reason, size, limits}}
    end
  end

  @doc """
  `check/2` with the device as the database has it now, inside the approval's
  transaction. A device that is gone is `{:error, :revoked}`.
  """
  @spec recheck_locked(Task.t(), Device.t()) ::
          {:ok, MobileLimits.t()} | {:error, refusal() | :revoked}
  def recheck_locked(%Task{} = task, %Device{} = device) do
    case Repo.reload(device) do
      %Device{} = current -> check(task, current)
      nil -> {:error, :revoked}
    end
  end

  @doc """
  Records a refusal by the limit, and returns `result` unchanged: the
  `:approval_limit_refused` audit event
  (`Kanban.Reviews.Audit.record_limit_refused/5`) and the telemetry event
  `[:kanban, :review, :phone_approval_refused]`. Any other result records
  nothing. Call it outside the approval's transaction, whose rollback would take
  the audit row with it.
  """
  @spec record_refusal(result, Task.t(), Scope.t(), Device.t()) :: result when result: term()
  def record_refusal(
        {:error, {:too_large_for_phone, size, %MobileLimits{} = limits}} = refused,
        %Task{} = task,
        %Scope{user: user},
        %Device{} = device
      ) do
    Audit.record_limit_refused(task, user, device, size, limits)

    Kanban.Telemetry.emit(
      [:kanban, :review, :phone_approval_refused],
      %{count: 1, files: size.files, changed_lines: size.changed_lines},
      %{
        task_id: task.id,
        board_id: task.column.board_id,
        device_class: device.device_class
      }
    )

    refused
  end

  def record_refusal(result, _task, _scope, _device), do: result
end
