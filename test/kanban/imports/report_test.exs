defmodule Kanban.Imports.ReportTest do
  # Feature flags are global state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Report
  alias Kanban.Imports.Rewrite
  alias Kanban.Organizations

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    board = board_fixture(admin, %{name: "PAY (from Jira)"})

    %{admin: admin, member: member, workspace: workspace, board: board}
  end

  # The run page's scope: the user with the destination workspace.
  defp page_scope(ctx, user \\ nil) do
    (user || ctx.admin)
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user || ctx.admin))
    |> Scope.put_workspace(ctx.workspace)
  end

  defp demote(ctx) do
    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.admin, :member)
  end

  defp board_entry(key, status, board_id \\ nil, error \\ nil),
    do: %{"key" => key, "status" => status, "board_id" => board_id, "error" => error}

  defp left_option(by_id, reason, at),
    do: %{"reason" => reason, "by_id" => by_id, "at" => DateTime.to_iso8601(at)}

  defp link_imported(ctx, run, key),
    do: task_link_fixture(ctx.board, nil, %{run_id: run.id, key: key, external_id: "id-" <> key})

  defp pending_bundle(held_out) do
    json = Jason.encode!(%{"items" => [], "held_out" => held_out})
    %{bundle_json: json, bundle_sha256: Rewrite.sha256_hex(json)}
  end

  defp outcomes(report), do: Map.new(report.issues, &{&1.key, &1.outcome})

  # A run touching every outcome but `:writing`: PAY written, OPS failed,
  # ENG's no-epic group left in Jira on the Rewrite or import page.
  defp full_run(ctx) do
    left_at = DateTime.utc_now(:second)

    run =
      run_fixture(ctx.workspace, %{
        status: :imported,
        created_by_id: ctx.admin.id,
        progress: %{
          "boards" => [
            board_entry("PAY", "written", ctx.board.id),
            board_entry("OPS", "failed", nil, "invalid_row")
          ]
        },
        options: %{
          "left_in_jira" => %{"no_epic:ENG" => left_option(ctx.admin.id, "Ops keeps it", left_at)}
        }
      })

    stage_items(run, [
      %{key: "PAY-1", status_category: "in_progress"},
      %{key: "PAY-2", status_category: "in_progress"},
      %{key: "PAY-10", kind: "epic", title: "Billing"},
      %{key: "PAY-11", epic_key: "PAY-10", parent_key: "PAY-10"},
      %{key: "PAY-12", epic_key: "PAY-10", parent_key: "PAY-10"},
      %{key: "PAY-13", epic_key: "PAY-10", parent_key: "PAY-10"},
      %{key: "PAY-20", kind: "epic", title: "Refunds"},
      %{key: "PAY-21", epic_key: "PAY-20", parent_key: "PAY-20"},
      %{key: "PAY-30", kind: "epic", title: "Vendor"},
      %{key: "PAY-31", epic_key: "PAY-30", parent_key: "PAY-30"},
      %{key: "OPS-1", status_category: "in_progress"},
      %{key: "OPS-2"},
      %{key: "ENG-1"}
    ])

    link_imported(ctx, run, "PAY-1")

    signed =
      rewrite_fixture(run, ctx.board, %{
        status: :signed_off,
        group_key: "PAY-10",
        coverage: %{
          "review" => %{
            "dropped" => [
              %{"key" => "PAY-11", "id" => nil, "reason" => "Duplicate"},
              %{"key" => "PAY-12", "id" => nil, "reason" => "Obsolete"},
              %{"key" => "PAY-10", "id" => "description:1", "reason" => "One paragraph"}
            ]
          },
          "report" => %{
            "dropped" => [%{"key" => "PAY-13", "id" => nil, "reason" => "Merged into PAY-12"}]
          }
        }
      })

    task = task_fixture(column_fixture(ctx.board))
    source_link_fixture(signed, task, %{external_id: "id-PAY-10", external_key: "PAY-10"})
    source_link_fixture(signed, task, %{external_id: "id-PAY-11", external_key: "PAY-11"})

    rewrite_fixture(
      run,
      ctx.board,
      Map.merge(%{status: :pending, group_key: "PAY-20"}, pending_bundle(["PAY-21"]))
    )

    rewrite_fixture(run, ctx.board, %{
      status: :left_in_jira,
      group_key: "PAY-30",
      left_in_jira_reason: "Vendor owns it",
      left_in_jira_by_id: ctx.admin.id,
      left_in_jira_at: left_at
    })

    %{run: run, left_at: left_at}
  end

  describe "build/1" do
    test "puts each staged key in exactly one outcome", ctx do
      %{run: run} = full_run(ctx)
      report = Report.build(run)

      keys = Enum.map(report.issues, & &1.key)
      assert Enum.sort(keys) == keys |> Enum.uniq() |> Enum.sort()
      assert length(keys) == 13
      assert report.total == 13
      assert report.staged?
      assert report.counts |> Map.values() |> Enum.sum() == report.total
      assert Map.keys(report.counts) |> Enum.sort() == Enum.sort(Report.outcomes())

      assert outcomes(report) == %{
               "PAY-1" => :imported,
               "PAY-2" => :not_written,
               # Cited by a written task and also dropped: rewritten wins.
               "PAY-10" => :rewritten,
               "PAY-11" => :rewritten,
               "PAY-12" => :dropped,
               "PAY-13" => :dropped,
               "PAY-20" => :awaiting_review,
               "PAY-21" => :held_out,
               "PAY-30" => :left_in_jira,
               "PAY-31" => :left_in_jira,
               "OPS-1" => :failed,
               "OPS-2" => :failed,
               "ENG-1" => :left_in_jira
             }

      assert report.counts.imported == 1
      assert report.counts.writing == 0
      assert report.not_written == ["PAY-2"]
      assert report.held_out == [%{key: "PAY-21", group: "PAY-20"}]

      assert Enum.sort_by(report.dropped, & &1.key) == [
               %{key: "PAY-12", group: "PAY-10", reason: "Obsolete", by: :person},
               %{key: "PAY-13", group: "PAY-10", reason: "Merged into PAY-12", by: :agent}
             ]
    end

    test "a restricted issue kept from the agent is listed once, whatever its group came to",
         ctx do
      %{run: run} = full_run(ctx)
      refute Report.build(run).restricted?
      assert Report.build(run).restricted_not_sent == []

      stage_items(run, [
        %{key: "PAY-3", restricted: true},
        %{key: "PAY-14", epic_key: "PAY-10", parent_key: "PAY-10", restricted: true},
        %{key: "OPS-3", restricted: true},
        %{key: "ENG-2", restricted: true},
        %{key: "PAY-4", status_category: "in_progress", restricted: true}
      ])

      report = Report.build(%{run | scope: %{"restricted" => true}})

      assert report.restricted?
      assert Enum.sort(report.restricted_not_sent) == ~w(ENG-2 OPS-3 PAY-14 PAY-3)
      assert report.counts.restricted_not_sent == 4
      assert report.counts |> Map.values() |> Enum.sum() == report.total
      # One that started is imported like any other.
      assert outcomes(report)["PAY-4"] == :not_written
      assert report.not_written == ["PAY-2", "PAY-4"]
    end

    test "Left in Jira rows show the reason, who and when", ctx do
      %{run: run, left_at: left_at} = full_run(ctx)
      report = Report.build(run)
      name = Paths.user_names([ctx.admin.id])[ctx.admin.id]

      # In split order: by project, then each project's epics.
      assert [eng, vendor] = report.left_in_jira

      assert %{
               group_key: "PAY-30",
               epic_key: "PAY-30",
               epic_title: "Vendor",
               project: "PAY",
               keys: ["PAY-30", "PAY-31"],
               reason: "Vendor owns it",
               by_id: by_id,
               by_name: ^name,
               at: ^left_at
             } = vendor

      assert by_id == ctx.admin.id

      assert %{
               group_key: "no_epic:ENG",
               epic_key: nil,
               project: "ENG",
               keys: ["ENG-1"],
               reason: "Ops keeps it",
               by_name: ^name,
               at: ^left_at
             } = eng
    end

    test "lists the boards with their names and each failed board with its issues", ctx do
      %{run: run} = full_run(ctx)
      report = Report.build(run)

      assert [
               %{key: "PAY", status: :written, board_id: board_id, board_name: "PAY (from Jira)"},
               %{key: "OPS", status: :failed, board_name: nil}
             ] = report.boards

      assert board_id == ctx.board.id
      assert report.failures == [%{board: "OPS", error: "invalid_row", keys: ["OPS-1", "OPS-2"]}]
    end

    test "work left in Jira on a board that failed stays left in Jira", ctx do
      run =
        run_fixture(ctx.workspace, %{
          status: :imported,
          progress: %{"boards" => [board_entry("OPS", "failed", nil, "not_allowed")]},
          options: %{
            "left_in_jira" => %{
              "no_epic:OPS" => left_option(ctx.admin.id, "Later", DateTime.utc_now(:second))
            }
          }
        })

      stage_items(run, [%{key: "OPS-1", status_category: "done"}, %{key: "OPS-2"}])
      report = Report.build(run)

      assert outcomes(report) == %{"OPS-1" => :failed, "OPS-2" => :left_in_jira}
      assert report.failures == [%{board: "OPS", error: "not_allowed", keys: ["OPS-1"]}]
    end

    test "a Leave in Jira whose row has nothing left to leave is not reported", ctx do
      later = left_option(ctx.admin.id, "Later", DateTime.utc_now(:second))

      run =
        run_fixture(ctx.workspace, %{
          status: :imported,
          scope: %{"restricted" => true},
          options: %{"left_in_jira" => %{"PAY-1" => later, "PAY-3" => later, "PAY-9" => later}}
        })

      # PAY-1 has started since, all of PAY-3 is held, and PAY-9 is not staged.
      stage_items(run, [
        %{key: "PAY-1", kind: "epic", status_category: "in_progress"},
        %{key: "PAY-2", epic_key: "PAY-1", status_category: "in_progress"},
        %{key: "PAY-3", kind: "epic", restricted: true}
      ])

      report = Report.build(run)
      assert Enum.map(report.left_in_jira, & &1.group_key) == ["PAY-9"]
      assert report.restricted_not_sent == ["PAY-3"]
    end

    test "a key whose board is still being written is writing", ctx do
      run =
        run_fixture(ctx.workspace, %{
          status: :importing,
          progress: %{"boards" => [board_entry("PAY", "pending")]}
        })

      stage_items(run, [%{key: "PAY-1", status_category: "in_progress"}, %{key: "PAY-2"}])
      report = Report.build(run)

      assert outcomes(report) == %{"PAY-1" => :writing, "PAY-2" => :writing}
      assert report.counts.writing == 2
    end

    # An epic of PAY whose started children are in OPS: they and its goal are
    # written to OPS's board. PAY's own issue is on PAY's.
    defp spanning_run(ctx) do
      run = run_fixture(ctx.workspace, %{status: :importing})

      stage_items(run, [
        %{key: "PAY-10", kind: "epic", status_category: "in_progress"},
        %{key: "OPS-1", epic_key: "PAY-10", parent_key: "PAY-10", status_category: "in_progress"},
        %{key: "PAY-1", status_category: "in_progress"}
      ])

      link_imported(ctx, run, "PAY-1")
      run
    end

    defp with_ops_board(run, ctx, entry) do
      boards = [board_entry("PAY", "written", ctx.board.id), entry]
      run |> Ecto.Changeset.change(progress: %{"boards" => boards}) |> Repo.update!()
    end

    test "an issue imported to another project's board follows that board", ctx do
      deleted = board_fixture(ctx.admin, %{name: "OPS (from Jira)"})
      Repo.delete!(deleted)
      run = spanning_run(ctx)

      for {entry, outcome} <- [
            {board_entry("OPS", "pending"), :writing},
            {board_entry("OPS", "failed", nil, "invalid_row"), :failed},
            {board_entry("OPS", "written", deleted.id), :board_deleted}
          ] do
        report = run |> with_ops_board(ctx, entry) |> Report.build()

        assert outcomes(report) == %{
                 "PAY-10" => outcome,
                 "OPS-1" => outcome,
                 "PAY-1" => :imported
               }

        assert report.not_written == []
      end
    end

    test "a failed board lists the issues of another project's epic it was to have", ctx do
      entry = board_entry("OPS", "failed", nil, "invalid_row")
      report = ctx |> spanning_run() |> with_ops_board(ctx, entry) |> Report.build()

      assert [%{board: "OPS", keys: keys}] = report.failures
      assert Enum.sort(keys) == ["OPS-1", "PAY-10"]
    end

    test "an epic's board is the one most of its children are on, its own on a tie", ctx do
      run =
        run_fixture(ctx.workspace, %{
          status: :importing,
          progress: %{
            "boards" => [board_entry("PAY", "pending"), board_entry("OPS", "failed", nil, "x")]
          }
        })

      child = fn key, epic ->
        %{key: key, epic_key: epic, parent_key: epic, status_category: "in_progress"}
      end

      stage_items(run, [
        %{key: "PAY-10", kind: "epic", status_category: "in_progress"},
        child.("PAY-11", "PAY-10"),
        child.("OPS-1", "PAY-10"),
        %{key: "PAY-20", kind: "epic", status_category: "in_progress"},
        child.("PAY-21", "PAY-20"),
        child.("OPS-2", "PAY-20"),
        child.("OPS-3", "PAY-20")
      ])

      outcomes = run |> Report.build() |> outcomes()
      assert {outcomes["PAY-10"], outcomes["PAY-20"]} == {:writing, :failed}
    end

    # A mapping saved after Import would move these keys to another list. The
    # database can hold it, though no page does it yet.
    test "what was done with an issue wins over where the mapping places it now", ctx do
      run =
        run_fixture(ctx.workspace, %{
          status: :imported,
          progress: %{"boards" => [board_entry("PAY", "written", ctx.board.id)]}
        })

      started = %{status_category: "in_progress"}

      stage_items(run, [
        # Now imported directly, each once in a rewrite.
        Map.merge(%{key: "PAY-10", kind: "epic"}, started),
        Map.merge(%{key: "PAY-11", epic_key: "PAY-10", parent_key: "PAY-10"}, started),
        Map.merge(%{key: "PAY-12", epic_key: "PAY-10", parent_key: "PAY-10"}, started),
        Map.merge(%{key: "PAY-20", kind: "epic"}, started),
        Map.merge(%{key: "PAY-21", epic_key: "PAY-20", parent_key: "PAY-20"}, started),
        Map.merge(%{key: "PAY-22", epic_key: "PAY-20", parent_key: "PAY-20"}, started),
        # Now to be rewritten, once imported; and restricted ones once sent.
        %{key: "PAY-30", kind: "epic"},
        %{key: "PAY-40", kind: "epic", restricted: true},
        %{key: "PAY-41", epic_key: "PAY-40", parent_key: "PAY-40", restricted: true},
        %{key: "PAY-42", epic_key: "PAY-40", parent_key: "PAY-40", restricted: true}
      ])

      signed =
        rewrite_fixture(run, ctx.board, %{
          status: :signed_off,
          group_key: "PAY-10",
          coverage: %{
            "review" => %{"dropped" => [%{"key" => "PAY-11", "id" => nil, "reason" => "Dup"}]}
          }
        })

      task = task_fixture(column_fixture(ctx.board))
      source_link_fixture(signed, task, %{external_id: "id-PAY-10", external_key: "PAY-10"})

      json =
        Jason.encode!(%{"items" => [%{"key" => "PAY-20"}, "odd"], "held_out" => ["PAY-21", 1]})

      # Built again, which keeps the bundle there was until it is ready.
      rewrite_fixture(run, ctx.board, %{
        status: :preparing,
        group_key: "PAY-20",
        bundle_json: json
      })

      rewrite_fixture(run, ctx.board, %{status: :left_in_jira, group_key: "PAY-30"})
      sent = Jason.encode!(%{"items" => [%{"key" => "PAY-41"}]})

      rewrite_fixture(run, ctx.board, %{
        status: :pending,
        group_key: "PAY-40",
        bundle_json: sent
      })

      for key <- ["PAY-30", "PAY-40"], do: link_imported(ctx, run, key)

      assert outcomes(Report.build(run)) == %{
               "PAY-10" => :rewritten,
               "PAY-11" => :dropped,
               "PAY-12" => :not_written,
               "PAY-20" => :awaiting_review,
               "PAY-21" => :held_out,
               "PAY-22" => :not_written,
               "PAY-30" => :imported,
               "PAY-40" => :imported,
               "PAY-41" => :awaiting_review,
               "PAY-42" => :restricted_not_sent
             }
    end

    # Its links, and the rewrites on it, are gone with the board, and a task
    # moved to another board before then is still there.
    test "the issues of a board deleted since are not called unwritten", ctx do
      %{run: run} = full_run(ctx)
      staged = outcomes(Report.build(run))
      assert {:ok, _board} = Boards.delete_board(ctx.board, ctx.admin)
      report = Report.build(run)

      for {key, before} <- staged do
        expected = if String.starts_with?(key, "PAY-"), do: :board_deleted, else: before
        assert {key, outcomes(report)[key]} == {key, expected}
      end

      assert report.counts.board_deleted == 10
      assert report.not_written == []
    end

    test "an open rewrite's marks are not final, and a preparing one is awaiting review", ctx do
      run = run_fixture(ctx.workspace, %{status: :imported})

      stage_items(run, [
        %{key: "PAY-10", kind: "epic"},
        %{key: "PAY-11", epic_key: "PAY-10", parent_key: "PAY-10"},
        %{key: "PAY-20", kind: "epic"}
      ])

      rewrite_fixture(run, ctx.board, %{
        status: :drafted,
        group_key: "PAY-10",
        coverage: %{
          "review" => %{"dropped" => [%{"key" => "PAY-11", "id" => nil, "reason" => "Dup"}]}
        }
      })

      rewrite_fixture(run, ctx.board, %{status: :preparing, group_key: "PAY-20"})

      assert outcomes(Report.build(run)) == %{
               "PAY-10" => :awaiting_review,
               "PAY-11" => :awaiting_review,
               "PAY-20" => :awaiting_review
             }
    end

    test "the latest round of a group's rewrite decides", ctx do
      run = run_fixture(ctx.workspace, %{status: :imported})
      stage_items(run, [%{key: "PAY-10", kind: "epic"}])

      rewrite_fixture(run, ctx.board, %{status: :left_in_jira, group_key: "PAY-10", round: 1})
      rewrite_fixture(run, ctx.board, %{status: :preparing, group_key: "PAY-10", round: 2})

      assert outcomes(Report.build(run)) == %{"PAY-10" => :awaiting_review}
    end

    test "with nothing staged it still lists the boards, failures and work left in Jira", ctx do
      run =
        run_fixture(ctx.workspace, %{
          status: :failed,
          progress: %{"boards" => [board_entry("OPS", "failed", nil, "invalid_row")]},
          options: %{
            "left_in_jira" => %{
              "STRA-1" => left_option(ctx.admin.id, "Kept", DateTime.utc_now(:second))
            }
          }
        })

      report = Report.build(run)

      refute report.staged?
      assert report.total == 0
      assert report.issues == []
      assert Enum.all?(report.counts, fn {_outcome, count} -> count == 0 end)
      assert report.failures == [%{board: "OPS", error: "invalid_row", keys: []}]

      assert [%{group_key: "STRA-1", epic_key: "STRA-1", project: "STRA", keys: []}] =
               report.left_in_jira

      assert report.unmatched_people == []
    end

    test "lists the people who match no Stride user, by name only", ctx do
      run = run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.admin.id})

      stage_full_items(run, [
        jira_item("PAY-1",
          assignee: %{account_id: "acc-ana", name: "Ana Lima", email: "ana@jira.example"},
          comments: [jira_comment("Looks good", ~U[2026-10-02 09:00:00Z])]
        ),
        jira_item("PAY-2",
          assignee: %{account_id: "acc-admin", name: "Admin", email: ctx.admin.email},
          reporter: %{account_id: "acc-ana", name: "Ana Lima", email: "ana@jira.example"}
        )
      ])

      report = Report.build(run)

      assert report.unmatched_people == [
               %{name: "Ana Lima", roles: [:assignee, :reporter], issues: 2},
               %{name: "Jane Doe", roles: [:commenter], issues: 1}
             ]

      dump = inspect(report, limit: :infinity)
      refute dump =~ "ana@jira.example"
      refute dump =~ "acc-ana"
      refute dump =~ ctx.admin.email
    end

    test "lists no one when every person is matched", ctx do
      run = run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.admin.id})

      stage_full_items(run, [
        jira_item("PAY-1",
          assignee: %{account_id: "acc-admin", name: "A", email: ctx.admin.email}
        ),
        jira_item("PAY-2")
      ])

      assert Report.build(run).unmatched_people == []
    end
  end

  describe "run_report/2" do
    test "returns the report to an org-admin", ctx do
      %{run: run} = full_run(ctx)

      assert {:ok, %{run_id: run_id, total: 13}} =
               ctx |> page_scope() |> Imports.run_report(run.id)

      assert run_id == run.id
    end

    test "a member cannot read the report", ctx do
      %{run: run} = full_run(ctx)

      assert ctx |> page_scope(ctx.member) |> Imports.run_report(run.id) == {:error, :not_found}
    end

    test "an org-admin demoted since cannot read the report", ctx do
      %{run: run} = full_run(ctx)
      demote(ctx)

      assert ctx |> page_scope() |> Imports.run_report(run.id) == {:error, :not_found}
    end

    test "another workspace's run is not found", ctx do
      other = org_workspace_fixture(organization_fixture())
      run = run_fixture(other, %{status: :imported})

      assert ctx |> page_scope() |> Imports.run_report(run.id) == {:error, :not_found}
    end
  end
end
