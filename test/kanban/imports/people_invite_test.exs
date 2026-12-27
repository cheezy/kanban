defmodule Kanban.Imports.PeopleInviteTest do
  # Feature flags and the rate limit's settings are global application state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Boards.BoardUser
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.People
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.Organizations
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Invitations
  alias Kanban.Workspaces.Workspace

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        created_by_id: admin.id,
        scope: %{"projects" => ["PROJ"], "epics" => []}
      })

    # Ann is on two issues and the others on one.
    stage_full_items(run, [
      jira_item("PROJ-1", assignee: person("Ann", "Ann@Example.com")),
      jira_item("PROJ-2",
        assignee: person("Ann", "Ann@Example.com"),
        reporter: person("Bea", "bea@example.com")
      ),
      jira_item("PROJ-3", assignee: person("Cy", "cy@example.com")),
      jira_item("PROJ-4", assignee: person("Dee", nil)),
      jira_item("PROJ-5", assignee: person("Eli", "not an address"))
    ])

    # The fixtures' own emails.
    flush_emails()

    %{
      scope: %Scope{user: admin, workspace: workspace},
      organization: organization,
      admin: admin,
      workspace: workspace,
      run: run
    }
  end

  # -- helpers -----------------------------------------------------------------

  defp person(name, email), do: name |> jira_person() |> Map.put(:email, email)

  defp invite(ctx, name), do: People.invite(ctx.scope, ctx.run, "acc-" <> name)

  # Sends what waits, and returns what became of the jobs.
  defp drain(opts \\ []), do: Oban.drain_queue([queue: :notifications] ++ opts)

  defp flush_emails(acc \\ []) do
    receive do
      {:email, email} -> flush_emails([email | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp states(ctx) do
    {:ok, %{rows: rows}} = Imports.load_people(ctx.scope, ctx.run.id)
    Map.new(rows, &{&1.person.name, &1.state})
  end

  defp jobs, do: all_enqueued(worker: InviteWorker)

  defp set_status(run, status), do: run |> Ecto.Changeset.change(status: status) |> Repo.update!()

  # An hour, so that the limiter's window does not end during a test.
  defp limit_invitations(limit) do
    previous = Application.get_env(:kanban, Kanban.RateLimit)

    Application.put_env(:kanban, Kanban.RateLimit,
      enabled: true,
      invite: %{scale_ms: 3_600_000, id_limit: limit}
    )

    on_exit(fn -> Application.put_env(:kanban, Kanban.RateLimit, previous) end)
  end

  # -- invite/4 ----------------------------------------------------------------

  describe "invite/4" do
    test "Invite sends an invitation", ctx do
      assert :ok = invite(ctx, "Ann")

      # Ids only: neither the address nor a token.
      assert [%{args: args}] = jobs()

      assert args == %{
               "run_id" => ctx.run.id,
               "account_id" => "acc-Ann",
               "inviter_id" => ctx.admin.id
             }

      assert %{success: 1} = drain()

      assert [%Invitation{} = invitation] = Repo.all(Invitation)
      assert invitation.email == "ann@example.com"
      assert invitation.role == :guest
      assert invitation.workspace_id == ctx.workspace.id
      assert invitation.invited_by_id == ctx.admin.id
      # Nobody joins a board before they accept.
      assert invitation.board_id == nil

      assert [email] = flush_emails()
      assert [{_name, "ann@example.com"}] = email.to
      assert [_, token] = Regex.run(~r{/invitations/([A-Za-z0-9_-]+)}, email.html_body)
      assert email.html_body =~ KanbanWeb.Endpoint.url() <> "/invitations/"
      assert {:ok, :sign_in_required} = Invitations.preview(token, nil)
    end

    test "Queued past the limit", ctx do
      limit_invitations(2)

      for name <- ["Ann", "Bea", "Cy"], do: assert(:ok = invite(ctx, name))
      assert %{success: 2, snoozed: 1} = drain()

      assert length(flush_emails()) == 2
      assert %{"Ann" => :invited, "Bea" => :invited, "Cy" => :waiting} = states(ctx)

      # Waiting costs no attempt, so a long queue never runs out of them.
      assert [%{state: "scheduled", attempt: 0} = job] = jobs()
      wait = DateTime.diff(job.scheduled_at, DateTime.utc_now(), :second)
      assert wait in 590..900

      # Still past the limit.
      assert %{success: 0, snoozed: 1} = drain(with_scheduled: true)
      assert flush_emails() == []

      # The hour is over.
      limit_invitations(3)
      assert %{success: 1} = drain(with_scheduled: true)
      assert [%{to: [{_, "cy@example.com"}]}] = flush_emails()
      assert %{"Cy" => :invited} = states(ctx)
    end

    test "Hidden email not invitable", ctx do
      assert {:error, :email_hidden} = invite(ctx, "Dee")
      assert jobs() == []
      assert %{"Dee" => :no_email} = states(ctx)
    end

    test "Member cannot invite", ctx do
      member = user_fixture()
      organization_member_fixture(ctx.organization, member)
      workspace_member_fixture(ctx.workspace, member, :member)
      :ok = FeatureFlags.enable_for_user(:jira_import, member)
      scope = %Scope{user: member, workspace: ctx.workspace}

      assert {:error, :forbidden} = People.invite(scope, ctx.run, "acc-Ann")
      assert jobs() == []

      assert [event] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert event.metadata["run_id"] == ctx.run.id
    end

    test "the role is read again, even for the person who started the run", ctx do
      ctx.admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      assert {:error, :forbidden} = invite(ctx, "Ann")
      assert jobs() == []
    end

    test "The same email invited twice", ctx do
      stage_full_items(ctx.run, [
        jira_item("PROJ-6", assignee: person("Ann Again", " ann@example.com"))
      ])

      assert :ok = invite(ctx, "Ann")
      assert {:error, :already_waiting} = invite(ctx, "Ann")
      # Another Jira account with the same address, written differently.
      assert {:error, :already_waiting} = invite(ctx, "Ann Again")
      assert %{"Ann" => :waiting, "Ann Again" => :waiting} = states(ctx)
      assert [_one] = jobs()

      drain()
      assert {:error, :already_invited} = invite(ctx, "Ann")
      assert {:error, :already_invited} = invite(ctx, "Ann Again")
      assert [_one] = flush_emails()
      assert Repo.aggregate(Invitation, :count) == 1
    end

    test "one address waits once for all the runs of the workspace", ctx do
      other = run_fixture(ctx.workspace, %{status: :fetched, created_by_id: ctx.admin.id})

      # The same address, on another Jira account.
      stage_full_items(other, [
        jira_item("OPS-1", assignee: person("Ann Ops", "ann@example.com")),
        jira_item("OPS-2", assignee: person("Fay", "fay@example.com"))
      ])

      assert :ok = invite(ctx, "Ann")
      on_other = %{ctx | run: other}
      assert {:error, :already_waiting} = invite(on_other, "Ann Ops")
      assert %{"Ann Ops" => :waiting, "Fay" => :invitable} = states(on_other)
      assert :ok = invite(on_other, "Fay")

      # A cancelled run sends nothing, so nobody waits for it.
      set_status(ctx.run, :cancelled)
      assert %{"Ann Ops" => :invitable} = states(on_other)
      assert :ok = invite(on_other, "Ann Ops")

      drain()
      assert length(flush_emails()) == 2
      assert Repo.aggregate(Invitation, :count) == 2
    end

    test "a waiting invitation of another workspace does not count", ctx do
      workspace = org_workspace_fixture(ctx.organization)
      run = run_fixture(workspace, %{status: :fetched, created_by_id: ctx.admin.id})
      stage_full_items(run, [jira_item("OPS-1", assignee: person("Ann", "ann@example.com"))])

      assert :ok = invite(ctx, "Ann")
      scope = %Scope{user: ctx.admin, workspace: workspace}
      assert :ok = People.invite(scope, run, "acc-Ann")
      assert length(jobs()) == 2
    end

    test "whoever lost the right to invite keeps nobody waiting", ctx do
      other = user_fixture()
      organization_member_fixture(ctx.organization, other, :org_admin)
      :ok = FeatureFlags.enable_for_user(:jira_import, other)
      as_other = %{ctx | scope: %Scope{user: other, workspace: ctx.workspace}}

      assert :ok = invite(ctx, "Ann")
      assert {:error, :already_waiting} = invite(as_other, "Ann")

      # Disabling an account cancels no job: it can be enabled again.
      ctx.admin |> User.disabled_changeset(DateTime.utc_now(:second)) |> Repo.update!()
      flush_emails()

      assert %{"Ann" => :invitable} = states(as_other)
      assert :ok = invite(as_other, "Ann")
      assert %{"Ann" => :waiting} = states(as_other)
      assert length(jobs()) == 2

      # Both jobs run, and only the one whose inviter may invite sends.
      drain()
      assert [%{to: [{_, "ann@example.com"}]}] = flush_emails()
      assert [%Invitation{invited_by_id: inviter_id}] = Repo.all(Invitation)
      assert inviter_id == other.id
    end

    test "someone invited from the workspace settings is not invited again", ctx do
      {:ok, _} =
        Invitations.invite_to_workspace(
          ctx.admin,
          ctx.workspace,
          %{"email" => "ann@example.com", "role" => "member"},
          &"https://example.test/invitations/#{&1}"
        )

      assert %{"Ann" => :invited} = states(ctx)
      assert {:error, :already_invited} = invite(ctx, "Ann")
      assert jobs() == []
    end

    test "an invitation that expired or was revoked can be sent again", ctx do
      for name <- ["Ann", "Bea"], do: :ok = invite(ctx, name)
      drain()
      flush_emails()
      past = :second |> DateTime.utc_now() |> DateTime.add(-1, :day)

      Invitation
      |> Repo.get_by!(email: "ann@example.com")
      |> Ecto.Changeset.change(expires_at: past)
      |> Repo.update!()

      Invitation
      |> Repo.get_by!(email: "bea@example.com")
      |> Invitation.revoke_changeset(past)
      |> Repo.update!()

      assert %{"Ann" => :invitable, "Bea" => :invitable} = states(ctx)
      for name <- ["Ann", "Bea"], do: assert(:ok = invite(ctx, name))
      assert %{success: 2} = drain()
      assert length(flush_emails()) == 2
    end

    test "refuses a member, someone the issues do not name and a broken address", ctx do
      member = user_fixture(%{email: "cy@example.com"})
      organization_member_fixture(ctx.organization, member)

      assert {:error, :already_matched} = invite(ctx, "Cy")
      assert {:error, :unknown_person} = invite(ctx, "Nobody")
      assert {:error, :email_invalid} = invite(ctx, "Eli")
      assert jobs() == []
    end

    test "refuses a run that is no longer fetched and one that is gone", ctx do
      set_status(ctx.run, :importing)
      assert {:error, :not_fetched} = invite(ctx, "Ann")

      Repo.delete!(ctx.run)
      assert {:error, :stale} = invite(ctx, "Ann")
      assert jobs() == []
    end

    test "refuses an archived workspace", ctx do
      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert {:error, reason} = invite(ctx, "Ann")
      assert reason in [:workspace_archived, :workspace_unreachable]
      assert jobs() == []
    end

    test "refuses with the flag off and for a disabled account", ctx do
      ctx.admin |> User.disabled_changeset(DateTime.utc_now(:second)) |> Repo.update!()
      assert {:error, :user_unavailable} = invite(ctx, "Ann")

      other = user_fixture()
      organization_member_fixture(ctx.organization, other, :org_admin)
      scope = %Scope{user: other, workspace: ctx.workspace}
      assert {:error, :not_found} = People.invite(scope, ctx.run, "acc-Ann")
      assert jobs() == []
    end

    test "tells the open pages of the run", ctx do
      :ok = Imports.subscribe_run(ctx.scope, ctx.run.id)
      id = ctx.run.id

      :ok = invite(ctx, "Ann")
      assert_receive {:import_run_updated, %{id: ^id}}
    end

    test "whoever accepts before Import is matched, and is on no board until then", ctx do
      :ok = invite(ctx, "Ann")
      drain()
      [email] = flush_emails()
      [_, token] = Regex.run(~r{/invitations/([A-Za-z0-9_-]+)}, email.html_body)
      people = ctx.run |> Staging.people_items() |> People.collect()
      workspace = Repo.get!(Workspace, ctx.workspace.id)

      ann = user_fixture(%{email: "ann@example.com"})
      assert %{matched: []} = People.match(workspace, people, ctx.admin)

      assert {:ok, _} = Invitations.accept(token, ann)

      assert %{matched: [%{user_id: user_id}]} = People.match(workspace, people, ctx.admin)
      assert user_id == ann.id
      refute Repo.get_by(BoardUser, user_id: ann.id)
      refute is_map_key(states(ctx), "Ann")
    end
  end

  # -- load/3 ------------------------------------------------------------------

  describe "load_people/3" do
    test "lists the unmatched people, most issues first, and counts the others", ctx do
      member = user_fixture(%{email: "bea@example.com"})
      organization_member_fixture(ctx.organization, member)

      assert {:ok, %{matched: 1, rows: rows, people: people}} =
               Imports.load_people(ctx.scope, ctx.run.id)

      assert Enum.map(rows, &{&1.person.name, &1.state}) == [
               {"Ann", :invitable},
               {"Cy", :invitable},
               {"Dee", :no_email},
               {"Eli", :bad_email}
             ]

      # The row's id does not spell out the Jira account id.
      assert hd(rows).id == Overview.row_id("acc-Ann")
      assert length(people) == 5
    end

    test "given the people it does not read the issues again", ctx do
      {:ok, %{people: people}} = Imports.load_people(ctx.scope, ctx.run.id)
      ann = Enum.filter(people, &(&1.name == "Ann"))

      assert {:ok, %{people: ^ann, rows: [%{person: %{name: "Ann"}}]}} =
               Imports.load_people(ctx.scope, ctx.run.id, ann)
    end

    test "is nil once the run has left fetched, and not found for a member", ctx do
      set_status(ctx.run, :imported)
      assert {:ok, nil} = Imports.load_people(ctx.scope, ctx.run.id)

      member = user_fixture()
      organization_member_fixture(ctx.organization, member)
      scope = %Scope{user: member, workspace: ctx.workspace}
      assert {:error, :not_found} = Imports.load_people(scope, ctx.run.id)
    end
  end
end
