defmodule Kanban.Reviews.MobileLimits do
  @moduledoc """
  The largest change one device may approve, in files and in changed lines
  (`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` §7.6).

  Stride's own limits are `Kanban.Reviews.MobileGuard.max_files/0` and
  `max_changed_lines/0` for a phone, and none for a tablet or the web. An
  Organization may set its own in its security policy
  (`phone_max_files`, `phone_max_lines`, `tablet_max_files` and
  `tablet_max_lines` of `Kanban.Organizations.SecurityPolicy`). `resolve/3`
  works out what counts, one number at a time:

    * an empty value keeps Stride's limit, whatever the other number is;
    * a phone value no higher than Stride's counts on every phone;
    * a phone value above Stride's counts only on a phone that passed Apple's or
      Google's check (`Kanban.Devices.attested?/1`). Any other phone keeps
      Stride's limit, so a check that is missing, was removed or was made for
      a build this server does not accept never raises anything;
    * a tablet value counts on every tablet, checked or not: without one a tablet
      has no limit, so any value only lowers it.

  The kind of device is what the app said when it signed in, and nothing proves
  it. A phone that says it is a tablet has the tablet's limit, or none, as it had
  before Organizations could set limits.

  The Organization is the one whose workspace holds the task's board. A board in
  a personal workspace has Stride's limits, whoever asks. `for_board/2` and
  `by_board/2` read the policy each time they are called, so a value changed a
  moment ago counts at once and a board that moved follows its new Organization.

  `Kanban.Reviews.MobileGuard.check/2` decides whether a change fits.
  """

  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Reviews.MobileGuard

  @typedoc "Who set a number: the Organization, or Stride's own rule. `nil` without a number."
  @type set_by :: :organization | :stride | nil

  @typedoc """
  One device's limits. A `nil` number is no limit, and its `set_by` is `nil`
  too. `device_checked` is whether the device passed Apple's or Google's check.
  """
  @type t :: %__MODULE__{
          device_class: MobileGuard.device_class(),
          device_checked: boolean(),
          max_files: non_neg_integer() | nil,
          max_files_set_by: set_by(),
          max_changed_lines: non_neg_integer() | nil,
          max_changed_lines_set_by: set_by()
        }

  @typedoc "The four policy values: a `SecurityPolicy`, a map of them, or `nil` for none."
  @type values :: SecurityPolicy.t() | %{optional(atom()) => non_neg_integer() | nil} | nil

  defstruct [
    :device_class,
    :max_files,
    :max_files_set_by,
    :max_changed_lines,
    :max_changed_lines_set_by,
    device_checked: false
  ]

  @doc "No limit at all: the web's."
  @spec unlimited() :: t()
  def unlimited, do: %__MODULE__{}

  @doc """
  The limits of a device of `device_class` under the policy `values`, as the
  moduledoc says. `checked?` is whether the device passed its check; only `true`
  raises a phone's limit. `nil` as the class is the web, which has no limit.
  """
  @spec resolve(values(), MobileGuard.device_class(), boolean()) :: t()
  def resolve(_values, nil, _checked?), do: unlimited()

  def resolve(values, device_class, checked?) when device_class in [:phone, :tablet] do
    {files, lines} = own(values, device_class)
    {max_files, files_by} = limit(device_class, files, MobileGuard.max_files(), checked?)
    {max_lines, lines_by} = limit(device_class, lines, MobileGuard.max_changed_lines(), checked?)

    %__MODULE__{
      device_class: device_class,
      device_checked: checked? == true,
      max_files: max_files,
      max_files_set_by: files_by,
      max_changed_lines: max_lines,
      max_changed_lines_set_by: lines_by
    }
  end

  defp own(nil, _device_class), do: {nil, nil}

  defp own(values, :phone),
    do: {Map.get(values, :phone_max_files), Map.get(values, :phone_max_lines)}

  defp own(values, :tablet),
    do: {Map.get(values, :tablet_max_files), Map.get(values, :tablet_max_lines)}

  defp limit(:tablet, nil, _stride, _checked?), do: {nil, nil}
  defp limit(:tablet, own, _stride, _checked?), do: {own, :organization}
  defp limit(:phone, nil, stride, _checked?), do: {stride, :stride}
  defp limit(:phone, own, stride, _checked?) when own <= stride, do: {own, :organization}
  defp limit(:phone, own, _stride, true), do: {own, :organization}
  defp limit(:phone, _raised, stride, _checked?), do: {stride, :stride}

  @doc """
  The limits of `device` on board `board_id`, read now. `nil` as the device is
  the web, which has none.
  """
  @spec for_board(integer(), Device.t() | nil) :: t()
  def for_board(board_id, device), do: [board_id] |> by_board(device) |> Map.fetch!(board_id)

  @doc """
  The limits of `device` on each of `board_ids`, by board id, in one query
  whatever their number. It runs no query for the web (`nil`), which has no limit,
  or for no boards. An id that names no board has Stride's limits.
  """
  @spec by_board([integer()], Device.t() | nil) :: %{integer() => t()}
  def by_board(board_ids, nil), do: Map.new(board_ids, &{&1, unlimited()})
  def by_board([], %Device{}), do: %{}

  def by_board(board_ids, %Device{device_class: device_class} = device) do
    values = board_values(board_ids)
    checked? = Devices.attested?(device)

    Map.new(board_ids, &{&1, resolve(Map.get(values, &1), device_class, checked?)})
  end

  # Only the boards whose Organization has a policy row; the rest have no value.
  defp board_values(board_ids) do
    from(b in Board,
      join: w in assoc(b, :workspace),
      join: p in SecurityPolicy,
      on: p.organization_id == w.organization_id,
      where: b.id in ^board_ids,
      select:
        {b.id, map(p, [:phone_max_files, :phone_max_lines, :tablet_max_files, :tablet_max_lines])}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  The limits a phone and a tablet have on the boards of Organization
  `organization_id`, for `GET /api/me` on `device`; `nil` is a person in none,
  who has Stride's.

  A phone limit above Stride's shows only when `device` is itself a phone that
  passed its check: no other device can say what a phone would be allowed.
  """
  @spec for_organization(integer() | nil, Device.t()) :: %{phone: t(), tablet: t()}
  def for_organization(organization_id, %Device{device_class: device_class} = device) do
    values = organization_id && Repo.get_by(SecurityPolicy, organization_id: organization_id)
    checked? = Devices.attested?(device)

    %{
      phone: resolve(values, :phone, checked? and device_class == :phone),
      tablet: resolve(values, :tablet, checked? and device_class == :tablet)
    }
  end
end
