"""Check a Stride completion payload against the stride-completing-tasks
contract (plugin 1.89.0 reference.md, "REQUIRED BODY"). Exit 1 on any gap."""
import json
import sys

REASONS = {"no_subagent_support", "small_task_0_1_key_files", "trivial_change_docs_only",
           "self_reported_exploration", "self_reported_review"}
CODES = {"decision_matrix_skip", "ran_inline", "hook_body_empty", "subsumed_by_task_spec",
         "folded_into_prior_step", "matrix_deviation"}
STEPS = ["explorer", "planner", "implementation", "reviewer", "after_doing", "before_review"]
COMPLEXITY = {"small", "medium", "large"}

d = json.load(open(sys.argv[1]))
bad = []


def need(cond, msg):
    if not cond:
        bad.append(msg)


def text(v, n=1):
    return isinstance(v, str) and len("".join(v.split())) >= n


for k in ["agent_name", "completion_notes", "completion_summary", "actual_files_changed"]:
    need(text(d.get(k)), f"{k} missing or blank")
need(isinstance(d.get("time_spent_minutes"), int) and d["time_spent_minutes"] > 0, "time_spent_minutes")
need(d.get("actual_complexity") in COMPLEXITY, "actual_complexity not small|medium|large")
need(d.get("skills_version") == "1.0", "skills_version must be \"1.0\"")
for h in ["after_doing_result", "before_review_result"]:
    r = d.get(h) or {}
    need(r.get("exit_code") == 0 and isinstance(r.get("output"), str) and isinstance(r.get("duration_ms"), int), f"{h} shape")

e = d.get("explorer_result") or {}
need(text(e.get("summary"), 40), "explorer_result.summary under 40 chars")
if e.get("dispatched") is True:
    need(isinstance(e.get("duration_ms"), int), "explorer_result.duration_ms")
else:
    need(e.get("dispatched") is False and e.get("reason") in REASONS, "explorer_result skip reason not in enum")

r = d.get("reviewer_result") or {}
need(text(r.get("summary"), 40), "reviewer_result.summary under 40 chars")
if r.get("dispatched") is True:
    for k in ["duration_ms", "issues_found", "acceptance_criteria_checked"]:
        need(isinstance(r.get(k), int), f"reviewer_result.{k}")
    for k in ["schema_version", "status"]:
        need(text(r.get(k)), f"reviewer_result.{k}")
    need(isinstance(r.get("issue_counts"), dict), "reviewer_result.issue_counts")
    for k in ["issues", "acceptance_criteria", "project_checks"]:
        need(isinstance(r.get(k), list), f"reviewer_result.{k}")
    for k in ["testing_strategy", "patterns", "pitfalls", "security_considerations"]:
        need(isinstance(r.get(k), dict) and "status" in r[k], f"reviewer_result.{k}")
    need(r.get("issues_found") == len(r.get("issues", [])), "issues_found != len(issues)")
    need(r.get("acceptance_criteria_checked") == len(r.get("acceptance_criteria", [])), "acceptance_criteria_checked != len")
    need(text(d.get("review_report")), "review_report missing though the reviewer ran")
else:
    need(r.get("dispatched") is False and r.get("reason") in REASONS, "reviewer_result skip reason not in enum")

ws = d.get("workflow_steps") or []
need([s.get("name") for s in ws] == STEPS, "workflow_steps names/order")
for s in ws:
    if s.get("dispatched") is True:
        need(isinstance(s.get("duration_ms"), int), f"step {s.get('name')} duration_ms")
    else:
        need(text(s.get("reason")), f"step {s.get('name')} reason")
        need(s.get("reason_code", "decision_matrix_skip") in CODES, f"step {s.get('name')} reason_code")

if bad:
    print("REFUSED: " + "; ".join(bad))
    sys.exit(1)
print("payload ok")
