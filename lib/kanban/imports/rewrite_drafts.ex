defmodule Kanban.Imports.RewriteDrafts do
  @moduledoc """
  Accepts a draft an agent submits for one epic's rewrite through
  `POST /api/import_rewrites/:id/draft` (W3087,
  `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 16.6 and 21.2), after
  `Kanban.Imports.RewriteApi.fetch/4` has checked the token, the rewrite's
  status and the run with `:draft`.

  `submit/3` takes that access and the decoded body (string keys) and:

    1. validates the draft with `Kanban.Imports.Rewrite.Draft.validate/2`
       (`:draft_too_large`, `:stale_bundle`, `:stale_note` or
       `{:invalid_draft, errors}`, first refusal wins) and the three keys the
       endpoint adds:
       `"drafted_by_agent"` (the agent's name) and `"drafted_with"` (the
       plugin variant and version, such as `stride-copilot-import 0.1.0`),
       each a non-blank string of at most 255 characters, and the optional
       `"reviewer_findings"`, an object or an array. Their errors join the
       `invalid_draft` list;
    2. computes the coverage report with
       `Kanban.Imports.Rewrite.Coverage.compute/3` against the stored bundle;
    3. in one transaction, locks the rewrite row, refuses it when it closed
       (`:rewrite_closed`), its bundle is being built again (`:not_ready`),
       its bundle changed (`:stale_bundle`) or it was sent back with a note
       the draft does not name (`:stale_note`) since the checks, moves it to
       `drafted` (from `pending`, or `drafted` for a redraft) and writes the
       `import_draft_submitted` audit row with the token's row id. Two drafts of one rewrite at once are taken one after
       the other, the second as a redraft; a draft that loses to a sign-off
       or Leave in Jira gets `:rewrite_closed`.

  Only an accepted draft is audited: a refused one writes nothing, as in
  the section 21.2 table. Every draft, accepted or refused, emits
  `[:kanban, :import, :rewrite_drafted]` (`Kanban.Imports.RewriteEvents`),
  an accepted one once the move commits.

  What is stored, all with string keys once read back:

    * `draft`: `%{"goal" => map | nil, "tasks" => [map], "download_results"
      => [map], "bundle_sha256" => hash}`, the sanitised draft `Draft`
      returns. The goal is nil for a split epic, whose goal exists. The Jira
      dependencies are not stored: sign-off computes them again;
    * `draft_sha256`: the caller's `:draft_sha256` option, the SHA-256 of the
      body as received (`KanbanWeb.Plugs.ImportDraftBody`), else of the
      body encoded again. It identifies the draft for the sign-off's
      compare-and-set and is otherwise opaque;
    * `coverage`: `%{"coverage_map" => map, "report" => report,
      "reviewer_findings" => findings | nil}`, the agent's map, the computed
      report and the agent's reviewer findings (the agent's own claim, never
      read by the coverage check);
    * `drafted_by_agent`, `drafted_with` and `drafted_at`.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.ChangesetText
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Imports.RewriteApi
  alias Kanban.Imports.RewriteEvents
  alias Kanban.Imports.Run
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @max_label 255

  @typedoc "What `submit/3` returns for an accepted draft."
  @type result :: %{
          rewrite: Rewrite.t(),
          report: Coverage.report(),
          complete: boolean(),
          task_count: non_neg_integer()
        }

  @type refusal ::
          :draft_too_large
          | :stale_bundle
          | :stale_note
          | :rewrite_closed
          | :run_not_imported
          | :not_ready
          | {:invalid_draft, [Draft.error()]}

  @doc """
  Validates and stores the draft `params` for the rewrite in `access` (from
  `Kanban.Imports.RewriteApi.fetch/4` with `:draft`); see the moduledoc.
  Options: `:draft_sha256`, the SHA-256 of the body as received.

  Returns `{:ok, result}`, the moved rewrite carrying the board and goal
  from `access`, or `{:error, refusal}`.
  """
  @spec submit(RewriteApi.access(), map(), keyword()) :: {:ok, result()} | {:error, refusal()}
  def submit(%{rewrite: %Rewrite{} = rewrite} = access, params, opts \\ [])
      when is_map(params) do
    access
    |> accept(params, opts)
    |> tap(&RewriteEvents.drafted(rewrite, &1))
  end

  defp accept(%{rewrite: rewrite} = access, params, opts) do
    with {:ok, draft} <- validate(rewrite, params) do
      report = Coverage.compute(rewrite.bundle_json, draft)
      task_count = length(draft.tasks)

      draft
      |> changes(report, params, opts)
      |> store_in_transaction(access, params["send_back_note_sha256"], task_count)
      |> result(access, report, task_count)
    end
  end

  # Audit telemetry waits for the commit, so a rolled-back move emits nothing.
  defp store_in_transaction(changes, access, note_sha256, task_count) do
    AfterCommit.after_commit(fn ->
      Repo.transact(fn -> store(access, changes, note_sha256, task_count) end)
    end)
  end

  defp result({:ok, moved}, access, report, task_count) do
    {:ok,
     %{
       rewrite: %{moved | board: access.board, goal: access.rewrite.goal},
       report: report,
       complete: Coverage.complete?(report),
       task_count: task_count
     }}
  end

  defp result({:error, _reason} = error, _access, _report, _task_count), do: error

  # -- validation ----------------------------------------------------------------

  # Draft's refusal wins; the endpoint's own keys are checked only when the
  # size and hash pass, and their errors join Draft's.
  defp validate(rewrite, params) do
    label_errors = label_errors(params)

    case Draft.validate(rewrite, params) do
      {:ok, _draft} when label_errors != [] -> {:error, {:invalid_draft, label_errors}}
      {:ok, draft} -> {:ok, draft}
      {:error, {:invalid_draft, errors}} -> {:error, {:invalid_draft, errors ++ label_errors}}
      {:error, _reason} = error -> error
    end
  end

  defp label_errors(params) do
    Enum.flat_map(["drafted_by_agent", "drafted_with"], &label_error(params, &1)) ++
      findings_error(params)
  end

  defp label_error(params, field) do
    case Map.get(params, field) do
      value when is_binary(value) -> label_value_error(value, field)
      nil -> [error(field, "can't be blank")]
      _other -> [error(field, "must be a string")]
    end
  end

  defp label_value_error(value, field) do
    cond do
      not ChangesetText.storable?(value) -> [error(field, ChangesetText.message())]
      not ChangesetText.visible?(value) -> [error(field, "can't be blank")]
      String.length(value) > @max_label -> [error(field, "must be at most 255 characters")]
      true -> []
    end
  end

  defp findings_error(%{"reviewer_findings" => findings})
       when is_map(findings) or is_list(findings) or is_nil(findings),
       do: []

  defp findings_error(%{"reviewer_findings" => _other}),
    do: [error("reviewer_findings", "must be an object or an array")]

  defp findings_error(_params), do: []

  defp error(field, message), do: %{index: nil, field: field, message: message}

  # -- storing -------------------------------------------------------------------

  defp changes(%Draft{} = draft, report, params, opts) do
    [
      draft: %{
        "goal" => draft.goal,
        "tasks" => draft.tasks,
        "download_results" => draft.download_results,
        "bundle_sha256" => draft.bundle_sha256
      },
      draft_sha256: Keyword.get(opts, :draft_sha256) || body_sha256(params),
      coverage: %{
        "coverage_map" => draft.coverage_map,
        "report" => report,
        "reviewer_findings" => Map.get(params, "reviewer_findings")
      },
      drafted_by_agent: Map.fetch!(params, "drafted_by_agent"),
      drafted_with: Map.fetch!(params, "drafted_with")
    ]
  end

  defp body_sha256(params), do: params |> Jason.encode!() |> Rewrite.sha256_hex()

  # Under the row lock, the rewrite is read again: a sign-off, a Leave in
  # Jira, a Rebuild, a new bundle or a new Send back note since the checks
  # wins over this draft.
  defp store(%{rewrite: checked} = access, changes, note_sha256, task_count) do
    with {:ok, locked} <- lock(checked),
         :ok <- check_note(locked, note_sha256),
         {:ok, moved} <- move(locked, changes) do
      :ok = RewriteApi.record_draft_submitted(access, task_count)
      # An open Rewrite page shows the new draft once the move commits.
      :ok = Review.broadcast_updated(moved)
      {:ok, moved}
    end
  end

  defp lock(%Rewrite{id: id, bundle_sha256: checked_sha256}) do
    from(r in Rewrite, where: r.id == ^id, lock: "FOR UPDATE")
    |> Repo.one()
    |> check_locked(checked_sha256)
  end

  defp check_locked(%Rewrite{status: status} = locked, checked_sha256) do
    cond do
      Rewrite.final?(status) -> {:error, :rewrite_closed}
      not run_imported?(locked) -> {:error, :run_not_imported}
      status == :preparing -> {:error, :not_ready}
      locked.bundle_sha256 != checked_sha256 -> {:error, :stale_bundle}
      true -> {:ok, locked}
    end
  end

  defp check_locked(nil, _checked_sha256), do: {:error, :rewrite_closed}

  # Taking the draft clears the note, so it must be the one the draft names.
  defp check_note(locked, note_sha256) do
    if Rewrite.answers_note?(locked, note_sha256), do: :ok, else: {:error, :stale_note}
  end

  defp run_imported?(%Rewrite{run_id: run_id}) do
    from(r in Run, where: r.id == ^run_id and r.status == :imported)
    |> Repo.exists?()
  end

  defp move(locked, changes) do
    case Queries.transition_rewrite(locked, :drafted, changes) do
      {:ok, moved} ->
        {:ok, moved}

      {:error, :invalid_changes} ->
        {:error, {:invalid_draft, [error("draft", ChangesetText.message())]}}

      # Under the lock only a final status moves no row; both are closed.
      {:error, _stale_or_invalid_transition} ->
        {:error, :rewrite_closed}
    end
  end
end
