defmodule KanbanWeb.PageReads do
  @moduledoc """
  Watches what a LiveView under test reads: makes a change at the moment it has
  read a table, to test that the page does not miss a change made while it
  loads, and counts its reads, to test that it reads no more than it must.
  """

  @doc """
  Runs `fun` once, in the connected page's process, right after its first query
  of `source` (a table's name), and then sends the test `{:page_read, source}`.
  The static page, which is rendered in the test's own process, is left alone.

  Call it before `Phoenix.LiveViewTest.live/2`, from a test that is not async,
  and assert that the message came: a handler that raises is dropped silently.
  """
  @spec after_page_reads(String.t(), (-> term())) :: :ok
  def after_page_reads(source, fun) when is_binary(source) and is_function(fun, 0) do
    handler = "page-reads-#{System.unique_integer([:positive])}"
    config = %{handler: handler, test: self(), source: source, fun: fun}

    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], &__MODULE__.on_query/4, config)
    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc """
  How many queries of `source` the page `pid` makes while `fun` runs and the
  messages it leaves in the page's mailbox are handled.
  """
  @spec count_page_reads(pid(), String.t(), (-> term())) :: non_neg_integer()
  def count_page_reads(pid, source, fun) when is_pid(pid) and is_function(fun, 0) do
    handler = "count-page-reads-#{System.unique_integer([:positive])}"
    config = %{handler: handler, test: self(), source: source, pid: pid}

    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], &__MODULE__.on_read/4, config)
    fun.()
    :sys.get_state(pid)
    :telemetry.detach(handler)
    count_messages(handler, 0)
  end

  defp count_messages(handler, count) do
    receive do
      {:page_read, ^handler} -> count_messages(handler, count + 1)
    after
      0 -> count
    end
  end

  @doc false
  def on_read(_event, _measurements, %{source: source}, %{source: source, pid: pid} = config) do
    if self() == pid, do: send(config.test, {:page_read, config.handler})
  end

  def on_read(_event, _measurements, _metadata, _config), do: :ok

  @doc false
  def on_query(_event, _measurements, %{source: source}, %{source: source, test: test} = config) do
    if test in Process.get(:"$callers", []) do
      :telemetry.detach(config.handler)
      config.fun.()
      send(test, {:page_read, source})
    end
  end

  def on_query(_event, _measurements, _metadata, _config), do: :ok
end
