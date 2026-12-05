defmodule Mix.Tasks.Kanban.BackfillChangedFilesTest do
  # async: false — mutates process-wide env vars.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Kanban.BackfillChangedFiles

  describe "resolve_config/0" do
    setup do
      original = {System.get_env("STRIDE_API_URL"), System.get_env("STRIDE_API_TOKEN")}

      on_exit(fn ->
        {url, token} = original
        put_or_delete("STRIDE_API_URL", url)
        put_or_delete("STRIDE_API_TOKEN", token)
      end)

      :ok
    end

    test "returns url + token when both env vars are set, trimming a trailing slash" do
      System.put_env("STRIDE_API_URL", "https://example.com/")
      System.put_env("STRIDE_API_TOKEN", "stride_abc")

      assert {:ok, %{url: "https://example.com", token: "stride_abc"}} =
               BackfillChangedFiles.resolve_config()
    end

    test "errors naming the missing variable when the token is unset" do
      System.put_env("STRIDE_API_URL", "https://example.com")
      System.delete_env("STRIDE_API_TOKEN")

      assert {:error, {:missing_config, "STRIDE_API_TOKEN"}} =
               BackfillChangedFiles.resolve_config()
    end

    test "errors when the url is unset" do
      System.delete_env("STRIDE_API_URL")
      System.put_env("STRIDE_API_TOKEN", "stride_abc")

      assert {:error, {:missing_config, "STRIDE_API_URL"}} =
               BackfillChangedFiles.resolve_config()
    end
  end

  describe "binary_numstat?/1" do
    test "true when git reports the file as binary (-\\t-)" do
      assert BackfillChangedFiles.binary_numstat?("-\t-\tassets/logo.png")
    end

    test "false for a text file with numeric add/remove counts" do
      refute BackfillChangedFiles.binary_numstat?("12\t3\tlib/a.ex")
    end

    test "false for empty numstat output" do
      refute BackfillChangedFiles.binary_numstat?("")
    end
  end

  describe "upload_message/3" do
    test "reports the upload when the server stored the diff" do
      assert BackfillChangedFiles.upload_message(%{"data" => %{}}, "W1", 3) ==
               "Backfilled W1: uploaded 3 changed file(s)."
    end

    test "reports a skip, never an upload, when the server discarded the diff" do
      message = BackfillChangedFiles.upload_message(%{"discarded" => true}, "W1", 3)

      assert message =~ "Skipped W1"
      refute message =~ "uploaded"
    end

    test "treats a non-map body as stored" do
      assert BackfillChangedFiles.upload_message("", "W2", 0) ==
               "Backfilled W2: uploaded 0 changed file(s)."
    end
  end

  describe "run/1 against a mixed set of tasks" do
    setup do
      original = {System.get_env("STRIDE_API_URL"), System.get_env("STRIDE_API_TOKEN")}
      System.put_env("STRIDE_API_URL", "https://stride.test")
      System.put_env("STRIDE_API_TOKEN", "stride_test_token")
      Mix.shell(Mix.Shell.Process)

      on_exit(fn ->
        Mix.shell(Mix.Shell.IO)
        {url, token} = original
        put_or_delete("STRIDE_API_URL", url)
        put_or_delete("STRIDE_API_TOKEN", token)
      end)

      :ok
    end

    test "Running the backfill mix task against a mixed set changes only tasks awaiting review" do
      tasks = %{
        "W1" => remote_task("W1", true, nil, "in_progress"),
        "W2" => remote_task("W2", false, nil, "in_progress"),
        "W3" => remote_task("W3", true, "approved", "in_progress"),
        "W4" => remote_task("W4", true, "changes_requested", "in_progress"),
        "W5" => remote_task("W5", true, nil, "completed"),
        "W6" => remote_task("W6", false, nil, "completed")
      }

      test_pid = self()

      Req.Test.stub(BackfillChangedFiles, fn conn ->
        case {conn.method, conn.path_info} do
          {"GET", ["api", "tasks", id]} ->
            Req.Test.json(conn, %{"data" => Map.fetch!(tasks, id)})

          {"PUT", ["api", "tasks", id, "changed_files"]} ->
            send(test_pid, {:put, id})
            Req.Test.json(conn, %{"data" => %{}})
        end
      end)

      for id <- Map.keys(tasks) do
        BackfillChangedFiles.run(["--task", id, "--base", "HEAD"])
      end

      assert_received {:put, "W1"}
      refute_received {:put, _id}

      assert_received {:mix_shell, :info, ["Backfilled W1: uploaded 1 changed file(s)."]}

      for id <- ~w(W2 W3 W4 W5 W6) do
        assert_received {:mix_shell, :info, [message]}

        assert message ==
                 "Skipped #{id}: the task is not awaiting review, so its diff stays removed."
      end
    end
  end

  defp remote_task(identifier, needs_review, review_status, status) do
    %{
      "identifier" => identifier,
      "needs_review" => needs_review,
      "review_status" => review_status,
      "status" => status,
      "changed_files" => [],
      "actual_files_changed" => "lib/kanban.ex"
    }
  end

  defp put_or_delete(var, nil), do: System.delete_env(var)
  defp put_or_delete(var, value), do: System.put_env(var, value)
end
