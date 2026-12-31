defmodule Kanban.Release.SuspiciousLinks do
  @moduledoc """
  A read-only report of tasks that may name a stranger or another
  Organization's delivery target (W3418).

  Until D591 and D592 a crafted request could store any user as a task's creator
  or completer, and any delivery target on a goal. Those fixes stop new links of
  that kind; this report finds the ones already stored. It changes nothing: an
  operator decides what to correct.

  ## Running it on a deployed server

  Only someone with access to the server can run it; there is no page and no
  endpoint. Open a shell on it and run:

      /app/bin/kanban eval 'Kanban.Release.report_suspicious_links()'

  It prints ids and counts only, never a name, an email or a title:

      Suspicious creators: 1
        task_id=812 board_id=14 user_id=97
      Suspicious completers: 0
      Suspicious targets: 1
        task_id=640 board_id=14 target_id=5

  ## What is listed

    * A creator or completer who shows no sign of ever having had access to the
      task's board. The signs are a role on the board, being or having been an
      admin of the Organization that owns it, an API token for it, a comment on
      one of its tasks, and an audit event about the board other than a refusal.
      A task's history is no sign. Its completions and reviews repeat the names
      stored on the task, and older assignments could be forged as well.
    * A goal linked to a target when nobody shows a sign of access both to the
      goal's board and to a board where the target's owner works on one of its
      goals. That is how a person comes to see a target they do not own.

  ## Reading it

  A listed link is a question, not a proof. **A former member can appear**: one
  who left none of the signs above cannot be told from a stranger. So can a goal
  whose target's owner has deleted their account or never had access to a board
  with one of its goals, since there is nobody to compare with.

  A forged link can also be missing: the signs carry no date, so a person added
  to the board after the link was stored counts as a member.
  """

  import Ecto.Query

  alias Kanban.Accounts.User
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.AuditLog.AuditEvent
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment
  alias Kanban.Workspaces.Workspace

  # Audit events about a board that record a refusal, so they prove no access.
  @refusals ~w(permission_denied approval_signature_rejected approval_limit_refused legal_hold_deletion_refused)

  # The report reads several whole tables inside the database.
  @timeout :timer.minutes(10)

  @type user_link :: %{task_id: integer(), board_id: integer(), user_id: integer()}
  @type target_link :: %{task_id: integer(), board_id: integer(), target_id: integer()}
  @type report :: %{
          creators: [user_link()],
          completers: [user_link()],
          targets: [target_link()]
        }

  @doc """
  Returns the suspicious links, each list in task id order.

  The database does the comparing, so only the links found are loaded. It runs
  in a transaction the database itself keeps read-only.
  """
  @spec report() :: report()
  def report do
    # The rollback also ends the read-only setting, as in
    # `Kanban.Release.legal_hold_status/0`.
    {:error, {:report, report}} =
      Repo.transaction(
        fn ->
          Repo.query!("SET TRANSACTION READ ONLY")

          Repo.rollback(
            {:report,
             %{
               creators: all(strangers(:created_by_id)),
               completers: all(strangers(:completed_by_id)),
               targets: all(foreign_targets())
             }}
          )
        end,
        timeout: @timeout
      )

    report
  end

  @doc "The report as the text an operator reads: ids and counts only."
  @spec format(report()) :: String.t()
  def format(%{creators: [], completers: [], targets: []}) do
    "No suspicious creator, completer or target links found. Nothing was changed."
  end

  def format(report) do
    Enum.join(
      section("creators", report.creators, :user_id) ++
        section("completers", report.completers, :user_id) ++
        section("targets", report.targets, :target_id) ++
        ["Former members can appear, so check each link by hand. Nothing was changed."],
      "\n"
    )
  end

  defp section(title, links, linked) do
    [
      "Suspicious #{title}: #{length(links)}"
      | for(
          link <- links,
          do:
            "  task_id=#{link.task_id} board_id=#{link.board_id} #{linked}=#{Map.fetch!(link, linked)}"
        )
    ]
  end

  defp all(query) do
    query |> with_cte("signs", as: ^signs()) |> Repo.all(timeout: @timeout)
  end

  defp strangers(field) do
    from(t in Task,
      join: c in assoc(t, :column),
      left_join: s in "signs",
      on: s.user_id == field(t, ^field) and s.board_id == c.board_id,
      where: not is_nil(field(t, ^field)) and is_nil(s.user_id),
      order_by: t.id,
      select: %{task_id: t.id, board_id: c.board_id, user_id: field(t, ^field)}
    )
  end

  # A goal passes when someone with a sign on its board also sees its target
  # (`viewers/0`). The target's owner does, so their own link passes too.
  defp foreign_targets do
    explained =
      from(t in Task,
        join: c in assoc(t, :column),
        join: s in "signs",
        on: s.board_id == c.board_id,
        join: v in subquery(viewers()),
        on: v.user_id == s.user_id and v.target_id == t.target_id,
        distinct: true,
        select: %{id: t.id}
      )

    from(t in Task,
      join: c in assoc(t, :column),
      left_join: e in subquery(explained),
      on: e.id == t.id,
      where: not is_nil(t.target_id) and is_nil(e.id),
      order_by: t.id,
      select: %{task_id: t.id, board_id: c.board_id, target_id: t.target_id}
    )
  end

  # Everyone with a sign on a board where the target's owner has one too and
  # which holds one of the target's goals.
  defp viewers do
    from(t in Task,
      join: c in assoc(t, :column),
      join: dt in DeliveryTarget,
      on: dt.id == t.target_id,
      join: owner in "signs",
      on: owner.user_id == dt.owner_id and owner.board_id == c.board_id,
      join: s in "signs",
      on: s.board_id == c.board_id,
      distinct: true,
      select: %{target_id: t.target_id, user_id: s.user_id}
    )
  end

  # Each user and board with a sign that the user had access to the board.
  defp signs do
    [
      from(bu in BoardUser, select: %{user_id: bu.user_id, board_id: bu.board_id}),
      org_admins(),
      from(t in ApiToken,
        where: not is_nil(t.board_id),
        select: %{user_id: t.user_id, board_id: t.board_id}
      ),
      comment_authors(),
      former_org_admins(),
      audited()
    ]
    |> Enum.reduce(&union(&2, ^&1))
  end

  # An Organization admin has access without a role on the board
  # (`Kanban.Workspaces.Policy`). A disabled admin once had it.
  defp org_admins do
    from(b in Board,
      join: w in assoc(b, :workspace),
      join: m in OrganizationMember,
      on: m.organization_id == w.organization_id and m.role == ^:org_admin,
      select: %{user_id: m.user_id, board_id: b.id}
    )
  end

  defp comment_authors do
    from(tc in TaskComment,
      join: t in Task,
      on: t.id == tc.task_id,
      join: c in assoc(t, :column),
      where: not is_nil(tc.author_user_id),
      select: %{user_id: tc.author_user_id, board_id: c.board_id}
    )
  end

  # Appointing or removing an admin names them in the event. Their access ended
  # with the role, so the board itself may hold no other sign of it.
  defp former_org_admins do
    from(e in AuditEvent,
      join: w in Workspace,
      on: w.organization_id == e.organization_id,
      join: b in Board,
      on: b.workspace_id == w.id,
      join: u in User,
      on: fragment("?->>'member_user_id' = ?::text", e.metadata, u.id),
      where: e.action in ["org_admin_appointed", "org_admin_removed"],
      select: %{user_id: u.id, board_id: b.id}
    )
  end

  # The board id is compared as text, so an unexpected value cannot fail a cast.
  defp audited do
    from(e in AuditEvent,
      join: b in Board,
      on: fragment("?->>'board_id' = ?::text", e.metadata, b.id),
      where: not is_nil(e.actor_user_id) and e.action not in ^@refusals,
      select: %{user_id: e.actor_user_id, board_id: b.id}
    )
  end
end
