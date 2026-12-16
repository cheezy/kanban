defmodule Kanban.FeatureFlags.DeleteMobilePreviewTogglesMigrationTest do
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query

  alias Kanban.FeatureFlags.RetiredTogglesWorker
  alias Kanban.Repo

  @cleanup "priv/repo/migrations/20261216120000_delete_mobile_preview_feature_flag_toggles.exs"

  setup_all do
    [{cleanup, _bytecode}] = Code.require_file(@cleanup)
    %{cleanup: cleanup, flag: cleanup.flag_name()}
  end

  defp insert_gate(flag_name, gate_type, target, enabled) do
    Repo.insert_all("fun_with_flags_toggles", [
      %{flag_name: flag_name, gate_type: gate_type, target: target, enabled: enabled}
    ])
  end

  defp gates(flag_name) do
    "fun_with_flags_toggles"
    |> where([t], t.flag_name == ^flag_name)
    |> select([t], {t.gate_type, t.target})
    |> order_by([t], [t.gate_type, t.target])
    |> Repo.all()
  end

  describe "the migration" do
    test "names a flag that is no longer registered", %{flag: flag} do
      refute flag in Enum.map(Kanban.FeatureFlags.flags(), &Atom.to_string/1)
    end

    test "schedules the cleanup through its repo and deletes nothing itself" do
      source = File.read!(@cleanup)

      assert source =~ "RetiredTogglesWorker.insert_cleanup(repo(), flag_name())"
      assert source =~ "def down, do: :ok"
      refute source =~ ~r/DELETE\s+FROM|execute|delete_all/i
    end
  end

  describe "insert_cleanup/2" do
    test "schedules the cleanup an hour out and leaves the gates in place", %{flag: flag} do
      insert_gate(flag, "boolean", "_fwf_none", true)

      assert {:ok, %Oban.Job{}} = RetiredTogglesWorker.insert_cleanup(Repo, flag)

      assert_enqueued(
        worker: RetiredTogglesWorker,
        queue: :maintenance,
        args: %{"flag" => flag},
        scheduled_in: {1, :hour}
      )

      assert gates(flag) == [{"boolean", "_fwf_none"}]
    end

    test "skips a database with no gate for the flag", %{flag: flag} do
      insert_gate("jira_import", "boolean", "_fwf_none", true)

      assert RetiredTogglesWorker.insert_cleanup(Repo, flag) == :skipped
      refute_enqueued(worker: RetiredTogglesWorker)
    end
  end

  describe "perform/1" do
    test "deletes every stored gate of the removed flag", %{flag: flag} do
      insert_gate(flag, "boolean", "_fwf_none", true)
      insert_gate(flag, "actor", "user:1", true)
      insert_gate(flag, "actor", "user:2", false)

      assert :ok = perform_job(RetiredTogglesWorker, %{"flag" => flag})

      assert gates(flag) == []
    end

    test "keeps the gates of every other flag", %{flag: flag} do
      insert_gate(flag, "boolean", "_fwf_none", true)
      insert_gate("jira_import", "actor", "user:7", true)
      insert_gate("google_ads_conversion", "boolean", "_fwf_none", false)

      assert :ok = perform_job(RetiredTogglesWorker, %{"flag" => flag})

      assert gates("jira_import") == [{"actor", "user:7"}]
      assert gates("google_ads_conversion") == [{"boolean", "_fwf_none"}]
    end

    test "running it twice, or with none of its gates, changes nothing", %{flag: flag} do
      insert_gate("jira_import", "boolean", "_fwf_none", true)

      assert :ok = perform_job(RetiredTogglesWorker, %{"flag" => flag})
      assert :ok = perform_job(RetiredTogglesWorker, %{"flag" => flag})

      assert gates(flag) == []
      assert gates("jira_import") == [{"boolean", "_fwf_none"}]
    end

    test "refuses a flag that is still registered and keeps its gates" do
      insert_gate("jira_import", "actor", "user:7", true)

      assert {:cancel, :registered_flag} =
               perform_job(RetiredTogglesWorker, %{"flag" => "jira_import"})

      assert gates("jira_import") == [{"actor", "user:7"}]
    end

    test "refuses a name that is not a flag name" do
      for bad <- ["", "Mobile", "a b", "x'; DROP TABLE users; --", String.duplicate("a", 65)] do
        assert {:cancel, :invalid_flag} = perform_job(RetiredTogglesWorker, %{"flag" => bad})
      end

      assert {:cancel, :invalid_flag} = perform_job(RetiredTogglesWorker, %{"flag" => 7})
      assert {:cancel, :invalid_flag} = perform_job(RetiredTogglesWorker, %{})
    end
  end
end
