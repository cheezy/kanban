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

    # W2982: the estimate is the stored p50 date with a lead-time fallback, and
    # the throughput backfill runs on deploy with the manual command kept.
    test "describes the stored p50 estimate and its lead-time fallback", %{doc: doc} do
      section = section!(doc, "Feature flag")

      assert section =~ ~r/estimated completion date is its stored p50 date/
      assert section =~ ~r/at-risk is derived from\s+that same date/
      assert section =~ "Kanban.Targets.ForecastEstimates"
      assert section =~ ~r/no stored row, a row with no p50\s+date, or a stale row/
      assert section =~ ~r/`beyond_horizon` row/
      assert section =~ ~r/median\s+lead-time estimate/
    end

    # W2983: the doc says which web surfaces show the estimate and that each
    # decides a slip with the same function the at-risk badge is derived from.
    test "describes what the web shows and names the shared slip comparison", %{doc: doc} do
      section = section!(doc, "Feature flag")

      assert section =~ ~r/targets and programs strip cards/
      assert section =~ ~r/risk explainer/
      assert section =~ "`:estimated_completion_date`"
      assert section =~ "`Kanban.Targets.Status.slipped?/2`"
      assert Code.ensure_loaded?(Kanban.Targets.Status)
      assert function_exported?(Kanban.Targets.Status, :slipped?, 2)
      assert section =~ ~r/No\s+range or percentile is shown\./
    end

    # W3166: a dependent's trials start when its predecessors finish, and a
    # recompute fans out to dependents, never to predecessors.
    test "describes the start-day chaining of a dependent's trials", %{doc: doc} do
      section = section!(doc, "The model")

      assert section =~
               ~r/each trial starts\s+on the day of the recompute, or for a target with predecessors on the day\s+they finish in that trial/

      assert section =~
               ~r/each trial of its forecast starts on the latest finish day of its direct\s+predecessors in that same trial/

      assert section =~ "`Kanban.Forecasts.Chain`"
      assert Code.ensure_loaded?(Kanban.Forecasts.Chain)
      assert function_exported?(Kanban.Forecasts.Chain, :start_days, 3)
      assert section =~ ~r/later of the pooled estimate and the critical path/
      assert section =~ "`Kanban.Forecasts.ProgramChain`"
      assert Code.ensure_loaded?(Kanban.Forecasts.ProgramChain)
      assert section =~ "[Target Dependencies](target-dependencies.md)"
    end

    test "describes the recompute fan-out to dependents", %{doc: doc} do
      section = section!(doc, "Triggers")

      assert section =~ ~r/every active target that depends on it directly or through a chain/
      assert section =~ "`Kanban.Forecasts.subjects_for_task/1`"
      assert Code.ensure_loaded?(Kanban.Forecasts)
      assert function_exported?(Kanban.Forecasts, :subjects_for_task, 1)
      assert section =~ ~r/Its predecessors are never enqueued/
      assert section =~ "### After a dependency change"
      assert section =~ "`Kanban.Forecasts.Worker.enqueue_for_target/1`"
      assert function_exported?(Worker, :enqueue_for_target, 1)
      assert section =~ ~r/The predecessor is not enqueued/
    end

    test "says the dependencies flag hides the feature but not its effect", %{doc: doc} do
      section = section!(doc, "Feature flag")

      assert section =~ "`:target_dependencies`"

      assert section =~
               ~r/run with the flag on or off, so turning it off keeps the edges\s+and every estimate they move/
    end

    test "describes the backfill as automatic on deploy and keeps the manual command",
         %{doc: doc} do
      section = section!(doc, "Backfilling throughput")

      assert section =~ "Backfill is automatic on deploy"
      assert section =~ ~r/enqueues a recompute of every active target and program/
      assert section =~ "Kanban.Metrics.ThroughputRollupWorker.enqueue_backfill()"
      assert section =~ ~r/restored from an older backup/
    end
  end

  # The body of the `## heading` section, up to the next `## ` heading.
  defp section!(doc, heading) do
    [_, body] = Regex.run(~r/^## #{Regex.escape(heading)}\n(.*?)(?=^## |\z)/ms, doc)
    body
  end
end
