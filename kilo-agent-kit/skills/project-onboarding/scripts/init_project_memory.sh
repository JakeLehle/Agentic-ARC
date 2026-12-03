#!/bin/bash
# =============================================================================
# init_project_memory.sh — scaffold the resumable-session files in a project
#
# Creates only what is missing; never overwrites an existing file.
#
#   bash init_project_memory.sh [project_dir]     default: current directory
#   bash init_project_memory.sh --check [dir]     report what exists, change nothing
#
# Layout (the Agentic-ARC "making sessions resumable" convention):
#   AGENTS.md                  project rules + current state (Kilo reads it automatically)
#   TASKS.md                   checklist the agent works through
#   memory-bank/progress.md    append-only log of what changed
#   memory-bank/decisions.md   settled questions, so they aren't relitigated
#   .kilo/kilo.jsonc           project permissions (later patterns win: catch-all first)
# =============================================================================

set -uo pipefail

CHECK_ONLY=false
if [[ "${1:-}" == "--check" ]]; then CHECK_ONLY=true; shift; fi
case "${1:-}" in -h|--help) sed -n '3,16p' "$0"; exit 0 ;; esac

DIR="$(cd "${1:-.}" 2>/dev/null && pwd)" || { echo "no such directory: ${1:-.}" >&2; exit 1; }
NAME="$(basename "${DIR}")"
TODAY="$(date +%F)"

ok()   { printf '  [ok] %s\n' "$*"; }
new()  { printf '  [+]  %s\n' "$*"; }
warn() { printf '  [!!] %s\n' "$*"; }

# write <relative path> <<'EOF' ... EOF  — only if the file does not exist yet
write() {
    local rel="$1" path="${DIR}/$1"
    if [[ -e "${path}" ]]; then
        ok "${rel} exists (left untouched)"
        cat > /dev/null
        return 0
    fi
    if [[ "${CHECK_ONLY}" == true ]]; then
        warn "${rel} missing"
        cat > /dev/null
        return 0
    fi
    mkdir -p "$(dirname "${path}")"
    sed "s/@NAME@/${NAME}/g; s/@TODAY@/${TODAY}/g" > "${path}"
    new "${rel}"
}

printf '==> %s (%s)\n' "${NAME}" "${DIR}"

write AGENTS.md << 'EOF'
# Project: @NAME@

## Current state
<!-- 3-4 sentences: what this project does, its pipeline stages, and where it stands. -->

## How to run
<!-- conda env name, install command, the CLI/snakemake commands that run it -->

## How to test
<!-- dry run, tiny test data location, the command that proves it works -->

## How to work here
- Work through TASKS.md top to bottom; tick items off as they are done
- Verify after every change (dry run / tiny test data); a task is done when it is verified
- Surgical edits only — no full-file rewrites unless asked
- Never modify the base or agentic-arc conda envs; never delete data or results without asking
- At the end of a session, append what changed to memory-bank/progress.md and commit

## Don't read
<!-- large data and outputs, e.g.: data/, fastq/, results/, logs/, .snakemake/, *.h5ad, *.bam -->
.snakemake/
EOF

write TASKS.md << 'EOF'
# Tasks — @NAME@

<!-- Next concrete step at the top. Tick items [x] when verified. -->

- [ ] Fill in AGENTS.md (current state, how to run, how to test, don't-read list)
EOF

write memory-bank/progress.md << 'EOF'
# Progress log — @NAME@

Append-only. Newest at the bottom. One entry per session.

## @TODAY@ - memory bank created
- Done: scaffolded AGENTS.md, TASKS.md, memory-bank/, .kilo/kilo.jsonc
- Next: fill in AGENTS.md
EOF

write memory-bank/decisions.md << 'EOF'
# Decisions — @NAME@

Settled questions, so they are not relitigated. Format:
`- <decision> - because <reason> (YYYY-MM-DD)`
EOF

write .kilo/kilo.jsonc << 'EOF'
// Project permissions for Kilo. Each tool is allow / ask / deny.
// When several patterns match, the LATER one wins, so the catch-all comes first.
// Kilo caches this when it opens the workspace: restart the session after editing.
{
  "permission": {
    "read": "allow",
    "edit": "allow",
    "bash": {
      "*": "ask",

      // read-only inspection
      "ls*": "allow",
      "pwd": "allow",
      "head *": "allow",
      "tail *": "allow",
      "wc *": "allow",
      "du -sh*": "allow",
      "grep *": "allow",
      "git status*": "allow",
      "git diff*": "allow",
      "git log*": "allow",
      "conda list*": "allow",
      "conda env list*": "allow",
      "conda info*": "allow",

      // checks that cannot change anything
      "python -m py_compile*": "allow",
      "snakemake -n*": "allow",
      "snakemake --dry-run*": "allow",
      "snakemake --dryrun*": "allow",
      "snakemake --lint*": "allow",
      "snakemake --list*": "allow",
      "snakemake --summary*": "allow",
      "snakemake --version": "allow",
      "pytest*": "allow",
      "ruff check*": "allow",

      // SLURM read-only
      "squeue*": "allow",
      "sacct*": "allow",
      "seff*": "allow",
      "sinfo*": "allow",

      // local commits are fine; pushing asks (default)
      "git add*": "allow",
      "git commit*": "allow",

      // never
      "rm -rf*": "deny",
      "git push --force*": "deny",
      "git reset --hard*": "deny",
      "git clean*": "deny",
      "pip install --user*": "deny",
      "conda env remove*": "deny",
      "conda remove -n base*": "deny",
      "conda install -n base*": "deny",
      "conda remove -n agentic-arc*": "deny",
      "conda install -n agentic-arc*": "deny"
    }
  }
}
EOF

# --- hygiene checks -----------------------------------------------------------
if [[ -d "${DIR}/.git" ]]; then
    for p in .snakemake results logs fastq data; do
        if [[ -e "${DIR}/${p}" ]] && ! git -C "${DIR}" check-ignore -q "${p}" 2>/dev/null; then
            warn "${p}/ exists and is not git-ignored — add it to .gitignore before committing"
        fi
    done
else
    warn "not a git repository — progress can't be committed; consider: git init"
fi

[[ "${CHECK_ONLY}" == true ]] && exit 0
printf '\nNext: fill in AGENTS.md, then restart the Kilo session so .kilo/kilo.jsonc is picked up.\n'
