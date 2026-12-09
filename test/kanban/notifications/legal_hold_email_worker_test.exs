defmodule Kanban.Notifications.LegalHoldEmailWorkerTest do
  # async: false — one test swaps the global mailer adapter.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures
  import Swoosh.TestAssertions

  alias Kanban.Accounts
  alias Kanban.Accounts.User
  alias Kanban.Notifications.LegalHoldAlerts
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.OrganizationMember

  defmodule FailingMailbox do
    @moduledoc false
    use Swoosh.Adapter

    @impl true
    def deliver(_email, _config),
      do: {:error, {:permanent_failure, ~c"mx.example.test", "550 no such mailbox"}}
  end

  # user_fixture/1 sends an account-confirmation email to the test process;
  # drop those so the assertions below only see the retention emails.
  defp flush_emails do
    receive do
      {:email, _email} -> flush_emails()
    after
      0 -> :ok
    end
  end

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    organization_member_fixture(organization, actor, :org_admin)
    flush_emails()

    %{organization: organization, admin: admin, actor: actor}
  end

  @scheduled %{
    from_period: {:site, nil},
    to_period: {:days, 90},
    effective_at: ~U[2026-12-14 23:59:30Z],
    estimated_count: 4
  }

  # The args LegalHoldAlerts enqueued for `recipient`.
  defp enqueued_args(ctx, kind \\ :retention_change_scheduled, details \\ @scheduled) do
    :ok = LegalHoldAlerts.enqueue(kind, ctx.organization.id, ctx.actor, details)

    [job] =
      [worker: LegalHoldEmailWorker]
      |> all_enqueued()
      |> Enum.filter(&(&1.args["user_id"] == ctx.admin.id))

    Repo.delete_all(Oban.Job)
    job.args
  end

  test "sends the email to the recipient, naming the actor and the change", ctx do
    args = enqueued_args(ctx)

    assert :ok = perform_job(LegalHoldEmailWorker, args)

    assert_email_sent(fn email ->
      assert email.to == [{"", ctx.admin.email}]
      assert email.subject == "[Stride] Archived tasks will be kept for a shorter time"
      assert email.text_body =~ "#{ctx.actor.email} shortened how long"
      assert email.text_body =~ "New period: 90 days"
      assert email.text_body =~ "about 4 archived tasks"
    end)
  end

  test "sends the replaced and cancelled emails", ctx do
    replaced =
      enqueued_args(ctx, :retention_change_replaced, %{
        from_period: {:days, 365},
        replaced_period: {:days, 100},
        to_period: {:forever, nil}
      })

    assert :ok = perform_job(LegalHoldEmailWorker, replaced)
    assert_email_sent(fn email -> assert email.text_body =~ "Replaced change: 100 days" end)

    cancelled =
      enqueued_args(ctx, :retention_change_cancelled, %{
        from_period: {:days, 365},
        to_period: {:days, 30}
      })

    assert :ok = perform_job(LegalHoldEmailWorker, cancelled)
    assert_email_sent(fn email -> assert email.text_body =~ "Cancelled change: 30 days" end)
  end

  test "sends the took-effect email from Stride, and skips one missing its count", ctx do
    applied = %{from_period: {:days, 365}, to_period: {:days, 30}, estimated_count: 7}
    ctx = Map.put(ctx, :actor, nil)
    args = enqueued_args(ctx, :retention_change_applied, applied)

    assert args["actor_id"] == nil
    assert :ok = perform_job(LegalHoldEmailWorker, args)

    assert_email_sent(fn email ->
      assert email.text_body =~ "Stride applied the waiting change"
      assert email.text_body =~ "Period now in force: 30 days"
      assert email.text_body =~ "about 7 archived tasks"
    end)

    no_count =
      enqueued_args(ctx, :retention_change_applied, Map.delete(applied, :estimated_count))

    assert :ok = perform_job(LegalHoldEmailWorker, no_count)
    assert_no_email_sent()
  end

  test "a recipient who is no longer an enabled org-admin is skipped", ctx do
    args = enqueued_args(ctx)
    membership = Repo.get_by!(OrganizationMember, user_id: ctx.admin.id)

    # Demoted.
    membership |> Ecto.Changeset.change(role: :member) |> Repo.update!()
    assert :ok = perform_job(LegalHoldEmailWorker, args)
    assert_no_email_sent()

    # Promoted again, then disabled.
    from(m in OrganizationMember, where: m.id == ^membership.id)
    |> Repo.update_all(set: [role: :org_admin])

    from(u in User, where: u.id == ^ctx.admin.id)
    |> Repo.update_all(set: [disabled_at: DateTime.utc_now(:second)])

    assert :ok = perform_job(LegalHoldEmailWorker, args)
    assert_no_email_sent()

    # Deleted.
    User |> Repo.get!(ctx.admin.id) |> Repo.delete!()
    assert :ok = perform_job(LegalHoldEmailWorker, args)
    assert_no_email_sent()
  end

  test "the worker renders in the recipient's locale and delivers", ctx do
    {:ok, _user} = Accounts.update_user_locale(ctx.admin, "ja")
    args = enqueued_args(ctx)
    assert :ok = perform_job(LegalHoldEmailWorker, args)

    assert_email_sent(fn email ->
      refute email.subject =~ "Archived tasks will be kept"
      assert email.text_body =~ "?locale=ja"
    end)

    from(u in User, where: u.id == ^ctx.admin.id) |> Repo.update_all(set: [locale: "xx"])
    assert :ok = perform_job(LegalHoldEmailWorker, args)

    assert_email_sent(fn email ->
      assert email.subject =~ "Archived tasks will be kept"
      refute email.text_body =~ "?locale="
      true
    end)
  end

  test "a deleted actor shows as a deleted account; no actor shows as Stride", ctx do
    args = enqueued_args(ctx)
    User |> Repo.get!(ctx.actor.id) |> Repo.delete!()
    assert :ok = perform_job(LegalHoldEmailWorker, args)

    assert_email_sent(fn email ->
      assert email.text_body =~ "A deleted account shortened"
      refute email.text_body =~ ctx.actor.email
      true
    end)

    assert :ok = perform_job(LegalHoldEmailWorker, %{args | "actor_id" => "x"})
    assert_email_sent(fn email -> assert email.text_body =~ "A deleted account shortened" end)

    assert :ok = perform_job(LegalHoldEmailWorker, %{args | "actor_id" => nil})
    assert_email_sent(fn email -> assert email.text_body =~ "Stride shortened" end)
  end

  test "skips args it does not recognise without creating an atom", ctx do
    args = enqueued_args(ctx)

    for bad <- [
          %{args | "kind" => "not_a_legal_hold_kind_w2869"},
          Map.delete(args, "ref"),
          Map.delete(args, "kind"),
          put_in(args, ["details", "to_period"], "weekly"),
          put_in(args, ["details", "to_period"], 0),
          put_in(args, ["details", "effective_at"], "next week"),
          put_in(args, ["details", "effective_at"], 5),
          put_in(args, ["details", "estimated_count"], -1),
          put_in(args, ["details"], %{"from_period" => "site"}),
          %{args | "details" => "not a map"},
          %{args | "user_id" => "x"}
        ] do
      assert :ok = perform_job(LegalHoldEmailWorker, bad)
    end

    assert_no_email_sent()
    assert_raise ArgumentError, fn -> String.to_existing_atom("not_a_legal_hold_kind_w2869") end
  end

  test "a mailer failure returns a bounded failure kind and logs no address", ctx do
    args = enqueued_args(ctx)
    original = Application.get_env(:kanban, Kanban.Mailer)
    Application.put_env(:kanban, Kanban.Mailer, adapter: FailingMailbox)
    on_exit(fn -> Application.put_env(:kanban, Kanban.Mailer, original) end)

    log =
      capture_log([level: :warning], fn ->
        assert {:error, :permanent_failure} = perform_job(LegalHoldEmailWorker, args)
      end)

    assert log =~
             "legal hold retention_change_scheduled email delivery failed (user_id=#{ctx.admin.id}): permanent_failure"

    refute log =~ ctx.admin.email
    refute log =~ ctx.actor.email
    refute log =~ "no such mailbox"
  end

  describe "legal hold emails" do
    setup ctx do
      scope = Kanban.AccountsFixtures.user_scope_fixture(ctx.actor)

      {:ok, hold} =
        Kanban.LegalHolds.place_hold(scope, %{
          matter_name: "Acme v. Initech",
          reason: "Never in an email",
          scope_type: :organization,
          scope_id: ctx.organization.id
        })

      Repo.delete_all(Oban.Job)
      flush_emails()
      %{scope: scope, hold: hold}
    end

    # The args of the jobs queued for the recipient, in the order queued.
    defp admin_args do
      [worker: LegalHoldEmailWorker]
      |> all_enqueued()
      |> Enum.filter(&(&1.args["user_id"] != nil))
      |> Enum.sort_by(& &1.id)
    end

    defp args_for(ctx, kind) do
      Enum.find(admin_args(), &(&1.args["user_id"] == ctx.admin.id and &1.args["kind"] == kind)).args
    end

    test "sends the placed, requested, cancelled and released emails with a link to the hold",
         ctx do
      {:ok, _request} =
        Kanban.LegalHolds.request_release(ctx.scope, ctx.hold.id, %{note: "Matter settled"})

      {:ok, _cancelled} = Kanban.LegalHolds.cancel_release(ctx.scope, ctx.hold.id)

      for {kind, subject} <- [
            {"release_requested", "A legal hold's release was requested"},
            {"release_cancelled", "A legal hold's release was cancelled"}
          ] do
        assert :ok = perform_job(LegalHoldEmailWorker, args_for(ctx, kind))

        assert_email_sent(fn email ->
          assert email.subject =~ subject
          assert email.text_body =~ "Acme v. Initech"
          assert email.text_body =~ "/org/legal-holds/#{ctx.hold.id}"
          refute email.text_body =~ "Never in an email"
          true
        end)
      end

      placed = %{args_for(ctx, "release_cancelled") | "kind" => "hold_placed"}
      placed = Map.update!(placed, "details", &Map.delete(&1, "release_request_id"))
      assert :ok = perform_job(LegalHoldEmailWorker, placed)

      assert_email_sent(fn email ->
        assert email.subject =~ "A legal hold was placed"
        assert email.text_body =~ "#{ctx.actor.email} placed a legal hold"
        assert email.text_body =~ "The Organization"
      end)

      applied = %{
        args_for(ctx, "release_cancelled")
        | "kind" => "release_applied",
          "actor_id" => nil
      }

      assert :ok = perform_job(LegalHoldEmailWorker, applied)
      assert_email_sent(fn email -> assert email.text_body =~ "Stride released a legal hold" end)
    end

    test "the requested email shows its own request's note after a cancel and a new request",
         ctx do
      {:ok, _first} =
        Kanban.LegalHolds.request_release(ctx.scope, ctx.hold.id, %{note: "First note"})

      first_args = args_for(ctx, "release_requested")
      {:ok, _cancelled} = Kanban.LegalHolds.cancel_release(ctx.scope, ctx.hold.id)
      Repo.delete_all(Oban.Job)

      {:ok, _second} =
        Kanban.LegalHolds.request_release(ctx.scope, ctx.hold.id, %{note: "Second note"})

      second_args = args_for(ctx, "release_requested")

      assert :ok = perform_job(LegalHoldEmailWorker, first_args)

      assert_email_sent(fn email ->
        assert email.text_body =~ "First note"
        refute email.text_body =~ "Second note"
        true
      end)

      assert :ok = perform_job(LegalHoldEmailWorker, second_args)

      assert_email_sent(fn email ->
        assert email.text_body =~ "Second note"
        refute email.text_body =~ "First note"
        true
      end)
    end

    test "skips a recipient who is no longer an enabled org-admin and shows a deleted requester as a deleted account",
         ctx do
      requester = user_fixture()
      organization_member_fixture(ctx.organization, requester, :org_admin)
      flush_emails()

      {:ok, _request} =
        requester
        |> Kanban.AccountsFixtures.user_scope_fixture()
        |> Kanban.LegalHolds.request_release(ctx.hold.id, %{note: "Matter settled"})

      args = args_for(ctx, "release_requested")

      from(m in OrganizationMember, where: m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :member])

      assert :ok = perform_job(LegalHoldEmailWorker, args)
      assert_no_email_sent()

      from(m in OrganizationMember, where: m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :org_admin])

      # The requester comes from the request row, not the job's actor id.
      assert :ok = perform_job(LegalHoldEmailWorker, %{args | "actor_id" => ctx.actor.id})

      assert_email_sent(fn email ->
        assert email.text_body =~ "#{requester.email} asked to release"
      end)

      User |> Repo.get!(requester.id) |> Repo.delete!()

      assert :ok = perform_job(LegalHoldEmailWorker, args)

      assert_email_sent(fn email ->
        assert email.text_body =~ "A deleted account asked to release"
        refute email.text_body =~ requester.email
        true
      end)
    end

    test "a hold or request from another Organization or that is gone is skipped", ctx do
      {:ok, _request} =
        Kanban.LegalHolds.request_release(ctx.scope, ctx.hold.id, %{note: "Matter settled"})

      args = args_for(ctx, "release_requested")
      other = organization_fixture()

      for bad <- [
            put_in(args, ["details", "hold_id"], ctx.hold.id + 1_000_000),
            put_in(args, ["details", "release_request_id"], 0),
            put_in(
              args,
              ["details", "release_request_id"],
              args["details"]["release_request_id"] + 1_000_000
            ),
            %{args | "organization_id" => other.id}
          ] do
        assert :ok = perform_job(LegalHoldEmailWorker, bad)
      end

      assert_no_email_sent()
    end

    test "the took-effect email is queued for every enabled org-admin inside the release transaction, with ids and dates only in the args",
         ctx do
      disabled = user_fixture()
      organization_member_fixture(ctx.organization, disabled, :org_admin)

      from(u in User, where: u.id == ^disabled.id)
      |> Repo.update_all(set: [disabled_at: DateTime.utc_now(:second)])

      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)
      request = Kanban.LegalHoldsFixtures.due_release_request_fixture(ctx.hold, ctx.actor)

      {:ok, :applied} =
        Repo.transact(fn ->
          result = Kanban.LegalHolds.Releases.apply_due(ctx.hold.id, DateTime.utc_now())
          # Queued in the same transaction as the release itself.
          assert Repo.in_transaction?()
          assert length(Enum.filter(admin_args(), &(&1.args["kind"] == "release_applied"))) == 2
          result
        end)

      applied = Enum.filter(admin_args(), &(&1.args["kind"] == "release_applied"))

      assert applied |> Enum.map(& &1.args["user_id"]) |> Enum.sort() ==
               Enum.sort([ctx.admin.id, ctx.actor.id])

      for job <- applied do
        assert job.args["actor_id"] == nil

        assert job.args["details"] == %{
                 "hold_id" => ctx.hold.id,
                 "release_request_id" => request.id
               }

        refute inspect(job.args) =~ "Acme"
        refute inspect(job.args) =~ request.note
      end
    end

    test "the took-effect email reads the matter name from the hold at send time, in the recipient's locale, and skips a recipient who is no longer an org-admin",
         ctx do
      Kanban.LegalHoldsFixtures.due_release_request_fixture(ctx.hold, ctx.actor)
      {:ok, :applied} = Kanban.LegalHolds.Releases.apply_due(ctx.hold.id, DateTime.utc_now())
      args = args_for(ctx, "release_applied")
      refute inspect(args) =~ "Acme"

      assert :ok = perform_job(LegalHoldEmailWorker, args)

      assert_email_sent(fn email ->
        assert email.to == [{"", ctx.admin.email}]
        assert email.text_body =~ "Stride released a legal hold"
        assert email.text_body =~ "Acme v. Initech"
        refute email.text_body =~ "Never in an email"
        true
      end)

      {:ok, _user} = Accounts.update_user_locale(ctx.admin, "de")
      assert :ok = perform_job(LegalHoldEmailWorker, args)

      assert_email_sent(fn email ->
        assert email.text_body =~ "Acme v. Initech"
        assert email.text_body =~ "?locale=de"
        refute email.text_body =~ "Stride released a legal hold"
        true
      end)

      from(m in OrganizationMember, where: m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :member])

      assert :ok = perform_job(LegalHoldEmailWorker, args)
      assert_no_email_sent()
    end

    test "renders each hold email in the recipient's locale", ctx do
      {:ok, _user} = Accounts.update_user_locale(ctx.admin, "de")

      {:ok, _request} =
        Kanban.LegalHolds.request_release(ctx.scope, ctx.hold.id, %{note: "Matter settled"})

      {:ok, _cancelled} = Kanban.LegalHolds.cancel_release(ctx.scope, ctx.hold.id)

      for kind <- ["release_requested", "release_cancelled"] do
        assert :ok = perform_job(LegalHoldEmailWorker, args_for(ctx, kind))

        assert_email_sent(fn email ->
          refute email.subject =~ "A legal hold"
          assert email.text_body =~ "?locale=de"
          true
        end)
      end
    end
  end
end
