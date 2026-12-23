defmodule Kanban.Tasks.CompletionAnnouncementTest do
  @moduledoc """
  The rule itself. What followers receive is in
  `Kanban.AgentActivityFollowNotificationsTest`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AgentWorkflowHelpers

  alias Kanban.Columns.Column
  alias Kanban.Tasks.CompletionAnnouncement
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Export.Serializer

  @reported ~U[2026-12-23 10:00:00.500000Z]
  @later ~U[2026-12-23 10:00:01Z]

  # A completion announced and still waiting for its review.
  defp waiting(fields \\ []) do
    struct!(
      %Task{
        column: %Column{name: "Review"},
        claimed_at: ~U[2026-12-23 09:00:00Z],
        returned_to_doing_at: ~U[2026-12-23 09:30:00.000000Z],
        review_requested_at: ~U[2026-12-23 10:00:00Z],
        completion_reported_at: @reported,
        completion_announced_at: @reported
      },
      fields
    )
  end

  defp announced?(fields),
    do: fields |> waiting() |> CompletionAnnouncement.completion_announced?()

  describe "completion_announced?/1" do
    test "completion_announced? is false with no stamp and true for a stamp newer than every later event" do
      refute announced?(completion_announced_at: nil)
      assert announced?([])
      assert announced?(review_status: :pending)
      assert announced?(claimed_at: nil, returned_to_doing_at: nil)
    end

    test "completion_announced? is false once a verdict, a return to Doing or a new claim is newer than the stamp" do
      for verdict <- [:approved, :changes_requested, :rejected] do
        refute announced?(review_status: verdict)
      end

      refute announced?(returned_to_doing_at: ~U[2026-12-23 10:00:00.500001Z])
      refute announced?(claimed_at: @later)
    end

    test "is false after a move back into Review, or outside it" do
      refute announced?(review_requested_at: @later)
      refute announced?(column: %Column{name: "Doing"})
    end

    test "is false once the task is assigned to someone else" do
      assert announced?(assigned_to_id: 1, completed_by_id: 1)
      refute announced?(assigned_to_id: 2, completed_by_id: 1)
    end

    test "stays true when a correction asked for another review" do
      assert announced?(
               review_requested_at: @later,
               completion_reported_at: ~U[2026-12-23 10:00:01.200000Z]
             )
    end
  end

  describe "taken_up_since_completion?/1" do
    test "is true only for a claim, a return or an entry into Review after the report" do
      refute CompletionAnnouncement.taken_up_since_completion?(waiting())

      for field <- [:claimed_at, :returned_to_doing_at, :review_requested_at] do
        assert [{field, @later}]
               |> waiting()
               |> CompletionAnnouncement.taken_up_since_completion?()
      end
    end
  end

  describe "with a stored task" do
    setup :setup_board

    setup ctx do
      %{task: ctx.review |> create_open_task(ctx.user) |> Repo.preload(:column)}
    end

    test "stamp/1 returns the time it stored, and nil once there is one", ctx do
      assert %DateTime{} = stamped = CompletionAnnouncement.stamp(ctx.task)
      assert Repo.reload!(ctx.task).completion_announced_at == stamped

      assert CompletionAnnouncement.stamp(ctx.task) == nil
      assert Repo.reload!(ctx.task).completion_announced_at == stamped
    end

    test "stamp/1 leaves other tasks alone and returns nil for a deleted one", ctx do
      other = create_open_task(ctx.review, ctx.user)
      assert CompletionAnnouncement.stamp(ctx.task)
      assert Repo.reload!(other).completion_announced_at == nil

      Repo.delete!(other)
      assert CompletionAnnouncement.stamp(other) == nil
    end

    test "announced_under_lock?/1 reads the stored row, not the task it is given", ctx do
      refute CompletionAnnouncement.announced_under_lock?(ctx.task)

      Task
      |> where(id: ^ctx.task.id)
      |> Repo.update_all(
        set: [
          completion_reported_at: DateTime.add(DateTime.utc_now(), 5),
          completion_announced_at: DateTime.utc_now()
        ]
      )

      assert CompletionAnnouncement.announced_under_lock?(ctx.task)
    end
  end

  test "no form or import can set the stamp, and no export holds it" do
    params = %{"title" => "x", "completion_announced_at" => "2026-12-23T10:00:00.000000Z"}

    for changeset <- [
          Task.changeset(%Task{}, params),
          Task.api_create_changeset(%Task{}, params),
          Task.api_update_changeset(%Task{}, params)
        ] do
      assert changeset.changes.title == "x"
      refute Map.has_key?(changeset.changes, :completion_announced_at)
    end

    refute :completion_announced_at in Serializer.fields(:tasks)
  end
end
