defmodule Kanban.Imports.Attachments.Stranded do
  @moduledoc """
  Finds the imported boards whose file copy stopped before every Jira file
  was settled, and enqueues it again, for the daily
  `Kanban.Imports.Workers.CleanupWorker`.

  `Kanban.Imports.Workers.AttachmentWorker` records what it cannot copy, but
  not when it is killed on its last attempt (its timeout, or a node that goes
  away), and a job that was never enqueued records nothing at all. Nor does it
  settle a file someone asked to try again that it did not come to.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.Attachments
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Repo

  # A board written this long ago is enqueued again when no job waits for it.
  @stranded_after_s 3600

  @doc """
  Enqueues the copy again for every board written an hour or more before
  `now` that still has a file neither copied nor listed with a reason, or one
  listed as failed that someone asked to try again. A
  board whose job still waits gets no second one, and a second one beside a
  running job copies nothing twice. A board is left alone once its run is
  undone or its staging purged. Returns how many it enqueued.
  """
  @spec requeue(DateTime.t()) :: non_neg_integer()
  def requeue(%DateTime{} = now) do
    now
    |> DateTime.add(-@stranded_after_s)
    |> open_links()
    |> Repo.all(timeout: :infinity)
    |> Enum.group_by(&{&1.run_id, &1.board_id}, & &1.id)
    |> Enum.count(&requeued?/1)
  end

  # The import links written by `cutoff` whose issue is staged with a file
  # that has neither an import attachment link nor a recorded reason, or that
  # someone asked to try again. A restricted file never gets a link or a
  # reason, so requeued?/1 looks again.
  defp open_links(cutoff) do
    from(l in TaskLink,
      join: r in Run,
      on: r.id == l.run_id and r.status in [:importing, :imported],
      join: s in StagedItem,
      on: s.run_id == l.run_id and s.external_id == l.external_id,
      where: l.inserted_at <= ^cutoff and not is_nil(l.task_id),
      where:
        fragment(
          """
          EXISTS (
            SELECT 1 FROM jsonb_path_query(?, '$.attachments[*]') AS file
            WHERE NOT EXISTS (
              SELECT 1 FROM import_attachment_links AS copied
              WHERE copied.task_id = ? AND copied.board_id = ? AND copied.source_site = ?
                AND copied.external_id = file->>'external_id'
            )
            AND (
              NOT COALESCE(?->(?::text), '[]') @>
                jsonb_build_array(jsonb_build_object('id', file->'external_id'))
              OR ?->(?::text) @>
                jsonb_build_array(jsonb_build_object('id', file->'external_id', 'retry', true))
            )
          )
          """,
          s.data,
          l.task_id,
          l.board_id,
          l.source_site,
          l.unmapped,
          ^NotCopied.key(),
          l.unmapped,
          ^NotCopied.key()
        ),
      order_by: [asc: l.id],
      select: %{id: l.id, run_id: l.run_id, board_id: l.board_id}
    )
  end

  defp requeued?({{run_id, board_id}, link_ids}) do
    with %Run{} = run <- Queries.get_run_by_id(run_id),
         true <- Attachments.unsettled?(run, link_ids),
         {:ok, %Oban.Job{conflict?: false}} <- AttachmentWorker.enqueue(run_id, board_id) do
      true
    else
      _gone_settled_or_waiting -> false
    end
  end
end
