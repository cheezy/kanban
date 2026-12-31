"""Claude Code skill gate for this repository.

Warns on an edit made before the skills the edited file needs are loaded in
the current context, and lets it through. docs/claude-skill-gate.md explains what it checks, and
.claude/skill-map.json says which skills each path needs.

Run by .claude/hooks/skill-gate.sh as `python3 -I skill_gate.py <event>`, with
the hook input on stdin. Events: pre-write, pre-bash, pre-agent, post-edit,
session-start. It prints at most one JSON object and always exits 0: any
error allows the call with a note (fail open). It never prints transcript
text, only skill names and paths.
"""

import fnmatch
import functools
import glob
import hashlib
import json
import mmap
import os
import re
import shlex
import subprocess
import sys
import time
from datetime import datetime

STARTED = time.monotonic()
MAP = ".claude/skill-map.json"
DOC = "docs/claude-skill-gate.md"
# (folder, file endings, language, the agent that reviews those files before the task review)
REVIEWERS = (
    ("mobile/ios/", (".swift",), "Swift", "stride-ios-reviewer"),
)
# Swift that `mix mobile.strings` writes; its staleness test proves it, so it needs no Swift review (W2842).
GENERATED_SWIFT = ("mobile/ios/Stride/DesignSystem/L10n.swift",)
TASK_REVIEWER = "stride:task-reviewer"
EVENT_NAMES = {
    "pre-write": "PreToolUse",
    "pre-bash": "PreToolUse",
    "pre-agent": "PreToolUse",
    "post-edit": "PostToolUse",
    "session-start": "SessionStart",
}

# Byte markers that pick out candidate transcript lines before any JSON
# parsing. Quotes inside JSON strings are escaped, so the quoted markers only
# match real entries; the others are parsed and checked.
LOAD = b'"commandName":"'
TYPED = b"<command-name>"
COMPACT = b'"subtype":"compact_boundary"'
CLAIM = b"/api/tasks/claim"
SKILL_CALL = b'"name":"Skill"'
NOT_SKILLS = {"compact", "autocompact", "clear", "model", "reload-plugins", "config", "help", "resume", "exit", "context", "cost", "memory"}


# ---------------------------------------------------------------- output


def context(event, text):
    return {"hookSpecificOutput": {"hookEventName": EVENT_NAMES.get(event, "PreToolUse"), "additionalContext": text}}


def warn(event, reason, note=None):
    # A missing skill warns and lets the edit through (2026-12-03, the user):
    # refusing edits cost whole rounds of reloads in every task.
    text = reason + " This is a warning only: the edit went through."
    return context(event, text + ("\n" + note if note else ""))


def deny(reason):
    return {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }
    }


# ---------------------------------------------------------------- paths and the map


def project_root(data):
    root = os.environ.get("CLAUDE_PROJECT_DIR") or data.get("cwd") or os.getcwd()
    return os.path.realpath(root)


def load_map(root):
    with open(os.path.join(root, MAP), encoding="utf-8") as f:
        raw = json.load(f)
    rules = []
    for rule in raw.get("rules", []):
        when = rule.get("when_text")
        rules.append(
            {
                "paths": [glob_re(p) for p in rule["paths"]],
                "skills": list(rule["skills"]),
                "when": re.compile(when) if when else None,
            }
        )
    return {"exempt": [glob_re(p) for p in raw.get("exempt", [])], "rules": rules}


def glob_re(pattern):
    """A path glob as a regex: ** spans folders, * and ? stay in one, {a,b} picks one."""
    out, i = [], 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out.append("(?:.*/)?")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*")
            i += 2
        elif pattern[i] == "*":
            out.append("[^/]*")
            i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        elif pattern[i] == "{":
            j = pattern.index("}", i)
            out.append("(?:" + "|".join(re.escape(x) for x in pattern[i + 1 : j].split(",")) + ")")
            i = j + 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    return re.compile("".join(out) + r"\Z")


def rel_path(root, path, cwd):
    """The path relative to the project, with a worktree's prefix removed; None outside it."""
    if not path:
        return None
    full = os.path.realpath(path if os.path.isabs(path) else os.path.join(cwd or root, path))
    if not full.startswith(root + os.sep):
        return None
    rel = full[len(root) + 1 :]
    m = re.match(r"\.claude/worktrees/[^/]+/(.+)", rel)
    return m.group(1) if m else rel


def read_text(path, limit=2_000_000):
    try:
        with open(path, "rb") as f:
            return f.read(limit).decode("utf-8", "replace")
    except OSError:
        return ""


def required_skills(cfg, rel, text):
    if rel is None or any(p.match(rel) for p in cfg["exempt"]):
        return []
    skills = []
    for rule in cfg["rules"]:
        if not any(p.match(rel) for p in rule["paths"]):
            continue
        if rule["when"] and not rule["when"].search(text):
            continue
        for s in rule["skills"]:
            if s not in skills:
                skills.append(s)
    return skills


def project_skill_file(root, name):
    path = os.path.join(root, ".claude", "skills", name, "SKILL.md")
    return path if os.path.isfile(path) else None


def skill_installed(root, name):
    """A skill the agent can load: a project or user skill, or a plugin's in the cache."""
    if ":" not in name:
        user = os.path.expanduser(os.path.join("~", ".claude", "skills", name, "SKILL.md"))
        return bool(project_skill_file(root, name)) or os.path.isfile(user)
    plugin, skill = name.split(":", 1)
    cache = os.path.expanduser(os.path.join("~", ".claude", "plugins", "cache"))
    for pattern in (f"{cache}/*/{plugin}/*/skills/{skill}/SKILL.md", f"{cache}/*/{plugin}/*/{skill}/SKILL.md"):
        if glob.glob(pattern):
            return True
    return False


def norm(name):
    """swiftui-pro and swiftui-pro:swiftui-pro name the same skill."""
    name = name.strip().lstrip("/")
    if ":" in name:
        plugin, skill = name.split(":", 1)
        if plugin == skill:
            return skill
    return name


# ---------------------------------------------------------------- transcripts


def epoch(ts):
    try:
        return datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        return None


def transcript_for(data):
    """The transcript of the agent making the call: a subagent has its own file."""
    path = data.get("transcript_path")
    agent = data.get("agent_id")
    if not path or not agent or os.path.basename(path) == f"agent-{agent}.jsonl":
        return path
    session = data.get("session_id") or os.path.splitext(os.path.basename(path))[0]
    return os.path.join(os.path.dirname(path), session, "subagents", f"agent-{agent}.jsonl")


def session_transcripts(data):
    """The main transcript and every subagent transcript of this session."""
    path = data.get("transcript_path")
    if not path:
        return []
    main = path
    m = re.match(r"(.*)/([^/]+)/subagents/agent-[^/]+\.jsonl\Z", path)
    if m:
        main = os.path.join(m.group(1), m.group(2) + ".jsonl")
    session = os.path.splitext(os.path.basename(main))[0]
    subs = glob.glob(os.path.join(os.path.dirname(main), session, "subagents", "agent-*.jsonl"))
    return [p for p in [main] + sorted(subs) if os.path.isfile(p)]


def newest_first(paths):
    """The transcripts, the one written last first."""
    return sorted(paths, key=os.path.getmtime, reverse=True)


def written_since(paths, when):
    """The transcripts written at or after when. A file is written after every entry in it
    was made, so the others hold none from then on. Inside a file no such shortcut is safe:
    a compaction writes kept entries again, hours out of order."""
    return [p for p in paths if when is None or os.path.getmtime(p) >= when]


SEARCH_BLOCK = 1 << 24


def lines_with(path, *markers):
    """(offset, line) for the lines of path that hold one of markers, the last line first.

    Reads whole lines in blocks from the end and searches each block with bytes.find: a
    session's transcripts reach gigabytes, and testing every line in Python, or mmap's own
    search, took the gate past its hook's time limit (W3446)."""
    with open(path, "rb") as f:
        if os.fstat(f.fileno()).st_size == 0:
            return
        with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
            stop = len(mm)
            while stop > 0:
                start = mm.rfind(b"\n", 0, max(0, stop - SEARCH_BLOCK)) + 1
                block = mm[start:stop]
                found = {}
                for marker in markers:
                    pos = block.find(marker)
                    while pos >= 0:
                        end = block.find(b"\n", pos)
                        end = len(block) if end < 0 else end
                        found[block.rfind(b"\n", 0, pos) + 1] = end
                        pos = block.find(marker, end)
                for first in sorted(found, reverse=True):
                    yield start + first, block[first:found[first]]
                stop = start


def parse(raw):
    try:
        entry = json.loads(raw)
    except ValueError:
        return None
    return entry if isinstance(entry, dict) else None


def loaded_name(entry):
    """The skill an entry shows loaded, if any."""
    if entry.get("type") != "user":
        return None
    result = entry.get("toolUseResult")
    if isinstance(result, dict) and result.get("success") is True and isinstance(result.get("commandName"), str):
        return result["commandName"]
    content = (entry.get("message") or {}).get("content")
    if isinstance(content, str):
        m = re.search(r"<command-name>/?([^<\s]+)</command-name>", content)
        if m and m.group(1) not in NOT_SKILLS:
            return m.group(1)
    return None


# `(?<!<)` and `(?!<)` keep a `<<<` here-string from reading as a here-document,
# which would hide every later line of the command (W2971 review).
HEREDOC = re.compile(r"(?<!<)<<(?!<)-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1[^\n]*\n.*?(?:\n[ \t]*\2[ \t]*(?=\n|\Z)|\Z)", re.S)
CURL_CLAIM = re.compile(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*=\S*[ \t]+)*curl\b[^\n]*/api/tasks/claim\b")
CLAIM_URL = re.compile(r"/api/tasks/claim")
COMPLETE_URL = re.compile(r"/api/tasks/[^/\s'\"]+/complete\b")
CURL_COMPLETE = re.compile(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*=\S*[ \t]+)*curl\b[^\n]*/api/tasks/[^/\s'\"]+/complete\b")
SHELLS = {"bash", "sh", "zsh"}


def feeds_shell(command, at):
    """True when the simple command holding the `<<` at `at` is a shell, whose
    here-document body is commands: `bash <<'EOF'`."""
    line = command[command.rfind("\n", 0, at) + 1 : at]
    words = re.split(r"[;&|]", line)[-1].split()
    while words and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0]):
        words = words[1:]
    return bool(words) and os.path.basename(words[0]) in SHELLS


def strip_heredocs(command):
    """The command without the bodies of its here-documents, which are text,
    not commands, except a body fed to a shell, which stays."""
    return HEREDOC.sub(
        lambda m: m.group(0) if feeds_shell(command, m.start()) else m.group(0).split("\n", 1)[0],
        command,
    )


def is_claim(entry):
    """A Bash call that runs a task claim: a command line starting with curl.

    Text that only mentions the endpoint, in a here-document, a quoted script
    or a test fixture, is not a claim (W2971: a heredoc that wrote a test with
    a claim curl in it reset every load).
    """
    if entry.get("type") != "assistant":
        return False
    for item in (entry.get("message") or {}).get("content") or []:
        if isinstance(item, dict) and item.get("type") == "tool_use" and item.get("name") == "Bash":
            command = str((item.get("input") or {}).get("command", ""))
            if "/api/tasks/claim" in command and runs_claim_curl(strip_heredocs(command)):
                return True
    return False


def runs_claim_curl(command):
    """True when a simple command in it is curl with the claim endpoint among its words."""
    return runs_curl(command, CLAIM_URL, CURL_CLAIM)


def runs_curl(command, url, whole):
    """True when a simple command in it is curl with a word the url pattern matches; whole is
    the pattern for a command that does not split into words."""
    try:
        segs = segments(command)
    except ValueError:
        return bool(whole.search(command))
    for tokens in segs:
        while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
            tokens = tokens[1:]
        if tokens and os.path.basename(tokens[0]) == "curl" and any(url.search(t) for t in tokens):
            return True
    return False


def skill_calls(entry):
    """[(tool_use id, skill name)] for the Skill tool calls in an entry."""
    if entry.get("type") != "assistant":
        return []
    calls = []
    for item in (entry.get("message") or {}).get("content") or []:
        if isinstance(item, dict) and item.get("type") == "tool_use" and item.get("name") == "Skill":
            name = (item.get("input") or {}).get("skill")
            if isinstance(item.get("id"), str) and isinstance(name, str):
                calls.append((item["id"], name))
    return calls


def unrecognised_success(path, after, call_id):
    """True when a Skill call's result is in a shape this script does not know.

    The fallback for a change in how Claude Code records a load: the call's
    result exists, is no error, and is not the known success shape (which the
    scan counts on its own), so the load counts and the gate says why.
    """
    marker = b'"tool_use_id":"' + call_id.encode() + b'"'
    with open(path, "rb") as f:
        f.seek(after)
        entry = parse(next((raw for raw in f if marker in raw), b""))
    if not entry or loaded_name(entry):
        return False
    result = entry.get("toolUseResult")
    if isinstance(result, dict) and result.get("success") is False:
        return False
    for item in (entry.get("message") or {}).get("content") or []:
        if isinstance(item, dict) and item.get("tool_use_id") == call_id and item.get("is_error"):
            return False
    return True


def scan(path, stop_at_compaction=True):
    """Read a transcript from its end back to the last compaction or task claim.

    Returns (loads, cutoff, guessed): loads maps each skill name loaded after
    the cutoff to the time of its latest load; cutoff is (kind, time) or None;
    guessed names the loads counted only by unrecognised_success. With
    stop_at_compaction false it reads back to the task claim alone.
    """
    loads, guessed = {}, set()
    for start, raw in lines_with(path, LOAD, TYPED, COMPACT, CLAIM, SKILL_CALL):
        entry = parse(raw)
        if not entry:
            continue
        if stop_at_compaction and entry.get("type") == "system" and entry.get("subtype") == "compact_boundary":
            return loads, ("compaction", epoch(entry.get("timestamp"))), guessed
        if is_claim(entry):
            return loads, ("task claim", epoch(entry.get("timestamp"))), guessed
        name = loaded_name(entry)
        when = epoch(entry.get("timestamp"))
        if name and when is not None:
            key = norm(name)
            loads[key] = max(loads.get(key, when), when)
        for call_id, called in skill_calls(entry):
            key = norm(called)
            if when is None or loads.get(key, when - 1) >= when:
                continue
            if unrecognised_success(path, start + len(raw), call_id):
                loads[key] = when
                guessed.add(key)
    return loads, None, guessed


def dispatches(entry, subagent_type):
    if entry.get("type") != "assistant":
        return False
    for item in (entry.get("message") or {}).get("content") or []:
        if (
            isinstance(item, dict)
            and item.get("type") == "tool_use"
            and item.get("name") in ("Agent", "Task")
            and (item.get("input") or {}).get("subagent_type") == subagent_type
        ):
            return True
    return False


def last_agent_run(path, subagent_type):
    """When the last Agent call dispatching subagent_type started, or None."""
    marker = ('"subagent_type":"%s"' % subagent_type).encode()
    return last_entry(path, marker, lambda e: dispatches(e, subagent_type))


def last_claim(path):
    return last_entry(path, CLAIM, is_claim, b'"Bash"')


def session_claim(paths):
    """The time of the latest task claim in any of paths, or None."""
    latest = None
    for path in newest_first(paths):
        if latest is not None and os.path.getmtime(path) < latest:
            break
        when = last_claim(path)
        if when is not None:
            latest = when if latest is None else max(latest, when)
    return latest


def last_entry(path, marker, wanted, also=b""):
    """The time of the last entry holding marker, and also, that wanted() accepts, or None."""
    for _, raw in lines_with(path, marker):
        entry = parse(raw) if also in raw else None
        if entry and wanted(entry):
            return epoch(entry.get("timestamp"))
    return None


# ---------------------------------------------------------------- the check


def missing_skills(root, needed, loads):
    """The needed skills not loaded since their file last changed: [(name, why)]."""
    missing = []
    for name in needed:
        if not skill_installed(root, name):
            continue
        when = loads.get(norm(name))
        if when is None:
            missing.append((name, "not loaded"))
            continue
        skill_file = project_skill_file(root, name)
        if skill_file and os.path.getmtime(skill_file) > when:
            missing.append((name, "edited since it was loaded"))
    return missing


def refusal(what, missing, cutoff):
    names = ", ".join(f"{n} ({why})" for n, why in missing)
    calls = "; ".join(f'Skill with skill: "{n}"' for n, _ in missing)
    since = f" Loads from before the last {cutoff[0]} do not count." if cutoff else ""
    return (
        f"Skill gate: {what} needs these skills loaded in this context first: {names}. "
        f"Call the Skill tool for each ({calls}), apply what they say to this change.{since} "
        f"A project skill edited since its load must be loaded again. Only the user turns the gate off; "
        f"when warned, load the skills. {DOC} explains the gate."
    )


def guessed_note(names):
    return (
        "Skill gate: counted the load of " + ", ".join(sorted(names)) + " from its Skill call, because its result "
        f"is in a shape the gate does not recognise; Claude Code may have changed its transcript format. {DOC} says what to update."
    )


def missing_for(root, data, cfg, targets):
    """Check the files a call writes; returns a refusal reason or None."""
    needed = []
    for rel, text in targets:
        for s in required_skills(cfg, rel, text):
            if s not in needed:
                needed.append(s)
    if not needed:
        return None, None
    path = transcript_for(data)
    if not path or not os.path.isfile(path):
        return None, "Skill gate: the transcript could not be read, so the skills were not checked; allowed."
    loads, cutoff, guessed = scan(path)
    missing = missing_skills(root, needed, loads)
    if missing:
        return refusal(", ".join(rel for rel, _ in targets), missing, cutoff), None
    used = {norm(n) for n in needed} & guessed
    return None, (guessed_note(used) if used else None)


def new_text(tool_input):
    parts = [tool_input.get("content"), tool_input.get("new_string"), tool_input.get("new_source")]
    parts += [e.get("new_string") for e in tool_input.get("edits") or [] if isinstance(e, dict)]
    return "\n".join(p for p in parts if isinstance(p, str))


# mix ios.test's log of runs and its record of passes. The rerun refusal and the
# iOS after_doing check (mix ios.recorded) read them, so only the user changes
# or removes them.
PROTECTED = ("mobile/ios/build/ios.test.runs", "mobile/ios/build/ios.test.record")
PROTECTED_REASON = (
    "Skill gate: mobile/ios/build/ios.test.runs and mobile/ios/build/ios.test.record are "
    "mix ios.test's log of runs and its record of passes. The rerun refusal and the iOS "
    "after_doing check read them, so only the user changes or removes them. Change the code "
    "and run the tests, or ask the user. " + DOC + " explains it."
)


def protected(rel, exact=False):
    """Whether the path is one of PROTECTED or, unless exact, a folder holding one.

    A path a script's text merely mentions is checked exactly: a payload whose
    note says "outside mobile/" names no protected file (W2826)."""
    if not rel:
        return False
    if exact:
        return rel in PROTECTED
    folder = rel.rstrip("/") + "/"
    return any(p == rel or p.startswith(folder) for p in PROTECTED)


def pre_write(root, data):
    tool_input = data.get("tool_input") or {}
    path = tool_input.get("file_path") or tool_input.get("notebook_path")
    rel = rel_path(root, path, data.get("cwd"))
    if rel is None:
        return None
    if protected(rel):
        return deny(PROTECTED_REASON)
    cfg = load_map(root)
    stop = size_stop(root, cfg, rel)
    if stop:
        return deny(stop)
    text = read_text(os.path.join(root, rel)) + "\n" + new_text(tool_input)
    reason, note = missing_for(root, data, cfg, [(rel, text)])
    if reason:
        return warn("pre-write", reason, note)
    return context("pre-write", note) if note else None


# ---------------------------------------------------------------- Bash


PASS_COMMANDS = {"git", "mix", "xcodegen", "xcodebuild", "xcrun", "gh", "curl", "grep", "rg", "ls", "cat", "head", "tail", "wc", "find", "diff", "echo", "printf", "test", "["}
WRITERS = {"cp", "mv", "rsync", "install", "ln", "touch", "rm", "truncate"}
SCRIPTS = {"python", "python3", "ruby", "node", "perl", "swift", "osascript"}
WRITE_MARKS = re.compile(r"""open\([^)]*['"][wa]b?\+?['"]|write_text|write_bytes|\.write\(|File\.write|writeFile|\.replace\(""")
REDIRECT = re.compile(r"(?:^|[^\d&>])(?:>>?|&>>?)\s*([^\s;&|<>'\"]+)")
# A script's writes to a literal path, and the writes left once those are taken out.
SCRIPT_WRITES = (
    re.compile(r"""open\(\s*(['"])([^'"\n]+)\1\s*,\s*(?:mode\s*=\s*)?['"][wax]b?\+?['"]"""),
    re.compile(r"""Path\(\s*(['"])([^'"\n]+)\1\s*\)\.write_(?:text|bytes)\("""),
    re.compile(r"""File\.write\(\s*(['"])([^'"\n]+)\1"""),
    re.compile(r"""writeFile(?:Sync)?\(\s*(['"])([^'"\n]+)\1"""),
)
OTHER_WRITES = re.compile(r"""open\([^)]*['"][wax]b?\+?['"]|write_text|write_bytes|File\.write|writeFile|os\.(?:replace|rename)\(|shutil\.""")
SCRATCH_DIRS = ("/tmp", "/private/tmp")
PATHISH = re.compile(r"[\w./@+-]*/[\w./@+-]+|[\w.@+-]+\.(?:ex|exs|heex|swift|xcstrings|js|css|json|yml|kt|kts|xml|toml)\b")


SEPARATOR_CHARS = set(";&|\n")


def segments(command):
    """The simple commands in a command line; a newline ends one, as `;` does."""
    lexer = shlex.shlex(command.replace("\\\n", " "), posix=True, punctuation_chars=";&|<>\n")
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    current, out = [], []
    for token in lexer:
        if token and set(token) <= SEPARATOR_CHARS:
            if current:
                out.append(current)
            current = []
        else:
            current.append(token)
    if current:
        out.append(current)
    return out


def segment_targets(tokens):
    """(files one simple command writes, as far as its words show; whether it
    runs a script; the files among them it edits in place: `sed -i`,
    `perl -i` and `cat >`)."""
    while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
        tokens = tokens[1:]
    if not tokens:
        return [], False, []
    targets = []
    words = []
    i = 0
    while i < len(tokens):
        t = tokens[i]
        if t in (">", ">>", ">|", "&>", "&>>") and i + 1 < len(tokens):
            nxt = tokens[i + 1]
            if not nxt.startswith("&") and not nxt.startswith("/dev/"):
                targets.append(nxt)
            i += 2
            continue
        if t in ("<", "<<", "<<<", ">&", "<&", "<<-"):
            i += 2
            continue
        if re.fullmatch(r"\d+", t) and i + 1 < len(tokens) and tokens[i + 1] in (">", ">>", ">|", ">&", "<"):
            i += 1
            continue
        words.append(t)
        i += 1
    if not words:
        return targets, False, []
    cmd = os.path.basename(words[0])
    args = [w for w in words[1:] if not w.startswith("-")]
    flags = [w for w in words[1:] if w.startswith("-")]
    edits = list(targets) if cmd == "cat" else []
    if cmd == "tee":
        targets += args
    elif cmd in ("sed", "perl") and any(f.startswith("-i") or f == "--in-place" or re.fullmatch(r"-[a-z]*i[a-z.]*", f) for f in flags):
        targets += args
        edits += args
    elif cmd in WRITERS and args:
        targets += args if cmd in ("touch", "rm", "truncate") else [args[-1]] + [os.path.join(args[-1], os.path.basename(a)) for a in args[:-1]]
    return targets, cmd in SCRIPTS, edits


PATH_LITERAL = re.compile(r"""(['"])([\w./@+-]+)\1""")
COPIERS = {"cp", "mv", "install", "rsync"}
# A command that checks or puts back what it edited: a break-it in the tree.
RESTORE_CHECK = re.compile(r"\bcmp\b|\bgit\s+diff\b[^\n;&|]*--exit-code|\bshutil\.(?:copy|copyfile|copy2|move)\(")


def copy_destinations(tokens):
    """The files a cp, mv, install or rsync segment writes, else []."""
    words = [t for t in tokens if not t.startswith("-")]
    if len(words) < 3 or os.path.basename(words[0]) not in COPIERS:
        return []
    return [words[-1]] + [os.path.join(words[-1], os.path.basename(a)) for a in words[1:-1]]


def after_cd(cwd, tokens):
    """The directory a `cd` segment moves to, or None when it is not a plain cd."""
    if not tokens or tokens[0] != "cd" or len(tokens) != 2:
        return None
    target = tokens[1]
    if target.startswith(("-", "~", "$")):
        return None
    return os.path.normpath(os.path.join(cwd, target))


def script_writes(command):
    """(the literal paths a script's text opens for writing, whether it also
    writes somewhere its text does not name literally)."""
    paths, rest = [], command
    for pattern in SCRIPT_WRITES:
        paths += [m.group(2) for m in pattern.finditer(rest)]
        rest = pattern.sub("", rest)
    return paths, bool(OTHER_WRITES.search(rest))


def in_scratch(root, cwd, path):
    """Whether a path is a literal one in scratch space: the project's .stride/,
    or /tmp and /private/tmp outside the project, where the session scratchpad
    lives."""
    if re.search(r"[$`*?~{}\[\]]", path):
        return False
    full = os.path.normpath(os.path.join(cwd, path))
    rel = rel_path(root, full, cwd) if root else None
    if rel is not None:
        return rel.startswith(".stride/")
    return any(full.startswith(d + os.sep) for d in SCRATCH_DIRS)


def scratch_only(root, dirs, writes, command, script):
    """True when every file the command writes is named literally and lies in
    scratch space, so the paths its text names (a JSON payload's key_files)
    are data, not edit targets."""
    if script:
        found, other = script_writes(command)
        if other:
            return False
        writes = writes + [(d, p) for p in found for d in dict.fromkeys(dirs)]
    return bool(writes) and all(in_scratch(root, d, p) for d, p in writes)


def bash_targets(command, cwd, root=None):
    """(paths written, paths a script may write, paths edited in place by a
    script, `sed -i`, `perl -i` or `cat >`, paths a copy writes), each joined
    to the directory the command is in when it reaches it: a plain `cd` moves
    the later ones. A command whose every write lands in scratch space may
    write nothing else."""
    try:
        segs = segments(strip_heredocs(command))
    except ValueError:
        segs = None
    writes, edits, copies, script, dirs = [], [], [], False, [cwd]
    if segs is not None:
        for tokens in segs:
            moved = after_cd(dirs[-1], tokens)
            if moved:
                dirs.append(moved)
                continue
            if tokens and os.path.basename(tokens[0]) in PASS_COMMANDS and not any(t in (">", ">>", ">|") for t in tokens):
                continue
            found, is_script, edited = segment_targets(tokens)
            writes += [(dirs[-1], t) for t in found]
            edits += [os.path.join(dirs[-1], t) for t in edited]
            copies += [os.path.join(dirs[-1], t) for t in copy_destinations(tokens)]
            script = script or is_script
    else:
        script = True
        writes += [(cwd, t) for t in REDIRECT.findall(command) if not t.startswith("/dev/")]
    targets = [os.path.join(d, t) for d, t in writes]
    maybe = []
    if (script or "<<" in command) and WRITE_MARKS.search(command):
        if segs is None or not scratch_only(root, dirs, writes, command, script):
            maybe = [os.path.join(d, p) for p in PATHISH.findall(command) for d in dict.fromkeys(dirs)]
    # A script edits a path it names as a whole string ('lib/x.ex'); a path in
    # prose, such as a completion payload's notes, is data (W2826).
    named = [m.group(2) for m in PATH_LITERAL.finditer(command) if PATHISH.fullmatch(m.group(2))] if maybe else []
    edits += [os.path.join(d, p) for p in named for d in dict.fromkeys(dirs)]
    return targets, maybe, edits, copies


def unrestored_edits(root, cwd, cfg, command, edits, copies):
    """The mapped files a command edits in place and does not put back in the
    same command (a copy back, or a check with cmp or git diff --exit-code)."""
    if RESTORE_CHECK.search(command):
        return []
    copied = {rel_path(root, p, cwd) for p in copies}
    out = []
    for path in edits:
        rel = rel_path(root, path, cwd)
        if rel is None or rel in out or rel in copied:
            continue
        if required_skills(cfg, rel, read_text(os.path.join(root, rel))):
            out.append(rel)
    return out


def edit_tool_note(rels):
    return (
        "Skill gate: this command edits " + ", ".join(rels) + " with a script, sed -i or cat >, and does not put "
        "them back in the same command. Edit a mapped file with the Edit or Write tool. A break-it in the tree "
        "restores the file in the same command and checks it with cmp or git diff --exit-code. "
        f"{DOC} explains the gate."
    )


# Ways a Bash command put the token in the transcript or broke the call: W2845's runner sourced
# a helper that read .stride_auth.md and printed the token, and its /complete curl failed with
# "No host part" because the URL variable was set in an earlier call, whose shell state is gone;
# W2859's runner printed the file through a mask that missed the tokens' ends.
SOURCERS = {"source", "."}
STRIDE_AUTH = ".stride_auth.md"
GREPS = {"grep", "egrep", "fgrep", "rg"}
PATTERN_FIRST = GREPS | {"sed", "awk", "gawk"}
PRINTERS = PATTERN_FIRST | {"cat", "head", "tail", "cut", "less", "more", "nl", "tac", "bat", "strings"}
QUIET_GREP = re.compile(r"-[a-zA-Z]*[cqlL][a-zA-Z]*|--(count|quiet|silent|files-with-matches|files-without-match)")
URL_VARIABLE = re.compile(r"\$(?:\{(\w+)(:?[-=+?][^}]*)?\}|(\w+))(.*)", re.S)
ASSIGN_FIRST = "(?:^|[\\s;&|({])"


def drop_assignments(tokens):
    while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
        tokens = tokens[1:]
    return tokens


def sources_credentials(cwd, tokens):
    """Whether the simple command is `source <file>` or `. <file>` on .stride_auth.md or on a
    file whose text mentions it: the file's own code may print the token."""
    words = drop_assignments(tokens)
    if len(words) < 2 or words[0] not in SOURCERS:
        return False
    path = os.path.expanduser(words[1])
    if re.search(r"[$`*?{}]", path):
        return False
    if os.path.basename(path) == STRIDE_AUTH:
        return True
    return STRIDE_AUTH in read_text(os.path.join(cwd, path))


def prints_credentials(tokens):
    """Whether the simple command prints lines of .stride_auth.md: a command that prints a file,
    outside $(...), with no redirect to a file. A mask in it does not help: W2859's sed mask
    stopped short and printed the end of both tokens. grep -c, -q and -l print no line."""
    words = drop_assignments(tokens)
    name = os.path.basename(words[0]) if words else ""
    if name not in PRINTERS:
        return False
    if any(t in (">", ">>", ">|", "&>") and before != "2" and not after.startswith("/dev/")
           for before, t, after in zip(words, words[1:], words[2:])):
        return False
    flags = [w for w in words[1:] if w.startswith("-") and len(w) > 1]
    if name in GREPS and any(QUIET_GREP.fullmatch(f) for f in flags):
        return False
    files = [w for w in words[1:] if w not in flags]
    if name in PATTERN_FIRST and not any(re.match(r"-\w*[ef]|--(regexp|expression|file)", f) for f in flags):
        files = files[1:]
    return any(os.path.basename(f).startswith(".stride_auth") and not f.endswith((")", "`")) for f in files)


def unassigned_url_variable(command, tokens):
    """The variable a Stride API curl's URL begins with, when the command never assigns it, else None."""
    if not any(os.path.basename(t) == "curl" or t.endswith(("(curl", "`curl")) for t in tokens):
        return None
    for token in tokens:
        m = URL_VARIABLE.fullmatch(token)
        if not m or m.group(2) or "/api/tasks" not in m.group(4):
            continue
        name = m.group(1) or m.group(3)
        assigned = re.search(ASSIGN_FIRST + r"(?:export\s+|declare\s+(?:-\w+\s+)?|local\s+)?" + name + "=", command)
        read = re.search(r"\bread\s+(?:-\w+\s+)*" + name + r"\b", command)
        if not assigned and not read:
            return name
    return None


def credential_command(root, cwd, command):
    """Why a Bash command must be rewritten, or None: it sources a file that reads .stride_auth.md,
    prints that file, or curls the Stride API with a URL that begins with a variable it never assigns."""
    stripped = strip_heredocs(command)
    try:
        segs = segments(stripped)
    except ValueError:
        return None
    dirs = [cwd]
    for tokens in segs:
        moved = after_cd(dirs[-1], tokens)
        if moved:
            dirs.append(moved)
            continue
        if sources_credentials(dirs[-1], tokens):
            return (
                f"Skill gate: this command runs source on a file that reads {STRIDE_AUTH}, and that can print the "
                "token into the transcript. Never source it. Assign the values first, in this command, from a script "
                "that prints only the one value: `U=$(bash url.sh); T=$(bash tok.sh)`, then use \"$U\" and \"$T\". "
                f"{DOC} explains the gate."
            )
        if prints_credentials(tokens):
            return (
                f"Skill gate: this command prints {STRIDE_AUTH} into the transcript, and a mask can miss part of a "
                "token. Never print it, masked or not. Read the one value inside $(...) from a script that prints "
                "only that value: `U=$(bash url.sh); T=$(bash tok.sh)`, then use \"$U\" and \"$T\". `grep -c` says "
                f"whether a line is there. {DOC} explains the gate."
            )
        name = unassigned_url_variable(stripped, tokens)
        if name:
            return (
                f"Skill gate: this command calls the Stride API with a URL that begins with ${name}, which it never "
                "assigns, so curl fails with \"No host part\": a shell variable set in an earlier Bash call is gone. "
                "Assign the values first, in the same command, e.g. `U=$(bash url.sh); T=$(bash tok.sh)`, then curl "
                f"\"$U/api/tasks/...\" with \"Authorization: Bearer $T\". {DOC} explains the gate."
            )
    return None


def pre_bash(root, data):
    command = (data.get("tool_input") or {}).get("command") or ""
    cwd = data.get("cwd") or root
    problem = credential_command(root, cwd, command)
    if problem:
        return deny(problem)
    if "/api/tasks/claim" in command and runs_claim_curl(strip_heredocs(command)):
        # approve_size first: improvement_missing can run mix, and a hook killed at its
        # 10 s limit must not lose the approved size record (W3040).
        problem = approve_size(root, cwd, command) or stale_key_files(root, cwd, command) or improvement_missing(root, data)
        if problem:
            return deny(problem)
    if COMPLETE_URL.search(command) and runs_curl(strip_heredocs(command), COMPLETE_URL, CURL_COMPLETE):
        files = changed_files(root)
        problem = open_defects(root, branch_task(root), files) or guard_tests_unrun(root, files, data)
        if problem:
            return deny(f"Skill gate, before the completion: {problem}. {DOC} explains the gate.")
    if re.search(r"ios\.test\.|build", command):
        written, maybe, _, _ = bash_targets(command, cwd, root)
        if any(protected(rel_path(root, p, cwd)) for p in written) or any(protected(rel_path(root, p, cwd), exact=True) for p in maybe):
            return deny(PROTECTED_REASON + " (Bash write)")
    if not re.search(r"mobile/ios|mobile/android|lib/|test/|config/|priv/|assets/|\.exs?\b|\.heex\b|\.swift\b|\.xcstrings\b|\.kts?\b|mix\.exs", command):
        return None
    written, maybe, edits, copies = bash_targets(command, cwd, root)
    cfg = load_map(root)
    for path in written:
        stop = size_stop(root, cfg, rel_path(root, path, cwd))
        if stop:
            return deny(stop + " (Bash write)")
    targets = []
    for path in written + maybe:
        rel = rel_path(root, path, cwd)
        if rel is None or any(rel == t for t, _ in targets):
            continue
        text = read_text(os.path.join(root, rel))
        if required_skills(cfg, rel, text):
            targets.append((rel, text))
    if not targets:
        return None
    reason, note = missing_for(root, data, cfg, targets)
    unrestored = unrestored_edits(root, cwd, cfg, command, edits, copies)
    if unrestored:
        edit_note = edit_tool_note(unrestored)
        reason = reason + " (Bash write) " + edit_note if reason else edit_note
        return warn("pre-bash", reason, note)
    if reason:
        return warn("pre-bash", reason + " (Bash write)", note)
    return context("pre-bash", note) if note else None


# ---------------------------------------------------------------- the review gate


def git(root, *args):
    try:
        out = subprocess.run(["git", "-C", root, *args], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None
    return out.stdout if out.returncode == 0 else None


def changed_files(root):
    files = []
    # The status first: a file the after_doing hook commits in between is then in both.
    status = git(root, "status", "--porcelain", "--untracked-files=all")
    committed = git(root, "diff", "--name-only", "main...HEAD")
    for line in (committed or "").splitlines():
        files.append(line.strip())
    for line in (status or "").splitlines():
        path = line[3:].strip()
        if " -> " in path:
            path = path.split(" -> ", 1)[1]
        files.append(path.strip('"'))
    seen = []
    for f in files:
        if f and f != ".stride.md" and f not in seen:
            seen.append(f)
    return seen


def branch_needs(root, cfg, files=None):
    needed = []
    for rel in changed_files(root) if files is None else files:
        for s in required_skills(cfg, rel, read_text(os.path.join(root, rel))):
            if s not in needed:
                needed.append(s)
    return needed


def pre_agent(root, data):
    tool_input = data.get("tool_input") or {}
    if tool_input.get("subagent_type") != TASK_REVIEWER:
        return None
    cfg = load_map(root)
    files = changed_files(root)
    needed = branch_needs(root, cfg, files)
    transcripts = session_transcripts(data)
    if not transcripts:
        return context("pre-agent", "Skill gate: no transcript to check the review against; allowed.")
    claim = session_claim(transcripts)
    loads = {}
    for found, _, _ in (scan(p, stop_at_compaction=False) for p in written_since(transcripts, claim)):
        for name, when in found.items():
            if claim is None or when > claim:
                loads[name] = max(loads.get(name, when), when)
    problems = []
    missing = missing_skills(root, needed, loads)
    if missing:
        problems.append("these skills were not loaded since the task claim: " + ", ".join(f"{n} ({why})" for n, why in missing))
    for folder, endings, language, reviewer in REVIEWERS:
        problem = reviewer_missing(root, files, transcripts, folder, endings, language, reviewer)
        if problem:
            problems.append(problem)
    problem = break_its_missing(root, files, tool_input)
    if problem:
        problems.append(problem)
    problem = edge_cases_untested(root, files, tool_input)
    if problem:
        problems.append(problem)
    problems.extend(p for p in (size_unreported(root, files, tool_input), boards_unread(root, files, data, tool_input)) if p)
    problem = api_status_test_missing(root, files)
    if problem:
        problems.append(problem)
    problem = open_defects(root, task_id(root, tool_input), files)
    if problem:
        problems.append(problem)
    problems.extend(p for p in (guard_tests_unrun(root, files, data), constraints_untested(root, files)) if p)
    problems.extend(unsafe_calls(root, files))
    if not problems:
        return None
    return deny("Skill gate, before the task review: " + "; and ".join(problems) + f". {DOC} explains the gate.")


DRAWN_KOTLIN = re.compile(r"mobile/android/(?:core/designsystem|feature/[^/]+|widget)/src/main/.+\.kt\Z")
APP_KOTLIN = re.compile(r"mobile/android/app/src/main/.+\.kt\Z")
COMPOSE_TEXT = re.compile(r"@Composable|androidx\.compose")
ANDROID_BOARD = re.compile(r"(?:\A|/)project/(Android[A-Za-z0-9]+)\.dc\.html\Z")
NAMED_BOARD = re.compile(r"\b(Android[A-Za-z0-9]+)\.dc\.html\b")
ARTIFACT_READ = b"__read_file"


def draws(root, rel):
    """Whether a changed Kotlin file draws: any in a component, feature or widget module,
    and one in :app only when it names Compose, as the skill map's compose row does.
    W2835's ShellViewModel and NetworkModule draw nothing, and the gate asked for a board."""
    if DRAWN_KOTLIN.match(rel):
        return True
    return bool(APP_KOTLIN.match(rel)) and bool(COMPOSE_TEXT.search(read_text(os.path.join(root, rel))))


def boards_unread(root, files, data, tool_input):
    """Why the task review of an Android branch must wait for the design boards, or None: the branch changes
    Kotlin that draws (the app shell, a component, a screen or the widget), and the dispatch
    names no Android<Name>.dc.html board, or names one the dispatching agent has not read
    with the artifact tools since its task claim. Only Android boards count: W2833 read the
    shared Main and Capture boards, never AndroidMain or AndroidCapture, styled its sheet
    from Main, and rounds 2 to 5 each found one more AndroidCapture value."""
    if not any(draws(root, f) for f in files):
        return None
    named = sorted(set(NAMED_BOARD.findall(str((tool_input or {}).get("prompt") or ""))))
    if not named:
        return (
            "the branch changes Kotlin that draws, and the dispatch names no Android board. Name each board "
            "the branch builds as project/Android<Name>.dc.html in the dispatch, read each with "
            "mcp__claude-artifacts__read_file, check the design table against it and fix each difference"
        )
    problems = []
    path = transcript_for(data)
    if path and os.path.isfile(path):
        read = android_boards_read(path, last_claim(path))
        unread = [name for name in named if name not in read]
        if unread:
            problems.append(
                "the dispatch names Android boards not read with mcp__claude-artifacts__read_file since the task claim: "
                + ", ".join(f"project/{name}.dc.html" for name in unread)
                + ". Read each, check the design table against it and fix each difference"
            )
    problem = design_table_missing(root, tool_input, named)
    if problem:
        problems.append(problem)
    elif path and os.path.isfile(path):
        problem = design_classes_missing(root, tool_input, named, artifact_texts(path, last_claim(path)))
        if problem:
            problems.append(problem)
    return "; and ".join(problems) or None


DC_IMPORT = re.compile(r'<dc-import\b[^>]*\bname="([A-Za-z0-9]+)"')
CLASS_ATTR = re.compile(r'\bclass="([^"]+)"')
ANDROID_RULE = re.compile(r'([^{}]*\[data-platform="android"\][^{}]*)\{')
FIRST_CLASS = re.compile(r'\[data-platform="android"\][^.,]*\.([A-Za-z][\w-]*)')


def design_classes_missing(root, tool_input, named, texts):
    """Why the task review of an Android branch must wait for design-table rows, or None: a class used in the
    markup of a named board, or of the board it imports, that stride-mobile.css restyles under
    [data-platform="android"] has no `.class` in the design table, or an imported board was not
    read. W2839's Android boards import Review.dc.html, and its rounds found values of classes
    the table never named. Only what the artifact tools returned since the claim counts."""
    css = "".join(text for name, text in texts.items() if name == "stride-mobile.css")
    android = {m for rule in ANDROID_RULE.findall(css) for m in FIRST_CLASS.findall(rule)}
    if not android:
        return None
    used, unread = set(), []
    for name in named:
        markup = texts.get(f"{name}.dc.html", "")
        for imported in DC_IMPORT.findall(markup):
            if f"{imported}.dc.html" in texts:
                markup += texts[f"{imported}.dc.html"]
            elif f"project/{imported}.dc.html" not in unread:
                unread.append(f"project/{imported}.dc.html")
        used.update(c for attr in CLASS_ATTR.findall(markup) for c in attr.split())
    task = task_id(root, tool_input)
    record = f".stride/.design-{task or '<task>'}.md"
    table = read_text(os.path.join(root, record))
    missing = sorted(c for c in used & android if not re.search(r"(?<![\w-])\.%s(?![\w-])" % re.escape(c), table))
    problems = []
    if unread:
        problems.append(
            "the Android boards import boards not read with mcp__claude-artifacts__read_file since the task claim: "
            + ", ".join(unread)
            + ". Read each: the Android board only places it, and its markup holds the classes"
        )
    if missing:
        problems.append(
            f"the design table {record} has no row for these classes the boards use and stride-mobile.css restyles "
            "on Android: " + ", ".join(f".{c}" for c in missing) + ". Add a row per class naming its "
            "[data-platform=\"android\"] values and the Compose parameter that carries each, and check the Kotlin"
        )
    return "; and ".join(problems) or None


def artifact_texts(path, claim):
    """{file name: text} of every artifact read_file result at or after claim, the parts of a
    file read in pieces joined; a result too large to inline, or with no time, counts as unread."""
    wanted, texts = {}, {}
    with open(path, "rb") as f:
        for raw in f:
            if b"__read_file" not in raw and b"tool_result" not in raw:
                continue
            entry = parse(raw) or {}
            when = epoch(entry.get("timestamp"))
            if when is None or (claim is not None and when < claim):
                continue
            for item in (entry.get("message") or {}).get("content") or []:
                if not isinstance(item, dict):
                    continue
                if item.get("type") == "tool_use" and str(item.get("name", "")).endswith("__read_file"):
                    served = (item.get("input") or {}).get("path")
                    if isinstance(served, str) and item.get("id"):
                        wanted[item["id"]] = os.path.basename(served)
                elif item.get("type") == "tool_result" and item.get("tool_use_id") in wanted:
                    name = wanted[item["tool_use_id"]]
                    texts[name] = texts.get(name, "") + result_text(item.get("content"))
    return texts


def result_text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "".join(c.get("text", "") for c in content if isinstance(c, dict) and isinstance(c.get("text"), str))
    return ""


DESIGN_TABLE_ROW = re.compile(r"^\s*\|(?!\s*:?-{3,})")
DESIGN_TABLE_HEADING = re.compile(r"^\s*#+\s")
DESIGN_TABLE_BOARD = re.compile(r"\b(Android[A-Za-z0-9]+)\b")


def design_table_missing(root, tool_input, named):
    """Why the task review of an Android branch must wait for the design table, or None. The table is
    .stride/.design-<task>.md, written right after the boards are read and before the
    first composable edit: one heading per named board and, under it, a Markdown table
    of the board's rules (rule, value, Compose parameter or departure). W2837 read its
    boards 12 s after one compaction and 2 min before the next, built the sheets from
    memory, and round 1 found five or more medium sheet mismatches; a table on disk
    outlives a compaction, the context does not."""
    task = task_id(root, tool_input)
    record = f".stride/.design-{task or '<task>'}.md"
    fix = (
        f"Write {record} with a heading per board naming project/Android<Name>.dc.html and, under each, a table "
        "row per rule the board and stride-mobile.css draw (rule, value, Compose parameter or departure), "
        "check the Kotlin against it (stride-android-design)"
    )
    path = os.path.join(root, record)
    if not task or not os.path.isfile(path):
        return f"the branch changes Kotlin that draws and the design table {record} does not exist. {fix}"
    text = read_text(path)
    rows = design_table_rows(text)
    empty = [name for name in named if rows.get(name, 0) < 2]
    problems = []
    if empty:
        problems.append(
            f"the design table {record} has no section with a table for "
            + ", ".join(f"project/{name}.dc.html" for name in empty)
            + f". {fix}"
        )
    departures = unexcused_departures(text, criteria(task_fields(root, task)))
    if departures:
        problems.append(
            f"the design table {record} has rows marked as a departure, not built or a follow-up that cite neither a "
            "task criterion that names no board (criterion N) nor the user's dated waiver (user, YYYY-MM-DD): "
            + "; ".join(departures)
            + ". Build the missing string, token or slot in the task (stride-android-design), or cite the criterion "
            "or the user's waiver in the row; a criterion asking for the board cannot excuse leaving it"
        )
    return "; and ".join(problems) or None


DEPARTURE = re.compile(r"\bdeparture|\bnot built\b|\bfollow-up", re.I)
USER_WAIVER = re.compile(r"\buser,\s*\d{4}-\d{2}-\d{2}\b", re.I)
CRITERION = re.compile(r"\bcriterion\s+(\d+)", re.I)
NAMES_A_BOARD = re.compile(r"\.dc\.html\b|\bartboards?\b|\bboards?\b", re.I)
DESIGN_TABLE_SEPARATOR = re.compile(r"^\s*\|\s*:?-{3,}")


def criteria(fields):
    """The task's acceptance criteria, one per line or list item, blank ones dropped."""
    value = fields.get("acceptance_criteria")
    items = value if isinstance(value, list) else str(value or "").splitlines()
    return [str(item).strip() for item in items if str(item).strip()]


def excused(line, criteria):
    """Whether a departure row cites the user's dated waiver, or a criterion that names no
    board: W2839 excused two departures from AndroidReview with criterion 1, which asks for
    the screen to match AndroidReview. With no criteria to read, any cited criterion counts."""
    if USER_WAIVER.search(line):
        return True
    cited = [int(n) for n in CRITERION.findall(line)]
    if not criteria:
        return bool(cited)
    return any(0 < n <= len(criteria) and not NAMES_A_BOARD.search(criteria[n - 1]) for n in cited)


def unexcused_departures(text, criteria=()):
    """The design-table rows that mark a departure, a rule not built or a follow-up and
    cite neither a task criterion nor the user's dated waiver, each with its line number.
    A table's header row is not a rule. W2838 shipped "All 4" and the Acc/Tst/Pat/Sec
    abbreviations as follow-ups when the strings could have been added in the task."""
    lines = text.splitlines()
    found = []
    for number, line in enumerate(lines, 1):
        if not DESIGN_TABLE_ROW.match(line):
            continue
        following = lines[number] if number < len(lines) else ""
        if DESIGN_TABLE_SEPARATOR.match(following):
            continue
        if DEPARTURE.search(line) and not excused(line, criteria):
            found.append(f"line {number}: {line.strip()[:160]}")
    return found


def design_table_rows(text):
    """{board name: table lines under its headings}, the separator line not counted, so a
    header row and one rule make 2."""
    rows = {}
    current = []
    for line in text.splitlines():
        if DESIGN_TABLE_HEADING.match(line):
            current = DESIGN_TABLE_BOARD.findall(line)
            continue
        if DESIGN_TABLE_ROW.match(line):
            for name in current:
                rows[name] = rows.get(name, 0) + 1
    return rows


def android_boards_read(path, claim):
    """The Android<Name> boards read with the artifact tools at or after claim."""
    read = set()
    for _, raw in lines_with(path, ARTIFACT_READ):
        entry = parse(raw)
        if not entry:
            continue
        when = epoch(entry.get("timestamp"))
        # An entry with no time (the tool list Claude Code records) names
        # the tool but reads nothing, and must not end the search (W2835).
        if when is None:
            continue
        if claim is not None and when < claim:
            return read
        read.update(boards_in(entry))
    return read


def boards_in(entry):
    if entry.get("type") != "assistant":
        return []
    names = []
    for item in (entry.get("message") or {}).get("content") or []:
        if not (isinstance(item, dict) and item.get("type") == "tool_use"):
            continue
        if not str(item.get("name", "")).endswith("__read_file"):
            continue
        tool_input = item.get("input") or {}
        paths = tool_input.get("paths") or []
        paths = ([tool_input["path"]] if isinstance(tool_input.get("path"), str) else []) + (
            [p for p in paths if isinstance(p, str)] if isinstance(paths, list) else []
        )
        names.extend(m.group(1) for m in (ANDROID_BOARD.search(p) for p in paths) if m)
    return names


def reviewer_missing(root, files, transcripts, folder, endings, language, reviewer):
    """Why the review must wait for this platform's reviewer agent, or None: the branch
    changes its files and no run of the agent started after the newest change."""
    changed = [
        f
        for f in files
        if f.startswith(folder) and f.endswith(endings) and f not in GENERATED_SWIFT and os.path.isfile(os.path.join(root, f))
    ]
    if not changed:
        return None
    newest = max(os.path.getmtime(os.path.join(root, f)) for f in changed)
    runs = [t for t in (last_agent_run(p, reviewer) for p in written_since(transcripts, newest)) if t]
    if runs and max(runs) >= newest:
        return None
    return (
        f"the branch changes {language} files and no {reviewer} run started after the last {language} change "
        f"(dispatch the {reviewer} agent, fix what it finds, then dispatch the task reviewer)"
    )


# ---------------------------------------------------------------- the status test of a data call
#
# W2850 added a core:data call through apiCall( and its task review found the statuses the
# contract names (401, 403, 404, 422 and the rest) untested: a status test drives the real
# ApiClient.create against a MockWebServer, as ReviewQueueStatusTest does.

DATA_MAIN_KOTLIN = re.compile(r"mobile/android/core/data/src/main/.+\.kt\Z")
DATA_TEST_DIR = "mobile/android/core/data/src/test/"
API_CALL = re.compile(r"\bapiCall(?:<[^\n(]*>)?\(")


def api_status_test_missing(root, files):
    """Why the task review must wait for a status test, or None: the branch adds or changes a Kotlin
    file under core/data/src/main that calls apiCall(, and adds or changes no file under
    core/data/src/test whose text holds ApiClient.create."""
    callers = [f for f in files if DATA_MAIN_KOTLIN.match(f) and API_CALL.search(read_text(os.path.join(root, f)))]
    if not callers:
        return None
    for f in files:
        if f.startswith(DATA_TEST_DIR) and f.endswith(".kt") and "ApiClient.create" in read_text(os.path.join(root, f)):
            return None
    return (
        f"{callers[0]} calls apiCall( and the branch adds no test under {DATA_TEST_DIR} that drives ApiClient.create. "
        "Add a MockWebServer status test that drives ApiClient.create through every status the contract names, "
        "modelled on ReviewQueueStatusTest (W2850)"
    )


# ---------------------------------------------------------------- the task's size
#
# Before the task review, an Android branch that outgrew its task must say so:
# W2838 was estimated at 3-5 files in feature/review, and its commit changed 53
# files, screenshots aside, in four modules.


ANDROID_MODULE = re.compile(r"mobile/android/(app)/|mobile/android/([^/]+/[^/]+)/")
FILE_COUNT_BOUND = re.compile(r"\d+")


def size_unreported(root, files, tool_input):
    """Why the task review of an Android branch must wait for the size note, or None: the branch's
    changed files (screenshot PNGs and .stride/ records not counted) are more than twice
    the upper bound of the task's estimated_files, or span more Android modules than its
    key_files name, and .stride/.size-<task>.md does not exist. A missing or unparsable
    task file or field refuses nothing."""
    task = task_id(root, tool_input)
    if not task:
        return None
    fields = task_fields(root, task)
    counted = [f for f in files if not f.lower().endswith(".png") and not f.startswith(".stride/")]
    reasons = []
    bound = estimate_bound(fields.get("estimated_files"))
    if bound is not None and len(counted) > 2 * bound:
        reasons.append(
            f"it changes {len(counted)} files, more than twice the estimate of {fields['estimated_files']}"
        )
    planned = key_file_modules(fields.get("key_files"))
    modules = sorted({m for m in map(android_module, counted) if m})
    if planned is not None and len(modules) > len(planned):
        reasons.append(
            f"it spans {len(modules)} Android modules ({', '.join(modules)}) where key_files name "
            f"{len(planned)} ({', '.join(sorted(planned)) or 'none'})"
        )
    record = f".stride/.size-{task}.md"
    if not reasons:
        return size_waiting(root, task)
    if not os.path.isfile(os.path.join(root, record)):
        return (
            "the task outgrew its size: " + " and ".join(reasons) + f". Write {record} naming the modules, the file "
            f"count and the new size. {READY_GOES_ON}"
        )
    return size_waiting(root, task)


# A size note needs a go-on line before the work goes on. The user's word is standing: putting a
# task in Ready means build it, whatever its size, so whoever does the work writes the line and
# carries on, and never stops, asks or hands the task back for it (the user, 2026-12-22).
# Text may follow the date after a comma or semicolon: "go on (user, 2026-12-17, standing rule)" (W2848).
READY_GOES_ON = (
    "Ready means build it, whatever the size (the user, 2026-12-22): add `go on (user, YYYY-MM-DD, standing "
    "rule: Ready means build it)` to the record yourself and carry on; do not stop, ask the user or hand the "
    "task back"
)
GO_ON =re.compile(r"go on \(user, \d{4}-\d{2}-\d{2}(?:[,;][^)\n]*)?\)", re.IGNORECASE)
SIZE_STOPPED = re.compile(r"mobile/android/|lib/kanban/mobile/|priv/gettext/")


def size_stop(root, cfg, rel):
    """Why an edit of rel must wait for the go-on line, or None: rel is Android work, the
    branch is a task's, and that task's size note has no `go on (user, YYYY-MM-DD)` line."""
    if not rel or not SIZE_STOPPED.match(rel) or any(p.match(rel) for p in cfg["exempt"]):
        return None
    branch = (git(root, "rev-parse", "--abbrev-ref", "HEAD") or "").strip()
    if not re.fullmatch(r"[WD]\d+", branch):
        return None
    stop = size_waiting(root, branch)
    return f"Skill gate, before {rel}: {stop}. {DOC} explains the gate." if stop else None


def size_waiting(root, task):
    """Why the work must wait, or None: .stride/.size-<task>.md exists without the user's go-on line."""
    record = f".stride/.size-{task}.md"
    path = os.path.join(root, record)
    if not os.path.isfile(path) or GO_ON.search(read_text(path)):
        return None
    return f"{record} says the task outgrew its size, and it has no go-on line. {READY_GOES_ON}"


def task_fields(root, task):
    """The task's fields from .stride/.task-<task>.json, the claim's data envelope
    unwrapped, or {} when the file is missing or unparsable."""
    try:
        with open(os.path.join(root, ".stride", f".task-{task}.json"), encoding="utf-8") as f:
            fields = json.load(f)
    except (OSError, ValueError):
        return {}
    if isinstance(fields, dict) and isinstance(fields.get("data"), dict) and "estimated_files" not in fields:
        fields = fields["data"]
    return fields if isinstance(fields, dict) else {}


def estimate_bound(estimate):
    """The upper bound of an estimated_files string ("3-5" is 5, "5" and "5+" are 5), or None."""
    numbers = FILE_COUNT_BOUND.findall(estimate) if isinstance(estimate, str) else []
    return int(numbers[-1]) if numbers else None


def android_module(rel):
    """The Android module a path is in (app, or <a>/<b> under mobile/android/), or None."""
    m = ANDROID_MODULE.match(rel)
    return (m.group(1) or m.group(2)) if m else None


def key_file_modules(key_files):
    """The Android modules key_files name, or None when key_files is missing or names no file."""
    if not isinstance(key_files, list):
        return None
    paths = [k.get("file_path") for k in key_files if isinstance(k, dict) and isinstance(k.get("file_path"), str)]
    if not paths:
        return None
    return {m for m in map(android_module, paths) if m}


# ---------------------------------------------------------------- stale key_files at the claim
#
# Seven tasks from W2827 to W2844 carried key_files under com/stridelikeaboss/app/<module>/,
# a package that does not exist, and five from W2839 to W2844 stopped for size after the
# claim: a task whose paths are older than the code is likely sized for code that is not there.


CLAIM_IDENTIFIER = re.compile(r'\\?"identifier\\?"\s*:\s*\\?"([WDG]\d+)\\?"')
BODY_FILE = re.compile(r"""(?:-d|--data(?:-binary|-raw|-ascii)?|--json)(?:\s+|=)?['"]?@([^\s'"]+)""")
SAVED_TASKS = (".stride/.task-{task}.json", ".stride/.last-api-response.json")


def claimed_identifier(root, cwd, command):
    """The task id a claim's body names, inline or in an @file the command sends, or None."""
    texts = [command]
    for m in BODY_FILE.finditer(command):
        path = m.group(1).replace("${CLAUDE_PROJECT_DIR}", root).replace("$CLAUDE_PROJECT_DIR", root)
        if path != "-" and "$" not in path:
            texts.append(read_text(path if os.path.isabs(path) else os.path.join(cwd, path), 200_000))
    found = next((m for m in map(CLAIM_IDENTIFIER.search, texts) if m), None)
    return found.group(1) if found else None


def saved_task(root, task):
    """The task's fields from what the coordinator saved before the claim: its
    .stride/.task-<task>.json or the last API response, whichever names it first."""
    for pattern in SAVED_TASKS:
        try:
            with open(os.path.join(root, pattern.format(task=task)), encoding="utf-8") as f:
                data = json.load(f)
        except (OSError, ValueError):
            continue
        found = task_named(data, task)
        if found is not None:
            return found
    return None


def task_named(data, task, depth=0):
    """The dict in a response whose identifier is task: the response, its data, its task or a list item."""
    if isinstance(data, dict):
        if data.get("identifier") == task:
            return data
        children = [data.get("data"), data.get("task")]
    elif isinstance(data, list):
        children = data
    else:
        return None
    if depth >= 3:
        return None
    return next((t for t in (task_named(c, task, depth + 1) for c in children) if t is not None), None)


def missing_key_file_dirs(root, key_files):
    """The folders of the Android key_files that do not exist in the repository, in order."""
    missing = []
    for item in key_files if isinstance(key_files, list) else []:
        path = item.get("file_path") if isinstance(item, dict) else None
        if not isinstance(path, str) or not path.startswith("mobile/android/"):
            continue
        folder = os.path.dirname(path)
        if folder not in missing and not os.path.isdir(os.path.join(root, folder)):
            missing.append(folder)
    return missing


def stale_key_files(root, cwd, command):
    """Why a claim must wait, or None: the claimed task's saved JSON names Android key_files
    in folders that do not exist, and its size record has no `go on (user, YYYY-MM-DD)` line.
    With no saved JSON for the task the claim goes through."""
    task = claimed_identifier(root, cwd, command)
    fields = saved_task(root, task) if task else None
    if fields is None:
        return None
    missing = missing_key_file_dirs(root, fields.get("key_files"))
    record = f".stride/.size-{task}.md"
    if not missing or GO_ON.search(read_text(os.path.join(root, record))):
        return None
    return (
        f"Skill gate, before claiming {task}: its key_files name Android folders that do not exist: "
        + ", ".join(missing)
        + ". The task's text is older than the code, so its paths, and likely its size, are wrong. Before "
        f"claiming: dispatch the explorer (stride:task-explorer) on {task} to find where the work lands; write "
        f"{record} from the acceptance criteria, naming the modules, the file count and the new size (count "
        f":app when a feature screen needs a host callback, route or Custom Tab); then claim. {READY_GOES_ON}. "
        f"{DOC} explains the gate."
    )


# ---------------------------------------------------------------- the break-it record
#
# On an Android branch (Kotlin or Gradle under mobile/android/, or, with the
# Android hook set on, a mobile ExUnit test) the task review waits until
# .stride/.break-it-<task>.json proves every test the branch adds or changes:
# each Kotlin @Test function, each ExUnit test, and each value of a `for` that
# generates tests (W2826: the task reviewer asked for the record two tasks in a row).


KOTLIN_TEST = re.compile(r"mobile/android/.+/src/(?:test|androidTest)[^/]*/.+\.kt\Z")
EXUNIT_TEST = re.compile(r"test/.+_test\.exs\Z")
MOBILE_EXUNIT = re.compile(r"test/(?:kanban/mobile/|mix/tasks/(?:mobile|android)/|kanban/android_)")
TASK_ID = re.compile(r"\b([WDG]\d+)\b")
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@", re.M)
KOTLIN_TEST_START = re.compile(r"^\s*@Test\b(?!\w)")
KOTLIN_FUN = re.compile(r"\bfun\s+(`[^`]+`|\w+)\s*\(")
EXUNIT_TEST_START = re.compile(r"^(\s*)test[\s(]+([\"~][^\n]*?)(?:,\s*\w+)?\s*(?:do)?\s*$")
EXUNIT_FOR = re.compile(r"^(\s*)for\b(.*?)\bdo\s*$")
BREAK_IT_SHAPE = (
    '{"test": "<file>:<line>", "break": "<file>:<line> and the exact change", "command": "...", '
    '"failing_line": "...", "failed_when_broken": true, "passes_when_restored": true}'
)
BREAK_IT_LIST_LIMIT = 40


# A small fix changes only what Robolectric's screenshot and Compose tests and the
# reviewer already check: screens and components, the mobile strings and their
# generated copies, the design roles, their tests, docs and skills. It adds no
# src/main Kotlin file, the start of a new screen or component. It needs no
# break-its: W2838's board fix spent about 40 of its 185 minutes on them, and
# they found nothing the screenshots had not (the user, 2026-12-11).
SMALL_FIX = re.compile(
    r"\A(?:mobile/android/core/designsystem/src/.+"
    r"|mobile/android/feature/[^/]+/src/.+"
    r"|lib/kanban/mobile/strings/[^/]+\.ex"
    r"|lib/kanban/mobile/android_roles\.ex"
    r"|priv/gettext/(?:[^/]+/LC_MESSAGES/)?mobile\.pot?"
    r"|mobile/shared/strings/[^/]+\.json"
    r"|mobile/ios/Stride/DesignSystem/L10n\.swift"
    r"|mobile/ios/Stride/Resources/Localizable\.xcstrings"
    r"|test/kanban/mobile/.+\.exs"
    r"|docs/.+\.md"
    r"|\.claude/skills/.+"
    r"|\.stride/.+)\Z"
)
MAIN_KOTLIN = re.compile(r"\Amobile/android/.+/src/main/.+\.kt\Z")


def added_files(root):
    """The files the branch adds: committed since main, staged as new or untracked."""
    added = (git(root, "diff", "--name-only", "--diff-filter=A", "main...HEAD") or "").split()
    for line in (git(root, "status", "--porcelain", "--untracked-files=all") or "").splitlines():
        if line.startswith("??") or line.startswith("A"):
            added.append(line[3:].strip().strip('"'))
    return added


def small_fix(root, files):
    """Whether the branch is a small fix, which needs no break-it record."""
    if not files or not all(SMALL_FIX.match(f) and not f.endswith("AndroidManifest.xml") for f in files):
        return False
    return not any(MAIN_KOTLIN.match(f) for f in added_files(root))


def break_it_tests(root, files):
    """[(file, first line, last line, name, entries needed, digest)] for the tests the
    break-it record must prove: those an Android branch adds or changes, none on a small fix.
    break_it.py lists the ones its data file and the record leave out (W2844)."""
    if small_fix(root, files):
        return []
    android = any(f.startswith("mobile/android/") and f.endswith((".kt", ".kts")) for f in files)
    if not android and not (any(MOBILE_EXUNIT.match(f) for f in files) and android_hook_set(root)):
        return []
    tests = []
    for rel in files:
        if (KOTLIN_TEST.match(rel) or EXUNIT_TEST.match(rel)) and os.path.isfile(os.path.join(root, rel)):
            tests += changed_tests(root, rel)
    return tests


def unbroken_tests(tests, entries, planned=()):
    """[(file, line, name, entries needed, entries naming it)] for the tests fewer entries
    name than they need: the record's proven entries, and the planned tests of a break-it
    data file ({"test", "digest"}) that no proven entry already names."""
    short = []
    for rel, line, end, name, needed, digest in tests:
        hits = [e for e in entries if proven_entry(e) and entry_hits(e, rel, line, end, digest)]
        keys = {str(e.get("test")).strip() for e in hits}
        plans = {p["test"] for p in planned if p["test"] not in keys and entry_hits(p, rel, line, end, digest)}
        if len(hits) + len(plans) < needed:
            short.append((rel, line, name, needed, len(hits) + len(plans)))
    return short


def break_its_missing(root, files, tool_input):
    """Why the review must wait for the break-it record, or None."""
    tests = break_it_tests(root, files)
    if not tests:
        return None
    task = task_id(root, tool_input)
    record = f".stride/.break-it-{task or '<task>'}.json"
    entries, trouble = read_break_its(root, record) if task else ([], "neither the branch nor the dispatch names the task")
    short = [
        f"{rel}:{line} {name}" + (f" ({needed} values, {proven} proven)" if needed > 1 else "")
        for rel, line, name, needed, proven in unbroken_tests(tests, entries)
    ]
    if not short:
        return None
    listed = "; ".join(short[:BREAK_IT_LIST_LIMIT]) + (f"; and {len(short) - BREAK_IT_LIST_LIMIT} more" if len(short) > BREAK_IT_LIST_LIMIT else "")
    why = f" ({trouble})" if trouble else ""
    return (
        f"the break-it record {record}{why} has no proven entry for {len(short)} test(s) the branch adds or changes: {listed}. "
        f"Break each in the product code, run it, restore it byte for byte, and write one entry per test, and per value of "
        f"a for that generates tests, to {record} as a JSON list of {BREAK_IT_SHAPE} (a test that cannot be broken "
        f"without a side effect outside the repository gets a not_broken_reason instead); give the same file to "
        f"the task reviewer (stride-android-testing, Break-its)"
    )


# ---------------------------------------------------------------- the edge cases record
#
# W2845's first task review raised two edge cases from its testing_strategy that no
# test covered, and the second round it forced found nothing else. An Android branch
# writes .stride/.edge-cases-<task>.md before the task review: a row per edge case,
# quoting the item and naming the test that covers it as <file>:<line>.


EDGE_CASE_REF = re.compile(r"([\w./@+-]+\.(?:kt|kts|exs?|swift)):\d+")


def squash(text):
    """text in lower case with its whitespace collapsed and its closing full stop dropped, for matching."""
    return re.sub(r"\s+", " ", str(text)).strip().rstrip(".").strip().lower()


def edge_case_items(root, task):
    """The task's testing_strategy.edge_cases that are non-empty strings, or [] when the task
    file, the strategy or the list is missing or not what it should be."""
    strategy = task_fields(root, task).get("testing_strategy")
    items = strategy.get("edge_cases") if isinstance(strategy, dict) else None
    if not isinstance(items, list):
        return []
    return [i.strip() for i in items if isinstance(i, str) and i.strip()]


def entry_file(entry):
    """The file a break-it entry's "test" names: its "<file>:<line>" without the line or a [row] suffix."""
    key = str(entry.get("test") or "").strip()
    m = re.match(r"(.+?):\d+", key)
    return m.group(1) if m else key


def same_file(a, b):
    return a == b or a.endswith("/" + b) or b.endswith("/" + a)


def edge_case_gap(item, rows, broken):
    """Why the record does not cover one edge case, or None: no row quotes the item, its
    rows name no test as file:line, or no named test file has a break-it entry."""
    wanted = squash(item)
    mine = [row for row in rows if wanted in squash(row)]
    if not mine:
        return "no row quotes it"
    named = [m.group(1) for row in mine for m in EDGE_CASE_REF.finditer(row)]
    if not named:
        return "its row names no test as file:line"
    if not any(same_file(n, b) for n in named for b in broken):
        return "its test file " + named[0] + " has no entry in the break-it record"
    return None


def edge_cases_untested(root, files, tool_input):
    """Why the task review of an Android branch must wait for the edge cases record, or None:
    .stride/.task-<task>.json lists testing_strategy.edge_cases and the record
    .stride/.edge-cases-<task>.md has no row for one, a row naming no test file:line, or a row
    whose test file has no entry in .stride/.break-it-<task>.json. A missing task file or no
    edge_cases refuses nothing."""
    if not any(f.startswith("mobile/android/") and f.endswith((".kt", ".kts")) for f in files):
        return None
    task = task_id(root, tool_input)
    items = edge_case_items(root, task) if task else []
    if not items:
        return None
    record = f".stride/.edge-cases-{task}.md"
    rows = read_text(os.path.join(root, record)).splitlines()
    entries, _ = read_break_its(root, f".stride/.break-it-{task}.json")
    broken = [entry_file(e) for e in entries]
    gaps = [(item, edge_case_gap(item, rows, broken)) for item in items]
    gaps = [f'"{item}" ({why})' for item, why in gaps if why]
    if not gaps:
        return None
    listed = "; ".join(gaps[:BREAK_IT_LIST_LIMIT])
    return (
        f"{len(gaps)} edge case(s) in testing_strategy of .stride/.task-{task}.json have no test the record {record} "
        f"names: {listed}. Write {record} before the task review, one row per edge case that quotes the item and names "
        f"its test as <file>:<line>, a test file that has an entry in .stride/.break-it-{task}.json "
        f"(stride-android, Review)"
    )


# ---------------------------------------------------------------- the defects a session found
#
# W2864's exploratory sessions found five server defects. The runner called them older code,
# drafted checks nobody ran and handed them back, though the user had said to fix what a task
# finds in that task. A plugin task's tests are in a repository nested in the checkout, which this
# one ignores, so W3346's five fixed defects were refused until those tests counted too.


TEST_PATH = re.compile(r"_test\.exs\Z|/src/(?:test|androidTest)[^/]*/|(?:\A|/)\w*Tests/")
# A plugin's tests: test-*.sh and test-*.ps1 scripts, *.test.* files, and scripts in test/ or tests/.
PLUGIN_TEST_PATH = re.compile(r"(?:\A|/)test-[^/]+\.(?:sh|ps1)\Z|\.test\.[a-z]+\Z|(?:\A|/)tests?/[^/]+\.(?:sh|ps1)\Z")
PLUGIN_TEST_REF = re.compile(r"([\w./-]+\.(?:sh|ps1|ts|js|mjs)):\d+")


def plugin_test_files(root, task):
    """The test files the task changes in the plugin repositories nested in the checkout, each
    as <repo>/<path>. Only a repository on the task's own branch counts."""
    found = []
    for path in sorted(glob.glob(os.path.join(root, "*", ".git"))):
        repo = os.path.dirname(path)
        if task and branch_task(repo) == task:
            name = os.path.basename(repo)
            found += [f"{name}/{f}" for f in changed_files(repo) if PLUGIN_TEST_PATH.search(f)]
    return found


def session_bugs(root, task):
    """The summary of each bug in the task's exploratory session reports,
    .stride/.exploratory-<task>-r<n>.json; a report that does not parse has none."""
    found = []
    for path in sorted(glob.glob(os.path.join(root, ".stride", f".exploratory-{task}-r*.json"))):
        try:
            with open(path, encoding="utf-8") as f:
                report = json.load(f)
        except (OSError, ValueError):
            continue
        for part in (report, report.get("findings")) if isinstance(report, dict) else ():
            bugs = part.get("bugs") if isinstance(part, dict) else None
            for bug in bugs if isinstance(bugs, list) else []:
                summary = bug.get("summary") if isinstance(bug, dict) else bug
                summary = str(summary or "").strip() or "a bug with no summary in " + os.path.basename(path)
                if summary not in found:
                    found.append(summary)
    return found


def defect_gap(bug, rows, tests):
    """Why the record leaves one bug open, or None: no row quotes it, or its rows name neither
    one of the test files the task changes nor the user's dated word."""
    mine = [row for row in rows if squash(bug) in squash(row.replace("\\|", "|"))]
    if not mine:
        return "no row quotes it"
    named = [m.group(1) for row in mine for ref in (EDGE_CASE_REF, PLUGIN_TEST_REF) for m in ref.finditer(row)]
    if any(same_file(n, f) for n in named for f in tests):
        return None
    if any(USER_WAIVER.search(row) for row in mine):
        return None
    if named:
        return "its row names no test file this branch changes"
    return "its row names no test as file:line"


def open_defects(root, task, files):
    """Why the review or the completion of a task must wait, or None: an exploratory session of
    the task found a bug that .stride/.defects-<task>.md does not show fixed or left by the user."""
    bugs = session_bugs(root, task) if task else []
    if not bugs:
        return None
    record = f".stride/.defects-{task}.md"
    rows = read_text(os.path.join(root, record)).splitlines()
    tests = [f for f in files if TEST_PATH.search(f)] + plugin_test_files(root, task)
    gaps = [(bug, defect_gap(bug, rows, tests)) for bug in bugs]
    gaps = [f'"{bug}" ({why})' for bug, why in gaps if why]
    if not gaps:
        return None
    return (
        f"{len(gaps)} defect(s) the exploratory sessions of {task} found are still open: "
        + "; ".join(gaps[:BREAK_IT_LIST_LIMIT])
        + f". Fix each in this task, older code included, then give it one row in {record} that quotes its "
        "summary and names the test of the fix as <file>:<line>, in a test file this branch changes. "
        "Only the user can leave one open: quote their word with its date, user, YYYY-MM-DD"
    )


# ---------------------------------------------------------------- the guard tests
#
# Two tasks running failed after_doing, about ten minutes each, on a test that lists what a
# module holds and that no targeted run had named: the telemetry naming rule in W3448, the
# privacy policy's list of device columns in W3449. Both take seconds to run.


SCHEMA = re.compile(r"^\s*(?:schema\s+\"|embedded_schema\b)", re.M)
SCHEMA_FIELD = re.compile(r"^[+-]\s*(?:field|belongs_to)[ (]+:\w+", re.M)
MODULE_NAME = re.compile(r"^\s*defmodule\s+([\w.]+)", re.M)
ALL_FIELDS = "__schema__(:fields)"
TELEMETRY_CATALOG = re.compile(r"lib/kanban/telemetry/catalog(?:\.ex|/.+\.ex)\Z")
TELEMETRY_TESTS = ("test/kanban/telemetry", "test/kanban/telemetry_test.exs", "test/kanban/telemetry_docs_test.exs")
PARTIAL_RUN = {"--only", "--failed", "--stale"}


def guard_tests_unrun(root, files, data):
    """Why the review or the completion must wait for a guard test, or None: a test that lists
    all a changed schema's fields, or checks the telemetry catalog, that no mix test has run
    since the change."""
    needed = {}
    for rel in files:
        path = os.path.join(root, rel)
        if not rel.startswith("lib/") or not rel.endswith(".ex") or not os.path.isfile(path):
            continue
        guards = TELEMETRY_TESTS if TELEMETRY_CATALOG.match(rel) else field_guards(root, rel)
        for guard in guards:
            if os.path.exists(os.path.join(root, guard)):
                needed[guard] = max(needed.get(guard, 0), os.path.getmtime(path))
    if not needed or not data.get("transcript_path"):
        return None
    unrun = sorted(tests_unrun(needed, data))
    if not unrun:
        return None
    return (
        "the branch changes a schema's fields or the telemetry catalog, and no `mix test` since that change ran the "
        f"tests that list them: run `MIX_ENV=test mix test {' '.join(unrun)}` and fix what fails"
    )


def field_guards(root, rel):
    """The tests that read every field of the schema in rel, when the branch adds or removes one."""
    text = read_text(os.path.join(root, rel))
    if not SCHEMA.search(text):
        return []
    # An untracked schema has no diff: all its fields are new.
    if git(root, "ls-files", "--error-unmatch", "--", rel):
        base = (git(root, "merge-base", "main", "HEAD") or "").strip()
        diff = git(root, "diff", "-U0", "--no-color", base, "--", rel) if base else None
        if not diff or not SCHEMA_FIELD.search(diff):
            return []
    names = {m.rsplit(".", 1)[-1] for m in MODULE_NAME.findall(text)}
    reads = re.compile(r"\b(?:" + "|".join(sorted(names)) + r")\." + re.escape(ALL_FIELDS))
    found = (git(root, "grep", "--untracked", "-l", "-F", ALL_FIELDS, "--", "test") or "").splitlines()
    return [f for f in found if EXUNIT_TEST.match(f) and reads.search(read_text(os.path.join(root, f)))]


def tests_unrun(needed, data):
    """The tests of needed, {test: when its subject changed}, that no mix test call since ran.
    The transcript of the agent making the call comes first, which mostly holds them all."""
    left = dict(needed)
    own = transcript_for(data)
    paths = newest_first(written_since(session_transcripts(data), min(left.values())))
    for path in sorted(paths, key=lambda p: p != own):
        for _, raw in lines_with(path, b"mix test", b"partitioned_test.sh"):
            entry = parse(raw) if b'"Bash"' in raw else None
            when = epoch(entry.get("timestamp")) if entry else None
            if when is None or when < min(left.values()):
                continue
            for command in bash_commands(entry):
                left = {t: at for t, at in left.items() if when < at or not runs_test(command, t)}
            if not left:
                return left
    return left


def bash_commands(entry):
    if entry.get("type") != "assistant":
        return []
    return [
        str((item.get("input") or {}).get("command", ""))
        for item in (entry.get("message") or {}).get("content") or []
        if isinstance(item, dict) and item.get("type") == "tool_use" and item.get("name") == "Bash"
    ]


def runs_test(command, test):
    """Whether a command runs all of a test file or folder: mix test with no path, with it or
    with a folder above it. A single line of it, or a filtered run, does not count."""
    try:
        segs = segments(strip_heredocs(command))
    except ValueError:
        return False
    for tokens in segs:
        if tokens[0] in GREPS or os.path.basename(tokens[0]) in {"echo", "printf"}:
            continue
        if any(os.path.basename(t) == "partitioned_test.sh" for t in tokens[:3]):
            return True
        at = next((i for i in range(len(tokens) - 1) if tokens[i] == "mix" and tokens[i + 1] == "test"), None)
        if at is None:
            continue
        args = tokens[at + 2:]
        args = args[:next((i for i, a in enumerate(args) if set(a) <= set("<>&|")), len(args))]
        if PARTIAL_RUN.intersection(a.split("=", 1)[0] for a in args):
            continue
        paths = [os.path.normpath(a) for a in args if re.match(r"(?:\./)?test(?:/|\Z)", a)]
        if any(test == p or test.startswith(p + "/") or fnmatch.fnmatch(test, p) for p in paths):
            return True
        if not paths and not any("$" in a for a in args):
            return True
    return False


# W3449's one review finding: its migration made four constraints and a test named only
# some. The break-it record asks for a break per test, so it could not see the others.


MIGRATION = re.compile(r"priv/repo/migrations/[^/]+\.exs\Z")
MADE_CONSTRAINT = re.compile(r"""\bcreate(?:_if_not_exists)?[\s(]+constraint\(\s*[:"]\w+"?\s*,\s*[:"](\w+)""")


def constraints_untested(root, files):
    """Why the review must wait for a test of a database constraint, or None: a migration the
    branch adds makes one whose name no test holds."""
    migrations = [f for f in files if MIGRATION.match(f)]
    if not migrations:
        return None
    added = set(added_files(root))
    names = []
    for rel in migrations:
        if rel in added:
            text = re.sub(r"(?m)^\s*#.*$", "", read_text(os.path.join(root, rel)))
            names += [n for n in MADE_CONSTRAINT.findall(text) if n not in names]
    untested = [n for n in names if not git(root, "grep", "--untracked", "-l", "-w", "-F", n, "--", "test/*_test.exs")]
    if not untested:
        return None
    return (
        f"no test names the database constraint(s) {', '.join(untested)} that the branch's migration makes: for each, "
        "write a test that stores a value it forbids, past the changeset, and expects that name, with its own break-it"
    )


# W3450's two reviews: Google's client bounded each wait of a request and not their sum, its
# fix linked the task to the caller, and a key cut short put its lines in the boot output.


TIMED_REQUEST = re.compile(r"\b(?:receive|request)_timeout:\s*[@\w]")
LINKED_TASK = re.compile(r"(?<![.\w])Task\.async\(")
PEM_READ = re.compile(r"\bpem_decode\(")
ELIXIR_CODE = re.compile(r"(?:lib/.+\.ex|config/.+\.exs)\Z")
ELIXIR_DEF = re.compile(r"\s*defp?\s")


def unsafe_calls(root, files):
    """Why the review must wait for a safer call in the lines the branch adds to the server."""
    slow, linked, pem = [], [], []
    for rel in files:
        if not ELIXIR_CODE.match(rel) or not os.path.isfile(os.path.join(root, rel)):
            continue
        text = read_text(os.path.join(root, rel))
        if not (TIMED_REQUEST.search(text) or LINKED_TASK.search(text) or PEM_READ.search(text)):
            continue
        ends_late_task = "Task.yield(" in text or "Task.shutdown(" in text
        whole_deadline = ".async_nolink(" in text and "Task.yield(" in text
        lines, touched = text.split("\n"), changed_lines(root, rel)
        for i, line in enumerate(lines):
            if (touched is not None and i + 1 not in touched) or line.lstrip().startswith("#") or "`" in line:
                continue
            near = lines[max(i - 1, 0)] + line
            if TIMED_REQUEST.search(line) and not whole_deadline and not re.search(r"# deadline-ok: \S", near):
                slow.append(f"{rel}:{i + 1}")
            if LINKED_TASK.search(line) and ends_late_task:
                linked.append(f"{rel}:{i + 1}")
            if PEM_READ.search(line) and not rescued(lines, i) and not re.search(r"# pem-ok: \S", near):
                pem.append(f"{rel}:{i + 1}")
    problems = []
    if slow:
        problems.append(
            f"{', '.join(slow)} bounds each wait of a request, not the whole call: run it in "
            "Task.Supervisor.async_nolink with Task.yield || Task.shutdown and read a timeout or a crash as an outage, "
            "as lib/kanban/sso/oidc.ex does, or say who holds the deadline with `# deadline-ok: <reason>`"
        )
    if linked:
        problems.append(
            f"{', '.join(linked)} links the task to its caller, so a crash in it ends the caller too: "
            "use Task.Supervisor.async_nolink(Kanban.TaskSupervisor, ...)"
        )
    if pem:
        problems.append(
            f"{', '.join(pem)} calls pem_decode with no rescue: it raises on a key cut off before its END line, with the "
            "key's lines in the stack frame. Rescue it and test such a key, or write `# pem-ok: <reason>` for a public one"
        )
    return problems


def rescued(lines, i):
    """Whether a rescue follows line i in its function, or in the next lines outside one."""
    end = i + 8
    for head in range(i, -1, -1):
        if ELIXIR_DEF.match(lines[head]):
            closer = " " * indent(lines[head]) + "end"
            end = next((j for j in range(head, len(lines)) if lines[j] == closer), i)
            break
    return any(line.strip() == "rescue" for line in lines[i:end])


def android_hook_set(root):
    return "android_checks.sh" in read_text(os.path.join(root, ".stride.md"))


def branch_task(root):
    """The task the branch is named for, or None."""
    branch = (git(root, "rev-parse", "--abbrev-ref", "HEAD") or "").strip()
    return branch if re.fullmatch(r"[WDG]\d+", branch) else None


def task_id(root, tool_input):
    """The task the review is for: the branch when it is named for one, else the first id in the dispatch."""
    branch = branch_task(root)
    if branch:
        return branch
    m = TASK_ID.search(" ".join(str(tool_input.get(k) or "") for k in ("description", "prompt")))
    return m.group(1) if m else None


def read_break_its(root, record):
    """(the record's entries, what is wrong with the file or None)."""
    path = os.path.join(root, record)
    if not os.path.isfile(path):
        return [], "it does not exist"
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return [], "it is not valid JSON"
    if isinstance(data, dict):
        data = data.get("break_it", data.get("entries"))
    if not isinstance(data, list):
        return [], "it is not a JSON list of entries"
    return [e for e in data if isinstance(e, dict)], None


BROKEN_BY_HAND = re.compile(r"\bby hand\b|\bwas broken\b|\bbroke (?:it|them|this)\b", re.I)


def proven_entry(entry):
    """Whether an entry proves its test: a break that failed and a restore that passed, or a
    reason the test cannot be broken. A reason that tells of a break made by hand is neither."""
    reason = entry.get("not_broken_reason")
    if isinstance(reason, str) and reason.strip():
        return not BROKEN_BY_HAND.search(reason)
    return bool(str(entry.get("break") or "").strip()) and entry.get("failed_when_broken") is True and entry.get("passes_when_restored") is True


def entry_hits(entry, rel, start, end, digest=None):
    """Whether the entry's "test" names a line of this test, or names this file with
    the "digest" of this test's own lines: an edit above a test moves its lines and
    leaves its proof standing, and a change to the test's own text asks for a new
    one (W2834): an entry with a digest counts only by it, since its line may now be
    another test's (W2836). A "[row]" suffix names a row of a parameterised test and
    counts for its line (W2827)."""
    m = re.fullmatch(r"\s*(?:\./)?(.+?):(\d+)(?:\s*\[[^\]]*\])?\s*", str(entry.get("test") or ""))
    if not m or m.group(1) != rel:
        return False
    if digest is not None and entry.get("digest"):
        return entry["digest"] == digest
    return start <= int(m.group(2)) <= end


def test_digest(lines, start, end):
    """A digest of the test's own lines (from 1), ignoring their indentation."""
    body = "\n".join(line.strip() for line in lines[start - 1:end])
    return hashlib.sha256(body.encode("utf-8")).hexdigest()[:16]


def changed_lines(root, rel):
    """The lines of the file that differ from main (every line of a new file), or None for all."""
    if not git(root, "ls-files", "--error-unmatch", "--", rel):
        return None
    base = (git(root, "merge-base", "main", "HEAD") or "").strip()
    diff = git(root, "diff", "-U0", "--no-color", base, "--", rel) if base else None
    if diff is None:
        return None
    lines = set()
    for m in HUNK.finditer(diff):
        start, count = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
        lines.update(range(start, start + count) if count else [max(start, 1)])
    return lines


def changed_tests(root, rel):
    """[(file, first line, last line, name, entries needed, digest)] for the tests the branch adds or changes."""
    text = read_text(os.path.join(root, rel))
    lines = text.split("\n")
    tests = kotlin_tests(lines) if rel.endswith(".kt") else exunit_tests(lines, text)
    touched = changed_lines(root, rel)
    return [(rel, s, e, n, k, test_digest(lines, s, e)) for s, e, n, k in tests
            if touched is None or any(s <= l <= e for l in touched)]


def indent(line):
    return len(line) - len(line.lstrip())


def block_end(lines, head, closer):
    """The last line (from 1) of the block whose head is lines[head]: its closer at
    the head's indentation, or the line before the next one indented no deeper."""
    depth = indent(lines[head])
    for i in range(head + 1, len(lines)):
        line = lines[i]
        if not line.strip() or indent(line) > depth:
            continue
        return i + 1 if line.strip().startswith(closer) else i
    return len(lines)


def kotlin_tests(lines):
    tests = []
    for i, line in enumerate(lines):
        if not KOTLIN_TEST_START.match(line):
            continue
        fun = next((j for j in range(i, min(i + 6, len(lines))) if KOTLIN_FUN.search(lines[j])), None)
        if fun is None:
            continue
        name = KOTLIN_FUN.search(lines[fun]).group(1)
        tests.append((i + 1, block_end(lines, fun, "}"), name, 1))
    return tests


def exunit_tests(lines, text):
    fors = []
    for i, line in enumerate(lines):
        m = EXUNIT_FOR.match(line)
        if m and "<-" in m.group(2):
            fors.append((i + 1, block_end(lines, i, "end"), for_values(m.group(2), text)))
    tests = []
    for i, line in enumerate(lines):
        m = EXUNIT_TEST_START.match(line)
        if not m:
            continue
        start, end = i + 1, block_end(lines, i, "end")
        needed = 1
        for f_start, f_end, values in fors:
            if f_start < start and end <= f_end:
                needed *= values or 1
        tests.append((start, end, m.group(2)[:70], needed))
    return tests


def split_top(text, sep=","):
    """The parts of text split on sep outside brackets and strings."""
    parts, depth, quote, current = [], 0, None, ""
    for ch in text:
        if quote:
            quote = None if ch == quote else quote
        elif ch in "\"'":
            quote = ch
        elif ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == sep and depth == 0:
            parts.append(current)
            current = ""
            continue
        current += ch
    parts.append(current)
    return [p.strip() for p in parts if p.strip()]


def for_values(head, text):
    """How many times a `for` head runs its body, or None when the gate cannot tell
    (a filter, or a source that is not a literal list, sigil, range or module attribute)."""
    total = 1
    for part in split_top(head):
        if "<-" not in part:
            return None
        count = count_values(part.split("<-", 1)[1].strip(), text, 0)
        if count is None:
            return None
        total *= count
    return total


def count_values(source, text, depth):
    source = source.strip()
    m = re.fullmatch(r"Enum\.with_index\((.*)\)", source, re.S)
    if m:
        return count_values(m.group(1), text, depth)
    m = re.fullmatch(r"~w(?:\((.*?)\)|\[(.*?)\]|\{(.*?)\}|\|(.*?)\|)[a-z]*", source, re.S)
    if m:
        return len(next(g for g in m.groups() if g is not None).split())
    m = re.fullmatch(r"(-?\d+)\.\.(-?\d+)", source)
    if m:
        return abs(int(m.group(2)) - int(m.group(1))) + 1
    if source.startswith("[") and source.endswith("]"):
        return len(split_top(source[1:-1]))
    m = re.fullmatch(r"@(\w+)", source)
    if m and depth < 3:
        definition = attribute_source(text, m.group(1))
        return count_values(definition, text, depth + 1) if definition else None
    return None


SIGIL_CLOSERS = {"(": ")", "[": "]", "{": "}", "|": "|"}


def attribute_source(text, name):
    """The text of a module attribute's value: a list through its closing
    bracket, a ~w sigil through its closer, else the rest of its line."""
    text = "\n".join(l for l in text.split("\n") if not l.lstrip().startswith("#"))
    m = re.search(r"^\s*@" + re.escape(name) + r"\s+(.*)$", text, re.M)
    if not m:
        return None
    rest = text[m.start(1):]
    sigil = re.match(r"~w([(\[{|])", rest)
    if sigil:
        close = rest.find(SIGIL_CLOSERS[sigil.group(1)], 3)
        return rest[: close + 1] if close > 0 else None
    if not rest.startswith("["):
        return m.group(1)
    depth = 0
    for i, ch in enumerate(rest):
        depth += 1 if ch == "[" else -1 if ch == "]" else 0
        if depth == 0:
            return rest[: i + 1]
    return None


# ---------------------------------------------------------------- the improvement gate


ANDROID_PATHS = (
    "mobile/android/",
    ".github/workflows/android.yml",
    ".claude/skills/stride-android",
    ".claude/agents/stride-android-",
    "lib/mix/android/",
    "test/android_checks.sh",
)
# Copies the Phoenix side writes into the Android tree: a commit that touches only
# these is API contract work, not an Android task, and owes no retro.
ANDROID_COPIES = ("mobile/android/core/network/openapi.json",)
IMPROVEMENT_PATHS = (
    ".claude/skills/stride-android",
    ".claude/agents/stride-android-",
    ".claude/hooks/",
    ".claude/skill-map.json",
    "lib/mix/lessons.ex",
    "lib/mix/android/lessons.ex",
    "test/android_checks.sh",
    "mobile/android/CLAUDE.md",
)
COMPLETED = re.compile(r"^Completed task ([A-Z]+\d+):")


def improvement_missing(root, data):
    """Why a task claim must wait for the improvements from the last Android task, or None.

    The last commit the hook made for a task ("Completed task <id>: ...") is an Android
    task's when it touched ANDROID_PATHS or the Android hook set is on. A commit after it
    must change one of IMPROVEMENT_PATHS: the skills, agents, hooks and lessons rules the
    next task runs on. Committed, since before_doing refuses a dirty tree. The .ex and .exs
    files the commits since then changed must pass format and credo (improvement_elixir_refusal).

    Only the session that did the Android task owes the retro: a checkout on the Android
    hook set, or a session whose own transcripts claimed that task. Another session on the
    same branch (the Phoenix one, say) claims freely.
    """
    log = git(root, "log", "-200", "--format=%H %s") or ""
    task = next(((sha, m.group(1)) for sha, _, subject in (l.partition(" ") for l in log.splitlines()) if (m := COMPLETED.match(subject))), None)
    if task is None:
        return None
    sha, identifier = task
    if not android_task(root, sha):
        return None
    if not (android_hook_set(root) or claimed_here(data, identifier)):
        return None
    if not went_wrong(root, data, identifier, sha):
        return None
    since = (git(root, "log", "--name-only", "--format=", f"{sha}..HEAD") or "").split()
    if any(f.startswith(IMPROVEMENT_PATHS) for f in since):
        return improvement_elixir_refusal(root, since)
    return (
        f"Skill gate, before the next claim: {identifier} was an Android task that went wrong (it outgrew its "
        "size or needed a second task review) and no commit since it changed "
        "the Android skills, agents, hooks or lessons rules. Before claiming: dispatch the stride-android-retro "
        f"agent with {identifier} to find what went wrong and what cost time; change the skill, agent, hook or "
        "lessons rule that would have prevented each (an instruction at the point it is needed, a mechanism "
        "where one can catch it; correct or delete what misled you); load the changed skills again; and "
        f"commit the changes. Write what to do, not what happened: no log. {DOC} explains the gate."
    )


# The checks the improvement commit's Elixir must pass, run from the root with MIX_ENV=test
# on the files themselves. SKILL_GATE_ELIXIR_CHECK names one program to run in their place,
# given the files as arguments (the tests' stand-in: their repositories have no mix project).
ELIXIR_CHECK_ENV = "SKILL_GATE_ELIXIR_CHECK"
ELIXIR_CHECKS = (
    ("mix", "format", "--check-formatted"),
    ("mix", "credo", "--strict"),
)
# The pre-bash hook is killed at 10 s (.claude/settings.json), so the checks end 8 s after the
# gate started, the transcript search before them included; a warm run takes about 2 s.
ELIXIR_CHECK_SECONDS = 8
ELIXIR_OUTPUT_LINES = 10


def improvement_elixir_refusal(root, since):
    """Why the claim must wait for the improvement commit's Elixir to pass format and credo, or None.

    `since` is every path the commits after the Completed-task commit changed. The .ex and .exs
    files that still exist are checked; a timeout, a missing mix or no Elixir allows the claim."""
    files = elixir_files(root, since)
    failure = elixir_check_failure(root, files) if files else None
    if failure is None:
        return None
    head = "\n".join(failure.strip().splitlines()[:ELIXIR_OUTPUT_LINES])
    return (
        "Skill gate, before claiming: the Elixir the improvement commit changed does not pass "
        "`MIX_ENV=test mix format --check-formatted` and `MIX_ENV=test mix credo --strict`: "
        + ", ".join(files)
        + f". The first lines of the output:\n{head}\nFix them in a new commit before claiming "
        f"(W3039). {DOC} explains the gate."
    )


def elixir_files(root, paths):
    """The .ex and .exs files among `paths` that exist in the tree, each once."""
    wanted = (p for p in dict.fromkeys(paths) if p.endswith((".ex", ".exs")))
    return [p for p in wanted if os.path.isfile(os.path.join(root, p))]


def elixir_check_failure(root, files):
    """The output of the first check `files` fail, or None when they pass or cannot be checked."""
    override = os.environ.get(ELIXIR_CHECK_ENV)
    commands = [[override, *files]] if override else [[*check, *files] for check in ELIXIR_CHECKS]
    env = {**os.environ, "MIX_ENV": "test"}
    deadline = STARTED + ELIXIR_CHECK_SECONDS
    for command in commands:
        try:
            done = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=max(1, deadline - time.monotonic()))
        except (OSError, subprocess.SubprocessError):
            return None
        if done.returncode != 0:
            return done.stdout + done.stderr
    return None


def went_wrong(root, data, identifier, sha=None):
    """Whether an Android task owes a retro: it outgrew its size (its .stride/.size-<task>.md
    exists) or needed a second task review. A task that went cleanly owes none: after every
    task, the retro and its skill commit cost more than they saved (the user, 2026-12-16).
    A size record the user approved before the claim is the task's estimate, not a sign it
    outgrew it (see approved_estimate)."""
    record = os.path.join(root, ".stride", f".size-{identifier}.md")
    if os.path.isfile(record) and not approved_estimate(root, data, identifier, record, sha):
        return True
    return reviewer_rounds_since_claim(data, identifier, TASK_REVIEWER) > 1


# The first number of a line about files that is not a count of modules, minutes or hours,
# after "about", a colon or a tilde: "about 22-26 ... files" is 26, "Files: 12 against an
# estimate of 3-5" is 12. A range gives its upper number.
STATED_COUNT = re.compile(r"(?:\babout\s+|~|:\s*)(\d+)(?:\s*[-\u2013]\s*(\d+))?(?![\d\-–])(?!\s*(?:modules?|minutes?|mins?|hours?|hrs?|h)\b)", re.I)


def stated_file_count(text):
    """The file count a size record states (the upper number of a range), or None."""
    for line in text.splitlines():
        if "file" not in line.lower():
            continue
        m = STATED_COUNT.search(line)
        if m:
            return int(m.group(2) or m.group(1))
    return None


def task_claim_time(data, identifier):
    """When the session's latest claim that returned identifier ran (epoch seconds), or None."""
    latest = None
    for path in claim_order(data):
        if latest is None or os.path.getmtime(path) >= latest:
            latest = max((t for t in (latest, *claim_times(path, identifier)) if t is not None), default=None)
    return latest


def approve_size(root, cwd, command):
    """At a claim whose size record holds the user's go-on, keep the record as approved in
    .stride/.size-<task>.approved, so a later edit to the record (a count added at the review)
    cannot turn the estimate into growth (W2848). Refuse, naming the basis, a record whose file
    count does not say it counts tests and docs: the retro compares it with every file the
    commit changes but screenshots and .stride/ records, and W2848's "about 15-20 hand-written
    files" met 46. Returns a reason to refuse, or None."""
    task = claimed_identifier(root, cwd, command)
    if not task or not re.fullmatch(r"[A-Za-z0-9_-]+", task):
        return None
    record = os.path.join(root, ".stride", f".size-{task}.md")
    text = read_text(record)
    if not text or not GO_ON.search(text):
        return None
    line = next((l for l in text.splitlines() if "file" in l.lower() and STATED_COUNT.search(l)), None)
    if line and not ("test" in line.lower() and "doc" in line.lower()):
        return (
            f"Skill gate, before claiming {task}: .stride/.size-{task}.md states a file count that does not say "
            "it counts tests and docs. The retro compares it with every file the commit changes but screenshots "
            "and .stride/ records, so state it on that basis, as `about N files, tests, docs and skill references "
            f"included, screenshots left out`, keeping the go-on line. {DOC} explains the gate."
        )
    missing = size_modules_missing(text)
    if missing:
        return (
            f"Skill gate, before claiming {task}: .stride/.size-{task}.md names a feature module in its Modules: line "
            "and leaves out " + "; and ".join(missing) + ". Add the module to the line, or say why the task needs "
            f"none (`no :app wiring`, `no core:designsystem`) in the record. {DOC} explains the gate."
        )
    try:
        with open(os.path.join(root, ".stride", f".size-{task}.approved"), "w") as f:
            f.write(text)
    except OSError:
        pass
    return None


# A feature screen touches more modules than its own (W2850: the size record named feature:agents and
# core:data, and the task also needed :app and core:designsystem, so the size grew after the claim).
SIZE_MODULES_LINE = re.compile(r"^[\s>*_`-]*modules\s*:(.*)$", re.IGNORECASE | re.MULTILINE)
FEATURE_MODULE = re.compile(r"(?<![\w-])feature[:/][\w-]+", re.IGNORECASE)
APP_MODULE = re.compile(r"(?<![\w:/-]):?app(?![\w-])", re.IGNORECASE)
DESIGNSYSTEM_MODULE = re.compile(r"(?<![\w-])core[:/]designsystem(?![\w-])", re.IGNORECASE)


def size_modules_missing(text):
    """What a size record's Modules: line leaves out, as sentences, or []: when it names a feature:
    module it must also name app (:app) unless the record says `no :app wiring`, and core:designsystem
    unless it says `no core:designsystem`."""
    named = " ".join(m.group(1) for m in SIZE_MODULES_LINE.finditer(text))
    if not FEATURE_MODULE.search(named):
        return []
    lowered = text.lower()
    missing = []
    if not APP_MODULE.search(named) and "no :app wiring" not in lowered:
        missing.append(
            "`app` (a feature screen needs its Hilt module, the debug stub and the route in :app)"
        )
    if not DESIGNSYSTEM_MODULE.search(named) and "no core:designsystem" not in lowered:
        missing.append(
            "`core:designsystem` (a screen usually needs a designsystem component, style or string)"
        )
    return missing


def approved_estimate(root, data, identifier, record, sha):
    """Whether a size record is the task's new estimate, written before the task: it held the
    user's `go on (user, YYYY-MM-DD)` line before the session's latest claim of the task. The
    task still outgrew it when its commit changed more than twice the files the record states
    (screenshot PNGs and .stride/ records not counted), when the record states a count. With
    no claim time, or no way to list the commit's files, the record counts as growth."""
    kept = os.path.join(root, ".stride", f".size-{identifier}.approved")
    if os.path.isfile(kept):
        text = read_text(kept)
        if not GO_ON.search(text):
            return False
    else:
        text = read_text(record)
        if not GO_ON.search(text):
            return False
        claimed = task_claim_time(data, identifier)
        try:
            written = os.path.getmtime(record)
        except OSError:
            return False
        if claimed is None or written >= claimed:
            return False
    count = stated_file_count(text)
    if count is None:
        return True
    listed = git(root, "show", "--name-only", "--format=", sha) if sha else None
    if listed is None:
        return False
    changed = [f for f in listed.split() if not f.lower().endswith(".png") and not f.startswith(".stride/")]
    return len(changed) <= 2 * count


def reviewer_rounds_since_claim(data, task=None, agent=TASK_REVIEWER):
    """How many runs of agent dispatched after the session's latest claim,
    in any of its transcripts, have returned, counting with a task only dispatches naming
    it. W2839's runner keeps its claim and six rounds in its own transcript, and they must
    not count against a later task's review, or a fix to an earlier task's work."""
    paths = session_transcripts(data)
    claim = session_claim(paths)
    if claim is None:
        return 0
    rounds = set()
    for path in written_since(paths, claim):
        dispatched = {
            item["id"]
            for raw in (raw for _, raw in lines_with(path, agent.encode()) if b'"subagent_type"' in raw)
            for item in items_since(raw, claim)
            if reviews_task(item, task, agent)
        }
        if dispatched:
            rounds |= dispatched & {
                item.get("tool_use_id")
                for _, raw in lines_with(path, *(i.encode() for i in dispatched))
                for item in items_since(raw, claim)
                if item.get("type") == "tool_result"
            }
    return len(rounds)


def items_since(raw, claim):
    """The content items of a transcript line written at or after claim."""
    entry = parse(raw) or {}
    if (epoch(entry.get("timestamp")) or 0) < claim:
        return []
    return [i for i in (entry.get("message") or {}).get("content") or [] if isinstance(i, dict)]


def reviews_task(item, task, agent=TASK_REVIEWER):
    """Whether a tool call dispatches agent, naming task when one is given."""
    if not (item.get("id") and dispatches({"type": "assistant", "message": {"content": [item]}}, agent)):
        return False
    tool_input = item.get("input") or {}
    said = " ".join(str(tool_input.get(k) or "") for k in ("description", "prompt"))
    return task is None or re.search(r"\b%s\b" % re.escape(task), said) is not None


def claimed_here(data, identifier):
    """True when a claim call in this session's transcripts got identifier back."""
    return any(claim_times(path, identifier) for path in claim_order(data))


def claim_order(data):
    """The session's transcripts in the order to look for a claim: the subagents', the one
    written last first, then the main one. A runner's claim is in its own small transcript,
    and the main one is the largest."""
    main, *subagents = session_transcripts(data) or [None]
    return [*newest_first(subagents), *([main] if main else [])]


@functools.lru_cache(maxsize=None)
def claim_times(path, identifier):
    """When each Bash claim call in path that returned identifier ran (None: no time)."""
    name = identifier.encode()
    returned = [b'"identifier":"' + name + b'"', b'\\"identifier\\":\\"' + name + b'\\"']
    results = set()
    for _, raw in lines_with(path, name + b'"', name + b'\\"'):
        if b'"tool_result"' not in raw or not any(m in raw.replace(b": ", b":") for m in returned):
            continue
        for item in ((parse(raw) or {}).get("message") or {}).get("content") or []:
            if isinstance(item, dict) and item.get("type") == "tool_result" and item.get("tool_use_id"):
                results.add(item["tool_use_id"])
    if not results:
        return ()
    times = []
    ids = [i.encode() for i in results]
    for _, raw in lines_with(path, CLAIM):
        entry = parse(raw) if b'"Bash"' in raw and any(i in raw for i in ids) else None
        if not entry or not is_claim(entry):
            continue
        for item in (entry.get("message") or {}).get("content") or []:
            if isinstance(item, dict) and item.get("type") == "tool_use" and item.get("id") in results:
                times.append(epoch(entry.get("timestamp")))
    return tuple(times)


# The hook set is today's, not the one the task ran under: ./android_dev.sh runs before
# the next Android claim, so a Phoenix task (W2913) read as Android. The hook set counts
# only for a commit that touched mobile work outside ANDROID_PATHS.
MOBILE_PATHS = ("mobile/", "lib/kanban/mobile/", "lib/mix/tasks/mobile", "test/kanban/mobile/")


def android_task(root, sha):
    files = (git(root, "show", "--name-only", "--format=", sha) or "").split()
    if any(f.startswith(ANDROID_PATHS) and f not in ANDROID_COPIES for f in files):
        return True
    mobile = any(
        (f.startswith(MOBILE_PATHS) or f.endswith("/LC_MESSAGES/mobile.po")) and f not in ANDROID_COPIES
        for f in files
    )
    return mobile and android_hook_set(root)


# ---------------------------------------------------------------- context


def session_start(root, data):
    cfg = load_map(root)
    needed = [s for s in branch_needs(root, cfg) if skill_installed(root, s)]
    compacted = data.get("source") == "compact"
    if not needed and not compacted:
        return None
    parts = []
    if needed:
        parts.append(
            "Skill gate: this branch's changed files need these skills: " + ", ".join(needed)
            + ". Load each with the Skill tool before your next edit of those files."
        )
    if compacted:
        parts.append("Skill loads from before this compaction no longer count; the gate warns on an edit until its skills are loaded again.")
    parts.append(f"{DOC} explains the gate.")
    return context("session-start", " ".join(parts))


def post_edit(root, data):
    tool_input = data.get("tool_input") or {}
    rel = rel_path(root, tool_input.get("file_path"), data.get("cwd"))
    m = re.match(r"\.claude/skills/([^/]+)/", rel or "")
    if not m:
        return None
    name = m.group(1)
    return context(
        "post-edit",
        f'You changed the {name} skill. Load it again (Skill with skill: "{name}") before the next edit that needs it; '
        "the skill gate counts only loads made after a project skill's SKILL.md last changed.",
    )


HANDLERS = {
    "pre-write": pre_write,
    "pre-bash": pre_bash,
    "pre-agent": pre_agent,
    "post-edit": post_edit,
    "session-start": session_start,
}


def main(argv):
    event = argv[1] if len(argv) > 1 else ""
    handler = HANDLERS.get(event)
    if handler is None:
        return 0
    try:
        data = json.load(sys.stdin)
        out = handler(project_root(data), data)
    except Exception as error:  # fail open: a broken gate must never stop work
        out = context(event, f"Skill gate could not check this call ({type(error).__name__}); allowed. {DOC} explains the gate.")
    if out:
        sys.stdout.write(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
