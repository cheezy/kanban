## Installation

The plugin and the skills/agents are distributed in the same repository but loaded by OpenCode through different mechanisms, so you install them in **two separate steps**. Then create the config files and check that the hooks are running.

### Step 1 — Install the plugin (for automatic hook execution)

Add the plugin to your project's `opencode.json` or global `~/.config/opencode/opencode.json`. The key depends on your OpenCode version.

**V1** (1.18.29 or newer) — `plugin`:

```json
{
  "plugin": ["github:cheezy/stride-opencode"]
}
```

**V2** (2.x) — `plugins`:

```json
{
  "plugins": ["github:cheezy/stride-opencode"]
}
```

V1 ignores `plugins`, so use the key for the version you run. OpenCode installs the plugin at its next start and keeps the copy under `~/.cache/opencode/`. See [OpenCode's plugins docs](https://opencode.ai/docs/plugins/), written for V2, for details.

> **npm package status:** The `opencode-stride` npm package is not currently published. Use the `github:cheezy/stride-opencode` reference above. If you need pinning, add a ref: `github:cheezy/stride-opencode#v1.53.0` (branch, tag, or commit SHA). Both V1 and V2 install the reference with and without a tag. V2 needs 1.53.0 or newer.

Alternatively, if you prefer not to auto-install, clone the repo anywhere and name the clone's folder by absolute path, under the same key as above:

```bash
git clone https://github.com/cheezy/stride-opencode.git ~/stride-opencode
```

V1:

```json
{
  "plugin": ["file:///home/you/stride-opencode"]
}
```

V2:

```json
{
  "plugins": ["file:///home/you/stride-opencode"]
}
```

Name the folder, not a file in it: V2 skips a path to a file such as `src/plugin.ts`, and logs `configured plugin path must be a directory`. V1 accepts both.

A clone placed in `.opencode/plugins/` needs no entry on V2, which loads the folders in there. V1 does not load it: it reads only the `.ts` and `.js` files directly in that folder.

Once installed, the plugin tells you when a newer release exists — see [Plugin update notice](#plugin-update-notice) below.

### Step 2 — Install the skills and subagents (for the workflow itself)

**Important:** OpenCode does NOT auto-discover skills or agents from inside an installed plugin. They must live on disk at the documented paths below, regardless of whether the plugin is installed via `github:` or locally. The paths are the same on V1 and V2.

Clone the repo, then copy the 7 skills, the 5 subagents and the 3 native commands (`/create-tasks`, `/create-goals`, `/work-continuously`) into your project:

```bash
git clone https://github.com/cheezy/stride-opencode.git /tmp/stride-opencode
mkdir -p .opencode/skills .opencode/agents .opencode/commands
cp -R /tmp/stride-opencode/skills/. .opencode/skills/
cp /tmp/stride-opencode/agents/*.md .opencode/agents/
cp /tmp/stride-opencode/commands/*.md .opencode/commands/
```

If you pinned the plugin to a tag, clone the same one: add `--branch v1.53.0` to `git clone`.

Then copy `AGENTS.md`, which tells the main agent how to work with Stride. **This replaces the file:** if your project has its own `AGENTS.md`, add this text to it instead.

```bash
cp /tmp/stride-opencode/AGENTS.md AGENTS.md
```

For a **global** install (available to every project), mirror the same copy into `~/.config/opencode/`:

```bash
mkdir -p ~/.config/opencode/skills ~/.config/opencode/agents ~/.config/opencode/commands
cp -R /tmp/stride-opencode/skills/. ~/.config/opencode/skills/
cp /tmp/stride-opencode/agents/*.md ~/.config/opencode/agents/
cp /tmp/stride-opencode/commands/*.md ~/.config/opencode/commands/
```

Each project still needs the `AGENTS.md` text, or add it to `~/.config/opencode/AGENTS.md`, which OpenCode reads for every project.

Per [OpenCode's skills docs](https://opencode.ai/docs/skills/), skills are also discovered from `.claude/skills/` and `.agents/skills/`, so you can copy them there instead. Copy them from this repository: the skills of the Claude Code stride plugin have the same names but describe that plugin's hooks, not this one's.

### Step 3 — Create the Stride config files (one-time per project)

Create `.stride_auth.md` and `.stride.md` at your project root (see [Setup](#setup) below).

### Step 4 — Check that the hooks are running

Restart OpenCode in the project; V2 keeps a background server, so run `opencode service restart` first. Then ask the agent to run this command, on its own:

```bash
printenv STRIDE_HOOKS_ACTIVE
```

It prints the plugin's version, such as `1.53.0`, when the hooks are running (or `unknown`, when the plugin cannot read its own version). If it prints nothing, OpenCode did not load the plugin or still uses an older copy of it, which never sets this variable: [update the plugin](#updating-an-existing-install), or see [Plugin not loading](#plugin-not-loading). It works only inside OpenCode, not in a terminal of your own.

### Updating an existing install

**In earlier releases the hooks did not run on every OpenCode version, and nothing said so.** This is what `bun run test:host`'s script found when it ran every tagged release before 1.53.0:

| Release | OpenCode 1.19.6 | OpenCode 2.6.7 |
|---|---|---|
| 1.52.0 and all before it | No hook ran | No hook ran |
| 1.52.1 | The hooks ran | No hook ran |

In 1.52.1 the hooks also did not run in a folder that is not a git repository, which that script does not try.

Where no hook ran, a task could be completed without your `## after_doing` commands (your tests, say) ever running, while the agent told Stride that they had passed. **Run those checks again on finished work you rely on.**

To update:

1. **Update the plugin.** If you pinned a tag, change it to `#v1.53.0`. Otherwise remove OpenCode's copy, and it installs the current one at its next start:
   - V1: `rm -rf ~/.cache/opencode/packages/github:cheezy/stride-opencode`
   - V2: `rm -rf ~/.cache/opencode/npm/git-stride-opencode-[0-9a-f]*`. `opencode plugin update` did not update the plugin when we tried it in 2.6.7.

   For a clone, run `git pull` in it.
2. **On V2, check the entry.** Use the `plugins` key, and a folder rather than `src/plugin.ts` for a clone.
3. **Copy the skills, subagents, commands and `AGENTS.md` again**, as in Step 2, from a fresh clone of the same release (remove an old `/tmp/stride-opencode` first). OpenCode and the plugin never update copied files, and the older skills tell the agent that the hooks ran without checking. If you edited your project's `AGENTS.md`, merge the change instead of copying over it.
4. **Restart OpenCode and check** as in Step 4.

Update the plugin and the skills together: with newer skills and an older plugin, the agent would run every section a second time.
