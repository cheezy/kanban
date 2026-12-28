defmodule Kanban.Imports.Report.SafeText do
  @moduledoc """
  Which titles, reasons and file names of a run may be kept after its staging is
  purged (`Kanban.Imports.Report.Ledger`) and written to a downloaded report
  (`Kanban.Imports.Report.Entries`). Pure.

  Text that looks like a credential (`Kanban.Tasks.CredentialShapes`) is
  neither. It is checked as it is and without its invisible characters, which
  can keep apart what a reader sees whole. A file's name is also checked as an
  upload of it would be stored.
  """

  alias Kanban.Attachments.Filename
  alias Kanban.Tasks.CredentialShapes

  # Control and format characters, but for the ones that part words on screen, and
  # the rest that Unicode has software show as nothing (`DI`, such as variation
  # selectors).
  @unseen ~r/(?![\t\r\n])[\p{Cc}\p{Cf}\p{DI}]/u

  @doc """
  `text`, a title or a reason, or nil when it is not text or looks like a
  credential.
  """
  @spec text(term()) :: String.t() | nil
  def text(text) when is_binary(text), do: if(credential?(text), do: nil, else: text)
  def text(_text), do: nil

  @doc """
  `name` as Jira gave it, or nil when it is not text or looks like a credential.
  """
  @spec raw_file_name(term()) :: String.t() | nil
  def raw_file_name(name) when is_binary(name),
    do: if(credential?(name) or stored_credential?(name), do: nil, else: name)

  def raw_file_name(_name), do: nil

  @doc """
  `name` as an upload of it would be stored, or nil when it has no such name or
  looks like a credential.
  """
  @spec file_name(term()) :: String.t() | nil
  def file_name(name) do
    with safe when is_binary(safe) <- raw_file_name(name),
         {:ok, clean} <- Filename.sanitize(safe) do
      clean
    else
      _unsafe_or_unstorable -> nil
    end
  end

  # The regex raises on text that is not valid UTF-8.
  defp credential?(text) do
    CredentialShapes.match?(text) or
      (String.valid?(text) and text |> String.replace(@unseen, "") |> CredentialShapes.match?())
  end

  defp stored_credential?(name) do
    case Filename.sanitize(name) do
      {:ok, clean} -> CredentialShapes.match?(clean)
      {:error, _reason} -> false
    end
  end
end
