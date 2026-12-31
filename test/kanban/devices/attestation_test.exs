defmodule Kanban.Devices.AttestationTest do
  # async: false - one test changes the global :attestation_environments setting.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures

  alias Kanban.Devices
  alias Kanban.Devices.Attestation
  alias Kanban.Devices.Device

  @now ~U[2026-12-31 12:00:00Z]
  @apple_fields [
    app_attest_key_id: "fixture-key-id",
    app_attest_public_key: "fixture-public-key",
    app_attest_counter: 0
  ]

  setup do
    scope = user_scope_fixture()
    %{scope: scope, device: device_fixture(scope)}
  end

  defp pass(device, kind, environment, own_fields),
    do:
      device |> Attestation.passed_changeset(kind, environment, own_fields, @now) |> Repo.update()

  defp accept(environments) do
    original = Application.fetch_env(:kanban, :attestation_environments)
    Application.put_env(:kanban, :attestation_environments, environments)

    on_exit(fn ->
      case original do
        {:ok, value} -> Application.put_env(:kanban, :attestation_environments, value)
        :error -> Application.delete_env(:kanban, :attestation_environments)
      end
    end)
  end

  describe "unchecked/1" do
    test "holds until a device passes a check of either kind", ctx do
      {:ok, apple} = pass(device_fixture(ctx.scope), :app_attest, :production, @apple_fields)
      {:ok, google} = pass(device_fixture(ctx.scope), :play_integrity, :production, [])

      assert Attestation.unchecked(ctx.device) == :ok
      assert Attestation.unchecked(apple) == {:error, :already_attested}
      assert Attestation.unchecked(google) == {:error, :already_attested}
    end
  end

  describe "keep/5" do
    defp keep(device, kind \\ :play_integrity, own_fields \\ []),
      do: Attestation.keep(device, kind, :production, own_fields, @now)

    test "stores the check with the fields only it has", ctx do
      assert {:ok, %Device{}} = keep(ctx.device, :app_attest, @apple_fields)

      assert %Device{
               attestation_kind: :app_attest,
               attestation_checked_at: @now,
               attestation_environment: :production,
               app_attest_key_id: "fixture-key-id"
             } = Repo.get!(Device, ctx.device.id)
    end

    test "a second check of one device finds the first, whichever kind it is", ctx do
      {:ok, _device} = keep(ctx.device)

      # ctx.device was read before the first check was stored.
      assert keep(ctx.device) == {:error, :already_attested}
      assert keep(ctx.device, :app_attest, @apple_fields) == {:error, :already_attested}
      assert Repo.get!(Device, ctx.device.id).attestation_kind == :play_integrity
    end

    test "a device revoked or deleted meanwhile is not marked", ctx do
      gone = device_fixture(ctx.scope)
      Repo.delete!(gone)
      {:ok, _device} = Devices.revoke_device(ctx.scope, ctx.device)

      assert keep(ctx.device) == {:error, :revoked}
      assert keep(gone) == {:error, :revoked}
      assert is_nil(Repo.get!(Device, ctx.device.id).attestation_kind)
    end

    test "an Apple key another device has is an error changeset", ctx do
      {:ok, _device} = keep(ctx.device, :app_attest, @apple_fields)

      assert {:error, %Ecto.Changeset{errors: [app_attest_key_id: _taken]}} =
               keep(device_fixture(ctx.scope), :app_attest, @apple_fields)
    end
  end

  describe "passed?/1" do
    test "a device that never sent a check did not pass", ctx do
      refute Attestation.passed?(ctx.device)
      refute Devices.attested?(ctx.device)
    end

    test "a device passed whichever company checked it", ctx do
      {:ok, apple} = pass(ctx.device, :app_attest, :production, @apple_fields)
      {:ok, google} = pass(device_fixture(ctx.scope), :play_integrity, :production, [])

      assert Attestation.passed?(apple)
      assert Attestation.passed?(google)
      assert Devices.attested?(google)
      assert google.attestation_checked_at == @now
      assert is_nil(google.app_attest_key_id)
    end

    test "a development check counts only where development is taken", ctx do
      {:ok, device} = pass(ctx.device, :app_attest, :development, @apple_fields)

      refute Attestation.passed?(device)
      accept([:production, :development])
      assert Attestation.passed?(device)
    end

    test "a revoked device lost its check", ctx do
      {:ok, device} = pass(ctx.device, :app_attest, :production, @apple_fields)
      {:ok, revoked} = Devices.revoke_device(ctx.scope, device)

      refute Attestation.passed?(revoked)
    end
  end

  test "only production is taken unless a server says otherwise" do
    assert Attestation.accepted_environments() == [:production]
  end

  test "cleared/0 names every field a check sets" do
    checked =
      for field <- Device.__schema__(:fields),
          name = Atom.to_string(field),
          String.starts_with?(name, ["attestation_", "app_attest_"]),
          do: {field, nil}

    assert Enum.sort(Attestation.cleared()) == Enum.sort(checked)
  end

  describe "the database" do
    defp store(device, fields),
      do: Device |> where(id: ^device.id) |> Repo.update_all(set: fields)

    @checked [
      attestation_kind: :app_attest,
      attestation_checked_at: @now,
      attestation_environment: :production
    ]

    test "refuses half a check", ctx do
      assert_raise Postgrex.Error, ~r/user_devices_attestation_complete/, fn ->
        store(ctx.device, attestation_kind: :play_integrity)
      end
    end

    test "refuses Apple's kind without Apple's key", ctx do
      assert_raise Postgrex.Error, ~r/user_devices_app_attest_complete/, fn ->
        store(ctx.device, @checked)
      end
    end

    test "refuses Apple's key for another kind", ctx do
      assert_raise Postgrex.Error, ~r/user_devices_app_attest_complete/, fn ->
        store(
          ctx.device,
          Keyword.put(@checked, :attestation_kind, :play_integrity) ++ @apple_fields
        )
      end
    end

    test "refuses a kind it does not know", ctx do
      assert_raise Postgrex.Error, ~r/user_devices_attestation_kind/, fn ->
        Repo.query!(
          "UPDATE user_devices SET attestation_kind = 'other', attestation_checked_at = now(), attestation_environment = 'production' WHERE id = $1",
          [ctx.device.id]
        )
      end
    end

    test "refuses an environment it does not know", ctx do
      assert_raise Postgrex.Error, ~r/user_devices_attestation_environment/, fn ->
        Repo.query!(
          "UPDATE user_devices SET attestation_kind = 'play_integrity', attestation_checked_at = now(), attestation_environment = 'other' WHERE id = $1",
          [ctx.device.id]
        )
      end
    end
  end

  test "a device's key is not shown when the device is inspected", ctx do
    {:ok, device} = pass(ctx.device, :app_attest, :production, @apple_fields)

    refute inspect(device) =~ "fixture-key-id"
    refute inspect(device) =~ "fixture-public-key"
  end
end
