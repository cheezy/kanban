defmodule Kanban.Retention.Step do
  @moduledoc """
  Runs one step of `Kanban.Retention.PurgeWorker` so that a database failure
  ends only that step: the error is logged by its code and the step returns
  `:error`, which the caller names in `failed_steps` while the other steps
  still run.
  """

  require Logger

  @doc """
  Runs `fun` and returns its result, or `:error` when it raises a
  `Postgrex.Error` or a `DBConnection.ConnectionError`. The log line carries
  the step and the SQLSTATE (or the exception type), both code-defined and
  never row data.
  """
  @spec run(term(), (-> result)) :: result | :error when result: term()
  def run(step, fun) when is_function(fun, 0) do
    fun.()
  rescue
    error in [Postgrex.Error, DBConnection.ConnectionError] ->
      log_failure(step, error)
      :error
  end

  @doc """
  Logs a step that failed with `error`, an exception a function returned
  instead of raising, as `run/2` logs one it rescues: by the SQLSTATE, or by
  the exception type when there is none, never by the message.
  """
  @spec log_failure(term(), Exception.t()) :: :ok
  def log_failure(step, error) when is_exception(error),
    do:
      Logger.error("retention purge failed step=#{inspect(step)} reason=#{failure_reason(error)}")

  @doc """
  Logs a step whose function returned `{:error, reason}`, never with the
  reason, which can carry a changeset. A rescued `:error` was already logged
  by `run/2`.
  """
  @spec log_refused(term(), :error | {:error, term()}) :: :ok
  def log_refused(_step, :error), do: :ok

  def log_refused(step, {:error, _reason}),
    do: Logger.error("retention purge failed step=#{inspect(step)} reason=refused")

  # Postgrex names a standard SQLSTATE in `code` and leaves it nil for a
  # custom one such as KLH01, which is only in `pg_code`.
  defp failure_reason(%Postgrex.Error{postgres: %{code: code}}) when not is_nil(code), do: code

  defp failure_reason(%Postgrex.Error{postgres: %{pg_code: pg_code}}) when is_binary(pg_code),
    do: pg_code

  defp failure_reason(%module{}), do: inspect(module)
end
