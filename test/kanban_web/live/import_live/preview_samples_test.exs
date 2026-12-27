defmodule KanbanWeb.ImportLive.PreviewSamplesTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias KanbanWeb.BoardLive.Goals
  alias KanbanWeb.BoardLive.TaskCardData
  alias KanbanWeb.ImportLive.PreviewSamples

  @resolved ~U[2026-11-02 10:00:00Z]

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, org_admin)
    connection = connection_fixture(workspace, org_admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA", "OPS"], "epics" => []}
      })

    %{
      conn: conn,
      org_admin: org_admin,
      workspace: workspace,
      connection: connection,
      run: run
    }
  end

  defp open_page(ctx) do
    conn =
      ctx.conn
      |> log_in_user(ctx.org_admin)
      |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
      |> recycle()

    {:ok, view, _html} = live(conn, ~p"/imports/#{ctx.run.id}/preview")
    render_async(view, 2_000)
    view
  end

  defp doing, do: jira_status(:in_progress)

  defp sample(column, key),
    do: "#preview-samples-STRA [data-sample-column=#{column}] [data-sample=#{key}]"

  test "Preview renders sample cards", ctx do
    stage_full_items(ctx.run, jira_board_items())
    view = open_page(ctx)

    assert has_element?(view, "#preview-samples-STRA h3", "Sample cards")
    assert has_element?(view, "#preview-samples-STRA", "Up to 12 cards")

    # Under its column's heading, the card with its identifier and title.
    for {column, key, identifier} <- [
          {"Backlog", "STRA-10", "G1"},
          {"Backlog", "STRA-13", "W2"},
          {"Doing", "STRA-11", "W1"},
          {"Review", "STRA-30", "W4"},
          {"Done", "STRA-20", "G2"},
          {"Done", "STRA-21", "D1"}
        ] do
      assert has_element?(view, "#preview-samples-STRA-#{column}", column)
      assert has_element?(view, "#{sample(column, key)} article", "Issue #{key}")
      assert has_element?(view, "#{sample(column, key)} article .ident", identifier)

      assert has_element?(
               view,
               "#{sample(column, key)} [data-imported-from-line] " <>
                 "a[href='https://acme.atlassian.net/browse/#{key}'][rel='noopener noreferrer']",
               key
             )
    end

    assert has_element?(view, "#{sample("Backlog", "STRA-13")} [aria-label=Blocked]")
    assert has_element?(view, "#{sample("Backlog", "STRA-13")} [data-label-chip]", "Backend")
    assert has_element?(view, "#{sample("Backlog", "STRA-13")} [data-goal-chip]", "G1")

    # The other board has its own, with a single task.
    assert has_element?(view, "#preview-samples-OPS [data-sample=OPS-3]", "Issue OPS-3")
  end

  test "a card has nothing to press, a goal waiting in Backlog included", ctx do
    stage_full_items(ctx.run, jira_board_items())
    view = open_page(ctx)

    assert has_element?(view, "#{sample("Backlog", "STRA-10")} article", "GOAL")
    refute has_element?(view, "[data-sample] button")
    refute has_element?(view, "[data-sample] [phx-click]")
  end

  test "a board with nothing written shows no samples", ctx do
    stage_full_items(ctx.run, [
      jira_epic("STRA-1", jira_status(:todo)),
      jira_item("STRA-2", jira_under("STRA-1"))
    ])

    view = open_page(ctx)
    assert has_element?(view, "#preview-board-STRA")
    refute has_element?(view, ".board-samples")
  end

  test "Jira text is shown escaped", ctx do
    title = ~s|<img src=x onerror="alert(1)"> & <b>bold</b>|
    label = "<script>alert(2)</script>"

    stage_full_items(ctx.run, [
      jira_epic("STRA-1", doing(), title: title),
      jira_item(
        "STRA-2",
        [status: doing(), title: title, labels: [label]] ++ jira_under("STRA-1")
      )
    ])

    view = open_page(ctx)

    # As text in the card, in the goal chip and in the label.
    assert has_element?(view, "#{sample("Doing", "STRA-1")} article", title)
    assert has_element?(view, "#{sample("Doing", "STRA-2")} article", title)
    assert has_element?(view, "#{sample("Doing", "STRA-2")} [data-goal-chip]", title)
    assert has_element?(view, "#{sample("Doing", "STRA-2")} [data-label-chip]", "alert(2)")

    refute has_element?(view, "[data-sample] img")
    refute has_element?(view, "[data-sample] b")
    refute has_element?(view, "[data-sample] script")
  end

  test "a title that looks like it holds a credential is not shown", ctx do
    # Built at run time so no literal token is in the source.
    token = "ghp_" <> String.duplicate("d", 24)
    stage_full_items(ctx.run, [jira_item("STRA-1", status: doing(), title: "Use #{token}")])
    view = open_page(ctx)

    assert has_element?(view, "#{sample("Doing", "STRA-1")} article", "Title hidden")
    refute render(view) =~ token
  end

  test "the key is not a link when the site is unknown or not a Jira Cloud site", ctx do
    stage_full_items(ctx.run, [jira_item("STRA-1", status: doing())])
    line = "#{sample("Doing", "STRA-1")} [data-imported-from-line]"

    from(c in Kanban.Imports.Connection, where: c.id == ^ctx.connection.id)
    |> Repo.update_all(set: [site_url: "javascript:alert(1)//.atlassian.net"])

    view = open_page(ctx)
    assert has_element?(view, "#{line} span[data-imported-from-key]", "STRA-1")
    refute has_element?(view, "[data-sample] a")

    Repo.delete!(ctx.connection)
    view = open_page(ctx)
    assert has_element?(view, "#{line} span[data-imported-from-key]", "STRA-1")
    refute has_element?(view, "[data-sample] a")
  end

  test "an archived sample says that the board will not show it", ctx do
    run =
      ctx.run
      |> Ecto.Changeset.change(scope: %{"projects" => ["STRA"], "closed_work" => "all"})
      |> Repo.update!()

    closed = [status: jira_status(:done), resolved_at: @resolved]

    stage_full_items(run, [
      jira_item("STRA-1", [resolution: "Won't Do"] ++ closed),
      jira_item("STRA-2", [source_type: "Bug"] ++ closed)
    ])

    view = open_page(ctx)
    assert has_element?(view, "#{sample("Done", "STRA-1")} [data-sample-archived]", "archives")
    refute has_element?(view, "#{sample("Done", "STRA-2")} [data-sample-archived]")
  end

  test "the page says how many of a board's tasks and goals it will not show", ctx do
    run =
      ctx.run
      |> Ecto.Changeset.change(scope: %{"projects" => ["STRA"], "closed_work" => "all"})
      |> Repo.update!()

    closed = [status: jira_status(:done), resolved_at: @resolved]

    # A live task is the sample, so no card tells about the archived one.
    stage_full_items(run, [
      jira_item("STRA-1", [resolution: "Won't Do"] ++ closed),
      jira_item("STRA-2", closed),
      jira_item("OPS-1", closed)
    ])

    view = open_page(ctx)
    assert has_element?(view, "#preview-board-STRA .board-tasks", "2 tasks")
    assert has_element?(view, "#preview-board-STRA .board-archived", "1 of these is archived")
    refute has_element?(view, "[data-sample-archived]")
    refute has_element?(view, "#preview-board-OPS .board-archived")
  end

  test "a task whose goal is on another board says which", ctx do
    under = [status: doing()] ++ jira_under("OPS-1")

    stage_full_items(ctx.run, [
      jira_epic("OPS-1", doing()),
      jira_item("OPS-2", under),
      jira_item("OPS-3", under),
      jira_item("STRA-1", under)
    ])

    view = open_page(ctx)
    note = "#{sample("Doing", "STRA-1")} [data-sample-goal-elsewhere]"
    assert has_element?(view, note, "Its epic OPS-1 becomes a goal on the board OPS")
    refute has_element?(view, "#preview-samples-OPS [data-sample-goal-elsewhere]")
  end

  test "a label that looks like it holds a credential is not shown, and is warned about", ctx do
    token = "ghp_" <> String.duplicate("d", 24)
    stage_full_items(ctx.run, [jira_item("STRA-1", status: doing(), labels: [token])])
    view = open_page(ctx)

    card = sample("Doing", "STRA-1")
    assert has_element?(view, "#{card} [data-label-chip][title='Label hidden']", "Label hidden")

    assert has_element?(
             view,
             "#preview-board-STRA .board-credentials li",
             "STRA-1: a label looks like it holds a credential."
           )

    refute render(view) =~ token
  end

  # What a card reads, of the map TaskCardData makes; not the description,
  # which a sample leaves out.
  @shown ~w(identifier title type priority status needs_review review_status promoted children
            deps_count key_files_count acceptance_count files_changed_count cycle_time claimed_by completed_by criteria_checked issues_found reviewer_skipped?)a

  test "the sample cards are the cards of the tasks Import writes", ctx do
    moved = jira_move(:todo, :in_progress, ~U[2026-11-02 07:30:00Z])
    done = [status: jira_status(:done), resolved_at: @resolved, transitions: [moved]]

    # A finished story with a claim time, beside the blocked, labelled and
    # dependent tasks and the goals placed by their children.
    stage_full_items(ctx.run, jira_board_items() ++ [jira_item("STRA-50", done)])

    staged = Staging.plan_items(ctx.run)
    samples = Enum.find(Planner.plan(ctx.run, staged).boards, &(&1.project == "STRA")).samples

    {:ok, %{board: board}} = Writer.write_board(ctx.run, "STRA", ctx.org_admin)
    written = written_cards(board)

    assert length(samples) == 7

    for sample <- samples do
      card = PreviewSamples.card(sample)
      {column, on_board} = Map.fetch!(written, sample.key)

      assert {sample.key, sample.column} == {sample.key, column}
      assert {sample.key, shown(card)} == {sample.key, shown(on_board)}
    end

    # The comparison covers the fields that take work to get right.
    cards = Map.new(samples, &{&1.key, PreviewSamples.card(&1)})
    assert cards["STRA-13"].status == :blocked
    assert cards["STRA-13"].deps_count == 1
    assert cards["STRA-13"].goal.identifier == "G1"
    assert cards["STRA-10"].children.total == 3
    assert cards["STRA-50"].cycle_time == "2h 30m"
  end

  # Every task of `board`, by its Jira key, as {column name, card map}.
  defp written_cards(board) do
    tasks = keyed_tasks(board)
    by_column = tasks |> Enum.map(&elem(&1, 1)) |> Enum.group_by(& &1.column_id)
    progress = Goals.compute_goal_progress(by_column, board.id)
    goals = Goals.compute_goals_by_id(by_column)
    Map.new(tasks, fn {key, task} -> {key, on_board(task, progress, goals)} end)
  end

  defp on_board(task, progress, goals),
    do: {task.column.name, TaskCardData.task_card_data(task, MapSet.new(), progress, goals)}

  defp keyed_tasks(board) do
    from(t in Task,
      join: c in assoc(t, :column),
      join: l in TaskLink,
      on: l.task_id == t.id,
      where: c.board_id == ^board.id,
      select: {l.key, t},
      preload: [:labels, :assigned_to, column: c]
    )
    |> Repo.all()
  end

  defp shown(card) do
    card
    |> Map.take(@shown)
    |> Map.merge(%{
      labels: Enum.map(card.labels, &{&1.name, to_string(&1.color)}),
      goal: card.goal && Map.take(card.goal, [:identifier, :short])
    })
  end
end
