defmodule Kanban.Programs.ProgramTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures

  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget

  @valid %{name: "Spring release", target_date: ~D[2027-03-31]}
  @observed ~U[2026-06-09 00:00:00Z]

  describe "changeset/2" do
    test "changeset requires name and target_date" do
      assert %{name: ["can't be blank"], target_date: ["can't be blank"]} =
               errors_on(Program.changeset(%Program{}, %{}))

      changeset = Program.changeset(%Program{}, @valid)

      assert changeset.valid?
      assert get_change(changeset, :name) == "Spring release"
      assert get_change(changeset, :target_date) == ~D[2027-03-31]
    end

    test "refuses a target_date before year 1 instead of raising on insert" do
      owner = user_fixture()

      for date <- ["-5000-01-01", "-0001-01-01", "0000-12-31"] do
        changeset = Program.changeset(%Program{owner_id: owner.id}, %{@valid | target_date: date})

        assert %{target_date: ["is invalid"]} = errors_on(changeset)
        assert {:error, _changeset} = Repo.insert(changeset)
      end

      assert Program.changeset(%Program{}, %{@valid | target_date: "0001-01-01"}).valid?
    end

    test "rejects a name made only of variation selectors" do
      changeset = Program.changeset(%Program{}, %{@valid | name: "\uFE0F\uFE0F"})

      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "rejects a name that is only whitespace" do
      changeset = Program.changeset(%Program{}, %{@valid | name: "   "})

      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "rejects a name made only of zero-width spaces" do
      changeset = Program.changeset(%Program{}, %{@valid | name: "​​"})

      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "rejects a name longer than the 255-character column" do
      assert Program.changeset(%Program{}, %{@valid | name: String.duplicate("é", 255)}).valid?

      for name <- [String.duplicate("b", 256), String.duplicate("x", 255) <> " "] do
        changeset = Program.changeset(%Program{}, %{@valid | name: name})

        assert %{name: ["should be at most 255 character(s)"]} = errors_on(changeset)
      end
    end

    test "rejects a description carrying a NUL byte" do
      changeset = Program.changeset(%Program{}, Map.put(@valid, :description, "a\0b"))

      refute changeset.valid?
      assert %{description: [_ | _]} = errors_on(changeset)
    end

    test "accepts an optional description" do
      changeset = Program.changeset(%Program{}, Map.put(@valid, :description, "Three targets"))

      assert changeset.valid?
      assert get_change(changeset, :description) == "Three targets"
    end

    test "changeset never casts owner_id, last_notified_status or status_changed_at" do
      user = user_fixture()

      changeset =
        Program.changeset(
          %Program{},
          Map.merge(@valid, %{
            owner_id: user.id,
            last_notified_status: "missed",
            status_changed_at: @observed,
            archived_at: DateTime.utc_now()
          })
        )

      assert changeset.valid?
      assert get_change(changeset, :owner_id) == nil
      assert get_change(changeset, :last_notified_status) == nil
      assert get_change(changeset, :status_changed_at) == nil
      assert get_change(changeset, :archived_at) == nil
    end
  end

  describe "archive_changeset/2" do
    test "sets archived_at" do
      now = DateTime.utc_now()
      changeset = Program.archive_changeset(%Program{}, %{archived_at: now})

      assert changeset.valid?
      assert get_change(changeset, :archived_at) == now
    end

    test "clears archived_at when given nil" do
      changeset =
        Program.archive_changeset(%Program{archived_at: DateTime.utc_now()}, %{archived_at: nil})

      assert changeset.valid?
      assert Map.has_key?(changeset.changes, :archived_at)
      assert get_change(changeset, :archived_at) == nil
    end

    test "casts only archived_at" do
      user = user_fixture()

      changeset =
        Program.archive_changeset(%Program{}, %{
          archived_at: DateTime.utc_now(),
          name: "Renamed",
          owner_id: user.id,
          last_notified_status: "missed"
        })

      assert Map.keys(changeset.changes) == [:archived_at]
    end
  end

  describe "status_changeset/2" do
    test "status_changeset validates the four statuses" do
      for status <- ~w(on_track at_risk missed complete) do
        changeset =
          Program.status_changeset(%Program{}, %{
            last_notified_status: status,
            status_changed_at: @observed
          })

        assert changeset.valid?, "expected #{status} to be valid"
      end

      assert %{last_notified_status: ["is invalid"]} =
               errors_on(
                 Program.status_changeset(%Program{}, %{
                   last_notified_status: "late",
                   status_changed_at: @observed
                 })
               )
    end

    test "requires both watermark fields" do
      assert %{last_notified_status: ["can't be blank"], status_changed_at: ["can't be blank"]} =
               errors_on(Program.status_changeset(%Program{}, %{}))
    end

    test "casts only the watermark fields" do
      changeset =
        Program.status_changeset(%Program{}, %{
          last_notified_status: "at_risk",
          status_changed_at: @observed,
          status_time_zone: "Asia/Tokyo",
          status_target_date: ~D[2026-07-21],
          name: "Renamed",
          archived_at: DateTime.utc_now()
        })

      assert changeset.changes |> Map.keys() |> Enum.sort() ==
               [:last_notified_status, :status_changed_at, :status_target_date, :status_time_zone]
    end

    test "only the status changeset casts the zone and the target date" do
      attrs =
        Map.merge(@valid, %{status_time_zone: "Asia/Tokyo", status_target_date: ~D[2026-07-21]})

      form = Program.changeset(%Program{}, attrs)
      archive = Program.archive_changeset(%Program{}, attrs)

      refute Map.has_key?(form.changes, :status_time_zone)
      refute Map.has_key?(form.changes, :status_target_date)
      assert archive.changes == %{}
    end
  end

  describe "database constraints" do
    test "inserts a program with an owner set on the struct" do
      user = user_fixture()
      program = program_fixture(user, %{description: "All of Q1"})

      reloaded = Program |> Repo.get!(program.id) |> Repo.preload(:owner)

      assert reloaded.owner.id == user.id
      assert reloaded.description == "All of Q1"
    end

    test "owner_id becomes nil when the owner user is deleted" do
      user = user_fixture()
      program = program_fixture(user)

      Repo.delete!(user)

      assert Repo.get!(Program, program.id).owner_id == nil
    end

    test "deleting a program nilifies its targets' program_id" do
      user = user_fixture()
      program = program_fixture(user)

      target =
        user
        |> delivery_target_fixture()
        |> Ecto.Changeset.change(program_id: program.id)
        |> Repo.update!()

      assert Repo.get!(DeliveryTarget, target.id).program_id == program.id

      Repo.delete!(program)

      reloaded = Repo.get!(DeliveryTarget, target.id)
      assert reloaded.program_id == nil
    end

    test "delivery_targets.program_id is nullable, indexed and nilifies on delete" do
      assert column_nullable?("delivery_targets", "program_id")
      assert fk_on_delete("delivery_targets", "program_id", "programs") == "n"
      assert indexed?("delivery_targets", "delivery_targets_program_id_index")
    end

    test "programs.owner_id is nullable, indexed and nilifies on user delete" do
      assert column_nullable?("programs", "owner_id")
      assert fk_on_delete("programs", "owner_id", "users") == "n"
      assert indexed?("programs", "programs_owner_id_index")
    end
  end

  defp column_nullable?(table, column) do
    %{rows: [[nullable]]} =
      Repo.query!(
        "SELECT is_nullable FROM information_schema.columns WHERE table_name = $1 AND column_name = $2",
        [table, column]
      )

    nullable == "YES"
  end

  # confdeltype is "n" for ON DELETE SET NULL, "c" for CASCADE.
  defp fk_on_delete(table, column, referenced) do
    %{rows: [[deltype]]} =
      Repo.query!(
        """
        SELECT c.confdeltype
        FROM pg_constraint c
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey)
        WHERE c.contype = 'f'
          AND c.conrelid = $1::text::regclass
          AND c.confrelid = $2::text::regclass
          AND a.attname = $3
        """,
        [table, referenced, column]
      )

    deltype
  end

  defp indexed?(table, index) do
    %{num_rows: rows} =
      Repo.query!("SELECT 1 FROM pg_indexes WHERE tablename = $1 AND indexname = $2", [
        table,
        index
      ])

    rows == 1
  end
end
