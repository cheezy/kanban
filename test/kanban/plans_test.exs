defmodule Kanban.PlansTest do
  # async: false - these tests change the global :plans_enforced application env
  # (directly and through Kanban.PlansHelpers) and evaluate config/runtime.exs,
  # which reads process-wide environment variables.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Boards.Board
  alias Kanban.Organizations
  alias Kanban.Plans

  @config Path.expand("../../config/config.exs", __DIR__)
  @runtime Path.expand("../../config/runtime.exs", __DIR__)

  setup do
    previous = Application.fetch_env(:kanban, :plans_enforced)
    on_exit(fn -> restore_plans_enforced(previous) end)
    :ok
  end

  # Counts the Repo queries this test process runs while `fun` executes, and
  # returns {result, count}.
  defp count_queries(fun) do
    test_pid = self()
    ref = :counters.new(1, [])
    handler_id = "plans-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid, do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      result = fun.()
      {result, :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  defp org_board(organization) do
    organization |> org_workspace_fixture() |> place_board_in_workspace()
  end

  describe "enforced?/0" do
    test "is false when the flag is unset" do
      Application.delete_env(:kanban, :plans_enforced)
      refute Plans.enforced?()
    end

    test "is false in the test environment's loaded config" do
      assert Application.fetch_env(:kanban, :plans_enforced) == {:ok, false}
      refute Plans.enforced?()
    end

    test "reads the flag at call time" do
      Application.put_env(:kanban, :plans_enforced, true)
      assert Plans.enforced?()

      Application.put_env(:kanban, :plans_enforced, false)
      refute Plans.enforced?()
    end

    test "treats any value other than the boolean true as off" do
      for value <- ["true", 1, :yes, nil] do
        Application.put_env(:kanban, :plans_enforced, value)
        refute Plans.enforced?(), "expected #{inspect(value)} to leave enforcement off"
      end
    end
  end

  describe "paid_board?/1" do
    test "is true for a board in an org workspace, by struct and by id" do
      board = org_board(organization_fixture())

      assert Plans.paid_board?(board)
      assert Plans.paid_board?(board.id)
      assert board |> Repo.preload(:workspace) |> Plans.paid_board?()
    end

    test "is false for a board in a personal workspace, by struct and by id" do
      board = board_fixture(user_fixture())

      refute Plans.paid_board?(board)
      refute Plans.paid_board?(board.id)
      refute board |> Repo.preload(:workspace) |> Plans.paid_board?()
    end

    test "is false for a board without a workspace" do
      refute Plans.paid_board?(%Board{id: 1, workspace_id: nil, workspace: nil})
      refute Plans.paid_board?(%Board{workspace_id: nil})
    end

    test "is false for a board id that matches no board" do
      refute Plans.paid_board?(-1)
    end

    test "does not query when the workspace is preloaded" do
      paid = org_board(organization_fixture()) |> Repo.preload(:workspace)
      free = user_fixture() |> board_fixture() |> Repo.preload(:workspace)

      assert {true, 0} = count_queries(fn -> Plans.paid_board?(paid) end)
      assert {false, 0} = count_queries(fn -> Plans.paid_board?(free) end)
    end

    test "runs exactly one query when given an id or an unpreloaded board" do
      board = org_board(organization_fixture())

      assert {true, 1} = count_queries(fn -> Plans.paid_board?(board.id) end)
      assert {true, 1} = count_queries(fn -> Plans.paid_board?(board) end)
    end

    test "an unpreloaded board follows a move into an org workspace made after loading" do
      board = board_fixture(user_fixture())
      org_workspace = org_workspace_fixture(organization_fixture())

      {1, _} =
        Board
        |> where([b], b.id == ^board.id)
        |> Repo.update_all(set: [workspace_id: org_workspace.id])

      # board.workspace_id still names the personal workspace; the check reads
      # the board's current row, not the stale struct.
      assert Plans.paid_board?(board)
      assert Plans.paid_board?(board.id)
    end
  end

  describe "free_board_member_cap/0" do
    test "is 3" do
      assert Plans.free_board_member_cap() == 3
    end
  end

  describe "member_cap_reached?/2" do
    test "with enforcement on, a free board is full at 3 members and above" do
      enforce_plans()
      board = board_fixture(user_fixture())

      refute Plans.member_cap_reached?(board, 2)
      assert Plans.member_cap_reached?(board, 3)
      assert Plans.member_cap_reached?(board, 5)
      assert Plans.member_cap_reached?(board.id, 3)
    end

    test "with enforcement on, a board without a workspace is free and full at 3" do
      enforce_plans()
      board = %Board{id: 1, workspace_id: nil, workspace: nil}

      refute Plans.member_cap_reached?(board, 2)
      assert Plans.member_cap_reached?(board, 3)
    end

    test "with enforcement on, a paid board is never full" do
      enforce_plans()
      board = org_board(organization_fixture())

      for count <- [2, 3, 5], do: refute(Plans.member_cap_reached?(board, count))
      refute Plans.member_cap_reached?(board.id, 5)
    end

    test "with enforcement off, no board is full" do
      Application.put_env(:kanban, :plans_enforced, false)
      free = board_fixture(user_fixture())
      paid = org_board(organization_fixture())

      for board <- [free, paid], count <- [2, 3, 5] do
        refute Plans.member_cap_reached?(board, count)
      end
    end

    test "does not query under the cap or with enforcement off" do
      board = board_fixture(user_fixture())

      Application.put_env(:kanban, :plans_enforced, false)
      assert {false, 0} = count_queries(fn -> Plans.member_cap_reached?(board, 5) end)

      enforce_plans()
      assert {false, 0} = count_queries(fn -> Plans.member_cap_reached?(board, 2) end)
      assert {true, 1} = count_queries(fn -> Plans.member_cap_reached?(board.id, 3) end)
    end

    test "rejects a negative or non-integer count" do
      board = board_fixture(user_fixture())

      for count <- [-1, "3", nil, 3.0] do
        assert_raise FunctionClauseError, fn -> Plans.member_cap_reached?(board, count) end
      end
    end
  end

  describe "user_has_paid_access?/1" do
    setup do
      organization = organization_fixture()
      admin = user_fixture()
      member = user_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      organization_member_fixture(organization, member, :member)

      %{organization: organization, admin: admin, member: member, free: user_fixture()}
    end

    test "is true for an org_admin and a member, from a User", %{admin: admin, member: member} do
      assert Plans.user_has_paid_access?(admin)
      assert Plans.user_has_paid_access?(member)
    end

    test "is false for a user in no Organization, from a User", %{free: free} do
      refute Plans.user_has_paid_access?(free)
    end

    test "falls back to a lookup for a Scope without a loaded membership", ctx do
      assert {true, 1} =
               count_queries(fn ->
                 ctx.admin |> Scope.for_user() |> Plans.user_has_paid_access?()
               end)

      assert ctx.member |> Scope.for_user() |> Plans.user_has_paid_access?()

      assert {false, 1} =
               count_queries(fn ->
                 ctx.free |> Scope.for_user() |> Plans.user_has_paid_access?()
               end)
    end

    test "uses the scope's preloaded membership without querying", %{admin: admin, member: member} do
      for user <- [admin, member] do
        membership = Organizations.get_membership(user)
        scope = user |> Scope.for_user() |> Scope.put_organization_membership(membership)

        assert {true, 0} = count_queries(fn -> Plans.user_has_paid_access?(scope) end)
      end
    end

    test "is false for a scope without a user, and for nil" do
      assert {false, 0} = count_queries(fn -> Plans.user_has_paid_access?(%Scope{}) end)
      refute Plans.user_has_paid_access?(nil)
    end
  end

  describe "board_unlocked?/1 and user_unlocked?/1" do
    setup do
      organization = organization_fixture()
      member = user_fixture()
      organization_member_fixture(organization, member)
      free = user_fixture()

      %{
        member: member,
        free: free,
        paid_board: org_board(organization),
        free_board: board_fixture(free)
      }
    end

    test "are true for every subject, without querying, when enforcement is off", ctx do
      Application.put_env(:kanban, :plans_enforced, false)

      for board <- [ctx.paid_board, ctx.free_board, ctx.free_board.id] do
        assert {true, 0} = count_queries(fn -> Plans.board_unlocked?(board) end)
      end

      for subject <- [ctx.member, ctx.free, Scope.for_user(ctx.free), %Scope{}, nil] do
        assert {true, 0} = count_queries(fn -> Plans.user_unlocked?(subject) end)
      end
    end

    test "follow paid status when enforcement is on", ctx do
      enforce_plans()

      assert Plans.board_unlocked?(ctx.paid_board)
      assert Plans.board_unlocked?(ctx.paid_board.id)
      refute Plans.board_unlocked?(ctx.free_board)
      refute Plans.board_unlocked?(ctx.free_board.id)

      assert Plans.user_unlocked?(ctx.member)
      assert ctx.member |> Scope.for_user() |> Plans.user_unlocked?()
      refute Plans.user_unlocked?(ctx.free)
      refute ctx.free |> Scope.for_user() |> Plans.user_unlocked?()
      refute Plans.user_unlocked?(%Scope{})
    end
  end

  describe "membership_unlocked?/1" do
    setup do
      organization = organization_fixture()
      user = user_fixture()
      %{membership: organization_member_fixture(organization, user)}
    end

    test "is true for any membership, without querying, when enforcement is off", ctx do
      Application.put_env(:kanban, :plans_enforced, false)

      assert {true, 0} = count_queries(fn -> Plans.membership_unlocked?(ctx.membership) end)
      assert {true, 0} = count_queries(fn -> Plans.membership_unlocked?(nil) end)
    end

    test "is true only for a membership, without querying, when enforcement is on", ctx do
      enforce_plans()

      assert {true, 0} = count_queries(fn -> Plans.membership_unlocked?(ctx.membership) end)
      assert {false, 0} = count_queries(fn -> Plans.membership_unlocked?(nil) end)
      refute Plans.membership_unlocked?(%{})
    end
  end

  describe "membership_unlocked?/2" do
    test "the open :mobile_app feature is unlocked with no membership under enforcement" do
      enforce_plans()

      assert {true, 0} = count_queries(fn -> Plans.membership_unlocked?(nil, :mobile_app) end)
    end

    test "a gated feature still needs a membership under enforcement" do
      enforce_plans()
      membership = organization_member_fixture(organization_fixture(), user_fixture())

      refute Plans.membership_unlocked?(nil, :audit)
      assert Plans.membership_unlocked?(membership, :audit)
    end
  end

  describe "paid status follows the board, not the user" do
    test "an Organization member's personal board stays free while their org board is paid" do
      organization = organization_fixture()
      member = user_fixture()
      organization_member_fixture(organization, member)
      personal_board = board_fixture(member)
      org_board = org_board(organization)

      assert Plans.user_has_paid_access?(member)
      refute Plans.paid_board?(personal_board)
      assert Plans.paid_board?(org_board)

      enforce_plans()
      refute Plans.board_unlocked?(personal_board)
      assert Plans.board_unlocked?(org_board)
    end
  end

  @refused [:kanban, :plan, :feature_refused]
  @features [
    :notifications,
    :audit,
    :sso,
    :workspaces,
    :bulk_actions,
    :integrations,
    :telemetry,
    :mcp,
    :attachments,
    :mobile_app,
    :imports
  ]
  @surfaces [:live_view, :controller, :rest, :mcp, :oban, :context, :channel]

  describe "features/0 and surfaces/0" do
    test "features/0 returns exactly the eleven paid features in a stable order" do
      assert Plans.features() == @features
      assert Plans.features() == Plans.features()
    end

    test "surfaces/0 returns the seven entry points a refusal can come from" do
      assert Plans.surfaces() == @surfaces
    end
  end

  describe "parse_feature/1" do
    test "maps each feature's name to its atom" do
      for feature <- @features do
        assert feature |> Atom.to_string() |> Plans.parse_feature() == feature
      end
    end

    test "returns :error for an unknown name" do
      for name <- ["", "billing", "plans", "notification", "audit_log"] do
        assert Plans.parse_feature(name) == :error, "expected #{inspect(name)} to be :error"
      end
    end

    test "rejects a different case or surrounding whitespace" do
      for name <- ["Notifications", "MCP", " sso", "audit ", "telemetry\n", "\tworkspaces"] do
        assert Plans.parse_feature(name) == :error, "expected #{inspect(name)} to be :error"
      end
    end

    test "returns :error for input that is not a string" do
      for input <- [nil, :notifications, 1, ~c"sso", %{}] do
        assert Plans.parse_feature(input) == :error
      end
    end

    test "parse_feature/1 returns :error for other spellings and non-strings" do
      assert Plans.parse_feature("attachments") == :attachments

      for input <- ["Attachments", " attachments", "attachments ", "attachment", "", nil] do
        assert Plans.parse_feature(input) == :error, "expected #{inspect(input)} to be :error"
      end
    end

    test "never creates an atom" do
      name = "plans_test_feature_#{System.unique_integer([:positive])}"

      assert Plans.parse_feature(name) == :error
      assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
    end
  end

  describe "check_board/3" do
    setup do
      attach_telemetry(@refused)
      free = user_fixture()

      %{
        paid_board: org_board(organization_fixture()),
        free_board: board_fixture(free)
      }
    end

    test "is :ok for every board, without querying or emitting, when enforcement is off", ctx do
      Application.put_env(:kanban, :plans_enforced, false)

      for board <- [ctx.paid_board, ctx.free_board, ctx.free_board.id, %Board{workspace: nil}] do
        assert {:ok, 0} =
                 count_queries(fn -> Plans.check_board(board, :audit, surface: :live_view) end)
      end

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "is :ok for a paid board when enforcement is on, and emits nothing", ctx do
      enforce_plans()

      assert Plans.check_board(ctx.paid_board, :notifications, surface: :rest) == :ok
      assert Plans.check_board(ctx.paid_board.id, :notifications, surface: :rest) == :ok

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "refuses a free board when enforcement is on and emits feature and surface only", ctx do
      enforce_plans()

      assert Plans.check_board(ctx.free_board, :bulk_actions, surface: :controller) ==
               {:error, {:plan_required, :bulk_actions}}

      assert_received {:telemetry_event, @refused, %{count: 1}, metadata}
      assert metadata == %{feature: :bulk_actions, surface: :controller}

      assert Plans.check_board(ctx.free_board.id, :mcp, surface: :mcp) ==
               {:error, {:plan_required, :mcp}}

      assert_received {:telemetry_event, @refused, %{count: 1}, %{feature: :mcp, surface: :mcp}}
    end

    test "refuses a board without a workspace when enforcement is on" do
      enforce_plans()

      assert Plans.check_board(%Board{workspace: nil}, :sso, surface: :context) ==
               {:error, {:plan_required, :sso}}

      assert_received {:telemetry_event, @refused, %{count: 1},
                       %{feature: :sso, surface: :context}}
    end

    test "check_board refuses :attachments on a free board when enforced and emits feature_refused",
         ctx do
      enforce_plans()

      assert Plans.check_board(ctx.free_board, :attachments, surface: :context) ==
               {:error, {:plan_required, :attachments}}

      assert_received {:telemetry_event, @refused, %{count: 1}, metadata}
      assert metadata == %{feature: :attachments, surface: :context}

      assert Plans.check_board(%Board{workspace: nil}, :attachments, surface: :context) ==
               {:error, {:plan_required, :attachments}}

      assert_received {:telemetry_event, @refused, %{count: 1},
                       %{feature: :attachments, surface: :context}}
    end

    test "check_board allows :attachments on an organization board", ctx do
      enforce_plans()

      assert Plans.check_board(ctx.paid_board, :attachments, surface: :context) == :ok
      assert Plans.check_board(ctx.paid_board.id, :attachments, surface: :context) == :ok

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "check_board allows :attachments on a free board when enforcement is off", ctx do
      for flag <- [false, nil, "true", :true_ish, 1] do
        Application.put_env(:kanban, :plans_enforced, flag)

        assert Plans.check_board(ctx.free_board, :attachments, surface: :context) == :ok,
               "expected #{inspect(flag)} to leave enforcement off"
      end

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "accepts every feature and every surface", ctx do
      enforce_plans()

      for feature <- @features -- [:mobile_app], surface <- @surfaces do
        assert Plans.check_board(ctx.free_board, feature, surface: surface) ==
                 {:error, {:plan_required, feature}}

        assert_received {:telemetry_event, @refused, %{count: 1}, metadata}
        assert metadata == %{feature: feature, surface: surface}
      end
    end

    test "is :ok for :mobile_app on a free board when enforcement is on, and emits nothing",
         ctx do
      enforce_plans()

      for surface <- @surfaces do
        assert Plans.check_board(ctx.free_board, :mobile_app, surface: surface) == :ok
        assert Plans.check_board(ctx.free_board.id, :mobile_app, surface: surface) == :ok
        assert Plans.check_board(%Board{workspace: nil}, :mobile_app, surface: surface) == :ok
      end

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end
  end

  describe "board_unlocked?/2 and unlocked_board_ids/2" do
    setup do
      %{
        paid_board: org_board(organization_fixture()),
        free_board: board_fixture(user_fixture())
      }
    end

    test "treat :mobile_app as open to every board when enforcement is on", ctx do
      enforce_plans()

      assert Plans.board_unlocked?(ctx.free_board, :mobile_app)
      assert Plans.board_unlocked?(ctx.free_board.id, :mobile_app)
      assert Plans.board_unlocked?(ctx.paid_board, :mobile_app)

      ids = [ctx.free_board.id, ctx.paid_board.id]
      assert Plans.unlocked_board_ids(ids, :mobile_app) == MapSet.new(ids)
    end

    test "still follow the plan for any other feature when enforcement is on", ctx do
      enforce_plans()

      refute Plans.board_unlocked?(ctx.free_board, :audit)
      assert Plans.board_unlocked?(ctx.paid_board, :audit)

      ids = [ctx.free_board.id, ctx.paid_board.id]
      assert Plans.unlocked_board_ids(ids, :audit) == MapSet.new([ctx.paid_board.id])
    end

    test "unlock everything for every feature when enforcement is off", ctx do
      Application.put_env(:kanban, :plans_enforced, false)

      ids = [ctx.free_board.id, ctx.paid_board.id]

      for feature <- [:mobile_app, :audit] do
        assert Plans.board_unlocked?(ctx.free_board, feature)
        assert Plans.unlocked_board_ids(ids, feature) == MapSet.new(ids)
      end
    end
  end

  describe "check_user/3" do
    setup do
      attach_telemetry(@refused)
      organization = organization_fixture()
      member = user_fixture()
      organization_member_fixture(organization, member)

      %{member: member, free: user_fixture()}
    end

    test "is :ok for every subject, without querying or emitting, when enforcement is off", ctx do
      Application.put_env(:kanban, :plans_enforced, false)

      for subject <- [ctx.member, ctx.free, Scope.for_user(ctx.free), %Scope{}, nil] do
        assert {:ok, 0} =
                 count_queries(fn -> Plans.check_user(subject, :telemetry, surface: :oban) end)
      end

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "is :ok for an Organization member when enforcement is on, and emits nothing", ctx do
      enforce_plans()

      assert Plans.check_user(ctx.member, :integrations, surface: :live_view) == :ok

      member_scope = Scope.for_user(ctx.member)
      assert Plans.check_user(member_scope, :integrations, surface: :live_view) == :ok

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "refuses a free user, a scope without a user and nil when enforcement is on", ctx do
      enforce_plans()

      for subject <- [ctx.free, Scope.for_user(ctx.free), %Scope{}, nil] do
        assert Plans.check_user(subject, :workspaces, surface: :rest) ==
                 {:error, {:plan_required, :workspaces}}

        assert_received {:telemetry_event, @refused, %{count: 1}, metadata}
        assert metadata == %{feature: :workspaces, surface: :rest}
      end
    end

    test "mobile_app is open to every plan, while a paid feature still refuses a free user",
         ctx do
      assert :mobile_app in Plans.features()
      assert Plans.parse_feature("mobile_app") == :mobile_app
      assert Plans.parse_feature("Mobile_app") == :error

      free_scope = Scope.for_user(ctx.free)

      Application.put_env(:kanban, :plans_enforced, false)
      assert Plans.check_user(ctx.free, :mobile_app, surface: :rest) == :ok
      assert Plans.user_unlocked?(free_scope)
      refute_received {:telemetry_event, @refused, _measurements, _metadata}

      enforce_plans()
      assert Plans.check_user(ctx.member, :mobile_app, surface: :rest) == :ok

      for subject <- [ctx.free, free_scope, %Scope{}, nil] do
        assert Plans.check_user(subject, :mobile_app, surface: :rest) == :ok
      end

      refute_received {:telemetry_event, @refused, _measurements, _metadata}

      assert Plans.check_user(ctx.free, :audit, surface: :rest) ==
               {:error, {:plan_required, :audit}}

      assert_received {:telemetry_event, @refused, %{count: 1},
                       %{feature: :audit, surface: :rest}}

      refute Plans.user_unlocked?(free_scope)
    end
  end

  describe "check_workspace/3" do
    setup do
      attach_telemetry(@refused)
      user = user_fixture()

      %{
        org_workspace: org_workspace_fixture(organization_fixture()),
        personal_workspace: personal_workspace_fixture(user)
      }
    end

    test "allows an Organization workspace", ctx do
      enforce_plans()

      assert Plans.check_workspace(ctx.org_workspace, :imports, surface: :context) == :ok
      assert Plans.check_workspace(ctx.org_workspace.id, :imports, surface: :live_view) == :ok
      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "refuses a personal workspace with plans enforced", ctx do
      enforce_plans()

      assert Plans.check_workspace(ctx.personal_workspace, :imports, surface: :live_view) ==
               {:error, {:plan_required, :imports}}

      assert Plans.check_workspace(ctx.personal_workspace.id, :imports, surface: :oban) ==
               {:error, {:plan_required, :imports}}
    end

    test "allows everything with plans off, without querying or emitting", ctx do
      Application.put_env(:kanban, :plans_enforced, false)

      for workspace <- [ctx.personal_workspace, ctx.personal_workspace.id, ctx.org_workspace] do
        assert {:ok, 0} =
                 count_queries(fn ->
                   Plans.check_workspace(workspace, :imports, surface: :context)
                 end)
      end

      refute_received {:telemetry_event, @refused, _measurements, _metadata}
    end

    test "feature_refused is emitted on a refusal, with feature and surface only", ctx do
      enforce_plans()

      Plans.check_workspace(ctx.personal_workspace, :imports, surface: :rest)

      assert_received {:telemetry_event, @refused, %{count: 1}, metadata}
      assert metadata == %{feature: :imports, surface: :rest}
    end

    test "decides on the workspace, not on who asks: an Organization member's personal workspace is free" do
      enforce_plans()
      organization = organization_fixture()
      member = user_fixture()
      organization_member_fixture(organization, member)

      assert Plans.user_unlocked?(member)
      members_own = personal_workspace_fixture(member)

      assert Plans.check_workspace(members_own, :imports, surface: :context) ==
               {:error, {:plan_required, :imports}}
    end

    # Plans decides paid versus free only. An archived destination is refused
    # by the import run itself (design section 19), so archiving neither
    # unlocks a personal workspace nor shows an Organization the upgrade prompt.
    test "an archived workspace keeps its plan decision", ctx do
      enforce_plans()
      archived_at = DateTime.utc_now() |> DateTime.truncate(:second)
      archived_org = org_workspace_fixture(organization_fixture(), %{archived_at: archived_at})

      assert Plans.check_workspace(archived_org, :imports, surface: :context) == :ok

      archived_personal = %{ctx.personal_workspace | archived_at: archived_at}

      assert Plans.check_workspace(archived_personal, :imports, surface: :context) ==
               {:error, {:plan_required, :imports}}
    end

    test "an unknown workspace id is free" do
      enforce_plans()

      assert Plans.check_workspace(-1, :imports, surface: :context) ==
               {:error, {:plan_required, :imports}}
    end

    test "imports is a paid feature parsed from its exact name" do
      assert :imports in Plans.features()
      assert Plans.parse_feature("imports") == :imports
      assert Plans.parse_feature("Imports") == :error
      assert Plans.parse_feature("import") == :error
    end

    test "raises for a feature outside features/0 or a missing surface", ctx do
      assert_raise ArgumentError, fn ->
        Plans.check_workspace(ctx.org_workspace, :jira, surface: :context)
      end

      assert_raise ArgumentError, fn -> Plans.check_workspace(ctx.org_workspace, :imports, []) end
    end
  end

  describe "check_board/3 and check_user/3 reject a bad feature or surface" do
    setup do
      attach_telemetry(@refused)
      %{free_board: board_fixture(user_fixture()), free: user_fixture()}
    end

    for enforced <- [false, true] do
      @enforced enforced

      test "raise for an unknown feature, a parsed :error or a string (enforced: #{enforced})",
           ctx do
        Application.put_env(:kanban, :plans_enforced, @enforced)

        for feature <- [:billing, :error, "audit", nil] do
          assert_raise ArgumentError, ~r/unknown plan feature/, fn ->
            Plans.check_board(ctx.free_board, feature, surface: :rest)
          end

          assert_raise ArgumentError, ~r/unknown plan feature/, fn ->
            Plans.check_user(ctx.free, feature, surface: :rest)
          end
        end

        refute_received {:telemetry_event, @refused, _measurements, _metadata}
      end

      test "raise for an unknown or missing surface (enforced: #{enforced})", ctx do
        Application.put_env(:kanban, :plans_enforced, @enforced)

        for opts <- [[surface: :api], [surface: "rest"], [surface: nil]] do
          assert_raise ArgumentError, ~r/unknown plan surface/, fn ->
            Plans.check_board(ctx.free_board, :audit, opts)
          end

          assert_raise ArgumentError, ~r/unknown plan surface/, fn ->
            Plans.check_user(ctx.free, :audit, opts)
          end
        end

        assert_raise ArgumentError, ~r/needs a :surface option/, fn ->
          Plans.check_board(ctx.free_board, :audit, [])
        end

        assert_raise ArgumentError, ~r/needs a :surface option/, fn ->
          Plans.check_user(ctx.free, :audit, [])
        end

        refute_received {:telemetry_event, @refused, _measurements, _metadata}
      end
    end

    test "raise when the options are not a keyword list", ctx do
      assert_raise ArgumentError, ~r/must be a keyword list/, fn ->
        Plans.check_board(ctx.free_board, :audit, %{surface: :rest})
      end

      assert_raise ArgumentError, ~r/must be a keyword list/, fn ->
        Plans.check_user(ctx.free, :audit, nil)
      end
    end

    test "never echo a non-atom value into the error message", ctx do
      error =
        assert_raise ArgumentError, fn ->
          Plans.check_board(ctx.free_board, "secret-feature-name", surface: :rest)
        end

      refute error.message =~ "secret-feature-name"

      error =
        assert_raise ArgumentError, fn ->
          Plans.check_user(ctx.free, :audit, surface: "secret-surface-name")
        end

      refute error.message =~ "secret-surface-name"
    end
  end

  describe "strip_locked_task_fields/3" do
    @refused [:kanban, :plan, :feature_refused]

    setup do
      %{free: board_fixture(user_fixture()), paid: org_board(organization_fixture())}
    end

    test "drops both fields with string keys on a free board under enforcement", ctx do
      enforce_plans()
      params = %{"title" => "T", "telemetry_event" => "[:a]", "metrics_to_track" => "m"}

      assert Plans.strip_locked_task_fields(params, ctx.free) ==
               {%{"title" => "T"}, ["telemetry_event", "metrics_to_track"]}
    end

    test "drops atom keys, names fields in a fixed order and counts nil and empty values",
         ctx do
      enforce_plans()
      params = %{title: "T", metrics_to_track: "", telemetry_event: nil}

      assert Plans.strip_locked_task_fields(params, ctx.free) ==
               {%{title: "T"}, ["telemetry_event", "metrics_to_track"]}
    end

    test "names only the field that was sent", ctx do
      enforce_plans()

      assert Plans.strip_locked_task_fields(%{"metrics_to_track" => "m"}, ctx.free) ==
               {%{}, ["metrics_to_track"]}
    end

    test "strips child tasks even when the goal carries neither field", ctx do
      enforce_plans()

      goal = %{
        "title" => "G",
        "tasks" => [%{"title" => "A", "telemetry_event" => "[:a]"}, %{"title" => "B"}, "x"]
      }

      assert Plans.strip_locked_task_fields(goal, ctx.free) ==
               {%{"title" => "G", "tasks" => [%{"title" => "A"}, %{"title" => "B"}, "x"]},
                ["telemetry_event"]}

      atom_goal = %{tasks: [%{metrics_to_track: "m"}]}

      assert Plans.strip_locked_task_fields(atom_goal, ctx.free) ==
               {%{tasks: [%{}]}, ["metrics_to_track"]}
    end

    test "strips a list of goals and merges the dropped names", ctx do
      enforce_plans()

      goals = [
        %{"title" => "G1", "metrics_to_track" => "m"},
        %{"title" => "G2", "tasks" => [%{"telemetry_event" => "[:a]"}]}
      ]

      assert Plans.strip_locked_task_fields(goals, ctx.free) ==
               {[%{"title" => "G1"}, %{"title" => "G2", "tasks" => [%{}]}],
                ["telemetry_event", "metrics_to_track"]}
    end

    test "passes a non-list tasks value and non-map params through", ctx do
      enforce_plans()

      assert Plans.strip_locked_task_fields(%{"tasks" => "nope"}, ctx.free) ==
               {%{"tasks" => "nope"}, []}

      assert Plans.strip_locked_task_fields(nil, ctx.free) == {nil, []}
    end

    test "leaves logging_requirements and other fields alone", ctx do
      enforce_plans()

      params = %{
        "logging_requirements" => "log",
        "integration_points" => %{"telemetry_events" => ["e"]}
      }

      assert Plans.strip_locked_task_fields(params, ctx.free) == {params, []}
    end

    test "keeps the fields on a paid board under enforcement", ctx do
      enforce_plans()
      params = %{"telemetry_event" => "[:a]", "tasks" => [%{"metrics_to_track" => "m"}]}

      assert Plans.strip_locked_task_fields(params, ctx.paid) == {params, []}
      assert Plans.strip_locked_task_fields(params, ctx.paid.id) == {params, []}
    end

    test "keeps the fields on a free board without enforcement, with no query", ctx do
      params = %{"telemetry_event" => "[:a]"}

      assert {{^params, []}, 0} =
               count_queries(fn -> Plans.strip_locked_task_fields(params, ctx.free) end)
    end

    test "with a surface, emits feature_refused once when anything was dropped", ctx do
      enforce_plans()
      attach_telemetry(@refused)

      Plans.strip_locked_task_fields(
        [%{"telemetry_event" => "a"}, %{"metrics_to_track" => "m"}],
        ctx.free,
        surface: :rest
      )

      assert_received {:telemetry_event, @refused, %{count: 1},
                       %{feature: :telemetry, surface: :rest}}

      refute_received {:telemetry_event, @refused, _, _}
    end

    test "emits nothing without a surface, when nothing was dropped or on a paid board", ctx do
      enforce_plans()
      attach_telemetry(@refused)

      Plans.strip_locked_task_fields(%{"telemetry_event" => "a"}, ctx.free)
      Plans.strip_locked_task_fields(%{"title" => "T"}, ctx.free, surface: :rest)
      Plans.strip_locked_task_fields(%{"telemetry_event" => "a"}, ctx.paid, surface: :rest)

      refute_received {:telemetry_event, @refused, _, _}
    end

    test "raises on an unknown surface", ctx do
      assert_raise ArgumentError, ~r/unknown plan surface/, fn ->
        Plans.strip_locked_task_fields(%{}, ctx.free, surface: :web)
      end
    end

    test "locked_task_fields/0 lists the two paid fields" do
      assert Plans.locked_task_fields() == ["telemetry_event", "metrics_to_track"]
    end
  end

  describe "paid_board_ids_query/0" do
    test "returns only the ids of boards in Organization workspaces" do
      organization = organization_fixture()
      paid_a = org_board(organization)
      paid_b = org_board(organization_fixture())
      _free = board_fixture(user_fixture())

      assert Plans.paid_board_ids_query() |> Repo.all() |> Enum.sort() ==
               Enum.sort([paid_a.id, paid_b.id])
    end

    test "composes into a subquery" do
      paid = org_board(organization_fixture())
      free = board_fixture(user_fixture())

      ids =
        Board
        |> where([b], b.id in ^[paid.id, free.id])
        |> where([b], b.id in subquery(Plans.paid_board_ids_query()))
        |> select([b], b.id)
        |> Repo.all()

      assert ids == [paid.id]
    end

    test "only builds the query and never runs it" do
      assert {%Ecto.Query{}, 0} = count_queries(fn -> Plans.paid_board_ids_query() end)
    end
  end

  describe "unlocked_board_ids/1" do
    test "returns every id without a query while enforcement is off" do
      Application.put_env(:kanban, :plans_enforced, false)
      paid = org_board(organization_fixture())
      free = board_fixture(user_fixture())

      assert {ids, 0} = count_queries(fn -> Plans.unlocked_board_ids([paid.id, free.id, -1]) end)
      assert ids == MapSet.new([paid.id, free.id, -1])
    end

    test "keeps only the paid ids in one query while enforcement is on" do
      enforce_plans()
      paid = org_board(organization_fixture())
      free = board_fixture(user_fixture())

      assert {ids, 1} = count_queries(fn -> Plans.unlocked_board_ids([paid.id, free.id, -1]) end)
      assert ids == MapSet.new([paid.id])
    end

    test "an empty list costs no query" do
      enforce_plans()

      assert {ids, 0} = count_queries(fn -> Plans.unlocked_board_ids([]) end)
      assert ids == MapSet.new()
    end
  end

  describe "paid_user_ids_query/0" do
    test "returns the ids of Organization members in either role" do
      member = user_fixture()
      admin = user_fixture()
      _free = user_fixture()
      organization_member_fixture(organization_fixture(), member)
      organization_member_fixture(organization_fixture(), admin, :org_admin)

      assert Plans.paid_user_ids_query() |> Repo.all() |> Enum.sort() ==
               Enum.sort([member.id, admin.id])
    end

    test "only builds the query and never runs it" do
      assert {%Ecto.Query{}, 0} = count_queries(fn -> Plans.paid_user_ids_query() end)
    end
  end

  describe "unlocked_user_ids/1" do
    test "returns every id without a query while enforcement is off" do
      Application.put_env(:kanban, :plans_enforced, false)
      paid = user_fixture()
      organization_member_fixture(organization_fixture(), paid)
      free = user_fixture()

      assert {ids, 0} = count_queries(fn -> Plans.unlocked_user_ids([paid.id, free.id, -1]) end)
      assert ids == MapSet.new([paid.id, free.id, -1])
    end

    test "keeps only users with paid access in one query while enforcement is on" do
      enforce_plans()
      paid = user_fixture()
      organization_member_fixture(organization_fixture(), paid)
      free = user_fixture()

      assert {ids, 1} = count_queries(fn -> Plans.unlocked_user_ids([paid.id, free.id, -1]) end)
      assert ids == MapSet.new([paid.id])
    end

    test "an empty list costs no query" do
      enforce_plans()

      assert {ids, 0} = count_queries(fn -> Plans.unlocked_user_ids([]) end)
      assert ids == MapSet.new()
    end
  end

  describe "Kanban.PlansHelpers" do
    test "enforce_plans/0 switches enforcement on" do
      Application.put_env(:kanban, :plans_enforced, false)

      assert enforce_plans() == :ok
      assert Plans.enforced?()
    end

    test "enforce_plans/1 works as a setup callback" do
      Application.put_env(:kanban, :plans_enforced, false)

      assert enforce_plans(%{}) == :ok
      assert Plans.enforced?()
    end

    test "restore_plans_enforced/1 puts back a previous value" do
      Application.put_env(:kanban, :plans_enforced, true)

      restore_plans_enforced({:ok, false})
      assert Application.fetch_env(:kanban, :plans_enforced) == {:ok, false}
    end

    test "restore_plans_enforced/1 deletes a key that was not set" do
      Application.put_env(:kanban, :plans_enforced, true)

      restore_plans_enforced(:error)
      assert Application.fetch_env(:kanban, :plans_enforced) == :error
    end
  end

  describe "the :plans_enforced config" do
    @env_var "STRIDE_PLANS_ENFORCED"
    @prod_env %{
      "DATABASE_URL" => "ecto://user:pass@db.internal/kanban",
      "SECRET_KEY_BASE" => String.duplicate("s", 64),
      "ENCRYPTION_KEY" => "k" |> String.duplicate(32) |> Base.encode64()
    }
    @touched [@env_var | Map.keys(@prod_env)] ++ ~w(DATABASE_SSL PHX_SERVER)

    setup do
      saved = Map.new(@touched, &{&1, System.get_env(&1)})

      on_exit(fn ->
        for {name, value} <- saved do
          if value, do: System.put_env(name, value), else: System.delete_env(name)
        end
      end)

      for name <- @touched, do: System.delete_env(name)
      System.put_env(@prod_env)
      :ok
    end

    # A prod read also prints the attachments local-storage warning, which
    # is captured to keep the test output clean.
    defp runtime_flag(env) do
      {config, _stderr} =
        ExUnit.CaptureIO.with_io(:stderr, fn ->
          Config.Reader.read!(@runtime, env: env, target: :host)
        end)

      get_in(config, [:kanban, :plans_enforced])
    end

    test "config/config.exs defaults it to false in every environment" do
      for env <- [:dev, :test, :prod] do
        assert @config |> Config.Reader.read!(env: env) |> get_in([:kanban, :plans_enforced]) ==
                 false
      end
    end

    test "config/runtime.exs leaves it false in dev, test and prod when the variable is unset" do
      for env <- [:dev, :test, :prod], do: assert(runtime_flag(env) == false)
    end

    test "config/runtime.exs turns it on only when the variable is exactly true" do
      System.put_env(@env_var, "true")
      for env <- [:dev, :test, :prod], do: assert(runtime_flag(env) == true)

      for value <- ["TRUE", "True", "1", "", "yes", " true"] do
        System.put_env(@env_var, value)
        assert runtime_flag(:prod) == false, "expected #{inspect(value)} to leave it off"
      end
    end

    test "config/runtime.exs warns, without the value, when it is set but not true or false" do
      for value <- ["TRUE", "True", "1", "yes", " true", "true\n", "on-sentinel"] do
        System.put_env(@env_var, value)
        stderr = runtime_stderr(:prod)

        assert stderr =~ "STRIDE_PLANS_ENFORCED is set but is not exactly true or false",
               "expected a warning for #{inspect(value)}"

        refute stderr =~ "sentinel"
      end
    end

    test "config/runtime.exs is silent about it when it is true, false, empty or unset" do
      for value <- ["true", "false", "", nil] do
        if value, do: System.put_env(@env_var, value), else: System.delete_env(@env_var)

        for env <- [:dev, :prod] do
          refute runtime_stderr(env) =~ "STRIDE_PLANS_ENFORCED",
                 "expected no warning for #{inspect(value)} in #{env}"
        end
      end
    end

    defp runtime_stderr(env) do
      {_config, stderr} =
        ExUnit.CaptureIO.with_io(:stderr, fn ->
          Config.Reader.read!(@runtime, env: env, target: :host)
        end)

      stderr
    end
  end
end
