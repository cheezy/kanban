defmodule Kanban.FeatureFlags.DeleteBlogTogglesMigrationTest do
  use Kanban.DataCase, async: true

  import Ecto.Query

  alias Kanban.Repo

  @cleanup "priv/repo/migrations/20261204000100_delete_blog_feature_flag_toggles.exs"

  setup_all do
    [{cleanup, _bytecode}] = Code.require_file(@cleanup)
    %{cleanup: cleanup}
  end

  defp run(migration), do: Enum.each(migration.cleanup_statements(), &Repo.query!/1)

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

  test "deletes every stored gate of the removed blog flag", %{cleanup: cleanup} do
    insert_gate("blog", "boolean", "_fwf_none", true)
    insert_gate("blog", "actor", "user:1", true)

    run(cleanup)

    assert gates("blog") == []
  end

  test "keeps the gates of every other flag", %{cleanup: cleanup} do
    insert_gate("blog", "boolean", "_fwf_none", true)
    insert_gate("mobile_app_preview", "actor", "user:7", true)
    insert_gate("google_ads_conversion", "boolean", "_fwf_none", false)

    run(cleanup)

    assert gates("mobile_app_preview") == [{"actor", "user:7"}]
    assert gates("google_ads_conversion") == [{"boolean", "_fwf_none"}]
  end

  test "running it twice, or with no blog gates, changes nothing", %{cleanup: cleanup} do
    insert_gate("mobile_app_preview", "boolean", "_fwf_none", true)

    run(cleanup)
    run(cleanup)

    assert gates("blog") == []
    assert gates("mobile_app_preview") == [{"boolean", "_fwf_none"}]
  end
end
