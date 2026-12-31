defmodule Kanban.Devices.IdempotencyKeyTest do
  @moduledoc """
  The key of a captured task (W3443): how `Kanban.Devices.Nonces.capture_key/3`
  builds it, what is stored for it, and when `captured_task_id/2` refuses it.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Devices.IdempotencyKey
  alias Kanban.Devices.Nonce
  alias Kanban.Devices.Nonces
  alias Kanban.Tasks.Task

  @now ~U[2026-11-19 12:00:00Z]
  @key "0b6f3c1e-8d5a-4f1b-9a2e-7c4d6e8f0a1b"
  @request ~s([55,"work","Add the member table",null])

  setup do
    scope = Scope.for_user(user_fixture())
    %{phone: device_fixture(scope), tablet: device_fixture(scope, %{device_class: :tablet})}
  end

  defp store!(key, task_id) do
    {:ok, :ok} =
      Repo.transaction(fn ->
        :ok = Nonces.claim(key, @now)
        Nonces.record(key, %Task{id: task_id, title: "Add the member table"})
      end)

    {:ok, nonce} = Nonces.find_replay(key, @now)
    nonce
  end

  test "capture is a known action", ctx do
    key = Nonces.capture_key(ctx.phone, @key, @request)

    assert %IdempotencyKey{status: 201} = key
    assert key.device_id == ctx.phone.id
    assert {:ok, 42} = Nonces.captured_task_id(key, store!(key, 42))
  end

  test "a capture is stored as 201 with the task's id and a digest only", ctx do
    key = Nonces.capture_key(ctx.phone, @key, @request)

    assert %Nonce{response_status: 201, response_body: body} = store!(key, 42)
    assert body == %{"task_id" => 42, "request_sha256" => key.request_hash}
  end

  test "a decision's key is stored as 200 and carries no request digest", ctx do
    key = Nonces.idempotency_key(ctx.phone, :approve, 42, @key, &%{id: &1.id})

    assert %IdempotencyKey{status: 200, request_hash: nil} = key
    assert %Nonce{response_status: 200, response_body: %{"id" => 42}} = store!(key, 42)
  end

  test "another request with the same key finds the same row and is refused", ctx do
    nonce = ctx.phone |> Nonces.capture_key(@key, @request) |> store!(42)

    for request <- [~s([55,"defect","Add the member table",null]), "", @request <> " "] do
      other = Nonces.capture_key(ctx.phone, @key, request)
      assert {:ok, found} = Nonces.find_replay(other, @now)
      assert found.id == nonce.id
      assert Nonces.captured_task_id(other, found) == {:error, :idempotency_key_reused}
    end
  end

  test "a stored result without a digest is refused, never answered", ctx do
    key = Nonces.capture_key(ctx.phone, @key, @request)

    for body <- [nil, %{}, %{"task_id" => 42}, %{"task_id" => 42, "request_sha256" => nil}] do
      assert Nonces.captured_task_id(key, %Nonce{response_body: body}) ==
               {:error, :idempotency_key_reused}
    end
  end

  test "another device or another key finds nothing", ctx do
    ctx.phone |> Nonces.capture_key(@key, @request) |> store!(42)

    assert ctx.tablet |> Nonces.capture_key(@key, @request) |> Nonces.find_replay(@now) == :none
    assert ctx.phone |> Nonces.capture_key("other", @request) |> Nonces.find_replay(@now) == :none
  end

  test "a decision with the same key is another row", ctx do
    ctx.phone |> Nonces.capture_key(@key, @request) |> store!(42)
    decision = Nonces.idempotency_key(ctx.phone, :approve, 42, @key, &%{id: &1.id}, @request)

    assert Nonces.find_replay(decision, @now) == :none
  end

  test "two keys with one request store different digests, so text cannot be matched", ctx do
    first = Nonces.capture_key(ctx.phone, @key, @request)
    second = Nonces.capture_key(ctx.phone, "other", @request)

    refute first.request_hash == second.request_hash
    refute first.request_hash == Kanban.Devices.DeviceToken.hash_token(@request)
  end

  test "inspect shows no hash", ctx do
    key = Nonces.capture_key(ctx.phone, @key, @request)

    assert inspect(key) == "#Kanban.Devices.IdempotencyKey<device_id: #{ctx.phone.id}>"
  end
end
