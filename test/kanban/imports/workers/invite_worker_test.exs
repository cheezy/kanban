defmodule Kanban.Imports.Workers.InviteWorkerTest do
  # Feature flags and the rate limit's settings are global application state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import Swoosh.TestAssertions

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.Organizations
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Invitations

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    run = run_fixture(workspace, %{status: :fetched, created_by_id: admin.id})

    ann = %{jira_person("Ann") | email: "ann@example.com"}
    stage_full_items(run, [jira_item("PROJ-1", assignee: ann)])
    flush_emails()

    %{
      organization: organization,
      admin: admin,
      workspace: workspace,
      run: run,
      args: %{run_id: run.id, account_id: "acc-Ann", inviter_id: admin.id}
    }
  end

  defp flush_emails do
    receive do
      {:email, _email} -> flush_emails()
    after
      0 -> :ok
    end
  end

  defp set_status(run, status), do: run |> Ecto.Changeset.change(status: status) |> Repo.update!()

  # A workspace member, so that only the role is missing.
  defp demote(ctx) do
    workspace_member_fixture(ctx.workspace, ctx.admin, :member)

    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()
  end

  defp refusals, do: AuditLog.list_events([action: "import_action_refused"], order: :asc)

  defp invitations, do: Repo.aggregate(Invitation, :count)

  test "sends while the run is fetched and after Import, and tells the pages", ctx do
    scope = %Scope{user: ctx.admin, workspace: ctx.workspace}
    :ok = Imports.subscribe_run(scope, ctx.run.id)
    id = ctx.run.id

    for status <- [:fetched, :importing, :imported] do
      set_status(ctx.run, status)
      Repo.delete_all(Invitation)

      assert :ok = perform_job(InviteWorker, ctx.args)
      assert_email_sent(to: "ann@example.com")
      assert_receive {:import_run_updated, %{id: ^id}}
    end
  end

  test "sends nothing for a run that ended without an import or is gone", ctx do
    for status <- [:cancelled, :failed, :undone] do
      set_status(ctx.run, status)
      assert :ok = perform_job(InviteWorker, ctx.args)
    end

    Repo.delete!(ctx.run)
    assert :ok = perform_job(InviteWorker, ctx.args)
    assert invitations() == 0
    assert_no_email_sent()
  end

  test "sends nothing once the staged issues are gone", ctx do
    set_status(ctx.run, :imported)
    Repo.delete_all(Kanban.Imports.StagedItem)

    assert :ok = perform_job(InviteWorker, ctx.args)
    assert invitations() == 0
  end

  test "an inviter who may no longer invite sends nothing, and that is audited", ctx do
    demote(ctx)

    assert :ok = perform_job(InviteWorker, ctx.args)
    assert invitations() == 0
    assert_no_email_sent()
    assert [event] = refusals()
    assert event.metadata["run_id"] == ctx.run.id
  end

  test "past the limit it waits before it checks anything else", ctx do
    previous = Application.get_env(:kanban, Kanban.RateLimit)
    on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, previous) end)

    Application.put_env(:kanban, Kanban.RateLimit,
      enabled: true,
      invite: %{scale_ms: 3_600_000, id_limit: 1}
    )

    {:ok, _} =
      Invitations.invite_to_workspace(
        ctx.admin,
        ctx.workspace,
        %{"email" => "someone@example.com", "role" => "guest"},
        &"https://example.test/#{&1}"
      )

    demote(ctx)

    assert {:snooze, seconds} = perform_job(InviteWorker, ctx.args)
    assert seconds in 601..900
    # A long wait must not write an audit row each time it wakes.
    assert refusals() == []
  end

  test "someone matched or invited meanwhile gets no email", ctx do
    assert :ok = perform_job(InviteWorker, ctx.args)
    assert_email_sent(to: "ann@example.com")
    # The job ran twice, or somebody invited them from the settings.
    assert :ok = perform_job(InviteWorker, ctx.args)
    assert_no_email_sent()

    Repo.delete_all(Invitation)
    ann = user_fixture(%{email: "ann@example.com"})
    organization_member_fixture(ctx.organization, ann)
    flush_emails()

    assert :ok = perform_job(InviteWorker, ctx.args)
    assert invitations() == 0
    assert_no_email_sent()
  end

  test "an invitation sent while the job is about to send keeps its link and role", ctx do
    in_the_gap = fn ->
      {:ok, _} =
        Invitations.invite_to_workspace(
          ctx.admin,
          ctx.workspace,
          %{"email" => "ann@example.com", "role" => "member"},
          &"https://example.test/invitations/#{&1}"
        )
    end

    after_first_look(in_the_gap)

    assert :ok = perform_job(InviteWorker, ctx.args)
    assert_received :in_the_gap
    # Only the email of the settings invite.
    assert_email_sent(to: "ann@example.com", html_body: ~r{https://example\.test/invitations/})
    assert_no_email_sent()
    assert [%Invitation{role: :member}] = Repo.all(Invitation)
  end

  # Runs `fun` once, as soon as this process has read the open invitations: the
  # moment between the job's check and its send.
  defp after_first_look(fun) do
    test = self()
    id = "after-first-look-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test and metadata.source == "workspace_invitations" do
          :telemetry.detach(id)
          fun.()
          send(test, :in_the_gap)
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  test "arguments of another shape end the job" do
    assert :ok = perform_job(InviteWorker, %{})
    assert :ok = perform_job(InviteWorker, %{run_id: "1", account_id: "a", inviter_id: 1})
  end
end
