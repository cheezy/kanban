defmodule KanbanWeb.GoogleAdsTest do
  @moduledoc """
  Google Ads conversion (W2944): `config/0` re-validates the application
  environment and `enabled?/1` needs both the config and the
  `:google_ads_conversion` flag. `tag_container/1` and `signup_conversion/1`
  (W2947) render their hidden elements only from validated settings.

  Google Ads is configured with fake values through the application
  environment, so the module is not async; every test restores the
  environment it found.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias KanbanWeb.GoogleAds

  @flag :google_ads_conversion
  @config [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]

  setup do
    saved = Application.fetch_env(:kanban, :google_ads)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:kanban, :google_ads, value)
        :error -> Application.delete_env(:kanban, :google_ads)
      end
    end)

    Application.delete_env(:kanban, :google_ads)
    :ok
  end

  defp configure(config \\ @config), do: Application.put_env(:kanban, :google_ads, config)

  describe "config/0" do
    test "returns nil when :google_ads env unset" do
      assert GoogleAds.config() == nil
    end

    test "returns the validated settings as a map, ignoring other keys" do
      configure(@config ++ [other: "x"])

      assert GoogleAds.config() == %{
               tag_id: "AW-123456789",
               signup_conversion_label: "AbC-12_xyz"
             }
    end

    test "returns nil when the env is not a keyword list" do
      configure(%{tag_id: "AW-123456789", signup_conversion_label: "abc"})
      assert GoogleAds.config() == nil
    end

    test "returns nil when a key is missing or not a string" do
      for config <- [
            [tag_id: "AW-123456789"],
            [signup_conversion_label: "abc"],
            [tag_id: nil, signup_conversion_label: "abc"],
            [tag_id: "AW-123456789", signup_conversion_label: 123]
          ] do
        configure(config)
        assert GoogleAds.config() == nil, "expected nil for #{inspect(config)}"
      end
    end

    test "rejects a tag id not matching ^AW-[0-9]{6,12}$" do
      for tag_id <- [
            "AW-12345",
            "AW-1234567890123",
            "aw-123456789",
            "GTM-ABC1234",
            "AW-123456789\n",
            "AW-12345678\"><script>"
          ] do
        configure(Keyword.put(@config, :tag_id, tag_id))
        assert GoogleAds.config() == nil, "expected #{inspect(tag_id)} to be rejected"
      end

      for tag_id <- ["AW-123456", "AW-123456789012"] do
        configure(Keyword.put(@config, :tag_id, tag_id))
        assert %{tag_id: ^tag_id} = GoogleAds.config()
      end
    end

    test "rejects a conversion label with characters outside [A-Za-z0-9_-]" do
      for label <- [
            "",
            "abc\"def",
            "abc'def",
            "abc def",
            "abc<def",
            "abc\n",
            String.duplicate("a", 65)
          ] do
        configure(Keyword.put(@config, :signup_conversion_label, label))
        assert GoogleAds.config() == nil, "expected #{inspect(label)} to be rejected"
      end

      label = String.duplicate("a", 64)
      configure(Keyword.put(@config, :signup_conversion_label, label))
      assert %{signup_conversion_label: ^label} = GoogleAds.config()
    end
  end

  describe "enabled?/1" do
    test "is false when configured but flag off, true when both" do
      configure()
      scope = user_scope_fixture()

      refute GoogleAds.enabled?(nil)
      refute GoogleAds.enabled?(scope)

      :ok = FeatureFlags.enable_for_everyone(@flag)

      assert GoogleAds.enabled?(nil)
      assert GoogleAds.enabled?(scope)
    end

    test "a user gate turns it on only for that user's scope" do
      configure()
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(@flag, user)

      assert user |> Scope.for_user() |> GoogleAds.enabled?()
      refute GoogleAds.enabled?(user_scope_fixture())
      refute GoogleAds.enabled?(nil)
    end

    test "is false when the flag is on but Google Ads is not configured or malformed" do
      :ok = FeatureFlags.enable_for_everyone(@flag)

      refute GoogleAds.enabled?(nil)

      configure(Keyword.put(@config, :tag_id, "GTM-ABC1234"))
      refute GoogleAds.enabled?(user_scope_fixture())
    end
  end

  describe "tag_container/1" do
    test "renders the hidden container with the tag id and nonce when enabled and configured" do
      configure()

      doc =
        render_component(&GoogleAds.tag_container/1, enabled: true, nonce: "abc123")
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("div#google-ads-tag")

      assert LazyHTML.attribute(doc, "data-google-ads-tag") == ["AW-123456789"]
      assert LazyHTML.attribute(doc, "nonce") == ["abc123"]
      assert LazyHTML.attribute(doc, "hidden") == [""]
    end

    test "renders nothing on a non-landing page, without config or with malformed config" do
      configure()
      assert render_component(&GoogleAds.tag_container/1, enabled: false) == ""
      assert render_component(&GoogleAds.tag_container/1, %{}) == ""

      Application.delete_env(:kanban, :google_ads)
      assert render_component(&GoogleAds.tag_container/1, enabled: true) == ""

      configure(Keyword.put(@config, :tag_id, ~s(AW-1"><script>)))
      assert render_component(&GoogleAds.tag_container/1, enabled: true) == ""
    end

    test "never renders a script" do
      configure()
      html = render_component(&GoogleAds.tag_container/1, enabled: true, nonce: "n")

      refute html =~ "<script"
      refute html =~ "googletagmanager"
    end
  end

  describe "signup_conversion/1" do
    test "renders the GoogleAdsSignup hook element with send_to when Google Ads is on" do
      configure()
      :ok = FeatureFlags.enable_for_everyone(@flag)

      el =
        render_component(&GoogleAds.signup_conversion/1, scope: nil)
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#google-ads-signup-conversion")

      assert LazyHTML.attribute(el, "phx-hook") == ["GoogleAdsSignup"]
      assert LazyHTML.attribute(el, "data-google-ads-send-to") == ["AW-123456789/AbC-12_xyz"]
      assert LazyHTML.attribute(el, "hidden") == [""]
    end

    test "renders nothing when the flag is off for the scope or Google Ads is not configured" do
      configure()
      assert render_component(&GoogleAds.signup_conversion/1, scope: user_scope_fixture()) == ""

      :ok = FeatureFlags.enable_for_everyone(@flag)
      Application.delete_env(:kanban, :google_ads)
      assert render_component(&GoogleAds.signup_conversion/1, scope: nil) == ""
    end

    test "follows a user gate" do
      configure()
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(@flag, user)

      assert render_component(&GoogleAds.signup_conversion/1, scope: Scope.for_user(user)) =~
               "google-ads-signup-conversion"

      assert render_component(&GoogleAds.signup_conversion/1, scope: nil) == ""
    end
  end
end
