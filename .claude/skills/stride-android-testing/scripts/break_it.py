#!/usr/bin/env python3
"""Run an Android task's break-its from one data file, in a scratch copy of the
repository, and write the task's break-it record.

Usage, from the repository root:

    python3 -I .claude/skills/stride-android-testing/scripts/break_it.py BREAKS.json
        [--copy DIR] [--only ID ...] [--dry-run] [--root DIR] [--record PATH]

BREAKS.json:

    {"task": "W2832",
     "breaks": [
       {"id": "pill-passed",
        "file": "mobile/android/.../VerdictPill.kt", "old": "<text that occurs once>", "new": "<its replacement>",
        "command": "./gradlew :core:designsystem:testDebugUnitTest --tests 'com.stridelikeaboss.core.designsystem.X'",
        "tests": ["mobile/android/.../XTest.kt:42", "test/kanban/mobile/x_test.exs:70[de]"]}],
     "not_broken": [{"test": "<file>:<line>", "reason": "why it cannot be broken"}]}

A break that needs more than one change gives "edits": [{"file", "old", "new"}, ...]
in place of file, old and new. A test is "<file>:<line>" (any line of the test) or
"<file>:<line>[<row>]" for a Parameterized row or a value of an ExUnit `for`, as
JUnit or ExUnit prints it in the test's name. A test that expects an exception
other than an assertion names it: {"test": "...", "allow": ["KeyStoreException"]}.

What it does:

- Checks the whole file before running anything: each old text occurs once,
  no break edits a test or a test helper, and each test names a line of a test.
- Copies the working tree (the files git lists, tracked and untracked, not the
  ignored ones) into the copy, outside the repository, so after_doing's
  `git add -A` never sees a break. Build folders in the copy persist, so later
  runs are warm. The copy links the project's deps and starts from its
  _build/test.
- Runs each command once without a break (the baseline) and each break once.
  Gradle commands that differ only in their --tests filters share one baseline
  with every filter (W2836). A test passes when restored when it passed in the
  baseline and the restored file is byte for byte the working tree's; a restore
  that differs stops the run.
- Adds -Pksp.incremental=false and --console=plain to a ./gradlew command: KSP's
  snapshot fails every later :app run of a batch otherwise (W2828, W2829). Adds
  break_it_heap.gradle as an init script, giving every Test task a 3 GB heap:
  W2836's screenshot verifies ran out of memory in the copy.
- Reads Gradle results from the JUnit XML (unit and connected tests) and ExUnit
  results from its output.
- Refuses a failure outside the test's own lines (a break that fails a helper or
  the setup) and an exception that is not an assertion unless the test allows it
  (W2829's round 1 refused two such entries).
- Writes one entry per proven test into .stride/.break-it-<task>.json, replacing
  earlier entries for the same test and keeping the rest, in the shape the skill
  gate reads, with the test's name and a digest of its lines: the gate still
  counts the entry after an edit above the test moves it, and not after the
  test's own lines change (W2834).
- Lists, in a dry run and at the end of a run, every test the branch adds or
  changes that neither the data file nor the record names, found as the skill
  gate finds them for the task review (W2844's dry run passed, and the gate then
  refused the review for tests no break named).

Exit status: 0 when every test is proven and named, 1 when one is not, 2 when the
data file is unusable or a restore differs.
"""
import argparse
import glob
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "..", "hooks")))
import skill_gate  # noqa: E402  (the gate's own reading of where a test starts and ends)

KEY = re.compile(r"\s*(?:\./)?(.+?):(\d+)(?:\s*\[(.*)\])?\s*")
TEST_PATH = re.compile(r"(?:\A|/)test/|/src/(?:test|androidTest|testFixtures)[^/]*/")
GRADLE = re.compile(r"(?:\A|\s)\./gradlew(?:\s|\Z)")
TESTS_FILTER = re.compile(r"\s--tests[ =](?:'[^']*'|\"[^\"]*\"|\S+)")
HEAP_INIT = os.path.join(HERE, "break_it_heap.gradle")
ASSERTION = re.compile(r"Assertion|ComparisonFailure|ComposeTimeoutException|MultipleFailures")
KOTLIN_FRAME = re.compile(r"\(([\w$.-]+\.kt):(\d+)\)")
ANSI = re.compile(r"\x1b\[[0-9;]*m")
EX_HEADER = re.compile(r"^\s+\d+\) (test|doctest|property) (.*) \(([\w.]+)\)\s*$")
EX_LOCATION = re.compile(r"^\s+(\S+?\.exs?):(\d+)\s*$")
EX_FRAME = re.compile(r"^\s+(?:\([^)]*\) )?(\S+\.exs?):(\d+):")
EX_RAISE = re.compile(r"^\s*\*\* \(([\w.]+)\)")
RESULT_GLOBS = (
    "mobile/android/**/build/test-results/**/TEST-*.xml",
    "mobile/android/**/build/outputs/androidTest-results/**/TEST-*.xml",
)
MANIFEST = ".break-it-files.json"
LOGS = ".break-it-logs"


class DataError(Exception):
    pass


class RestoreError(Exception):
    pass


def read_bytes(path):
    with open(path, "rb") as f:
        return f.read()


def write_bytes(path, data):
    with open(path, "wb") as f:
        f.write(data)


def read_text(path):
    return read_bytes(path).decode("utf-8", errors="replace")


# ---------------------------------------------------------------- the data file


def load(path, root):
    with open(path, encoding="utf-8") as f:
        spec = json.load(f)
    if not isinstance(spec, dict):
        raise DataError("the data file is not a JSON object")
    task = spec.get("task")
    if not isinstance(task, str) or not re.fullmatch(r"[WDG]\d+", task):
        raise DataError('"task" must be a task id such as W2832')
    errors, breaks = [], []
    for index, raw in enumerate(spec.get("breaks") or []):
        label = str(raw.get("id") or f"breaks[{index}]")
        edits = raw.get("edits") or ([{k: raw.get(k) for k in ("file", "old", "new")}] if "file" in raw else [])
        errors += [f"{label}: {p}" for p in (edit_problem(root, e) for e in edits) if p]
        if not edits:
            errors.append(f"{label}: no file, old and new, and no edits")
        if not str(raw.get("command") or "").strip():
            errors.append(f"{label}: no command")
        tests = []
        for item in raw.get("tests") or []:
            try:
                tests.append(resolve(root, {"test": item} if isinstance(item, str) else dict(item)))
            except DataError as err:
                errors.append(f"{label}: {err}")
        if not raw.get("tests"):
            errors.append(f"{label}: no tests")
        breaks.append({"id": label, "edits": edits, "command": str(raw.get("command") or "").strip(), "tests": tests})
    ids = [b["id"] for b in breaks]
    errors += [f"{i}: the id is used twice" for i in sorted({i for i in ids if ids.count(i) > 1})]
    not_broken = []
    for item in spec.get("not_broken") or []:
        try:
            test = resolve(root, {"test": item.get("test")})
        except DataError as err:
            errors.append(f"not_broken: {err}")
            continue
        if not str(item.get("reason") or "").strip():
            errors.append(f"not_broken: {test['key']} needs a reason")
        else:
            not_broken.append({"test": test["key"], "reason": item["reason"].strip(), "name": test["name"],
                               "digest": test["digest"]})
    if errors:
        raise DataError("\n".join(errors))
    return task, breaks, not_broken


def edit_problem(root, edit):
    rel, old, new = edit.get("file"), edit.get("old"), edit.get("new")
    if not isinstance(rel, str) or not isinstance(old, str) or not old or not isinstance(new, str):
        return "an edit needs file, old (not empty) and new"
    if TEST_PATH.search(rel):
        return f"{rel} is a test or a test helper; break the product code, never the test"
    path = os.path.join(root, rel)
    if not os.path.isfile(path):
        return f"{rel} does not exist"
    count = read_bytes(path).count(old.encode())
    if count != 1:
        return f"the old text occurs {count} times in {rel}; give text that occurs once"
    return None


def resolve(root, item):
    key = str(item.get("test") or "")
    m = KEY.fullmatch(key)
    if not m:
        raise DataError(f'"{key}" is not <file>:<line> or <file>:<line>[<row>]')
    rel, line, row = m.group(1), int(m.group(2)), m.group(3)
    path = os.path.join(root, rel)
    if not os.path.isfile(path):
        raise DataError(f"{rel} does not exist")
    lines = read_text(path).split("\n")
    span = test_span(rel, lines, line)
    if not span:
        raise DataError(f"{key.strip()} is not a line of a test in {rel}")
    start, end, name = span
    allow = item.get("allow") or []
    # The digest of the test's own lines keeps the entry proven when an edit above
    # the test moves it, and asks for a new break when the test itself changes (W2834).
    digest = skill_gate.test_digest(lines, start, end)
    return {"key": key.strip(), "file": rel, "line": line, "row": row, "start": start, "end": end, "name": name,
            "allow": allow, "digest": digest}


def test_span(rel, lines, line):
    """(first line, last line, name) of the test that holds the line, or None."""
    if rel.endswith(".kt"):
        tests = skill_gate.kotlin_tests(lines)
    elif rel.endswith(".exs"):
        if 0 < line <= len(lines) and re.match(r"\s*doctest\b", lines[line - 1]):
            return line, line, "doctest"
        tests = skill_gate.exunit_tests(lines, "\n".join(lines))
    else:
        return None
    for start, end, name, _ in tests:
        if start <= line <= end:
            return start, end, name.strip("`")
    return None


# ---------------------------------------------------------------- the scratch copy


def sync(root, copy):
    """Make the copy's files the working tree's, keeping the copy's build folders."""
    os.makedirs(copy, exist_ok=True)
    listed = subprocess.run(["git", "-C", root, "ls-files", "-z", "-co", "--exclude-standard"], capture_output=True, check=True)
    files = sorted({f for f in listed.stdout.decode().split("\0") if f and os.path.lexists(os.path.join(root, f))})
    manifest = os.path.join(copy, MANIFEST)
    previous = set(json.loads(read_text(manifest))) if os.path.isfile(manifest) else set()
    for rel in files:
        copy_one(os.path.join(root, rel), os.path.join(copy, rel))
    for rel in previous - set(files):
        gone = os.path.join(copy, rel)
        if os.path.lexists(gone) and not os.path.isdir(gone):
            os.remove(gone)
    write_bytes(manifest, json.dumps(files).encode())
    share_builds(root, copy)


def copy_one(src, dst):
    if os.path.isdir(src) and not os.path.islink(src):
        return
    if os.path.islink(src):
        if os.path.lexists(dst) and not (os.path.islink(dst) and os.readlink(dst) == os.readlink(src)):
            os.remove(dst)
        if not os.path.lexists(dst):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            os.symlink(os.readlink(src), dst)
        return
    if os.path.islink(dst):
        os.remove(dst)
    if os.path.isfile(dst):
        a, b = os.stat(src), os.stat(dst)
        if a.st_size == b.st_size and a.st_mtime_ns == b.st_mtime_ns:
            return
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(src, dst)


def share_builds(root, copy):
    deps = os.path.join(copy, "deps")
    if os.path.isdir(os.path.join(root, "deps")) and not os.path.lexists(deps):
        os.symlink(os.path.join(root, "deps"), deps)
    build = os.path.join(root, "_build", "test")
    if os.path.isdir(build) and not os.path.lexists(os.path.join(copy, "_build", "test")):
        shutil.copytree(build, os.path.join(copy, "_build", "test"), symlinks=True)


def environment():
    env = dict(os.environ)
    if not env.get("ANDROID_HOME") and not env.get("ANDROID_SDK_ROOT"):
        for sdk in (os.path.expanduser("~/Library/Android/sdk"), os.path.expanduser("~/Android/Sdk")):
            if os.path.isdir(sdk):
                env["ANDROID_HOME"] = sdk
                break
    return env


def baseline_runs(commands):
    """{command: the baseline run that covers it}. Gradle commands that differ only
    in their --tests filters share one run with every filter (W2836 ran one baseline
    per break batch, the same Gradle task each time)."""
    groups = {}
    for command in commands:
        filters = TESTS_FILTER.findall(command) if GRADLE.search(command) else []
        base = TESTS_FILTER.sub("", command) if filters else command
        groups.setdefault(base, []).append((command, filters))
    runs = {}
    for base, members in groups.items():
        unfiltered = any(not filters for _, filters in members)
        joined = "".join(dict.fromkeys(f for _, filters in members for f in filters))
        for command, _ in members:
            runs[command] = base if unfiltered else base + joined
    return runs


def run(copy, command, log):
    """(the command as run, its output, the Gradle results or None)."""
    gradle = bool(GRADLE.search(command))
    if gradle:
        command += "" if "ksp.incremental" in command else " -Pksp.incremental=false"
        command += "" if "--console" in command else " --console=plain"
        command += "" if "--init-script" in command else f" --init-script {shlex.quote(HEAP_INIT)}"
        for pattern in RESULT_GLOBS:
            for stale in glob.glob(os.path.join(copy, pattern), recursive=True):
                os.remove(stale)
    cwd = os.path.join(copy, "mobile", "android") if gradle else copy
    with open(log, "w") as out:
        subprocess.call(command, shell=True, cwd=cwd, stdout=out, stderr=subprocess.STDOUT, env=environment())
    return command, ANSI.sub("", read_text(log)), gradle_results(copy) if gradle else None


# ---------------------------------------------------------------- reading results


def gradle_results(copy):
    found = {}
    for pattern in RESULT_GLOBS:
        for path in glob.glob(os.path.join(copy, pattern), recursive=True):
            for case in ET.parse(path).getroot().iter("testcase"):
                failure = case.find("failure")
                failure = case.find("error") if failure is None else failure
                key = (case.attrib.get("classname", "").rsplit(".", 1)[-1], case.attrib.get("name", ""))
                result = {
                    "skipped": case.find("skipped") is not None,
                    "failure": None if failure is None else {
                        "type": failure.attrib.get("type", ""),
                        "message": failure.attrib.get("message", ""),
                        "text": failure.text or "",
                    },
                }
                if key not in found or found[key]["failure"] is None:
                    found[key] = result
    return found


def gradle_case(test, results):
    cls = os.path.splitext(os.path.basename(test["file"]))[0]
    name = test["name"] + (f"[{test['row']}]" if test["row"] is not None else "")
    return f"{cls} > {name}", results.get((cls, name))


def gradle_trouble(output):
    m = re.search(r"\* What went wrong:\n(.*?)(?:\n\s*\n|\n\* )", output, re.S)
    return f" (Gradle: {' '.join(m.group(1).split())[:200]})" if m else ""


def judge_kotlin(test, output, results):
    """(the failing line, or None and why the break proves nothing)."""
    label, case = gradle_case(test, results)
    if case is None:
        return None, f"{label} did not run{gradle_trouble(output)}"
    if case["skipped"]:
        return None, f"{label} was skipped"
    failure = case["failure"]
    if failure is None:
        return None, f"{label} passed with the break in place"
    base = os.path.basename(test["file"])
    lines = [int(n) for f, n in KOTLIN_FRAME.findall(failure["text"]) if f == base]
    thrown, said = thrown_by(failure["text"])
    kind = (failure["type"] or thrown).rsplit(".", 1)[-1] or "an error"
    message = " ".join((failure["message"] or said).split())
    return verdict(test, label, kind, message, lines)


THROWN = re.compile(r"\A((?:[A-Za-z_$][\w$]*\.)*[A-Za-z_$][\w$]*)(?::\s*(.*))?\Z")


def thrown_by(text):
    """(the exception class, its message) from a stack trace's first line.

    The emulator tests' XML gives a failure no type attribute, only the trace,
    so an AssertionError there would otherwise read as "an error" and be refused."""
    first = text.strip().split("\n")[0].strip()
    m = THROWN.match(first)
    if m and ("." in m.group(1) or re.search(r"(Error|Exception|Throwable)\Z", m.group(1))):
        return m.group(1), m.group(2) or ""
    return "", first


def exunit_blocks(output):
    blocks, current = [], None
    for line in output.split("\n"):
        m = EX_HEADER.match(line)
        if m:
            current = {"kind": m.group(1), "name": m.group(2), "lines": []}
            blocks.append(current)
        elif line.startswith("Finished in"):
            current = None
        elif current is not None:
            current["lines"].append(line)
    for block in blocks:
        location = next((EX_LOCATION.match(l) for l in block["lines"] if l.strip()), None)
        block["file"], block["line"] = (location.group(1), int(location.group(2))) if location else (None, None)
    return blocks


def exunit_failure(test, output):
    for block in exunit_blocks(output):
        if block["file"] == test["file"] and block["line"] == test["start"] and (test["row"] is None or test["row"] in block["name"]):
            return block
    return None


def judge_exunit(test, output):
    block = exunit_failure(test, output)
    label = f"{test['file']}:{test['start']}" + (f"[{test['row']}]" if test["row"] is not None else "")
    if block is None:
        if "Finished in" in output:
            return None, f"{label} passed with the break in place"
        first = next((l.strip() for l in output.split("\n") if l.strip().startswith(("** (", "error"))), "no test ran")
        return None, f"{label} did not run: {first[:200]}"
    raised = next((m for m in map(EX_RAISE.match, block["lines"]) if m), None)
    kind = raised.group(1) if raised else "ExUnit.AssertionError"
    split = next((i for i, l in enumerate(block["lines"]) if "stacktrace:" in l), len(block["lines"]))
    message = " | ".join([l.strip() for l in block["lines"][:split] if l.strip()][1:4])
    if block["kind"] == "doctest":
        lines = [test["line"]]
    else:
        stack = block["lines"][split:]
        lines = [int(m.group(2)) for m in map(EX_FRAME.match, stack) if m and m.group(1) == test["file"]]
    return verdict(test, f"{block['kind']} {block['name']}", kind, message, lines)


def verdict(test, label, kind, message, lines):
    inside = [n for n in lines if test["start"] <= n <= test["end"]]
    if not inside:
        where = f"line {lines[0]}" if lines else "no line of the test file"
        return None, (f"REFUSED: it fails at {where}, outside the test's own lines {test['start']} to "
                      f"{test['end']}; the break fails a helper or the setup, not the test")
    simple = kind.rsplit(".", 1)[-1]
    if not ASSERTION.search(kind) and simple not in test["allow"] and kind not in test["allow"]:
        return None, (f"REFUSED: it throws {simple}, not an assertion; break a value the test asserts, "
                      f'or add "allow": ["{simple}"] to the test when it expects that exception')
    return f"{label} at line {inside[0]}: {simple}: {message}"[:400], None


def passed(test, output, results):
    if results is not None:
        case = gradle_case(test, results)[1]
        return case is not None and not case["skipped"] and case["failure"] is None
    return "Finished in" in output and exunit_failure(test, output) is None


# ---------------------------------------------------------------- the runs


def one_break(root, copy, brk, log):
    """[(test, failing line or None, why not)] for each of the break's tests."""
    originals = {}
    try:
        for edit in brk["edits"]:
            path = os.path.join(copy, edit["file"])
            current = originals.setdefault(path, read_bytes(path)) if path not in originals else read_bytes(path)
            old = edit["old"].encode()
            if current.count(old) != 1:
                raise DataError(f"the old text occurs {current.count(old)} times in {edit['file']} once the earlier edits are made")
            write_bytes(path, current.replace(old, edit["new"].encode()))
        ran, output, results = run(copy, brk["command"], log)
    except DataError as err:
        return None, [(t, None, str(err)) for t in brk["tests"]]
    finally:
        for path, data in originals.items():
            write_bytes(path, data)
    for path in originals:
        rel = os.path.relpath(path, copy)
        if read_bytes(path) != read_bytes(os.path.join(root, rel)):
            raise RestoreError(f"{rel} in the copy differs from the working tree after the restore of {brk['id']}")
    judged = []
    for test in brk["tests"]:
        line, why = judge_kotlin(test, output, results) if results is not None else judge_exunit(test, output)
        judged.append((test, line, why))
    return ran, judged


def describe(edits):
    def short(text):
        return json.dumps(text, ensure_ascii=False)[1:-1][:160] or "(removed)"
    return "; ".join(f"{e['file']}: {short(e['old'])} -> {short(e['new'])} (occurs once)" for e in edits)


def write_record(path, entries):
    existing = []
    if os.path.isfile(path):
        try:
            data = json.loads(read_text(path))
        except ValueError:
            data = []
        existing = data.get("break_it", data.get("entries")) if isinstance(data, dict) else data
    keys = {e["test"] for e in entries}
    merged = [e for e in existing or [] if isinstance(e, dict) and e.get("test") not in keys] + entries
    os.makedirs(os.path.dirname(path), exist_ok=True)
    write_bytes(path, (json.dumps(merged, ensure_ascii=False, indent=1) + "\n").encode())


def report(status, key, text):
    print(f"{status:<11} {key}  {text}", flush=True)


def report_unnamed(root, record, breaks, not_broken):
    """Print the tests the branch adds or changes that neither the data file nor the
    record names, with the skill gate's own detection and digests; returns how many."""
    tests = skill_gate.break_it_tests(root, skill_gate.changed_files(root))
    entries, _ = skill_gate.read_break_its(root, record)
    planned = [{"test": t["key"], "digest": t["digest"]} for b in breaks for t in b["tests"]]
    planned += [{"test": n["test"], "digest": n["digest"]} for n in not_broken]
    unnamed = skill_gate.unbroken_tests(tests, entries, planned)
    for rel, line, name, needed, named in unnamed:
        values = f" ({needed} values, {named} named)" if needed > 1 else ""
        report("NO BREAK", f"{rel}:{line}", f"{name}{values}: neither the data file nor the record names it")
    if unnamed:
        print(f"{len(unnamed)} test(s) the branch adds or changes have no break: add a break or a not_broken entry "
              "for each; the skill gate refuses the task review until each is proven")
    return len(unnamed)


def main(argv):
    parser = argparse.ArgumentParser(description="Run an Android task's break-its from one data file.")
    parser.add_argument("breaks")
    parser.add_argument("--copy", help="the scratch copy, outside the repository (default: a folder per task in the temp folder)")
    parser.add_argument("--only", nargs="+", default=[], help="run only these break ids")
    parser.add_argument("--dry-run", action="store_true", help="check the data file and print the plan")
    parser.add_argument("--root", help="the repository root (default: the one holding the current folder)")
    parser.add_argument("--record", help="the record to write (default: .stride/.break-it-<task>.json)")
    args = parser.parse_args(argv)
    root = os.path.realpath(args.root or subprocess.run(
        ["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, check=True).stdout.strip())
    try:
        task, breaks, not_broken = load(args.breaks, root)
    except (OSError, ValueError, DataError) as err:
        print(f"the data file is not usable:\n{err}")
        return 2
    unknown = sorted(set(args.only) - {b["id"] for b in breaks})
    if unknown:
        print("no break has the id " + ", ".join(unknown))
        return 2
    planned = breaks
    breaks = [b for b in breaks if not args.only or b["id"] in args.only]
    record = args.record or os.path.join(root, ".stride", f".break-it-{task}.json")
    if args.dry_run:
        for brk in breaks:
            print(f"{brk['id']}: {describe(brk['edits'])}\n  {brk['command']}")
            for test in brk["tests"]:
                print(f"  {test['key']} (lines {test['start']} to {test['end']})")
        return 1 if report_unnamed(root, record, planned, not_broken) else 0
    copy = os.path.realpath(args.copy or os.path.join(tempfile.gettempdir(), "stride-break-it", task))
    if os.path.commonpath([root, copy]) == root:
        print(f"the copy {copy} is inside the repository, where after_doing's git add -A would commit it")
        return 2
    sync(root, copy)
    logs = os.path.join(copy, LOGS)
    os.makedirs(logs, exist_ok=True)
    runs = baseline_runs(dict.fromkeys(b["command"] for b in breaks))
    outputs = {}
    for number, command in enumerate(dict.fromkeys(runs.values())):
        outputs[command] = run(copy, command, os.path.join(logs, f"baseline-{number}.log"))[1:]
    baseline = {(b["command"], t["key"]): passed(t, *outputs[runs[b["command"]]]) for b in breaks for t in b["tests"]}
    entries, unproven = [], 0
    for brk in breaks:
        try:
            ran, judged = one_break(root, copy, brk, os.path.join(logs, re.sub(r"[^\w.-]", "_", brk["id"]) + ".log"))
        except RestoreError as err:
            print(f"STOPPED: {err}; nothing is written")
            return 2
        for test, line, why in judged:
            if line and baseline[(brk["command"], test["key"])]:
                entries.append({"test": test["key"], "name": test["name"], "digest": test["digest"],
                                "break": describe(brk["edits"]), "command": ran,
                                "failing_line": line, "failed_when_broken": True, "passes_when_restored": True})
                report("PROVEN", test["key"], line[:160])
                continue
            unproven += 1
            report("NOT PROVEN", test["key"], f"{brk['id']}: " + (why or "it fails without the break too (baseline)"))
    entries += [{"test": n["test"], "name": n["name"], "digest": n["digest"], "not_broken_reason": n["reason"],
                 "failed_when_broken": None, "passes_when_restored": None} for n in not_broken]
    write_record(record, entries)
    print(f"{len(entries)} entries written to {record}; {unproven} not proven; logs in {logs}")
    unnamed = report_unnamed(root, record, planned, not_broken)
    return 0 if unproven == 0 and unnamed == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
