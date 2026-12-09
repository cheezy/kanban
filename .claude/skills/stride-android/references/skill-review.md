# Stride Android: skill review

Every finding the `stride-android-reviewer` agent
(`.claude/agents/stride-android-reviewer.md`) has made, kept for the next
review. The agent reads this file; read it too while writing Kotlin, so the
same finding is not made twice.

Add each new finding here in the task that fixed it: one line, with the task
id, the file and the rule, and the fix. When a finding is a line a pattern can
catch, add a rule to `lib/mix/android/lessons.ex` as well.

## Findings

None yet: the first task that runs the agent (W2826 or later) starts this
list.

## What the iOS reviews found that Kotlin can repeat

The iOS skill reviews (`.claude/skills/stride-ios/references/skill-review.md`)
found these, and each has a Kotlin form. The agent checks them:

- A view model's failure handler checks the data version as well as its
  request counter, so a failed reload never marks a newer list offline.
- A sheet or dialog that sends disables its Cancel action while sending.
- Two translated sentences are joined through one string with placeholders,
  never with `" "` or `", "`: Japanese and Chinese put no space between
  sentences.
- The expanded layout is picked by the window size class
  (`currentWindowAdaptiveInfo()`), and an unknown class gets the compact one.
- A button whose action is not built yet is disabled, never enabled with an
  empty lambda.
- One top-level composable screen or class per file; a composable two features
  share goes in `core:designsystem` under a neutral name.
- Tests: never compare a function's output with the same function; a loop
  over cases becomes a parameterized test; a wait helper fails when it times
  out; no `Thread.sleep` or `delay` to wait for state.
- A UI assertion must be able to fail: `assertDoesNotExist()` on a node a lazy
  list never composed proves nothing.
- Two kinds of node with one test tag make `onNodeWithTag` pick the wrong one.
