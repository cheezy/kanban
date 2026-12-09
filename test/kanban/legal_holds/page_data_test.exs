defmodule Kanban.LegalHolds.PageDataTest do
  @moduledoc """
  What the org-admin legal hold pages and emails read (W2882): the scope
  choices and names (`Scopes`), the revision counts (`Revisions`), the people
  and extras beside each hold (`Listing`), the facts an email needs
  (`EmailFacts`), and the context functions over them.

  Not async: the released-hold fixture takes a table lock held until the
  sandbox rolls back.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.User
  alias Kanban.Boards.Board
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.EmailFacts
  alias Kanban.LegalHolds.Listing
  alias Kanban.LegalHolds.Revisions
  alias Kanban.LegalHolds.Scopes
  alias Kanban.Tasks

  setup do
    organization = organization_fixture(%{name: "Acme Org"})
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)

    workspace = org_workspace_fixture(organization)
    board = place_board_in_workspace(workspace)

    other = organization_fixture()
    other_workspace = org_workspace_fixture(other)
    other_board = place_board_in_workspace(other_workspace)

    %{
      organization: organization,
      admin: admin,
      scope: user_scope_fixture(admin),
      workspace: Repo.reload!(workspace),
      board: Repo.get!(Board, board.id),
      other: other,
      other_workspace: other_workspace,
      other_board: other_board
    }
  end

  describe "Scopes.options/1 and LegalHolds.scope_options/1" do
    test "lists only the Organization's workspaces and boards, with each board's workspace",
         ctx do
      assert %{workspaces: [workspace], boards: [board]} = Scopes.options(ctx.organization.id)
      assert workspace == %{id: ctx.workspace.id, name: ctx.workspace.name}

      assert board == %{
               id: ctx.board.id,
               name: ctx.board.name,
               workspace_name: ctx.workspace.name
             }

      assert LegalHolds.scope_options(ctx.scope) == {:ok, Scopes.options(ctx.organization.id)}
      assert LegalHolds.scope_options(nil) == {:error, :unauthorized}
    end

    test "an Organization with no workspaces has no choices but itself" do
      assert Scopes.options(organization_fixture().id) == %{workspaces: [], boards: []}
    end
  end

  describe "Scopes.names/2" do
    test "names each hold's Organization, workspace or board, and nothing from elsewhere", ctx do
      org_hold = legal_hold_fixture(ctx.organization, ctx.admin)

      workspace_hold =
        legal_hold_fixture(ctx.organization, ctx.admin, %{
          scope_type: :workspace,
          scope_id: ctx.workspace.id
        })

      board_hold =
        legal_hold_fixture(ctx.organization, ctx.admin, %{
          scope_type: :board,
          scope_id: ctx.board.id
        })

      foreign =
        legal_hold_fixture(ctx.organization, ctx.admin, %{
          scope_type: :board,
          scope_id: ctx.other_board.id
        })

      assert Scopes.names(ctx.organization.id, [org_hold, workspace_hold, board_hold, foreign]) ==
               %{
                 org_hold.id => "Acme Org",
                 workspace_hold.id => ctx.workspace.name,
                 board_hold.id => ctx.board.name,
                 foreign.id => nil
               }

      assert Scopes.names(ctx.organization.id, []) == %{}
    end
  end

  describe "Revisions.counts_for_holds/1" do
    test "counts the revisions kept for each hold, 0 for one with none", ctx do
      column = column_fixture(ctx.board)
      task = task_fixture(column)

      board_hold =
        legal_hold_fixture(ctx.organization, ctx.admin, %{
          scope_type: :board,
          scope_id: ctx.board.id
        })

      quiet = legal_hold_fixture(ctx.other, ctx.admin)

      {:ok, task} = Tasks.update_task(task, %{title: "Second title"}, actor: ctx.admin)
      {:ok, _task} = Tasks.update_task(task, %{title: "Third title"}, actor: ctx.admin)

      assert Revisions.counts_for_holds([board_hold.id, quiet.id]) == %{
               board_hold.id => 2,
               quiet.id => 0
             }

      assert Revisions.counts_for_holds([]) == %{}
    end
  end

  describe "Listing" do
    test "extras/2 gives each hold's scope name, revision count and placer's email", ctx do
      hold = legal_hold_fixture(ctx.organization, ctx.admin)

      assert Listing.extras(ctx.organization.id, [hold]) == %{
               hold.id => %{
                 scope_name: "Acme Org",
                 revision_count: 0,
                 placed_by_email: ctx.admin.email
               }
             }

      assert Listing.extras(ctx.organization.id, []) == %{}
    end

    test "emails/1 maps ids to emails, skipping nils and deleted accounts", ctx do
      gone = user_fixture()
      User |> Repo.get!(gone.id) |> Repo.delete!()

      assert Listing.emails([ctx.admin.id, nil, gone.id, ctx.admin.id]) == %{
               ctx.admin.id => ctx.admin.email
             }

      assert Listing.emails([]) == %{}
    end
  end

  describe "EmailFacts.fetch/3" do
    test "reads the matter, what the hold covers and the request, never the reason", ctx do
      hold =
        legal_hold_fixture(ctx.organization, ctx.admin, %{
          scope_type: :workspace,
          scope_id: ctx.workspace.id,
          matter_name: "Acme v. Initech"
        })

      request = release_request_fixture(hold, ctx.admin, DateTime.utc_now(), %{note: "Settled"})

      assert {:ok, facts} = EmailFacts.fetch(ctx.organization.id, hold.id, request.id)
      assert facts.matter_name == "Acme v. Initech"
      assert facts.scope_type == :workspace
      assert facts.scope_name == ctx.workspace.name
      assert facts.request.note == "Settled"
      assert facts.request.requested_by_id == ctx.admin.id
      refute Map.has_key?(facts, :reason)

      assert {:ok, %{request: nil}} = EmailFacts.fetch(ctx.organization.id, hold.id, nil)
    end

    test "a hold of another Organization or a request of another hold is not found", ctx do
      hold = legal_hold_fixture(ctx.organization, ctx.admin)
      other_hold = legal_hold_fixture(ctx.other, ctx.admin)
      other_request = release_request_fixture(other_hold, ctx.admin)

      assert EmailFacts.fetch(ctx.other.id, hold.id, nil) == {:error, :not_found}

      assert EmailFacts.fetch(ctx.organization.id, hold.id, other_request.id) ==
               {:error, :not_found}

      assert LegalHolds.email_facts(ctx.organization.id, hold.id + 1_000_000, nil) ==
               {:error, :not_found}
    end
  end

  describe "list_holds/1 and get_hold/2 page data" do
    test "lists active holds before released ones, with their extras and the people on requests",
         ctx do
      released = released_legal_hold_fixture(ctx.organization, ctx.admin)
      active = legal_hold_fixture(ctx.organization, ctx.admin)

      assert {:ok, [first, second]} = LegalHolds.list_holds(ctx.scope)
      assert first.hold.id == active.id
      assert second.hold.id == released.id
      assert first.placed_by_email == ctx.admin.email
      assert first.scope_name == "Acme Org"
      assert first.revision_count == 0
      assert is_nil(first.hold.reason)

      assert {:ok, page} = LegalHolds.get_hold(ctx.scope, released.id)
      assert [request] = page.release_requests
      assert page.people == %{request.requested_by_id => ctx.admin.email}
      assert page.hold.reason
    end
  end

  describe "change_hold/1 and change_release_request/1" do
    test "check the fields as a save would, and write nothing" do
      assert %{valid?: false} = changeset = LegalHolds.change_hold(%{})
      assert changeset.action == :validate
      assert %{matter_name: ["can't be blank"]} = errors_on(changeset)

      long = LegalHolds.change_hold(%{matter_name: String.duplicate("m", 121)})
      assert %{matter_name: [_too_long]} = errors_on(long)

      assert %{valid?: false} = LegalHolds.change_release_request(%{})
      assert %{valid?: true} = LegalHolds.change_release_request(%{"note" => "Settled"})

      assert %{note: [_too_long]} =
               errors_on(
                 LegalHolds.change_release_request(%{"note" => String.duplicate("n", 501)})
               )
    end
  end
end
