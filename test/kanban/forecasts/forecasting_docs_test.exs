defmodule Kanban.Forecasts.ForecastingDocsTest do
  @moduledoc """
  Keeps the numbers `docs/forecasting.md` states about the forecast worker in
  step with `Kanban.Forecasts.Worker` and the Oban queue config (W2981).

  The debounce and chunk size are module attributes, so they are read from the
  worker's own function docs, which interpolate them.
  """
  use ExUnit.Case, async: true

  alias Kanban.Forecasts.Worker

  @doc_path Path.expand("../../../docs/forecasting.md", __DIR__)
  @words %{"two" => 2, "three" => 3, "four" => 4, "five" => 5, "ten" => 10}

  setup_all do
    {:docs_v1, _, _, _, _, _, functions} = Code.fetch_docs(Worker)

    function_doc = fn name, arity ->
      Enum.find_value(functions, fn
        {{:function, ^name, ^arity}, _, _, %{"en" => text}, _} -> text
        _other -> nil
      end)
    end

    %{
      doc: File.read!(@doc_path),
      opts: Worker.__opts__(),
      enqueue_doc: function_doc.(:enqueue_for_completed_task, 1),
      sweep_doc: function_doc.(:enqueue_all_active, 0)
    }
  end

  defp integer!(text, regex) do
    [_, value] = Regex.run(regex, text)
    String.to_integer(value)
  end

  describe "docs/forecasting.md" do
    test "states the debounce the worker schedules with",
         %{doc: doc, opts: opts, enqueue_doc: enqueue_doc} do
      debounce = integer!(enqueue_doc, ~r/(\d+) seconds out/)

      assert integer!(doc, ~r/The job is scheduled (\d+) seconds out/) == debounce

      assert integer!(doc, ~r/unique on its kind and id for (\d+)\s+seconds/) ==
               opts[:unique][:period]
    end

    test "states the unique states the worker declares", %{doc: doc, opts: opts} do
      assert opts[:unique][:states] == [:available, :scheduled]
      assert doc =~ ~r/over the `available` and `scheduled` states/
      assert doc =~ ~r/`executing` is deliberately not in those states/
    end

    test "states the sweep's chunk size", %{doc: doc, sweep_doc: sweep_doc} do
      chunk = integer!(sweep_doc, ~r/in chunks of (\d+)/)

      assert integer!(doc, ~r/`Oban.insert_all\/1` in chunks of (\d+)/) == chunk
    end

    test "states the attempts the worker allows", %{doc: doc, opts: opts} do
      [_, word] = Regex.run(~r/up to (\w+) attempts in all/, doc)

      assert @words[word] == opts[:max_attempts]
    end

    test "states the forecasts queue depth", %{doc: doc, opts: opts} do
      depth =
        :kanban
        |> Application.fetch_env!(Oban)
        |> Keyword.fetch!(:queues)
        |> Keyword.fetch!(opts[:queue])

      assert integer!(doc, ~r/`:forecasts` queue has a depth of (\d+)/) == depth
      [_, word] = Regex.run(~r/at most\s+(\w+) simulations run at once/, doc)
      assert @words[word] == depth
    end
  end
end
