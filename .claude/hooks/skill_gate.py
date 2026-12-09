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

import glob
import json
import mmap
import os
import re
import shlex
import subprocess
import sys
from datetime import datetime

MAP = ".claude/skill-map.json"
DOC = "docs/claude-skill-gate.md"
# (folder, file endings, language, the agent that reviews those files before the task review)
REVIEWERS = (
    ("mobile/ios/", (".swift",), "Swift", "stride-ios-reviewer"),
    ("mobile/android/", (".kt", ".kts"), "Kotlin", "stride-android-reviewer"),
)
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


def line_at(mm, pos):
    start = mm.rfind(b"\n", 0, pos) + 1
    end = mm.find(b"\n", pos)
    return start, (len(mm) if end < 0 else end)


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
    try:
        segs = segments(command)
    except ValueError:
        return bool(CURL_CLAIM.search(command))
    for tokens in segs:
        while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
            tokens = tokens[1:]
        if tokens and os.path.basename(tokens[0]) == "curl" and any("/api/tasks/claim" in t for t in tokens):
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


def unrecognised_success(mm, after, call_id):
    """True when a Skill call's result is in a shape this script does not know.

    The fallback for a change in how Claude Code records a load: the call's
    result exists, is no error, and is not the known success shape (which the
    scan counts on its own), so the load counts and the gate says why.
    """
    pos = mm.find(b'"tool_use_id":"' + call_id.encode() + b'"', after)
    if pos < 0:
        return False
    start, end = line_at(mm, pos)
    entry = parse(mm[start:end])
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
    with open(path, "rb") as f:
        if os.fstat(f.fileno()).st_size == 0:
            return loads, None, guessed
        with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
            markers = [LOAD, TYPED, COMPACT, CLAIM, SKILL_CALL]
            pos = {m: mm.rfind(m) for m in markers}
            while True:
                marker = max(markers, key=lambda m: pos[m])
                if pos[marker] < 0:
                    return loads, None, guessed
                start, end = line_at(mm, pos[marker])
                entry = parse(mm[start:end])
                if entry:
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
                        if unrecognised_success(mm, end, call_id):
                            loads[key] = when
                            guessed.add(key)
                for m in markers:
                    if pos[m] >= start:
                        pos[m] = mm.rfind(m, 0, start)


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
    return last_entry(path, CLAIM, is_claim)


def last_entry(path, marker, wanted):
    """The time of the last entry holding marker that wanted() accepts, or None."""
    with open(path, "rb") as f:
        if os.fstat(f.fileno()).st_size == 0:
            return None
        with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
            end = len(mm)
            while True:
                pos = mm.rfind(marker, 0, end)
                if pos < 0:
                    return None
                start, stop = line_at(mm, pos)
                entry = parse(mm[start:stop])
                if entry and wanted(entry):
                    return epoch(entry.get("timestamp"))
                end = start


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


def protected(rel):
    """Whether the path is one of PROTECTED or a folder holding one."""
    if not rel:
        return False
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
    """Files one simple command writes, as far as its words show."""
    while tokens and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
        tokens = tokens[1:]
    if not tokens:
        return [], False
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
        return targets, False
    cmd = os.path.basename(words[0])
    args = [w for w in words[1:] if not w.startswith("-")]
    flags = [w for w in words[1:] if w.startswith("-")]
    if cmd == "tee":
        targets += args
    elif cmd in ("sed", "perl") and any(f.startswith("-i") or f == "--in-place" or re.fullmatch(r"-[a-z]*i[a-z.]*", f) for f in flags):
        targets += args
    elif cmd in WRITERS and args:
        targets += args if cmd in ("touch", "rm", "truncate") else [args[-1]] + [os.path.join(args[-1], os.path.basename(a)) for a in args[:-1]]
    return targets, cmd in SCRIPTS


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
    """(paths written, paths a script may write), each joined to the directory
    the command is in when it reaches it: a plain `cd` moves the later ones.
    A command whose every write lands in scratch space may write nothing else."""
    try:
        segs = segments(strip_heredocs(command))
    except ValueError:
        segs = None
    writes, script, dirs = [], False, [cwd]
    if segs is not None:
        for tokens in segs:
            moved = after_cd(dirs[-1], tokens)
            if moved:
                dirs.append(moved)
                continue
            if tokens and os.path.basename(tokens[0]) in PASS_COMMANDS and not any(t in (">", ">>", ">|") for t in tokens):
                continue
            found, is_script = segment_targets(tokens)
            writes += [(dirs[-1], t) for t in found]
            script = script or is_script
    else:
        script = True
        writes += [(cwd, t) for t in REDIRECT.findall(command) if not t.startswith("/dev/")]
    targets = [os.path.join(d, t) for d, t in writes]
    maybe = []
    if (script or "<<" in command) and WRITE_MARKS.search(command):
        if segs is None or not scratch_only(root, dirs, writes, command, script):
            maybe = [os.path.join(d, p) for p in PATHISH.findall(command) for d in dict.fromkeys(dirs)]
    return targets, maybe


def pre_bash(root, data):
    command = (data.get("tool_input") or {}).get("command") or ""
    cwd = data.get("cwd") or root
    if "/api/tasks/claim" in command and runs_claim_curl(strip_heredocs(command)):
        problem = improvement_missing(root)
        if problem:
            return deny(problem)
    if re.search(r"ios\.test\.|build", command):
        written, maybe = bash_targets(command, cwd, root)
        if any(protected(rel_path(root, p, cwd)) for p in written + maybe):
            return deny(PROTECTED_REASON + " (Bash write)")
    if not re.search(r"mobile/ios|mobile/android|lib/|test/|config/|priv/|assets/|\.exs?\b|\.heex\b|\.swift\b|\.xcstrings\b|\.kts?\b|mix\.exs", command):
        return None
    cwd = data.get("cwd") or root
    written, maybe = bash_targets(command, cwd, root)
    cfg = load_map(root)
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
    committed = git(root, "diff", "--name-only", "main...HEAD")
    status = git(root, "status", "--porcelain", "--untracked-files=all")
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
    claim = max((t for t in (last_claim(p) for p in transcripts) if t), default=None)
    loads = {}
    for found, _, _ in (scan(p, stop_at_compaction=False) for p in transcripts):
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
    if not problems:
        return None
    return deny("Skill gate, before the task review: " + "; and ".join(problems) + f". {DOC} explains the gate.")


def reviewer_missing(root, files, transcripts, folder, endings, language, reviewer):
    """Why the review must wait for this platform's reviewer agent, or None: the branch
    changes its files and no run of the agent started after the newest change."""
    changed = [f for f in files if f.startswith(folder) and f.endswith(endings) and os.path.isfile(os.path.join(root, f))]
    if not changed:
        return None
    newest = max(os.path.getmtime(os.path.join(root, f)) for f in changed)
    runs = [t for t in (last_agent_run(p, reviewer) for p in transcripts) if t]
    if runs and max(runs) >= newest:
        return None
    return (
        f"the branch changes {language} files and no {reviewer} run started after the last {language} change "
        f"(dispatch the {reviewer} agent, fix what it finds, then dispatch the task reviewer)"
    )


# ---------------------------------------------------------------- the improvement gate


ANDROID_PATHS = (
    "mobile/android/",
    ".github/workflows/android.yml",
    ".claude/skills/stride-android",
    ".claude/agents/stride-android-",
    "lib/mix/android/",
    "test/android_checks.sh",
)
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


def improvement_missing(root):
    """Why a task claim must wait for the improvements from the last Android task, or None.

    The last commit the hook made for a task ("Completed task <id>: ...") is an Android
    task's when it touched ANDROID_PATHS or the Android hook set is on. A commit after it
    must change one of IMPROVEMENT_PATHS: the skills, agents, hooks and lessons rules the
    next task runs on. Committed, since before_doing refuses a dirty tree.
    """
    log = git(root, "log", "-200", "--format=%H %s") or ""
    task = next(((sha, m.group(1)) for sha, _, subject in (l.partition(" ") for l in log.splitlines()) if (m := COMPLETED.match(subject))), None)
    if task is None:
        return None
    sha, identifier = task
    if not android_task(root, sha):
        return None
    since = (git(root, "log", "--name-only", "--format=", f"{sha}..HEAD") or "").split()
    if any(f.startswith(IMPROVEMENT_PATHS) for f in since):
        return None
    return (
        f"Skill gate, before the next claim: {identifier} was an Android task and no commit since it changed "
        "the Android skills, agents, hooks or lessons rules. Before claiming: dispatch the stride-android-retro "
        f"agent with {identifier} to find what went wrong and what cost time; change the skill, agent, hook or "
        "lessons rule that would have prevented each (an instruction at the point it is needed, a mechanism "
        "where one can catch it; correct or delete what misled you); load the changed skills again; and "
        f"commit the changes. Write what to do, not what happened: no log. {DOC} explains the gate."
    )


def android_task(root, sha):
    files = (git(root, "show", "--name-only", "--format=", sha) or "").split()
    if any(f.startswith(ANDROID_PATHS) for f in files):
        return True
    return "android_checks.sh" in read_text(os.path.join(root, ".stride.md"))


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
