defmodule Kanban.Programs.StatusWatermarkTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.ProgramsFixtures

  alias Kanban.Programs
  alias Kanban.Programs.Program

  @observed ~U[2026-06-09 10:30:45Z]

  describe "list_active_program_owners/0" do
    test "lists each owner of an active program once, by id" do
      first = user_fixture()
      second = user_fixture()
      program_fixture(second)
      program_fixture(first)
      program_fixture(first)

      ids = Enum.map(Programs.list_active_program_owners(), & &1.id)

      assert ids == Enum.sort([first.id, second.id])
    end

    test "skips owners whose programs are all archived, and programs with no owner" do
      archived_owner = user_fixture()
      program = program_fixture(archived_owner)

      {:ok, _} =
        program
        |> Program.archive_changeset(%{archived_at: DateTime.utc_now()})
        |> Repo.update()

      {:ok, _ownerless} =
        %Program{}
        |> Program.changeset(%{name: "Nobody's", target_date: ~D[2026-12-31]})
        |> Repo.insert()

      assert Programs.list_active_program_owners() == []
    end
  end

  describe "list_active_programs_owned_by/2" do
    test "lists the owner's active programs outside the given ids, by id" do
      owner = user_fixture()
      listed = program_fixture(owner)
      first = program_fixture(owner)
      second = program_fixture(owner)
      program_fixture(user_fixture())

      {:ok, _} =
        owner
        |> program_fixture()
        |> Program.archive_changeset(%{archived_at: DateTime.utc_now()})
        |> Repo.update()

      ids = owner |> Programs.list_active_programs_owned_by([listed.id]) |> Enum.map(& &1.id)

      assert ids == [first.id, second.id]
      assert Programs.list_active_programs_owned_by(owner, [listed.id, first.id, second.id]) == []
    end
  end

  describe "record_observed_status/3" do
    setup do
      %{program: program_fixture(user_fixture())}
    end

    test "stores the status and when it changed, without touching updated_at", %{
      program: program
    } do
      assert {:ok, recorded} = Programs.record_observed_status(program, :at_risk, @observed)

      assert recorded.last_notified_status == "at_risk"
      assert recorded.status_changed_at == @observed
      assert recorded.updated_at == program.updated_at
      assert Repo.get!(Program, program.id).last_notified_status == "at_risk"
    end

    test "truncates the stamp to the second", %{program: program} do
      {:ok, recorded} =
        Programs.record_observed_status(program, :missed, ~U[2026-06-09 10:30:45.123456Z])

      assert recorded.status_changed_at == @observed
    end

    test "stores a local moment in UTC, with its zone and the target date", %{program: program} do
      local = DateTime.shift_zone!(@observed, "Pacific/Auckland")

      {:ok, recorded} = Programs.record_observed_status(program, :missed, local)

      assert recorded.status_changed_at == @observed
      assert recorded.status_time_zone == "Pacific/Auckland"
      assert recorded.status_target_date == program.target_date
    end

    test "keeps the zone out of an inspected program", %{program: program} do
      local = DateTime.shift_zone!(@observed, "Pacific/Auckland")

      {:ok, recorded} = Programs.record_observed_status(program, :missed, local)

      refute inspect(recorded) =~ "Auckland"
    end

    test "is stale when the stored watermark changed underneath", %{program: program} do
      {:ok, _} = Programs.record_observed_status(program, :at_risk, @observed)

      # `program` still carries the nil watermark it was loaded with.
      assert {:error, :stale} = Programs.record_observed_status(program, :missed, @observed)
      assert Repo.get!(Program, program.id).last_notified_status == "at_risk"
    end

    test "lands when the stored watermark is the one loaded", %{program: program} do
      {:ok, recorded} = Programs.record_observed_status(program, :at_risk, @observed)

      assert {:ok, again} =
               Programs.record_observed_status(recorded, :on_track, DateTime.add(@observed, 60))

      assert again.last_notified_status == "on_track"
    end

    test "is stale when a recorded watermark changed underneath", %{program: program} do
      {:ok, at_risk} = Programs.record_observed_status(program, :at_risk, @observed)
      {:ok, _} = Programs.record_observed_status(at_risk, :on_track, @observed)

      # `at_risk` still carries the "at_risk" watermark it was recorded with.
      assert {:error, :stale} = Programs.record_observed_status(at_risk, :missed, @observed)
      assert Repo.get!(Program, program.id).last_notified_status == "on_track"
    end

    test "rejects an unknown status", %{program: program} do
      assert {:error, %Ecto.Changeset{}} =
               Programs.record_observed_status(program, :late, @observed)

      assert Repo.get!(Program, program.id).last_notified_status == nil
    end
  end

  describe "confirm_observed_status/2" do
    setup do
      program = program_fixture(user_fixture())
      {:ok, recorded} = Programs.record_observed_status(program, :missed, @observed)
      %{program: recorded, later: DateTime.shift_zone!(@observed, "Asia/Tokyo")}
    end

    test "stores the zone and the target date, and changes nothing else", ctx do
      moved = %{ctx.program | target_date: ~D[2026-06-01]}

      assert :ok = Programs.confirm_observed_status(moved, ctx.later)

      stored = Repo.get!(Program, ctx.program.id)
      assert stored.status_time_zone == "Asia/Tokyo"
      assert stored.status_target_date == ~D[2026-06-01]
      assert stored.last_notified_status == "missed"
      assert stored.status_changed_at == @observed
      assert stored.updated_at == ctx.program.updated_at
    end

    test "is stale when the stored status changed underneath", ctx do
      {:ok, _} = Programs.record_observed_status(ctx.program, :on_track, @observed)

      assert {:error, :stale} = Programs.confirm_observed_status(ctx.program, ctx.later)
      assert Repo.get!(Program, ctx.program.id).status_time_zone == "Etc/UTC"
    end
  end
end
