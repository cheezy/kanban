defmodule Kanban.Imports.Sources.JiraCloud.Normalize.Values do
  @moduledoc """
  Reads single Jira values for `Kanban.Imports.Sources.JiraCloud.Normalize`:
  times, dates, ids, strings and people
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 8 and 14.6).

  Jira writes times with an offset and no colon (`2026-12-11T19:02:48.165-0500`).
  `utc/1` applies the offset through
  `Kanban.Workspaces.Export.Importer.Timestamps.to_utc/1`, the importer's
  existing rule, and returns the UTC `DateTime`. A time without an offset
  names no instant, so it reads as `nil`, as does anything malformed. Nothing
  here raises on a value of the wrong shape.
  """

  alias Kanban.Workspaces.Export.Importer.Timestamps

  @numeric_id ~r/\A[0-9]{1,18}\z/

  @doc """
  Returns the UTC instant an ISO 8601 time with an offset names, or `nil`.

      iex> Kanban.Imports.Sources.JiraCloud.Normalize.Values.utc("2024-01-15T10:30:00.000+0200")
      ~U[2024-01-15 08:30:00.000Z]

      iex> Kanban.Imports.Sources.JiraCloud.Normalize.Values.utc("2024-01-15T10:30:00")
      nil
  """
  @spec utc(term()) :: DateTime.t() | nil
  def utc(value) when is_binary(value) do
    case Timestamps.to_utc(%{"at" => value}) do
      %{"at" => %NaiveDateTime{} = naive} -> DateTime.from_naive!(naive, "Etc/UTC")
      _unchanged -> nil
    end
  end

  def utc(_value), do: nil

  @doc """
  Returns the `Date` an ISO 8601 date (`2027-01-31`) names, or `nil`.
  """
  @spec date(term()) :: Date.t() | nil
  def date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  def date(_value), do: nil

  @doc """
  Returns a Jira numeric id (a string of 1 to 18 digits) unchanged, or `nil`
  for anything else.
  """
  @spec numeric_id(term()) :: String.t() | nil
  def numeric_id(value) when is_binary(value) do
    if Regex.match?(@numeric_id, value), do: value
  end

  def numeric_id(_value), do: nil

  @doc """
  Returns `value` when it is a string, else `nil`.
  """
  @spec string(term()) :: String.t() | nil
  def string(value) when is_binary(value), do: value
  def string(_value), do: nil

  @doc """
  Returns a Jira user as `%{account_id, name, email}`, or `nil` when there is
  no user. `email` is `nil` when Jira does not give one, which the account's
  privacy settings often decide (section 15).

      iex> Kanban.Imports.Sources.JiraCloud.Normalize.Values.person(%{
      ...>   "accountId" => "5b10a2844c20165700ede21g",
      ...>   "displayName" => "Jane Doe"
      ...> })
      %{account_id: "5b10a2844c20165700ede21g", name: "Jane Doe", email: nil}
  """
  @spec person(term()) :: Kanban.Imports.Item.person() | nil
  def person(%{} = user) do
    %{
      account_id: string(user["accountId"]),
      name: string(user["displayName"]),
      email: email(user["emailAddress"])
    }
  end

  def person(_user), do: nil

  defp email(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      email -> email
    end
  end

  defp email(_value), do: nil
end
