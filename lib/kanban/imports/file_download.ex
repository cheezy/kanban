defmodule Kanban.Imports.FileDownload do
  @moduledoc """
  One Jira attachment downloaded to a temporary file, and the Stride users
  who uploaded some attachments, for the two jobs that copy files from Jira:
  `Kanban.Imports.Rewrite.FileCopy` and `Kanban.Imports.Attachments`.

  Every byte comes through
  `Kanban.Imports.Sources.JiraCloud.Client.download/4`: over the pinned
  connection to the connection's own site, never an address Jira gave, and
  any redirect is an error. Names and sizes come from Jira and are untrusted:
  nothing here logs one.
  """

  alias Kanban.Attachments.Limits
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Item
  alias Kanban.Imports.People
  alias Kanban.Imports.Sources.JiraCloud.Client

  @typedoc "The Stride user id of each matched uploader, by the email Jira gave."
  @type uploaders :: %{optional(String.t()) => integer()}

  @doc """
  Downloads `attachment` to a temporary file and returns what `fun` returns
  for its path. The file is removed however this ends.

  Reading stops past the size Jira gave for the file, or past the size limit
  (`{:error, {:jira, :body_too_large}}`), and a body shorter than Jira's size
  is `{:error, {:jira, :incomplete}}`. The client's other errors come back as
  `{:error, {:jira, reason}}`, all of them for
  `Kanban.Imports.Rewrite.SourceFiles.classify/1`.
  """
  @spec with_file(Connection.t(), Item.attachment(), (Path.t() -> result)) ::
          result | {:error, {:jira, term()}}
        when result: term()
  def with_file(%Connection{} = connection, attachment, fun) when is_function(fun, 1) do
    with_temporary_file(fn path ->
      with {:ok, _bytes} <- download(connection, attachment, path), do: fun.(path)
    end)
  end

  defp download(connection, attachment, path) do
    size = attachment[:size]
    limit = min(size || Limits.max_file_bytes(), Limits.max_file_bytes())

    case Client.download(connection, attachment.external_id, path, limit) do
      {:ok, bytes} when is_integer(size) and bytes < size -> {:error, {:jira, :incomplete}}
      {:ok, bytes} -> {:ok, bytes}
      {:error, reason} -> {:error, {:jira, reason}}
    end
  end

  # Plug removes the file too when the job's process ends without getting here.
  defp with_temporary_file(fun) do
    case Plug.Upload.random_file("stride-jira") do
      {:ok, path} ->
        try do
          fun.(path)
        after
          Plug.Upload.delete(path)
        end

      _no_file ->
        {:error, {:jira, :unwritable}}
    end
  end

  @doc """
  The Stride user of each uploader of `attachments`, by the same email
  matching as assignees (`Kanban.Imports.People.match/3`).
  """
  @spec uploaders(Fetch.access(), [Item.attachment()]) :: uploaders()
  def uploaders(%{workspace: workspace, creator: creator}, attachments) do
    people =
      for %{author: %{email: email} = author} <- attachments,
          is_binary(email),
          uniq: true,
          do: Map.merge(author, %{roles: [], issues: 0})

    %{matched: matched} = People.match(workspace, people, creator)
    Map.new(matched, &{&1.person.email, &1.user_id})
  end

  @doc "The matched user id of the uploader of `attachment`, or nil."
  @spec uploader_id(uploaders(), Item.attachment()) :: integer() | nil
  def uploader_id(uploaders, %{author: %{email: email}}), do: Map.get(uploaders, email)
  def uploader_id(_uploaders, _attachment), do: nil
end
