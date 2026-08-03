---
name: vibecode-project-manager
description: >
  Universal project initializer. Analyzes a project's stack and your usage
  history, then proposes and activates the subset of your installed skills that
  actually fit — so the right skill fires without you hunting for it, and the
  irrelevant bulk stops loading. Run once per project: /vibecode-project-manager.
disable-model-invocation: true
---

# Vibecode Project Manager

You run this; Claude does not auto-trigger it. It is a **one-shot per-project
setup**, not something that fires every turn — which is why `disable-model-invocation`
is set: this skill's own description must never sit in Tier 0.

**What it does:** reads the project, ranks your whole skill library by fit, proposes
the winners, and on your approval writes per-project config that turns the fitting
skills on and everything else down to `name-only`. After that, Claude auto-invokes
from a tight, relevant set you never had to curate.

**One honest limit up front:** per-project visibility (`skillOverrides`) only controls
**personal** skills. Plugin skills can't be toggled per project (platform limit —
`enabledPlugins` is global-only). So for plugin skills this surfaces the fitting ones
for *discovery* but cannot reduce their token cost. Cutting plugin cost is a separate,
global step. Say this to the user; don't imply the plugin tax is solved here.

---

## Phase A — ANALYZE

Run the ranking engine against the current project. It scans in-process and returns
only a compact table, so the file-reading never enters context — no subagent fork
needed; the script *is* the isolation.

```bash
PROJECT_DIR="$PWD" \
PLUGIN_ROOT="$HOME/.claude/plugins/marketplaces/ecc/skills" \
  sh "$HOME/.claude/skills/vibecode-project-manager/select-skills.sh"
```

On Windows without Git Bash, use `select-skills.ps1` with the same env vars.

The engine prints the detected stack (stderr) and a ranked proposal (stdout): `SCORE`,
`SOURCE` (personal/plugin), `SKILL`, `WHY` (matched stack tokens + usage count). It is
**read-only** and writes nothing.

If the detected stack is empty (generic or empty project), say so — the proposal will
lean on usage history and universals, which is correct, not a failure.

## Phase B — PROPOSE (approve before any write)

Present the ranked list to the user, split by what you can actually control:

- **Personal skills** — these get toggled. Show which go `on` (the fitting ones) and
  note the rest drop to `name-only` (name stays visible so routing still works).
- **Plugin skills** — discovery only. List the fitting ones so the user (and Claude)
  know to reach for them; they stay as-is in load terms.

Recommend a cutoff (e.g. score ≥ 8, or the top N), but let the user add or remove.
Flag any obvious lexical false positive yourself — e.g. a skill that matched only via a
framework named in its description for *comparison*. Do not write anything until the
user confirms. This approval is the guardrail against silently activating the wrong set.

## Phase C — WRITE (only after approval)

Write three files into the project's `.claude/`:

1. **`.claude/settings.local.json`** — merge, don't clobber an existing file. Set
   approved personal skills to `"on"`, all other personal skills to `"name-only"`:
   ```json
   { "skillOverrides": { "ui-ux-pro-max": "on", "ponytail": "on", "some-unrelated-skill": "name-only" } }
   ```
   Never set a skill `"off"` or `"user-invocable-only"` unless the user explicitly asks —
   those hide it from Claude entirely and would break the orchestrator's ability to route
   to it. `name-only` is the default demotion.

2. **`.claude/project-knowledge.md`** — the project map plus the fitting **plugin**
   skills listed for discovery (since they can't be toggled), each with its one-line why.

3. **`.claude/metadata.json`** — for the drift-detection hook:
   ```json
   { "generated": "2026-08-03T12:00:00Z", "stack": ["next","react","tailwind"],
     "inventory_hash": "abcd1234", "activated": 11 }
   ```
   Get `inventory_hash` from `vibecode-orchestrator/triggers/gen-manifest-skeleton.sh`.

## Phase D — REPORT

Tell the user plainly:
- which personal skills are now `on` and how many dropped to `name-only`;
- which plugin skills to reach for (and that their cost is unchanged);
- **restart the session to apply** — `skillOverrides` is read at startup, so the change
  takes effect next session, not this one;
- to refresh after the project changes, re-run this command (the SessionStart hook, if
  installed, will remind you when it detects drift).

## Boundaries

- Never write config without explicit approval (Phase B gates Phase C).
- Never `off`/`user-invocable-only` a skill unasked — `name-only` only.
- Never claim the plugin token tax is reduced — it isn't, by this mechanism.
- The runtime router (`vibecode-orchestrator`) is unchanged and complementary: this skill
  decides *what's visible for this project*; the orchestrator decides *which to invoke per query*.
