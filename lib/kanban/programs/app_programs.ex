defmodule Kanban.Programs.AppPrograms do
  @moduledoc """
  The app's Programs list and Program screen (`GET /api/me/programs` and `GET
  /api/me/programs/:id`, W2941), the program counterpart of
  `Kanban.Targets.AppTargets`.

  It composes `Kanban.Programs`, `Kanban.Targets` and `Kanban.Plans` and runs
  no query of its own, so the status, the estimate and the counts are the
  web's, never the app's. It is called directly by
  `KanbanWeb.API.Me.ProgramController`; the one read it adds to
  `Kanban.Programs` is `Kanban.Programs.list_member_goal_boards/2`, the
  boards of the member goals, which the plan filter needs.

  ## The time zone

  Both reads take `:timezone`, the device's zone, else `"Etc/UTC"`, and read
  `now` in it once, so every program and member target derives against the
  same local instant, as the boards strip and `/programs/:id` derive against
  the browser's. `:now` exists for tests.

  ## The list

  `Kanban.Programs.list_programs_with_status/2`'s programs, in its order
  (soonest target date first): every active program with at least one member
  target the person can see. Archived programs are left out. Each row carries
  the program's status and estimate, the pooled `completed` and `total` task
  counts, the member-target count and `owner`.

  Plans on cross-board lists (design §7.10), as for targets: a member target
  counts towards `target_count` only when it has a member goal on a board the
  plan unlocks (`Kanban.Plans.unlocked_board_ids/1`), and a program with no
  such member target is left out of the list. A program's status and counts
  stay the web's.

  ## The detail

  Owner only: `Kanban.Programs.get_owned_program/2` answers `{:error,
  :not_found}` for anyone else. An archived program the person owns is
  answered, as `/programs/:id` shows it. The program row and the member
  target rows are `Kanban.Programs.get_program_progress/3`'s, as
  `/programs/:id` reads them; each member target row has the shape of a
  `Kanban.Targets.AppTargets` list row. Member targets with no member goal on
  an unlocked board are left out.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Plans
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Targets
  alias Kanban.Targets.AppTargets
  alias Kanban.Targets.Status
  alias Kanban.Timezone

  @type row :: %{
          program: Program.t(),
          status: Status.status(),
          estimated_completion_date: Date.t() | nil,
          target_count: non_neg_integer(),
          completed: non_neg_integer(),
          total: non_neg_integer(),
          owner: boolean()
        }

  @type detail :: %{program: row(), targets: [AppTargets.row()]}

  @doc """
  The person's programs, as `t:row/0`. Options: `:timezone` (default
  `"Etc/UTC"`) and `:now`. A scope with no user lists nothing.
  """
  @spec list(Scope.t() | nil, keyword()) :: [row()]
  def list(scope, opts \\ [])

  def list(%Scope{user: %User{} = user} = scope, opts) do
    {_zone, now} = clock(opts)
    entries = Programs.list_programs_with_status(scope, now)
    counts = goal_counts(scope, Enum.map(entries, & &1.program.id))

    entries
    |> Enum.map(&list_row(&1, counts, user))
    |> Enum.reject(&(&1.target_count == 0))
  end

  def list(_scope, _opts), do: []

  @doc """
  The Program screen for the program `id` the person owns, as `t:detail/0`.
  Options as `list/2`. `{:error, :not_found}` when the person does not own
  it, it does not exist, or the scope has no user.
  """
  @spec detail(Scope.t() | nil, integer(), keyword()) :: {:ok, detail()} | {:error, :not_found}
  def detail(scope, id, opts \\ []) do
    with {:ok, program} <- Programs.get_owned_program(scope, id) do
      {_zone, now} = clock(opts)
      progress = Programs.get_program_progress(scope, program, now)
      counts = goal_counts(scope, [program.id])
      {:ok, build_detail(progress, Map.get(counts, program.id, %{}), scope.user)}
    end
  end

  defp build_detail(progress, counts, user) do
    targets =
      progress.targets
      |> Enum.map(&target_row(&1, counts, user))
      |> Enum.reject(&(&1.goal_count == 0))

    summary = progress.summary

    %{
      program: %{
        program: summary.program,
        status: summary.status,
        estimated_completion_date: summary.estimated_completion_date,
        target_count: length(targets),
        completed: summary.completed,
        total: summary.total,
        owner: true
      },
      targets: targets
    }
  end

  defp list_row(entry, counts, user) do
    %{
      program: entry.program,
      status: entry.status,
      estimated_completion_date: entry.estimated_completion_date,
      target_count: counts |> Map.get(entry.program.id, %{}) |> map_size(),
      completed: entry.completed,
      total: entry.total,
      owner: entry.program.owner_id == user.id
    }
  end

  defp target_row(summary, counts, user) do
    %{
      target: summary.target,
      status: summary.status,
      estimated_completion_date: summary.estimated_completion_date,
      goal_count: Map.get(counts, summary.target.id, 0),
      completed: summary.completed,
      total: summary.total,
      owner: Targets.owner?(summary.target, user)
    }
  end

  # %{program_id => %{target_id => goals on unlocked boards}}; a member target
  # with none is absent.
  defp goal_counts(scope, program_ids) do
    scope
    |> Programs.list_member_goal_boards(program_ids)
    |> on_unlocked_boards()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {program_id, target_ids} -> {program_id, Enum.frequencies(target_ids)} end)
  end

  defp on_unlocked_boards(rows) do
    unlocked =
      rows |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Plans.unlocked_board_ids(:mobile_app)

    Enum.filter(rows, fn {_program_id, _target_id, board_id} -> board_id in unlocked end)
  end

  defp clock(opts) do
    zone = Keyword.get(opts, :timezone) || "Etc/UTC"
    {zone, Keyword.get(opts, :now) || Timezone.local_now(zone)}
  end
end
