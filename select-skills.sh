#!/bin/sh
# vibecode-project-manager :: skill fit-ranking engine (POSIX)
#
# Ranks every installed skill by how well it fits the current project, using
# two signals: lexical project-fit (skill terms vs the project's detected
# stack) and usage history (transcript attributionSkill). Read-only; emits a
# ranked proposal to stdout and writes nothing.
#
# Deliberately NOT embeddings: no infra here, and generic embedding retrieval
# underperforms for tool selection. Lexical + usage is transparent and free.
#
#   PROJECT_DIR=. ./select-skills.sh
#   PROJECT_DIR=/path/to/repo PLUGIN_ROOT=~/.claude/plugins/marketplaces/ecc/skills ./select-skills.sh
#
# Env: SKILLS_ROOT, PLUGIN_ROOT, PROJECT_DIR, CLAUDE_PROJECTS, TOP

set -u
SKILLS_ROOT="${SKILLS_ROOT:-$HOME/.claude/skills}"
PLUGIN_ROOT="${PLUGIN_ROOT:-}"
PROJECT_DIR="${PROJECT_DIR:-.}"
CLAUDE_PROJECTS="${CLAUDE_PROJECTS:-$HOME/.claude/projects}"
TOP="${TOP:-25}"

[ -d "$SKILLS_ROOT" ] || { echo "no skills dir at $SKILLS_ROOT" >&2; exit 1; }
[ -d "$PROJECT_DIR" ] || { echo "no project dir at $PROJECT_DIR" >&2; exit 1; }

# Universal skills: always fit, regardless of stack. Floor score so they never
# drop off. Keep this list tiny — these are the genuinely stack-agnostic ones.
UNIVERSAL="ponytail graphify vibecode-orchestrator brainstorming systematic-debugging"

# STRONG tokens are specific frameworks/tools — a match is a real signal (x3).
# Everything else (bare language names like js/node/ts) is WEAK (x1): it
# over-matches, e.g. an Ethereum-hashing skill matches "js node ts" and looks
# relevant when it is not. Weighting is the cheap fix for lexical over-match.
STRONG="react next nextjs vue svelte angular tailwind vite astro express nestjs remix solid electron \
django fastapi flask pytorch tensorflow celery sqlalchemy rails laravel flutter dart terraform docker \
supabase postgres prisma playwright vitest jest pandas numpy"

# --- 1. detect project stack tokens ------------------------------------------
detect_stack() {
  d="$PROJECT_DIR"; t=""
  if [ -f "$d/package.json" ]; then
    t="$t node javascript typescript js ts frontend"
    for kw in react next nextjs vue svelte angular tailwind vite astro express \
              nestjs remix solid electron webpack playwright jest vitest; do
      grep -qi "\"[^\"]*$kw" "$d/package.json" 2>/dev/null && t="$t $kw"
    done
  fi
  if [ -f "$d/pyproject.toml" ] || [ -f "$d/requirements.txt" ] || [ -f "$d/setup.py" ]; then
    t="$t python py backend"
    for kw in django fastapi flask pytorch tensorflow pandas numpy celery sqlalchemy pytest; do
      grep -rhqi "$kw" "$d/pyproject.toml" "$d/requirements.txt" "$d/setup.py" 2>/dev/null && t="$t $kw"
    done
  fi
  [ -f "$d/Cargo.toml" ]      && t="$t rust cargo"
  [ -f "$d/go.mod" ]          && t="$t go golang"
  { [ -f "$d/pom.xml" ] || [ -f "$d/build.gradle" ] || [ -f "$d/build.gradle.kts" ]; } && t="$t java kotlin jvm"
  ls "$d"/*.csproj >/dev/null 2>&1 && t="$t csharp dotnet"
  [ -f "$d/pubspec.yaml" ]    && t="$t flutter dart mobile"
  [ -f "$d/Gemfile" ]         && t="$t ruby rails"
  [ -f "$d/composer.json" ]   && t="$t php laravel"
  { [ -f "$d/Dockerfile" ] || [ -f "$d/docker-compose.yml" ]; } && t="$t docker container deployment"
  ls "$d"/*.tf >/dev/null 2>&1 && t="$t terraform infra"
  [ -d "$d/.github/workflows" ] && t="$t ci github actions"
  { [ -f "$d/SKILL.md" ] || [ -d "$d/.claude" ]; } && t="$t skill claude agent"
  [ -d "$d/.git" ]            && t="$t git"
  grep -rhqi 'supabase\|postgres\|prisma' "$d/package.json" "$d/requirements.txt" 2>/dev/null && t="$t database sql postgres"
  echo "$t" | tr ' ' '\n' | grep -v '^$' | tr '[:upper:]' '[:lower:]' | sort -u
}

# --- 2. usage counts from transcripts ----------------------------------------
USAGE=$(mktemp) || exit 1
trap 'rm -f "$USAGE"' EXIT INT TERM
if [ -d "$CLAUDE_PROJECTS" ]; then
  find "$CLAUDE_PROJECTS" -name '*.jsonl' -type f -print0 2>/dev/null \
  | xargs -0 grep -ho '"attributionSkill":"[^"]*"' 2>/dev/null \
  | sed 's/"attributionSkill":"//; s/"$//' \
  | sort | uniq -c | sed 's/^ *//; s/ /\t/' > "$USAGE"
fi
usage_of() {
  awk -v s="$1" -F'\t' '$2==s {print $1; f=1} END{if(!f) print 0}' "$USAGE" | head -1
}

STACK=$(detect_stack)
STACK_LIST=$(echo "$STACK" | tr '\n' ' ')
echo "# project: $PROJECT_DIR" >&2
echo "# detected stack: ${STACK_LIST:-<none — generic project>}" >&2
echo "" >&2

# --- 3. score every skill ----------------------------------------------------
score_root() {  # $1 = root dir, $2 = source label, $3 = name prefix
  root="$1"; label="$2"; prefix="$3"
  [ -d "$root" ] || return 0
  for dir in "$root"/*/; do
    [ -d "$dir" ] || continue
    name=$(basename "$dir")
    f="$dir/SKILL.md"
    [ -f "$f" ] || continue
    hay=$(printf '%s ' "$name"; awk '
      /^---$/ { if(++d==2) exit; next }
      d==1 && /^(description|name):/ { p=1 }
      d==1 && p && /^[A-Za-z][A-Za-z0-9_-]*:/ && !/^(description|name):/ { p=0 }
      d==1 && p { print }
    ' "$f")
    hay=$(printf '%s' "$hay" | tr '[:upper:]' '[:lower:]')

    fit=0; matched=""; stronghits=0
    for tok in $STACK; do
      case "$hay" in *"$tok"*)
        matched="$matched $tok"
        case " $STRONG " in
          *" $tok "*) fit=$((fit+3)); stronghits=$((stronghits+1)) ;;
          *)          fit=$((fit+1)) ;;
        esac
      ;; esac
    done

    u=$(usage_of "${prefix}${name}"); [ -z "$u" ] && u=0
    uw=$u; [ "$uw" -gt 6 ] && uw=6

    uni=0
    case " $UNIVERSAL " in *" $name "*) uni=1 ;; esac

    # A skill with only weak (bare-language) matches and no usage/universal
    # signal is almost always noise — require a real signal to appear at all.
    score=$(( fit + uw + uni*4 ))
    if [ "$stronghits" -eq 0 ] && [ "$u" -eq 0 ] && [ "$uni" -eq 0 ]; then continue; fi
    [ "$score" -le 0 ] && continue

    reason=""
    [ -n "$matched" ] && reason="fit:$(echo "$matched" | sed 's/^ //')"
    [ "$u" -gt 0 ] && reason="$reason${reason:+ }used:${u}x"
    [ "$uni" -eq 1 ] && reason="$reason${reason:+ }universal"

    printf '%d\t%s\t%s\t%s\n' "$score" "$label" "${prefix}${name}" "$reason"
  done
}

{
  score_root "$SKILLS_ROOT" "personal" ""
  [ -n "$PLUGIN_ROOT" ] && score_root "$PLUGIN_ROOT" "plugin" "ecc:"
} | sort -t"$(printf '\t')" -k1,1nr -k3,3 | head -n "$TOP" | {
  printf '%-6s %-9s %-34s %s\n' "SCORE" "SOURCE" "SKILL" "WHY"
  printf '%-6s %-9s %-34s %s\n' "-----" "-------" "----------------------------------" "---"
  while IFS="$(printf '\t')" read -r sc src nm rn; do
    printf '%-6s %-9s %-34s %s\n' "$sc" "$src" "$nm" "$rn"
  done
}
