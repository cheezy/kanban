defmodule Kanban.Release.SuspiciousLinksTest do
  use Kanban.DataCase, async: true

  import ExUnit.CaptureIO
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.ApiTokens.ApiToken
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.Release
  alias Kanban.Release.SuspiciousLinks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory

  @empty %{creators: [], completers: [], targets: []}

  setup do
    owner = user_fixture()
    board = board_fixture(owner)
    column = column_fixture(board)

    %{
      owner: owner,
      board: board,
      column: column,
      task: task_fixture(column),
      stranger: user_fixture()
    }
  end

  # Stored directly, as a request could before D591 and D592.
  defp link(task, fields) do
    {1, _} = Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: fields)
    task
  end

  defp goal(column), do: task_fixture(column, %{type: :goal})

  # A former member: added to the board and removed again.
  defp former_member(ctx) do
    user = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, user, :modify, ctx.owner)
    {:ok, _} = Boards.remove_user_from_board(ctx.board, user, ctx.owner)
    user
  end

  defp history(task, fields),
    do: TaskHistory |> struct!([task_id: task.id] ++ fields) |> Repo.insert!()

  describe "report/0 on creators and completers" do
    test "finds a task whose creator could never see its board", ctx do
      link(ctx.task, created_by_id: ctx.stranger.id)

      assert SuspiciousLinks.report() == %{
               @empty
               | creators: [
                   %{task_id: ctx.task.id, board_id: ctx.board.id, user_id: ctx.stranger.id}
                 ]
             }
    end

    test "finds a task whose completer could never see its board", ctx do
      link(ctx.task, completed_by_id: ctx.stranger.id)

      assert SuspiciousLinks.report() == %{
               @empty
               | completers: [
                   %{task_id: ctx.task.id, board_id: ctx.board.id, user_id: ctx.stranger.id}
                 ]
             }
    end

    test "lists the tasks in id order", ctx do
      tasks = [ctx.task | for(_ <- 1..3, do: task_fixture(ctx.column))]
      tasks |> Enum.reverse() |> Enum.each(&link(&1, created_by_id: ctx.stranger.id))

      assert Enum.map(SuspiciousLinks.report().creators, & &1.task_id) ==
               Enum.map(tasks, & &1.id)
    end

    test "finds a creator who has access to another board only", ctx do
      _their_board = board_fixture(ctx.stranger)
      link(ctx.task, created_by_id: ctx.stranger.id)

      assert [%{user_id: user_id}] = SuspiciousLinks.report().creators
      assert user_id == ctx.stranger.id
    end

    test "leaves out a member of the board", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :read_only, ctx.owner)
      link(ctx.task, created_by_id: member.id, completed_by_id: ctx.owner.id)

      assert SuspiciousLinks.report() == @empty
    end

    test "leaves out an Organization admin who has no role on the board", ctx do
      organization = organization_fixture()
      admin = user_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      move_board_to_organization(ctx.board, organization)
      link(ctx.task, created_by_id: admin.id)

      assert SuspiciousLinks.report() == @empty
    end

    test "finds an ordinary Organization member who was never on the board", ctx do
      organization = organization_fixture()
      colleague = user_fixture()
      organization_member_fixture(organization, colleague)
      move_board_to_organization(ctx.board, organization)
      link(ctx.task, created_by_id: colleague.id)

      assert [%{user_id: user_id}] = SuspiciousLinks.report().creators
      assert user_id == colleague.id
    end

    test "finds an admin of another Organization", ctx do
      admin = user_fixture()
      organization_member_fixture(organization_fixture(), admin, :org_admin)
      move_board_to_organization(ctx.board, organization_fixture())
      link(ctx.task, created_by_id: admin.id)

      assert [%{user_id: user_id}] = SuspiciousLinks.report().creators
      assert user_id == admin.id
    end

    test "leaves out a task with no creator, completer or target", ctx do
      link(ctx.task, created_by_id: nil, completed_by_id: nil, target_id: nil)

      assert SuspiciousLinks.report() == @empty
    end

    test "returns an empty report when nothing is suspicious", ctx do
      link(ctx.task, created_by_id: ctx.owner.id, completed_by_id: ctx.owner.id)
      link(goal(ctx.column), target_id: delivery_target_fixture(ctx.owner).id)

      assert SuspiciousLinks.report() == @empty
    end
  end

  describe "report/0 on former members" do
    test "leaves out a former member who had an API token for the board", ctx do
      user = former_member(ctx)

      # Stored directly: `ApiTokens` also writes an audit event, a sign of its own.
      Repo.insert!(%ApiToken{
        name: "Agent",
        token_hash: "hash-#{user.id}",
        user_id: user.id,
        board_id: ctx.board.id
      })

      link(ctx.task, created_by_id: user.id)

      assert SuspiciousLinks.report() == @empty
    end

    test "leaves out a former member who commented on a task of the board", ctx do
      user = former_member(ctx)

      Repo.insert!(%TaskComment{
        task_id: task_fixture(ctx.column).id,
        author_user_id: user.id,
        content: "Done"
      })

      link(ctx.task, created_by_id: user.id)

      assert SuspiciousLinks.report() == @empty
    end

    test "leaves out a former member who appears in the board's history", ctx do
      user = former_member(ctx)
      AuditLog.event(:api_token_created, user_id: user.id, board_id: ctx.board.id)
      link(ctx.task, created_by_id: user.id)

      assert SuspiciousLinks.report() == @empty
    end

    test "finds a former member who left no sign", ctx do
      user = former_member(ctx)
      link(ctx.task, created_by_id: user.id)

      assert [%{user_id: user_id}] = SuspiciousLinks.report().creators
      assert user_id == user.id
    end

    for action <- [
          :permission_denied,
          :approval_signature_rejected,
          :approval_limit_refused,
          :legal_hold_deletion_refused
        ] do
      test "finds a person whose only audit event about the board is #{action}", ctx do
        AuditLog.event(unquote(action), user_id: ctx.stranger.id, board_id: ctx.board.id)
        link(ctx.task, created_by_id: ctx.stranger.id)

        assert [_] = SuspiciousLinks.report().creators
      end
    end

    for action <- [:org_admin_appointed, :org_admin_removed] do
      test "leaves out a former Organization admin named by #{action}", ctx do
        organization = organization_fixture()
        move_board_to_organization(ctx.board, organization)

        AuditLog.event(unquote(action),
          user_id: ctx.owner.id,
          member_user_id: ctx.stranger.id,
          organization_id: organization.id
        )

        link(ctx.task, created_by_id: ctx.stranger.id)

        assert SuspiciousLinks.report() == @empty
      end
    end

    test "finds a former admin of another Organization", ctx do
      move_board_to_organization(ctx.board, organization_fixture())

      AuditLog.event(:org_admin_removed,
        user_id: ctx.owner.id,
        member_user_id: ctx.stranger.id,
        organization_id: organization_fixture().id
      )

      link(ctx.task, created_by_id: ctx.stranger.id)

      assert [_] = SuspiciousLinks.report().creators
    end

    test "finds an ordinary member another Organization event names", ctx do
      organization = organization_fixture()
      move_board_to_organization(ctx.board, organization)

      AuditLog.event(:org_member_removed,
        user_id: ctx.owner.id,
        member_user_id: ctx.stranger.id,
        organization_id: organization.id
      )

      link(ctx.task, created_by_id: ctx.stranger.id)

      assert [_] = SuspiciousLinks.report().creators
    end

    test "finds a person whose only history is an assignment, which could be forged", ctx do
      other = task_fixture(ctx.column)
      history(other, type: :assignment, to_user_id: ctx.stranger.id)
      history(other, type: :assignment, from_user_id: ctx.stranger.id)
      link(ctx.task, created_by_id: ctx.stranger.id)

      assert [_] = SuspiciousLinks.report().creators
    end

    test "finds a person whose audit events are about another board", ctx do
      other = board_fixture(user_fixture())
      AuditLog.event(:api_token_created, user_id: ctx.stranger.id, board_id: other.id)
      link(ctx.task, created_by_id: ctx.stranger.id)

      assert [_] = SuspiciousLinks.report().creators
    end

    test "finds a completer whose only history is the completion it repeats", ctx do
      history(ctx.task, type: :completion, from_user_id: ctx.stranger.id)
      link(ctx.task, completed_by_id: ctx.stranger.id)

      assert [_] = SuspiciousLinks.report().completers
    end
  end

  describe "report/0 on targets" do
    test "finds a goal linked to a target it has no board or owner in common with", ctx do
      target = delivery_target_fixture(ctx.stranger)
      link(goal(column_fixture(board_fixture(ctx.stranger))), target_id: target.id)
      goal = link(goal(ctx.column), target_id: target.id)

      assert SuspiciousLinks.report() == %{
               @empty
               | targets: [%{task_id: goal.id, board_id: ctx.board.id, target_id: target.id}]
             }
    end

    test "finds both goals when one board forged two links to the same target", ctx do
      target = delivery_target_fixture(ctx.stranger)
      goals = for _ <- 1..2, do: link(goal(ctx.column), target_id: target.id)

      assert Enum.map(SuspiciousLinks.report().targets, & &1.task_id) == Enum.map(goals, & &1.id)
    end

    test "leaves out a goal on a board the target's owner is on", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :read_only, ctx.owner)
      link(goal(ctx.column), target_id: delivery_target_fixture(member).id)

      assert SuspiciousLinks.report() == @empty
    end

    test "leaves out a goal linked by someone who sees the target through another board", ctx do
      their_board = board_fixture(ctx.stranger)
      {:ok, _} = Boards.add_user_to_board(their_board, ctx.owner, :read_only, ctx.stranger)
      target = delivery_target_fixture(ctx.stranger)
      link(goal(column_fixture(their_board)), target_id: target.id)
      link(goal(ctx.column), target_id: target.id)

      assert SuspiciousLinks.report() == @empty
    end

    test "finds a goal whose board shares a person only with a board of another target", ctx do
      their_board = board_fixture(ctx.stranger)
      {:ok, _} = Boards.add_user_to_board(their_board, ctx.owner, :read_only, ctx.stranger)

      link(goal(column_fixture(their_board)),
        target_id: delivery_target_fixture(ctx.stranger).id
      )

      goal = link(goal(ctx.column), target_id: delivery_target_fixture(ctx.stranger).id)

      assert Enum.map(SuspiciousLinks.report().targets, & &1.task_id) == [goal.id]
    end

    test "lists a goal whose target has no owner left", ctx do
      target = delivery_target_fixture(ctx.owner)
      goal = link(goal(ctx.column), target_id: target.id)
      Repo.update_all(Kanban.Targets.DeliveryTarget, set: [owner_id: nil])

      assert Enum.map(SuspiciousLinks.report().targets, & &1.task_id) == [goal.id]
    end
  end

  describe "format/1" do
    test "says plainly that nothing was found" do
      assert SuspiciousLinks.format(@empty) ==
               "No suspicious creator, completer or target links found. Nothing was changed."
    end

    test "gives each list its count and ids, and says former members can appear" do
      report = %{
        creators: [%{task_id: 1, board_id: 2, user_id: 3}],
        completers: [],
        targets: [%{task_id: 4, board_id: 5, target_id: 6}]
      }

      assert SuspiciousLinks.format(report) == """
             Suspicious creators: 1
               task_id=1 board_id=2 user_id=3
             Suspicious completers: 0
             Suspicious targets: 1
               task_id=4 board_id=5 target_id=6
             Former members can appear, so check each link by hand. Nothing was changed.\
             """
    end
  end

  describe "Release.report_suspicious_links/0" do
    setup ctx do
      target = delivery_target_fixture(ctx.stranger, %{name: "Secret launch"})
      goal = link(goal(ctx.column), target_id: target.id)
      link(ctx.task, created_by_id: ctx.stranger.id, completed_by_id: ctx.stranger.id)
      %{goal: goal, target: target}
    end

    test "the release command prints the report and changes no row", ctx do
      test = self()
      handler = "suspicious-links-#{inspect(test)}"

      :telemetry.attach(
        handler,
        [:kanban, :repo, :query],
        fn _event, _measurements, %{query: query}, _config ->
          if self() == test, do: send(test, {:query, query})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      stored = fn -> Task |> order_by(:id) |> Repo.all() end
      before = stored.()
      output = capture_io(fn -> assert Release.report_suspicious_links() == :ok end)

      report = SuspiciousLinks.report()

      assert output == SuspiciousLinks.format(report) <> "\n"

      assert output =~
               "task_id=#{ctx.goal.id} board_id=#{ctx.board.id} target_id=#{ctx.target.id}"

      assert stored.() == before
      # The database itself refuses a write in the report's transaction.
      assert_received {:query, "SET TRANSACTION READ ONLY"}
    end

    test "reports ids only, with no names, emails or titles", ctx do
      output = capture_io(&Release.report_suspicious_links/0)

      ids = ~r/\A  task_id=\d+ board_id=\d+ (user|target)_id=\d+\z/
      lines = output |> String.split("\n") |> Enum.filter(&String.starts_with?(&1, "  "))

      assert length(lines) == 3
      assert Enum.filter(lines, &(&1 =~ ids)) == lines

      private =
        [ctx.stranger.email, ctx.stranger.name, ctx.task.title, ctx.goal.title] ++
          [ctx.board.name, ctx.target.name]

      assert Enum.filter(private, &(is_binary(&1) and output =~ &1)) == []
    end
  end
end
