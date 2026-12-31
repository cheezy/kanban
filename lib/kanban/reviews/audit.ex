defmodule Kanban.Reviews.Audit do
  @moduledoc """
  The audit events `Kanban.Reviews` writes for every committed review, made
  on the web or in the app (`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md`
  §9.5):

    * `:review_approved` for an approval, and
    * `:review_changes_requested` for a request for changes.

  Each row carries the task's `task_id`, `identifier` and `board_id`, where
  the review was made (`via`: `web`, `ios` or `android`), the device for an
  app review (`device_id`, `device_class`, `app_version`), the change size
  from `Kanban.Reviews.MobileGuard` (`files`, `changed_lines`) and, on an
  approval only, `approval_key`: `true` when the caller verified the device's
  approval signature. An approval made in the app also carries the limits that
  allowed it (`Kanban.Reviews.MobileLimits`): `max_files` and
  `max_changed_lines`, each with who set it (`organization` or `stride`), and
  `device_checked`; a number that is absent was no limit. Metadata holds ids,
  fixed labels and counts only — never the review notes or the task title.

  The row's Organization is the one whose workspace holds the board, so the
  event shows on that Organization's `/org/audit`. A board in a personal
  workspace has none.

  An app approval refused at its signature check writes
  `:approval_signature_rejected` through `record_signature_rejected/4`,
  called by `Kanban.Reviews.Approval`. One refused because the change is above
  the device's limits writes `:approval_limit_refused` through
  `record_limit_refused/5`, called by `Kanban.Reviews.ApprovalGuard`.

  `Kanban.Reviews` calls `record/4` inside the review transaction, so a
  rolled-back or refused review leaves no row. The task edit form never sets
  a verdict (it drops the review fields it is sent), so every review event
  comes from here.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Devices.Device
  alias Kanban.Repo
  alias Kanban.Reviews.MobileGuard
  alias Kanban.Reviews.MobileLimits
  alias Kanban.Tasks.Task

  @vias [:web, :ios, :android]

  @type via :: :web | :ios | :android

  @type context :: %{
          via: via(),
          device_id: integer() | nil,
          device_class: :phone | :tablet | nil,
          app_version: String.t() | nil,
          approval_key: boolean(),
          limits: MobileLimits.t() | nil
        }

  @doc """
  Builds the review context from the caller's `opts`:

    * `:device` — the `Kanban.Devices.Device` the review was made on, or
      `nil` for the web. It must belong to `reviewer`.
    * `:via` — `:web`, `:ios` or `:android`. Defaults to the device's
      platform, or `:web` without a device. With a device it must match the
      device's platform.
    * `:approval_key` — `true` only when the caller verified the device's
      approval signature; any other value records `false`.
    * `:limits` — the `Kanban.Reviews.MobileLimits` that allowed an app
      approval; `nil`, the default, records none.

  Raises `ArgumentError` when the options contradict each other or the
  device belongs to someone else: those are caller bugs, never user input.
  """
  @spec context(keyword(), User.t() | %{id: integer()}) :: context()
  def context(opts, %{id: reviewer_id}) do
    device = Keyword.get(opts, :device)
    via = Keyword.get(opts, :via, default_via(device))

    validate!(via, device, reviewer_id)

    %{
      via: via,
      device_id: device && device.id,
      device_class: device && device.device_class,
      app_version: device && device.app_version,
      approval_key: Keyword.get(opts, :approval_key) == true,
      limits: Keyword.get(opts, :limits)
    }
  end

  @doc "The `via` and `device_class` the review telemetry carries."
  @spec telemetry_metadata(context()) :: %{via: via(), device_class: atom() | nil}
  def telemetry_metadata(%{via: via, device_class: device_class}),
    do: %{via: via, device_class: device_class}

  @doc """
  Writes the audit event for a committed `decision` on `task` (the fresh
  record with its `:column` preloaded) by `reviewer`. Returns `:ok`.
  """
  @spec record(:approved | :changes_requested, Task.t(), %{id: integer()}, context()) :: :ok
  def record(:approved, %Task{} = task, reviewer, context) do
    AuditLog.event(
      :review_approved,
      metadata(task, reviewer, context) ++
        [approval_key: context.approval_key] ++ limits_metadata(context.limits)
    )
  end

  def record(:changes_requested, %Task{} = task, reviewer, context) do
    AuditLog.event(:review_changes_requested, metadata(task, reviewer, context))
  end

  @doc """
  Writes the `:approval_signature_rejected` event for an app approval of
  `task` (with its `:column` preloaded) by `reviewer` on `device` that was
  refused at its signature check. `reason` is `:missing`, `:invalid`,
  `:expired` or `:reused`. The nonce and the signature are never recorded.
  Returns `:ok`.
  """
  @spec record_signature_rejected(Task.t(), %{id: integer()}, Device.t(), atom()) :: :ok
  def record_signature_rejected(
        %Task{column: %{board_id: board_id}} = task,
        reviewer,
        %Device{} = device,
        reason
      ) do
    AuditLog.event(
      :approval_signature_rejected,
      [
        user_id: reviewer.id,
        organization_id: organization_id(board_id),
        task_id: task.id,
        board_id: board_id,
        device_id: device.id,
        device_class: device.device_class,
        reason: reason
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    )
  end

  @doc """
  Writes the `:approval_limit_refused` event for an app approval of `task`
  (with its `:column` preloaded) by `reviewer` on `device` that was refused
  because its `size` is above the device's `limits`. `size_unknown` is `true`
  when a part of the change could not be counted, so the counts may look small.
  Returns `:ok`.
  """
  @spec record_limit_refused(
          Task.t(),
          %{id: integer()},
          Device.t(),
          MobileGuard.size(),
          MobileLimits.t()
        ) :: :ok
  def record_limit_refused(
        %Task{column: %{board_id: board_id}} = task,
        reviewer,
        %Device{} = device,
        size,
        %MobileLimits{} = limits
      ) do
    AuditLog.event(
      :approval_limit_refused,
      [
        user_id: reviewer.id,
        organization_id: organization_id(board_id),
        task_id: task.id,
        board_id: board_id,
        device_id: device.id,
        device_class: device.device_class,
        files: size.files,
        changed_lines: size.changed_lines,
        size_unknown: size.files_unknown or size.lines_unknown or size.truncated
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Enum.concat(limits_metadata(limits))
    )
  end

  # A number that is nil is no limit and is left out, with who set it.
  defp limits_metadata(nil), do: []

  defp limits_metadata(%MobileLimits{} = limits) do
    [
      max_files: limits.max_files,
      max_files_set_by: limits.max_files_set_by,
      max_changed_lines: limits.max_changed_lines,
      max_changed_lines_set_by: limits.max_changed_lines_set_by,
      device_checked: limits.device_checked
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp metadata(%Task{column: %{board_id: board_id}} = task, reviewer, context) do
    size = MobileGuard.size(task)

    [
      user_id: reviewer.id,
      organization_id: organization_id(board_id),
      task_id: task.id,
      identifier: task.identifier,
      board_id: board_id,
      via: context.via,
      device_id: context.device_id,
      device_class: context.device_class,
      app_version: context.app_version,
      files: size.files,
      changed_lines: size.changed_lines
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

  defp default_via(%Device{platform: platform}), do: platform
  defp default_via(_device), do: :web

  defp validate!(via, _device, _reviewer_id) when via not in @vias,
    do: raise(ArgumentError, "unknown review via: #{inspect(via)}")

  defp validate!(_via, nil, _reviewer_id), do: :ok

  defp validate!(_via, %Device{user_id: user_id}, reviewer_id) when user_id != reviewer_id,
    do: raise(ArgumentError, "the review device belongs to another user")

  defp validate!(via, %Device{platform: via}, _reviewer_id), do: :ok

  defp validate!(via, %Device{platform: platform}, _reviewer_id),
    do: raise(ArgumentError, "review via #{inspect(via)} does not match the device's #{platform}")

  defp validate!(_via, _device, _reviewer_id),
    do: raise(ArgumentError, "the review device must be a Kanban.Devices.Device or nil")
end
