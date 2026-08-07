#!/bin/sh
# vibecode-project-manager :: SessionStart drift detector (POSIX)
#
# Runs at session start. If this project was configured by
# /vibecode-project-manager and your skill library has changed since, it prints
# a one-line nudge to re-run. That's all — it never rewrites config (skillOverrides
# is read at startup, so a rewrite here would only take effect next session anyway).
#
# Two hard rules, same as any session hook:
#   1. SILENT unless there is real drift AND the project was configured.
#   2. FAILS OPEN — any error exits 0 with no output. It must never block a session.
#
# Disable without editing settings.json:  export VCO_PM_HOOK_OFF=1

{
  [ -n "${VCO_PM_HOOK_OFF:-}" ] && exit 0

  meta="./.claude/metadata.json"
  [ -f "$meta" ] || exit 0   # project not configured — nothing to check

  stored=$(grep -o '"inventory_hash"[^,}]*' "$meta" 2>/dev/null | grep -o '[0-9a-f]\{16\}' | head -1)
  [ -n "$stored" ] || exit 0

  # Recompute the skill-inventory hash the same way gen-manifest-skeleton.sh does:
  # ordinal (LC_ALL=C) sort of personal skill directory names, no trailing newline.
  skroot="${VCO_PM_SKILLS_ROOT:-$HOME/.claude/skills}"
  [ -d "$skroot" ] || exit 0
  names=$(find "$skroot" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2>/dev/null | LC_ALL=C sort)
  [ -n "$names" ] || exit 0
  cur=$(printf '%s' "$names" | sha256sum 2>/dev/null | cut -c1-16)
  [ -n "$cur" ] || exit 0

  if [ "$cur" != "$stored" ]; then
    printf '%s\n' "[vibecode] Your skill library changed since this project was configured. Re-run /vibecode-project-manager to refresh which skills are active for this project."
  fi
} 2>/dev/null

exit 0
