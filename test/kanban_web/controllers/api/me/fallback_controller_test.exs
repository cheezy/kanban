defmodule KanbanWeb.API.Me.FallbackControllerTest do
  use KanbanWeb.ConnCase, async: true

  alias KanbanWeb.API.Me.FallbackController

  test "a device revoked mid-request answers the plug's 401", %{conn: conn} do
    conn = FallbackController.call(conn, {:error, :revoked})
    assert json_response(conn, 401) == %{"error" => "Invalid access token"}
    assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_token")]
  end

  test "not found answers 404 with the Error shape", %{conn: conn} do
    conn = FallbackController.call(conn, {:error, :not_found})
    assert json_response(conn, 404) == %{"error" => "Not Found"}
  end

  test "a plan refusal answers 403 with the PlanRequired shape", %{conn: conn} do
    conn = FallbackController.call(conn, {:error, {:plan_required, :mobile_app}})

    assert json_response(conn, 403) == %{
             "error" => "plan_required",
             "feature" => "mobile_app",
             "message" => "The Stride app is available to boards in an Organization."
           }
  end

  describe "the refusals of following a goal (W3446)" do
    defp follow_refusal(reason, locale) do
      build_conn()
      |> Plug.Conn.assign(:current_device, %Kanban.Devices.Device{locale: locale})
      |> FallbackController.call({:error, reason})
      |> json_response(422)
    end

    defp messages(reason) do
      KanbanWeb.Gettext
      |> Gettext.known_locales()
      |> Enum.map(&follow_refusal(reason, &1)["message"])
    end

    test "a goal past the most a device follows names the limit" do
      assert follow_refusal(:too_many_followed_goals, "en") == %{
               "error" => "too_many_followed_goals",
               "message" =>
                 "This device already follows 5 goals, which is the most it can. " <>
                   "Stop following one to follow this goal."
             }
    end

    test "a finished goal says so" do
      assert follow_refusal(:goal_finished, "en") == %{
               "error" => "goal_finished",
               "message" => "This goal is finished, so there is no progress left to follow."
             }
    end

    test "each shipped locale has its own sentence for both" do
      limit = messages(:too_many_followed_goals)
      finished = messages(:goal_finished)

      assert Enum.uniq(limit) == limit
      assert Enum.uniq(finished) == finished
      assert Enum.reject(limit, &(&1 =~ "5")) == []
      assert Enum.filter(limit, &(&1 =~ "%{")) == []
    end

    test "without a device they are in English", %{conn: conn} do
      assert %{"message" => "This goal is finished" <> _} =
               conn |> FallbackController.call({:error, :goal_finished}) |> json_response(422)
    end
  end

  test "a changeset answers 422 with the messages and no values", %{conn: conn} do
    changeset =
      {%{}, %{time_zone: :string}}
      |> Ecto.Changeset.cast(%{time_zone: "Secret/Zone"}, [:time_zone])
      |> Ecto.Changeset.validate_length(:time_zone, max: 3)

    body = conn |> FallbackController.call({:error, changeset}) |> json_response(422)

    assert body == %{"errors" => %{"time_zone" => ["should be at most 3 character(s)"]}}
  end

  describe "the promote refusals (W2759)" do
    test "read-only access answers 403 Forbidden", %{conn: conn} do
      assert conn |> FallbackController.call({:error, :forbidden}) |> json_response(403) ==
               %{"error" => "Forbidden", "message" => "This needs write access to the board."}
    end

    test "an empty or oversized selection answers 422 on task_ids", %{conn: conn} do
      assert conn |> FallbackController.call({:error, :empty_selection}) |> json_response(422) ==
               %{"errors" => %{"task_ids" => ["can't be blank"]}}

      assert build_conn()
             |> FallbackController.call({:error, :too_many_tasks})
             |> json_response(422) ==
               %{"errors" => %{"task_ids" => ["should have at most 100 item(s)"]}}

      # W3032: goals that expand past the ceiling answer on goal_ids.
      assert build_conn()
             |> FallbackController.call({:error, :too_many_goal_tasks})
             |> json_response(422) ==
               %{"errors" => %{"goal_ids" => ["should expand to at most 100 task(s)"]}}
    end

    test "not_promotable names the refused tasks", %{conn: conn} do
      assert conn
             |> FallbackController.call({:error, {:not_promotable, [4, 9]}})
             |> json_response(422) == %{
               "error" => "not_promotable",
               "message" => "Only work and defect tasks in Backlog can be promoted to Ready.",
               "task_ids" => [4, 9]
             }
    end

    test "the reason-only refusals answer 422 with their reason" do
      for {reason, message} <- [
            wip_limit_reached: "Ready has no room for these tasks under its WIP limit.",
            no_ready_column: "This board has no Ready column.",
            update_failed: "The tasks could not be promoted. Try again."
          ] do
        assert build_conn() |> FallbackController.call({:error, reason}) |> json_response(422) ==
                 %{"error" => Atom.to_string(reason), "message" => message}
      end
    end

    test "a concurrent move answers 409 conflict", %{conn: conn} do
      assert conn |> FallbackController.call({:error, :conflict}) |> json_response(409) == %{
               "error" => "conflict",
               "message" => "A task was moved by someone else at the same time. Try again."
             }
    end
  end

  describe "the task-action refusals (W2760)" do
    test "the reason-only refusals answer 422 with their reason", %{conn: conn} do
      for {reason, message} <- [
            not_movable:
              "Only work and defect tasks in Ready, or in Doing with an expired claim, can be moved to Backlog.",
            no_backlog_column: "This board has no Backlog column.",
            move_failed: "The task could not be moved. Try again."
          ] do
        assert conn |> FallbackController.call({:error, reason}) |> json_response(422) ==
                 %{"error" => Atom.to_string(reason), "message" => message}
      end
    end

    test "a full Backlog answers wip_limit_reached with a Backlog message", %{conn: conn} do
      assert conn
             |> FallbackController.call({:error, :backlog_wip_limit_reached})
             |> json_response(422) == %{
               "error" => "wip_limit_reached",
               "message" => "Backlog has no room for this task under its WIP limit."
             }
    end

    test "a reused Idempotency-Key answers 409 without naming the first task", %{conn: conn} do
      assert conn
             |> FallbackController.call({:error, :idempotency_key_reused})
             |> json_response(409) == %{
               "error" => "idempotency_key_reused",
               "message" =>
                 "This Idempotency-Key was already used for another task. Send a new key."
             }
    end

    test "a changeset in the device's locale is translated, English without a device",
         %{conn: conn} do
      changeset =
        {%{}, %{title: :string, content: :string}}
        |> Ecto.Changeset.cast(%{content: String.duplicate("a", 4)}, [:title, :content])
        |> Ecto.Changeset.validate_required([:title])
        |> Ecto.Changeset.validate_length(:content, max: 3)

      error = {:error, {:in_device_locale, changeset}}

      assert conn |> FallbackController.call(error) |> json_response(422) == %{
               "errors" => %{
                 "title" => ["can't be blank"],
                 "content" => ["should be at most 3 character(s)"]
               }
             }

      german =
        conn
        |> Plug.Conn.assign(:current_device, %Kanban.Devices.Device{locale: "de-AT"})
        |> FallbackController.call(error)
        |> json_response(422)

      assert german == %{
               "errors" => %{
                 "title" => ["darf nicht leer sein"],
                 "content" => ["sollte höchstens 3 Zeichen haben"]
               }
             }

      # The locale is scoped to the response: the process keeps its own.
      assert Gettext.get_locale(KanbanWeb.Gettext) == "en"

      unknown =
        conn
        |> Plug.Conn.assign(:current_device, %Kanban.Devices.Device{locale: nil})
        |> FallbackController.call(error)
        |> json_response(422)

      assert unknown["errors"]["title"] == ["can't be blank"]
    end
  end

  describe "the photo upload refusals (W3444)" do
    alias KanbanWeb.TaskLive.AttachmentUploads

    @one_file "Send one file at a time."
    @failed "The upload failed. Please try again."

    # Each reason, its status and code, and its own words or the web's (:web).
    @refusals [
      {:incomplete, 400, "upload_incomplete", :web},
      {:unauthorized, 403, "Forbidden", :web},
      {:idempotency_key_reused, 409, "idempotency_key_reused",
       "This Idempotency-Key was already used for another file. Send a new key."},
      {:too_large, 413, "too_large", :web},
      {:not_multipart, 415, "unsupported_media_type", @failed},
      {:file_missing, 422, "file_missing", @one_file},
      {:one_file_only, 422, "one_file_only", @one_file},
      {:empty, 422, "empty", :web},
      {:type_not_allowed, 422, "type_not_allowed", :web},
      {:type_mismatch, 422, "type_mismatch", :web},
      {:too_many_files, 422, "too_many_files", :web},
      {{:quota_exceeded, 0}, 422, "quota_exceeded", :web},
      {:unreadable, 503, "unreadable", :web},
      {:storage_unavailable, 503, "storage_unavailable", :web}
    ]

    test "each has its own status, code and sentence", %{conn: conn} do
      for {reason, status, code, words} <- @refusals do
        body =
          conn
          |> FallbackController.call({:error, {:attachment, reason}})
          |> json_response(status)

        message = if words == :web, do: AttachmentUploads.error_message(reason), else: words
        assert body == %{"error" => code, "message" => message}
      end
    end

    test "the common refusals have different sentences" do
      own = [:too_large, :type_not_allowed, :too_many_files, :quota_exceeded, :empty]
      assert own |> Enum.map(&AttachmentUploads.error_message/1) |> Enum.uniq() |> length() == 5
    end

    test "a board outside the attachments plan is a PlanRequired body", %{conn: conn} do
      error = {:error, {:attachment, {:plan_required, :attachments}}}

      assert conn |> FallbackController.call(error) |> json_response(403) == %{
               "error" => "plan_required",
               "feature" => "attachments",
               "message" => AttachmentUploads.error_message({:plan_required, :attachments})
             }
    end

    test "a full quota names the storage that legal holds keep, as the web does", %{conn: conn} do
      error = {:error, {:attachment, {:quota_exceeded, 5_000_000}}}
      %{"message" => message} = conn |> FallbackController.call(error) |> json_response(422)

      assert message == AttachmentUploads.error_message({:quota_exceeded, 5_000_000})
      refute message == AttachmentUploads.error_message(:quota_exceeded)
    end

    test "a changeset is refused without quoting it", %{conn: conn} do
      changeset =
        {%{}, %{filename: :string}}
        |> Ecto.Changeset.cast(%{filename: "secret.jpg"}, [:filename])
        |> Ecto.Changeset.add_error(:filename, "secret.jpg is invalid")

      conn = FallbackController.call(conn, {:error, {:attachment, changeset}})
      assert %{"error" => "invalid_file", "message" => _} = json_response(conn, 422)
      refute conn.resp_body =~ "secret"
    end

    test "is in the device's language", %{conn: conn} do
      german =
        conn
        |> Plug.Conn.assign(:current_device, %Kanban.Devices.Device{locale: "de"})
        |> FallbackController.call({:error, {:attachment, :file_missing}})
        |> json_response(422)

      assert german["message"] == "Senden Sie jeweils nur eine Datei."
      assert Gettext.get_locale(KanbanWeb.Gettext) == "en"
    end
  end
end
