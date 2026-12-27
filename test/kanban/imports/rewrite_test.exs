defmodule Kanban.Imports.RewriteTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Policy
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite

  @bundle ~s({"items":[{"key":"PAY-1"}]})

  # Every key any edge reads, so a refused move is refused for its edge and
  # not for a missing value.
  defp every_change(user) do
    [
      by: user,
      bundle_json: @bundle,
      mapping_version: 0,
      draft: %{"tasks" => [%{"title" => "New"}]},
      draft_sha256: Rewrite.sha256_hex("new draft"),
      coverage: %{"keys" => ["PAY-1"]},
      send_back_note: "Split it",
      left_in_jira_reason: "Stays in Jira"
    ]
  end

  # Writes columns straight to the row, past the changesets and the state
  # machine, as only a bug or a hand-run query would.
  defp set_columns(%Rewrite{id: id}, set) do
    Rewrite
    |> where([r], r.id == ^id)
    |> Repo.update_all(set: set)
  end

  setup do
    workspace = org_workspace_fixture(organization_fixture())
    run = run_fixture(workspace, status: :imported)
    user = user_fixture()
    board = board_fixture(user)
    goal = task_fixture(column_fixture(board), %{type: :goal})

    %{run: run, board: board, goal: goal, user: user}
  end

  test "answers_note?/2 holds without a note, or for the hash of the one there is" do
    assert Rewrite.answers_note?(%Rewrite{}, nil)
    assert Rewrite.answers_note?(%Rewrite{}, Rewrite.sha256_hex("An earlier note"))

    noted = %Rewrite{send_back_note: "Split it"}
    assert Rewrite.answers_note?(noted, Rewrite.sha256_hex("Split it"))
    refute Rewrite.answers_note?(noted, nil)
    refute Rewrite.answers_note?(noted, "Split it")
  end

  describe "the transition table" do
    test "holds the five MVP statuses" do
      assert Rewrite.statuses() == [:preparing, :pending, :drafted, :signed_off, :left_in_jira]
    end

    test "has the section 4 edges up to Phase 1b, each named by a Policy action" do
      assert Rewrite.transitions() == [
               {:drafted, :drafted, :rewrite_api},
               {:drafted, :left_in_jira, :sign_off},
               {:drafted, :pending, :sign_off},
               {:drafted, :preparing, :sign_off},
               {:drafted, :signed_off, :sign_off},
               {:pending, :drafted, :rewrite_api},
               {:pending, :left_in_jira, :sign_off},
               {:pending, :preparing, :sign_off},
               {:preparing, :drafted, :import},
               {:preparing, :pending, :import}
             ]

      for {_from, _to, action} <- Rewrite.transitions(),
          do: assert(action in Policy.actions())
    end

    for final <- [:signed_off, :left_in_jira] do
      test "#{final} is final", do: assert(Rewrite.final?(unquote(final)))
    end

    test "open statuses are not final" do
      refute Enum.any?([:preparing, :pending, :drafted], &Rewrite.final?/1)
    end

    test "only a rewrite that is still preparing takes files" do
      assert Enum.filter(Rewrite.statuses(), &Rewrite.takes_files?/1) == [:preparing]
    end
  end

  describe "Queries.transition_rewrite/3" do
    test "preparing to pending", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board)
      changes = [bundle_json: @bundle, mapping_version: 3]

      assert {:ok, %Rewrite{status: :pending} = moved} =
               Queries.transition_rewrite(rewrite, :pending, changes)

      assert moved.bundle_json == @bundle
      assert moved.bundle_sha256 == Rewrite.sha256_hex(@bundle)
      assert moved.bundle_mapping_version == 3
      assert %DateTime{} = moved.bundle_ready_at

      assert Queries.transition_rewrite(rewrite, :pending, changes) == {:error, :stale}
    end

    test "the bundle hash is computed, never taken from the caller", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board)

      assert {:ok, moved} =
               Queries.transition_rewrite(rewrite, :pending,
                 bundle_json: @bundle,
                 mapping_version: 0,
                 bundle_sha256: "forged"
               )

      assert moved.bundle_sha256 == Rewrite.sha256_hex(@bundle)
    end

    test "pending to drafted", %{run: run, board: board, user: user} do
      rewrite = rewrite_fixture(run, board, status: :pending)

      assert {:ok, %Rewrite{status: :drafted} = moved} =
               Queries.transition_rewrite(rewrite, :drafted,
                 draft: %{"tasks" => [%{"title" => "Pay"}]},
                 draft_sha256: "abc123",
                 coverage: %{"keys" => ["PAY-1"]},
                 drafted_by_agent: "Claude",
                 drafted_with: "stride-rewrite 1.0",
                 signed_off_by_id: user.id,
                 status: :signed_off
               )

      assert moved.draft == %{"tasks" => [%{"title" => "Pay"}]}
      assert moved.draft_sha256 == "abc123"
      assert moved.coverage == %{"keys" => ["PAY-1"]}
      assert moved.drafted_by_agent == "Claude"
      assert moved.drafted_with == "stride-rewrite 1.0"
      assert %DateTime{} = moved.drafted_at
      assert moved.bundle_json == rewrite.bundle_json
      assert moved.signed_off_by_id == nil
      assert Repo.get!(Rewrite, rewrite.id).status == :drafted

      assert Queries.transition_rewrite(rewrite, :drafted, draft: %{}, draft_sha256: "x") ==
               {:error, :stale}
    end

    test "a new draft replaces the old one", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board, status: :drafted, drafted_by_agent: "Old")

      assert {:ok, %Rewrite{status: :drafted} = moved} =
               Queries.transition_rewrite(rewrite, :drafted,
                 draft: %{"tasks" => [%{"title" => "Second"}]},
                 draft_sha256: "second"
               )

      assert moved.draft == %{"tasks" => [%{"title" => "Second"}]}
      assert moved.draft_sha256 == "second"
      assert moved.coverage == nil
      assert moved.drafted_by_agent == nil
    end

    test "drafted to pending on send back", %{run: run, board: board, user: user} do
      rewrite = rewrite_fixture(run, board, status: :drafted)

      assert {:ok, %Rewrite{status: :pending} = moved} =
               Queries.transition_rewrite(rewrite, :pending, send_back_note: "Split the epic")

      assert moved.send_back_note == "Split the epic"
      assert moved.draft == rewrite.draft
      assert moved.draft_sha256 == rewrite.draft_sha256

      # A second reviewer still holding the drafted rewrite loses either way.
      assert Queries.transition_rewrite(rewrite, :pending, send_back_note: "Again") ==
               {:error, :stale}

      assert Queries.transition_rewrite(rewrite, :signed_off, by: user) == {:error, :stale}
      assert %Rewrite{status: :pending, signed_off_by_id: nil} = Repo.get!(Rewrite, rewrite.id)
    end

    test "preparing to pending drops the stale mark and keeps a sent-back draft", %{
      run: run,
      board: board
    } do
      rewrite =
        rewrite_fixture(run, board,
          draft: %{"tasks" => []},
          draft_sha256: "sent-back",
          coverage: %{"old" => true},
          send_back_note: "Split it",
          stale: true
        )

      assert {:ok, %Rewrite{status: :pending, stale: false} = moved} =
               Queries.transition_rewrite(rewrite, :pending,
                 bundle_json: @bundle,
                 mapping_version: 3,
                 coverage: %{"new" => true}
               )

      assert {moved.draft, moved.draft_sha256} == {rewrite.draft, "sent-back"}
      assert moved.coverage == %{"new" => true}
      assert moved.send_back_note == "Split it"
    end

    test "preparing to drafted freezes the bundle and keeps the draft", %{run: run, board: board} do
      drafted_at = ~U[2026-01-02 03:04:05Z]

      rewrite =
        rewrite_fixture(run, board,
          draft: %{"tasks" => []},
          draft_sha256: "kept",
          drafted_by_agent: "Claude",
          drafted_at: drafted_at,
          stale: true
        )

      changes = [
        bundle_json: @bundle,
        mapping_version: 3,
        coverage: %{"new" => true},
        stale: true,
        draft: %{"forged" => true}
      ]

      assert {:ok, %Rewrite{status: :drafted, stale: true} = moved} =
               Queries.transition_rewrite(rewrite, :drafted, changes)

      assert moved.bundle_json == @bundle
      assert moved.bundle_sha256 == Rewrite.sha256_hex(@bundle)
      assert moved.bundle_mapping_version == 3
      assert %DateTime{} = moved.bundle_ready_at
      assert moved.coverage == %{"new" => true}

      assert {moved.draft, moved.draft_sha256, moved.drafted_by_agent, moved.drafted_at} ==
               {rewrite.draft, "kept", "Claude", drafted_at}
    end

    test "preparing to drafted takes the caller's stale mark", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board, draft: %{}, draft_sha256: "kept", stale: true)
      changes = [bundle_json: @bundle, mapping_version: 3, coverage: %{}, stale: false]

      assert {:ok, %Rewrite{status: :drafted, stale: false}} =
               Queries.transition_rewrite(rewrite, :drafted, changes)
    end

    for {from, stale?} <- [pending: false, drafted: true] do
      test "Rebuild from #{from} keeps all it holds, the bundle too", %{run: run, board: board} do
        rewrite =
          rewrite_fixture(run, board, status: unquote(from), send_back_note: "Split it")

        assert {:ok, %Rewrite{status: :preparing} = moved} =
                 Queries.transition_rewrite(rewrite, :preparing)

        assert moved.bundle_json
        assert moved.stale == unquote(stale?)

        for field <- [
              :bundle_json,
              :bundle_sha256,
              :bundle_ready_at,
              :draft,
              :draft_sha256,
              :coverage,
              :drafted_at,
              :send_back_note
            ],
            do: assert(Map.fetch!(moved, field) == Map.fetch!(rewrite, field))

        assert Queries.transition_rewrite(rewrite, :preparing) == {:error, :stale}
      end
    end

    test "Discard deletes the draft and its note and keeps the bundle", %{run: run, board: board} do
      rewrite =
        rewrite_fixture(run, board,
          status: :drafted,
          drafted_by_agent: "Claude",
          drafted_with: "stride-rewrite 1.0",
          send_back_note: "Split it",
          stale: true
        )

      assert {:ok, %Rewrite{status: :pending, stale: false} = moved} =
               Queries.transition_rewrite(rewrite, :pending, discard_draft: true)

      for field <- [
            :draft,
            :draft_sha256,
            :coverage,
            :drafted_by_agent,
            :drafted_with,
            :drafted_at,
            :send_back_note
          ],
          do: assert(Map.fetch!(moved, field) == nil, "#{field} was kept")

      assert {moved.bundle_json, moved.bundle_sha256, moved.bundle_ready_at} ==
               {rewrite.bundle_json, rewrite.bundle_sha256, rewrite.bundle_ready_at}
    end

    for from <- [:pending, :drafted] do
      test "a draft from #{from} answers the note, so it is cleared", %{run: run, board: board} do
        rewrite =
          rewrite_fixture(run, board, status: unquote(from), send_back_note: "Split it")

        assert {:ok, %Rewrite{status: :drafted, send_back_note: nil}} =
                 Queries.transition_rewrite(rewrite, :drafted, draft: %{}, draft_sha256: "new")
      end
    end

    for {to, changes} <- [
          drafted: [draft: Macro.escape(%{}), draft_sha256: "new"],
          pending: [send_back_note: "Again"],
          left_in_jira: [left_in_jira_reason: "Stays in Jira"]
        ] do
      test "a move from drafted to #{to} drops the stale mark", %{
        run: run,
        board: board,
        user: user
      } do
        rewrite = rewrite_fixture(run, board, status: :drafted, stale: true)

        assert {:ok, %Rewrite{status: unquote(to), stale: false}} =
                 Queries.transition_rewrite(rewrite, unquote(to), [by: user] ++ unquote(changes))
      end
    end

    test "drafted to signed_off stamps the signer", %{run: run, board: board, user: user} do
      rewrite = rewrite_fixture(run, board, status: :drafted)

      assert {:ok, %Rewrite{status: :signed_off} = moved} =
               Queries.transition_rewrite(rewrite, :signed_off, by: user)

      assert moved.signed_off_by_id == user.id
      assert %DateTime{} = moved.signed_off_at
      assert moved.draft == rewrite.draft
    end

    test "two sign-offs racing: one wins", %{run: run, board: board, user: first} do
      second = user_fixture()
      rewrite = rewrite_fixture(run, board, status: :drafted)
      held_by_first = Repo.get!(Rewrite, rewrite.id)
      held_by_second = Repo.get!(Rewrite, rewrite.id)

      assert {:ok, %Rewrite{status: :signed_off}} =
               Queries.transition_rewrite(held_by_first, :signed_off, by: first)

      assert Queries.transition_rewrite(held_by_second, :signed_off, by: second) ==
               {:error, :stale}

      assert %Rewrite{status: :signed_off, signed_off_by_id: signer} =
               Repo.get!(Rewrite, rewrite.id)

      assert signer == first.id
    end

    test "a redraft makes a sign-off of the draft before it stale", %{
      run: run,
      board: board,
      user: user
    } do
      seen = rewrite_fixture(run, board, status: :drafted)

      assert {:ok, %Rewrite{status: :drafted}} =
               Queries.transition_rewrite(seen, :drafted,
                 draft: %{"tasks" => [%{"title" => "Unseen"}]},
                 draft_sha256: "unseen"
               )

      assert Queries.transition_rewrite(seen, :signed_off, by: user) == {:error, :stale}
      assert Queries.transition_rewrite(seen, :pending, send_back_note: "x") == {:error, :stale}

      assert %Rewrite{status: :drafted, draft_sha256: "unseen", signed_off_by_id: nil} =
               Repo.get!(Rewrite, seen.id)
    end

    for {from, name} <- [
          drafted: "Leave in Jira clears bundle and draft",
          pending: "Leave in Jira from pending clears the bundle"
        ] do
      test name, %{
        run: run,
        board: board,
        goal: goal,
        user: user
      } do
        rewrite =
          rewrite_fixture(run, board,
            status: unquote(from),
            goal_id: goal.id,
            epic_external_id: "10001",
            epic_external_key: "PAY-1",
            send_back_note: "Split PAY-1"
          )

        assert rewrite.bundle_json

        assert {:ok, %Rewrite{status: :left_in_jira}} =
                 Queries.transition_rewrite(rewrite, :left_in_jira,
                   by: user,
                   left_in_jira_reason: "Billing keeps this in Jira"
                 )

        left = Repo.get!(Rewrite, rewrite.id)

        assert %Rewrite{
                 bundle_json: nil,
                 bundle_sha256: nil,
                 draft: nil,
                 draft_sha256: nil,
                 coverage: nil,
                 send_back_note: nil
               } = left

        assert left.left_in_jira_reason == "Billing keeps this in Jira"
        assert left.left_in_jira_by_id == user.id
        assert %DateTime{} = left.left_in_jira_at

        assert {left.run_id, left.board_id, left.goal_id} == {run.id, board.id, goal.id}

        assert {left.group_key, left.round, left.epic_external_id, left.epic_external_key} ==
                 {rewrite.group_key, 1, "10001", "PAY-1"}
      end
    end

    test "Leave in Jira refuses a blank reason", %{run: run, board: board, user: user} do
      rewrite = rewrite_fixture(run, board, status: :drafted)

      for reason <- [nil, "", "   ", "​‍", 42] do
        assert Queries.transition_rewrite(rewrite, :left_in_jira,
                 by: user,
                 left_in_jira_reason: reason
               ) == {:error, :reason_required}
      end

      assert Queries.transition_rewrite(rewrite, :left_in_jira, by: user) ==
               {:error, :reason_required}

      assert Repo.get!(Rewrite, rewrite.id) == rewrite
    end

    test "unstorable text is refused and changes nothing", %{run: run, board: board, user: user} do
      rewrite = rewrite_fixture(run, board, status: :drafted)

      assert Queries.transition_rewrite(rewrite, :pending, send_back_note: "a\0b") ==
               {:error, :invalid_changes}

      assert Queries.transition_rewrite(rewrite, :left_in_jira,
               by: user,
               left_in_jira_reason: <<0xFF>>
             ) == {:error, :invalid_changes}

      assert Queries.transition_rewrite(rewrite, :drafted,
               draft: %{"title" => "a\0b"},
               draft_sha256: "x"
             ) == {:error, :invalid_changes}

      assert Repo.get!(Rewrite, rewrite.id) == rewrite
    end

    test "a missing required value is a bug in the caller", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board, status: :drafted)

      assert_raise KeyError, fn -> Queries.transition_rewrite(rewrite, :signed_off, []) end
      assert_raise KeyError, fn -> Queries.transition_rewrite(rewrite, :drafted, draft: %{}) end
    end

    for final <- [:signed_off, :left_in_jira] do
      test "#{final} refuses every transition", %{run: run, board: board, user: user} do
        rewrite = rewrite_fixture(run, board, status: unquote(final))

        for to <- Rewrite.statuses() do
          refute Rewrite.allowed?(unquote(final), to)
          assert Rewrite.edge(unquote(final), to) == :error

          assert Queries.transition_rewrite(rewrite, to, every_change(user)) ==
                   {:error, :invalid_transition}
        end

        assert Repo.get!(Rewrite, rewrite.id) == rewrite
      end
    end

    test "a move not in the table is refused and changes nothing", %{
      run: run,
      board: board,
      user: user
    } do
      for {from, to} <- [
            {:preparing, :preparing},
            {:preparing, :left_in_jira},
            {:preparing, :signed_off},
            {:pending, :pending},
            {:pending, :signed_off}
          ] do
        rewrite = rewrite_fixture(run, board, status: from)

        assert Queries.transition_rewrite(rewrite, to, every_change(user)) ==
                 {:error, :invalid_transition}

        assert Repo.get!(Rewrite, rewrite.id) == rewrite
      end
    end

    test "a rewrite of another run does not move", %{run: run, board: board, user: user} do
      rewrite = rewrite_fixture(run, board, status: :drafted)
      other_run = run_fixture(org_workspace_fixture(organization_fixture()))

      assert Queries.transition_rewrite(%{rewrite | run_id: other_run.id}, :signed_off, by: user) ==
               {:error, :stale}

      assert Repo.get!(Rewrite, rewrite.id).status == :drafted
    end
  end

  describe "create_changeset/2" do
    test "a new rewrite starts preparing", %{run: run, board: board, goal: goal} do
      assert {:ok, rewrite} =
               %Rewrite{run_id: run.id, board_id: board.id, goal_id: goal.id, status: :drafted}
               |> Rewrite.create_changeset(%{
                 group_key: "10001",
                 epic_external_id: "10001",
                 epic_external_key: "PAY-1",
                 status: "signed_off",
                 bundle_json: "{}"
               })
               |> Repo.insert()

      assert %Rewrite{status: :preparing, round: 1, bundle_json: nil} = rewrite
    end

    test "requires the run, board and group key" do
      changeset = Rewrite.create_changeset(%Rewrite{}, %{round: 0})

      assert %{run_id: [_], board_id: [_], group_key: [_], round: [_]} = errors_on(changeset)
    end

    test "one open rewrite per group, and a new round after sign-off", %{run: run, board: board} do
      first = rewrite_fixture(run, board, group_key: "10001")
      struct = %Rewrite{run_id: run.id, board_id: board.id}

      assert {:error, changeset} =
               struct
               |> Rewrite.create_changeset(%{group_key: "10001", round: 2})
               |> Repo.insert()

      assert %{group_key: ["has already been taken"]} = errors_on(changeset)

      set_columns(first, status: :signed_off)

      assert {:error, changeset} =
               struct
               |> Rewrite.create_changeset(%{group_key: "10001", round: 1})
               |> Repo.insert()

      assert %{group_key: ["has already been taken"]} = errors_on(changeset)

      assert {:ok, %Rewrite{round: 2}} =
               struct
               |> Rewrite.create_changeset(%{group_key: "10001", round: 2})
               |> Repo.insert()
    end
  end

  describe "left_in_jira_changeset/2" do
    test "a group left in Jira at import is created final with its reason", %{
      run: run,
      board: board,
      user: user
    } do
      now = DateTime.utc_now(:second)

      assert {:ok, rewrite} =
               %Rewrite{run_id: run.id, board_id: board.id, left_in_jira_by_id: user.id}
               |> Rewrite.left_in_jira_changeset(%{
                 group_key: "10001",
                 left_in_jira_reason: "Stays in Jira",
                 left_in_jira_at: now
               })
               |> Repo.insert()

      assert %Rewrite{status: :left_in_jira, left_in_jira_reason: "Stays in Jira"} = rewrite
      assert rewrite.left_in_jira_by_id == user.id
    end

    test "needs a reason that shows", %{run: run, board: board} do
      for reason <- [nil, "  ", "​"] do
        changeset =
          Rewrite.left_in_jira_changeset(%Rewrite{run_id: run.id, board_id: board.id}, %{
            group_key: "10001",
            left_in_jira_reason: reason,
            left_in_jira_at: DateTime.utc_now(:second)
          })

        assert %{left_in_jira_reason: [_]} = errors_on(changeset)
      end
    end
  end

  describe "the database" do
    test "refuses a left_in_jira row that keeps a bundle", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board, status: :left_in_jira)

      assert_raise Postgrex.Error, ~r/import_rewrites_left_in_jira_cleared_check/, fn ->
        set_columns(rewrite, bundle_json: "{}")
      end
    end

    test "refuses a left_in_jira row with a blank reason", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board, status: :left_in_jira)

      assert_raise Postgrex.Error, ~r/import_rewrites_left_in_jira_reason_check/, fn ->
        set_columns(rewrite, left_in_jira_reason: "  ")
      end
    end

    test "deleting the run deletes its rewrites", %{run: run, board: board} do
      rewrite = rewrite_fixture(run, board)
      Repo.delete!(run)

      refute Repo.get(Rewrite, rewrite.id)
    end

    test "deleting the goal keeps the rewrite", %{run: run, board: board, goal: goal} do
      rewrite = rewrite_fixture(run, board, goal_id: goal.id)
      Repo.delete!(goal)

      assert %Rewrite{goal_id: nil} = Repo.get!(Rewrite, rewrite.id)
    end
  end

  test "inspect hides the bundle, draft and reason", %{run: run, board: board} do
    rewrite = rewrite_fixture(run, board, status: :drafted, send_back_note: "secret note")
    inspected = inspect(rewrite)

    refute inspected =~ "items"
    refute inspected =~ "secret note"
  end
end
