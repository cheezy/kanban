defmodule Kanban.LegalHolds.LegalHoldTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.LegalHolds.LegalHold

  defp new_hold, do: %LegalHold{organization_id: 1, placed_by_id: 1}

  defp changeset(attrs),
    do: LegalHold.create_changeset(new_hold(), valid_legal_hold_attributes(attrs))

  describe "create_changeset/3" do
    test "requires a matter name of at most 120 characters and a reason of at most 2,000" do
      assert changeset(%{
               matter_name: String.duplicate("m", 120),
               reason: String.duplicate("r", 2_000)
             }).valid?

      # Counted in characters, as the varchar column counts them
      assert changeset(%{matter_name: String.duplicate("é", 120)}).valid?

      assert %{matter_name: ["should be at most 120 character(s)"]} =
               errors_on(changeset(%{matter_name: String.duplicate("m", 121)}))

      assert %{reason: ["should be at most 2000 character(s)"]} =
               errors_on(changeset(%{reason: String.duplicate("r", 2_001)}))

      errors = errors_on(LegalHold.create_changeset(new_hold(), %{}))

      for field <- [:matter_name, :reason, :scope_type, :scope_id] do
        assert errors[field] == ["can't be blank"]
      end

      assert %{matter_name: ["can't be blank"]} = errors_on(changeset(%{matter_name: "  ​ "}))

      assert %{matter_name: ["contains characters that are not allowed"]} =
               errors_on(changeset(%{matter_name: "bad\0name"}))
    end

    test "sets placed_at to now, truncated to the second, and never casts the fixed or set-later columns" do
      now = ~U[2026-12-09 10:11:12.345678Z]

      changeset =
        LegalHold.create_changeset(
          new_hold(),
          valid_legal_hold_attributes(%{
            organization_id: 99,
            placed_by_id: 99,
            placed_at: ~U[2020-01-01 00:00:00Z],
            released_at: ~U[2026-12-09 00:00:00Z]
          }),
          now
        )

      assert get_change(changeset, :placed_at) == ~U[2026-12-09 10:11:12Z]
      assert get_field(changeset, :organization_id) == 1
      assert get_field(changeset, :placed_by_id) == 1
      assert get_field(changeset, :released_at) == nil
    end

    test "allows the audit pause only for an Organization scope" do
      assert changeset(%{scope_type: :organization, pauses_audit_retention: true}).valid?
      refute get_field(changeset(%{}), :pauses_audit_retention)

      for scope_type <- [:workspace, :board] do
        assert changeset(%{scope_type: scope_type}).valid?

        assert %{pauses_audit_retention: ["is only allowed for an Organization hold"]} =
                 errors_on(changeset(%{scope_type: scope_type, pauses_audit_retention: true}))
      end

      assert %{scope_type: ["is invalid"]} = errors_on(changeset(%{scope_type: "team"}))
    end

    test "stores the reason encrypted and redacts it from inspect" do
      user = user_fixture()
      organization = organization_fixture()
      reason = "Privileged: counsel asked us to keep the payroll boards."

      hold = legal_hold_fixture(organization, user, %{reason: reason})

      %{rows: [[stored]]} = Repo.query!("SELECT reason FROM legal_holds WHERE id = $1", [hold.id])
      assert is_binary(stored)
      refute stored == reason
      refute String.contains?(stored, "payroll")

      assert Repo.get!(LegalHold, hold.id).reason == reason
      assert :redact_fields |> LegalHold.__schema__() |> Enum.sort() == [:matter_name, :reason]

      refute inspect(hold) =~ "payroll"

      refute inspect(
               LegalHold.create_changeset(
                 new_hold(),
                 valid_legal_hold_attributes(%{reason: reason})
               )
             ) =~
               "payroll"
    end

    test "maps the Organization foreign key to a changeset error" do
      user = user_fixture()

      assert {:error, changeset} =
               %LegalHold{organization_id: -1, placed_by_id: user.id}
               |> LegalHold.create_changeset(valid_legal_hold_attributes())
               |> Repo.insert()

      assert %{organization_id: ["does not exist"]} = errors_on(changeset)
    end
  end
end
