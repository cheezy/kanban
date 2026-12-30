defmodule Kanban.FeatureFlags.DeleteTargetDependenciesTogglesMigrationTest do
  @moduledoc """
  The migration that removes the stored gates of the target dependencies flag
  (W3249). The names a job refuses are tested once, in
  `delete_mobile_preview_toggles_migration_test.exs`.
  """
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query

  alias Kanban.FeatureFlags
  alias Kanban.FeatureFlags.RetiredTogglesWorker
  alias Kanban.Repo

  @cleanup "priv/repo/migrations/20261230010000_delete_target_dependencies_feature_flag_toggles.exs"

  setup_all do
    [{cleanup, _bytecode}] = Code.require_file(@cleanup)
    %{flag: cleanup.flag_name(), atom: hd(~w(target_dependencies)a)}
  end

  defp insert_gate(flag_name, gate_type, target) do
    Repo.insert_all("fun_with_flags_toggles", [
      %{flag_name: flag_name, gate_type: gate_type, target: target, enabled: true}
    ])
  end

  defp gates(flag_name) do
    "fun_with_flags_toggles"
    |> where([t], t.flag_name == ^flag_name)
    |> select([t], {t.gate_type, t.target})
    |> order_by([t], [t.gate_type, t.target])
    |> Repo.all()
  end

  # What the migration sets going: the job it schedules, run when it is due.
  defp clean_up(flag) do
    RetiredTogglesWorker.insert_cleanup(Repo, flag)
    assert :ok = perform_job(RetiredTogglesWorker, %{"flag" => flag})
  end

  test "flags/0 no longer lists the target dependencies flag, and asking for it raises",
       %{flag: flag, atom: atom} do
    assert flag == "target_dependencies"
    refute flag in Enum.map(FeatureFlags.flags(), &Atom.to_string/1)

    error = assert_raise ArgumentError, fn -> FeatureFlags.enabled?(nil, atom) end
    assert error.message =~ "unknown feature flag #{inspect(atom)}"
  end

  test "the migration schedules the cleanup through its repo and deletes nothing itself" do
    source = File.read!(@cleanup)

    assert source =~ "RetiredTogglesWorker.insert_cleanup(repo(), flag_name())"
    assert source =~ "def down, do: :ok"
    refute source =~ ~r/DELETE\s+FROM|execute|delete_all/i
  end

  test "the gates stay for an hour, while old servers still read them", %{flag: flag} do
    insert_gate(flag, "boolean", "_fwf_none")

    assert {:ok, %Oban.Job{}} = RetiredTogglesWorker.insert_cleanup(Repo, flag)

    assert_enqueued(
      worker: RetiredTogglesWorker,
      args: %{"flag" => flag},
      scheduled_in: {1, :hour}
    )

    assert gates(flag) == [{"boolean", "_fwf_none"}]
  end

  test "Migration cleanup removes only this flag's rows and leaves other flags' rows",
       %{flag: flag} do
    insert_gate(flag, "boolean", "_fwf_none")
    insert_gate(flag, "actor", "user:1")
    insert_gate("jira_import", "actor", "user:7")

    clean_up(flag)

    assert gates(flag) == []
    assert gates("jira_import") == [{"actor", "user:7"}]
  end

  test "Migration cleanup run twice changes nothing the second time", %{flag: flag} do
    insert_gate(flag, "boolean", "_fwf_none")
    insert_gate("jira_import", "boolean", "_fwf_none")

    clean_up(flag)
    clean_up(flag)

    assert gates(flag) == []
    assert gates("jira_import") == [{"boolean", "_fwf_none"}]
  end
end
