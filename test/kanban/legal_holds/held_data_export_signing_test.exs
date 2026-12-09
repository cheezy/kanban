defmodule Kanban.LegalHolds.HeldDataExportSigningTest do
  @moduledoc """
  Signing the held-data export (W2884): the export worker writes a hold's
  archive whose `manifest.json.sig` verifies against the published key and
  whose manifest hashes every other file; a key change during the build fails
  it as `signing_key_changed`; and the README's own OpenSSL 3 commands verify
  it.

  Not async: the signing key is global config, hold rows can never be
  deleted, and tmp_export_dir/0 points the global :export_dir at its own
  directory.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query, only: [where: 3]
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.WorkspaceExportFixtures

  alias Kanban.AuditLog.Signing
  alias Kanban.LegalHolds
  alias Kanban.Repo
  alias Kanban.Workspaces.Export.WorkspaceExport

  @moduletag :tmp_dir

  setup ctx do
    saved = Application.fetch_env(:kanban, Signing)

    on_exit(fn ->
      case saved do
        {:ok, config} -> Application.put_env(:kanban, Signing, config)
        :error -> Application.delete_env(:kanban, Signing)
      end
    end)

    ctx = Map.merge(ctx, seed_workspace(export_org_fixture()))

    attachment =
      stored_attachment_fixture(ctx.first, "held bytes", %{
        filename: "a.txt",
        content_type: "text/plain"
      })

    hold =
      legal_hold_fixture(ctx.organization, ctx.org_admin, %{
        matter_name: "Acme v. Initech",
        scope_type: :board,
        scope_id: ctx.alpha.id
      })

    ctx
    |> Map.merge(%{hold: hold, attachment: attachment, export_dir: tmp_export_dir()})
    |> Map.put(:scope, user_scope_fixture(ctx.org_admin))
  end

  defp export!(ctx) do
    {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, ctx.hold.id)
    Oban.drain_queue(queue: :workspace_exports)
    Repo.get!(WorkspaceExport, export.id)
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp flip_first_byte(<<first, rest::binary>>), do: <<Bitwise.bxor(first, 1), rest::binary>>

  defp entry(manifest, name), do: Enum.find(manifest["entries"], &(&1["name"] == name))

  # Runs `fun` once, in the test process, at the build's first read of tasks:
  # the key was taken when the build started, and the manifest is not yet
  # signed.
  defp on_first_tasks_read(fun) do
    test_pid = self()
    handler_id = "held-export-first-read-#{System.unique_integer([:positive])}"
    fired = :counters.new(1, [])

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and tasks_read?(metadata) and :counters.get(fired, 1) == 0 do
          :counters.add(fired, 1, 1)
          fun.()
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp tasks_read?(%{source: "tasks", query: "SELECT" <> _rest}), do: true
  defp tasks_read?(_metadata), do: false

  test "manifest.json.sig verifies against the published key, and a changed file or manifest fails",
       ctx do
    export = export!(ctx)
    assert export.status == "succeeded"

    files = raw_archive(export.file_path)
    bytes = files["manifest.json"]
    signature = files["manifest.json.sig"]
    manifest = Jason.decode!(bytes)
    key_id = manifest["key_id"]

    assert key_id == Signing.current_key().key_id
    assert export.signed_key_id == key_id
    assert manifest["legal_hold_id"] == ctx.hold.id
    assert manifest["board_ids"] == [ctx.alpha.id]
    assert manifest["requested_by"]["user_id"] == ctx.org_admin.id

    {:ok, %{public_key: public_key}} = Signing.find_published(key_id)
    assert :crypto.verify(:eddsa, :none, bytes, signature, [public_key, :ed25519])
    assert Signing.verify(bytes, signature, key_id)

    for %{"name" => name, "sha256" => hash} <- manifest["entries"] do
      assert sha256(files[name]) == hash, name
    end

    refute bytes |> flip_first_byte() |> Signing.verify(signature, key_id)
    refute sha256(flip_first_byte(files["tasks.json"])) == entry(manifest, "tasks.json")["sha256"]

    blob = "attachments/#{ctx.attachment.id}"
    refute sha256(flip_first_byte(files[blob])) == entry(manifest, blob)["sha256"]
  end

  test "a key change during the build fails the export with signing_key_changed", ctx do
    on_first_tasks_read(fn ->
      Application.put_env(:kanban, Signing, private_key: :crypto.strong_rand_bytes(32))
    end)

    log = capture_log(fn -> assert %{status: "failed"} = export!(ctx) end)

    [export] =
      WorkspaceExport
      |> where([e], e.legal_hold_id == ^ctx.hold.id)
      |> Repo.all()

    assert export.error == "signing_key_changed"
    assert export.file_path == nil
    assert export.signed_key_id == nil

    assert log =~ "workspace export #{export.id} failed: signing_key_changed"
    refute log =~ ctx.export_dir
    refute log =~ "Acme v. Initech"

    assert ctx.export_dir
           |> Path.join("**/*")
           |> Path.wildcard(match_dot: true)
           |> Enum.reject(&File.dir?/1) ==
             []
  end

  test "a key removed during the build fails the export with signing_key_changed", ctx do
    on_first_tasks_read(fn -> Application.put_env(:kanban, Signing, []) end)

    capture_log(fn -> assert %{status: "failed", error: "signing_key_changed"} = export!(ctx) end)
  end

  @tag :openssl3
  test "OpenSSL 3 verifies the archive with the README's commands", ctx do
    openssl = Kanban.OpenSSL3.executable()

    assert openssl,
           "this test needs OpenSSL 3.0 or later on the PATH; LibreSSL cannot verify Ed25519"

    export = export!(ctx)
    files = raw_archive(export.file_path)
    manifest = Jason.decode!(files["manifest.json"])
    readme = files["README.txt"]

    dir = Path.join(ctx.tmp_dir, "unzipped")

    {:ok, _names} =
      export.file_path |> String.to_charlist() |> :zip.unzip(cwd: String.to_charlist(dir))

    {:ok, %{public_key: public_key}} = Signing.find_published(manifest["key_id"])
    pem = Signing.public_key_pem(public_key)
    dir |> Path.join("stride-audit.pem") |> File.write!(pem)

    # The signature check exactly as the README gives it.
    assert [verify] = Regex.run(~r/^openssl pkeyutl .+$/m, readme)
    ["openssl" | verify_args] = String.split(verify)
    assert {output, 0} = System.cmd(openssl, verify_args, cd: dir, stderr_to_stdout: true)
    assert output =~ "Signature Verified Successfully"

    # The hash check as the README gives it, its globs expanded as a shell would.
    assert [dgst] = Regex.run(~r/^openssl dgst .+$/m, readme)
    ["openssl" | dgst_args] = String.split(dgst)
    args = Enum.flat_map(dgst_args, &expand(&1, dir))
    assert {digests, 0} = System.cmd(openssl, args, cd: dir)

    printed =
      for line <- String.split(digests, "\n", trim: true), into: %{} do
        [hash, name] = String.split(line, ~r/\s+\*?/, parts: 2)
        {name, hash}
      end

    listed = Map.new(manifest["entries"], &{&1["name"], &1["sha256"]})
    assert Map.delete(printed, "manifest.json") == listed

    # A changed file no longer matches; a changed manifest fails the signature.
    path = Path.join(dir, "tasks.json")
    File.write!(path, flip_first_byte(File.read!(path)))
    assert {changed, 0} = System.cmd(openssl, args, cd: dir)
    refute changed =~ listed["tasks.json"]

    manifest_path = Path.join(dir, "manifest.json")
    File.write!(manifest_path, flip_first_byte(File.read!(manifest_path)))
    assert {_output, status} = System.cmd(openssl, verify_args, cd: dir, stderr_to_stdout: true)
    assert status != 0
  end

  defp expand(arg, dir) do
    if String.contains?(arg, "*"),
      do: dir |> Path.join(arg) |> Path.wildcard() |> Enum.map(&Path.relative_to(&1, dir)),
      else: [arg]
  end
end

defmodule Kanban.LegalHolds.HeldDataExportSigningSnapshotTest do
  @moduledoc """
  A task written after a hold's export took its snapshot is not in the signed
  archive (W2884). The export reads at REPEATABLE READ on its own connection
  while another connection commits the task, which the sandbox cannot show:
  there every process shares the test's connection and the snapshot level is
  turned off. A hold can never be deleted, so this runs only in a throwaway
  database.

  ## Running

  `@moduletag :legal_hold_race`, which `test/test_helper.exs` excludes. Run it
  in a database whose name ends in `_race`, dropped before and after:

      dropdb --if-exists kanban_test_lh_race
      MIX_TEST_PARTITION=_lh_race MIX_ENV=test mix test --only legal_hold_race test/kanban/legal_holds/held_data_export_signing_test.exs
      dropdb kanban_test_lh_race
  """
  use ExUnit.Case, async: false

  import Kanban.LegalHoldsFixtures
  import Kanban.WorkspaceExportFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.AuditLog.Signing
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Workspaces.Export.Worker
  alias Kanban.Workspaces.Export.WorkspaceExport
  alias Kanban.Workspaces.Export.Writer

  @moduletag :legal_hold_race

  setup_all do
    database = Repo.config()[:database]

    unless String.ends_with?(database, "_race") do
      raise """
      #{inspect(__MODULE__)} commits a legal hold, so it runs only in a throwaway \
      database whose name ends in _race, not #{database}:

          dropdb --if-exists kanban_test_lh_race
          MIX_TEST_PARTITION=_lh_race MIX_ENV=test mix test --only legal_hold_race #{Path.relative_to_cwd(__ENV__.file)}
          dropdb kanban_test_lh_race
      """
    end

    :ok
  end

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)

    saved = Application.fetch_env(:kanban, Writer)
    Application.put_env(:kanban, Writer, snapshot_isolation: true)

    on_exit(fn ->
      case saved do
        {:ok, config} -> Application.put_env(:kanban, Writer, config)
        :error -> Application.delete_env(:kanban, Writer)
      end
    end)

    ctx = seed_workspace(export_org_fixture())

    hold =
      legal_hold_fixture(ctx.organization, ctx.org_admin, %{
        scope_type: :board,
        scope_id: ctx.alpha.id
      })

    Map.merge(ctx, %{hold: hold, export_dir: tmp_export_dir()})
  end

  # Once, in the test process, at the build's first read of columns: by then
  # the snapshot is taken and tasks are not yet read.
  defp on_first_columns_read(fun) do
    test_pid = self()
    handler_id = "held-export-snapshot-#{System.unique_integer([:positive])}"
    fired = :counters.new(1, [])

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and match?(%{source: "columns"}, metadata) and
             :counters.get(fired, 1) == 0 do
          :counters.add(fired, 1, 1)
          fun.()
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  test "a task written after the snapshot started is not in the signed archive", ctx do
    export =
      ctx.workspace.id
      |> WorkspaceExport.hold_changeset(ctx.org_admin.id, ctx.hold.id, [])
      |> Repo.insert!()

    test_pid = self()

    on_first_columns_read(fn ->
      # Its own connection, committed before the export reads any task.
      late =
        Task.async(fn ->
          {:ok, task} =
            Kanban.Columns.Column
            |> Repo.get!(ctx.first.column_id)
            |> Tasks.create_task(%{title: "Written late", created_by_id: ctx.member.id})

          task
        end)
        |> Task.await(15_000)

      send(test_pid, {:late, late})
    end)

    :ok = Worker.perform(%Oban.Job{args: %{"export_id" => export.id}})
    assert_received {:late, late}

    export = Repo.get!(WorkspaceExport, export.id)
    assert export.status == "succeeded"

    files = raw_archive(export.file_path)
    manifest = Jason.decode!(files["manifest.json"])
    tasks = Jason.decode!(files["tasks.json"])

    refute late.id in Enum.map(tasks, & &1["id"])
    assert manifest["counts"]["tasks"] == length(tasks)
    assert Repo.get(Kanban.Tasks.Task, late.id)
    assert Signing.verify(files["manifest.json"], files["manifest.json.sig"], manifest["key_id"])
  end
end
