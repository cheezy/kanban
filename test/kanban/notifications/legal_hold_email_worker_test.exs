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
end
