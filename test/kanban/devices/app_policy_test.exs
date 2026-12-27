defmodule Kanban.Devices.AppPolicyTest do
  @moduledoc """
  Tests for which app versions need an agent's state as text (W3413). The version header
  and the minimum are tested in `KanbanWeb.Plugs.AppVersionTest`.
  """
  # async: false - the tests change the global :mobile_live_agents_versions app env.
  use ExUnit.Case, async: false

  alias Kanban.Devices.AppPolicy

  @variables ~w(STRIDE_IOS_LIVE_AGENTS_VERSION STRIDE_ANDROID_LIVE_AGENTS_VERSION)

  setup do
    previous = Application.fetch_env(:kanban, :mobile_live_agents_versions)
    Application.delete_env(:kanban, :mobile_live_agents_versions)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, :mobile_live_agents_versions, value)
        :error -> Application.delete_env(:kanban, :mobile_live_agents_versions)
      end
    end)
  end

  defp configure(versions),
    do: Application.put_env(:kanban, :mobile_live_agents_versions, versions)

  defp text?(version, platform \\ :ios),
    do: AppPolicy.agent_text?(%{platform: platform, app_version: version})

  describe "agent_text?/1" do
    test "a device on 1.1.0 gets the plain title and one on 1.0.9 gets the text" do
      assert text?("1.0.9")
      refute text?("1.1.0")
      refute text?("1.10.0")
      assert text?("1.0.9", :android)
      refute text?("1.1.0", :android)
    end

    test "the build number an app sends with its version is left out" do
      assert text?("1.0.0 (42)")
      refute text?("1.1.0 (42)")
    end

    for version <- [nil, "", "1.0", "v1.0.0", "1.0.0-beta", "1.00.0", "1.0.0\n", "latest", 1] do
      test "a device with no app version, or one that does not parse, gets the plain title: " <>
             inspect(version) do
        refute text?(unquote(version))
      end
    end

    test "no device and an unknown platform get the plain title" do
      refute AppPolicy.agent_text?(nil)
      refute text?("1.0.0", :watch)
    end

    test "the version is configured for each platform and read at each call" do
      configure(%{ios: "1.3.0"})

      assert text?("1.2.9")
      refute text?("1.2.9", :android)
    end
  end

  describe "live_agents_versions/0" do
    test "is 1.1.0 for both platforms by default" do
      assert AppPolicy.live_agents_versions() == %{ios: "1.1.0", android: "1.1.0"}
    end

    test "a value that is no version keeps the default" do
      configure(%{ios: "soon", android: "2.0.0"})
      assert AppPolicy.live_agents_versions() == %{ios: "1.1.0", android: "2.0.0"}

      configure(:not_a_map)
      assert AppPolicy.live_agents_versions() == %{ios: "1.1.0", android: "1.1.0"}
    end

    test "config/runtime.exs sets a version only from the variables that are set" do
      saved = Map.new(@variables, &{&1, System.get_env(&1)})

      on_exit(fn ->
        for {name, value} <- saved do
          if value, do: System.put_env(name, value), else: System.delete_env(name)
        end
      end)

      Enum.each(@variables, &System.delete_env/1)
      assert runtime_versions() == %{}

      System.put_env("STRIDE_IOS_LIVE_AGENTS_VERSION", "1.2.0")
      System.put_env("STRIDE_ANDROID_LIVE_AGENTS_VERSION", "")
      assert runtime_versions() == %{ios: "1.2.0"}
    end
  end

  defp runtime_versions do
    "../../../config/runtime.exs"
    |> Path.expand(__DIR__)
    |> Config.Reader.read!(env: :test, target: :host)
    |> get_in([:kanban, :mobile_live_agents_versions])
  end
end
