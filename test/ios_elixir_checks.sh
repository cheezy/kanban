#!/usr/bin/env bash
# Runs the Phoenix checks an iOS or Android task needs. The iOS hook set
# (.ios_dev.md) runs it before each task commit, and the Android hook set
# (.android_dev.md) runs it through test/android_checks.sh.
#
# A task that changed only mobile/, the app workflows (ios.yml, ios-rerun.yml,
# ios-release.yml, android.yml, android-rerun.yml and android-release.yml) and the
# stride-ios and stride-android skills (each core and its topic skills) runs the
# ExUnit tests that read those files. Nothing in the Phoenix app reads the
# skills, which every app task adds its lessons to. A task that also changed
# the app's strings (the msgid lists, msgids.ex and one *_msgids.ex per
# screen, the mobile gettext files and the strings test) or one of the guard
# tests below runs the same tests, plus the format check and credo on the
# Elixir files among them: nothing in the web app reads the mobile domain. A
# task that also changed docs/**/*.md or README.md, or one of the tests that
# read them, adds the doc guards. Any other change, or a change set that cannot
# be read, runs the whole partitioned suite, the format check, credo and
# sobelow, as the Stride hook set does.
#
# The change set is everything since the task's branch left main, committed or
# not, untracked files included. .stride.md is left out because ios_dev.sh
# and android_dev.sh copy over it. The after_goal hook still runs the whole
# suite before a push.
set -u

cd "$(dirname "$0")/.." || exit 1

# Every test file that reads mobile/ or an app workflow. android.yml counts as
# part of the mobile apps only because the tests that read it are listed here. The hook contract test fails
# when a test reads them and is not listed.
guards=(
  test/kanban/mobile
  test/kanban/android_break_it_test.exs
  test/kanban/android_hook_scripts_test.exs
  test/kanban/android_release_scripts_test.exs
  test/kanban/android_release_test.exs
  test/kanban/app_workflows_test.exs
  test/kanban/claude_skill_gate_test.exs
  test/kanban/docs_relative_links_test.exs
  test/kanban/ios_hook_scripts_test.exs
  test/kanban/ios_privacy_manifests_test.exs
  test/kanban/ios_release_fastfile_test.exs
  test/kanban/ios_release_scripts_test.exs
  test/kanban/ios_release_test.exs
  test/kanban/me_agents_docs_test.exs
  test/kanban/mobile_api_docs_test.exs
  test/kanban/repository_layout_test.exs
  test/kanban/stride_hooks_contract_test.exs
  test/kanban_web/controllers/api/mobile_fixtures_test.exs
  test/kanban_web/controllers/api/open_api_contract_test.exs
  test/mix/ios
  test/mix/ios_test.exs
  test/mix/tasks/android
  test/mix/tasks/ios
  test/mix/tasks/mobile
)

# Every other test file that reads docs/ or README.md. They run, after the
# guards, only when a doc or one of them changed. The hook contract test fails
# when a test reads them and is in neither list.
doc_guards=(
  test/kanban/ad_measurement_docs_test.exs
  test/kanban/admin_docs_plan_gating_test.exs
  test/kanban/attachments/runtime_config_test.exs
  test/kanban/attachments/task_attachment_test.exs
  test/kanban/audit_log/signed_export/readme_test.exs
  test/kanban/audit_log/signed_export_test.exs
  test/kanban/audit_log_streaming_docs_test.exs
  test/kanban/audit_stream/batch_size_docs_test.exs
  test/kanban/audit_stream/retry_docs_test.exs
  test/kanban/audit_stream/scheduler_test.exs
  test/kanban/audit_stream/test_event_docs_test.exs
  test/kanban/blog_docs_test.exs
  test/kanban/docs_index_test.exs
  test/kanban/forbidden_task_fields_docs_test.exs
  test/kanban/forecasts/forecasting_docs_test.exs
  test/kanban/heartbeat_docs_test.exs
  test/kanban/hook_outcome_docs_test.exs
  test/kanban/imports/agent_commands_test.exs
  test/kanban/imports/sources/jira_cloud_boards_test.exs
  test/kanban/legal_holds/export_readme_test.exs
  test/kanban/live_agent_view_docs_test.exs
  test/kanban/live_agent_view_wall_docs_test.exs
  test/kanban/mcp_docs_test.exs
  test/kanban/programs_docs_test.exs
  test/kanban/push/android_message_docs_test.exs
  test/kanban/readme_plan_claims_test.exs
  test/kanban/release_test.exs
  test/kanban/repo_log_redaction_test.exs
  test/kanban/retention_and_legal_hold_docs_test.exs
  test/kanban/session_signal_docs_test.exs
  test/kanban/tasks/path_safety_test.exs
  test/kanban/telemetry/audit_stream_events_test.exs
  test/kanban/telemetry_docs_test.exs
  test/kanban_web/components/marketing_components_test.exs
  test/kanban_web/controllers/api/agent/endpoint_docs_test.exs
  test/kanban_web/controllers/api/agent/schema_doc_test.exs
  test/kanban_web/controllers/api/agent_controller_test.exs
  test/kanban_web/controllers/api/agent_json_test.exs
  test/kanban_web/controllers/api/api_docs_coverage_test.exs
  test/kanban_web/controllers/api/doc_examples_enum_test.exs
  test/kanban_web/controllers/api/error_docs_test.exs
  test/kanban_web/controllers/api/me/agent_row_text_test.exs
  test/kanban_web/controllers/api/me/program_controller_test.exs
  test/kanban_web/controllers/api/me/review_file_test.exs
  test/kanban_web/controllers/api/me/target_controller_test.exs
  test/kanban_web/controllers/api/task_controller_test.exs
  test/kanban_web/controllers/api/task_fields_projection_test.exs
  test/kanban_web/controllers/attachment_response_test.exs
  test/kanban_web/controllers/docs_controller_test.exs
  test/kanban_web/controllers/org_audit_log_export_controller_test.exs
  test/kanban_web/controllers/page_controller_test.exs
  test/kanban_web/controllers/privacy_meta_pixel_test.exs
  test/kanban_web/docs_test.exs
  test/kanban_web/live/admin/feature_flag_live/index_test.exs
  test/kanban_web/live/resources_live/how_to_data_test.exs
  test/kanban_web/og_images_test.exs
  test/kanban_web/self_hosted_fonts_test.exs
  test/kanban_web/seo_noindex_test.exs
  test/mix/tasks/kanban/og_images_test.exs
  test/support/jira_fixtures_test.exs
)

# The Elixir files among the string and guard test changes, for the format
# check and credo.
string_sources=()
docs_changed=0

# Whether a path is one of the listed files or inside a listed folder.
listed() {
  local path="$1" entry
  shift
  for entry in "$@"; do
    case "$path" in
      "$entry" | "$entry"/*) return 0 ;;
    esac
  done
  return 1
}

# An Elixir file that still exists goes to the format check and credo.
add_source() {
  case "$1" in
    *.ex | *.exs) if [ -f "$1" ]; then string_sources+=("$1"); fi ;;
  esac
}

ios_only() {
  local base paths path
  base="$(git merge-base main HEAD)" || return 1
  paths="$(git diff --name-only --no-renames "$base" -- . ':(exclude).stride.md' \
    && git ls-files --others --exclude-standard)" || return 1

  while IFS= read -r path; do
    case "$path" in
      '' | mobile/* | .github/workflows/ios.yml | .github/workflows/ios-rerun.yml | .github/workflows/ios-release.yml | .github/workflows/android.yml | .github/workflows/android-rerun.yml | .github/workflows/android-release.yml | .claude/skills/stride-ios/* | .claude/skills/stride-ios-*/* | .claude/skills/stride-android/* | .claude/skills/stride-android-*/*) ;;
      priv/gettext/mobile.pot | priv/gettext/*/LC_MESSAGES/mobile.po) ;;
      docs/*.md | README.md) docs_changed=1 ;;
      lib/kanban/mobile/strings/msgids.ex | lib/kanban/mobile/strings/*_msgids.ex) add_source "$path" ;;
      *)
        if listed "$path" "${guards[@]}"; then
          add_source "$path"
        elif listed "$path" "${doc_guards[@]}"; then
          docs_changed=1
          add_source "$path"
        else
          echo "== $path is outside mobile/, so the whole Phoenix suite runs"
          return 1
        fi
        ;;
    esac
  done <<< "$paths"
  return 0
}

export MIX_ENV=test

if ios_only; then
  tests=("${guards[@]}")
  if [ "$docs_changed" -eq 1 ]; then
    echo "== the docs or a test that reads them changed, so the tests that read docs/ and README.md run too"
    tests+=("${doc_guards[@]}")
  fi
  echo "== only the mobile apps, their strings, their guard tests and the docs changed, so the tests that read them run"
  mix test --warnings-as-errors "${tests[@]}" || exit 1
  [ "${#string_sources[@]}" -eq 0 ] && exit 0
  mix format --check-formatted "${string_sources[@]}" || exit 1
  exec mix credo --strict "${string_sources[@]}"
fi

bash test/partitioned_test.sh --warnings-as-errors || exit 1
mix format --check-formatted || exit 1
mix credo --strict || exit 1
mix sobelow --config
