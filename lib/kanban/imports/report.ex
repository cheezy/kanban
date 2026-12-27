defmodule Kanban.Imports.Report do
  @moduledoc """
  The minimal report of a Jira import run, shown on the run page
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 21.3, the MVP subset).

  It accounts for every staged issue: each staged key is in exactly one
  outcome (`Kanban.Imports.Report.Classify`), and the counts by outcome add
  up to the number of staged issues, so nothing is lost silently. Beside the
  counts it lists the destination boards with links, the work **left in
  Jira** with the reason, who chose it and when, the issues held out of a
  rewrite and the issues dropped with their reasons, the boards that failed
  with the issues they held, the issues that were not written, and the
  people the issues name who match no Stride user.

  It accounts for every staged Jira file the same way (`files`,
  `Kanban.Imports.Report.Files`): each is in exactly one outcome, and those
  that stay links to Jira or failed are listed with the reason.

  The report is built on read from the run's rows and writes nothing.
  Staging is purged after an import (and at once when every board failed),
  so once it is gone the report has no issues or files to count, and says so through
  `staged?`; the boards, failures and work left in Jira still show.

  Without the importer's opt-in, restricted issues (with a Jira security
  level) are never fetched and no count of them is kept, so the page says so
  in a fixed note rather than counting them. With it (`restricted?`) they are
  counted like any other, and those kept from the agent
  (`Kanban.Imports.RestrictedOptIn`) are listed in `restricted_not_sent`.

  `run_report/2` reads the run through `Kanban.Imports.get_run/2`, which
  re-reads the caller's org-admin role at call time, so only an org-admin
  who may import into the destination workspace can read a report;
  `created_by_id` on the run grants nothing. The report holds no Jira email
  address, account id or token: people are named by display name only.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Imports
  alias Kanban.Imports.Report.Classify
  alias Kanban.Imports.Report.Files
  alias Kanban.Imports.Report.Sources
  alias Kanban.Imports.Run

  @no_epic_prefix "no_epic:"

  @typedoc "Work left in Jira: one epic or one project's issues with no epic."
  @type left :: %{
          group_key: String.t(),
          epic_key: String.t() | nil,
          epic_title: String.t() | nil,
          project: String.t() | nil,
          keys: [String.t()],
          reason: String.t() | nil,
          by_id: integer() | nil,
          by_name: String.t() | nil,
          at: DateTime.t() | nil
        }

  @typedoc "The report of one run."
  @type t :: %{
          run_id: integer(),
          status: Run.status(),
          staged?: boolean(),
          total: non_neg_integer(),
          counts: %{Classify.outcome() => non_neg_integer()},
          issues: [Classify.issue()],
          boards: [Sources.board()],
          left_in_jira: [left()],
          restricted?: boolean(),
          restricted_not_sent: [String.t()],
          held_out: [%{key: String.t(), group: String.t()}],
          dropped: [%{key: String.t(), group: String.t(), reason: String.t(), by: atom()}],
          failures: [%{board: String.t(), error: String.t() | nil, keys: [String.t()]}],
          not_written: [String.t()],
          files: Files.t(),
          unmatched_people: [Sources.person()]
        }

  @doc "Every outcome, in the order the report shows them."
  @spec outcomes() :: [Classify.outcome()]
  defdelegate outcomes, to: Classify

  @doc """
  The report of the run `run_id`. `{:error, :not_found}` for anyone who
  cannot import into the scope's destination workspace
  (`Kanban.Imports.get_run/2`). Writes nothing.
  """
  @spec run_report(Scope.t() | nil, integer()) :: {:ok, t()} | {:error, :not_found}
  def run_report(scope, run_id) when is_integer(run_id) do
    with {:ok, run} <- Imports.get_run(scope, run_id) do
      {:ok, build(run)}
    end
  end

  @doc """
  Builds the report of `run`, which the caller has already been allowed to
  read. Reads the run's rows; writes nothing.
  """
  @spec build(Run.t()) :: t()
  def build(%Run{} = run) do
    sources = Sources.load(run)
    issues = Classify.classify(sources)
    by_outcome = Enum.group_by(issues, & &1.outcome)

    Map.merge(
      %{
        run_id: run.id,
        status: run.status,
        staged?: issues != [],
        total: length(issues),
        counts: counts(by_outcome),
        issues: issues,
        boards: sources.boards,
        restricted?: Imports.Scope.restricted?(run.scope),
        files: Files.build(run, sources, issues),
        unmatched_people: sources.unmatched_people
      },
      lists(sources, by_outcome)
    )
  end

  defp counts(by_outcome),
    do: Map.new(Classify.outcomes(), &{&1, length(outcome(by_outcome, &1))})

  defp lists(sources, by_outcome) do
    %{
      left_in_jira: left_in_jira(sources, outcome(by_outcome, :left_in_jira)),
      restricted_not_sent: outcome_keys(by_outcome, :restricted_not_sent),
      held_out: by_outcome |> outcome(:held_out) |> Enum.map(&Map.take(&1, [:key, :group])),
      dropped: dropped(sources, outcome(by_outcome, :dropped)),
      failures: failures(sources, outcome(by_outcome, :failed)),
      not_written: outcome_keys(by_outcome, :not_written)
    }
  end

  defp outcome_keys(by_outcome, outcome),
    do: by_outcome |> outcome(outcome) |> Enum.map(& &1.key)

  defp outcome(by_outcome, outcome), do: Map.get(by_outcome, outcome, [])

  defp dropped(sources, dropped_issues) do
    for %{key: key, group: group} <- dropped_issues do
      %{reason: reason, by: by} = sources.rewrites[group].drops[key]
      %{key: key, group: group, reason: reason, by: by}
    end
  end

  # Every failed board, even one whose issues are no longer staged.
  defp failures(sources, failed_issues) do
    failed = Enum.group_by(failed_issues, & &1.project, & &1.key)

    for %{status: :failed, key: key, error: error} <- sources.boards,
        do: %{board: key, error: error, keys: Map.get(failed, key, [])}
  end

  # -- left in Jira ---------------------------------------------------------------

  # A rewrite left in Jira, and a row left in Jira on the Rewrite or import
  # page that has no rewrite (a project with nothing else to write gets no
  # board and no rewrite). Split order first, then the rest by key.
  defp left_in_jira(sources, left_issues) do
    lookup = %{
      keys: Enum.group_by(left_issues, & &1.group, & &1.key),
      rows: Map.new(sources.rows, &{&1.id, &1}),
      names: sources.names
    }

    sources
    |> left_choices()
    |> Enum.map(&left_group(&1, lookup))
    |> sort_in_split_order(sources.rows)
  end

  defp left_choices(%{rewrites: rewrites, left_choices: choices}) do
    from_rewrites = for {id, %{status: :left_in_jira} = rewrite} <- rewrites, do: {id, rewrite}
    from_choices = for {id, choice} <- choices, not Map.has_key?(rewrites, id), do: {id, choice}
    from_rewrites ++ from_choices
  end

  defp sort_in_split_order(groups, rows) do
    order = rows |> Enum.with_index() |> Map.new(fn {row, index} -> {row.id, index} end)
    last = map_size(order)
    Enum.sort_by(groups, &{Map.get(order, &1.group_key, last), &1.group_key})
  end

  defp left_group({id, left}, lookup) do
    row = Map.get(lookup.rows, id)
    {epic_key, project} = group_parts(id, row)

    %{
      group_key: id,
      epic_key: epic_key,
      epic_title: row && row.epic_title,
      project: project,
      keys: Map.get(lookup.keys, id, []),
      reason: left.reason,
      by_id: left.by_id,
      by_name: Map.get(lookup.names, left.by_id),
      at: left.at
    }
  end

  defp group_parts(_id, %{epic_key: epic_key, project: project}), do: {epic_key, project}
  defp group_parts(@no_epic_prefix <> project, nil), do: {nil, project}
  defp group_parts(id, nil), do: {id, id |> String.split("-", parts: 2) |> hd()}
end
