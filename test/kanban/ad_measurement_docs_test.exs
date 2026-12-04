defmodule Kanban.AdMeasurementDocsTest do
  @moduledoc """
  Keeps the ad measurement docs in step with the code about which pages load
  which tag (W3025).

  `docs/google-ads.md`, `docs/meta-pixel.md` and `docs/analytics.md` each name
  the landing pages the Google tag and the Meta Pixel may load on. The code's
  list is `LANDING_PATHS` in `assets/js/google_ads_consent.js`, which
  `test/kanban_web/google_ads_routes_test.exs` and
  `test/kanban_web/meta_pixel_routes_test.exs` pin against the router. These
  tests fail when one of the docs' sections stops naming a page in that list,
  so the three docs cannot drift apart from each other or from the code.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  # Each doc section that lists the pages a tag loads on: {file, heading}.
  @sections [
    {"docs/google-ads.md", "## Which pages load the tag"},
    {"docs/meta-pixel.md", "## Which pages load the pixel"},
    {"docs/analytics.md", "## The Google Ads tag"},
    {"docs/analytics.md", "## The Meta Pixel tag"}
  ]

  @expected_paths [
    "/",
    "/pricing",
    "/resources",
    "/users/register",
    "/users/confirmation-pending"
  ]

  defp read!(relative), do: @root |> Path.join(relative) |> File.read!()

  # The text from `heading` up to the next heading of the same or a higher level.
  defp section!(relative, heading) do
    [_before, rest] = relative |> read!() |> String.split("\n" <> heading <> "\n", parts: 2)

    rest
    |> String.split(~r/\n#{"#" |> String.duplicate(heading_level(heading))} /, parts: 2)
    |> hd()
  end

  defp heading_level(heading),
    do: heading |> String.split(" ", parts: 2) |> hd() |> String.length()

  defp landing_paths_in_code do
    [_all, list] =
      Regex.run(
        ~r/export const LANDING_PATHS = \[(.*?)\]/s,
        read!("assets/js/google_ads_consent.js")
      )

    ~r/"([^"]+)"/ |> Regex.scan(list, capture: :all_but_first) |> List.flatten()
  end

  test "the code's landing pages are the five the docs describe" do
    assert Enum.sort(landing_paths_in_code()) == Enum.sort(@expected_paths)
  end

  for {file, heading} <- @sections do
    test "#{file} #{heading} names every landing page" do
      section = section!(unquote(file), unquote(heading))

      missing =
        Enum.reject(@expected_paths, &String.contains?(section, "`" <> &1 <> "`"))

      assert missing == [],
             "#{unquote(file)} (#{unquote(heading)}) does not name #{inspect(missing)}"
    end
  end
end
