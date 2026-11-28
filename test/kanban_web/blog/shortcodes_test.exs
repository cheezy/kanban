defmodule KanbanWeb.Blog.ShortcodesTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog.Shortcodes

  @js "assets/js/blog_video.js"

  test "the server and the browser validate a YouTube id with the same pattern" do
    [js] =
      Regex.run(~r{^export const ID_PATTERN = /\^(.+)\$/$}m, File.read!(@js),
        capture: :all_but_first
      )

    server = Shortcodes.youtube_id_pattern() |> Regex.source()

    assert server == "\\A" <> js <> "\\z"
  end

  test "parse!/2 reads both shortcodes and ignores any other line" do
    assert Shortcodes.parse!("{{< youtube abc_DEF-123 >}}", "p.md:1") == {:youtube, "abc_DEF-123"}

    assert Shortcodes.parse!(~s(  {{<video "/img/a-b_c.mp4">}}  ), "p.md:1") ==
             {:video, "a-b_c.mp4"}

    assert Shortcodes.parse!("Just text", "p.md:1") == :none
    assert Shortcodes.parse!("{{< ref x >}}", "p.md:1") == :none
  end

  test "parse!/2 raises naming the location on an invalid argument" do
    assert_raise ArgumentError, ~r/\Ap\.md:4: youtube id/, fn ->
      Shortcodes.parse!("{{< youtube x >}}", "p.md:4")
    end

    assert_raise ArgumentError, ~r/\Ap\.md:4: video/, fn ->
      Shortcodes.parse!(~s({{< video "/img/x.mov" >}}), "p.md:4")
    end
  end

  test "every label marker in a snippet is a known label key" do
    for shortcode <- [{:youtube, "abc_DEF-123"}, {:video, "x.mp4"}],
        [key] <-
          Regex.scan(~r/<stride-t:([a-z-]+)>/, Shortcodes.snippet(shortcode),
            capture: :all_but_first
          ) do
      assert key in Shortcodes.label_keys()
    end
  end

  test "the play icon uses the hero icon class, not a raw svg" do
    snippet = Shortcodes.snippet({:youtube, "abc_DEF-123"})

    assert snippet =~ "hero-play-solid"
    refute snippet =~ "<svg"
  end
end
