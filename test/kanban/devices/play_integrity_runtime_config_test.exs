defmodule Kanban.Devices.PlayIntegrityRuntimeConfigTest do
  # The Play Integrity block of config/runtime.exs is cut out of the file with
  # the app links block it reads, written to a temporary config file and read
  # with Config.Reader, so each test sees it exactly as it is deployed. It sets
  # environment variables, so the module is not async; every variable it sets is
  # put back afterwards. The key is made here and never leaves the test.
  use ExUnit.Case, async: false

  import Kanban.PlayIntegrityFixtures

  alias Kanban.Devices.PlayIntegrity

  @runtime Path.expand("../../../config/runtime.exs", __DIR__)
  @start "# App links (W2764)"
  @finish "# End of the Play Integrity block"

  @json "PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON"
  @package "STRIDE_ANDROID_PACKAGE"
  @certificates "STRIDE_ANDROID_CERT_FINGERPRINTS"
  @names ["STRIDE_IOS_TEAM_ID", "STRIDE_IOS_BUNDLE_ID", @package, @certificates, @json]

  @fingerprint Enum.map_join(1..32, ":", fn _pair -> "AB" end)

  setup_all do
    %{account: service_account_fixture()}
  end

  setup do
    saved = Map.new(@names, &{&1, System.get_env(&1)})
    Enum.each(@names, &System.delete_env/1)
    on_exit(fn -> System.put_env(saved) end)

    path =
      Path.join(System.tmp_dir!(), "play_integrity_#{System.unique_integer([:positive])}.exs")

    File.write!(path, block_script())
    on_exit(fn -> File.rm(path) end)

    %{path: path}
  end

  defp block_script do
    [_before, rest] = @runtime |> File.read!() |> String.split(@start, parts: 2)
    [block, _after] = String.split(rest, @finish, parts: 2)

    """
    import Config

    #{@start}#{block}
    """
  end

  defp read(path, env \\ :prod),
    do: path |> Config.Reader.read!(env: env) |> Keyword.get(:kanban, [])

  defp put_app,
    do: System.put_env(%{@package => "com.example.stride", @certificates => @fingerprint})

  # The error of a boot with `json`, whose text must not hold any of it.
  defp refused(path, json) do
    put_app()
    System.put_env(@json, json)
    refused(path)
  end

  defp refused(path) do
    error = assert_raise(RuntimeError, fn -> read(path) end)
    Exception.message(error)
  end

  test "without the variable the check is not configured", %{path: path} do
    put_app()

    refute path |> read() |> Keyword.has_key?(PlayIntegrity)
  end

  test "a blank variable counts as unset", %{path: path} do
    put_app()
    System.put_env(@json, "  ")

    refute path |> read() |> Keyword.has_key?(PlayIntegrity)
  end

  test "a service account's key file turns the check on", ctx do
    put_app()
    System.put_env(@json, Jason.encode!(ctx.account))

    assert read(ctx.path)[PlayIntegrity] == [service_account: ctx.account]
  end

  test "outside production the variable is not read", ctx do
    put_app()
    System.put_env(@json, Jason.encode!(ctx.account))

    refute ctx.path |> read(:dev) |> Keyword.has_key?(PlayIntegrity)
    refute ctx.path |> read(:test) |> Keyword.has_key?(PlayIntegrity)
  end

  test "without the app's package and certificates the boot stops", ctx do
    System.put_env(@json, Jason.encode!(ctx.account))
    message = refused(ctx.path)

    assert message =~ @json
    assert message =~ @package
    assert message =~ @certificates
    refute message =~ "integrity@example.test"
  end

  test "text that is not JSON, or not an object, stops the boot", ctx do
    assert refused(ctx.path, "secret-value") =~ @json
    refute refused(ctx.path, "secret-value") =~ "secret-value"
    assert refused(ctx.path, ~s(["secret-value"])) =~ @json
  end

  test "a key file of another kind, or without an address, stops the boot", ctx do
    user = Jason.encode!(%{ctx.account | "type" => "authorized_user"})
    nameless = ctx.account |> Map.delete("client_email") |> Jason.encode!()

    assert refused(ctx.path, user) =~ "service account"
    assert refused(ctx.path, nameless) =~ "service account"
  end

  test "a private key that cannot be read stops the boot, and is not shown", ctx do
    with_key = &Jason.encode!(%{ctx.account | "private_key" => &1})
    public = "-----BEGIN PUBLIC KEY-----\nc2VjcmV0LXZhbHVl\n-----END PUBLIC KEY-----\n"

    assert refused(ctx.path, with_key.("secret-value")) =~ @json
    refute refused(ctx.path, with_key.("secret-value")) =~ "secret-value"
    refute refused(ctx.path, with_key.(public)) =~ "c2VjcmV0"
    assert refused(ctx.path, with_key.("")) =~ @json
    assert refused(ctx.path, with_key.(nil)) =~ @json
  end

  test "a private key cut off before its last line is not in the error or its stack", ctx do
    [begin, body | _rest] = String.split(ctx.account["private_key"], "\n")
    cut = %{ctx.account | "private_key" => "#{begin}\n#{body}"}
    put_app()
    System.put_env(@json, Jason.encode!(cut))

    {error, stack} =
      try do
        read(ctx.path)
      rescue
        error -> {error, __STACKTRACE__}
      end

    assert %RuntimeError{} = error
    assert Exception.message(error) =~ "service account"
    refute inspect({error, stack}, limit: :infinity, printable_limit: :infinity) =~ body
  end
end
