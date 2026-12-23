defmodule Kanban.Accounts.AdminManagementTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.SCIMFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts
  alias Kanban.Accounts.AdminManagement
  alias Kanban.Accounts.User
  alias Kanban.Accounts.UserTelemetry
  alias Kanban.Accounts.UserToken
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Devices.Revocation
  alias Kanban.SCIM.Lifecycle
  alias Kanban.SCIM.UserLink
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Workspace
  alias Kanban.Workspaces.WorkspaceMember

  # disable_user/2 requires the actor to be a *different* enabled admin, who then
  # remains enabled — so the API can never leave the system with only one enabled
  # admin. That is the guard working, but it means the states below (a lone
  # enabled admin, no enabled admin at all) have to be built directly.
  defp disable_directly(user) do
    user
    |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  describe "last_admin?/1" do
    test "is true for the only enabled admin, and false once another exists" do
      admin = admin_fixture()

      from(u in User, where: u.type == :admin and u.id != ^admin.id)
      |> Repo.update_all(set: [disabled_at: DateTime.utc_now(:second)])

      assert AdminManagement.last_admin?(admin)

      admin_fixture()
      refute AdminManagement.last_admin?(admin)
    end

    test "is false for a user who is not an admin" do
      refute AdminManagement.last_admin?(user_fixture())
    end
  end

  describe "list_users/0" do
    test "returns all users" do
      user_one = user_fixture()
      user_two = user_fixture()

      ids = Enum.map(Accounts.list_users(), & &1.id)

      assert user_one.id in ids
      assert user_two.id in ids
    end

    test "returns users in a stable order by email" do
      charlie = user_fixture(%{email: "charlie@example.com"})
      alice = user_fixture(%{email: "alice@example.com"})
      bob = user_fixture(%{email: "bob@example.com"})

      emails = Enum.map(Accounts.list_users(), & &1.email)

      assert emails == Enum.sort(emails)
      assert [alice.email, bob.email, charlie.email] == emails
    end

    test "includes disabled users" do
      user = user_fixture()
      {:ok, _disabled} = Accounts.disable_user(user, admin_fixture())

      assert user.id in Enum.map(Accounts.list_users(), & &1.id)
    end
  end

  describe "disable_user/2" do
    test "sets disabled_at to the current UTC time and returns {:ok, user}" do
      user = user_fixture()
      assert user.disabled_at == nil

      assert {:ok, %User{disabled_at: %DateTime{} = disabled_at}} =
               Accounts.disable_user(user, admin_fixture())

      assert DateTime.diff(DateTime.utc_now(), disabled_at) <= 1
    end

    test "returns {:error, :unauthorized} when the acting user is not an admin" do
      user = user_fixture()
      acting_user = user_fixture()

      assert {:error, :unauthorized} = Accounts.disable_user(user, acting_user)
      assert Accounts.get_user!(user.id).disabled_at == nil
    end

    test "returns {:error, :unauthorized} when the acting admin is disabled" do
      user = user_fixture()
      acting_admin = disable_directly(admin_fixture())

      assert {:error, :unauthorized} = Accounts.disable_user(user, acting_admin)
      assert Accounts.get_user!(user.id).disabled_at == nil
    end

    # This is the lockout vector the guard exists for: a lone admin disabling
    # themselves would leave nobody able to sign in and re-enable anyone.
    test "returns {:error, :cannot_disable_self} when the target is the acting user" do
      admin = admin_fixture()

      assert {:error, :cannot_disable_self} = Accounts.disable_user(admin, admin)
      assert Accounts.get_user!(admin.id).disabled_at == nil
    end

    test "returns {:error, :last_admin} when the target is the only enabled admin" do
      target_admin = admin_fixture()
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :last_admin} = Accounts.disable_user(target_admin, stale_acting_admin)
      assert Accounts.get_user!(target_admin.id).disabled_at == nil
    end

    test "allows disabling an admin when another enabled admin remains" do
      target_admin = admin_fixture()
      acting_admin = admin_fixture()

      assert {:ok, %User{disabled_at: %DateTime{}}} =
               Accounts.disable_user(target_admin, acting_admin)
    end

    test "checks the unauthorized guard before the self guard" do
      user = user_fixture()

      assert {:error, :unauthorized} = Accounts.disable_user(user, user)
    end

    test "persists disabled_at to the database" do
      user = user_fixture()
      {:ok, _} = Accounts.disable_user(user, admin_fixture())

      assert Accounts.get_user!(user.id).disabled_at != nil
    end

    test "truncates disabled_at to second precision" do
      user = user_fixture()

      assert {:ok, %User{disabled_at: disabled_at}} = Accounts.disable_user(user, admin_fixture())
      assert disabled_at.microsecond == {0, 0}
    end

    test "is idempotent when the user is already disabled" do
      user = user_fixture()

      assert {:ok, once} = Accounts.disable_user(user, admin_fixture())
      assert {:ok, twice} = Accounts.disable_user(once, admin_fixture())
      assert twice.disabled_at != nil
    end

    test "does not clear confirmed_at or change the user type" do
      admin = admin_fixture()

      assert {:ok, disabled} = Accounts.disable_user(admin, admin_fixture())
      assert disabled.confirmed_at == admin.confirmed_at
      assert disabled.type == :admin
    end
  end

  describe "enable_user/2" do
    test "clears disabled_at to nil and returns {:ok, user}" do
      user = user_fixture()
      {:ok, disabled} = Accounts.disable_user(user, admin_fixture())
      assert disabled.disabled_at != nil

      assert {:ok, %User{disabled_at: nil}} = Accounts.enable_user(disabled, admin_fixture())
    end

    test "persists nil to the database" do
      user = user_fixture()
      {:ok, disabled} = Accounts.disable_user(user, admin_fixture())
      {:ok, _} = Accounts.enable_user(disabled, admin_fixture())

      assert Accounts.get_user!(user.id).disabled_at == nil
    end

    test "is a no-op for an already-enabled user" do
      user = user_fixture()

      assert {:ok, %User{disabled_at: nil}} = Accounts.enable_user(user, admin_fixture())
    end

    test "returns {:error, :unauthorized} when the acting user is not an admin (D156)" do
      user = user_fixture()
      {:ok, disabled} = Accounts.disable_user(user, admin_fixture())
      acting_user = user_fixture()

      assert {:error, :unauthorized} = Accounts.enable_user(disabled, acting_user)
      assert Accounts.get_user!(user.id).disabled_at != nil
    end

    test "returns {:error, :unauthorized} when the acting admin is disabled (D156)" do
      user = user_fixture()
      {:ok, disabled} = Accounts.disable_user(user, admin_fixture())
      acting_admin = disable_directly(admin_fixture())

      assert {:error, :unauthorized} = Accounts.enable_user(disabled, acting_admin)
      assert Accounts.get_user!(user.id).disabled_at != nil
    end
  end

  describe "delete_user/2" do
    test "deletes the user and returns {:ok, user} when all guards pass" do
      user = user_fixture()
      admin = admin_fixture()

      assert {:ok, %User{}} = Accounts.delete_user(user, admin)
      assert Repo.get(User, user.id) == nil
    end

    test "returns {:error, :not_found} when the user was deleted a moment ago" do
      user = user_fixture()
      admin = admin_fixture()
      Repo.delete!(user)

      assert {:error, :not_found} = Accounts.delete_user(user, admin)
    end

    # The users_tokens FK is `on_delete: :delete_all`, so Postgres would cascade
    # these away regardless. This asserts the end state, not the explicit
    # Repo.delete_all — it passes with or without it.
    test "removes the user's tokens" do
      user = user_fixture()
      admin = admin_fixture()
      _ = Accounts.generate_user_session_token(user)
      _ = Accounts.generate_user_session_token(user)
      assert Repo.all_by(UserToken, user_id: user.id) != []

      assert {:ok, _} = Accounts.delete_user(user, admin)
      assert Repo.all_by(UserToken, user_id: user.id) == []
    end

    test "returns {:error, :unauthorized} when the acting user is not an admin" do
      user = user_fixture()
      acting_user = user_fixture()

      assert {:error, :unauthorized} = Accounts.delete_user(user, acting_user)
      assert Repo.get(User, user.id) != nil
    end

    test "returns {:error, :unauthorized} when the acting admin is disabled" do
      user = user_fixture()
      acting_admin = disable_directly(admin_fixture())

      assert {:error, :unauthorized} = Accounts.delete_user(user, acting_admin)
      assert Repo.get(User, user.id) != nil
    end

    test "returns {:error, :cannot_delete_self} when the target is the acting user" do
      admin = admin_fixture()

      assert {:error, :cannot_delete_self} = Accounts.delete_user(admin, admin)
      assert Repo.get(User, admin.id) != nil
    end

    test "returns {:error, :user_has_boards} when the user belongs to a board" do
      user = user_fixture()
      admin = admin_fixture()
      _board = board_fixture(user)

      assert {:error, :user_has_boards} = Accounts.delete_user(user, admin)
      assert Repo.get(User, user.id) != nil
    end

    # An enabled acting admin can never trip the last_admin guard — they would
    # themselves be a second enabled admin. The guard is reachable only through
    # a stale actor struct: one loaded before the acting admin was disabled, as
    # a live session would hold. The authorization guard reads the struct in
    # memory; last_admin? reads the database.
    test "returns {:error, :last_admin} when the target is the only enabled admin" do
      target_admin = admin_fixture()
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :last_admin} = Accounts.delete_user(target_admin, stale_acting_admin)
      assert Repo.get(User, target_admin.id) != nil
    end

    # Regression: a disabled admin must still be guarded. Deleting the last
    # admin row leaves nobody who can be promoted, even though that admin was
    # already unable to sign in.
    test "returns {:error, :last_admin} when the target is a disabled admin and no enabled admin remains" do
      target_admin = disable_directly(admin_fixture())
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :last_admin} = Accounts.delete_user(target_admin, stale_acting_admin)
      assert Repo.get(User, target_admin.id) != nil
    end

    test "allows deleting an admin when another enabled admin remains" do
      target_admin = admin_fixture()
      _other_admin = admin_fixture()
      acting_admin = admin_fixture()

      assert {:ok, _} = Accounts.delete_user(target_admin, acting_admin)
      assert Repo.get(User, target_admin.id) == nil
    end

    test "allows deleting a disabled admin when an enabled admin remains" do
      disabled_admin = disable_directly(admin_fixture())
      acting_admin = admin_fixture()

      assert {:ok, _} = Accounts.delete_user(disabled_admin, acting_admin)
      assert Repo.get(User, disabled_admin.id) == nil
    end

    test "checks the unauthorized guard before the self guard" do
      user = user_fixture()

      assert {:error, :unauthorized} = Accounts.delete_user(user, user)
    end

    test "checks the self guard before the has_boards guard" do
      admin = admin_fixture()
      _board = board_fixture(admin)

      assert {:error, :cannot_delete_self} = Accounts.delete_user(admin, admin)
    end

    test "checks the has_boards guard before the last_admin guard" do
      target_admin = admin_fixture()
      _board = board_fixture(target_admin)
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :user_has_boards} = Accounts.delete_user(target_admin, stale_acting_admin)
    end

    test "checks the last_admin guard before the personal workspace's boards" do
      target_admin = admin_fixture()
      _board = place_board_in_personal_workspace(target_admin)
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :last_admin} = Accounts.delete_user(target_admin, stale_acting_admin)
    end
  end

  describe "delete_user/2 and legal holds (W2881)" do
    test "delete_user/2 writes legal_hold_custodian_removed before the user row goes" do
      organization = organization_fixture()
      legal_hold_fixture(organization, user_fixture())
      user = user_fixture(%{name: "Ari Member"})
      organization_member_fixture(organization, user)
      admin = admin_fixture()
      observe_custodian_removals()

      assert {:ok, %User{}} = Accounts.delete_user(user, admin)

      # The audit row is written inside the deleting transaction; its
      # telemetry waits for the commit, when the user row is gone.
      user_id = user.id
      assert_received {:custodian_removed, ^user_id, false, false}
      refute Repo.get(User, user.id)

      assert [event] = custodian_removals()
      assert event.organization_id == organization.id
      assert event.actor_user_id == nil

      assert event.metadata == %{
               "organization_id" => organization.id,
               "removed_user_id" => user.id,
               "removed_user_name" => "Ari Member",
               "email" => user.email
             }
    end
  end

  # A board in `user`'s personal workspace with no board_users row for them.
  defp place_board_in_personal_workspace(user) do
    user |> Workspaces.get_personal_workspace() |> place_board_in_workspace()
  end

  defp personal_workspace_count do
    Workspace |> where([w], w.personal) |> Repo.aggregate(:count)
  end

  describe "delete_user/2 and the personal workspace" do
    test "deletes the user's empty personal workspace and its owner row in the same transaction" do
      user = user_fixture()
      admin = admin_fixture()
      workspace = personal_workspace_fixture(user)
      before = personal_workspace_count()

      assert {:ok, %User{}} = Accounts.delete_user(user, admin)
      assert personal_workspace_count() == before - 1
      assert Repo.get(Workspace, workspace.id) == nil
      refute WorkspaceMember |> where([m], m.workspace_id == ^workspace.id) |> Repo.exists?()
    end

    test "returns {:error, :personal_workspace_has_boards} and deletes nothing when a board sits in the user's personal workspace without a board_users row" do
      user = user_fixture()
      admin = admin_fixture()
      _ = Accounts.generate_user_session_token(user)
      board = place_board_in_personal_workspace(user)
      workspace = Workspaces.get_personal_workspace(user)

      refute Boards.user_has_boards?(user)

      assert {:error, :personal_workspace_has_boards} = Accounts.delete_user(user, admin)
      assert Repo.get(User, user.id)
      assert Repo.all_by(UserToken, user_id: user.id) != []
      assert Repo.get(Workspace, workspace.id)
      assert Workspaces.get_member_role(workspace, user) == :owner
      assert Repo.get!(Board, board.id).workspace_id == workspace.id
    end

    test "emits no legal_hold_custodian_removed telemetry when the personal workspace refuses" do
      organization = organization_fixture()
      legal_hold_fixture(organization, user_fixture())
      user = user_fixture()
      organization_member_fixture(organization, user)
      admin = admin_fixture()
      _board = place_board_in_personal_workspace(user)
      attach_telemetry([:kanban, :audit, :legal_hold_custodian_removed])

      assert {:error, :personal_workspace_has_boards} = Accounts.delete_user(user, admin)

      refute_received {:telemetry_event, [:kanban, :audit, :legal_hold_custodian_removed], _, _}
      assert custodian_removals() == []

      # Once the board is gone the deletion commits, and its event is emitted.
      workspace = Workspaces.get_personal_workspace(user)
      from(b in Board, where: b.workspace_id == ^workspace.id) |> Repo.delete_all()

      assert {:ok, %User{}} = Accounts.delete_user(user, admin)
      assert_received {:telemetry_event, [:kanban, :audit, :legal_hold_custodian_removed], _, _}
    end

    test "emits no deletion telemetry when the personal workspace refuses" do
      user = user_fixture()
      admin = admin_fixture()
      _board = place_board_in_personal_workspace(user)
      attach_telemetry([[:kanban, :user, :deleted]])

      assert {:error, :personal_workspace_has_boards} = Accounts.delete_user(user, admin)
      refute_received {:telemetry_event, [:kanban, :user, :deleted], _, _}
    end

    test "still succeeds for a user who has no personal workspace at all" do
      user = remove_personal_workspace(user_fixture())
      admin = admin_fixture()

      assert {:ok, %User{}} = Accounts.delete_user(user, admin)
      assert Repo.get(User, user.id) == nil
    end

    test "deletes only the user's own personal workspace, never an org workspace they belong to" do
      admin = admin_fixture()
      organization = organization_fixture()
      user = user_fixture()
      organization_member_fixture(organization, user, :member)
      org_workspace = org_workspace_fixture(organization)
      workspace_member_fixture(org_workspace, user, :guest)
      other = user_fixture()
      others = personal_workspace_fixture(other)

      assert {:ok, _} = Accounts.delete_user(user, admin)
      assert Repo.get(Workspace, org_workspace.id)
      assert Repo.get(Workspace, others.id)
      refute WorkspaceMember |> where([m], m.user_id == ^user.id) |> Repo.exists?()
    end

    test "keeps the existing refusals, none of which touches the personal workspace" do
      admin = admin_fixture()
      owner = user_fixture()
      _board = board_fixture(owner)
      owner_workspace = Workspaces.get_personal_workspace(owner)

      assert {:error, :unauthorized} = Accounts.delete_user(owner, user_fixture())
      assert {:error, :cannot_delete_self} = Accounts.delete_user(admin, admin)
      assert {:error, :user_has_boards} = Accounts.delete_user(owner, admin)

      assert Repo.get(Workspace, owner_workspace.id)
      assert Workspaces.get_personal_workspace(admin)
    end

    test "keeps the target's empty personal workspace when the last_admin guard refuses" do
      target_admin = admin_fixture()
      workspace = Workspaces.get_personal_workspace(target_admin)
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :last_admin} = Accounts.delete_user(target_admin, stale_acting_admin)
      assert Repo.get(Workspace, workspace.id)
      assert Workspaces.get_member_role(workspace, target_admin) == :owner
    end
  end

  describe "the last enabled org-admin of an Organization" do
    setup do
      organization = organization_fixture()
      org_admin = user_fixture()
      organization_member_fixture(organization, org_admin, :org_admin)
      organization_member_fixture(organization, user_fixture(), :member)

      %{organization: organization, org_admin: org_admin, admin: admin_fixture()}
    end

    test "can be neither disabled nor deleted while the Organization has members", %{
      org_admin: org_admin,
      admin: admin
    } do
      assert {:error, :last_org_admin} = Accounts.disable_user(org_admin, admin)
      assert Repo.get!(User, org_admin.id).disabled_at == nil

      assert {:error, :last_org_admin} = Accounts.delete_user(org_admin, admin)
      assert Repo.get(User, org_admin.id)
    end

    test "a disabled second org-admin does not count", %{
      organization: organization,
      org_admin: org_admin,
      admin: admin
    } do
      second = user_fixture()
      organization_member_fixture(organization, second, :org_admin)
      assert {:ok, _} = Accounts.disable_user(second, admin)

      assert {:error, :last_org_admin} = Accounts.disable_user(org_admin, admin)
      assert {:error, :last_org_admin} = Accounts.delete_user(org_admin, admin)
    end

    test "can go once another enabled org-admin remains", %{
      organization: organization,
      org_admin: org_admin,
      admin: admin
    } do
      organization_member_fixture(organization, user_fixture(), :org_admin)

      assert {:ok, %User{disabled_at: %DateTime{}}} = Accounts.disable_user(org_admin, admin)
      assert {:ok, _deleted} = Accounts.delete_user(org_admin, admin)
    end

    test "can go when they are the Organization's only member" do
      organization = organization_fixture()
      lone = user_fixture()
      organization_member_fixture(organization, lone, :org_admin)

      assert {:ok, _} = Accounts.disable_user(lone, admin_fixture())
    end

    test "an already-disabled org-admin can still be deleted", %{
      organization: organization,
      org_admin: org_admin,
      admin: admin
    } do
      disabled = user_fixture()
      organization_member_fixture(organization, disabled, :org_admin)
      disable_directly(disabled)

      assert {:ok, _deleted} = Accounts.delete_user(disabled, admin)
      assert Repo.get(User, org_admin.id)
    end

    test "a refused delete records user_delete_refused with last_org_admin", %{
      org_admin: org_admin,
      admin: admin
    } do
      assert {:error, :last_org_admin} = Accounts.delete_user(org_admin, admin)

      assert [event] = AuditLog.list_events(action: :user_delete_refused)
      assert event.metadata["reason"] == "last_org_admin"
      assert event.metadata["member_user_id"] == org_admin.id
    end
  end

  describe "disabled_at is not settable through user-facing changesets" do
    test "registration_changeset ignores disabled_at" do
      attrs = valid_user_attributes(%{disabled_at: DateTime.utc_now(:second)})
      {:ok, user} = Accounts.register_user(attrs)

      assert user.disabled_at == nil
    end

    test "email_changeset ignores disabled_at" do
      user = user_fixture()
      now = DateTime.utc_now(:second)

      changeset =
        User.email_changeset(user, %{email: unique_user_email(), disabled_at: now})

      refute Map.has_key?(changeset.changes, :disabled_at)
    end

    test "name_changeset ignores disabled_at" do
      user = user_fixture()
      now = DateTime.utc_now(:second)

      changeset = User.name_changeset(user, %{name: "New Name", disabled_at: now})

      refute Map.has_key?(changeset.changes, :disabled_at)
    end

    test "password_changeset ignores disabled_at" do
      user = user_fixture()
      now = DateTime.utc_now(:second)

      changeset =
        User.password_changeset(user, %{
          password: valid_user_password(),
          disabled_at: now
        })

      refute Map.has_key?(changeset.changes, :disabled_at)
    end
  end

  describe "user administration telemetry" do
    @admin_events [
      [:kanban, :user, :disabled],
      [:kanban, :user, :enabled],
      [:kanban, :user, :deleted]
    ]

    test "disable_user emits disabled" do
      user = user_fixture()
      admin = admin_fixture()
      attach_telemetry(@admin_events)

      assert {:ok, disabled} = Accounts.disable_user(user, admin)

      assert_received {:telemetry_event, [:kanban, :user, :disabled], %{count: 1}, metadata}
      assert metadata == %{user_id: user.id, actor_user_id: admin.id}

      assert {:ok, _again} = Accounts.disable_user(disabled, admin)
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "a refused disable emits nothing" do
      user = user_fixture()
      admin = admin_fixture()
      attach_telemetry(@admin_events)

      assert {:error, :unauthorized} = Accounts.disable_user(user, user_fixture())
      assert {:error, :cannot_disable_self} = Accounts.disable_user(admin, admin)
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "enable_user emits enabled with the administrator as actor" do
      user = user_fixture()
      admin = admin_fixture()
      {:ok, disabled} = Accounts.disable_user(user, admin)
      attach_telemetry(@admin_events)

      assert {:ok, enabled} = Accounts.enable_user(disabled, admin)

      assert_received {:telemetry_event, [:kanban, :user, :enabled], %{count: 1}, metadata}
      assert metadata == %{user_id: user.id, actor_user_id: admin.id}

      assert {:ok, _still_enabled} = Accounts.enable_user(enabled, admin)
      assert {:error, :unauthorized} = Accounts.enable_user(disabled, user_fixture())
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "delete_user emits deleted with the deleted user's id" do
      user = user_fixture()
      admin = admin_fixture()
      attach_telemetry(@admin_events)

      assert {:ok, _deleted} = Accounts.delete_user(user, admin)

      assert_received {:telemetry_event, [:kanban, :user, :deleted], %{count: 1}, metadata}
      assert metadata == %{user_id: user.id, actor_user_id: admin.id}
    end

    test "a refused delete emits nothing" do
      user = user_fixture()
      admin = admin_fixture()
      _board = board_fixture(user)
      attach_telemetry(@admin_events)

      assert {:error, :user_has_boards} = Accounts.delete_user(user, admin)
      assert {:error, :cannot_delete_self} = Accounts.delete_user(admin, admin)
      assert {:error, :unauthorized} = Accounts.delete_user(admin, user_fixture())
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end
  end

  describe "delete_user/2 audit events" do
    defp refusals do
      AuditLog.list_events(action: :user_delete_refused)
    end

    defp deletions do
      AuditLog.list_events(action: :user_deleted)
    end

    # One refusal row naming `reason`, the actor and the target, and no deletion.
    defp assert_refusal_recorded(reason, actor, target) do
      assert [event] = refusals()
      assert event.actor_user_id == actor.id
      assert event.metadata["user_id"] == actor.id
      assert event.metadata["member_user_id"] == target.id
      assert event.metadata["reason"] == Atom.to_string(reason)
      assert deletions() == []
    end

    test "a successful delete records a user_deleted audit event" do
      user = user_fixture()
      admin = admin_fixture()

      assert {:ok, _deleted} = Accounts.delete_user(user, admin)

      assert [event] = deletions()
      assert event.actor_user_id == admin.id
      assert event.metadata["user_id"] == admin.id
      assert event.metadata["member_user_id"] == user.id
      assert refusals() == []
    end

    test "refusing an actor who is not an admin records user_delete_refused" do
      user = user_fixture()
      acting_user = user_fixture()

      assert {:error, :unauthorized} = Accounts.delete_user(user, acting_user)
      assert_refusal_recorded(:unauthorized, acting_user, user)
    end

    test "refusing a disabled admin records user_delete_refused" do
      user = user_fixture()
      acting_admin = disable_directly(admin_fixture())

      assert {:error, :unauthorized} = Accounts.delete_user(user, acting_admin)
      assert_refusal_recorded(:unauthorized, acting_admin, user)
    end

    test "refusing a self-delete records user_delete_refused" do
      admin = admin_fixture()

      assert {:error, :cannot_delete_self} = Accounts.delete_user(admin, admin)
      assert_refusal_recorded(:cannot_delete_self, admin, admin)
    end

    test "refusing a user who belongs to a board records user_delete_refused" do
      user = user_fixture()
      admin = admin_fixture()
      _board = board_fixture(user)

      assert {:error, :user_has_boards} = Accounts.delete_user(user, admin)
      assert_refusal_recorded(:user_has_boards, admin, user)
    end

    test "refusing the last admin records user_delete_refused" do
      target_admin = admin_fixture()
      stale_acting_admin = admin_fixture()
      _ = disable_directly(stale_acting_admin)

      assert {:error, :last_admin} = Accounts.delete_user(target_admin, stale_acting_admin)
      assert_refusal_recorded(:last_admin, stale_acting_admin, target_admin)
    end

    test "a refusal inside the transaction is still audited" do
      user = user_fixture()
      admin = admin_fixture()
      _board = place_board_in_personal_workspace(user)

      assert {:error, :personal_workspace_has_boards} = Accounts.delete_user(user, admin)
      assert Repo.get(User, user.id)
      assert_refusal_recorded(:personal_workspace_has_boards, admin, user)
    end

    test "the audit metadata holds ids only" do
      user = user_fixture(%{name: "Audit Target Person"})
      boarded = user_fixture(%{name: "Audit Boarded Person"})
      _board = board_fixture(boarded)
      admin = admin_fixture()

      assert {:ok, _deleted} = Accounts.delete_user(user, admin)
      assert {:error, :user_has_boards} = Accounts.delete_user(boarded, admin)

      assert [deleted] = deletions()
      assert deleted.metadata |> Map.keys() |> Enum.sort() == ["member_user_id", "user_id"]

      assert [refused] = refusals()

      assert refused.metadata |> Map.keys() |> Enum.sort() ==
               ["member_user_id", "reason", "user_id"]

      for {event, target} <- [{deleted, user}, {refused, boarded}] do
        stored = Jason.encode!(event.metadata)
        refute stored =~ target.email
        refute stored =~ target.name
      end
    end

    test "an audit write failure never turns a successful delete into an error" do
      user = user_fixture()
      admin = admin_fixture()

      Repo.transact(fn ->
        # Poison the transaction so the audit insert cannot succeed.
        assert {:error, _} = Repo.query("SELECT 1 / 0")

        log =
          capture_log([level: :error], fn ->
            assert {:ok, ^user} = UserTelemetry.deleted({:ok, user}, user, admin)
          end)

        assert log =~ "security_audit_persist_failed"
        {:error, :done}
      end)

      assert deletions() == []
    end

    test "a changeset error passes through and records nothing" do
      user = user_fixture()
      admin = admin_fixture()
      result = {:error, Ecto.Changeset.change(user)}

      assert UserTelemetry.deleted(result, user, admin) == result
      assert deletions() == []
      assert refusals() == []
    end

    test "a deleted user's own earlier audit rows survive with no actor link" do
      user = user_fixture()
      admin = admin_fixture()
      :ok = AuditLog.event(:two_factor_enabled, user_id: user.id)

      assert {:ok, _deleted} = Accounts.delete_user(user, admin)

      assert [event] = AuditLog.list_events(action: :two_factor_enabled)
      assert event.actor_user_id == nil
      assert event.actor_user == nil
      assert event.metadata["user_id"] == user.id
    end
  end

  describe "deprovision_from_organization/2 and reactivate_in_organization/2 (W2247)" do
    setup do
      organization = organization_fixture()
      user = user_fixture()
      organization_member_fixture(organization, user)
      %{organization: organization, user: user}
    end

    defp manage(user, organization) do
      {:ok, user} = user |> User.managed_by_changeset(organization.id) |> Repo.update()
      user
    end

    test "a managed account is disabled with its sessions deleted, once", ctx do
      user = manage(ctx.user, ctx.organization)
      session = Accounts.generate_user_session_token(user)

      assert {:ok, %{disabled: true, membership: %{}, session_tokens: [%{token: ^session}]}} =
               Accounts.deprovision_from_organization(user, ctx.organization.id)

      assert Repo.reload(user).disabled_at
      refute Accounts.get_user_by_session_token(session)

      mark_deprovisioned(user, ctx.organization)

      assert {:ok, %{membership: nil, session_tokens: [], api_tokens_revoked: 0}} =
               Accounts.deprovision_from_organization(user, ctx.organization.id)
    end

    test "an unmanaged account keeps its sessions and stays enabled", ctx do
      session = Accounts.generate_user_session_token(ctx.user)

      assert {:ok, %{disabled: false, session_tokens: [%{token: ^session}]}} =
               Accounts.deprovision_from_organization(ctx.user, ctx.organization.id)

      assert is_nil(Repo.reload(ctx.user).disabled_at)
      assert Accounts.get_user_by_session_token(session)
    end

    test "an unknown Organization or user is not found", ctx do
      assert Accounts.deprovision_from_organization(ctx.user, -1) == {:error, :not_found}

      assert Accounts.deprovision_from_organization(%User{id: -1}, ctx.organization.id) ==
               {:error, :not_found}

      assert Accounts.reactivate_in_organization(%User{id: -1}, ctx.organization.id) ==
               {:error, :not_found}
    end

    # What Kanban.SCIM.Lifecycle records when its deprovisioning disables the
    # account.
    defp record_scim_disable(user, organization, %{disabled_at: %DateTime{} = at}) do
      {:ok, _link} = UserLink.upsert(organization.id, user.id, :keep)
      :ok = UserLink.put_scim_disabled(organization.id, user.id, at)
    end

    # What Kanban.SCIM.Lifecycle records once its deprovisioning has ended
    # the membership.
    defp mark_deprovisioned(user, organization) do
      {:ok, _link} = UserLink.upsert(organization.id, user.id, :keep)
      :ok = UserLink.put_deprovisioned(organization.id, user.id, DateTime.utc_now(:second))
    end

    test "a user who is no longer the Organization's is not deprovisioned from it", ctx do
      user = manage(ctx.user, ctx.organization)
      {:ok, _} = Accounts.deprovision_from_organization(user, ctx.organization.id)
      {:ok, user} = user |> Repo.reload() |> User.disabled_changeset(nil) |> Repo.update()

      # No membership here and no SCIM mark: removed some other way.
      assert Accounts.deprovision_from_organization(user, ctx.organization.id) ==
               {:error, :not_found}

      # Marked, but has since joined another Organization.
      mark_deprovisioned(user, ctx.organization)
      organization_member_fixture(organization_fixture(), user)

      assert Accounts.deprovision_from_organization(user, ctx.organization.id) ==
               {:error, :not_found}

      assert is_nil(Repo.reload(user).disabled_at)
    end

    test "deprovisioning reports the disabled_at it set, and only when it set one", ctx do
      user = manage(ctx.user, ctx.organization)

      assert {:ok, %{disabled: true, disabled_at: %DateTime{} = at}} =
               Accounts.deprovision_from_organization(user, ctx.organization.id)

      assert Repo.reload(user).disabled_at == at
      mark_deprovisioned(user, ctx.organization)

      assert {:ok, %{disabled_at: nil}} =
               Accounts.deprovision_from_organization(user, ctx.organization.id)
    end

    test "re-activation enables a managed account and restores a member role", ctx do
      user = manage(ctx.user, ctx.organization)
      {:ok, result} = Accounts.deprovision_from_organization(user, ctx.organization.id)
      record_scim_disable(user, ctx.organization, result)

      assert {:ok, %{enabled: true, user: %{disabled_at: nil}}} =
               Accounts.reactivate_in_organization(user, ctx.organization.id)

      assert Kanban.Organizations.member?(user, ctx.organization.id)

      assert {:ok, %{enabled: false}} =
               Accounts.reactivate_in_organization(user, ctx.organization.id)
    end

    test "re-activation never enables a managed account a site admin disabled", ctx do
      # Disabled while still a member, so SCIM's deprovisioning disabled nothing.
      user = manage(ctx.user, ctx.organization)
      disable_directly(user)

      {:ok, %{disabled_at: nil}} =
        Accounts.deprovision_from_organization(user, ctx.organization.id)

      assert Accounts.reactivate_in_organization(user, ctx.organization.id) ==
               {:error, :user_disabled}

      # Disabled by SCIM, then re-enabled and disabled again by a site admin.
      other = manage(user_fixture(), ctx.organization)
      organization_member_fixture(ctx.organization, other)
      {:ok, result} = Accounts.deprovision_from_organization(other, ctx.organization.id)
      record_scim_disable(other, ctx.organization, result)

      other
      |> Repo.reload()
      |> Ecto.Changeset.change(disabled_at: DateTime.add(result.disabled_at, 60))
      |> Repo.update!()

      assert Accounts.reactivate_in_organization(other, ctx.organization.id) ==
               {:error, :user_disabled}

      assert Repo.reload(user).disabled_at
      assert Repo.reload(other).disabled_at
    end

    test "a site admin's disable in the same second as SCIM's is never reversed", ctx do
      user = manage(ctx.user, ctx.organization)
      {:ok, result} = Accounts.deprovision_from_organization(user, ctx.organization.id)
      record_scim_disable(user, ctx.organization, result)

      # A stale page: the site admin disables the account SCIM just disabled,
      # writing the same second-precision disabled_at.
      user
      |> Repo.reload()
      |> Ecto.Changeset.change(disabled_at: nil)
      |> Repo.update!()

      {1, _} =
        User
        |> where([u], u.id == ^user.id)
        |> Repo.update_all(set: [disabled_at: result.disabled_at])

      assert {:ok, _} = user |> Repo.reload() |> Accounts.disable_user(admin_fixture())
      assert %UserLink{scim_disabled_at: nil} = UserLink.get(ctx.organization.id, user.id)

      assert Accounts.reactivate_in_organization(user, ctx.organization.id) ==
               {:error, :user_disabled}

      assert Repo.reload(user).disabled_at
    end

    test "a site admin's enable forgets SCIM's disable", ctx do
      user = manage(ctx.user, ctx.organization)
      {:ok, result} = Accounts.deprovision_from_organization(user, ctx.organization.id)
      record_scim_disable(user, ctx.organization, result)

      assert {:ok, %User{disabled_at: nil}} =
               user |> Repo.reload() |> Accounts.enable_user(admin_fixture())

      assert %UserLink{scim_disabled_at: nil} = UserLink.get(ctx.organization.id, user.id)
    end

    test "re-activation refuses an unmanaged disabled account and another Organization's member",
         ctx do
      {:ok, _} = Accounts.deprovision_from_organization(ctx.user, ctx.organization.id)
      organization_member_fixture(organization_fixture(), ctx.user)

      assert Accounts.reactivate_in_organization(ctx.user, ctx.organization.id) ==
               {:error, :membership_conflict}

      disabled = user_fixture()
      disable_directly(disabled)

      assert Accounts.reactivate_in_organization(disabled, ctx.organization.id) ==
               {:error, :user_disabled}
    end
  end

  describe "disabling an account revokes the user's devices (D465)" do
    setup do
      attach_telemetry([:kanban, :device, :revoked])
      user = user_fixture()
      %{user: user, scope: user_scope_fixture(user), admin: admin_fixture()}
    end

    defp subscribe_device(device),
      do: Phoenix.PubSub.subscribe(Kanban.PubSub, Revocation.topic(device.id))

    defp assert_tokens_refused(issued) do
      assert {:error, :invalid_token} = Devices.fetch_by_access_token(issued.access_token)
      assert {:error, :invalid_token} = Devices.rotate_refresh_token(issued.refresh_token)
    end

    defp revoked_reasons do
      AuditLog.list_events(action: "device_revoked")
      |> Enum.map(&{&1.metadata["device_id"], &1.metadata["reason"], &1.metadata["user_id"]})
    end

    test "disable_user/2 revokes every live device and expires its tokens", ctx do
      {first, first_issued} = device_with_tokens_fixture(ctx.scope)
      {second, second_issued} = device_with_tokens_fixture(ctx.scope, %{name: "Second"})
      {other, other_issued} = device_with_tokens_fixture(user_scope_fixture())

      assert {:ok, %User{disabled_at: %DateTime{}}} = Accounts.disable_user(ctx.user, ctx.admin)

      for {device, issued} <- [{first, first_issued}, {second, second_issued}] do
        revoked = Repo.get!(Device, device.id)
        assert revoked.revoked_at
        assert revoked.revoked_by_id == ctx.admin.id
        assert_tokens_refused(issued)
      end

      assert is_nil(Repo.get!(Device, other.id).revoked_at)
      assert {:ok, _device} = Devices.fetch_by_access_token(other_issued.access_token)
    end

    test "enable_user/2 after a disable leaves the old device tokens refused", ctx do
      {device, issued} = device_with_tokens_fixture(ctx.scope)
      assert {:ok, _device} = Devices.fetch_by_access_token(issued.access_token)

      {:ok, disabled} = Accounts.disable_user(ctx.user, ctx.admin)
      assert {:ok, %User{disabled_at: nil}} = Accounts.enable_user(disabled, ctx.admin)

      assert Repo.get!(Device, device.id).revoked_at
      assert_tokens_refused(issued)
    end

    test "disable_user/2 broadcasts a disconnect on device:<id> after commit", ctx do
      {device, _issued} = device_with_tokens_fixture(ctx.scope)
      subscribe_device(device)
      refute_received %Phoenix.Socket.Broadcast{}

      assert {:ok, _user} = Accounts.disable_user(ctx.user, ctx.admin)

      topic = Revocation.topic(device.id)
      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}

      assert_receive {:telemetry_event, [:kanban, :device, :revoked], _,
                      %{reason: :account_disabled}}

      assert revoked_reasons() == [{device.id, "account_disabled", ctx.admin.id}]
    end

    test "a refused disable leaves the devices untouched and announces nothing", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user, :org_admin)
      organization_member_fixture(organization, user_fixture(), :member)
      {device, issued} = device_with_tokens_fixture(ctx.scope)
      subscribe_device(device)

      assert {:error, :last_org_admin} = Accounts.disable_user(ctx.user, ctx.admin)

      assert is_nil(Repo.get!(Device, device.id).revoked_at)
      assert {:ok, _device} = Devices.fetch_by_access_token(issued.access_token)
      refute_received %Phoenix.Socket.Broadcast{}
      refute_received {:telemetry_event, [:kanban, :device, :revoked], _, _}
      assert revoked_reasons() == []
    end

    test "SCIM deprovisioning revokes the user's devices", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user)
      user = manage(ctx.user, organization)
      {token, _plain} = scim_token_fixture(organization)
      {device, issued} = device_with_tokens_fixture(ctx.scope)
      subscribe_device(device)

      assert {:ok, {:revoked, _sessions}} = Lifecycle.deprovision(token, user, :deactivated)

      revoked = Repo.get!(Device, device.id)
      assert revoked.revoked_at
      assert is_nil(revoked.revoked_by_id)
      assert_tokens_refused(issued)

      topic = Revocation.topic(device.id)
      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}

      assert_receive {:telemetry_event, [:kanban, :device, :revoked], _,
                      %{reason: :account_disabled}}

      assert revoked_reasons() == [{device.id, "account_disabled", nil}]

      assert {:ok, %{enabled: true}} =
               Accounts.reactivate_in_organization(user, organization.id)

      assert_tokens_refused(issued)
    end

    test "SCIM deprovisioning keeps the devices of an account it does not disable", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user)
      {token, _plain} = scim_token_fixture(organization)
      {device, issued} = device_with_tokens_fixture(ctx.scope)

      assert {:ok, {:live, _sessions}} = Lifecycle.deprovision(token, ctx.user, :deactivated)

      assert is_nil(Repo.get!(Device, device.id).revoked_at)
      assert {:ok, _device} = Devices.fetch_by_access_token(issued.access_token)
    end

    test "enable_user/2 revokes a device left live on an account disabled before D465", ctx do
      {device, issued} = device_with_tokens_fixture(ctx.scope)

      {:ok, disabled} =
        ctx.user |> User.disabled_changeset(DateTime.utc_now(:second)) |> Repo.update()

      subscribe_device(device)

      assert {:ok, %User{disabled_at: nil}} = Accounts.enable_user(disabled, ctx.admin)

      assert Repo.get!(Device, device.id).revoked_by_id == ctx.admin.id
      assert_tokens_refused(issued)
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert revoked_reasons() == [{device.id, "account_disabled", ctx.admin.id}]
    end

    test "enable_user/2 of an account that is not disabled keeps its devices", ctx do
      {device, issued} = device_with_tokens_fixture(ctx.scope)

      assert {:ok, %User{disabled_at: nil}} = Accounts.enable_user(ctx.user, ctx.admin)

      assert is_nil(Repo.get!(Device, device.id).revoked_at)
      assert {:ok, _device} = Devices.fetch_by_access_token(issued.access_token)
      assert revoked_reasons() == []
    end

    test "SCIM reactivation revokes a device left live on the disabled account", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user)
      user = manage(ctx.user, organization)
      {token, _plain} = scim_token_fixture(organization)
      assert {:ok, {:revoked, _sessions}} = Lifecycle.deprovision(token, user, :deactivated)
      {device, issued} = device_with_tokens_fixture(ctx.scope)
      subscribe_device(device)

      assert {:ok, %User{disabled_at: nil}} =
               Lifecycle.reactivate(token, Repo.get!(User, user.id))

      revoked = Repo.get!(Device, device.id)
      assert revoked.revoked_at
      assert is_nil(revoked.revoked_by_id)
      assert_tokens_refused(issued)
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert {device.id, "account_disabled", nil} in revoked_reasons()
    end
  end
end
