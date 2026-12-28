defmodule Kanban.RunArchiveFixtures do
  @moduledoc """
  A stored Jira data archive (`Kanban.Imports.Archive`) for tests.

  `archive_storage/1` is a setup callback for `@moduletag :tmp_dir` tests:
  stored files and scratch directories go under the test's own directory. It
  changes application settings, so such tests must be `async: false`.
  """

  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunArchive
  alias Kanban.Repo

  @doc "Points the local storage and the scratch directory at the test's `tmp_dir`."
  def archive_storage(%{tmp_dir: tmp_dir}) do
    export_dir = Path.join(tmp_dir, "exports")
    put_env(Local, root: Path.join(tmp_dir, "blobs"))
    put_env(:export_dir, export_dir)
    %{export_dir: export_dir}
  end

  defp put_env(key, value) do
    previous = Application.fetch_env(:kanban, key)
    Application.put_env(:kanban, key, value)

    ExUnit.Callbacks.on_exit(fn ->
      case previous do
        {:ok, original} -> Application.put_env(:kanban, key, original)
        :error -> Application.delete_env(:kanban, key)
      end
    end)
  end

  @doc """
  Inserts the archive row of `run` without storing a file. `overrides` may set
  any field.
  """
  def run_archive_fixture(%Run{id: run_id}, overrides \\ %{}) do
    %RunArchive{
      run_id: run_id,
      item_count: 12,
      byte_size: 2_048,
      sha256: String.duplicate("a", 64),
      storage_key: "imports/#{run_id}/#{Ecto.UUID.generate()}"
    }
    |> struct!(Map.new(overrides))
    |> Repo.insert!()
  end

  @doc "Inserts the archive row of `run` and stores a gzip file of `items`, one per line."
  def stored_archive_fixture(%Run{} = run, items \\ [%{"external_id" => "10001"}]) do
    data = items |> Enum.map(&[Jason.encode!(&1), ?\n]) |> :zlib.gzip()

    archive =
      run_archive_fixture(run, %{
        item_count: length(items),
        byte_size: byte_size(data),
        sha256: sha256(data)
      })

    :ok = Storage.put(archive.storage_key, {:binary, data})
    archive
  end

  @doc "The archive row of `run`, or nil."
  def archive_of(%Run{id: run_id}), do: Repo.get_by(RunArchive, run_id: run_id)

  @doc "The stored bytes of `archive`."
  def archive_bytes(%RunArchive{storage_key: key}) do
    {:ok, chunks} = Storage.stream(key)
    chunks |> Enum.to_list() |> IO.iodata_to_binary()
  end

  @doc "The unpacked text of `archive`."
  def archive_text(%RunArchive{} = archive), do: archive |> archive_bytes() |> :zlib.gunzip()

  @doc "The issues in `archive`, one decoded map per line."
  def archive_items(%RunArchive{} = archive), do: archive |> archive_text() |> decode_lines()

  @doc "Decodes JSON lines."
  def decode_lines(text),
    do: text |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

  @doc "The lowercase hex SHA-256 of `data`."
  def sha256(data), do: :sha256 |> :crypto.hash(data) |> Base.encode16(case: :lower)
end
