defmodule KanbanWeb.SlackCommunityTest do
  @moduledoc """
  The Slack community invite link (W2973): `invite_url/0` re-validates the
  application environment and `enabled?/1` needs both a valid link and the
  `:slack_community` flag.

  The link is configured with a fake value through the application
  environment, so the module is not async; every test restores the
  environment it found.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias KanbanWeb.SlackCommunity

  @flag :slack_community
  @url "https://join.slack.com/t/example/shared_invite/zt-test"

  setup do
    saved = Application.fetch_env(:kanban, :slack_community)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:kanban, :slack_community, value)
        :error -> Application.delete_env(:kanban, :slack_community)
      end
    end)

    Application.delete_env(:kanban, :slack_community)
    :ok
  end

  defp configure(url), do: Application.put_env(:kanban, :slack_community, invite_url: url)

  describe "invite_url/0" do
    test "returns the URL for a valid https://join.slack.com/... value" do
      configure(@url)
      assert SlackCommunity.invite_url() == @url
    end

    test "accepts slack.com itself and trims surrounding whitespace" do
      configure("https://slack.com/join/x")
      assert SlackCommunity.invite_url() == "https://slack.com/join/x"

      configure("  #{@url}\n")
      assert SlackCommunity.invite_url() == @url
    end

    test "returns nil for nil, empty string, http://, javascript:, and a non-slack host" do
      for url <- [
            nil,
            "",
            "   ",
            "http://join.slack.com/t/example/shared_invite/zt-test",
            "http://join.slack.com:443/t/example",
            "ftp://join.slack.com:443/t/example",
            "javascript:alert(1)",
            "https://example.com/t/example",
            "https://evilslack.com/t/example",
            "https://slack.com.evil.io/t/example",
            "https://user@join.slack.com/t/example",
            "https://join.slack.com:8443/t/example",
            ~s{https://join.slack.com/t/"onclick="x},
            "https://join.slack.com/t/a b",
            "https:///t/example",
            123
          ] do
        configure(url)
        assert SlackCommunity.invite_url() == nil, "expected nil for #{inspect(url)}"
      end
    end

    test "accepts a mixed-case Slack host" do
      configure("https://Join.Slack.com/t/example")
      assert SlackCommunity.invite_url() == "https://Join.Slack.com/t/example"
    end

    test "returns nil for a host a browser would read as another site" do
      # URI.parse keeps these inside the host, so they end in .slack.com there,
      # while a browser sends the person to evil.example.
      for url <- [
            "https://evil.example\\.slack.com/x",
            "https://evil.example%2F.slack.com/x",
            "https://evil.example%5C.slack.com/x",
            "https://evil..slack.com/x",
            "https://-evil.slack.com/x"
          ] do
        configure(url)
        assert SlackCommunity.invite_url() == nil, "expected nil for #{inspect(url)}"
      end
    end

    test "returns nil when the env is unset or not a keyword list" do
      assert SlackCommunity.invite_url() == nil

      Application.put_env(:kanban, :slack_community, %{invite_url: @url})
      assert SlackCommunity.invite_url() == nil
    end
  end

  describe "enabled?/1" do
    test "is false when the flag is off even with a valid URL" do
      configure(@url)
      refute SlackCommunity.enabled?(nil)
    end

    test "is false when the flag is on but no valid URL is configured" do
      FeatureFlags.enable_for_everyone(@flag)
      refute SlackCommunity.enabled?(nil)

      configure("http://join.slack.com/t/example")
      refute SlackCommunity.enabled?(nil)
    end

    test "is true for a signed-out visitor when the flag is on for everyone" do
      configure(@url)
      FeatureFlags.enable_for_everyone(@flag)

      assert SlackCommunity.enabled?(nil)
      assert SlackCommunity.enabled?(%Scope{user: nil})
    end

    test "follows a per-user gate for a signed-in scope" do
      configure(@url)
      user = user_fixture()
      other = user_fixture()
      FeatureFlags.enable_for_user(@flag, user)

      assert user |> Scope.for_user() |> SlackCommunity.enabled?()
      refute other |> Scope.for_user() |> SlackCommunity.enabled?()
      refute SlackCommunity.enabled?(nil)
    end
  end
end
