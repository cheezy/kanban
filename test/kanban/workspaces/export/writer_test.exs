defmodule Kanban.Workspaces.Export.WriterTest do
  # async: false - tmp_export_dir/0 points the global :export_dir at its own
  # directory.
  use Kanban.DataCase, async: false

  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.WorkspaceExportFixtures

  alias Kanban.Attachments.Storage
  alias Kanban.AuditLog.Signing
  alias Kanban.Workspaces.Export.Serializer
  alias Kanban.Workspaces.Export.Writer

  setup do
    Map.put(export_org_fixture(), :export_dir, tmp_export_dir())
  end

  defp tmp_entries(dir) do
    case File.ls(dir) do
      {:ok, names} -> Enum.filter(names, &String.starts_with?(&1, ".tmp-"))
      {:error, :enoent} -> []
    end
  end

  defp mode(path), do: Bitwise.band(File.stat!(path).mode, 0o777)

  # Waits for the export directory to hold no scratch directory: the guard
  # removes it from its own process, after the owner's :DOWN arrives.
  defp eventually_no_tmp_entries(dir, tries \\ 100)
  defp eventually_no_tmp_entries(dir, 0), do: tmp_entries(dir)

  defp eventually_no_tmp_entries(dir, tries) do
    case tmp_entries(dir) do
      [] ->
        []

      _left ->
        Process.sleep(20)
        eventually_no_tmp_entries(dir, tries - 1)
    end
  end

  describe "create_tmp_dir/1" do
    test "creates a different owner-only directory with a random name each time", ctx do
      File.mkdir_p!(ctx.export_dir)

      assert {:ok, first} = Writer.create_tmp_dir(ctx.export_dir)
      assert {:ok, second} = Writer.create_tmp_dir(ctx.export_dir)

      assert first != second
      assert Path.dirname(first) == ctx.export_dir

      for path <- [first, second] do
        assert File.dir?(path)
        assert mode(path) == 0o700
        assert Path.basename(path) =~ ~r/\A\.tmp-[A-Za-z0-9_-]{22}\z/
      end
    end
  end

  describe "mkdir_exclusive/1" do
    test "refuses a path that already exists instead of reusing it", ctx do
      path = Path.join(ctx.export_dir, ".tmp-planted")
      File.mkdir_p!(path)
      File.chmod!(path, 0o755)

      assert {:error, :eexist} = Writer.mkdir_exclusive(path)
      assert mode(path) == 0o755
    end

    test "refuses a planted symlink and leaves its target alone", ctx do
      File.mkdir_p!(ctx.export_dir)
      target = Path.join(ctx.export_dir, "elsewhere")
      File.mkdir_p!(target)
      link = Path.join(ctx.export_dir, ".tmp-link")
      File.ln_s!(target, link)

      assert {:error, :eexist} = Writer.mkdir_exclusive(link)
      assert File.ls!(target) == []
    end
  end

  describe "write_archive/3" do
    test "two writes for the same workspace both succeed and leave no scratch directory",
         ctx do
      assert {:ok, %{path: first}} = Writer.write_archive(ctx.workspace, 1, ctx.export_dir)
      assert {:ok, %{path: second}} = Writer.write_archive(ctx.workspace, 2, ctx.export_dir)

      assert first != second
      assert File.regular?(first) and File.regular?(second)
      assert mode(first) == 0o600
      assert mode(Path.dirname(first)) == 0o700
      assert tmp_entries(ctx.export_dir) == []
    end

    test "removes the scratch directory when the write fails", ctx do
      # A file where the workspace's archive directory should go.
      File.mkdir_p!(ctx.export_dir)
      ctx.export_dir |> Path.join(Integer.to_string(ctx.workspace.id)) |> File.write!("")

      assert {:error, :storage_unavailable} =
               Writer.write_archive(ctx.workspace, 3, ctx.export_dir)

      assert tmp_entries(ctx.export_dir) == []
    end

    test "a process killed while it holds a write_archive scratch directory leaves no directory behind",
         ctx do
      use_hook_storage()
      ctx = seed_workspace(ctx)

      stored_attachment_fixture(ctx.first, "held", %{
        filename: "a.txt",
        content_type: "text/plain"
      })

      test_pid = self()

      # The blob copy runs after the snapshot transaction has ended, with the
      # entity files already in the scratch directory; the writer stops there.
      writer =
        spawn(fn ->
          Process.put(:on_stream, fn _key ->
            send(test_pid, :copying)
            Process.sleep(:infinity)
          end)

          Writer.write_archive(ctx.workspace, 5, ctx.export_dir)
        end)

      assert_receive :copying, 5_000
      assert [_one] = tmp_entries(ctx.export_dir)

      Process.exit(writer, :kill)

      assert eventually_no_tmp_entries(ctx.export_dir) == []
    end

    test "returns :export_failed and leaves nothing when the guard cannot start", ctx do
      supervisor = start_supervised!({Task.Supervisor, max_children: 0})

      assert {:error, :export_failed} =
               Writer.write_archive(ctx.workspace, 4, ctx.export_dir, supervisor: supervisor)

      assert tmp_entries(ctx.export_dir) == []
    end
  end

  describe "a hold's export (W2884)" do
    @manifest_keys ~w(format format_version schema instance exported_at notes app_version
                      workspace legal_hold_id board_ids requested_by requested_at counts files
                      skipped_attachments entries key_id)
    @unlisted ~w(manifest.json manifest.json.sig README.txt)

    # Signing config is global; every test here restores it.
    setup ctx do
      saved = Application.fetch_env(:kanban, Signing)

      on_exit(fn ->
        case saved do
          {:ok, config} -> Application.put_env(:kanban, Signing, config)
          :error -> Application.delete_env(:kanban, Signing)
        end
      end)

      ctx = seed_workspace(ctx)

      hold =
        legal_hold_fixture(ctx.organization, ctx.org_admin, %{
          matter_name: "Acme v. Initech",
          reason: "Keep the Initech contract records."
        })

      attachment =
        stored_attachment_fixture(ctx.first, "held bytes", %{
          filename: "a.txt",
          content_type: "text/plain"
        })

      Map.merge(ctx, %{hold: hold, attachment: attachment})
    end

    defp hold_opts(ctx) do
      [
        legal_hold_id: ctx.hold.id,
        board_ids: [ctx.alpha.id],
        requested_by: %{user_id: ctx.org_admin.id, email: ctx.org_admin.email},
        requested_at: ~U[2026-12-01 10:00:00Z]
      ]
    end

    defp hold_archive(ctx, export_id) do
      assert {:ok, result} =
               Writer.write_archive(ctx.workspace, export_id, ctx.export_dir, hold_opts(ctx))

      files = raw_archive(result.path)
      {result, files, Jason.decode!(files["manifest.json"])}
    end

    defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

    # Every listed entry names a file of the archive with its real size and hash.
    defp assert_entries_match(manifest, files) do
      for %{"name" => name, "bytes" => bytes, "sha256" => hash} <- manifest["entries"] do
        assert Map.has_key?(files, name), "#{name} is listed but not in the archive"
        assert byte_size(files[name]) == bytes, "#{name} size"
        assert sha256(files[name]) == hash, "#{name} sha256"
      end
    end

    test "a signed hold export's manifest has the schema, instance, hold, boards, requester, key_id and every other file's size and SHA-256",
         ctx do
      {result, files, manifest} = hold_archive(ctx, 21)
      key_id = Signing.current_key().key_id

      ordered = Jason.decode!(files["manifest.json"], objects: :ordered_objects)
      assert Enum.map(ordered.values, &elem(&1, 0)) == @manifest_keys

      assert manifest["format"] == Serializer.format()
      assert manifest["format_version"] == 3
      assert manifest["schema"] == "stride.legal-hold-export.v1"
      assert manifest["instance"] == KanbanWeb.Endpoint.host()
      assert manifest["workspace"] == %{"id" => ctx.workspace.id, "name" => ctx.workspace.name}
      assert manifest["legal_hold_id"] == ctx.hold.id
      assert manifest["board_ids"] == [ctx.alpha.id]

      assert manifest["requested_by"] == %{
               "user_id" => ctx.org_admin.id,
               "email" => ctx.org_admin.email
             }

      assert manifest["requested_at"] == "2026-12-01T10:00:00Z"
      assert manifest["key_id"] == key_id
      assert result.signed_key_id == key_id
      assert manifest["counts"]["legal_hold"] == 1
      assert manifest["files"] == 3 |> Serializer.entities() |> Enum.map(&Serializer.file_name/1)
      assert manifest["notes"]["exported_at"] =~ "start of the database snapshot"
      assert manifest["notes"]["attachments"] =~ "copied after the snapshot"

      assert_entries_match(manifest, files)
      assert byte_size(files["manifest.json.sig"]) == 64
      assert Signing.verify(files["manifest.json"], files["manifest.json.sig"], key_id)
      assert files["README.txt"] =~ key_id

      # The manifest, signature and README name no matter and carry no reason.
      for name <- @unlisted do
        refute files[name] =~ "Acme v. Initech", "#{name} names the matter"
        refute files[name] =~ "Initech contract", "#{name} carries the reason"
      end
    end

    test "the manifest lists every other file, attachments included, and leaves out manifest.json.sig and README.txt",
         ctx do
      changed =
        stored_attachment_fixture(ctx.first, "will change", %{
          filename: "b.txt",
          content_type: "text/plain"
        })

      # Its blob no longer matches its row, so it is left out as changed.
      :ok = Storage.put(changed.storage_key, {:binary, "changed"})

      {_result, files, manifest} = hold_archive(ctx, 22)
      listed = Enum.map(manifest["entries"], & &1["name"])

      assert Serializer.blob_entry_name(ctx.attachment.id) in listed
      refute Serializer.blob_entry_name(changed.id) in listed
      assert manifest["skipped_attachments"] == [%{"id" => changed.id, "reason" => "changed"}]

      for name <- @unlisted, do: refute(name in listed)

      assert Enum.sort(listed ++ @unlisted) == files |> Map.keys() |> Enum.sort()
      assert_entries_match(manifest, files)
    end

    test "with no signing key the archive is unsigned, has no signature or README, and still lists every file's hash",
         ctx do
      Application.put_env(:kanban, Signing, [])

      {result, files, manifest} = hold_archive(ctx, 23)

      assert result.signed_key_id == nil
      assert manifest["key_id"] == nil
      refute Map.has_key?(files, "manifest.json.sig")
      refute Map.has_key?(files, "README.txt")

      listed = Enum.map(manifest["entries"], & &1["name"])
      assert Enum.sort(listed ++ ["manifest.json"]) == files |> Map.keys() |> Enum.sort()
      assert Serializer.blob_entry_name(ctx.attachment.id) in listed
      assert_entries_match(manifest, files)
    end

    test "an ordinary export's manifest and entries are unchanged and it is never signed", ctx do
      assert {:ok, result} = Writer.write_archive(ctx.workspace, 24, ctx.export_dir)
      files = raw_archive(result.path)
      manifest = Jason.decode!(files["manifest.json"])

      assert result.signed_key_id == nil

      assert manifest |> Map.keys() |> Enum.sort() ==
               ~w(app_version counts exported_at files format format_version workspace)

      assert manifest["format_version"] == 2
      assert manifest["workspace"] == %{"name" => ctx.workspace.name}

      assert files |> Map.keys() |> Enum.sort() ==
               Enum.sort(
                 Serializer.file_names() ++ [Serializer.blob_entry_name(ctx.attachment.id)]
               )
    end
  end
end
