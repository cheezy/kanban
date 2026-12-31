defmodule Kanban.Attachments.FileChecksTest do
  @moduledoc """
  The checks of a file on disk: its image type and its digest. The changeset
  rules are tested with the schemas that share them.
  """
  use ExUnit.Case, async: true

  import Kanban.AttachmentsFixtures, only: [sha256_hex: 1, tiny_png: 0]

  alias Kanban.Attachments.FileChecks

  @moduletag :tmp_dir

  defp file(dir, bytes) do
    path = Path.join(dir, "file")
    File.write!(path, bytes)
    path
  end

  describe "image_type/1" do
    test "is read from the contents", %{tmp_dir: dir} do
      assert dir |> file(tiny_png()) |> FileChecks.image_type() == {:ok, "image/png"}
    end

    test "refuses a file that is no image, and an empty one", %{tmp_dir: dir} do
      for bytes <- ["<html></html>", "%PDF-1.7", ""] do
        assert dir |> file(bytes) |> FileChecks.image_type() == {:error, :type_not_allowed}
      end
    end

    test "a file that is gone is unreadable", %{tmp_dir: dir} do
      assert dir |> Path.join("gone") |> FileChecks.image_type() == {:error, :unreadable}
    end
  end

  describe "sha256/1" do
    test "is the digest of the whole file, longer than one read or empty", %{tmp_dir: dir} do
      for bytes <- ["", "short", String.duplicate("long ", 50_000)] do
        assert dir |> file(bytes) |> FileChecks.sha256() == {:ok, sha256_hex(bytes)}
      end
    end

    test "a file that is gone is unreadable", %{tmp_dir: dir} do
      assert dir |> Path.join("gone") |> FileChecks.sha256() == {:error, :unreadable}
    end
  end
end
