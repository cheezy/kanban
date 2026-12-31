defmodule Kanban.Targets.DeliveryTargetTest do
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.ProgramsFixtures

  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget

  describe "changeset/2" do
    test "requires name and target_date" do
      changeset = DeliveryTarget.changeset(%DeliveryTarget{}, %{})

      assert %{name: ["can't be blank"], target_date: ["can't be blank"]} =
               errors_on(changeset)
    end

    test "refuses a 256-codepoint name instead of raising on insert" do
      owner = user_fixture()
      at_limit = String.duplicate("界", 255)
      attrs = %{name: at_limit <> "界", target_date: ~D[2027-01-01]}
      changeset = DeliveryTarget.changeset(%DeliveryTarget{owner_id: owner.id}, attrs)

      assert %{name: ["should be at most 255 character(s)"]} = errors_on(changeset)
      assert {:error, _changeset} = Repo.insert(changeset)

      assert {:ok, %DeliveryTarget{name: ^at_limit}} =
               %DeliveryTarget{owner_id: owner.id}
               |> DeliveryTarget.changeset(%{attrs | name: at_limit})
               |> Repo.insert()
    end

    test "refuses a target_date before year 1 instead of raising on insert" do
      owner = user_fixture()
      attrs = %{name: "Ancient", target_date: "-5000-01-01"}
      changeset = DeliveryTarget.changeset(%DeliveryTarget{owner_id: owner.id}, attrs)

      assert %{target_date: ["is invalid"]} = errors_on(changeset)
      assert {:error, _changeset} = Repo.insert(changeset)
    end

    test "rejects blank name" do
      changeset =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{name: "", target_date: ~D[2026-09-30]})

      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "requires target_date when only a name is given" do
      changeset = DeliveryTarget.changeset(%DeliveryTarget{}, %{name: "Q3 launch"})

      assert %{target_date: ["can't be blank"]} = errors_on(changeset)
    end

    test "accepts valid attributes without an owner" do
      changeset =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{
          name: "Q3 launch",
          target_date: ~D[2026-09-30]
        })

      assert changeset.valid?
    end

    test "accepts an optional description" do
      changeset =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{
          name: "Q3 launch",
          target_date: ~D[2026-09-30],
          description: "Ship the redesigned board"
        })

      assert changeset.valid?
      assert get_change(changeset, :description) == "Ship the redesigned board"
    end

    test "does not cast owner_id from params" do
      user = user_fixture()

      changeset =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{
          name: "Q3 launch",
          target_date: ~D[2026-09-30],
          owner_id: user.id
        })

      # owner_id is intentionally not castable — ownership is set server-side.
      assert get_change(changeset, :owner_id) == nil
    end

    test "changeset/2 ignores a program_id param" do
      user = user_fixture()
      program = program_fixture(user)
      other = program_fixture(user)

      fresh =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{
          name: "Q3 launch",
          target_date: ~D[2026-09-30],
          program_id: program.id
        })

      assert fresh.valid?
      assert get_change(fresh, :program_id) == nil

      member =
        DeliveryTarget.changeset(%DeliveryTarget{program_id: program.id}, %{
          "name" => "Q3 launch",
          "target_date" => "2026-09-30",
          "program_id" => other.id
        })

      # program_id is never cast; membership is set server-side only.
      assert get_change(member, :program_id) == nil
      assert apply_changes(member).program_id == program.id
    end

    test "does not cast archived_at from params" do
      changeset =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{
          name: "Q3 launch",
          target_date: ~D[2026-09-30],
          archived_at: DateTime.utc_now()
        })

      # Archiving goes through archive_changeset/2 and the archive_target/2
      # completeness gate — an ordinary edit must never set archived_at.
      assert get_change(changeset, :archived_at) == nil
    end
  end

  describe "archive_changeset/2" do
    test "sets archived_at" do
      now = DateTime.utc_now()
      changeset = DeliveryTarget.archive_changeset(%DeliveryTarget{}, %{archived_at: now})

      assert changeset.valid?
      assert get_change(changeset, :archived_at) == now
    end

    test "clears archived_at to nil" do
      archived = %DeliveryTarget{archived_at: DateTime.utc_now()}
      changeset = DeliveryTarget.archive_changeset(archived, %{archived_at: nil})

      assert changeset.valid?
      assert get_change(changeset, :archived_at) == nil
    end

    test "does not cast owner_id from params" do
      user = user_fixture()
      other = user_fixture()

      changeset =
        DeliveryTarget.archive_changeset(%DeliveryTarget{owner_id: user.id}, %{
          archived_at: DateTime.utc_now(),
          owner_id: other.id
        })

      # Archiving must never be a path to forging ownership.
      assert get_change(changeset, :owner_id) == nil
    end

    test "does not cast the editable fields" do
      changeset =
        DeliveryTarget.archive_changeset(%DeliveryTarget{name: "Original"}, %{
          archived_at: DateTime.utc_now(),
          name: "Renamed",
          target_date: ~D[2027-01-01],
          description: "smuggled"
        })

      assert get_change(changeset, :name) == nil
      assert get_change(changeset, :target_date) == nil
      assert get_change(changeset, :description) == nil
    end
  end

  describe "status_changeset/2" do
    @observed ~U[2026-06-09 00:00:00Z]

    test "casts only the watermark fields" do
      user = user_fixture()
      other = user_fixture()

      changeset =
        DeliveryTarget.status_changeset(%DeliveryTarget{owner_id: user.id, name: "Original"}, %{
          last_notified_status: "at_risk",
          status_changed_at: @observed,
          name: "Renamed",
          owner_id: other.id,
          archived_at: DateTime.utc_now()
        })

      assert changeset.valid?
      assert get_change(changeset, :last_notified_status) == "at_risk"
      assert get_change(changeset, :status_changed_at) == @observed
      assert get_change(changeset, :name) == nil
      assert get_change(changeset, :owner_id) == nil
      assert get_change(changeset, :archived_at) == nil
    end

    test "casts the zone and the target date a status was worked out with" do
      changeset =
        DeliveryTarget.status_changeset(%DeliveryTarget{}, %{
          last_notified_status: "at_risk",
          status_changed_at: @observed,
          status_time_zone: "Asia/Tokyo",
          status_target_date: ~D[2026-07-21]
        })

      assert changeset.valid?
      assert get_change(changeset, :status_time_zone) == "Asia/Tokyo"
      assert get_change(changeset, :status_target_date) == ~D[2026-07-21]
    end

    test "only the status changeset casts the zone and the target date" do
      attrs = %{
        name: "Q3 launch",
        target_date: ~D[2026-09-30],
        status_time_zone: "Asia/Tokyo",
        status_target_date: ~D[2026-07-21]
      }

      form = DeliveryTarget.changeset(%DeliveryTarget{}, attrs)
      archive = DeliveryTarget.archive_changeset(%DeliveryTarget{}, attrs)

      assert Map.keys(form.changes) == [:name, :target_date]
      assert archive.changes == %{}
    end

    test "requires both fields and a known status" do
      assert %{last_notified_status: ["can't be blank"], status_changed_at: ["can't be blank"]} =
               %DeliveryTarget{} |> DeliveryTarget.status_changeset(%{}) |> errors_on()

      assert %{last_notified_status: ["is invalid"]} =
               %DeliveryTarget{}
               |> DeliveryTarget.status_changeset(%{
                 last_notified_status: "late",
                 status_changed_at: @observed
               })
               |> errors_on()
    end

    test "the form changeset never casts the watermark fields" do
      changeset =
        DeliveryTarget.changeset(%DeliveryTarget{}, %{
          name: "Q3 launch",
          target_date: ~D[2026-09-30],
          last_notified_status: "missed",
          status_changed_at: @observed
        })

      assert get_change(changeset, :last_notified_status) == nil
      assert get_change(changeset, :status_changed_at) == nil
    end

    test "the archive changeset never casts the watermark fields" do
      changeset =
        DeliveryTarget.archive_changeset(%DeliveryTarget{}, %{
          archived_at: DateTime.utc_now(),
          last_notified_status: "missed",
          status_changed_at: @observed
        })

      assert get_change(changeset, :last_notified_status) == nil
      assert get_change(changeset, :status_changed_at) == nil
    end
  end

  describe "database constraints" do
    test "can insert a target with an owner set on the struct" do
      user = user_fixture()

      {:ok, target} =
        %DeliveryTarget{owner_id: user.id}
        |> DeliveryTarget.changeset(%{name: "hello", target_date: ~D[2026-09-30]})
        |> Repo.insert()

      assert target.id
      assert target.owner_id == user.id
    end

    test "owner_id becomes nil when the owner user is deleted" do
      user = user_fixture()

      {:ok, target} =
        %DeliveryTarget{owner_id: user.id}
        |> DeliveryTarget.changeset(%{name: "hi", target_date: ~D[2026-09-30]})
        |> Repo.insert()

      Repo.delete!(user)

      reloaded = Repo.get!(DeliveryTarget, target.id)
      assert reloaded.owner_id == nil
    end
  end

  describe "associations" do
    test "belongs_to :owner is preloadable" do
      user = user_fixture()

      {:ok, target} =
        %DeliveryTarget{owner_id: user.id}
        |> DeliveryTarget.changeset(%{name: "t", target_date: ~D[2026-09-30]})
        |> Repo.insert()

      reloaded = DeliveryTarget |> Repo.get!(target.id) |> Repo.preload(:owner)

      assert reloaded.owner.id == user.id
    end

    test "belongs_to :program is preloadable" do
      user = user_fixture()
      program = program_fixture(user)

      {:ok, target} =
        %DeliveryTarget{owner_id: user.id, program_id: program.id}
        |> DeliveryTarget.changeset(%{name: "t", target_date: ~D[2026-09-30]})
        |> Repo.insert()

      reloaded = DeliveryTarget |> Repo.get!(target.id) |> Repo.preload(:program)

      assert reloaded.program.id == program.id
    end
  end
end
