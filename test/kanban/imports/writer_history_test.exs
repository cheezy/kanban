defmodule Kanban.Imports.WriterHistoryTest do
  use Kanban.DataCase, async: true

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.Board
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Planner
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Imports.Writer.Comments
  alias Kanban.Imports.Writer.History
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Tasks.TaskHistory

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, actor)

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection.id,
        created_by_id: actor.id
      })

    stage_full_items(run, items())

    %{actor: actor, run: run}
  end

  # -- the items ---------------------------------------------------------------

  # PROJ-10: a started epic with a comment and a status change, over PROJ-2.
  # PROJ-1: done, with the full changelog (a move inside Doing, two moves
  #   into In Progress, a priority change that maps to one Stride priority)
  #   and comments listed out of Jira order, one restricted and one blank.
  # PROJ-2: in progress, never moved. PROJ-3: in review. PROJ-4: done, never
  #   moved. PROJ-5: in In Development, moved into In Progress twice.
  defp items do
    [epic(), done_with_changelog()] ++ plain_items() ++ [moved_twice()]
  end

  defp epic do
    jira_epic("PROJ-10", jira_status(:in_progress),
      transitions: [jira_move(:todo, :in_progress, ~U[2026-10-01 12:00:00Z])],
      comments: [jira_comment("On the epic", ~U[2026-10-01 13:00:00Z])]
    )
  end

  defp done_with_changelog do
    jira_item("PROJ-1",
      status: jira_status(:done),
      resolved_at: ~U[2026-10-06 10:00:00Z],
      priority: %{id: "2", name: "High", rank: 2},
      transitions: changelog(),
      comments: [
        jira_comment("Second", ~U[2026-10-03 08:00:00Z]),
        jira_restricted_comment(~U[2026-10-02 12:00:00Z]),
        jira_comment("First", ~U[2026-10-02 08:00:00.654321Z]),
        jira_comment("  ​ ", ~U[2026-10-04 08:00:00Z])
      ]
    )
  end

  defp changelog do
    [
      jira_priority_change("Medium", "High", ~U[2026-10-01 10:00:00Z]),
      jira_priority_change("Low", "Lowest", ~U[2026-10-01 11:00:00Z]),
      jira_move(:todo, :in_progress, ~U[2026-10-02 10:00:00.123456Z]),
      jira_move(:in_progress, :in_development, ~U[2026-10-03 10:00:00Z]),
      jira_move(:in_development, :review, ~U[2026-10-04 10:00:00Z]),
      jira_move(:review, :in_progress, ~U[2026-10-05 10:00:00Z]),
      jira_move(:in_progress, :done, ~U[2026-10-06 10:00:00Z])
    ]
  end

  defp plain_items do
    [
      jira_item("PROJ-2", [status: jira_status(:in_progress)] ++ jira_under("PROJ-10")),
      jira_item("PROJ-3",
        status: jira_status(:review),
        transitions: [jira_move(:todo, :review, ~U[2026-10-07 10:00:00Z])]
      ),
      jira_item("PROJ-4", status: jira_status(:done), resolved_at: ~U[2026-10-08 10:00:00Z])
    ]
  end

  defp moved_twice do
    jira_item("PROJ-5",
      status: jira_status(:in_development),
      transitions: [
        jira_move(:todo, :in_development, ~U[2026-10-02 09:30:00Z]),
        jira_move(:in_development, :todo, ~U[2026-10-03 09:30:00Z]),
        jira_move(:todo, :in_progress, ~U[2026-10-04 09:30:00Z])
      ]
    )
  end

  defp content(comment), do: Comments.content(comment)

  # -- helpers -----------------------------------------------------------------

  defp by_key(board) do
    from(l in TaskLink, where: l.board_id == ^board.id, join: t in Task, on: t.id == l.task_id)
    |> select([l, t], {l.key, t})
    |> Repo.all()
    |> Map.new()
  end

  defp comments(task) do
    from(c in TaskComment, where: c.task_id == ^task.id, order_by: [c.inserted_at, c.id])
    |> Repo.all()
  end

  defp history(task) do
    from(h in TaskHistory, where: h.task_id == ^task.id, order_by: [h.inserted_at, h.id])
    |> Repo.all()
  end

  defp counts do
    Map.new(
      [Board, RunBoard, Task, TaskComment, TaskHistory, TaskLink],
      &{&1, Repo.aggregate(&1, :count)}
    )
  end

  defp write!(run, actor) do
    {:ok, summary} = Writer.write_board(run, "PROJ", actor)
    {summary, by_key(summary.board)}
  end

  defp mapped(run), do: run |> Staging.plan_items() |> then(&Planner.map_run(run, &1))

  defp source, do: %{source: :jira_cloud, site_url: "https://acme.atlassian.net"}

  # -- writing -----------------------------------------------------------------

  describe "write_board/3 comments" do
    test "Comments written with Jira times", %{run: run, actor: actor} do
      {summary, tasks} = write!(run, actor)

      assert [first, second] = comments(tasks["PROJ-1"])
      assert first.content == "Originally by Jane Doe:\n\nFirst"
      assert first.inserted_at == ~N[2026-10-02 08:00:00]
      assert second.content == "Originally by Jane Doe:\n\nSecond"
      assert second.inserted_at == ~N[2026-10-03 08:00:00]

      for comment <- [first, second] do
        assert is_nil(comment.author_user_id)
        assert comment.mentioned_user_ids == []
        assert is_nil(comment.edited_at)
      end

      # A goal keeps its comments too, and every table keeps the Jira time.
      assert [%{content: "Originally by Jane Doe:\n\nOn the epic"} = epic_comment] =
               comments(tasks["PROJ-10"])

      assert epic_comment.inserted_at == ~N[2026-10-01 13:00:00]
      assert tasks["PROJ-1"].inserted_at == ~N[2026-10-01 09:00:00]
      assert summary.comments == 3
      assert summary.shortened_comments == 0
    end

    test "Restricted comment skipped and counted", %{run: run, actor: actor} do
      {summary, tasks} = write!(run, actor)

      assert summary.skipped_comments == %{restricted: 1, empty: 1}

      times = tasks["PROJ-1"] |> comments() |> Enum.map(& &1.inserted_at)
      refute ~N[2026-10-02 12:00:00] in times
      refute ~N[2026-10-04 08:00:00] in times
    end
  end

  describe "write_board/3 claimed_at" do
    test "claimed_at from the first In Progress move", %{run: run, actor: actor} do
      {_summary, tasks} = write!(run, actor)

      assert tasks["PROJ-1"].claimed_at == ~U[2026-10-02 10:00:00Z]
      assert is_nil(tasks["PROJ-1"].claim_expires_at)

      # A move into a Review status is a move into In Progress, and a task in
      # Review is in the queue as of the import.
      review = tasks["PROJ-3"]
      assert review.claimed_at == ~U[2026-10-07 10:00:00Z]
      assert is_nil(review.claim_expires_at)
      assert DateTime.diff(DateTime.utc_now(), review.review_requested_at) < 60
    end

    test "A changelog that moves to In Progress twice keeps the first move",
         %{run: run, actor: actor} do
      {_summary, tasks} = write!(run, actor)

      assert tasks["PROJ-5"].claimed_at == ~U[2026-10-02 09:30:00Z]
      assert is_nil(tasks["PROJ-5"].claim_expires_at)
    end

    test "No claimed_at when never moved", %{run: run, actor: actor} do
      {_summary, tasks} = write!(run, actor)

      for key <- ~w(PROJ-2 PROJ-4 PROJ-10) do
        assert is_nil(tasks[key].claimed_at), key
        assert is_nil(tasks[key].claim_expires_at), key
      end

      claims = Task |> where([t], not is_nil(t.claim_expires_at)) |> Repo.aggregate(:count)
      assert claims == 0
    end
  end

  describe "write_board/3 history" do
    test "History rows with no actor", %{run: run, actor: actor} do
      {summary, tasks} = write!(run, actor)

      rows = history(tasks["PROJ-1"])

      assert Enum.map(rows, &{&1.type, &1.from_column, &1.to_column}) == [
               {:creation, nil, nil},
               {:priority_change, nil, nil},
               {:move, "Backlog", "Doing"},
               {:move, "Doing", "Review"},
               {:move, "Review", "Doing"},
               {:move, "Doing", "Done"}
             ]

      assert Enum.map(rows, & &1.inserted_at) == [
               ~N[2026-10-01 09:00:00],
               ~N[2026-10-01 10:00:00],
               ~N[2026-10-02 10:00:00],
               ~N[2026-10-04 10:00:00],
               ~N[2026-10-05 10:00:00],
               ~N[2026-10-06 10:00:00]
             ]

      assert %{from_priority: "medium", to_priority: "high"} =
               Enum.find(rows, &(&1.type == :priority_change))

      for row <- rows do
        assert is_nil(row.from_user_id)
        assert is_nil(row.to_user_id)
      end

      # Decision 20: no actor column.
      fields = TaskHistory.__schema__(:fields)
      refute Enum.any?(fields, &(&1 in [:actor, :actor_id, :user_id]))

      # A goal gets its creation but no move: its column follows its children.
      assert [%{type: :creation, inserted_at: ~N[2026-10-01 09:00:00]}] =
               history(tasks["PROJ-10"])

      assert summary.history == Repo.aggregate(TaskHistory, :count)
    end

    test "a bad history row rolls the board back", %{run: run, actor: actor} do
      {:ok, plan} = run |> mapped() |> BoardPlan.build("PROJ")

      bad = %{type: :move, at: ~U[2026-10-02 10:00:00Z]}
      bad = Map.merge(bad, %{from_column: String.duplicate("x", 256), to_column: "Doing"})

      tasks =
        Enum.map(plan.tasks, fn
          %{external_key: "PROJ-1"} = entry -> %{entry | history: entry.history ++ [bad]}
          entry -> entry
        end)

      before = counts()

      assert {:error, {:invalid_row, :history, "PROJ-1", %Ecto.Changeset{}}} =
               Writer.write_plan(run, %{plan | tasks: tasks}, source(), actor)

      assert counts() == before
    end
  end

  # -- the pure parts ----------------------------------------------------------

  describe "Comments.content/1" do
    test "shortens a comment over the cap, with a note" do
      body = String.duplicate("a", TaskComment.content_max_length())

      assert {:ok, content, true} = body |> jira_comment(nil) |> content()
      assert String.length(content) == TaskComment.content_max_length()
      assert String.starts_with?(content, "Originally by Jane Doe:\n\naaa")
      assert String.ends_with?(content, "\n\n(shortened on import, full text in Jira)")
    end

    test "shortens by codepoints, at a whole character, a comment of combining marks" do
      max = TaskComment.content_max_length()
      # Each grapheme is "e" plus a combining acute accent: two codepoints.
      body = String.duplicate("é", div(max, 2) - 10)
      assert String.length(body) < max

      assert {:ok, content, true} = body |> jira_comment(nil) |> content()
      assert content |> String.codepoints() |> length() <= max

      assert {:ok, _comment} =
               TaskComment.changeset(%TaskComment{task_id: 1}, %{content: content})
               |> Ecto.Changeset.apply_action(:insert)

      kept =
        content
        |> String.trim_leading("Originally by Jane Doe:\n\n")
        |> String.split("\n\n(")
        |> hd()

      assert kept |> String.graphemes() |> Enum.all?(&(&1 == "é"))
    end

    test "names an author it cannot show as a Jira user" do
      for author <- [nil, %{account_id: nil, name: nil, email: nil}, jira_person(" ​")] do
        assert {:ok, "Originally by a Jira user:\n\nHi", false} =
                 "Hi" |> jira_comment(nil, author: author) |> content()
      end
    end

    test "skips restricted, missing and unstorable text" do
      assert {:skip, :restricted} = nil |> jira_restricted_comment() |> content()
      assert {:skip, :restricted} = "Hi" |> jira_comment(nil, restricted?: true) |> content()
      assert {:skip, :empty} = nil |> jira_comment(nil) |> content()
      assert {:skip, :empty} = "a\0b" |> jira_comment(nil) |> content()
    end

    test "oldest_first/1 keeps Jira order between equal times and puts no time last" do
      at = ~U[2026-10-01 09:00:00Z]
      a = jira_comment("a", at)
      b = jira_comment("b", nil)
      c = jira_comment("c", at)
      d = jira_comment("d", ~U[2026-09-01 09:00:00Z])

      assert Comments.oldest_first([a, b, c, d]) == [d, a, c, b]
    end
  end

  describe "History" do
    setup do
      %{mapping: Defaults.from_items([jira_item("X-1", status: jira_status(:review))])}
    end

    test "column/3 uses the mapping, then the category, then Backlog", %{mapping: mapping} do
      move = jira_move(:in_progress, :review, ~U[2026-10-02 09:00:00Z])

      assert History.column(mapping, move, :to) == "Review"
      # No issue is in In Progress, so only the move gives its category.
      assert History.column(mapping, move, :from) == "Doing"
      assert History.column(mapping, %{move | from_category: nil}, :from) == "Backlog"

      refused = put_in(mapping.statuses["4"]["column"], "Ready")
      assert History.column(refused, move, :to) == "Review"

      # The mapping's own column wins over the status's category.
      moved = put_in(mapping.statuses["4"]["column"], "Doing")
      assert History.column(moved, move, :to) == "Doing"
    end

    test "claimed_at/2 is the first move into a status in progress, mapped or not",
         %{mapping: mapping} do
      first = ~U[2026-10-02 09:00:00.500Z]
      later = ~U[2026-10-03 09:00:00Z]
      moves = [jira_move(:todo, :in_progress, first), jira_move(:in_progress, :review, later)]

      claimed_at = fn moves ->
        "X-1" |> jira_item(transitions: moves) |> History.claimed_at(mapping)
      end

      assert claimed_at.(moves) == ~U[2026-10-02 09:00:00Z]

      # A run fetched before the changelog named categories.
      unnamed = Enum.map(moves, &%{&1 | to_category: nil})
      assert claimed_at.(unnamed) == later
      assert claimed_at.([jira_move(:todo, :done, first)]) == nil
    end

    test "events/3 skips changes with no time and fields it does not write",
         %{mapping: mapping} do
      item =
        jira_item("X-1",
          transitions: [
            jira_move(:todo, :review, nil),
            %{jira_priority_change("Low", "High", ~U[2026-10-02 09:00:00Z]) | field: "labels"}
          ]
        )

      assert History.events(item, mapping, false) == [
               %{type: :creation, at: ~U[2026-10-01 09:00:00Z]}
             ]

      assert History.claimed_at(item, mapping) == nil
    end
  end
end
