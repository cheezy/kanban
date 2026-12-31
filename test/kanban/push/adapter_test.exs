defmodule Kanban.Push.AdapterTest do
  # No test in this module sends a push: the platform adapters' responses are mapped from
  # structs built in the test, the facade is exercised against the Mox doubles
  # configured in config/test.exs, and no APNs or FCM credentials are ever
  # configured, so no Pigeon dispatcher runs. Kanban.Push.AdapterProgressSendTest
  # below sends to one of its own.
  use ExUnit.Case, async: true

  import Mox

  alias Kanban.Devices.Device
  alias Kanban.Push
  alias Kanban.Push.Adapter
  alias Kanban.Push.APNs
  alias Kanban.Push.FCM
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.Payload
  alias Kanban.Push.ProgressPayload

  setup :verify_on_exit!

  @collapse_id "review:task:4812"
  @at ~U[2026-12-31 10:00:00Z]
  @at_unix 1_798_711_200
  @goal %{id: 977, identifier: "G679", title: "Ship 1.1", status: :open}
  @counts %{total: 9, completed: 4, doing: 3, review: 2, blocked: 1}
  @content_state %{
    "goal_id" => 977,
    "identifier" => "G679",
    "title" => "Ship 1.1",
    "total" => 9,
    "completed" => 4,
    "doing" => 3,
    "review" => 2,
    "blocked" => 1,
    "finished" => false,
    "at" => @at_unix
  }

  defp device(attrs \\ []) do
    struct!(
      %Device{platform: :ios, push_token: "device-token", push_environment: :sandbox},
      attrs
    )
  end

  defp payload(attrs \\ []) do
    struct!(
      %Payload{collapse_id: @collapse_id, title: "Review W12", body: "Agent finished", badge: 3},
      attrs
    )
  end

  # An iPhone's follow. Its token and environment differ from the device's own,
  # so a mix-up of the two shows.
  defp follower(attrs \\ []) do
    struct!(
      %GoalProgressFollower{
        activity_token: "activity-token",
        environment: :production,
        device: device()
      },
      attrs
    )
  end

  defp android_follower(attrs \\ []) do
    follower(
      activity_token: nil,
      environment: nil,
      device: device([platform: :android, push_token: "android-token"] ++ attrs)
    )
  end

  defp update, do: ProgressPayload.update(@goal, @counts, hide_titles: false, at: @at)
  defp finish, do: ProgressPayload.finish(@goal, @counts, hide_titles: false, at: @at)

  defp activity_message(payload),
    do: APNs.build_progress_notification(follower(), payload, "com.example.app")

  # The message as FCM is sent it.
  defp android_message(payload) do
    android_follower()
    |> FCM.build_progress_notification(payload)
    |> Pigeon.Encodable.binary_payload()
    |> JSON.decode!()
    |> Map.fetch!("message")
  end

  # What each adapter makes of the notification Pigeon answers with.
  defp apns_result(response), do: APNs.map_response(%Pigeon.APNS.Notification{response: response})
  defp fcm_result(response), do: FCM.map_response(%Pigeon.FCM.Notification{response: response})

  defp activity_result(response),
    do: APNs.map_progress_response(%Pigeon.APNS.Notification{response: response})

  describe "APNs response mapping" do
    test "APNs maps 410 Unregistered to unregistered" do
      assert apns_result(:unregistered) == :unregistered
    end

    test "success is ok, 429 is rate_limited, an expired JWT and other reasons pass through" do
      assert apns_result(:success) == :ok
      assert apns_result(:too_many_requests) == {:error, :rate_limited}

      assert apns_result(:expired_provider_token) ==
               {:error, :expired_provider_token}

      # Only 410 Unregistered clears a token (§7.8); a malformed token does not.
      assert apns_result(:bad_device_token) == {:error, :bad_device_token}
      assert apns_result(:timeout) == {:error, :timeout}
      assert apns_result(:not_started) == {:error, :not_started}
    end

    test "a notification with no response, or anything else, is an unknown error" do
      assert apns_result(nil) == {:error, :unknown_error}
      assert APNs.map_response(:not_a_notification) == {:error, :unknown_error}
    end
  end

  describe "FCM response mapping" do
    test "FCM maps UNREGISTERED to unregistered" do
      assert fcm_result(:unregistered) == :unregistered
    end

    test "success is ok, QUOTA_EXCEEDED is rate_limited and other reasons pass through" do
      assert fcm_result(:success) == :ok
      assert fcm_result(:quota_exceeded) == {:error, :rate_limited}
      assert fcm_result(:unavailable) == {:error, :unavailable}
      assert fcm_result(:invalid_argument) == {:error, :invalid_argument}
    end

    test "a notification with no response, or anything else, is an unknown error" do
      assert fcm_result(nil) == {:error, :unknown_error}
      assert FCM.map_response(%{}) == {:error, :unknown_error}
    end
  end

  describe "credentials" do
    test "no credentials returns not_configured" do
      assert APNs.config() == {:error, :not_configured}
      assert FCM.config() == {:error, :not_configured}

      push = payload()
      assert APNs.send(device(), push) == {:error, :not_configured}
      assert FCM.send(%{device() | platform: :android}, push) == {:error, :not_configured}

      # With nothing configured no dispatcher was started, so nothing could
      # have reached Apple or Google.
      assert Kanban.Push.Supervisor.children({:error, :not_configured}, {:error, :not_configured}) ==
               []

      refute Process.whereis(APNs.SandboxDispatcher)
      refute Process.whereis(APNs.ProductionDispatcher)
      refute Process.whereis(FCM.Dispatcher)
    end

    test "credentials need every key present and non-blank" do
      keys = [:key, :service_account]
      full = [key: "k", service_account: %{"type" => "service_account"}]

      assert Adapter.credentials(full, keys) == {:ok, full}
      assert Adapter.credentials([], keys) == :error
      assert Adapter.credentials([key: "k"], keys) == :error
      assert Adapter.credentials([key: "  ", service_account: %{"a" => 1}], keys) == :error
      assert Adapter.credentials([key: "k", service_account: %{}], keys) == :error
      assert Adapter.credentials([key: :k, service_account: %{"a" => 1}], keys) == :error
    end

    test "configured credentials give a dispatcher per platform and APNs endpoint" do
      apns =
        {:ok, key: "pem-secret", key_identifier: "KEYID12345", team_id: "TEAMID1234", topic: "t"}

      fcm = {:ok, project_id: "kanban-test", service_account: %{"private_key" => "sa-secret"}}

      children = Kanban.Push.Supervisor.children(apns, fcm)

      assert Enum.map(children, & &1.id) ==
               [
                 APNs.SandboxDispatcher,
                 APNs.ProductionDispatcher,
                 Kanban.Push.Goth,
                 FCM.Dispatcher
               ]

      assert Enum.map(children, & &1.start) == [
               {Kanban.Push.Supervisor, :start_apns, [APNs.SandboxDispatcher, :dev]},
               {Kanban.Push.Supervisor, :start_apns, [APNs.ProductionDispatcher, :prod]},
               {Kanban.Push.Supervisor, :start_goth, []},
               {Kanban.Push.Supervisor, :start_fcm, []}
             ]

      # The specs name only what to start; the credentials are read at start
      # time, so a supervisor report about a child can never print them.
      refute inspect(children) =~ "secret"
    end

    test "a child started without credentials returns not_configured" do
      assert Kanban.Push.Supervisor.start_apns(APNs.SandboxDispatcher, :dev) ==
               {:error, :not_configured}

      assert Kanban.Push.Supervisor.start_goth() == {:error, :not_configured}
      assert Kanban.Push.Supervisor.start_fcm() == {:error, :not_configured}
    end
  end

  describe "notification building" do
    test "builds the APNs collapse id and the FCM collapse key" do
      apns = APNs.build_notification(device(), payload(), "com.example.app")

      assert apns.collapse_id == @collapse_id
      assert apns.topic == "com.example.app"
      assert apns.device_token == "device-token"

      assert apns.payload["aps"]["alert"] == %{
               "title" => "Review W12",
               "body" => "Agent finished"
             }

      assert apns.payload["aps"]["badge"] == 3
      assert apns.payload["aps"]["mutable-content"] == 1
      assert apns.payload["collapse_id"] == @collapse_id

      fcm = [platform: :android] |> device() |> FCM.build_notification(payload())

      assert fcm.target == {:token, "device-token"}
      assert fcm.android == %{"collapse_key" => @collapse_id, "priority" => "high"}
      assert fcm.notification == nil

      assert fcm.data == %{
               "collapse_id" => @collapse_id,
               "title" => "Review W12",
               "body" => "Agent finished",
               "count" => "3"
             }
    end

    test "a payload with no title or body is a silent, data-only push" do
      silent = payload(title: nil, body: "", badge: nil, data: %{task_id: 4812})

      apns = APNs.build_notification(device(), silent, "com.example.app")
      refute Map.has_key?(apns.payload["aps"], "alert")
      refute Map.has_key?(apns.payload["aps"], "badge")
      assert apns.payload["aps"]["content-available"] == 1
      assert apns.push_type == "background"
      assert apns.priority == 5
      assert apns.collapse_id == @collapse_id

      fcm = [platform: :android] |> device() |> FCM.build_notification(silent)
      assert fcm.notification == nil
      assert fcm.android == %{"collapse_key" => @collapse_id}
      assert fcm.data == %{"task_id" => "4812", "collapse_id" => @collapse_id}
    end

    test "a silent payload never carries a badge, a visible one carries 0" do
      silent = APNs.build_notification(device(), payload(title: nil, body: nil, badge: 4), "t")
      refute Map.has_key?(silent.payload["aps"], "badge")
      assert silent.push_type == "background"

      # 0 is in range: it clears the app icon's count.
      cleared = APNs.build_notification(device(), payload(badge: 0), "t")
      assert cleared.payload["aps"]["badge"] == 0

      # A negative badge is not a count and is left out.
      negative = APNs.build_notification(device(), payload(badge: -1), "t")
      refute Map.has_key?(negative.payload["aps"], "badge")
    end

    test "a data key named aps never replaces the APNs aps dictionary" do
      apns = APNs.build_notification(device(), payload(data: %{"aps" => "x"}), "t")

      assert apns.payload["aps"]["alert"]["title"] == "Review W12"
    end
  end

  describe "adapter choice" do
    test "the configured adapter is chosen per platform" do
      assert Push.adapter_for(:ios) == {:ok, Kanban.Push.APNsMock}
      assert Push.adapter_for(:android) == {:ok, Kanban.Push.FCMMock}

      ios = device()
      android = device(platform: :android, push_token: "android-token")
      push = payload()

      expect(Kanban.Push.APNsMock, :send, fn ^ios, ^push -> :ok end)
      expect(Kanban.Push.FCMMock, :send, fn ^android, ^push -> :unregistered end)

      assert Push.send(ios, push) == :ok
      assert Push.send(android, push) == :unregistered
    end

    test "an unknown platform has no adapter" do
      assert Push.adapter_for(:windows) == {:error, :unsupported_platform}
      assert Push.adapter_for(nil) == {:error, :unsupported_platform}

      assert [platform: nil] |> device() |> Push.send(payload()) ==
               {:error, :unsupported_platform}
    end
  end

  describe "a device with no push token" do
    test "the facade calls no adapter" do
      # verify_on_exit! fails the test if either mock is called.
      assert [push_token: nil] |> device() |> Push.send(payload()) == {:error, :no_push_token}
      assert [push_token: ""] |> device() |> Push.send(payload()) == {:error, :no_push_token}
    end

    test "the adapter helper refuses it" do
      assert [push_token: nil] |> device() |> Adapter.push_token() == {:error, :no_push_token}
      assert Adapter.push_token(device()) == {:ok, "device-token"}
    end
  end

  describe "APNs endpoint choice" do
    test "push_environment picks the sandbox or production dispatcher" do
      assert APNs.dispatcher_for(:sandbox) == {:ok, APNs.SandboxDispatcher}
      assert APNs.dispatcher_for(:production) == {:ok, APNs.ProductionDispatcher}
      assert APNs.dispatcher_for(nil) == {:error, :no_push_environment}
    end
  end

  describe "payload" do
    test "string_data stringifies keys and values and adds the collapse id" do
      assert [data: %{"kind" => :review, count: 2}] |> payload() |> Payload.string_data() == %{
               "count" => "2",
               "kind" => "review",
               "collapse_id" => @collapse_id
             }
    end

    test "visible? is true only with a non-empty title or body" do
      assert Payload.visible?(payload())
      assert [title: nil] |> payload() |> Payload.visible?()
      refute [title: nil, body: nil] |> payload() |> Payload.visible?()
      refute [title: "", body: ""] |> payload() |> Payload.visible?()
    end
  end

  describe "a goal's progress, Apple" do
    test "the update has the right type, topic, timestamp and content-state" do
      message = activity_message(update())

      assert message.push_type == "liveactivity"
      assert message.topic == "com.example.app.push-type.liveactivity"

      # The whole body: no alert, sound or badge, and nothing beside aps.
      assert message.payload == %{
               "aps" => %{
                 "timestamp" => @at_unix,
                 "event" => "update",
                 "content-state" => @content_state
               }
             }
    end

    test "it goes to the activity's token, never the device's, with no collapse id" do
      message = activity_message(update())

      assert message.device_token == "activity-token"
      assert message.collapse_id == nil
    end

    test "the end event carries a dismissal date" do
      assert activity_message(finish()).payload == %{
               "aps" => %{
                 "timestamp" => @at_unix,
                 "event" => "end",
                 "content-state" => @content_state,
                 "dismissal-date" => @at_unix + 4 * 60 * 60
               }
             }
    end

    test "the end event carries the dismissal date it is given" do
      payload =
        ProgressPayload.finish(@goal, @counts,
          hide_titles: false,
          at: @at,
          dismiss_at: DateTime.add(@at, -1, :hour)
        )

      assert activity_message(payload).payload["aps"]["dismissal-date"] == @at_unix - 3600
    end

    test "an update does not spend the activity's budget and the end arrives at once" do
      assert activity_message(update()).priority == 5
      assert activity_message(finish()).priority == 10
    end

    test "Apple gives up on it 12 hours after its time" do
      assert activity_message(update()).expiration == @at_unix + 12 * 60 * 60
    end

    test "the headers are the ones Apple reads" do
      headers = Pigeon.APNS.Shared.push_headers(nil, activity_message(finish()), [])

      assert Map.new(headers) |> Map.delete("content-length") == %{
               "apns-push-type" => "liveactivity",
               "apns-topic" => "com.example.app.push-type.liveactivity",
               "apns-priority" => "10",
               "apns-expiration" => "#{@at_unix + 12 * 60 * 60}"
             }
    end
  end

  describe "a goal's progress, Google" do
    test "the message is data only with kind goal_progress" do
      assert android_message(update()) == %{
               "token" => "android-token",
               "android" => %{"collapse_key" => "goal_progress:977", "ttl" => "43200s"},
               "data" => %{
                 "kind" => "goal_progress",
                 "event" => "update",
                 "collapse_id" => "goal_progress:977",
                 "goal_id" => "977",
                 "identifier" => "G679",
                 "title" => "Ship 1.1",
                 "total" => "9",
                 "completed" => "4",
                 "doing" => "3",
                 "review" => "2",
                 "blocked" => "1",
                 "finished" => "false",
                 "at" => "#{@at_unix}"
               }
             }
    end

    test "the end has the event end and wakes the device" do
      message = android_message(finish())

      assert message["data"]["event"] == "end"

      assert message["android"] == %{
               "collapse_key" => "goal_progress:977",
               "ttl" => "43200s",
               "priority" => "high"
             }
    end
  end

  describe "a goal's progress, Apple's answers" do
    test "an accepted message is ok and 410 Unregistered is a dead token" do
      assert activity_result(:success) == :ok
      assert activity_result(:unregistered) == :unregistered
    end

    test "a bad environment answer is reported as a dead token" do
      # What production answers for a sandbox token.
      assert activity_result(:bad_device_token) == :unregistered
    end

    test "an expired token and a token of another topic are dead tokens" do
      assert activity_result(:expired_token) == :unregistered
      assert activity_result(:device_token_not_for_topic) == :unregistered
    end

    test "a refused key is the same error as for a push" do
      assert activity_result(:expired_provider_token) == {:error, :expired_provider_token}
      assert activity_result(:invalid_provider_token) == {:error, :invalid_provider_token}

      # A key of the other environment is no dead token either.
      assert activity_result(:bad_environment_key_id_in_token) ==
               {:error, :bad_environment_key_id_in_token}
    end

    test "an outage and too many requests are the same errors as for a push" do
      assert activity_result(:service_unavailable) == {:error, :service_unavailable}
      assert activity_result(:timeout) == {:error, :timeout}
      assert activity_result(:not_started) == {:error, :not_started}
      assert activity_result(:too_many_requests) == {:error, :rate_limited}
    end

    test "no answer, or anything else, is an unknown error" do
      assert activity_result(nil) == {:error, :unknown_error}
      assert APNs.map_progress_response(:not_a_notification) == {:error, :unknown_error}
    end
  end

  describe "a goal's progress, the token and the adapter" do
    test "each platform's follow reaches its own adapter" do
      iphone = follower()
      android = android_follower()
      payload = update()

      expect(Kanban.Push.APNsMock, :send_progress, fn ^iphone, ^payload -> :unregistered end)
      expect(Kanban.Push.FCMMock, :send_progress, fn ^android, ^payload -> :ok end)

      assert Push.send_progress(iphone, payload) == :unregistered
      assert Push.send_progress(android, payload) == :ok
    end

    test "an iPhone with no push token of its own is still sent to" do
      expect(Kanban.Push.APNsMock, :send_progress, fn _follower, _payload -> :ok end)

      assert [device: device(push_token: nil)] |> follower() |> Push.send_progress(update()) ==
               :ok
    end

    test "an iPhone's follow with no activity token calls no adapter" do
      # The device's own token is there and is not used in its place.
      assert [activity_token: nil] |> follower() |> Push.send_progress(update()) ==
               {:error, :no_push_token}

      assert [activity_token: ""] |> follower() |> Push.send_progress(update()) ==
               {:error, :no_push_token}
    end

    test "an Android device with no push token calls no adapter" do
      assert [push_token: nil] |> android_follower() |> Push.send_progress(update()) ==
               {:error, :no_push_token}
    end

    test "an unknown platform has no adapter" do
      assert [platform: :windows] |> android_follower() |> Push.send_progress(update()) ==
               {:error, :unsupported_platform}
    end

    test "the token is the activity's for an iPhone and the device's for Android" do
      assert Adapter.progress_token(follower()) == {:ok, "activity-token"}
      assert Adapter.progress_token(android_follower()) == {:ok, "android-token"}
    end

    test "no credentials returns not_configured" do
      assert APNs.send_progress(follower(), update()) == {:error, :not_configured}
      assert FCM.send_progress(android_follower(), update()) == {:error, :not_configured}
    end

    test "inspecting a follow shows neither token" do
      shown = inspect(follower(), limit: :infinity)

      refute shown =~ "activity-token"
      refute shown =~ "device-token"
    end
  end
end

defmodule Kanban.Push.AdapterProgressSendTest do
  @moduledoc """
  Sends a goal's progress through the real adapters to dispatchers that answer
  from here, so nothing connects to Apple or Google. Not async: the dispatchers'
  names and the adapters' credentials are global.
  """
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]
  import Kanban.AccountsFixtures, only: [user_scope_fixture: 0]
  import Kanban.DevicesFixtures, only: [device_fixture: 2]
  import Kanban.GoalProgressFixtures

  alias Kanban.Devices.Device
  alias Kanban.Push.APNs
  alias Kanban.Push.FCM
  alias Kanban.Push.Payload
  alias Kanban.Push.ProgressPayload

  defmodule Recorder do
    @moduledoc """
    Tells the test what was pushed to which dispatcher, and answers with
    `:answer`, or crashes when that is `:crash`.
    """
    @behaviour Pigeon.Adapter

    @impl true
    def init(opts), do: {:ok, Map.new(opts)}

    @impl true
    def handle_push(_notification, %{answer: :crash} = state) do
      send(state.test, {:crashing, self()})
      raise "no access token"
    end

    def handle_push(notification, state) do
      send(state.test, {:pushed, state.supervisor, notification})
      Pigeon.Tasks.process_on_response(%{notification | response: state.answer})
      {:noreply, state}
    end

    @impl true
    def handle_info(_message, state), do: {:noreply, state}
  end

  setup do
    configure(APNs, key: "k", key_identifier: "i", team_id: "t", topic: "com.example.app")
    configure(FCM, project_id: "p", service_account: %{"type" => "service_account"})

    %{scope: user_scope_fixture()}
  end

  defp configure(adapter, credentials) do
    before = Application.fetch_env(:kanban, adapter)
    Application.put_env(:kanban, adapter, credentials)

    on_exit(fn ->
      case before do
        {:ok, config} -> Application.put_env(:kanban, adapter, config)
        :error -> Application.delete_env(:kanban, adapter)
      end
    end)
  end

  # Both APNs endpoints and FCM, each answering `answer`.
  defp start_dispatchers(answer) do
    start_dispatcher(APNs.SandboxDispatcher, answer)
    start_dispatcher(APNs.ProductionDispatcher, answer)
    start_dispatcher(FCM.Dispatcher, answer)
  end

  defp start_dispatcher(name, answer) do
    opts = [name: name, adapter: Recorder, pool_size: 1, test: self(), answer: answer]
    start_supervised!(%{id: name, start: {Pigeon.Dispatcher, :start_link, [opts]}})
  end

  # Sends `message` to a dispatcher that answers `:crash`, and returns when its
  # worker is gone, so its crash report is logged.
  defp crash_worker(dispatcher, message) do
    :ok = Pigeon.push(dispatcher, message, on_response: fn _answer -> :ok end)
    assert_receive {:crashing, worker}
    monitor = Process.monitor(worker)
    assert_receive {:DOWN, ^monitor, :process, ^worker, _reason}
  end

  # A stored iPhone's follow of a goal. goal_follow_fixture/3 gives it the
  # production environment, and the device has the sandbox one.
  defp iphone_follow(scope) do
    device = device_fixture(scope, %{push_token: "device-token", push_environment: :sandbox})
    %{goal_follow_fixture(scope, device) | device: device}
  end

  defp payload do
    counts = %{total: 2, completed: 1, doing: 1, review: 0, blocked: 0}
    goal = %{id: 977, identifier: "G679", title: "Ship 1.1", status: :open}
    ProgressPayload.update(goal, counts, hide_titles: false)
  end

  test "the environment of the follow picks the server, not the device's", %{scope: scope} do
    start_dispatchers(:success)
    follow = iphone_follow(scope)
    token = follow.activity_token

    assert APNs.send_progress(follow, payload()) == :ok
    assert_receive {:pushed, APNs.ProductionDispatcher, message}
    assert message.device_token == token
    assert message.topic == "com.example.app.push-type.liveactivity"

    production_device = %{follow.device | push_environment: :production}
    sandbox = %{follow | environment: :sandbox, device: production_device}

    assert APNs.send_progress(sandbox, payload()) == :ok
    assert_receive {:pushed, APNs.SandboxDispatcher, %{device_token: ^token}}
    refute_received {:pushed, _dispatcher, _message}
  end

  test "a follow with no environment is sent nowhere", %{scope: scope} do
    start_dispatchers(:success)
    follow = %{iphone_follow(scope) | environment: nil}

    assert APNs.send_progress(follow, payload()) == {:error, :no_push_environment}
    refute_received {:pushed, _dispatcher, _message}
  end

  test "a dead activity token is reported as gone and the device's own token is untouched", ctx do
    start_dispatchers(:unregistered)
    follow = iphone_follow(ctx.scope)

    assert APNs.send_progress(follow, payload()) == :unregistered
    assert Repo.get!(Device, follow.device_id).push_token == "device-token"
    assert reload_follow(follow).activity_token == follow.activity_token
  end

  test "a sandbox token at production Apple is dead, and the device keeps its own", ctx do
    start_dispatchers(:bad_device_token)
    follow = iphone_follow(ctx.scope)

    assert APNs.send_progress(follow, payload()) == :unregistered
    assert_receive {:pushed, APNs.ProductionDispatcher, _message}
    assert Repo.get!(Device, follow.device_id).push_token == "device-token"
  end

  test "a token that cannot be in a request path is dead and never reaches Pigeon", ctx do
    start_dispatchers(:success)
    follow = iphone_follow(ctx.scope)

    assert APNs.send_progress(%{follow | activity_token: "ab12\n"}, payload()) == :unregistered
    assert APNs.send_progress(%{follow | activity_token: "ab 12"}, payload()) == :unregistered
    assert APNs.send_progress(%{follow | activity_token: "ab/12"}, payload()) == :unregistered
    assert APNs.send_progress(%{follow | activity_token: "é"}, payload()) == :unregistered
    refute_received {:pushed, _dispatcher, _message}
  end

  test "a push to a device token that cannot be in a request path is a bad token", ctx do
    start_dispatchers(:success)
    device = iphone_follow(ctx.scope).device
    push = %Payload{collapse_id: "review:task:1", title: "Ready", body: "Look", data: %{}}

    assert APNs.send(%{device | push_token: "ab12\n"}, push) == {:error, :bad_device_token}
    refute_received {:pushed, _dispatcher, _message}

    assert APNs.send(device, push) == :ok
    assert_receive {:pushed, APNs.SandboxDispatcher, %{device_token: "device-token"}}
  end

  test "a worker that crashes while it sends logs neither the token nor the message", ctx do
    start_dispatcher(APNs.ProductionDispatcher, :crash)
    follow = %{iphone_follow(ctx.scope) | activity_token: "activity-secret"}
    message = APNs.build_progress_notification(follow, payload(), "com.example.app")

    log = capture_log(fn -> crash_worker(APNs.ProductionDispatcher, message) end)

    assert log =~ "#Pigeon.APNS.Notification<response: nil, ...>"
    refute log =~ "activity-secret"
    refute log =~ "Ship 1.1"
  end

  test "a Google worker that crashes logs neither the token nor the message", ctx do
    start_dispatcher(FCM.Dispatcher, :crash)
    device = device_fixture(ctx.scope, %{platform: :android, push_token: "android-secret"})
    follow = %{goal_follow_fixture(ctx.scope, device) | device: device}
    message = FCM.build_progress_notification(follow, payload())

    log = capture_log(fn -> crash_worker(FCM.Dispatcher, message) end)

    assert log =~ "#Pigeon.FCM.Notification<response: nil, ...>"
    refute log =~ "android-secret"
    refute log =~ "Ship 1.1"
  end

  test "an outage is an error and no dead token", %{scope: scope} do
    start_dispatchers(:service_unavailable)

    assert scope |> iphone_follow() |> APNs.send_progress(payload()) ==
             {:error, :service_unavailable}
  end

  test "an Android follow goes to the device's own token through FCM", %{scope: scope} do
    start_dispatchers(:success)
    device = device_fixture(scope, %{platform: :android, push_token: "android-token"})
    follow = %{goal_follow_fixture(scope, device) | device: device}

    assert FCM.send_progress(follow, payload()) == :ok
    assert_receive {:pushed, FCM.Dispatcher, %{target: {:token, "android-token"}} = message}
    assert message.data["kind"] == "goal_progress"
  end

  test "a dead Android token is reported as gone", %{scope: scope} do
    start_dispatchers(:unregistered)
    device = device_fixture(scope, %{platform: :android, push_token: "android-token"})
    follow = %{goal_follow_fixture(scope, device) | device: device}

    assert FCM.send_progress(follow, payload()) == :unregistered
  end
end
