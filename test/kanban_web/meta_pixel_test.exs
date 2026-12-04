defmodule KanbanWeb.MetaPixelTest do
  @moduledoc """
  Meta Pixel conversion (W3020): `config/0` re-validates the application
  environment and `enabled?/1` needs both the config and the
  `:meta_pixel_conversion` flag, which switches apart from Google Ads.

  The Meta Pixel (and Google Ads, for the independence test) is configured with
  fake values through the application environment, so the module is not async;
  every test restores the environment it found.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias KanbanWeb.GoogleAds
  alias KanbanWeb.MetaPixel

  @flag :meta_pixel_conversion
  @pixel_id "1234567890"
  @google_ads [tag_id: "AW-123456789", signup_conversion_label: "AbC-12_xyz"]

  setup do
    for key <- [:meta_pixel, :google_ads] do
      saved = Application.fetch_env(:kanban, key)

      on_exit(fn ->
        case saved do
          {:ok, value} -> Application.put_env(:kanban, key, value)
          :error -> Application.delete_env(:kanban, key)
        end
      end)

      Application.delete_env(:kanban, key)
    end

    :ok
  end

  defp configure(config \\ [pixel_id: @pixel_id]),
    do: Application.put_env(:kanban, :meta_pixel, config)

  test "meta pixel config returns the id when valid" do
    configure()
    assert MetaPixel.config() == %{pixel_id: @pixel_id}

    twenty = String.duplicate("9", 20)
    configure(pixel_id: twenty, other: "ignored")
    assert MetaPixel.config() == %{pixel_id: twenty}
  end

  test "meta pixel config returns nil for a missing id" do
    assert MetaPixel.config() == nil

    for config <- [
          [],
          [other: @pixel_id],
          [pixel_id: nil],
          [pixel_id: 1_234_567_890],
          %{pixel_id: @pixel_id},
          @pixel_id
        ] do
      configure(config)
      assert MetaPixel.config() == nil, "expected nil for #{inspect(config)}"
    end
  end

  test "meta pixel config returns nil for a non-digit or wrong-length id" do
    for pixel_id <- [
          "",
          String.duplicate("1", 9),
          String.duplicate("1", 21),
          "#{@pixel_id}\n",
          " #{@pixel_id}",
          "12345 67890",
          "AW-#{@pixel_id}",
          ~s("#{@pixel_id}"),
          ~s[#{@pixel_id}"><script>alert(1)</script>],
          "12345abcde",
          "１２３４５６７８９０"
        ] do
      configure(pixel_id: pixel_id)
      assert MetaPixel.config() == nil, "expected nil for #{inspect(pixel_id)}"
    end
  end

  test "meta pixel enabled? needs both config and the flag" do
    user = user_fixture()
    scope = Scope.for_user(user)
    other_scope = user_scope_fixture()

    # Configured, flag off.
    configure()
    refute MetaPixel.enabled?(nil)
    refute MetaPixel.enabled?(scope)

    # Configured, flag on for everyone.
    :ok = FeatureFlags.enable_for_everyone(@flag)
    assert MetaPixel.enabled?(nil)
    assert MetaPixel.enabled?(scope)

    # Flag on, but unconfigured or malformed.
    Application.delete_env(:kanban, :meta_pixel)
    refute MetaPixel.enabled?(nil)
    refute MetaPixel.enabled?(scope)
    configure(pixel_id: "not-digits")
    refute MetaPixel.enabled?(scope)

    # Every call re-reads the flag, so turning it off takes effect at once,
    # even for a visitor who already has a page open.
    configure()
    :ok = FeatureFlags.disable_for_everyone(@flag)
    refute MetaPixel.enabled?(nil)
    refute MetaPixel.enabled?(scope)

    # A user gate turns it on for that user only; a signed-out visitor sees
    # only the everyone gate.
    :ok = FeatureFlags.enable_for_user(@flag, user)
    assert MetaPixel.enabled?(scope)
    refute MetaPixel.enabled?(other_scope)
    refute MetaPixel.enabled?(nil)
  end

  test "the Meta Pixel and Google Ads flags switch independently" do
    configure()
    Application.put_env(:kanban, :google_ads, @google_ads)

    :ok = FeatureFlags.enable_for_everyone(:google_ads_conversion)
    assert GoogleAds.enabled?(nil)
    refute MetaPixel.enabled?(nil)

    :ok = FeatureFlags.disable_for_everyone(:google_ads_conversion)
    :ok = FeatureFlags.enable_for_everyone(@flag)
    refute GoogleAds.enabled?(nil)
    assert MetaPixel.enabled?(nil)
  end

  test "meta pixel csp_sources lists exact https origins" do
    sources = MetaPixel.csp_sources()

    assert sources == [
             script_src: ["https://connect.facebook.net"],
             connect_src: ["https://www.facebook.com"],
             img_src: ["https://www.facebook.com"]
           ]

    for {_key, origins} <- sources, origin <- origins do
      assert origin =~ ~r/\Ahttps:\/\/[a-z0-9-]+(\.[a-z0-9-]+)+\z/
      refute origin =~ "*"
    end

    refute Keyword.has_key?(sources, :frame_src)

    [script_src] =
      KanbanWeb.Plugs.CspNonce.policy("n", sources)
      |> String.split(";")
      |> Enum.filter(&String.contains?(&1, "script-src"))

    refute script_src =~ "unsafe-inline"
    refute script_src =~ "unsafe-eval"
  end
end
