defmodule KanbanWeb.ImportLive.MappingPeopleTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.Organizations
  alias Kanban.Organizations.Organization
  alias Kanban.Repo
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Invitations
  alias KanbanWeb.ImportLive.MappingPeople
  alias Phoenix.LiveView.Socket

  setup %{conn: conn} do
    organization = organization_fixture()
    admin = user_fixture(%{name: "Ana Admin"})
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture(%{email: "mo@example.com"})
    organization_member_fixture(organization, member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        created_by_id: admin.id,
        scope: %{"projects" => ["PROJ"], "epics" => []}
      })

    # Bea is on two issues and the others on one. Mo is a member already.
    stage_full_items(run, [
      jira_item("PROJ-1",
        assignee: person("<b>Ann</b>", "ann@example.com"),
        reporter: person("Bea", "bea@example.com")
      ),
      jira_item("PROJ-2",
        assignee: person("Bea", "bea@example.com"),
        reporter: person("Dee", nil)
      ),
      jira_item("PROJ-3", assignee: person("Mo", "MO@example.com"))
    ])

    %{conn: conn, admin: admin, workspace: workspace, run: run}
  end

  # -- helpers -----------------------------------------------------------------

  defp person(name, email), do: name |> jira_person() |> Map.put(:email, email)

  # Another page's Invite, as this one sees it.
  defp invite_elsewhere(ctx, name) do
    scope = %Scope{user: ctx.admin, workspace: ctx.workspace}
    :ok = Imports.invite_person(scope, ctx.run, "acc-#{name}")
  end

  defp open_page(ctx, tab \\ "people") do
    conn =
      ctx.conn
      |> log_in_user(ctx.admin)
      |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
      |> recycle()

    {:ok, view, _html} = live(conn, ~p"/imports/#{ctx.run.id}/mapping?tab=#{tab}")
    loaded(view)
  end

  # Waits for the tasks, the second one started by a broadcast included.
  defp loaded(view) do
    render_async(view, 2_000)
    render(view)
    render_async(view, 2_000)
    view
  end

  defp id(name), do: Overview.row_id("acc-" <> name)
  defp row(name, state), do: ~s(#mapping-person-#{id(name)}[data-state="#{state}"])

  defp click_invite(view, name) do
    view |> element("#mapping-person-invite-#{id(name)}") |> render_click()
    loaded(view)
  end

  defp search(view, query) do
    view |> form("#mapping-people-search", people: %{query: query}) |> render_change()
    view
  end

  defp demote(ctx) do
    workspace_member_fixture(ctx.workspace, ctx.admin, :member)

    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()
  end

  defp jobs, do: all_enqueued(worker: InviteWorker)

  # -- the list ----------------------------------------------------------------

  test "lists who matches nobody, most issues first, and says what accepting means", ctx do
    view = open_page(ctx)

    assert has_element?(view, ~s(#mapping-tab-people[aria-current="page"]))
    assert has_element?(view, "#mapping-people-matched", "1 person is matched already.")
    assert has_element?(view, "#mapping-people-notice", "not verified")
    assert has_element?(view, "#mapping-people-notice", "takes a seat in your Organization")
    assert has_element?(view, "#mapping-people-count", "3 people not matched")

    assert has_element?(view, row("Bea", "invitable"), "bea@example.com")
    assert has_element?(view, row("Bea", "invitable"), "Assignee, Reporter")
    assert has_element?(view, row("Bea", "invitable"), "2 issues")
    refute has_element?(view, "#mapping-person-#{id("Mo")}")

    ids =
      ~r/id="mapping-person-([0-9a-f]+)"/ |> Regex.scan(render(view)) |> Enum.map(&List.last/1)

    assert ids == [id("Bea"), id("<b>Ann</b>"), id("Dee")]

    # This list counts every fetched issue, not only the ones imported directly.
    refute has_element?(view, "#mapping-direct-only")
  end

  test "a name from Jira is shown as text", ctx do
    html = ctx |> open_page() |> render()
    assert html =~ "&lt;b&gt;Ann&lt;/b&gt;"
    refute html =~ "<b>Ann</b>"
  end

  test "somebody whose address Jira hides has a reason and no button", ctx do
    view = open_page(ctx)

    assert has_element?(view, row("Dee", "no_email"), "Jira hides this person's email address")
    refute has_element?(view, "#mapping-person-invite-#{id("Dee")}")

    render_click(view, "invite", %{"id" => id("Dee")})
    assert has_element?(view, "#flash-error", "Jira hides this person's email address")
    assert jobs() == []
  end

  test "says so when everybody is matched", ctx do
    Repo.delete_all(Kanban.Imports.StagedItem)
    stage_full_items(ctx.run, [jira_item("PROJ-9", assignee: person("Mo", "mo@example.com"))])
    view = open_page(ctx)

    assert has_element?(view, "#mapping-people-matched", "Everyone the issues name was matched")
    refute has_element?(view, "#mapping-people-search")
  end

  # -- inviting ----------------------------------------------------------------

  test "Invite shows as waiting and, once sent, as invited without a reload", ctx do
    view = open_page(ctx)
    click_invite(view, "Bea")

    assert has_element?(view, "#flash-info", "The invitation is queued.")
    assert has_element?(view, row("Bea", "waiting"), "Waiting to be sent")
    refute has_element?(view, "#mapping-person-invite-#{id("Bea")}")

    assert %{success: 1} = Oban.drain_queue(queue: :notifications)
    loaded(view)

    assert has_element?(view, row("Bea", "invited"), "Invited")
    assert %{email: "bea@example.com"} = Repo.one!(Invitation)
  end

  test "another open page of the run shows it too", ctx do
    view = open_page(ctx)
    other = open_page(ctx)

    click_invite(view, "Bea")
    assert other |> loaded() |> has_element?(row("Bea", "waiting"))
  end

  test "a second click on Invite says the first one is waiting and sends nothing more", ctx do
    view = open_page(ctx)
    invite_elsewhere(ctx, "Bea")
    render_click(view, "invite", %{"id" => id("Bea")})

    assert has_element?(view, "#flash-error", "waiting to be sent")
    assert [_one] = jobs()
  end

  test "someone who lost the role invites nobody and leaves the page", ctx do
    view = open_page(ctx)
    demote(ctx)

    render_click(view, "invite", %{"id" => id("Bea")})

    assert %{"error" => "Only an org-admin can invite people."} =
             assert_redirect(view, ~p"/imports")

    assert jobs() == []
  end

  test "an invite after Import began says so", ctx do
    view = open_page(ctx)
    # Import, on a page that has not been told.
    ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()
    render_click(view, "invite", %{"id" => id("Bea")})

    assert has_element?(view, "#flash-error", "The import has moved on, so nobody was invited.")
    assert has_element?(view, "#mapping-read-only")
    refute render(view) =~ "bea@example.com"
    refute render(view) =~ "was dropped"
    assert jobs() == []
  end

  test "an invite after Import began says when picks on another tab went too", ctx do
    %{id: doing} = status = jira_status(:in_progress)
    stage_full_items(ctx.run, [jira_item("PROJ-9", status: status)])

    view = open_page(ctx, "status")
    picks = %{rows: %{Overview.row_id(doing) => "Review"}}
    view |> form("#mapping-form", mapping: picks) |> render_change()
    view |> element("#mapping-tab-people") |> render_click()
    loaded(view)

    ctx.run |> Ecto.Changeset.change(status: :importing) |> Repo.update!()
    render_click(view, "invite", %{"id" => id("Bea")})

    assert has_element?(view, "#flash-error", "so nobody was invited. What you had not saved")
  end

  test "events made up in the browser do nothing", ctx do
    view = open_page(ctx)

    for {event, params} <- [
          {"invite", %{}},
          {"invite", %{"id" => "acc-Bea"}},
          {"invite", %{"id" => %{"a" => "b"}}},
          {"save", %{"mapping" => %{"version" => "0", "rows" => %{"a" => "b"}}}},
          {"change", %{"mapping" => %{"version" => "0"}}},
          {"save_label", %{}},
          {"search_people", %{"people" => ["x"]}},
          {"search_people", %{"people" => "x"}},
          {"search_people", %{}}
        ],
        do: render_click(view, event, params)

    assert has_element?(view, row("Bea", "invitable"))
    assert jobs() == []

    # Not on another tab either.
    status = open_page(ctx, "status")
    render_click(status, "invite", %{"id" => id("Bea")})
    assert has_element?(status, ~s(#mapping-tab-status[aria-current="page"]))
    assert jobs() == []
  end

  # -- searching ---------------------------------------------------------------

  test "the search finds a name or an address", ctx do
    view = open_page(ctx)

    search(view, " ANN@ ")
    assert has_element?(view, "#mapping-person-#{id("<b>Ann</b>")}")
    refute has_element?(view, "#mapping-person-#{id("Bea")}")
    assert has_element?(view, "#mapping-people-count", "1 person not matched")

    search(view, "dee")
    assert has_element?(view, "#mapping-person-#{id("Dee")}")

    search(view, "nobody like that")
    assert has_element?(view, "#mapping-people-count", "0 people not matched")
  end

  test "shows fifty people and the search finds the others", ctx do
    stage_full_items(
      ctx.run,
      for(
        n <- 100..150,
        do: jira_item("PROJ-#{n}", assignee: person("P#{n}", "p#{n}@example.com"))
      )
    )

    view = open_page(ctx)
    assert has_element?(view, "#mapping-people-count", "Showing the first 50 of 54 people.")
    refute has_element?(view, "#mapping-person-#{id("P150")}")

    search(view, "p150")
    assert has_element?(view, "#mapping-person-#{id("P150")}")
  end

  test "a search after the role was lost sends no address", ctx do
    view = open_page(ctx)
    demote(ctx)

    # The page is left at once, so nothing of the list is sent.
    assert {:error, {:live_redirect, %{to: "/imports"}}} =
             render_change(view, "search_people", %{"people" => %{"query" => "ann"}})
  end

  # -- loading -----------------------------------------------------------------

  test "a burst of changes ends on the last one", ctx do
    view = open_page(ctx)
    invite_elsewhere(ctx, "Bea")
    # More changes than one load can answer.
    for _ <- 1..5, do: Fetch.broadcast(ctx.run)
    Oban.drain_queue(queue: :notifications)

    assert view |> loaded() |> has_element?(row("Bea", "invited"))
  end

  test "a change during a load starts one more load after it", ctx do
    # A socket that is not connected starts no task, so the steps can be seen.
    socket =
      %Socket{}
      |> Phoenix.Component.assign(current_scope: nil, run: ctx.run, tab: :people)
      |> MappingPeople.init()
      |> MappingPeople.open()

    assert socket.assigns.people_load == :loading
    people = %{people: [], matched: 0, rows: []}

    assert MappingPeople.loaded(people, socket).assigns.people_load == :idle

    changed = socket |> MappingPeople.open() |> MappingPeople.open()
    again = MappingPeople.loaded(people, changed)
    assert %{people_load: :loading, people: ^people} = again.assigns
    assert MappingPeople.loaded(people, again).assigns.people_load == :idle

    # A failed load says so, and the next change tries again.
    failed = MappingPeople.failed(changed)
    assert %{people_load: :idle, people_failed?: true} = failed.assigns
    assert %{people_load: :loading, people_failed?: false} = MappingPeople.open(failed).assigns
  end

  # What the page's own timer sends it every half a minute.
  defp refresh(view) do
    send(view.pid, :refresh_people)
    loaded(view)
  end

  test "an open tab follows an invitation revoked, made in settings or accepted", ctx do
    view = open_page(ctx)
    click_invite(view, "Bea")
    Oban.drain_queue(queue: :notifications)
    assert view |> loaded() |> has_element?(row("Bea", "invited"))

    {:ok, _revoked} = Invitations.revoke(ctx.admin, Repo.one!(Invitation).id)
    assert view |> refresh() |> has_element?(row("Bea", "invitable"))

    {:ok, _invitation} =
      Invitations.invite_to_workspace(
        ctx.admin,
        ctx.workspace,
        %{"email" => "bea@example.com", "role" => "guest"},
        &"/invitations/#{&1}"
      )

    assert view |> refresh() |> has_element?(row("Bea", "invited"))

    # What accepting it makes.
    Organization
    |> Repo.get!(ctx.workspace.organization_id)
    |> organization_member_fixture(user_fixture(%{email: "bea@example.com"}))

    refute view |> refresh() |> has_element?("#mapping-person-#{id("Bea")}")
    assert has_element?(view, "#mapping-people-matched", "2 people are matched already.")
  end

  test "a refresh after the role was lost leaves the page", ctx do
    view = open_page(ctx)
    demote(ctx)
    send(view.pid, :refresh_people)
    assert_redirect(view, ~p"/imports", 2_000)
  end

  test "a refresh starts no second load and loads for no other tab", ctx do
    socket =
      %Socket{}
      |> Phoenix.Component.assign(current_scope: nil, run: ctx.run, tab: :people)
      |> MappingPeople.init()

    loading = MappingPeople.refresh(socket)
    assert loading.assigns.people_load == :loading
    # Not :again: nothing says that anything changed.
    assert MappingPeople.refresh(loading).assigns.people_load == :loading

    elsewhere = socket |> Phoenix.Component.assign(:tab, :labels) |> MappingPeople.refresh()
    assert elsewhere.assigns.people_load == :idle
  end

  test "only the People tab of a fetched run loads anybody", ctx do
    for {tab, status} <- [{:labels, :fetched}, {:people, :importing}] do
      socket =
        %Socket{}
        |> Phoenix.Component.assign(
          current_scope: nil,
          run: %{ctx.run | status: status},
          tab: tab
        )
        |> MappingPeople.init()

      assert MappingPeople.open(socket).assigns.people_load == :idle
    end
  end

  test "the tab opened during the fetch lists the people once it ends", ctx do
    fetching = ctx.run |> Ecto.Changeset.change(status: :fetching) |> Repo.update!()
    view = open_page(ctx)
    refute has_element?(view, "#mapping-person-#{id("Bea")}")

    fetching |> Ecto.Changeset.change(status: :fetched) |> Repo.update!() |> Fetch.broadcast()
    assert view |> loaded() |> has_element?(row("Bea", "invitable"))
  end

  test "the tab opened from another one lists the people", ctx do
    view = open_page(ctx, "labels")
    view |> element("#mapping-tab-people") |> render_click()
    assert_patch(view, ~p"/imports/#{ctx.run.id}/mapping?tab=people")

    assert view |> loaded() |> has_element?(row("Bea", "invitable"))
  end
end
