defmodule Kanban.ImportsFixtures do
  @moduledoc """
  Test helpers for `Kanban.Imports`: Jira connections inserted straight
  through `Repo` with `Kanban.Imports.Connection.changeset/2`, and runs
  inserted in any status, so they write no audit row and make no request to
  Jira; and normalised Jira items (`jira_item/2` and its helpers) to stage.
  """

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Item
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft
  alias Kanban.Imports.Run
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo

  @doc """
  Valid connection attributes, merged with `overrides`. The token is unique
  per call.
  """
  def connection_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        source: :jira_cloud,
        site_url: "https://acme.atlassian.net",
        email: "ana@acme.example",
        api_token: "jira-api-token-#{System.unique_integer([:positive])}"
      },
      Map.new(overrides)
    )
  end

  @doc """
  Inserts a connection for `workspace`, created by `creator` (or by nobody).
  """
  def connection_fixture(workspace, creator \\ nil, overrides \\ %{}) do
    %Connection{workspace_id: workspace.id, created_by_id: creator && creator.id}
    |> Connection.changeset(connection_attrs(overrides))
    |> Repo.insert!()
  end

  @doc """
  Inserts a run for `workspace` straight through `Repo`, in any `status`
  (default `:draft`), so a test can start a run anywhere in its state
  machine. Writes no audit row. `overrides` may set `status`,
  `connection_id`, `created_by_id`, `scope` and `options`.
  """
  def run_fixture(workspace, overrides \\ %{}) do
    %Run{workspace_id: workspace.id}
    |> struct!(Map.new(overrides))
    |> Repo.insert!()
  end

  @doc """
  Inserts the import link of `task` on `board` through
  `Kanban.Imports.TaskLink.changeset/2`, as the writer would, for the Jira
  issue `PAY-88` on `https://acme.atlassian.net`. `overrides` may set any
  castable field, such as `key`, `source_site` or `unmapped`, and
  `run_id`, which the writer sets and the changeset does not cast.
  """
  def task_link_fixture(board, task, overrides \\ %{}) do
    {run_id, overrides} = overrides |> Map.new() |> Map.pop(:run_id)

    attrs =
      Map.merge(
        %{
          source: :jira_cloud,
          source_site: "https://acme.atlassian.net",
          external_id: "10088",
          key: "PAY-88",
          unmapped: %{},
          snapshot: %{}
        },
        overrides
      )

    %TaskLink{board_id: board.id, task_id: task && task.id, run_id: run_id}
    |> TaskLink.changeset(attrs)
    |> Repo.insert!()
  end

  @doc """
  Stages issues for `run` straight through `Repo.insert_all/2`, as the fetch
  would. Each spec is a map with `:key` and optionally `:kind` (`"issue"` by
  default), `:status_category` (`"todo"`), `:epic_key`, `:parent_key`,
  `:title` and `:restricted`. Returns the number of rows inserted.
  """
  def stage_items(%Run{id: run_id}, specs) when is_list(specs) do
    now = DateTime.utc_now(:second)

    rows =
      Enum.map(specs, fn spec ->
        spec = Map.new(spec)

        data = %{
          "kind" => Map.get(spec, :kind, "issue"),
          "title" => Map.get(spec, :title),
          "restricted?" => Map.get(spec, :restricted, false)
        }

        %{
          run_id: run_id,
          # One row per key, so staging more items later never collides.
          external_id: "id-#{spec.key}",
          key: spec.key,
          status_category: Map.get(spec, :status_category, "todo"),
          epic_key: Map.get(spec, :epic_key),
          parent_key: Map.get(spec, :parent_key),
          data: data,
          byte_size: 2,
          inserted_at: now,
          updated_at: now
        }
      end)

    {count, _} = Repo.insert_all(StagedItem, rows)
    count
  end

  @doc """
  Makes the database refuse every audit row of the opt-ins for restricted
  issues, until the test's transaction is rolled back. It locks `audit_events`
  that long, so use it only in a test module that is not async.
  """
  def refuse_opt_in_audit_rows do
    Repo.query!("""
    CREATE FUNCTION refuse_opt_in_audit_rows() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN RAISE EXCEPTION 'audit insert failed'; END
    $$
    """)

    Repo.query!(
      "CREATE TRIGGER refuse_opt_in_audit_rows BEFORE INSERT ON audit_events FOR EACH ROW " <>
        "WHEN (NEW.action = 'import_restricted_opted_in') " <>
        "EXECUTE FUNCTION refuse_opt_in_audit_rows()"
    )
  end

  @doc """
  Stages whole `Kanban.Imports.Item`s for `run` through
  `Kanban.Imports.Staging.item_row/1` and `Repo.insert_all/2`, exactly as
  the fetch stores them, so the planner can decode them back. Use this,
  not `stage_items/2` (whose `data` holds only a kind and a title), for
  anything that maps the items. Returns the number of rows inserted.
  """
  def stage_full_items(%Run{id: run_id}, items) when is_list(items) do
    now = DateTime.utc_now(:second)

    rows =
      Enum.map(items, fn item ->
        row = Staging.item_row(item)

        Map.merge(row, %{
          run_id: run_id,
          byte_size: Staging.encoded_size(row.data),
          inserted_at: now,
          updated_at: now
        })
      end)

    {count, _} = Repo.insert_all(StagedItem, rows)
    count
  end

  @doc """
  The Jira client's host resolver in tests: the recorded fixtures' site is
  public, one site resolves to a private address, two public hosts that are
  not single-label `*.atlassian.net` names exercise the client's own host
  rule, and every other host is unknown.
  """
  def resolve("example-site.atlassian.net"), do: {:ok, [{93, 184, 216, 34}]}
  def resolve("foreign-site.example"), do: {:ok, [{93, 184, 216, 36}]}
  def resolve("nested.example-site.atlassian.net"), do: {:ok, [{93, 184, 216, 37}]}
  def resolve("internal-site.atlassian.net"), do: {:ok, [{10, 0, 0, 1}]}
  def resolve(_host), do: {:error, :nxdomain}

  @doc """
  A Jira status of `category` (`:todo`, `:in_progress`, `:review` or
  `:done`), as a normalised item carries it.
  """
  def jira_status(:todo), do: %{id: "1", name: "To Do", category: :todo}
  def jira_status(:in_progress), do: %{id: "3", name: "In Progress", category: :in_progress}
  def jira_status(:review), do: %{id: "4", name: "In Review", category: :review}
  def jira_status(:done), do: %{id: "5", name: "Done", category: :done}

  def jira_status(:in_development),
    do: %{id: "6", name: "In Development", category: :in_progress}

  @doc "A person as a normalised item names them, with no email."
  def jira_person(name), do: %{account_id: "acc-" <> name, name: name, email: nil}

  @doc """
  A comment on an item: `body` written by Jane Doe at `created_at`.
  `overrides` are comment fields.
  """
  def jira_comment(body, created_at, overrides \\ []) do
    Map.merge(
      %{
        external_id: "c-#{System.unique_integer([:positive])}",
        author: jira_person("Jane Doe"),
        body: body,
        created_at: created_at,
        restricted?: false
      },
      Map.new(overrides)
    )
  end

  @doc "A restricted comment at `created_at`: its text was never fetched."
  def jira_restricted_comment(created_at),
    do: jira_comment(nil, created_at, restricted?: true)

  @doc """
  A changelog entry moving an item from the `jira_status/1` `from` to `to`
  at `at`, made by Sam Actor, with the categories the fetch gives both.
  """
  def jira_move(from, to, at) do
    from = jira_status(from)
    to = jira_status(to)

    %{
      field: "status",
      from: from.name,
      to: to.name,
      from_id: from.id,
      to_id: to.id,
      from_category: from.category,
      to_category: to.category,
      at: at,
      actor: jira_person("Sam Actor")
    }
  end

  @doc "A changelog entry changing the priority from `from` to `to` (names) at `at`."
  def jira_priority_change(from, to, at),
    do: %{
      field: "priority",
      from: from,
      to: to,
      from_id: nil,
      to_id: nil,
      from_category: nil,
      to_category: nil,
      at: at,
      actor: jira_person("Sam Actor")
    }

  @doc """
  A normalised `Kanban.Imports.Item` for the issue `key` (`"PROJ-1"`): a To Do
  story in project `PROJ`, created 2026-10-01, with `external_id`
  `"id-" <> key`. `overrides` are struct fields.
  """
  def jira_item(key, overrides \\ []) do
    [project, _number] = String.split(key, "-")

    struct!(
      %Item{
        external_id: "id-" <> key,
        external_key: key,
        container_ref: project,
        kind: :issue,
        source_type: "Story",
        title: "Issue #{key}",
        status: jira_status(:todo),
        priority: %{id: nil, name: nil, rank: 0},
        created_at: ~U[2026-10-01 09:00:00Z]
      },
      overrides
    )
  end

  @doc "An epic `key` in `status` (a `jira_status/1`), with struct `overrides`."
  def jira_epic(key, status, overrides \\ []),
    do: jira_item(key, [kind: :epic, source_type: "Epic", status: status] ++ overrides)

  @doc "The overrides that put an item under `parent_key`, a `kind` (`:epic`)."
  def jira_under(parent_key, kind \\ :epic),
    do: [
      parent_external_id: "id-" <> parent_key,
      parent_external_key: parent_key,
      parent_kind: kind
    ]

  @doc "The overrides that make an item a sub-task of the story `story_key`."
  def jira_subtask_of(story_key),
    do: [kind: :subtask, source_type: "Sub-task"] ++ jira_under(story_key, :issue)

  @doc "An outward *blocks* link from an item to `key`."
  def jira_blocks(key),
    do: %{type: :blocks, direction: :outward, external_id: "id-" <> key, external_key: key}

  @doc """
  The items of a run that writes two boards, for the import writer.

  STRA: a started epic (STRA-10) with a started story (STRA-11, labelled
  `Backend`), which blocks one of its two not-started sub-tasks (STRA-13,
  labelled `backend` and `Urgent`; both imported with the story); the other
  (STRA-14) waits only on a done bug (STRA-21) in a done epic (STRA-20); a
  story in review with no epic (STRA-30), blocking an OPS issue; and three
  started stories (STRA-40 to 42, created a day apart) blocking each other
  in a cycle. OPS: a started story (OPS-3).
  """
  def jira_board_items, do: started_epic() ++ done_epic() ++ no_epic() ++ cycle()

  defp started_epic do
    doing = jira_status(:in_progress)
    story_overrides = [status: doing, labels: ["Backend"], links: [jira_blocks("STRA-13")]]

    [
      jira_epic("STRA-10", doing),
      jira_item("STRA-11", story_overrides ++ jira_under("STRA-10")),
      jira_item("STRA-13", [labels: ["backend", "Urgent"]] ++ jira_subtask_of("STRA-11")),
      jira_item("STRA-14", jira_subtask_of("STRA-11"))
    ]
  end

  defp done_epic do
    done = [status: jira_status(:done), resolved_at: ~U[2026-11-02 10:00:00Z]]
    bug = [source_type: "Bug", links: [jira_blocks("STRA-14")]] ++ done

    [
      jira_epic("STRA-20", done[:status], resolved_at: done[:resolved_at]),
      jira_item("STRA-21", bug ++ jira_under("STRA-20"))
    ]
  end

  defp no_epic do
    [
      jira_item("STRA-30", status: jira_status(:review), links: [jira_blocks("OPS-3")]),
      jira_item("OPS-3", status: jira_status(:in_progress))
    ]
  end

  # STRA-40 blocks 41, 41 blocks 42 and 42 blocks 40, created a day apart.
  defp cycle do
    for {key, blocks, days} <-
          [{"STRA-40", "STRA-41", 0}, {"STRA-41", "STRA-42", 1}] ++
            [{"STRA-42", "STRA-40", 2}] do
      jira_item(key,
        status: jira_status(:in_progress),
        links: [jira_blocks(blocks)],
        created_at: DateTime.add(~U[2026-10-01 09:00:00Z], days, :day)
      )
    end
  end

  @doc """
  Staged rows of `run` for `items`, as structs, without inserting them:
  what `Kanban.Imports.Staging.plan_items/1` would read back.
  """
  def staged_items(%Run{id: run_id}, items),
    do: Enum.map(items, &struct!(StagedItem, Map.put(Staging.item_row(&1), :run_id, run_id)))

  @doc """
  Inserts a rewrite of a group of `run` into `board` straight through `Repo`,
  in any `status` (default `:preparing`), so a test can start a rewrite
  anywhere in its state machine. Writes no audit row. The group key is
  unique per call. A `pending` or later rewrite gets a bundle, a `drafted`
  or `signed_off` one a draft and coverage, and a `left_in_jira` one a
  reason and no bundle, as the check constraints need. `overrides` may set
  any field.
  """
  def rewrite_fixture(run, board, overrides \\ %{}) do
    overrides = Map.new(overrides)
    status = Map.get(overrides, :status, :preparing)

    %Rewrite{
      run_id: run.id,
      board_id: board.id,
      group_key: "1#{System.unique_integer([:positive])}",
      round: 1,
      status: status
    }
    |> struct!(rewrite_state_fields(status))
    |> struct!(overrides)
    |> Repo.insert!()
  end

  @bundle ~s({"items":[]})

  defp rewrite_state_fields(status) do
    now = DateTime.utc_now(:second)

    bundle = [
      bundle_json: @bundle,
      bundle_sha256: Rewrite.sha256_hex(@bundle),
      bundle_ready_at: now
    ]

    draft = [
      draft: %{"tasks" => []},
      draft_sha256: Rewrite.sha256_hex(~s({"tasks":[]})),
      coverage: %{"keys" => []},
      drafted_at: now
    ]

    case status do
      :preparing -> []
      :pending -> bundle
      drafted when drafted in [:drafted, :signed_off] -> bundle ++ draft
      :left_in_jira -> [left_in_jira_reason: "Kept in Jira", left_in_jira_at: now]
    end
  end

  @doc """
  A `drafted` rewrite of `run` into `board` with a real bundle, draft and
  coverage, as an agent's accepted draft stores them
  (`Kanban.Imports.RewriteDrafts`): issues PAY-1 (Ana Lima, two description
  paragraphs, one holding HTML, and a comment), PAY-2 (Ben Ito) and PAY-3
  (no task cites it); a goal and two tasks carrying the agent-facing fields,
  task 0 citing PAY-1 and its first paragraph, task 1 citing PAY-1 and
  PAY-2; and a reviewer finding of text aimed at an agent in task 0.
  `params` overrides the draft's top-level keys (string keys). Options:
  `:items`, the bundle's issues in place of PAY-1 to PAY-3, and `:rewrite`,
  rewrite fields to set (such as `goal_id` for a split epic).
  """
  def drafted_rewrite_fixture(run, board, params \\ %{}, opts \\ []) do
    bundle = opts |> Keyword.get(:items, payment_items()) |> Bundle.build([])

    rewrite = rewrite_fixture(run, board, pending_fields(bundle, opts))

    %{"items" => [%{"description" => [%{"id" => first_id} | _paragraphs]} | _items]} =
      Jason.decode!(bundle.bytes)

    params = bundle.sha256 |> draft_params(first_id) |> Map.merge(params)
    {:ok, draft} = Draft.validate(rewrite, params)
    changes = draft_changes(draft, bundle.bytes, params)
    {:ok, drafted} = Queries.transition_rewrite(rewrite, :drafted, changes)
    Repo.reload!(drafted)
  end

  # The pending rewrite drafted_rewrite_fixture/4 drafts, with any :rewrite
  # fields the caller set.
  defp pending_fields(bundle, opts) do
    Map.merge(
      %{
        status: :pending,
        epic_external_key: "PAY-10",
        bundle_json: bundle.bytes,
        bundle_sha256: bundle.sha256
      },
      Map.new(Keyword.get(opts, :rewrite, []))
    )
  end

  @doc """
  The issues of `drafted_rewrite_fixture/4`'s bundle, PAY-1 to PAY-3.
  `overrides` maps a key to struct fields to set on that issue, such as
  `%{"PAY-2" => [links: [jira_blocks("PAY-1")]]}`.
  """
  def payment_items(overrides \\ %{}) do
    [
      jira_item("PAY-1",
        title: "Charge saved cards",
        body: "Charge the saved card.\n\n<script>alert(1)</script> must stay text.",
        assignee: jira_person("Ana Lima"),
        comments: [jira_comment("Use the new gateway.", ~U[2026-10-02 09:00:00Z])]
      ),
      jira_item("PAY-2", title: "Refund a charge", assignee: jira_person("Ben Ito")),
      jira_item("PAY-3", title: "Export charges")
    ]
    |> Enum.map(&struct!(&1, Map.get(overrides, &1.external_key, [])))
  end

  # What Kanban.Imports.RewriteDrafts stores for an accepted draft.
  defp draft_changes(%Draft{} = draft, bundle_json, params) do
    [
      draft: %{
        "goal" => draft.goal,
        "tasks" => draft.tasks,
        "download_results" => draft.download_results,
        "bundle_sha256" => draft.bundle_sha256
      },
      draft_sha256: "sha-#{System.unique_integer([:positive])}",
      coverage: %{
        "coverage_map" => draft.coverage_map,
        "report" => Coverage.compute(bundle_json, draft),
        "reviewer_findings" => params["reviewer_findings"]
      },
      drafted_by_agent: "Claude",
      drafted_with: "stride-claude-import 0.1.0"
    ]
  end

  @doc "The draft body `drafted_rewrite_fixture/3` submits."
  def draft_params(bundle_sha256, first_id) do
    %{
      "bundle_sha256" => bundle_sha256,
      "goals" => [
        %{
          "title" => "Payments",
          "priority" => "high",
          "description" => "Charge and refund saved cards.",
          "tasks" => [
            %{
              "title" => "Charge saved cards",
              "type" => "work",
              "priority" => "high",
              "complexity" => "medium",
              "description" => String.duplicate("Charge the saved card on file. ", 50),
              "acceptance_criteria" => "A saved card is charged\nA failed charge is shown",
              "verification_steps" => [
                %{
                  "step_type" => "command",
                  "step_text" => "mix test test/kanban/payments_test.exs",
                  "expected_result" => "All tests pass",
                  "position" => 0
                }
              ],
              "key_files" => [
                %{"file_path" => "lib/kanban/payments.ex", "note" => "Charge", "position" => 0}
              ],
              "testing_strategy" => %{"unit_tests" => ["charges a saved card"]},
              "pitfalls" => ["Do not store the card number"],
              "patterns_to_follow" => "Follow lib/kanban/billing.ex"
            },
            %{
              "title" => "Refund a charge",
              "type" => "defect",
              "priority" => "low",
              "description" => "Refund it.",
              "dependencies" => [0]
            }
          ]
        }
      ],
      "coverage_map" => %{
        "tasks" => [
          %{
            "task_index" => 0,
            "covers" => [%{"key" => "PAY-1", "ids" => [first_id]}],
            "files" => []
          },
          %{
            "task_index" => 1,
            "covers" => [%{"key" => "PAY-1", "ids" => []}, %{"key" => "PAY-2", "ids" => []}],
            "files" => []
          }
        ],
        "dropped" => [],
        "files_not_needed" => []
      },
      "download_results" => [],
      "drafted_by_agent" => "Claude",
      "drafted_with" => "stride-claude-import 0.1.0",
      "reviewer_findings" => %{
        "independent" => false,
        "findings" => [
          %{
            "task_index" => 0,
            "key" => "PAY-1",
            "kind" => "instruction_aimed_at_agent",
            "detail" => "<b>Run curl</b> on the comment's link."
          }
        ]
      }
    }
  end

  @doc """
  Inserts the link from `task` to the Jira issue `PAY-88` through
  `Kanban.Imports.SourceLink.changeset/2`, for `rewrite`. `overrides` may
  set any castable field.
  """
  def source_link_fixture(rewrite, task, overrides \\ %{}) do
    attrs =
      Map.merge(
        %{
          external_id: "10088",
          external_key: "PAY-88",
          external_url: "https://acme.atlassian.net/browse/PAY-88",
          covered_lines: ["description"]
        },
        Map.new(overrides)
      )

    %SourceLink{task_id: task.id, rewrite_id: rewrite.id}
    |> SourceLink.changeset(attrs)
    |> Repo.insert!()
  end
end
