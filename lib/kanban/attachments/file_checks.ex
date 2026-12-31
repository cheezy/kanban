defmodule Kanban.Attachments.FileChecks do
  @moduledoc """
  The checks every stored file passes, whichever row holds it: a task
  attachment (`Kanban.Attachments.TaskAttachment`) or a source file of a Jira
  import's rewrite (`Kanban.Imports.RewriteFile`). Both changesets call
  `cast_file/3`, so the two can never differ in what they accept.
  """

  import Ecto.Changeset

  alias Kanban.Attachments.ContentType
  alias Kanban.Attachments.Filename
  alias Kanban.Attachments.Limits
  alias Kanban.ChangesetText

  @file_fields [:filename, :content_type, :byte_size, :sha256]
  @sha256_format ~r/\A[0-9a-f]{64}\z/
  @mismatch "does not match the file contents"
  @head_bytes 512
  @chunk_bytes 65_536

  @typedoc """
  The file's bytes for the content check: the bytes themselves, or a
  `{:file, path}` to read them from (an upload's temporary file).
  """
  @type contents :: binary() | {:file, Path.t()}

  @doc """
  Casts `:filename`, `:content_type`, `:byte_size` and `:sha256`, and nothing
  else, from `attrs` onto `row`, and checks them against `sniff`, the file's
  contents. `row` is a struct with those four fields.

  The checks:

    * `filename` is sanitised by `Kanban.Attachments.Filename` and must stay
      visible.
    * `content_type` is normalised by `Kanban.Attachments.ContentType`
      (inferred from the extension when it is missing, empty or
      `application/octet-stream`), must be on the allow-list, and must agree
      with the file name's extension (`ContentType.extension_matches?/2`);
      otherwise "does not match the file extension" is added to
      `content_type`.
    * `sniff`, the file's contents, must agree with `content_type`; otherwise
      "does not match the file contents" is added to `content_type`. For an
      image or a PDF the head is enough: pass the first 512 bytes (or the
      whole file when it is smaller), or `{:file, path}`. A text type has no
      signature, so it is checked over the whole body: pass every byte (a
      binary whose size equals `byte_size`), or `{:file, path}` for a file
      of that size. A shorter binary gets "must be checked against the whole
      file", and a file that cannot be read gets "could not be checked".
    * `byte_size` is at least 1 and at most `Limits.max_file_bytes/0`.
    * `sha256` is exactly 64 lowercase hexadecimal characters.

  The error messages on `:filename`, `:content_type` and `:byte_size` are
  what `Kanban.Attachments.Pipeline` reads a refusal's reason from.
  """
  @spec cast_file(Ecto.Schema.t(), map(), contents()) :: Ecto.Changeset.t()
  def cast_file(row, attrs, sniff)
      when is_binary(sniff) or (is_tuple(sniff) and elem(sniff, 0) == :file) do
    row
    |> cast(attrs, @file_fields)
    |> validate_required([:filename, :byte_size, :sha256])
    |> put_filename()
    |> ChangesetText.validate_visible([:filename])
    |> put_content_type()
    |> validate_sniff(sniff)
    |> validate_number(:byte_size,
      greater_than: 0,
      less_than_or_equal_to: Limits.max_file_bytes()
    )
    |> validate_format(:sha256, @sha256_format, message: "must be 64 lowercase hex characters")
  end

  @doc """
  The image type the contents of the file at `path` show
  (`ContentType.image_type/1`), or `{:error, :type_not_allowed}` when they are
  no image an attachment may be.
  """
  @spec image_type(Path.t()) :: {:ok, String.t()} | {:error, :type_not_allowed | :unreadable}
  def image_type(path) do
    case read_head({:file, path}) do
      {:ok, head} -> image_verdict(ContentType.image_type(head))
      :error -> {:error, :unreadable}
    end
  end

  defp image_verdict(nil), do: {:error, :type_not_allowed}
  defp image_verdict(type), do: {:ok, type}

  @doc """
  The SHA-256 of the file at `path`, as 64 lowercase hexadecimal characters.
  The file is read in chunks, never whole.
  """
  @spec sha256(Path.t()) :: {:ok, String.t()} | {:error, :unreadable}
  def sha256(path) do
    digest =
      path
      |> File.stream!(@chunk_bytes)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    {:ok, Base.encode16(digest, case: :lower)}
  rescue
    File.Error -> {:error, :unreadable}
  end

  defp put_filename(changeset) do
    case fetch_change(changeset, :filename) do
      {:ok, name} -> put_sanitized_filename(changeset, Filename.sanitize(name))
      :error -> changeset
    end
  end

  defp put_sanitized_filename(changeset, {:ok, name}), do: put_change(changeset, :filename, name)

  defp put_sanitized_filename(changeset, {:error, _reason}),
    do: add_error(changeset, :filename, "is invalid")

  defp put_content_type(changeset) do
    filename = get_field(changeset, :filename)
    declared = get_field(changeset, :content_type)
    type = ContentType.normalize(declared, filename)

    cond do
      not ContentType.allowed?(type) ->
        add_error(changeset, :content_type, "is not an allowed type")

      not ContentType.extension_matches?(type, filename) ->
        add_error(changeset, :content_type, "does not match the file extension")

      true ->
        put_change(changeset, :content_type, type)
    end
  end

  defp validate_sniff(changeset, sniff) do
    if Keyword.has_key?(changeset.errors, :content_type) do
      changeset
    else
      check_contents(changeset, get_field(changeset, :content_type), sniff)
    end
  end

  defp check_contents(changeset, type, sniff) do
    case read_head(sniff) do
      {:ok, head} -> check_head(changeset, type, head, sniff)
      :error -> add_error(changeset, :content_type, "could not be checked")
    end
  end

  defp check_head(changeset, type, head, sniff) do
    cond do
      not ContentType.matches?(type, head) -> add_error(changeset, :content_type, @mismatch)
      ContentType.text?(type) -> check_text_body(changeset, type, sniff)
      true -> changeset
    end
  end

  defp check_text_body(changeset, type, sniff) do
    case text_body(type, sniff, get_field(changeset, :byte_size)) do
      :ok -> changeset
      :binary -> add_error(changeset, :content_type, @mismatch)
      :partial -> add_error(changeset, :content_type, "must be checked against the whole file")
      :unreadable -> add_error(changeset, :content_type, "could not be checked")
    end
  end

  defp read_head(sniff) when is_binary(sniff), do: {:ok, sniff}

  defp read_head({:file, path}) when is_binary(path) do
    case File.open(path, [:read, :binary], &IO.binread(&1, @head_bytes)) do
      {:ok, head} when is_binary(head) -> {:ok, head}
      {:ok, :eof} -> {:ok, ""}
      _error -> :error
    end
  end

  defp read_head(_sniff), do: :error

  defp text_body(type, sniff, size) when is_binary(sniff) and byte_size(sniff) == size,
    do: text_verdict(type, [sniff])

  defp text_body(_type, sniff, _size) when is_binary(sniff), do: :partial

  defp text_body(type, {:file, path}, size) do
    case File.stat(path) do
      {:ok, %File.Stat{type: :regular, size: ^size}} ->
        text_verdict(type, File.stream!(path, @chunk_bytes))

      {:ok, %File.Stat{type: :regular}} ->
        :partial

      _other ->
        :unreadable
    end
  end

  defp text_verdict(type, chunks),
    do: if(ContentType.body_matches?(type, chunks), do: :ok, else: :binary)
end
