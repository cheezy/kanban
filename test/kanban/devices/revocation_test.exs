defmodule Kanban.Devices.RevocationTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures
  import Kanban.GoalProgressFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.AuditLog
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Devices.Revocation
  alias Kanban.Push.GoalProgress

  @t0 ~U[2026-11-18 12:00:00Z]

  setup do
    attach_telemetry([:kanban, :device, :revoked])
    %{scope: user_scope_fixture()}
  end

  test "topic/1 names the device's PubSub topic" do
    assert Revocation.topic(42) == "device:42"
  end

  test "reasons/0 lists the six reasons" do
    assert Revocation.reasons() == [
             :sign_out,
             :user,
             :org_admin,
             :reuse_detected,
             :password_changed,
             :account_disabled
           ]
  end

  describe "revoke_all_locked/3" do
    test "revokes every live device of the user, in id order, and expires its tokens", %{
      scope: scope
    } do
      {first, _issued} = device_with_tokens_fixture(scope, %{}, @t0)
      {second, _issued} = device_with_tokens_fixture(scope, %{name: "Second"}, @t0)
      other = device_fixture(user_scope_fixture(), %{}, @t0)
      now = DateTime.add(@t0, 60)

      assert {:ok, revoked} = Revocation.revoke_all_locked(scope.user, scope.user.id, now)
      assert Enum.map(revoked, & &1.id) == [first.id, second.id]

      for device <- revoked do
        assert device.revoked_at == now
        assert device.revoked_by_id == scope.user.id
        assert live_token_count(device) == 0
      end

      assert is_nil(Repo.get!(Device, other.id).revoked_at)
    end

    test "leaves an already revoked device as it is", %{scope: scope} do
      {:ok, {:revoked, gone}} =
        scope |> device_fixture(%{}, @t0) |> Revocation.revoke_locked(nil, @t0)

      live = device_fixture(scope, %{name: "Live"}, @t0)
      now = DateTime.add(@t0, 60)

      assert {:ok, [%Device{id: id}]} =
               Revocation.revoke_all_locked(scope.user, scope.user.id, now)

      assert id == live.id
      assert Repo.get!(Device, gone.id).revoked_at == @t0
      assert is_nil(Repo.get!(Device, gone.id).revoked_by_id)
    end

    test "revokes nothing for a user with no live device", %{scope: scope} do
      assert Revocation.revoke_all_locked(scope.user, scope.user.id, @t0) == {:ok, []}
    end
  end

  describe "the goals a device follows" do
    test "revoking a device ends its follows", %{scope: scope} do
      device = device_fixture(scope, %{}, @t0)
      other = device_fixture(scope, %{name: "Other"}, @t0)
      first = goal_follow_fixture(scope, device, now: @t0)
      second = goal_follow_fixture(scope, device, now: @t0)
      kept = goal_follow_fixture(scope, other, now: @t0)
      now = DateTime.add(@t0, 60)

      assert {:ok, {:revoked, _}} = Revocation.revoke_locked(device, scope.user.id, now)

      assert %{ended_at: ^now, activity_token: nil, environment: nil} = reload_follow(first)
      assert %{ended_at: ^now, activity_token: nil} = reload_follow(second)
      assert %{ended_at: nil} = reload_follow(kept)
      assert reload_follow(kept).activity_token == kept.activity_token
    end

    test "signing the device out ends its follows", %{scope: scope} do
      {device, issued} = device_with_tokens_fixture(scope, %{}, @t0)
      follow = goal_follow_fixture(scope, device, now: @t0)
      now = DateTime.add(@t0, 60)

      assert {:ok, _} = Devices.revoke_by_refresh_token(issued.refresh_token, now)

      assert %{ended_at: ^now, activity_token: nil} = reload_follow(follow)
    end

    test "revoking every device of a person ends all their follows only", %{scope: scope} do
      first = goal_follow_fixture(scope, device_fixture(scope, %{}, @t0), now: @t0)
      second = goal_follow_fixture(scope, device_fixture(scope, %{}, @t0), now: @t0)
      stranger = user_scope_fixture()
      kept = goal_follow_fixture(stranger, device_fixture(stranger, %{}, @t0), now: @t0)

      assert {:ok, [_, _]} = Revocation.revoke_all_locked(scope.user, nil, @t0)

      assert %{ended_at: @t0, activity_token: nil} = reload_follow(first)
      assert %{ended_at: @t0, activity_token: nil} = reload_follow(second)
      assert %{ended_at: nil} = reload_follow(kept)
    end

    test "a follow that had already ended keeps the time it ended", %{scope: scope} do
      device = device_fixture(scope, %{}, @t0)
      follow = goal_follow_fixture(scope, device, now: @t0)
      stopped = DateTime.add(@t0, 30)
      :ok = GoalProgress.stop(scope, device, follow.goal_id, stopped)

      assert {:ok, {:revoked, _}} = Revocation.revoke_locked(device, nil, DateTime.add(@t0, 60))

      assert reload_follow(follow).ended_at == stopped
    end
  end

  test "announce_all/2 announces each device it is given", %{scope: scope} do
    first = device_fixture(scope, %{}, @t0)
    second = device_fixture(scope, %{name: "Second"}, @t0)
    Phoenix.PubSub.subscribe(Kanban.PubSub, Revocation.topic(first.id))
    Phoenix.PubSub.subscribe(Kanban.PubSub, Revocation.topic(second.id))
    details = [owner: scope.user, user_id: scope.user.id, reason: :password_changed]

    assert Revocation.announce_all([], details) == :ok
    refute_receive {:telemetry_event, _, _, _}

    assert Revocation.announce_all([first, second], details) == :ok

    for device <- [first, second] do
      topic = Revocation.topic(device.id)
      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
    end

    assert_receive {:telemetry_event, [:kanban, :device, :revoked], _,
                    %{reason: :password_changed}}

    assert_receive {:telemetry_event, [:kanban, :device, :revoked], _,
                    %{reason: :password_changed}}

    ids =
      AuditLog.list_events(action: "device_revoked")
      |> Enum.filter(&(&1.metadata["reason"] == "password_changed"))
      |> Enum.map(& &1.metadata["device_id"])

    assert Enum.sort(ids) == Enum.sort([first.id, second.id])
  end

  test "revoke_locked/3 is not found for a missing row and unchanged for a revoked one", %{
    scope: scope
  } do
    assert Revocation.revoke_locked(nil, nil, @t0) == {:error, :not_found}

    device = device_fixture(scope, %{}, @t0)
    assert {:ok, {:revoked, revoked}} = Revocation.revoke_locked(device, nil, @t0)
    assert revoked.revoked_at == @t0
    assert is_nil(revoked.revoked_by_id)

    assert {:ok, {:unchanged, ^revoked}} =
             Revocation.revoke_locked(revoked, scope.user.id, DateTime.add(@t0, 5))
  end

  test "announce/2 announces a revocation and nothing else", %{scope: scope} do
    device = device_fixture(scope, %{}, @t0)
    Phoenix.PubSub.subscribe(Kanban.PubSub, Revocation.topic(device.id))
    details = [owner: scope.user, user_id: nil, reason: :org_admin]

    assert Revocation.announce({:error, :not_found}, details) == {:error, :not_found}
    assert Revocation.announce({:ok, {:unchanged, device}}, details) == {:ok, device}
    refute_receive %Phoenix.Socket.Broadcast{}
    refute_receive {:telemetry_event, _, _, _}

    assert {:ok, %Device{}} = Revocation.announce({:ok, {:revoked, device}}, details)
    assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
    assert_receive {:telemetry_event, [:kanban, :device, :revoked], _, %{reason: :org_admin}}

    assert [event] =
             AuditLog.list_events(action: "device_revoked")
             |> Enum.filter(&(&1.metadata["device_id"] == device.id))

    assert event.metadata["device_user_id"] == scope.user.id
    assert is_nil(event.actor_user_id)
  end

  test "announce/2 refuses an unknown reason", %{scope: scope} do
    device = device_fixture(scope, %{}, @t0)

    assert_raise ArgumentError, fn ->
      Revocation.announce({:ok, device}, owner: scope.user, reason: :because)
    end
  end

  defp live_token_count(device) do
    query =
      from(t in Kanban.Devices.DeviceToken,
        where: t.device_id == ^device.id and t.expires_at > ^device.revoked_at
      )

    Repo.aggregate(query, :count)
  end
end
