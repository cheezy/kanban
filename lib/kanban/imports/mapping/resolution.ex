defmodule Kanban.Imports.Mapping.Resolution do
  @moduledoc """
  Which Jira resolutions close an issue without doing it
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 13.2). It reads only the
  name, so `Kanban.Imports.Mapping.Closed` can ask about a decoded issue and
  `Kanban.Imports.Rewrite.Split` about a staged one by the same rule.

  The name is untrusted Jira text: it is only compared with the names here.
  """

  @reasons %{
    "won't do" => :wontdo,
    "won't fix" => :wontdo,
    "declined" => :wontdo,
    "cannot reproduce" => :wontdo,
    "cancelled" => :cancelled,
    "canceled" => :cancelled,
    "duplicate" => :duplicate
  }

  @typedoc "Why an issue was closed without being done."
  @type reason :: :wontdo | :cancelled | :duplicate

  @doc """
  Why an issue with the resolution `name` was closed without being done,
  ignoring case and the spaces around the name:

    * *Won't Do*, *Won't Fix*, *Declined* and *Cannot Reproduce* are
      `:wontdo`
    * *Cancelled* is `:cancelled`
    * *Duplicate* is `:duplicate`
    * any other resolution, or none, is work that was done: nil

      iex> Kanban.Imports.Mapping.Resolution.reason(" won't do ")
      :wontdo
      iex> Kanban.Imports.Mapping.Resolution.reason("Fixed")
      nil
      iex> Kanban.Imports.Mapping.Resolution.reason(nil)
      nil
  """
  @spec reason(String.t() | nil) :: reason() | nil
  def reason(name) when is_binary(name) do
    # Jira sites also spell it with a typographic apostrophe.
    name = name |> String.trim() |> String.downcase() |> String.replace("’", "'")
    Map.get(@reasons, name)
  end

  def reason(_name), do: nil
end
