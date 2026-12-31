defmodule Kanban.Reviews.ApprovalTest do
  # async: false - the plan tests switch the global :plans_enforced application env on.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Reviews.Approval
  alias Kanban.Reviews.ApprovalChallenge
  alias Kanban.Reviews.ApprovalChallengePurgeWorker
  alias Kanban.Reviews.DecisionChecks
  alias Kanban.Tasks

  @requested_at ~U[2026-11-18 09:30:00Z]
  @requested_param "2026-11-18T09:30:00Z"

  setup do
    user = user_fixture()
    scope = Scope.for_user(user)
    board = board_fixture(user)
    review = column_fixture(board, %{name: "Review", position: 1})
    _done = column_fixture(board, %{name: "Done", position: 2})
    key = approval_keypair_fixture()
    phone = device_fixture(scope, %{device_class: :phone, approval_public_key: key.public_key})

    %{user: user, scope: scope, board: board, review: review, key: key, phone: phone}
  end

  defp pending_task!(column, attrs \\ %{}) do
    {:ok, task} =
      column
      |> task_fixture(%{title: "Approve me"})
      |> Tasks.update_task(%{needs_review: true, completed_by_agent: "Claude"})

    task
    |> Ecto.Changeset.change(Map.merge(%{review_requested_at: @requested_at}, attrs))
    |> Repo.update!()
  end

  defp large_change, do: %{actual_files_changed: Enum.map_join(1..11, ", ", &"lib/f#{&1}.ex")}

  defp signed_params(key, nonce, task_id, requested_at \\ @requested_at) do
    message = Approval.signing_string(nonce, task_id, requested_at)

    %{
      "review_requested_at" => Approval.stamp(requested_at),
      "nonce" => nonce,
      "signature" => sign_approval(key.private_key, message)
    }
  end

  # The review_fingerprint the review screen would return for the task now.
  defp shown(task),
    do: %{
      "review_fingerprint" => task |> Repo.reload!() |> ApprovalChallenge.review_fingerprint()
    }

  defp challenge!(ctx, task, now \\ DateTime.utc_now()) do
    {:ok, challenge, _task} =
      Approval.issue_challenge(ctx.scope, ctx.phone, task.id, shown(task), now)

    challenge
  end

  defp rejected_rows,
    do: AuditLog.list_events([action: :approval_signature_rejected], order: :asc)

  defp challenge_ids, do: ApprovalChallenge |> select([c], c.id) |> Repo.all()

  describe "signing_string/3 and verify_signature/3" do
    test "verifies a P-256 signature over the canonical string", %{key: key} do
      nonce = "sdan_" <> String.duplicate("A", 43)
      message = Approval.signing_string(nonce, 8597, @requested_at)

      assert message ==
               "stride-approval-v1\n#{nonce}\n8597\n2026-11-18T09:30:00Z\napprove"

      assert Approval.signing_string(nonce, 1, nil) ==
               "stride-approval-v1\n#{nonce}\n1\n\napprove"

      signature = sign_approval(key.private_key, message)
      assert Approval.verify_signature(key.public_key, message, signature)

      other = approval_keypair_fixture()
      refute Approval.verify_signature(other.public_key, message, signature)

      for tampered <- [
            Approval.signing_string(nonce, 8598, @requested_at),
            Approval.signing_string(nonce, 8597, ~U[2026-11-18 09:30:01Z]),
            String.replace(message, "approve", "request_changes")
          ] do
        refute Approval.verify_signature(key.public_key, tampered, signature)
      end

      # A raw r||s signature (64 bytes) is not DER, so it is refused.
      raw = :crypto.strong_rand_bytes(64) |> Base.url_encode64(padding: false)

      for bad <- [raw, "not base64!", "", String.duplicate("A", 300)] do
        refute Approval.verify_signature(key.public_key, message, bad)
      end

      # Only the canonical unpadded spelling verifies, for the signature and
      # for the key: padding, or stray low bits in the last character, is refused.
      padded = signature |> Base.url_decode64!(padding: false) |> Base.url_encode64()

      if padded != signature do
        refute Approval.verify_signature(key.public_key, message, padded)
      end

      refute Approval.verify_signature(key.public_key <> "=", message, signature)

      flipped = low_bits(key.public_key)

      assert Base.url_decode64!(flipped, padding: false) ==
               Base.url_decode64!(key.public_key, padding: false)

      refute Approval.verify_signature(flipped, message, signature)

      refute Approval.verify_signature("not-a-key", message, signature)
      refute Approval.verify_signature(nil, message, signature)
      refute Approval.verify_signature(key.public_key, message, nil)
    end
  end

  # A P-256 key is 65 bytes, so its last base64 character has two unused
  # bits; setting the lowest one keeps the bytes a lenient decoder returns.
  defp low_bits(encoded) do
    {head, last} = String.split_at(encoded, -1)
    alphabet = ~c"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    index = Enum.find_index(alphabet, &(&1 == :binary.first(last)))
    head <> <<Enum.at(alphabet, Bitwise.bor(index, 1))>>
  end

  describe "issue_challenge/5 and approve/5" do
    test "a device revoked while its approval is in flight does not approve", ctx do
      task = pending_task!(ctx.review)
      challenge = challenge!(ctx, task)
      params = signed_params(ctx.key, challenge.nonce, task.id)

      # The request was admitted with the device as it was; the row is revoked now.
      ctx.phone |> Ecto.Changeset.change(revoked_at: ~U[2026-11-18 09:40:00Z]) |> Repo.update!()

      assert {:error, :revoked} = Approval.approve(ctx.scope, ctx.phone, task.id, params)
      assert Repo.get!(Kanban.Tasks.Task, task.id).review_status in [nil, :pending]
      assert Repo.get!(ApprovalChallenge, challenge.id).used_at == nil
    end

    test "a challenge is single-use and expires after 2 minutes", ctx do
      task = pending_task!(ctx.review)
      now = ~U[2026-11-19 10:00:00Z]

      assert {:ok, challenge, _task} =
               Approval.issue_challenge(ctx.scope, ctx.phone, task.id, shown(task), now)

      assert challenge.nonce =~ ~r/\Asdan_[A-Za-z0-9_-]{43}\z/
      assert challenge.expires_at == ~U[2026-11-19 10:02:00Z]
      assert challenge.review_requested_at == @requested_at

      stored = Repo.get!(ApprovalChallenge, challenge.id)
      assert stored.nonce == nil
      refute stored.nonce_hash == challenge.nonce

      params = signed_params(ctx.key, challenge.nonce, task.id)

      assert {:error, {:signature_rejected, :expired}} =
               Approval.approve(ctx.scope, ctx.phone, task.id, params, ~U[2026-11-19 10:02:00Z])

      fresh = challenge!(ctx, task)
      params = signed_params(ctx.key, fresh.nonce, task.id)

      assert {:ok, %{review_status: :approved}} =
               Approval.approve(ctx.scope, ctx.phone, task.id, params)

      assert Repo.get!(ApprovalChallenge, fresh.id).used_at

      # The same review back in Review with the same stamp: the used nonce is refused.
      task
      |> Repo.reload!()
      |> Ecto.Changeset.change(review_status: nil, column_id: ctx.review.id)
      |> Repo.update!()

      assert {:error, {:signature_rejected, :reused}} =
               Approval.approve(ctx.scope, ctx.phone, task.id, params)

      assert Enum.map(rejected_rows(), & &1.metadata["reason"]) == ["expired", "reused"]
    end

    test "checks run in the documented order", ctx do
      owner = user_fixture()
      shared = board_fixture(owner)
      shared_review = column_fixture(shared, %{name: "Review"})
      {:ok, _} = Boards.add_user_to_board(shared, ctx.user, :read_only, owner)
      read_only = pending_task!(shared_review, large_change())

      decided =
        ctx.review
        |> pending_task!(large_change())
        |> Ecto.Changeset.change(review_status: :approved)
        |> Repo.update!()

      large = pending_task!(ctx.review, large_change())
      small = pending_task!(ctx.review)
      no_signature = %{"review_requested_at" => @requested_param}

      # 1. Access beats every later check.
      assert {:error, :not_found} =
               Approval.approve(ctx.scope, ctx.phone, read_only.id, no_signature)

      # 2. A missing or malformed review_requested_at beats the state.
      for bad <- [%{}, %{"review_requested_at" => "yesterday"}, %{"review_requested_at" => 5}] do
        assert {:error, {:bad_request, _message}} =
                 Approval.approve(ctx.scope, ctx.phone, decided.id, bad)
      end

      # 3. State beats the guard and the signature.
      assert {:error, {:conflict, :already_decided, %{id: id}}} =
               Approval.approve(ctx.scope, ctx.phone, decided.id, no_signature)

      assert id == decided.id

      assert {:error, {:conflict, :resubmitted, _task}} =
               Approval.approve(ctx.scope, ctx.phone, large.id, %{
                 "review_requested_at" => "2026-11-18T09:31:00Z"
               })

      # 4. The guard beats the signature.
      assert {:error, {:too_large_for_phone, %{files: 11}, %{max_files: 10}}} =
               Approval.approve(ctx.scope, ctx.phone, large.id, no_signature)

      # Only now is the signature checked, and only its refusal is audited.
      assert rejected_rows() == []

      assert {:error, {:signature_rejected, :missing}} =
               Approval.approve(ctx.scope, ctx.phone, small.id, no_signature)

      assert [%{metadata: %{"reason" => "missing"}}] = rejected_rows()
    end

    test "a challenge runs checks 1 to 4 and binds the task's own stamp", ctx do
      large = pending_task!(ctx.review, large_change())

      # 2. A missing or malformed fingerprint is a bad request before the
      # state and the guard.
      for bad <- [%{}, %{"review_fingerprint" => "nope"}] do
        assert {:error, {:bad_request, _message}} =
                 Approval.issue_challenge(
                   ctx.scope,
                   ctx.phone,
                   large.id,
                   Map.put(bad, "review_requested_at", "2026-11-18T09:31:00Z")
                 )
      end

      assert {:error, {:too_large_for_phone, _size, _limits}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, large.id, shown(large))

      assert {:error, {:conflict, :resubmitted, _task}} =
               Approval.issue_challenge(
                 ctx.scope,
                 ctx.phone,
                 large.id,
                 Map.put(shown(large), "review_requested_at", "2026-11-18T09:31:00Z")
               )

      assert {:error, :not_found} = Approval.issue_challenge(ctx.scope, ctx.phone, -1, %{})
      assert Repo.aggregate(ApprovalChallenge, :count) == 0
    end
  end

  # The task fields the review screen shows (design §6.4, §7.5), and the
  # description, which decision 17 binds too: an edit to any of them after
  # the challenge must refuse the approval.
  @shown_edits [
    title: "Approve me, edited",
    description: "Edited after the challenge",
    priority: :critical,
    time_spent_minutes: 999,
    acceptance_criteria: "A criterion the reviewer never saw",
    security_considerations: ["A consideration the reviewer never saw"]
  ]

  defp edit!(task, attrs) do
    task |> Repo.reload!() |> Ecto.Changeset.change(attrs) |> Repo.update!()
  end

  defp approve_with(ctx, task, challenge) do
    Approval.approve(
      ctx.scope,
      ctx.phone,
      task.id,
      signed_params(ctx.key, challenge.nonce, task.id)
    )
  end

  defp assert_refused(ctx, task, challenge) do
    assert {:error, {:signature_rejected, :invalid}} = approve_with(ctx, task, challenge)
    assert Repo.get!(Kanban.Tasks.Task, task.id).review_status in [nil, :pending]
    assert Repo.get!(ApprovalChallenge, challenge.id).used_at == nil
  end

  describe "review_fingerprint/1 and an edit after the challenge" do
    test "approves an unedited task", ctx do
      task = pending_task!(ctx.review, %{acceptance_criteria: "It works", description: "Why"})
      challenge = challenge!(ctx, task)

      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge)
    end

    test "refuses after acceptance criteria change", ctx do
      task = pending_task!(ctx.review, %{acceptance_criteria: "It works"})
      challenge = challenge!(ctx, task)
      edit!(task, acceptance_criteria: "It works\nAnd it ships without review")

      assert_refused(ctx, task, challenge)
      assert [%{metadata: %{"reason" => "invalid"}}] = rejected_rows()

      # A fresh challenge binds the criteria as they are now.
      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge!(ctx, task))
    end

    test "refuses after any task field the review screen shows changes", ctx do
      for {field, value} <- @shown_edits do
        task = pending_task!(ctx.review, %{description: "Why", acceptance_criteria: "It works"})
        challenge = challenge!(ctx, task)
        edit!(task, [{field, value}])

        assert {:error, {:signature_rejected, :invalid}} = approve_with(ctx, task, challenge),
               "an edit to #{field} after the challenge was approved"
      end
    end

    test "refuses after a whitespace-only edit", ctx do
      task = pending_task!(ctx.review, %{acceptance_criteria: "It works"})
      challenge = challenge!(ctx, task)
      edit!(task, acceptance_criteria: "It works ")

      assert_refused(ctx, task, challenge)
    end

    test "approves after an edit is reverted", ctx do
      task = pending_task!(ctx.review, %{acceptance_criteria: "It works"})
      challenge = challenge!(ctx, task)
      edit!(task, acceptance_criteria: "Something else", title: "Another title")
      edit!(task, acceptance_criteria: "It works", title: "Approve me")

      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge)
    end

    test "approves after an edit to fields the review screen does not show", ctx do
      task = pending_task!(ctx.review)
      challenge = challenge!(ctx, task)

      edit!(task,
        why: "Edited after the challenge",
        complexity: :large,
        position: 42,
        updated_at: ~N[2030-01-01 00:00:00]
      )

      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge)
    end

    test "fingerprints a nil description", ctx do
      task = pending_task!(ctx.review, %{description: nil, acceptance_criteria: nil})

      assert ApprovalChallenge.review_fingerprint(task) =~ ~r/\A[0-9a-f]{64}\z/

      challenge = challenge!(ctx, task)
      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge)
    end

    test "fingerprint is deterministic", ctx do
      task = pending_task!(ctx.review, %{description: "Why", acceptance_criteria: "It works"})
      fingerprint = ApprovalChallenge.review_fingerprint(task)

      assert fingerprint =~ ~r/\A[0-9a-f]{64}\z/
      assert ApprovalChallenge.review_fingerprint(task) == fingerprint
      assert task |> Repo.reload!() |> ApprovalChallenge.review_fingerprint() == fingerprint

      # Preloads and fields outside the fingerprint leave it unchanged.
      assert task
             |> Repo.reload!()
             |> Repo.preload(column: :board)
             |> Map.merge(%{position: 7, why: "Other"})
             |> ApprovalChallenge.review_fingerprint() == fingerprint

      refute ApprovalChallenge.review_fingerprint(%{task | title: "Other"}) == fingerprint
    end

    test "covers every task field the review read renders", ctx do
      task = pending_task!(ctx.review, %{description: "Why", acceptance_criteria: "It works"})
      fingerprint = ApprovalChallenge.review_fingerprint(task)

      # Not edited in place: ids and the identifier never change, board and
      # goal are other records, and completed_by_agent is a completion field.
      not_task_fields = [:id, :identifier, :board, :goal]

      rendered =
        task
        |> Repo.preload([:parent, column: :board])
        |> KanbanWeb.API.Me.ReviewJSON.task()
        |> Map.keys()
        |> Kernel.--(not_task_fields)

      edits = Keyword.put(@shown_edits, :completed_by_agent, "Another agent")

      for field <- rendered do
        assert Keyword.has_key?(edits, field), "the review read renders #{field}, untested here"
        changed = Map.put(task, field, Keyword.fetch!(edits, field))

        refute ApprovalChallenge.review_fingerprint(changed) == fingerprint,
               "the review read renders #{field}, but the fingerprint ignores it"
      end
    end
  end

  describe "issue_challenge/5 and the review_fingerprint the screen sent" do
    test "refuses a missing review_fingerprint", ctx do
      task = pending_task!(ctx.review)

      for params <- [%{}, %{"review_requested_at" => @requested_param}] do
        assert {:error, {:bad_request, message}} =
                 Approval.issue_challenge(ctx.scope, ctx.phone, task.id, params)

        assert message =~ "review_fingerprint is required"
      end

      assert challenge_ids() == []
    end

    test "refuses a malformed review_fingerprint", ctx do
      task = pending_task!(ctx.review)
      fingerprint = ApprovalChallenge.review_fingerprint(task)

      malformed = [
        nil,
        "",
        42,
        ["#{fingerprint}"],
        %{"value" => fingerprint},
        String.upcase(fingerprint),
        String.slice(fingerprint, 0, 63),
        fingerprint <> "0",
        fingerprint <> "\n",
        " " <> String.slice(fingerprint, 1, 63),
        String.duplicate("g", 64)
      ]

      for value <- malformed do
        assert {:error, {:bad_request, _message}} =
                 Approval.issue_challenge(ctx.scope, ctx.phone, task.id, %{
                   "review_fingerprint" => value
                 }),
               "#{inspect(value)} was accepted as a review_fingerprint"
      end

      assert challenge_ids() == []
    end

    test "refuses a fingerprint the task no longer has", ctx do
      task = pending_task!(ctx.review, %{acceptance_criteria: "It works"})
      loaded = shown(task)
      edit!(task, acceptance_criteria: "It works\nAnd it ships without review")

      assert {:error, {:conflict, :edited, current}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, task.id, loaded)

      assert current.acceptance_criteria == "It works\nAnd it ships without review"
      assert challenge_ids() == []

      # Reloading the screen gives the fingerprint a challenge accepts.
      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge!(ctx, task))
    end

    test "refuses after any task field the review screen shows changes", ctx do
      for {field, value} <- @shown_edits do
        task = pending_task!(ctx.review, %{description: "Why", acceptance_criteria: "It works"})
        loaded = shown(task)
        edit!(task, [{field, value}])

        assert {:error, {:conflict, :edited, _task}} =
                 Approval.issue_challenge(ctx.scope, ctx.phone, task.id, loaded),
               "an edit to #{field} after the screen loaded was issued a challenge"
      end
    end

    test "a valid but unrelated fingerprint is an edit, not a bad request", ctx do
      task = pending_task!(ctx.review)
      other = String.duplicate("0", 64)

      assert {:error, {:conflict, :edited, _task}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, task.id, %{
                 "review_fingerprint" => other
               })
    end

    test "binds the section verdicts the screen shows", ctx do
      task =
        pending_task!(ctx.review, %{
          patterns_to_follow: "Follow the sibling module",
          reviewer_result: %{"status" => "approved", "issues" => []}
        })

      verdict = fn task ->
        task
        |> Repo.reload!()
        |> Kanban.Reviews.MobileReview.verdicts()
        |> Enum.find(&(&1.section == :patterns))
        |> Map.fetch!(:status)
      end

      assert verdict.(task) == "passed"
      loaded = shown(task)

      # Clearing a field the screen does not show flips the verdict it does.
      edit!(task, patterns_to_follow: nil)
      assert verdict.(task) == "not_assessed"
      refute shown(task) == loaded

      assert {:error, {:conflict, :edited, _task}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, task.id, loaded)
    end
  end

  # Grants the person and ctx.board the :mobile_app plan with plans enforced.
  # Returns the membership.
  defp paid!(ctx) do
    organization = organization_fixture()
    member = organization_member_fixture(organization, ctx.user)
    enforce_plans()
    paid_id = org_workspace_fixture(organization).id
    move_board!(ctx.board, paid_id)
    %{member: member}
  end

  defp move_board!(board, workspace_id),
    do:
      board
      |> Repo.reload!()
      |> Ecto.Changeset.change(workspace_id: workspace_id)
      |> Repo.update!()

  # The device plug builds the scope with the membership it read then, so a
  # scope that carries one passes the plan check before the lock with no query.
  defp snapshot_scope(ctx, member), do: Scope.put_organization_membership(ctx.scope, member)

  defp recheck_in_transaction(scope, device, task, requested) do
    {:ok, result} =
      Repo.transaction(fn -> DecisionChecks.recheck_locked(scope, device, task, requested) end)

    result
  end

  defp still_pending?(task),
    do: Repo.get!(Kanban.Tasks.Task, task.id).review_status in [nil, :pending]

  describe "the :mobile_app plan under the lock" do
    test "approves with a current plan", ctx do
      %{member: member} = paid!(ctx)
      task = pending_task!(ctx.review)
      scope = snapshot_scope(ctx, member)

      challenge = challenge!(%{ctx | scope: scope}, task)

      assert {:ok, %{review_status: :approved}} =
               approve_with(%{ctx | scope: scope}, task, challenge)

      # The check under the lock passes for a scope with no membership too,
      # which reads the plan from the database.
      other = pending_task!(ctx.review)

      assert {:ok, %{id: id}} =
               recheck_in_transaction(ctx.scope, ctx.phone, other, @requested_at)

      assert id == other.id
    end

    test "approves a free person on a free board, the app being open to every plan", ctx do
      organization = organization_fixture()
      member = organization_member_fixture(organization, ctx.user)
      enforce_plans()
      # ctx.board stays in the person's personal workspace, which has no plan.
      task = pending_task!(ctx.review)

      assert {:ok, %{id: id}} =
               recheck_in_transaction(snapshot_scope(ctx, member), ctx.phone, task, @requested_at)

      assert id == task.id
      assert still_pending?(task)
      assert :ok = DecisionChecks.replayable(ctx.scope, task.id)
    end
  end

  # ctx.board in an Organization whose policy has `attrs`.
  defp limited!(ctx, attrs) do
    organization = organization_fixture()
    security_policy_fixture(organization, attrs)
    move_board_to_organization(ctx.board, organization)
    organization
  end

  defp files_changed(n),
    do: %{actual_files_changed: Enum.map_join(1..n, ", ", &"lib/f#{&1}.ex")}

  defp lines_changed(n) do
    diff = Enum.map_join(1..n, "\n", &"+line #{&1}")
    %{changed_files: [%{"path" => "lib/a.ex", "diff" => diff, "diff_url" => nil}]}
  end

  defp limit_rows, do: AuditLog.list_events([action: :approval_limit_refused], order: :asc)

  defp approved_row do
    [row] = AuditLog.list_events([action: :review_approved], order: :asc)
    row
  end

  defp assert_not_approved(task, challenge) do
    assert still_pending?(task)
    assert Repo.get!(ApprovalChallenge, challenge.id).used_at == nil
  end

  describe "the Organization's limits" do
    test "the limit at approval time decides", ctx do
      organization = limited!(ctx, %{phone_max_files: 8})
      task = pending_task!(ctx.review, files_changed(5))
      challenge = challenge!(ctx, task)

      # An org-admin lowers the limit while the review is open on the phone.
      security_policy_fixture(organization, %{phone_max_files: 4})

      assert {:error, {:too_large_for_phone, %{files: 5}, %{max_files: 4}}} =
               approve_with(ctx, task, challenge)

      assert_not_approved(task, challenge)

      # Raised again before the challenge runs out, the same approval goes through.
      security_policy_fixture(organization, %{phone_max_files: 5})
      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge)
    end

    test "the refusal carries the new limit", ctx do
      organization = limited!(ctx, %{phone_max_files: 8, phone_max_lines: 100})
      task = pending_task!(ctx.review, files_changed(5))
      challenge = challenge!(ctx, task)
      security_policy_fixture(organization, %{phone_max_files: 2, phone_max_lines: nil})

      assert {:error, {:too_large_for_phone, _size, limits}} = approve_with(ctx, task, challenge)

      assert %{max_files: 2, max_files_set_by: :organization} = limits
      assert %{max_changed_lines: 500, max_changed_lines_set_by: :stride} = limits
    end

    test "phones turned off while the review is open refuses the approval", ctx do
      organization = limited!(ctx, %{})
      task = pending_task!(ctx.review, files_changed(1))
      challenge = challenge!(ctx, task)
      security_policy_fixture(organization, %{phone_max_files: 0})

      assert {:error, {:too_large_for_phone, _size, %{max_files: 0}}} =
               approve_with(ctx, task, challenge)

      assert_not_approved(task, challenge)
    end

    test "a limit lowered between the checks and the commit refuses", ctx do
      organization = limited!(ctx, %{phone_max_files: 8})
      task = pending_task!(ctx.review, files_changed(5))
      challenge = challenge!(ctx, task)

      # The first read of the limits is check 5. Lower them right after it, so
      # only the read under the approval's locks can see the new value.
      after_first_policy_read(fn ->
        SecurityPolicy
        |> where([p], p.organization_id == ^organization.id)
        |> Repo.update_all(set: [phone_max_files: 4])
      end)

      assert {:error, {:too_large_for_phone, _size, %{max_files: 4}}} =
               approve_with(ctx, task, challenge)

      assert_received :policy_lowered
      assert_not_approved(task, challenge)
      assert [%{metadata: %{"max_files" => 4}}] = limit_rows()
    end

    test "such a device is refused above them", ctx do
      limited!(ctx, %{phone_max_files: 40, phone_max_lines: 900})
      large = pending_task!(ctx.review, files_changed(11))
      long = pending_task!(ctx.review, lines_changed(501))

      # Not checked, the phone keeps Stride's 10 files and 500 lines.
      assert {:error, {:too_large_for_phone, %{files: 11}, %{max_files: 10} = limits}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, large.id, shown(large))

      assert limits.max_files_set_by == :stride

      assert {:error, {:too_large_for_phone, %{changed_lines: 501}, %{max_changed_lines: 500}}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, long.id, shown(long))

      # Checked, it has the Organization's.
      ctx = %{ctx | phone: check_device_fixture(ctx.phone)}

      assert {:ok, %{review_status: :approved}} =
               approve_with(ctx, large, challenge!(ctx, large))
    end

    test "a check removed while the review is open refuses a change above 10 files", ctx do
      limited!(ctx, %{phone_max_files: 40})
      ctx = %{ctx | phone: check_device_fixture(ctx.phone)}
      task = pending_task!(ctx.review, files_changed(11))
      challenge = challenge!(ctx, task)

      # ctx.phone still says it was checked, as a request already admitted would.
      uncheck_device_fixture(ctx.phone)

      assert {:error, {:too_large_for_phone, _size, %{max_files: 10, device_checked: false}}} =
               approve_with(ctx, task, challenge)

      assert_not_approved(task, challenge)
    end

    test "a check removed while the review is open changes nothing up to 10 files", ctx do
      limited!(ctx, %{phone_max_files: 40})
      ctx = %{ctx | phone: check_device_fixture(ctx.phone)}
      task = pending_task!(ctx.review, files_changed(10))
      challenge = challenge!(ctx, task)
      uncheck_device_fixture(ctx.phone)

      assert {:ok, %{review_status: :approved}} = approve_with(ctx, task, challenge)
      refute approved_row().metadata["device_checked"]
    end

    test "a board moved to a stricter Organization while the review is open refuses", ctx do
      limited!(ctx, %{phone_max_files: 8})
      task = pending_task!(ctx.review, files_changed(5))
      challenge = challenge!(ctx, task)
      stricter = limited!(ctx, %{phone_max_files: 2})

      assert {:error, {:too_large_for_phone, _size, %{max_files: 2}}} =
               approve_with(ctx, task, challenge)

      assert_not_approved(task, challenge)

      # The refusal belongs to the Organization that refused it.
      assert Enum.map(limit_rows(), & &1.organization_id) == [stricter.id]
    end

    test "an approval over the limit is refused and the audit entry names the limit used",
         ctx do
      organization = limited!(ctx, %{phone_max_files: 4})
      task = pending_task!(ctx.review, files_changed(5))

      attach_telemetry([:kanban, :review, :phone_approval_refused])

      assert {:error, {:too_large_for_phone, _size, _limits}} =
               Approval.approve(ctx.scope, ctx.phone, task.id, %{
                 "review_requested_at" => @requested_param
               })

      assert [row] = limit_rows()
      assert row.actor_user_id == ctx.user.id
      assert row.organization_id == organization.id

      assert row.metadata == %{
               "user_id" => ctx.user.id,
               "organization_id" => organization.id,
               "task_id" => task.id,
               "board_id" => ctx.board.id,
               "device_id" => ctx.phone.id,
               "device_class" => "phone",
               "device_checked" => false,
               "files" => 5,
               "changed_lines" => 0,
               "size_unknown" => false,
               "max_files" => 4,
               "max_files_set_by" => "organization",
               "max_changed_lines" => 500,
               "max_changed_lines_set_by" => "stride"
             }

      assert_received {:telemetry_event, [:kanban, :review, :phone_approval_refused],
                       %{count: 1, files: 5, changed_lines: 0}, metadata}

      assert metadata == %{task_id: task.id, board_id: ctx.board.id, device_class: :phone}
    end

    test "a tablet over its limit is refused and recorded as a tablet", ctx do
      limited!(ctx, %{tablet_max_files: 20})
      tablet = device_fixture(ctx.scope, %{device_class: :tablet})
      at_limit = pending_task!(ctx.review, files_changed(20))
      task = pending_task!(ctx.review, files_changed(21))

      assert {:ok, _challenge, _task} =
               Approval.issue_challenge(ctx.scope, tablet, at_limit.id, shown(at_limit))

      assert {:error, {:too_large_for_phone, %{files: 21}, limits}} =
               Approval.issue_challenge(ctx.scope, tablet, task.id, shown(task))

      assert %{max_files: 20, max_changed_lines: nil, max_changed_lines_set_by: nil} = limits
      assert [%{metadata: metadata}] = limit_rows()
      assert %{"device_class" => "tablet", "max_files" => 20} = metadata
      refute Map.has_key?(metadata, "max_changed_lines")
    end

    test "a change whose files are unknown is recorded as unknown", ctx do
      limited!(ctx, %{})
      task = pending_task!(ctx.review, %{actual_files_changed: "14 files"})

      assert {:error, {:too_large_for_phone, %{files_unknown: true}, _limits}} =
               Approval.issue_challenge(ctx.scope, ctx.phone, task.id, shown(task))

      assert [%{metadata: %{"files" => 0, "size_unknown" => true}}] = limit_rows()
    end

    test "an approval records the limit, the class and whether the device was checked", ctx do
      limited!(ctx, %{phone_max_files: 40})
      ctx = %{ctx | phone: check_device_fixture(ctx.phone)}
      task = pending_task!(ctx.review, files_changed(12))

      assert {:ok, _approved} = approve_with(ctx, task, challenge!(ctx, task))

      assert %{
               "device_class" => "phone",
               "device_checked" => true,
               "files" => 12,
               "max_files" => 40,
               "max_files_set_by" => "organization",
               "max_changed_lines" => 500,
               "max_changed_lines_set_by" => "stride"
             } = approved_row().metadata

      assert limit_rows() == []
    end
  end

  # Runs `fun` once, in this process, after the first query that reads the limits.
  defp after_first_policy_read(fun) do
    handler = "policy-read-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach(
      handler,
      [:kanban, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if self() == test and query =~ "phone_max_files" do
          :telemetry.detach(handler)
          fun.()
          send(test, :policy_lowered)
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  describe "purge_challenges/2 and ApprovalChallengePurgeWorker" do
    test "deletes challenges that expired over a day ago, used or not, and keeps the rest",
         ctx do
      task = pending_task!(ctx.review)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      day = Approval.purge_after_seconds()
      assert day == 86_400

      old = challenge!(ctx, task, DateTime.add(now, -day - 300, :second))
      used = challenge!(ctx, task, DateTime.add(now, -day - 200, :second))

      ApprovalChallenge
      |> where([c], c.id == ^used.id)
      |> Repo.update_all(set: [used_at: now])

      # Expired, but within the day: kept, so a late retry still reads expired.
      expired = challenge!(ctx, task, DateTime.add(now, -300, :second))
      live = challenge!(ctx, task, now)
      kept = Enum.sort([expired.id, live.id])

      assert Approval.purge_challenges(now, 1) == 2
      assert Enum.sort(challenge_ids()) == kept
      refute Repo.get(ApprovalChallenge, old.id)

      assert :ok = perform_job(ApprovalChallengePurgeWorker, %{})
      assert Enum.sort(challenge_ids()) == kept
      assert ApprovalChallengePurgeWorker.__opts__()[:queue] == :maintenance
    end

    test "is scheduled daily in the Oban crontab" do
      crontab =
        Application.fetch_env!(:kanban, Oban)
        |> Keyword.fetch!(:plugins)
        |> Enum.find_value(fn
          {Oban.Plugins.Cron, opts} -> Keyword.fetch!(opts, :crontab)
          _plugin -> nil
        end)

      assert {"53 3 * * *", ApprovalChallengePurgeWorker} in crontab
    end
  end
end
