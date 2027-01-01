defmodule Kanban.PartitionTimesFormatter do
  @moduledoc """
  An ExUnit formatter that writes how many seconds each test file took, for
  `test/partitioned_test.sh --record-times`.

  Each line of `$PARTITION_TIMES_FILE` is the file's serial seconds, its async
  seconds and its path, with tabs between them. A file can hold both kinds of
  module.

  A serial module counts from its start to its end, because nothing runs beside
  it: its `setup_all` and the teardown after each test, which ExUnit leaves out
  of a test's time, hold the partition up too. An async module counts the time
  of its tests.
  """
  use GenServer

  @impl true
  def init(_opts) do
    {:ok, %{path: System.get_env("PARTITION_TIMES_FILE"), files: %{}, async: %{}, started: nil}}
  end

  # Serial modules run one at a time, so the last start is the one that ends next.
  @impl true
  def handle_cast({:module_started, _module}, state),
    do: {:noreply, %{state | started: System.monotonic_time(:microsecond)}}

  # ExUnit gives only a test that ran the async tag, not a skipped or excluded
  # one, and gives the module none.
  def handle_cast({:test_finished, %ExUnit.Test{tags: %{async: async}} = test}, state) do
    state = put_in(state.async[test.module], async)
    {:noreply, if(async, do: add(state, test.tags.file, :async, test.time), else: state)}
  end

  def handle_cast({:module_finished, %ExUnit.TestModule{name: name, file: file}}, state) do
    case state.async[name] do
      false ->
        time = System.monotonic_time(:microsecond) - state.started
        {:noreply, add(state, file, :serial, time)}

      _async_or_no_test_ran ->
        {:noreply, state}
    end
  end

  def handle_cast({:suite_finished, _times}, %{path: path, files: files} = state) do
    File.write!(path, Enum.map(files, &line/1))
    {:noreply, state}
  end

  def handle_cast(_event, state), do: {:noreply, state}

  defp add(state, file, kind, time) do
    file = Path.relative_to_cwd(file)

    times =
      state.files |> Map.get(file, %{serial: 0, async: 0}) |> Map.update!(kind, &(&1 + time))

    put_in(state.files[file], times)
  end

  defp line({file, %{serial: serial, async: async}}),
    do: [seconds(serial), "\t", seconds(async), "\t", file, "\n"]

  defp seconds(microseconds), do: :erlang.float_to_binary(microseconds / 1_000_000, decimals: 2)
end
