defmodule Kanban.Push.PushWorkerTest do
  @moduledoc """
  Tests for `Kanban.Push.PushWorker`: enqueueing from `notify/3`, the §7.8
  send-time checks, dead tokens and the push telemetry. Pushes only ever
  reach the `Kanban.Push.APNsMock` and `Kanban.Push.FCMMock` doubles.
  """
  # async: false - the lost-plan test switches the global :plans_enforced
  # application env on through Kanban.PlansHelpers.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Mox
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Columns
  alias Kanban.Decisions
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Notifications
  alias Kanban.Notifications.Events
  alias Kanban.Notifications.PushSettings
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Push.APNs
  alias Kanban.Push.APNsMock
  alias Kanban.Push.FCM
  alias Kanban.Push.FCMMock
  alias Kanban.Push.PushWorker
  alias Kanban.Tasks

  @sent [:kanban, :push, :sent]
  @failed [:kanban, :push, :failed]
  @held [:kanban, :push, :held]

  setup :verify_on_exit!

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    attach_telemetry([@sent, @failed, @held])
    %{owner: owner, board: board, cols: cols, scope: Scope.for_user(owner)}
  end

  defp pending_review!(ctx) do
    attrs = %{
      needs_review: true,
      completed_at: DateTime.truncate(DateTime.utc_now(), :second),
      completed_by_agent: "Claude"
    }

    {:ok, task} = ctx.cols["Review"] |> task_fixture() |> Tasks.update_task(attrs)
    task
  end

  defp ios_device!(ctx, attrs \\ %{}) do
    device_fixture(
      ctx.scope,
      Map.merge(%{push_token: "ios-#{System.unique_integer([:positive])}"}, attrs)
    )
  end

  defp android_device!(ctx, attrs \\ %{}) do
    device_fixture(
      ctx.scope,
      Map.merge(
        %{
          client_id: "stride-android",
          platform: :android,
          name: "Test Pixel",
          push_token: "android-#{System.unique_integer([:positive])}"
        },
        attrs
      )
    )
  end

  defp notify_review!(ctx, task) do
    {:ok, notifications} =
      Notifications.notify(:review_requested, [ctx.owner], %{
        title: "#{task.identifier}: #{task.title}",
        url_path: "/review",
        board_id: ctx.board.id,
        task_id: task.id,
        dedupe_key: "push-test:#{System.unique_integer([:positive])}"
      })

    Enum.find(notifications, &(&1.user_id == ctx.owner.id))
  end

  defp switch(ctx, event, on) do
    {:ok, _view} =
      Notifications.update_push_settings(
        ctx.scope,
        %{"switches" => %{Atom.to_string(event) => on}},
        via: :web,
        feature: :notifications
      )
  end

  defp hide_titles!(ctx) do
    org = organization_fixture()
    organization_member_fixture(org, ctx.owner, :org_admin)

    {:ok, _policy} =
      SecurityPolicies.update_policy(ctx.owner, %{"hide_titles_in_notifications" => "true"})
  end

  # What FCM would be posted for the push `n` sends to `android`: the payload
  # the worker gave the double, built and encoded.
  defp android_message(n, android) do
    test_pid = self()

    expect(FCMMock, :send, fn device, payload ->
      send(test_pid, {:android, device.id, payload})
      :ok
    end)

    assert :ok = perform(n)
    android_id = android.id
    assert_received {:android, ^android_id, payload}

    android
    |> FCM.build_notification(payload)
    |> Pigeon.Encodable.binary_payload()
    |> Jason.decode!()
    |> Map.fetch!("message")
  end

  defp perform(notification), do: perform_job(PushWorker, %{notification_id: notification.id})

  describe "enqueue" do
    test "enqueues a job on the :push queue for an eligible recipient", ctx do
      ios_device!(ctx)
      task = pending_review!(ctx)
      n = notify_review!(ctx, task)

      assert_enqueued(worker: PushWorker, queue: :push, args: %{notification_id: n.id})
    end

    test "a rolled-back notify enqueues no push", ctx do
      ios_device!(ctx)
      task = pending_review!(ctx)
      Repo.delete_all(Oban.Job)

      assert {:error, :boom} =
               Repo.transaction(fn ->
                 notify_review!(ctx, task)
                 assert_enqueued(worker: PushWorker)
                 Repo.rollback(:boom)
               end)

      refute_enqueued(worker: PushWorker)
    end
  end

  describe "perform/1" do
    test "sends to every active device and emits sent", ctx do
      ios = ios_device!(ctx, %{locale: "ja-JP"})
      android = android_device!(ctx, %{locale: "en-US"})
      task = pending_review!(ctx)
      n = notify_review!(ctx, task)
      test_pid = self()

      expect(APNsMock, :send, fn %Device{id: id}, payload ->
        send(test_pid, {:ios, id, payload})
        :ok
      end)

      expect(FCMMock, :send, fn %Device{id: id}, payload ->
        send(test_pid, {:android, id, payload})
        :ok
      end)

      assert :ok = perform(n)

      assert_received {:ios, ios_id, ios_payload}
      assert ios_id == ios.id
      assert ios_payload.title == "#{task.identifier} のレビュー準備ができました"
      assert ios_payload.collapse_id == "review:task:#{task.id}"
      assert ios_payload.badge == 1
      assert ios_payload.data.route == "review"

      assert_received {:android, android_id, android_payload}
      assert android_id == android.id
      assert android_payload.title == "#{task.identifier} is ready for review"
      assert android_payload.body =~ task.title

      assert_received {:telemetry_event, @sent, %{count: 1},
                       %{platform: :ios, event_type: :review_requested}}

      assert_received {:telemetry_event, @sent, %{count: 1},
                       %{platform: :android, event_type: :review_requested}}
    end

    # D468: a combining-mark flood within the 255-character column is cut by
    # bytes on a grapheme boundary before it reaches either provider.
    test "builds an in-limit payload for a flooded title", ctx do
      ios = ios_device!(ctx)
      android = android_device!(ctx)
      grapheme = "a" <> String.duplicate("\u20DD", 66)
      flooded = String.duplicate(grapheme, 3)
      task = pending_review!(ctx)
      {:ok, task} = Tasks.update_task(task, %{title: flooded})
      n = notify_review!(ctx, task)
      test_pid = self()

      expect(APNsMock, :send, fn _device, payload ->
        send(test_pid, {:ios, payload})
        :ok
      end)

      expect(FCMMock, :send, fn _device, payload ->
        send(test_pid, {:android, payload})
        :ok
      end)

      assert :ok = perform(n)

      assert_received {:ios, ios_payload}
      assert_received {:android, android_payload}

      for payload <- [ios_payload, android_payload] do
        assert payload.body == String.duplicate(grapheme, 2)
        assert byte_size(payload.body) <= 512
      end

      apns = APNs.build_notification(ios, ios_payload, "com.example.app")
      assert byte_size(Jason.encode!(apns.payload)) < 4_096

      fcm = FCM.build_notification(android, android_payload)
      assert fcm.data["body"] == android_payload.body
      assert byte_size(Pigeon.Encodable.binary_payload(fcm)) < 4_096
    end

    test "a decision push to an Android device sends the new shape", ctx do
      android = android_device!(ctx)
      # Two decisions wait, so the count is theirs and not a constant.
      pending_review!(ctx)
      task = pending_review!(ctx)
      n = notify_review!(ctx, task)

      assert android_message(n, android) == %{
               "token" => android.push_token,
               "android" => %{
                 "collapse_key" => "review:task:#{task.id}",
                 "priority" => "high"
               },
               "data" => %{
                 "kind" => "review_requested",
                 "route" => "review",
                 "notification_id" => to_string(n.id),
                 "board_id" => to_string(ctx.board.id),
                 "task_id" => to_string(task.id),
                 "decision_id" => "review:task:#{task.id}",
                 "collapse_id" => "review:task:#{task.id}",
                 "title" => "#{task.identifier} is ready for review",
                 "body" => task.title,
                 "count" => "2"
               }
             }
    end

    test "an Android push hides the title when the Organization's policy says so", ctx do
      hide_titles!(ctx)
      android = android_device!(ctx)
      task = pending_review!(ctx)
      message = ctx |> notify_review!(task) |> android_message(android)

      assert message["data"]["title"] == "#{task.identifier} is ready for review"
      refute Jason.encode!(message) =~ task.title
    end

    test "a review approved before delivery is held as resolved", ctx do
      ios_device!(ctx)
      task = pending_review!(ctx)
      n = notify_review!(ctx, task)

      task |> Ecto.Changeset.change(review_status: :approved) |> Repo.update!()

      assert :ok = perform(n)

      assert_received {:telemetry_event, @held, %{count: 1},
                       %{event_type: :review_requested, reason: :resolved}}

      refute_received {:telemetry_event, @sent, _, _}
    end

    test "a push-only released decision is sent while open and held once resolved", ctx do
      ios_device!(ctx)
      task = task_fixture(ctx.cols["Ready"])

      {:ok, _} =
        Notifications.update_preference(ctx.scope, :task_unclaimed, %{in_app: false, email: false})

      {:ok, [n]} =
        Notifications.notify(:task_unclaimed, [ctx.owner], %{
          title: "#{task.identifier}: #{task.title}",
          board_id: ctx.board.id,
          task_id: task.id
        })

      refute n.in_app
      expect(APNsMock, :send, fn _device, _payload -> :ok end)

      assert :ok = perform(n)
      assert_received {:telemetry_event, @sent, _, %{event_type: :task_unclaimed}}

      task |> Ecto.Changeset.change(column_id: ctx.cols["Doing"].id) |> Repo.update!()

      assert :ok = perform(n)

      assert_received {:telemetry_event, @held, _,
                       %{event_type: :task_unclaimed, reason: :resolved}}
    end

    test "a push-only expired claim is sent", ctx do
      ios_device!(ctx)
      now = DateTime.truncate(DateTime.utc_now(), :second)

      task =
        ctx.cols["Doing"]
        |> task_fixture()
        |> Ecto.Changeset.change(%{
          status: :in_progress,
          assigned_to_id: ctx.owner.id,
          claimed_at: DateTime.add(now, -7200),
          claim_expires_at: DateTime.add(now, -3600)
        })
        |> Repo.update!()

      {:ok, _} =
        Notifications.update_preference(ctx.scope, :claim_expired, %{in_app: false, email: false})

      {:ok, [n]} =
        Notifications.notify(:claim_expired, [ctx.owner], %{
          title: "#{task.identifier}: #{task.title}",
          board_id: ctx.board.id,
          task_id: task.id
        })

      refute n.in_app
      expect(APNsMock, :send, fn _device, _payload -> :ok end)

      assert :ok = perform(n)
      assert_received {:telemetry_event, @sent, _, %{event_type: :claim_expired}}
    end

    test "a late push for a release a newer, read notification replaced is held as resolved",
         ctx do
      ios_device!(ctx)
      task = task_fixture(ctx.cols["Ready"])

      notify = fn ->
        {:ok, [n]} =
          Notifications.notify(:task_unclaimed, [ctx.owner], %{
            title: "#{task.identifier}: #{task.title}",
            board_id: ctx.board.id,
            task_id: task.id
          })

        n
      end

      older = notify.()
      newer = notify.()

      older
      |> Ecto.Changeset.change(inserted_at: DateTime.add(newer.inserted_at, -60))
      |> Repo.update!()

      {:ok, _} = Notifications.mark_read(ctx.scope, newer.id)
      assert ctx.scope |> Decisions.build() |> Enum.filter(&(&1.kind == :released)) == []

      assert :ok = perform(older)

      assert_received {:telemetry_event, @held, _,
                       %{event_type: :task_unclaimed, reason: :resolved}}

      refute_received {:telemetry_event, @sent, _, _}
    end

    test "push-only released and expired decisions on an archived task are held as resolved",
         ctx do
      ios_device!(ctx)
      now = DateTime.truncate(DateTime.utc_now(), :second)
      released = task_fixture(ctx.cols["Ready"])

      expired =
        ctx.cols["Doing"]
        |> task_fixture()
        |> Ecto.Changeset.change(%{
          status: :in_progress,
          assigned_to_id: ctx.owner.id,
          claimed_at: DateTime.add(now, -7200),
          claim_expires_at: DateTime.add(now, -3600)
        })
        |> Repo.update!()

      rows =
        for {event, task} <- [task_unclaimed: released, claim_expired: expired] do
          {:ok, _} =
            Notifications.update_preference(ctx.scope, event, %{in_app: false, email: false})

          {:ok, [n]} =
            Notifications.notify(event, [ctx.owner], %{
              title: "#{task.identifier}: #{task.title}",
              board_id: ctx.board.id,
              task_id: task.id
            })

          task |> Ecto.Changeset.change(archived_at: now) |> Repo.update!()
          {event, n}
        end

      for {event, n} <- rows do
        assert :ok = perform(n)
        assert_received {:telemetry_event, @held, _, %{event_type: ^event, reason: :resolved}}
      end

      refute_received {:telemetry_event, @sent, _, _}
    end

    test "a review ranked below the 100-item cap is still sent", ctx do
      ios_device!(ctx)
      tasks = for _ <- 1..101, do: pending_review!(ctx)
      listed = ctx.scope |> Decisions.build() |> MapSet.new(& &1.id)
      task = Enum.find(tasks, &(not MapSet.member?(listed, "review:task:#{&1.id}")))
      n = notify_review!(ctx, task)
      test_pid = self()

      expect(APNsMock, :send, fn _device, payload ->
        send(test_pid, {:payload, payload})
        :ok
      end)

      assert :ok = perform(n)
      assert_received {:payload, payload}
      assert payload.title == "#{task.identifier} is ready for review"
      assert payload.badge == 101
    end

    test "a push switched off after the enqueue is held as mode", ctx do
      ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))

      switch(ctx, :review_requested, false)

      assert :ok = perform(n)

      assert_received {:telemetry_event, @held, %{count: 1},
                       %{event_type: :review_requested, reason: :mode}}
    end

    test "an unregistered token is cleared and failed emitted", ctx do
      device = ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))

      expect(APNsMock, :send, fn _device, _payload -> :unregistered end)

      assert :ok = perform(n)
      assert Repo.reload!(device).push_token == nil

      assert_received {:telemetry_event, @failed, %{count: 1},
                       %{platform: :ios, event_type: :review_requested, reason: :unregistered}}
    end

    test "a revoked device gets nothing", ctx do
      kept = ios_device!(ctx)
      also_kept = android_device!(ctx)
      revoked = ios_device!(ctx)
      {:ok, revoked} = Devices.revoke_device(ctx.scope, revoked)
      # Revoking clears the token; put one back so only revoked_at keeps it out.
      revoked |> Ecto.Changeset.change(push_token: "left-behind") |> Repo.update!()
      n = notify_review!(ctx, pending_review!(ctx))
      test_pid = self()

      expect(APNsMock, :send, fn %Device{id: id}, _payload ->
        send(test_pid, {:sent_to, id})
        :ok
      end)

      expect(FCMMock, :send, fn %Device{id: id}, _payload ->
        send(test_pid, {:sent_to, id})
        :ok
      end)

      assert :ok = perform(n)

      assert_received {:sent_to, first}
      assert_received {:sent_to, second}
      assert Enum.sort([first, second]) == Enum.sort([kept.id, also_kept.id])
      refute_received {:sent_to, _}
      refute_received {:telemetry_event, @failed, _, _}
    end

    test "a device revoked while the job runs gets nothing", ctx do
      first = ios_device!(ctx)
      second = ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      test_pid = self()

      expect(APNsMock, :send, 1, fn %Device{id: id}, _payload ->
        {:ok, _} = Devices.revoke_device(ctx.scope, Repo.get!(Device, second.id))
        send(test_pid, {:sent_to, id})
        :ok
      end)

      assert :ok = perform(n)
      assert_received {:sent_to, sent_id}
      assert sent_id == first.id
      refute_received {:sent_to, _}
    end

    test "a switched-off push with no device left emits nothing", ctx do
      device = ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      {:ok, _} = Devices.revoke_device(ctx.scope, device)
      switch(ctx, :review_requested, false)

      assert :ok = perform(n)
      refute_received {:telemetry_event, _, _, _}
    end

    test "a lost plan between enqueue and send sends nothing", ctx do
      ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      assert_enqueued(worker: PushWorker, args: %{notification_id: n.id})

      enforce_plans()

      assert :ok = perform(n)
      refute_received {:telemetry_event, @sent, _, _}
      refute_received {:telemetry_event, @held, _, _}
    end

    test "a rate-limited push is retried and other errors are not", ctx do
      ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))

      expect(APNsMock, :send, fn _device, _payload -> {:error, :rate_limited} end)
      assert {:error, :rate_limited} = perform(n)

      assert_received {:telemetry_event, @failed, _, %{reason: :rate_limited}}

      expect(APNsMock, :send, fn _device, _payload -> {:error, :bad_collapse_id} end)
      assert :ok = perform(n)
      assert_received {:telemetry_event, @failed, _, %{reason: :rejected}}

      expect(APNsMock, :send, fn _device, _payload -> {:error, :service_unavailable} end)
      assert {:error, :unavailable} = perform(n)
    end

    test "a review push sent late names the submission it was made for", ctx do
      android = android_device!(ctx)
      task = pending_review!(ctx)
      first = %{task | review_requested_at: ~U[2026-11-18 09:30:00Z]}
      :ok = Events.review_requested(first)
      n = Kanban.Repo.get_by!(Kanban.Notifications.Notification, task_id: task.id)

      expect(FCMMock, :send, fn _device, _payload -> {:error, :rate_limited} end)
      assert {:error, :rate_limited} = perform(n)

      # Submitted again before the retry.
      task
      |> Ecto.Changeset.change(review_requested_at: ~U[2026-11-18 11:00:00Z])
      |> Kanban.Repo.update!()

      assert android_message(n, android)["data"]["review_requested_at"] == "2026-11-18T09:30:00Z"
    end

    test "hides the title when the Organization's policy says so", ctx do
      hide_titles!(ctx)
      ios_device!(ctx)
      task = pending_review!(ctx)
      n = notify_review!(ctx, task)
      test_pid = self()

      expect(APNsMock, :send, fn _device, payload ->
        send(test_pid, {:payload, payload})
        :ok
      end)

      assert :ok = perform(n)
      assert_received {:payload, payload}
      assert payload.title == "#{task.identifier} is ready for review"
      refute (payload.body || "") =~ task.title
    end

    test "pushes a board-less target update collapsed by target id", ctx do
      ios_device!(ctx)
      switch(ctx, :target_status_changed, true)

      {:ok, [n]} =
        Notifications.notify(:target_status_changed, [ctx.owner], %{
          title: "Q4 launch",
          url_path: "/targets/977",
          board_id: nil,
          metadata: %{"status" => "at_risk", "target_date" => "2026-12-01"},
          dedupe_key: "target_status:977:at_risk:1"
        })

      assert_enqueued(worker: PushWorker, args: %{notification_id: n.id})
      test_pid = self()

      expect(APNsMock, :send, fn _device, payload ->
        send(test_pid, {:payload, payload})
        :ok
      end)

      assert :ok = perform(n)
      assert_received {:payload, payload}
      assert payload.collapse_id == "target_status_changed:977"
      assert payload.title == "Q4 launch is at risk"
      assert payload.data.route == "target"
    end

    test "skips a notification that is gone or whose devices were all revoked", ctx do
      device = ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      {:ok, _} = Devices.revoke_device(ctx.scope, device)

      assert :ok = perform(n)
      assert :ok = perform_job(PushWorker, %{notification_id: -1})
      refute_received {:telemetry_event, _, _, _}
    end
  end

  describe "an agent_waiting push" do
    test "is sent while the wait is on, on a free board too", ctx do
      ios_device!(ctx)
      organization_member_fixture(organization_fixture(), ctx.owner)
      {_task, n} = notify_wait!(ctx)
      enforce_plans()

      expect(APNsMock, :send, fn _device, payload ->
        assert payload.data.route == "agents"
        :ok
      end)

      assert :ok = perform(n)
      assert_received {:telemetry_event, @sent, %{count: 1}, %{event_type: :agent_waiting}}
    end

    test "is not sent to a follower without paid access", ctx do
      ios_device!(ctx)
      {_task, n} = notify_wait!(ctx)
      enforce_plans()

      assert :ok = perform(n)
      refute_received {:telemetry_event, @sent, _, _}
    end

    test "is held once the wait is over", ctx do
      ios_device!(ctx)
      {task, n} = notify_wait!(ctx)
      set_wait!(task, nil, nil)

      assert :ok = perform(n)

      assert_received {:telemetry_event, @held, _,
                       %{event_type: :agent_waiting, reason: :resolved}}

      refute_received {:telemetry_event, @sent, _, _}
    end

    test "is held once a newer wait has replaced its own", ctx do
      ios_device!(ctx)
      {task, n} = notify_wait!(ctx)
      set_wait!(task, :question, DateTime.utc_now())

      assert :ok = perform(n)
      assert_received {:telemetry_event, @held, _, %{reason: :resolved}}
    end

    test "is held when its own start time is missing or unreadable", ctx do
      ios_device!(ctx)

      for metadata <- [%{}, %{"started_at" => 5}, %{"started_at" => "yesterday"}] do
        {_task, n} = notify_wait!(ctx, metadata)
        assert :ok = perform(n)
        assert_received {:telemetry_event, @held, _, %{reason: :resolved}}
      end
    end

    test "one that quiet hours held is sent only if the wait is still on", ctx do
      ios_device!(ctx)
      {_task, on} = notify_wait!(ctx)
      {ended, over} = notify_wait!(ctx)
      quiet_around_now!(ctx.owner, "Europe/London")
      assert {:snooze, _seconds} = perform(on)
      assert {:snooze, _seconds} = perform(over)

      set_quiet!(ctx.owner, quiet_hours_enabled: false)
      set_wait!(ended, nil, nil)
      expect(APNsMock, :send, fn _device, _payload -> :ok end)

      assert :ok = perform(on)
      assert_received {:telemetry_event, @sent, _, _}
      assert :ok = perform(over)
      assert_received {:telemetry_event, @held, _, %{reason: :resolved}}
    end

    test "is not enqueued for a follower who left push off", ctx do
      ios_device!(ctx)
      {_task, n} = notify_wait!(ctx)
      assert_enqueued(worker: PushWorker, args: %{notification_id: n.id})

      switch(ctx, :agent_waiting, false)
      {:ok, [off]} = Notifications.notify(:agent_waiting, [ctx.owner], wait_attrs(ctx, n.task_id))
      refute_enqueued(worker: PushWorker, args: %{notification_id: off.id})
    end
  end

  defp notify_wait!(ctx, metadata \\ nil) do
    switch(ctx, :agent_waiting, true)
    started_at = DateTime.add(DateTime.utc_now(), -120, :second)

    task =
      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture("Claude", ctx.owner, %{
        claim_expires_at: :second |> DateTime.utc_now() |> DateTime.add(3600)
      })

    set_wait!(task, :permission, started_at)

    metadata =
      metadata || %{"kind" => "permission", "started_at" => DateTime.to_iso8601(started_at)}

    attrs = ctx |> wait_attrs(task.id) |> Map.put(:metadata, metadata)
    {:ok, [n]} = Notifications.notify(:agent_waiting, [ctx.owner], attrs)
    {task, n}
  end

  defp wait_attrs(ctx, task_id) do
    %{
      title: "W1: Ship it",
      url_path: "/agents/live/NzpDbGF1ZGU",
      board_id: ctx.board.id,
      task_id: task_id,
      dedupe_key: "agent_waiting:#{System.unique_integer([:positive])}"
    }
  end

  defp set_wait!(task, kind, started_at) do
    task
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.force_change(:user_wait_kind, kind)
    |> Ecto.Changeset.force_change(:user_wait_started_at, started_at)
    |> Repo.update!()
  end

  describe "quiet hours" do
    test "a push due inside quiet hours is held, not sent", ctx do
      ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      quiet_around_now!(ctx.owner, "Europe/London")

      assert :ok = perform(n)

      assert_received {:telemetry_event, @held, %{count: 1},
                       %{event_type: :review_requested, reason: :quiet_hours}}

      # Held, never dropped: the notification is still there for Now.
      assert Repo.get(Kanban.Notifications.Notification, n.id)
    end

    test "uses the settings time zone, not the device zone", ctx do
      ios_device!(ctx, %{time_zone: "Asia/Tokyo"})
      n = notify_review!(ctx, pending_review!(ctx))
      # Quiet now in Tokyo, the device's zone, but the settings say London.
      quiet_around_now!(ctx.owner, "Asia/Tokyo", "Europe/London")

      expect(APNsMock, :send, fn _device, _payload -> :ok end)
      assert :ok = perform(n)
      assert_received {:telemetry_event, @sent, %{count: 1}, %{event_type: :review_requested}}

      # Quiet now in London, the settings' zone: held.
      n = notify_review!(ctx, pending_review!(ctx))
      quiet_around_now!(ctx.owner, "Europe/London")

      assert :ok = perform(n)
      assert_received {:telemetry_event, @held, _, %{reason: :quiet_hours}}
    end

    test "disabled quiet hours never hold", ctx do
      ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      quiet_around_now!(ctx.owner, "Europe/London")
      set_quiet!(ctx.owner, quiet_hours_enabled: false)

      expect(APNsMock, :send, fn _device, _payload -> :ok end)
      assert :ok = perform(n)
      assert_received {:telemetry_event, @sent, %{count: 1}, %{event_type: :review_requested}}
    end

    test "a switch turned off wins over quiet hours", ctx do
      ios_device!(ctx)
      n = notify_review!(ctx, pending_review!(ctx))
      switch(ctx, :review_requested, false)
      quiet_around_now!(ctx.owner, "Europe/London")

      assert :ok = perform(n)
      assert_received {:telemetry_event, @held, _, %{reason: :mode}}
    end

    test "an update push due inside quiet hours waits until they end", ctx do
      ios_device!(ctx)
      n = notify_target_update!(ctx)
      quiet_around_now!(ctx.owner, "Europe/London")

      assert {:snooze, seconds} = perform(n)
      # The period ends an hour from now, to the second.
      assert seconds in 3598..3600
      refute_received {:telemetry_event, @held, _, _}
      refute_received {:telemetry_event, @sent, _, _}
    end

    test "a snoozed update push is sent once quiet hours are over", ctx do
      ios_device!(ctx)
      n = notify_target_update!(ctx)
      quiet_around_now!(ctx.owner, "Europe/London")
      assert {:snooze, _seconds} = perform(n)

      set_quiet!(ctx.owner, quiet_hours_enabled: false)
      expect(APNsMock, :send, fn _device, _payload -> :ok end)

      assert :ok = perform(n)

      assert_received {:telemetry_event, @sent, %{count: 1},
                       %{event_type: :target_status_changed}}
    end

    test "an update push whose switch was turned off while it waited is held", ctx do
      ios_device!(ctx)
      n = notify_target_update!(ctx)
      quiet_around_now!(ctx.owner, "Europe/London")
      assert {:snooze, _seconds} = perform(n)

      switch(ctx, :target_status_changed, false)
      set_quiet!(ctx.owner, quiet_hours_enabled: false)

      assert :ok = perform(n)
      assert_received {:telemetry_event, @held, _, %{reason: :mode}}
    end

    test "every decision event is held in quiet hours and every update event waits" do
      assert PushSettings.decision_events() ==
               [:review_requested, :task_unclaimed, :claim_expired, :after_goal_failed]

      assert PushSettings.update_events() ==
               [
                 :task_reviewed,
                 :goal_completed,
                 :target_status_changed,
                 :mentioned,
                 :agent_waiting,
                 :agent_hook_failed,
                 :agent_silent
               ]
    end
  end

  defp notify_target_update!(ctx) do
    switch(ctx, :target_status_changed, true)
    unique = System.unique_integer([:positive])

    {:ok, [n]} =
      Notifications.notify(:target_status_changed, [ctx.owner], %{
        title: "Q4 launch",
        url_path: "/targets/#{unique}",
        board_id: nil,
        metadata: %{"status" => "at_risk", "target_date" => "2026-12-01"},
        dedupe_key: "target_status:#{unique}:at_risk:1"
      })

    n
  end

  # Quiet hours from an hour ago to an hour from now on the clock in
  # `window_zone`, read in `settings_zone`.
  defp quiet_around_now!(user, window_zone, settings_zone \\ nil) do
    local = DateTime.now!(window_zone)

    clock = fn seconds ->
      local |> DateTime.add(seconds) |> DateTime.to_time() |> Time.truncate(:second)
    end

    set_quiet!(user,
      quiet_hours_enabled: true,
      quiet_start: clock.(-3600),
      quiet_end: clock.(3600),
      time_zone: settings_zone || window_zone
    )
  end

  defp set_quiet!(user, set) do
    {1, _} =
      PushSettings
      |> where([s], s.user_id == ^user.id)
      |> Repo.update_all(set: set)

    :ok
  end

  describe "failure_reason/1" do
    test "keeps known reasons and bounds the rest" do
      assert PushWorker.failure_reason(:not_configured) == :not_configured
      assert PushWorker.failure_reason(:rate_limited) == :rate_limited
      assert PushWorker.failure_reason(:timeout) == :unavailable
      assert PushWorker.failure_reason(:internal) == :unavailable
      assert PushWorker.failure_reason(:payload_too_large) == :rejected
      assert PushWorker.failure_reason("anything") == :rejected
    end
  end
end
