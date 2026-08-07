# vibecode-project-manager

**Automatic per-project skill activation for Claude Code.** You have a large skill
library. For any given project only ~10–15 skills genuinely fit — but you don't have
time to know which, and the other ~340 sit in context every session, burying the right
one and burning tokens. This reads your project, ranks your whole library by fit, and —
on your approval — activates the subset that belongs, so the right skill fires without
you hunting for it.

Sibling to [`vibecode-orchestrator`](https://github.com/SheeshDarth/vibecode-orchestrator):
that one **routes at runtime** (which skill to invoke per query); this one decides **what's
visible for this project** in the first place.

## The problem it actually solves

Claude Code auto-invokes skills from their descriptions — but that only works if the
right description is (a) present and (b) not lost in noise. With 350+ skills installed:

- **Discovery fails** — the perfect-fit skill is buried; Claude never reaches for it.
- **Focus/cost fails** — ~19k tokens of mostly-irrelevant descriptions load every session.

The token saving is real but secondary. The point is **the right skill fires without you
knowing it existed.**

## How it works

`/vibecode-project-manager`, run once per project:

1. **Analyze** — `select-skills.sh` detects the project's stack (lockfiles, framework
   configs, extensions) and scores every installed skill by two signals: lexical
   project-fit (framework tokens weighted above bare language names) and your usage
   history from session transcripts. Read-only; the scan happens inside the script so
   its file-reading never enters Claude's context.
2. **Propose** — presents a ranked list, split into personal skills (toggleable) and
   plugin skills (discovery-only), and **waits for your approval**. This gate is the
   guard against silently activating the wrong set.
3. **Write** (on approval) — per-project `.claude/settings.local.json` setting the
   fitting personal skills `on` and the rest `name-only`; a `project-knowledge.md` map
   listing the fitting plugin skills; and `metadata.json` for drift detection.
4. **Report** — what changed, and that it applies on next session start.

The command is `disable-model-invocation: true`, so **its own description never costs a
Tier-0 token** — it's a tool you fire, not a skill that sits in context.

## Why not embeddings / semantic search

Scoring is lexical + usage on purpose. There's no embedding infrastructure to depend on,
and published tool-retrieval benchmarks report that generic embedding retrieval, tuned on
prose, underperforms specifically for tool/skill selection. Lexical matching is
transparent, free, and — with framework-token weighting — accurate enough that the
approve-step handles the residual. Proven on a real Next.js/React/Tailwind repo: it
surfaced `ui-ux-pro-max`, `motion-ui`, `react-testing`, `database-migrations` at the top
and dropped genuine noise (`nodejs-keccak256`, `flox-environments`) below the cut.

## Honest limits

- **Plugin skills can't be per-project toggled.** `skillOverrides` controls personal
  skills only; `enabledPlugins` is global ([open request #62174](https://github.com/anthropics/claude-code/issues/62174)).
  For plugin skills this surfaces the fitting ones for *discovery* but does not cut their
  token cost. On a library that's mostly plugin skills, the per-project token win is
  modest (~17% in the reference test); the **discovery** win is the larger benefit.
- **Eventually consistent.** `skillOverrides` is read at session start, so changes apply
  on the *next* session, not the current one.
- **Approval required.** By design — lexical matching has false positives (a skill that
  names a framework for *comparison* can match), and a one-time human glance is cheaper
  than a silent wrong activation.

## Install

```bash
git clone https://github.com/SheeshDarth/vibecode-project-manager \
  ~/.claude/skills/vibecode-project-manager
```

Then, inside any project: `/vibecode-project-manager`. Reverse anytime by deleting that
project's `.claude/settings.local.json`.

## Layout

```
vibecode-project-manager/
├── SKILL.md                  # the /vibecode-project-manager command (disable-model-invocation)
├── select-skills.sh / .ps1   # the fit-ranking engine (POSIX + Windows, identical output)
├── hooks/session-start.sh/.ps1  # optional drift detector (silent unless your library changed)
└── .github/workflows/        # CI: frontmatter, zero-cost, ranks-fit-above-noise, hook behaviour
```

## Optional: drift auto-detection

`hooks/session-start.{sh,ps1}` nudges you to re-run when your skill library has changed
since a project was configured. Silent by default, fails open, opt-in. Wire it once in
`~/.claude/settings.json`:

```json
{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command",
  "command": "sh \"$HOME/.claude/skills/vibecode-project-manager/hooks/session-start.sh\"" } ] } ] } }
```

On Windows, point it at `session-start.ps1` via `powershell -NoProfile -File`. Disable
without editing settings: `VCO_PM_HOOK_OFF=1`.

## Roadmap

- Companion global curation for the plugin-skill token tax (the 79% this can't touch).

MIT.
