defmodule Kanban.ProgramsDocsTest do
  @moduledoc """
  Keeps `docs/programs.md` in step with the shipped Programs feature: the API
  field names it lists, the statuses it names, and the modules and functions
  its developer section points at.
  """
  use ExUnit.Case, async: true

  alias Kanban.Programs.Program
  alias KanbanWeb.API.Me.ProgramJSON

  @doc_path Path.expand("../../docs/programs.md", __DIR__)
  @external_resource @doc_path
  @doc_text File.read!(@doc_path)

  defp section(heading) do
    [_before, rest] = String.split(@doc_text, "\n## #{heading}\n", parts: 2)
    rest |> String.split("\n## ", parts: 2) |> hd()
  end

  # Line wraps and list indentation collapse to single spaces.
  defp squish(text), do: String.replace(text, ~r/\s+/, " ")

  defp backticked(text) do
    ~r/`([^`]+)`/ |> Regex.scan(text, capture: :all_but_first) |> List.flatten()
  end

  defp existing_module!(name) do
    mod = Module.safe_concat([name])
    assert Code.ensure_loaded?(mod), "#{name} is not a module"
    mod
  rescue
    ArgumentError -> flunk("#{name} is not a module")
  end

  test "every field the API section lists for GET /api/me/programs is a key the API renders" do
    [list_bullet] =
      "The API"
      |> section()
      |> String.split("\n- ")
      |> Enum.filter(&String.starts_with?(&1, "`GET /api/me/programs` "))

    documented = list_bullet |> backticked() |> Enum.reject(&String.starts_with?(&1, "GET "))

    rendered =
      ProgramJSON.program(%{
        program: %Program{id: 1, name: "Launch", target_date: ~D[2027-01-01]},
        status: :on_track,
        estimated_completion_date: nil,
        target_count: 0,
        completed: 0,
        total: 0,
        owner: true
      })
      |> Map.keys()
      |> Enum.map(&Atom.to_string/1)

    assert documented != []
    assert documented -- rendered == []
  end

  test "the statuses section names each of the four derived statuses and the 15-point threshold" do
    statuses = section("Statuses")

    for label <- ["On track", "At risk", "Missed", "Complete"] do
      assert statuses =~ "**#{label}**"
    end

    assert statuses =~ "15 percentage points"
  end

  test "the pooled numbers section describes the throughput forecast estimate" do
    pooled = section("The pooled numbers")

    for text <- [
          "50th-percentile (p50) date",
          "at risk when that same date is after the target date",
          "falls back to the median lead-time",
          "the progress counts stay the viewer's own"
        ] do
      assert pooled =~ text, "The pooled numbers section does not say #{text}"
    end
  end

  test "programs docs pin the critical-path rule" do
    pooled = "The pooled numbers" |> section() |> squish()

    forecasting =
      "../../docs/forecasting.md" |> Path.expand(__DIR__) |> File.read!() |> squish()

    # docs/forecasting.md says the same thing.
    for text <- [
          "the later of the pooled estimate and the critical path",
          "outside the program",
          "The predecessor's own work is never added to the pool",
          "program with no member waiting on an incomplete predecessor is unchanged"
        ],
        {name, doc} <- [
          {"programs.md, The pooled numbers", pooled},
          {"forecasting.md", forecasting}
        ] do
      assert doc =~ text, "#{name} does not say #{inspect(text)}"
    end

    refute forecasting =~ "Programs are not chained"
  end

  test "every module and function the developer section names exists" do
    names = "For developers" |> section() |> backticked()

    for name <- names, String.starts_with?(name, "Kanban") do
      case Regex.run(~r/^(.+)\.([a-z_?!]+)\/(\d+)$/, name) do
        [_, module, fun, arity] ->
          mod = existing_module!(module)

          assert function_exported?(mod, String.to_existing_atom(fun), String.to_integer(arity)),
                 "#{name} is not exported"

        nil ->
          existing_module!(name)
      end
    end

    for name <- names, Regex.match?(~r/^[a-z_]+\/\d+$/, name) do
      [fun, arity] = String.split(name, "/")

      assert function_exported?(
               Kanban.Programs,
               String.to_existing_atom(fun),
               String.to_integer(arity)
             ),
             "Kanban.Programs.#{name} is not exported"
    end
  end
end
