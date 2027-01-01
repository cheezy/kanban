#!/usr/bin/env bash
# Runs the whole ExUnit suite as parallel partitions, one VM each.
#
# Why: ExUnit runs every `async: false` module one at a time, after the
# async modules. That serial tail is more than half of the suite's time, so
# one `mix test` cannot fit the blocking hooks' budget. Each VM gets its own
# share of the test files, so the serial tail is split N ways. Every test
# still runs exactly once, with its assertions unchanged; config/test.exs
# already gives each partition its own database (kanban_test<N>).
#
# The files are shared out by time, not by number: mix test's own
# --partitions gives every third file to a VM, and one VM then took almost
# twice as long as the others (W3488). test/partition_times.txt holds the
# seconds of each file that takes 0.1 or more, serial and async apart. The
# slowest file goes first, each to the partition with the least time so far.
# Every test file is read from the disk, so one that is not in the list runs
# too, and a listed file that is gone is ignored.
#
# Each VM gets --max-cases 2 * cores / N (rounded up), so the VMs together
# run about as many async tests at once as one `mix test` does (2 * cores).
# With ExUnit's default per VM, three VMs ran three times as many, and
# timing-sensitive tests (fixed sleeps, PDF renders) failed under the load in
# two of six runs.
#
# Each VM also gets +S schedulers, (max-cases + 3) / 2 of them (3 for 4
# cases), because config/test.exs sizes the Repo pool at twice the
# schedulers online. At the default of 8 schedulers each VM opened 17
# connections, one run held 51, and two runs at once passed Postgres's
# max_connections of 100, failing every partition of both.
#
# Usage: test/partitioned_test.sh [--record-times] [mix test options...]
#   --record-times   first argument only: write test/partition_times.txt
#                    again from this run, if every partition passes. For a
#                    person to run and commit, never for a hook
#   TEST_PARTITIONS  number of VMs (default 4)
#   TEST_MAX_CASES   async tests at once in each VM (default above)
#   TEST_SCHEDULERS  schedulers in each VM, and so half its pool (default above)
#
# Runs the whole suite, so pass it options only. To run a few files, use mix
# test: a path given here would run in every partition.
#
# Exits 0 only when every partition exits 0. Each partition is reported as
# soon as it ends: a failing one's full output, a passing one's summary
# lines. If the script is killed (a hook deadline), it stops the VMs still
# running and prints the end of each one's log, so the failure is not lost.
set -u

cd "$(dirname "$0")/.." || exit 1

record=0
if [ "${1:-}" = --record-times ]; then
  record=1
  shift
  set -- --formatter ExUnit.CLIFormatter --formatter Kanban.PartitionTimesFormatter "$@"
fi

partitions="${TEST_PARTITIONS:-4}"
case "$partitions" in
  '' | *[!0-9]* | 0)
    echo "TEST_PARTITIONS must be a positive integer, got '$partitions'" >&2
    exit 2
    ;;
esac

cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)"
max_cases="${TEST_MAX_CASES:-$(((2 * cores + partitions - 1) / partitions))}"
case "$max_cases" in
  '' | *[!0-9]* | 0)
    echo "TEST_MAX_CASES must be a positive integer, got '$max_cases'" >&2
    exit 2
    ;;
esac

schedulers="${TEST_SCHEDULERS:-$(((max_cases + 3) / 2))}"
case "$schedulers" in
  '' | *[!0-9]* | 0)
    echo "TEST_SCHEDULERS must be a positive integer, got '$schedulers'" >&2
    exit 2
    ;;
esac

export MIX_ENV=test

# Compile once before the VMs start, so they never compile _build/test at
# the same time.
mix compile --warnings-as-errors || exit 1

logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT

# The test files, and the .ex and .exs files that mix test would warn about
# because their names do not end in _test.exs: given one of those, mix still
# warns, and --warnings-as-errors still fails.
find test -type f \( -name '*_test.exs' -o \
  \( \( -name '*.ex' -o -name '*.exs' \) ! -name '*_helper.exs' ! -path 'test/support/*' \) \) |
  LC_ALL=C sort > "$logs/all"

times=test/partition_times.txt
[ -f "$times" ] || times=/dev/null

# Each VM runs its async modules first and its serial ones after them, so the
# two kinds of seconds are shared out on their own: a file with serial tests goes
# to the partition with the fewest serial seconds so far, any other file to the
# one with the fewest async seconds. A file with no known time took under 0.1 s
# when the list was written, or is new: it counts as 0.05 async seconds, which
# shares such files out evenly.
awk -F'\t' '
  known { if ($0 !~ /^#/) { serial[$3] = $1; async[$3] = $2 }; next }
  serial[$0] + async[$0] > 0 { printf "%.2f\t%.2f\t%s\n", serial[$0], async[$0], $0; next }
  { printf "0.00\t0.05\t%s\n", $0 }
' known=1 "$times" known=0 "$logs/all" |
  LC_ALL=C sort -t "$(printf '\t')" -k1,1nr -k2,2nr -k3 |
  awk -F'\t' -v partitions="$partitions" -v logs="$logs" '{
    least = 1
    for (i = 2; i <= partitions; i++)
      if ($1 > 0 ? serial[i] < serial[least] : async[i] < async[least]) least = i
    serial[least] += $1
    async[least] += $2
    print $3 > (logs "/" least ".files")
  }'

# A test file in no partition would never run, and nothing else would say so.
if [ ! -s "$logs/all" ] || ! cat "$logs"/*.files | LC_ALL=C sort | cmp -s - "$logs/all"; then
  echo "the test files could not be shared out over the partitions, so no test ran" >&2
  exit 1
fi

pids=()
reported=()

on_kill() {
  trap '' TERM INT
  running="$(jobs -pr)"
  # One pid per word.
  # shellcheck disable=SC2086
  [ -n "$running" ] && kill $running 2>/dev/null
  for i in $(seq 1 "$partitions"); do
    if [ "${reported[$((i - 1))]:-1}" = 0 ]; then
      echo "== partition $i/$partitions killed before it ended; the last 200 lines of its output follow"
      tail -n 200 "$logs/$i.log" 2>/dev/null
    fi
  done
  exit 143
}
trap on_kill TERM INT

left=0
for i in $(seq 1 "$partitions"); do
  # mix test with no file runs the whole suite, so a partition with none (fewer
  # files than partitions) is not started.
  if [ ! -f "$logs/$i.files" ]; then
    reported+=(1)
    pids+=(0)
    continue
  fi
  files=()
  while IFS= read -r file; do files+=("$file"); done < "$logs/$i.files"
  reported+=(0)
  PARTITION_TIMES_FILE="$logs/$i.times" MIX_TEST_PARTITION="$i" \
    ELIXIR_ERL_OPTIONS="${ELIXIR_ERL_OPTIONS:-} +S $schedulers:$schedulers" \
    mix test --max-cases "$max_cases" "$@" "${files[@]}" > "$logs/$i.log" 2>&1 &
  pids+=("$!")
  left=$((left + 1))
done

status=0
while [ "$left" -gt 0 ]; do
  for i in $(seq 1 "$partitions"); do
    pid="${pids[$((i - 1))]}"
    if [ "${reported[$((i - 1))]}" = 0 ] && ! kill -0 "$pid" 2>/dev/null; then
      if wait "$pid"; then
        echo "== partition $i/$partitions passed"
        grep -E '^(Finished in|Result:|[0-9]+ (doctests?, )?tests?,)' "$logs/$i.log"
      else
        status=1
        echo "== partition $i/$partitions FAILED; its full output follows"
        cat "$logs/$i.log"
      fi
      reported[$((i - 1))]=1
      left=$((left - 1))
    fi
  done
  [ "$left" -gt 0 ] && sleep 0.2
done

if [ "$record" = 1 ] && [ "$status" = 0 ]; then
  # A partition without times would leave its files out of the list.
  for files in "$logs"/*.files; do
    if [ ! -s "${files%.files}.times" ]; then
      echo "a partition recorded no times, so test/partition_times.txt is left as it was" >&2
      exit 1
    fi
  done
  {
    echo "# Seconds of each test file that takes 0.1 or more: serial, async, file (tabs)."
    echo "# Written by test/partitioned_test.sh --record-times; docs/hook-time-budget.md says when."
    cat "$logs"/*.times | awk -F'\t' '$1 + $2 >= 0.1' | LC_ALL=C sort -t "$(printf '\t')" -k3
  } > "$logs/new" && cp "$logs/new" test/partition_times.txt &&
    echo "== wrote test/partition_times.txt"
fi

exit "$status"
