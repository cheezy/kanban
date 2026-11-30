defmodule Kanban.Devices.TokenPairsTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures

  alias Kanban.Devices.DeviceToken
  alias Kanban.Devices.TokenPairs

  @t0 ~U[2026-11-18 12:00:00Z]

  test "refresh_expiry/2 is 30 days out, capped at 90 days after sign-in" do
    scope = user_scope_fixture()
    device = device_fixture(scope, %{}, @t0)

    assert TokenPairs.refresh_expiry(device, @t0) == DateTime.add(@t0, 30, :day)

    late = DateTime.add(@t0, 80, :day)
    assert TokenPairs.refresh_expiry(device, late) == DateTime.add(@t0, 90, :day)
  end

  test "access_expiry/2 is one hour out, capped at 90 days after sign-in" do
    device = user_scope_fixture() |> device_fixture(%{}, @t0)
    sign_in_ends = DateTime.add(@t0, 90, :day)

    assert TokenPairs.access_expiry(device, @t0) == DateTime.add(@t0, 3600, :second)

    an_hour_before = DateTime.add(sign_in_ends, -3600, :second)
    assert TokenPairs.access_expiry(device, an_hour_before) == sign_in_ends

    last_minute = DateTime.add(sign_in_ends, -60, :second)
    assert TokenPairs.access_expiry(device, last_minute) == sign_in_ends
  end

  test "insert/3 caps both tokens at the sign-in's end in its last hour" do
    device = user_scope_fixture() |> device_fixture(%{}, @t0)
    sign_in_ends = DateTime.add(@t0, 90, :day)
    late = DateTime.add(sign_in_ends, -600, :second)

    assert {:ok, issued} = TokenPairs.insert(device, Ecto.UUID.generate(), late)

    assert issued.access_token_expires_at == sign_in_ends
    assert issued.refresh_token_expires_at == sign_in_ends
  end

  test "insert/3 inserts a one-hour access token and a refresh token in one family" do
    device = user_scope_fixture() |> device_fixture(%{}, @t0)
    family_id = Ecto.UUID.generate()

    assert {:ok, issued} = TokenPairs.insert(device, family_id, @t0)

    assert issued.device.id == device.id
    assert issued.access_token_expires_at == DateTime.add(@t0, 3600, :second)
    assert issued.refresh_token_expires_at == DateTime.add(@t0, 30, :day)

    access = Repo.get_by!(DeviceToken, token_hash: DeviceToken.hash_token(issued.access_token))
    refresh = Repo.get_by!(DeviceToken, token_hash: DeviceToken.hash_token(issued.refresh_token))

    assert {access.kind, refresh.kind} == {:access, :refresh}
    assert access.family_id == family_id and refresh.family_id == family_id
  end
end
