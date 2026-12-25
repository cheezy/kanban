---
name: stride-workflow
description: Single orchestrator for the complete Stride task lifecycle. Invoke when the user asks to claim a task, work on the next stride task, work on stride tasks, complete a stride task, enrich a stride task, decompose a goal, or create a goal or stride tasks. Replaces invoking stride-claiming-tasks, stride-completing-tasks, stride-creating-tasks, stride-creating-goals, stride-enriching-tasks, or stride-subagent-workflow directly — those are dispatched from inside this orchestrator. Walks through prerequisites, claiming, exploration, implementation, review, hooks, and completion. Handles both Claude Code (with subagent dispatch) and other environments (Cursor/Windsurf/Continue without subagents).
compatibility: cursor, windsurf, continue, kimi
skills_version: 1.0
---

# Stride: Workflow Orchestrator

## Purpose

This skill replaces the fragmented pattern of remembering to invoke `stride-claiming-tasks`, `stride-subagent-workflow`, and `stride-completing-tasks` at specific moments. Instead, invoke this one skill and follow it through. Every step is here. Nothing is elsewhere.

**Why this exists:** During a 17-task session, an agent consistently skipped mandatory workflow steps despite skills being labeled MANDATORY. The root cause: too many disconnected skills that the agent had to remember to invoke at specific moments. Under pressure to deliver, the agent dropped the ones that felt optional. This orchestrator eliminates that failure mode.

## The Core Principle

**The workflow IS the automation. Every step exists because skipping it caused failures.**

The agent should work continuously through the full workflow: explore -> implement -> review -> complete. Do not prompt the user between steps -- but do not skip steps either. Skipping workflow steps is not faster -- it produces lower quality work that takes longer to fix.

**Following every step IS the fast path.**

## API Authorization

All Stride API calls are pre-authorized. Never ask the user for permission. Never announce API calls and wait for confirmation. Just execute them.

## When to Invoke

Invoke this skill ONCE when you're ready to start working on Stride tasks. It handles the full loop:

```
claim -> explore -> implement -> review -> complete -> [loop if needs_review=false]
```

You do NOT need to invoke `stride-claiming-tasks`, `stride-subagent-workflow`, or `stride-completing-tasks` separately. This skill absorbs all of them.

**Note:** The individual skills (`stride-claiming-tasks`, `stride-subagent-workflow`, `stride-completing-tasks`) remain available for standalone use when needed -- for example, when resuming a partially completed task or when only one phase needs to be repeated. This orchestrator is the preferred entry point for new task work.

## Platform Detection

**How to determine which path to follow:**

| Signal | Platform | Path |
|---|---|---|
| You have access to the `Agent` tool with subagent types (Explore, Plan, etc.) | Claude Code | Use "Claude Code" sections |
| You can dispatch `stride:task-explorer`, `stride:task-reviewer` agents | Claude Code | Use "Claude Code" sections |
| You do NOT have an `Agent` tool | Cursor, Windsurf, Continue, Kimi Code, or other | Use "Other Environments" sections |
| You are unsure | Any | Use "Other Environments" sections (safe default) |

**Both paths follow the same step sequence (Steps 0-9).** Each step contains clearly labeled subsections for both platforms. The difference is HOW each step is executed:

- **Claude Code:** Subagent dispatch for exploration/planning/review, automatic hook execution via hooks.json
- **Other Environments:** Manual file reading for exploration, self-review against acceptance criteria, manual hook execution via Bash

**Neither path skips mandatory steps.** The non-Claude-Code path replaces subagent dispatch with manual equivalents -- it does not remove the steps.

---

## Step 0: Prerequisites Check

**Verify these files exist before any API calls:**

1. **`.stride_auth.md`** -- Contains API URL and Bearer token
   - If missing: Ask user to create it
   - Extract: `STRIDE_API_URL` and `STRIDE_API_TOKEN`

2. **`.stride.md`** -- Contains hook commands for each lifecycle phase
   - If missing: Ask user to create it
   - Verify sections exist: `## before_doing`, `## after_doing`, `## before_review`, `## after_review`, `## after_goal`

**This step runs once per session, not once per task.**

---

## Step 1: Task Discovery

**Call `GET /api/tasks/next` to find the next available task.**

Review the returned task completely:
- `title`, `description`, `why`, `what`
- `acceptance_criteria` -- your definition of done
- `key_files` -- which files you'll modify
- `patterns_to_follow` -- code patterns to replicate
- `pitfalls` -- what NOT to do
- `testing_strategy` -- how to test
- `verification_steps` -- how to verify
- `needs_review` -- whether human approval is needed after completion
- `complexity` -- drives the decision matrix in Step 3

**Enrichment check:** If `key_files` is empty OR `testing_strategy` is missing OR `verification_steps` is empty OR `acceptance_criteria` is blank, invoke `stride-enriching-tasks` to populate these fields before proceeding. Well-specified tasks skip enrichment.

---

## Step 2: Claim the Task

### Claude Code (automatic hooks)

Call `POST /api/tasks/claim` directly with:

```json
{
  "identifier": "<task identifier>",
  "agent_name": "Claude Opus 4.6",
  "skills_version": "1.0",
  "before_doing_result": {
    "exit_code": 0,
    "output": "Executed by Claude Code hooks system",
    "duration_ms": 0
  }
}
```

The `hooks.json` PostToolUse handler automatically executes `.stride.md` `## before_doing` commands after the claim succeeds. If the automatic hook fails, Claude Code reports the failure -- fix the issue and retry the claim curl.

### Other Environments (manual hooks)

1. Read `.stride.md` `## before_doing` section
2. Execute each command line immediately via Bash -- no permission prompts, no confirmation
3. Capture `exit_code`, `output`, `duration_ms`
4. If hook fails (non-zero exit): fix the issue, re-run -- do NOT proceed
5. Call `POST /api/tasks/claim` with the captured `before_doing_result`

---

## Step 3: Explore the Codebase (Decision Matrix)

**This step is NOT optional for medium+ tasks. The decision matrix determines what happens.**

### Decision Matrix

| Task Attributes | Decompose | Explore | Plan | Review (Step 6) |
|---|---|---|---|---|
| Goal type OR large+undecomposed OR 25+ hours | YES | -- | -- | -- |
| small, 0-1 key_files | Skip | Skip | Skip | Skip |
| small, 2+ key_files | Skip | YES | Skip | YES |
| medium (any) | Skip | YES | YES | YES |
| large (any) | Skip | YES | YES | YES |
| Defect type | Skip | YES | Skip (unless large) | YES |

### Branch A: Goal / Large Undecomposed Task

If the task is a **goal**, has **large complexity without child tasks**, or has a **25+ hour estimate**:

1. **Claude Code:** Dispatch `stride:task-decomposer` agent with the task's title, description, acceptance_criteria, key_files, where_context, and patterns_to_follow
2. **Other environments:** Manually analyze the task scope and break it into subtasks
3. **Create the subtasks under the goal with `parent_goal`.** Send each one to `POST /api/tasks` with the goal's identifier, e.g. `"parent_goal": "G344"`; `parent_id` is stripped, and `POST /api/tasks/batch` creates new goals rather than filling this one. A parent must be an open goal: when the task you are decomposing is a large `work` or `defect` task rather than a goal, create the subtasks as standalone tasks and ask a human to arrange them in the board UI — see [Adding Tasks to Existing Goals](https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/TASK-WRITING-GUIDE.md#adding-tasks-to-existing-goals). Never recreate the goal as a new one
4. Once the child tasks sit under the goal and in Ready, claim the first child task and re-enter this workflow at Step 1

**Do NOT implement goals directly. Decompose first.**

### Branch B: Small Task, 0-1 Key Files

Skip exploration, planning, and review. Proceed directly to Step 4 (Implementation).

### Branch C: All Other Tasks (medium+, OR 2+ key_files)

#### Claude Code: Dispatch Subagents

1. **Dispatch `stride:task-explorer`** with the task's `key_files`, `patterns_to_follow`, `where_context`, and `testing_strategy`. Wait for the result. Read and use the explorer's output -- it tells you what exists, what patterns to follow, and what to reuse.

2. **If medium+ OR 3+ key_files OR 3+ acceptance criteria lines:** Dispatch a **Plan** subagent with the explorer's output, `acceptance_criteria`, `testing_strategy`, `pitfalls`, and `verification_steps`. Follow the resulting plan during implementation.

#### Other Environments: Manual Exploration

1. Read each file in `key_files` to understand current state
2. Search for patterns mentioned in `patterns_to_follow`
3. Find related test files
4. For medium+ tasks, outline your implementation approach before coding

After completing manual exploration, record the outcome as the `explorer_result` skip-form in the Step 8 payload: set `dispatched: false`, `reason: "self_reported_exploration"`, and a substantive `summary` (40+ non-whitespace characters) of what you read and which patterns you identified. See `stride-completing-tasks` for the exact shape.

---

## Step 4: Implementation

**Now write code.** Use the explorer output and plan (if generated) to guide your work.

Follow:
- `acceptance_criteria` -- your definition of done
- `patterns_to_follow` -- replicate existing patterns
- `pitfalls` -- avoid what the task author warned about
- `testing_strategy` -- write the tests specified
- `key_files` -- modify the files listed

**This is the only step where you write code. All other steps are setup, verification, or completion.**

---

## Step 5: Invoke Development Guidelines

**Before considering implementation complete, invoke the `stride-development-guidelines` skill** (if working in the Stride codebase). This ensures code quality gates are met before proceeding to review.

---

## Step 6: Code Review (Decision Matrix)

**Check the decision matrix from Step 3.** If the task is medium+ OR has 2+ key_files, review is required.

### Claude Code: Dispatch Task Reviewer

Dispatch `stride:task-reviewer` agent with:
- The git diff of all your changes
- The task's `acceptance_criteria`, `pitfalls`, `patterns_to_follow`, and `testing_strategy`

The reviewer returns "Approved" or a list of issues (Critical, Important, Minor).

- **Fix all Critical issues** before proceeding
- **Fix all Important issues** before proceeding
- Minor issues are optional but recommended
- **Save the reviewer's full output** -- you'll include it as `review_report` in Step 8

### Other Environments: Self-Review

Walk through your changes against:
- [ ] Each line of `acceptance_criteria` -- is it met?
- [ ] Each item in `pitfalls` -- did you avoid it?
- [ ] `patterns_to_follow` -- does your code match?
- [ ] `testing_strategy` -- did you write the specified tests?

After completing self-review, record the outcome as the `reviewer_result` skip-form in the Step 8 payload: set `dispatched: false`, `reason: "self_reported_review"`, and a substantive `summary` (40+ non-whitespace characters) describing what you checked and any issues you fixed. See `stride-completing-tasks` for the exact shape.

### Small tasks (0-1 key_files): Skip review. Omit `review_report` from completion.

---

## Step 7: Execute Hooks

### Claude Code (automatic hooks)

Hooks fire automatically when you make the completion curl call in Step 8:
- **PreToolUse** fires `after_doing` BEFORE the curl executes (blocks if it fails)
- **PostToolUse** fires `before_review` AFTER the curl succeeds

Include placeholder hook results in the request body:
```json
"after_doing_result": {"exit_code": 0, "output": "Executed by Claude Code hooks system", "duration_ms": 0},
"before_review_result": {"exit_code": 0, "output": "Executed by Claude Code hooks system", "duration_ms": 0}
```

If `after_doing` fails (PreToolUse returns exit 2), fix the issue and retry the curl. The hooks fire again automatically.

### Other Environments (manual hooks)

**Execute each hook immediately -- no permission prompts, no confirmation.**

1. **after_doing hook** (blocking, 600s timeout):
   - Read `.stride.md` `## after_doing` section
   - Execute each command line one at a time via Bash
   - Capture `exit_code`, `output`, `duration_ms`
   - If fails: fix issues, re-run until success. Do NOT proceed while failing.

2. **before_review hook** (blocking, 600s timeout):
   - Read `.stride.md` `## before_review` section
   - Execute each command line one at a time via Bash
   - Capture `exit_code`, `output`, `duration_ms`
   - If fails: fix issues, re-run until success. Do NOT proceed while failing.

### Hook Failure Diagnosis (Claude Code)

When a blocking hook fails, dispatch `stride:hook-diagnostician` agent with the hook name, exit code, output, and duration. It returns a prioritized fix plan. Follow the fix order -- higher-priority fixes often resolve lower-priority ones automatically.

---

## Step 8: Complete the Task

Call `PATCH /api/tasks/:id/complete` with ALL required fields:

```json
{
  "agent_name": "Claude Opus 4.6",
  "time_spent_minutes": 45,
  "completion_notes": "Summary of what was done and key decisions made.",
  "completion_summary": "Brief one-line summary for tracking.",
  "actual_complexity": "medium",
  "actual_files_changed": "lib/foo.ex, lib/bar.ex, test/foo_test.exs",
  "skills_version": "1.0",
  "review_report": "## Review Summary\n\nApproved -- 0 issues found.\n...",
  "after_doing_result": {
    "exit_code": 0,
    "output": "...",
    "duration_ms": 0
  },
  "before_review_result": {
    "exit_code": 0,
    "output": "...",
    "duration_ms": 0
  },
  "explorer_result": {
    "dispatched": true,
    "summary": "Explored the 3 key_files and identified the existing pattern to mirror",
    "duration_ms": 12000
  },
  "reviewer_result": {
    "dispatched": true,
    "summary": "Reviewed the diff against all acceptance criteria and pitfalls",
    "duration_ms": 8000,
    "acceptance_criteria_checked": 5,
    "issues_found": 0
  },
  "workflow_steps": [
    {"name": "explorer",       "dispatched": true,  "duration_ms": 12450},
    {"name": "planner",        "dispatched": true,  "duration_ms": 8200},
    {"name": "implementation", "dispatched": true,  "duration_ms": 1820000},
    {"name": "reviewer",       "dispatched": true,  "duration_ms": 15300},
    {"name": "after_doing",    "dispatched": true,  "duration_ms": 45678},
    {"name": "before_review",  "dispatched": true,  "duration_ms": 2340}
  ]
}
```

**Required fields:**
| Field | Type | Notes |
|---|---|---|
| `agent_name` | string | Your agent name |
| `time_spent_minutes` | integer | Actual time spent |
| `completion_notes` | string | What was done |
| `completion_summary` | string | Brief summary |
| `actual_complexity` | enum | "small", "medium", or "large" |
| `actual_files_changed` | string | Comma-separated paths (NOT an array) |
| `after_doing_result` | object | `{exit_code, output, duration_ms}` |
| `before_review_result` | object | `{exit_code, output, duration_ms}` |
| `explorer_result` | object | `stride:task-explorer` dispatch result or skip-form — see `stride-completing-tasks` for full shape and skip-reason enum |
| `reviewer_result` | object | `stride:task-reviewer` dispatch result or skip-form — see `stride-completing-tasks` for full shape and skip-reason enum |
| `workflow_steps` | array | Six-entry telemetry array — see **Workflow Telemetry** section below |

**Optional fields:**
| Field | Type | Notes |
|---|---|---|
| `review_report` | string | Include when task-reviewer ran; omit when skipped |
| `skills_version` | string | From SKILL.md frontmatter |

---

## Step 9: Post-Completion Decision

### If `needs_review=true`:
1. Task moves to Review column
2. **STOP.** Wait for human reviewer to approve/reject.
3. When approved, execute the `after_review` hook first, then call `PATCH /api/tasks/:id/mark_reviewed` with its result as `after_review_result`
4. When changes are requested or the task is rejected, do **not** execute `after_review`. Call `PATCH /api/tasks/:id/mark_reviewed` with a [placeholder `after_review_result`](https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/patch_tasks_id_mark_reviewed.md#placeholder-result-for-changes-requested-or-rejected) and the task moves back to Doing
5. On approval the task moves to Done. If the approving `/mark_reviewed` response's `hooks` list includes `after_goal`, run it now (see "If this completion finished a goal's last child task" below)

### If `needs_review=false`:
1. Task moves to Done immediately
2. Execute `after_review` hook (automatic in Claude Code, manual in other environments)
3. If the `/complete` response's `hooks` list includes `after_goal`, run it and report it before you go on (see "If this completion finished a goal's last child task" below)
4. **Loop back to Step 1** -- claim the next task and repeat the full workflow

**Do not ask the user whether to continue. Do not ask "Should I claim the next task?" Just proceed.**

### If this completion finished a goal's last child task: run `after_goal`

When the task you just finished was the last open child of a goal, the server appends a fifth hook, `after_goal`, to the `hooks` list of the response that finished it: the `/complete` response when `needs_review=false`, or the `/mark_reviewed` response that approved it when `needs_review=true`. Check the `hooks` list on both responses. A changes-requested or rejected `/mark_reviewed` response has no `hooks` list, and `PATCH /api/tasks/:id/mark_done` never delivers `after_goal`.

When `after_goal` is in the list:

1. Execute the `## after_goal` section of `.stride.md` (blocking, with the timeout the server sends), one line at a time, capturing `exit_code`, `output` and `duration_ms`. An empty section did no work: report it as `{"exit_code": 0, "output": "", "duration_ms": 0}`
2. Report the result with `PATCH /api/tasks/:id/after_goal`, where `:id` is the **goal**, not the child task. The three fields sit at the top level of the body and all three are required
3. A report with `exit_code: 0` moves the goal to Done. Any other exit code is recorded and the goal stays where it is: fix the problem, run the section again and report again

The server never runs your section, so anything it does, such as a push, happens only if you run it. Completing the last child also starts a five-minute grace window, after which the server moves the goal to Done itself if no report has arrived. After a failed report the goal stays out of Done until you report a success or a person marks it as finished. Do this before you loop back to Step 1. The request body, the curl example and how to find the goal when the human approved from the Review queue are in `stride-completing-tasks` under "The after_goal Hook (Last Task of a Goal)"; the endpoint reference is [PATCH /api/tasks/:id/after_goal](https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/patch_tasks_id_after_goal.md).

---

## Workflow Telemetry: The `workflow_steps` Array

Every task completion **must** include a `workflow_steps` array in the `PATCH /api/tasks/:id/complete` payload. This array records which workflow phases ran (or were intentionally skipped) during the task. It is how Stride measures workflow adherence, spots shortcuts, and aggregates telemetry across agents and plugins.

**Build the array incrementally as you progress through the workflow.** Each time you complete a phase — or legitimately skip one per the decision matrix — append one entry. Submit the completed six-entry array in Step 8.

### Step Name Vocabulary

The `name` field must be one of these six values. Do not invent new names — consistency across plugins is the only reason telemetry can be aggregated.

| Step name | When to record it | Orchestrator step |
|---|---|---|
| `explorer` | Codebase exploration (Claude Code: `stride:task-explorer` agent; other: manual file reads) | Step 3 |
| `planner` | Implementation planning (Claude Code: `Plan` agent; other: manual outline) | Step 3 |
| `implementation` | Writing code | Step 4 |
| `reviewer` | Code review (Claude Code: `stride:task-reviewer` agent; other: self-review) | Step 6 |
| `after_doing` | The `after_doing` hook execution | Step 7 |
| `before_review` | The `before_review` hook execution | Step 7 |

### Per-Step Schema

Each element of `workflow_steps` is an object with these keys:

| Key | Type | Required | Notes |
|---|---|---|---|
| `name` | string | Always | One of the six vocabulary values above |
| `dispatched` | boolean | Always | `true` if the step ran; `false` if intentionally skipped |
| `duration_ms` | integer | When `dispatched=true` | Wall-clock time the step took, in milliseconds |
| `reason` | string | When `dispatched=false` | Short explanation of why the step was skipped |
| `reason_code` | enum | Optional, when `dispatched=false` | Machine-readable skip category (D239). Supplied **alongside** `reason`, never instead of it — the code is what the compliance dashboard aggregates, the prose is what a human reads. One of: `decision_matrix_skip`, `ran_inline`, `hook_body_empty`, `subsumed_by_task_spec`, `folded_into_prior_step`, `matrix_deviation`. A code outside that list is rejected with a `422`; omitting the key entirely is always valid |

**Picking a `reason_code`:**

| Code | Use when |
|---|---|
| `decision_matrix_skip` | The Step 3 decision matrix says this task's row skips this step |
| `ran_inline` | The step's work was performed, but in the main loop rather than by a dispatched subagent |
| `hook_body_empty` | Plugin mode: the `.stride.md` section body is empty, so the hook is a no-op (only `after_doing` / `before_review`) |
| `subsumed_by_task_spec` | The task specification already settled what this step would have decided |
| `folded_into_prior_step` | An earlier step already produced this step's output — most often an explorer that returned a complete plan |
| `matrix_deviation` | The matrix called for this step and it was deliberately not run |

`matrix_deviation` is the one code that records **non-compliance**, and that is exactly why it exists: when the matrix called for a step you did not run, say so with this code rather than reaching for `decision_matrix_skip`, which would dress a deviation up as a sanctioned skip. The prose in `reason` should then explain what drove the deviation.

`name` is deliberately **not** constrained to the six values — persisted data carries a second step vocabulary from another runtime, so rejecting it would `422` that runtime's completions. Use the canonical six anyway; an invented name aggregates as its own row.

### End-of-Workflow Example (full dispatch)

A medium-complexity task that exercised every phase:

```json
"workflow_steps": [
  {"name": "explorer",       "dispatched": true, "duration_ms": 12450},
  {"name": "planner",        "dispatched": true, "duration_ms": 8200},
  {"name": "implementation", "dispatched": true, "duration_ms": 1820000},
  {"name": "reviewer",       "dispatched": true, "duration_ms": 15300},
  {"name": "after_doing",    "dispatched": true, "duration_ms": 45678},
  {"name": "before_review",  "dispatched": true, "duration_ms": 2340}
]
```

### End-of-Workflow Example (small task, decision matrix skips)

A small task with 0-1 key_files that legitimately skipped exploration, planning, and review per the decision matrix in Step 3:

```json
"workflow_steps": [
  {"name": "explorer",       "dispatched": false, "reason_code": "decision_matrix_skip",
   "reason": "Decision matrix: small task, 0-1 key_files"},
  {"name": "planner",        "dispatched": false, "reason_code": "decision_matrix_skip",
   "reason": "Decision matrix: small task, 0-1 key_files"},
  {"name": "implementation", "dispatched": true,  "duration_ms": 620000},
  {"name": "reviewer",       "dispatched": false, "reason_code": "decision_matrix_skip",
   "reason": "Decision matrix: small task, 0-1 key_files"},
  {"name": "after_doing",    "dispatched": true,  "duration_ms": 38200},
  {"name": "before_review",  "dispatched": true,  "duration_ms": 1900}
]
```

### Rules

- Always include **all six** step names. Skipped steps are recorded with `dispatched: false` — never omitted.
- Record entries in the order the steps occurred in the workflow (the order listed in the vocabulary table above).
- When `dispatched: false`, the `reason` must describe **why** the step was skipped (e.g., decision matrix rule, task metadata, platform constraint) — not merely restate that it was skipped.
- Add `reason_code` next to that prose whenever one of the six categories fits. Without it the entry still validates, but it lands in the compliance breakdown as its own one-row bucket rather than aggregating with every other skip of the same kind.
- A missing `workflow_steps` array, or one with fewer than six entries, indicates an incomplete telemetry record.

---

## Explorer and Reviewer Result Rollout

Every `/complete` payload **must** include `explorer_result` and `reviewer_result` as top-level objects. Both are pre-validated by `Kanban.Tasks.CompletionValidation` on the server. The full shape (dispatched-subagent vs. self-reported skip), the 40-character non-whitespace summary rule, and the five-value skip-reason enum live in the `stride-completing-tasks` skill — this orchestrator does not duplicate them.

The server enforces these fields according to the `:strict_completion_validation` setting. A production server defaults to strict; other environments default to grace. `STRIDE_STRICT_COMPLETION_VALIDATION=true` or `=false` overrides the default:

| Phase | Server behavior | Agent impact |
|---|---|---|
| **Grace (default outside production)** | Missing or invalid results log a structured warning and the request succeeds | Emit the fields correctly anyway; production rejects them |
| **Strict (production default)** | Missing or invalid results return `422` with a `failures` list | Any agent not emitting valid fields is locked out of completion |

**Why this matters for the orchestrator:** Steps 3 (explorer dispatch) and 6 (reviewer dispatch) already capture the durations and summaries needed for these fields. Persist those into `explorer_result` and `reviewer_result` in the Step 8 payload. When the decision matrix skips a step — or when you self-explore/self-review — submit the skip form with a reason from the enum and a substantive summary explaining what you did instead. See `stride-completing-tasks` for the exact shape, rejection examples, and minimum-length rule.

**Other Environments note:** If you manually explored in Step 3 or self-reviewed in Step 6, use `reason: "self_reported_exploration"` and `reason: "self_reported_review"` respectively — **not** `no_subagent_support`. You did the work; you just did it inline. The skip-reason reflects who performed the check, not whether subagents exist. Use `no_subagent_support` only when the step was genuinely skipped (e.g., decision matrix skipped review for a small 0-1 key_files task).

---

## Edge Cases

### Hook failure mid-workflow
- Blocking hooks (`after_doing`, `before_review`) must pass before completion
- Fix the root cause, re-run the hook, then proceed
- In Claude Code, dispatch `stride:hook-diagnostician` for complex failures
- Never skip a blocking hook or call complete with a failed hook result

### Task that needs_review=true
- Stop after Step 8. Do not claim the next task.
- The human reviewer will handle the review cycle.
- You may be asked to make changes based on review feedback -- if so, re-enter at Step 4.

### Goal type tasks
- Goals are decomposed, not implemented directly
- The decomposer proposes child tasks; create them under the goal with `parent_goal` (see Step 3 Branch A) -- then claim and work those individually
- Each child task follows this full workflow independently

### Skills update required
- If any API response includes `skills_update_required`, run `/plugin update stride` and retry

---

## Complete Workflow Flowchart

```
STEP 0: Prerequisites
  .stride_auth.md exists? --> NO --> Ask user
  .stride.md exists?      --> NO --> Ask user
  |
  v
STEP 1: Task Discovery
  GET /api/tasks/next
  Review task details
  Needs enrichment? --> YES --> Invoke stride-enriching-tasks
  |
  v
STEP 2: Claim
  [Claude Code] POST /api/tasks/claim (hooks auto-fire)
  [Other]       Execute before_doing manually, then POST claim
  |
  v
STEP 3: Explore (Decision Matrix)
  Goal/large undecomposed? --> Decompose --> Create children with parent_goal --> Claim first child --> Step 1
  Small, 0-1 key_files?   --> Skip to Step 4
  Otherwise:
    [Claude Code] Dispatch task-explorer, optionally Plan agent
    [Other]       Read key_files, search patterns manually
  |
  v
STEP 4: Implement
  Write code using explorer output, plan, acceptance criteria
  Follow patterns_to_follow, avoid pitfalls
  |
  v
STEP 5: Development Guidelines
  Invoke stride-development-guidelines (if applicable)
  |
  v
STEP 6: Code Review (Decision Matrix)
  Small, 0-1 key_files? --> Skip to Step 7
  Otherwise:
    [Claude Code] Dispatch task-reviewer, fix Critical/Important issues
    [Other]       Self-review against acceptance criteria
  |
  v
STEP 7: Execute Hooks
  [Claude Code] Automatic -- just make the curl call in Step 8
  [Other]       Execute after_doing (600s), then before_review (600s)
  Hook fails?   --> Fix, re-run, do NOT proceed
  |
  v
STEP 8: Complete
  PATCH /api/tasks/:id/complete with ALL required fields
  |
  v
STEP 9: Post-Completion
  after_goal in hooks? --> Run after_goal, PATCH the goal's after_goal result
  needs_review=true?   --> STOP, wait for human
  needs_review=false?  --> Execute after_review, loop to Step 1
```

---

## Platform Summary

| Capability | Claude Code | Cursor / Windsurf / Continue / Kimi Code |
|---|---|---|
| Hook execution | Automatic (hooks.json) | Manual (read .stride.md, run via Bash) |
| Task exploration | Dispatch `stride:task-explorer` agent | Read key_files manually |
| Implementation planning | Dispatch Plan agent | Outline approach manually |
| Code review | Dispatch `stride:task-reviewer` agent | Self-review against criteria |
| Hook failure diagnosis | Dispatch `stride:hook-diagnostician` | Debug manually |
| Goal decomposition | Dispatch `stride:task-decomposer` agent | Break down manually; create the children under the goal with `parent_goal` |

**Both platforms follow the same step sequence.** The difference is HOW each step is executed (subagent dispatch vs manual work), not WHETHER it's executed.

---

## Failure Modes This Skill Prevents

| Failure Mode | Old Pattern | This Skill |
|---|---|---|
| Forgot to explore | Agent skipped stride-subagent-workflow | Step 3 is inline -- can't be missed |
| Forgot to review | Agent jumped to completion | Step 6 is inline -- can't be missed |
| Wrong API fields | Agent guessed from memory | Step 8 has the exact format |
| Skipped hooks | Agent called complete directly | Step 7 blocks Step 8 |
| Asked user permission | Agent prompted between steps | Automation notice says don't |
| Speed over process | Agent optimized for throughput | Every step is framed as mandatory |

---

## Quick Reference Card

```
CLAUDE CODE WORKFLOW:
├─ 0. Prerequisites: .stride_auth.md + .stride.md exist
├─ 1. Discovery: GET /api/tasks/next, review task, enrich if needed
├─ 2. Claim: POST /api/tasks/claim (hooks auto-fire via hooks.json)
├─ 3. Explore (check decision matrix):
│     ├─ Goal/large undecomposed → Dispatch task-decomposer → Create children with parent_goal → Claim first child
│     ├─ Small, 0-1 key_files → Skip to Step 4
│     └─ Otherwise → Dispatch task-explorer (+ Plan agent if medium+)
├─ 4. Implement: Write code using explorer/plan output
├─ 5. Dev Guidelines: Invoke stride-development-guidelines
├─ 6. Review (check decision matrix):
│     ├─ Small, 0-1 key_files → Skip to Step 7
│     └─ Otherwise → Dispatch task-reviewer, fix issues
├─ 7. Hooks: Automatic via hooks.json (fires on curl call)
├─ 8. Complete: PATCH /api/tasks/:id/complete with ALL fields
└─ 9. Loop: after_goal if in hooks list | needs_review=false → Step 1 | needs_review=true → STOP

OTHER ENVIRONMENTS (Cursor, Windsurf, Continue, Kimi Code):
├─ 0. Prerequisites: .stride_auth.md + .stride.md exist
├─ 1. Discovery: GET /api/tasks/next, review task, enrich if needed
├─ 2. Claim: Execute before_doing manually, then POST /api/tasks/claim
├─ 3. Explore (check decision matrix):
│     ├─ Goal/large undecomposed → Break down manually → Create children with parent_goal → Claim first child
│     ├─ Small, 0-1 key_files → Skip to Step 4
│     └─ Otherwise → Read key_files, search patterns, outline approach
├─ 4. Implement: Write code using task metadata as guide
├─ 5. Dev Guidelines: Invoke stride-development-guidelines
├─ 6. Review (check decision matrix):
│     ├─ Small, 0-1 key_files → Skip to Step 7
│     └─ Otherwise → Self-review against acceptance criteria + pitfalls
├─ 7. Hooks: Execute after_doing (600s) + before_review (600s) manually
├─ 8. Complete: PATCH /api/tasks/:id/complete with ALL fields + hook results
└─ 9. Loop: after_goal if in hooks list | needs_review=false → Step 1 | needs_review=true → STOP

DECISION MATRIX QUICK CHECK:
  small + 0-1 key_files  → Skip explore, plan, review
  small + 2+ key_files   → Explore + Review
  medium/large           → Explore + Plan + Review
  goal/undecomposed      → Decompose first
```

---

## Red Flags -- STOP

If you catch yourself thinking any of these, go back to the decision matrix:

- "This is straightforward, I'll skip exploration" -- Medium+ tasks ALWAYS explore
- "I know the codebase" -- The task has specific pitfalls you haven't read yet
- "Review will slow me down" -- Review catches what tests can't
- "I'll just run the hooks and complete" -- Did you explore? Did you review?
- "This step doesn't apply to me" -- Check the decision matrix, not your intuition

**The workflow IS the automation. Follow every step.**
