defmodule KanbanWeb.SlackCommunityRuntimeConfigTest do
  # The Slack community block of config/runtime.exs (W2973) is cut out of the
  # file, written to a temporary config file and read with Config.Reader, so
  # each test sees the block exactly as it is deployed. It sets an environment
  # variable, so the module is not async; the variable is restored afterwards.
  use ExUnit.Case, async: false

  @runtime Path.expand("../../config/runtime.exs", __DIR__)
  @start "# Slack community (W2973)"
  @finish "# End of the Slack community block"
  @name "STRIDE_SLACK_INVITE_URL"
  @url "https://join.slack.com/t/example/shared_invite/zt-test"
  @default "https://join.slack.com/t/letstangoca/shared_invite/zt-4ir87jf0m-Dh2Nw9XIHasXwJ6tUb7JjQ"

  setup do
    saved = System.get_env(@name)
    System.delete_env(@name)

    on_exit(fn ->
      if saved, do: System.put_env(@name, saved), else: System.delete_env(@name)
    end)

    path =
      Path.join(System.tmp_dir!(), "slack_runtime_#{System.unique_integer([:positive])}.exs")

    File.write!(path, block_script())
    on_exit(fn -> File.rm(path) end)

    %{path: path}
  end

  defp block_script do
    source = File.read!(@runtime)
    [_before, rest] = String.split(source, @start, parts: 2)
    [block, _after] = String.split(rest, @finish, parts: 2)

    """
    import Config

    #{@start}#{block}
    """
  end

  defp invite_url(path),
    do:
      path |> Config.Reader.read!(env: :prod) |> get_in([:kanban, :slack_community, :invite_url])

  test "the block's start marker appears exactly once in runtime.exs" do
    assert @runtime |> File.read!() |> String.split(@start) |> length() == 2
  end

  test "an unset variable configures the Stride workspace's link", %{path: path} do
    assert invite_url(path) == @default
  end

  test "a blank variable counts as unset", %{path: path} do
    System.put_env(@name, "   ")
    assert invite_url(path) == @default
  end

  test "the default link passes the module's own check" do
    saved = Application.fetch_env(:kanban, :slack_community)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:kanban, :slack_community, value)
        :error -> Application.delete_env(:kanban, :slack_community)
      end
    end)

    Application.put_env(:kanban, :slack_community, invite_url: @default)
    assert KanbanWeb.SlackCommunity.invite_url() == @default
  end

  test "a set variable is trimmed into the config", %{path: path} do
    System.put_env(@name, " #{@url}\n")
    assert invite_url(path) == @url
  end

  test "a malformed value does not stop the boot; the module hides it later", %{path: path} do
    System.put_env(@name, "javascript:alert(1)")
    assert invite_url(path) == "javascript:alert(1)"
  end
end
