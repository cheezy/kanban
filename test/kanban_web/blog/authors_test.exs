defmodule KanbanWeb.Blog.AuthorsTest do
  @moduledoc """
  The author list and its compile-time checks (W2960): every link is https,
  every avatar is a local file, and the about text goes through the post
  Renderer.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.Blog.Authors
  alias KanbanWeb.Blog.Authors.Check

  @avatar_root Path.expand("../../../priv/static/images/blog/authors", __DIR__)

  defp entry(overrides \\ %{}) do
    Map.merge(
      %{
        id: "someone",
        name: "Some One",
        bio: "Writes things",
        avatar: "/images/blog/authors/cheezy.jpg",
        links: [%{label: "GitHub", url: "https://github.com/someone"}]
      },
      overrides
    )
  end

  defp link(url), do: %{links: [%{label: "Site", url: url}]}

  describe "validate!/2" do
    test "accepts an entry with https links and an existing avatar" do
      assert Check.validate!([entry()], @avatar_root) == [entry()]
    end

    test "an http or javascript link and a missing avatar fail validation" do
      for url <- [
            "http://example.com",
            "javascript:alert(1)",
            "/relative/path",
            "https://",
            "mailto:someone@example.com"
          ] do
        assert_raise ArgumentError, ~r/author someone: link .* is not an https URL/, fn ->
          Check.validate!([entry(link(url))], @avatar_root)
        end
      end

      assert_raise ArgumentError, ~r/is missing from priv/, fn ->
        Check.validate!([entry(%{avatar: "/images/blog/authors/nobody.jpg"})], @avatar_root)
      end

      for avatar <- [
            "https://evil.example/cheezy.jpg",
            "/images/blog/authors/../cheezy.jpg",
            "/images/blog/cheezy.jpg",
            "/images/blog/authors/cheezy.svg"
          ] do
        assert_raise ArgumentError, ~r/must be a file under/, fn ->
          Check.validate!([entry(%{avatar: avatar})], @avatar_root)
        end
      end

      assert_raise ArgumentError, ~r/missing avatar/, fn ->
        Check.validate!([entry(%{avatar: nil})], @avatar_root)
      end
    end

    test "a blank label, a malformed link or a non-text about fails validation" do
      assert_raise ArgumentError, ~r/blank label/, fn ->
        Check.validate!(
          [entry(%{links: [%{label: " ", url: "https://a.example"}]})],
          @avatar_root
        )
      end

      assert_raise ArgumentError, ~r/malformed link/, fn ->
        Check.validate!([entry(%{links: ["https://a.example"]})], @avatar_root)
      end

      assert_raise ArgumentError, ~r/about must be markdown text/, fn ->
        Check.validate!([entry(%{about: 42})], @avatar_root)
      end
    end
  end

  describe "build!/2" do
    test "an author with no about text has no about_html" do
      assert [%{about_html: nil}] = Check.build!([entry()], @avatar_root)
    end

    test "renders the about markdown with raw HTML escaped" do
      [author] =
        Check.build!([entry(%{about: "Hi *there*.\n\n<script>alert(1)</script>"})], @avatar_root)

      assert author.about_html =~ "<em>there</em>"
      assert author.about_html =~ "&lt;script&gt;"
      refute author.about_html =~ "<script>"
    end

    test "an unsafe link in the about text fails the build" do
      assert_raise ArgumentError, fn ->
        Check.build!([entry(%{about: "[x](javascript:alert(1))"})], @avatar_root)
      end
    end
  end

  describe "all/0" do
    test "every author has https links, an existing local avatar and rendered about text" do
      for author <- Authors.all() do
        assert Check.validate!([author], @avatar_root) == [author]
        assert is_binary(author.about_html)
        refute inspect(author) =~ "@"
      end

      {:ok, cheezy} = Authors.fetch("cheezy")
      assert cheezy.about_html =~ "Cheezy is a nickname"
    end
  end
end
