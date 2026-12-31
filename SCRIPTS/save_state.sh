#!/bin/bash
# =============================================================================
# save_state.sh — record where a project stands, without needing a model
#
#   save_state.sh [project dir] [--reason TEXT] [--notes FILE]
#
# Writes ~/.agentic-arc/saves/<project>/<time>/STATE.md: branch, commits, changed files,
# next tasks, open plan steps, last progress notes and your running jobs. NOTES (e.g. a
# chat excerpt) is added at the end. "latest" next to it points at the newest one.
#
# In a git repo it also stores every uncommitted and new file in a hidden commit,
# refs/agentic-arc/autosave/<time>. Your branch, index and files are not touched, and
# git push does not send it. Left out, and listed in STATE.md: files git ignores, files
# over SAVE_MAX_MB (5) and files that look like passwords or keys.
#
# Runs by itself one hour before a node's time is up (KILO/plugin/walltime.ts and
# node_watch.sh). Never deletes or changes anything in the project.
# =============================================================================
set -uo pipefail

PROJECT=''; REASON='run by hand'; NOTES=''
while [[ $# -gt 0 ]]; do
    case "$1" in
        --reason) REASON="${2:-}"; shift 2 ;;
        --notes)  NOTES="${2:-}"; shift 2 ;;
        -h|--help) sed -n '3,/^# ====/p' "$0" | sed '$d'; exit 0 ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *)  PROJECT="$1"; shift ;;
    esac
done
PROJECT="$(cd "${PROJECT:-.}" 2>/dev/null && pwd -P)" || { echo "no such directory" >&2; exit 1; }
top="$(git -C "${PROJECT}" rev-parse --show-toplevel 2>/dev/null)" && PROJECT="${top}"
GIT=false; [[ -n "${top}" ]] && GIT=true

umask 077
STAMP="$(date +%Y%m%d-%H%M%S)"
BASE="${HOME}/.agentic-arc/saves/$(basename "${PROJECT}")-$(printf '%s' "${PROJECT}" | cksum | cut -d' ' -f1)"
OUT="${BASE}/${STAMP}"
mkdir -p "${OUT}" || exit 1
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "${TMP}"' EXIT
MAX=$(( ${SAVE_MAX_MB:-5} * 1024 * 1024 ))
g() { git -C "${PROJECT}" "$@"; }

REF=''; SNAP='not a git repository, so only this write-up was made. "git init" makes file snapshots possible'
if [[ "${GIT}" == true ]]; then
    # Changed, new and deleted files, minus the ones left out.
    : > "${TMP}/take"; : > "${TMP}/skipped"
    while IFS= read -r -d '' f; do
        p="${PROJECT}/${f}"
        case "$(basename "${f}" | tr '[:upper:]' '[:lower:]')" in
            .env|.env.*|*.pem|*.key|id_rsa*|id_ed25519*|*credential*|*secret*|.netrc|notify.conf)
                printf -- '- %s (looks like a password or key)\n' "${f}" >> "${TMP}/skipped"; continue ;;
        esac
        if [[ -f "${p}" && ! -L "${p}" ]]; then
            size="$(stat -c %s "${p}" 2>/dev/null || echo 0)"
            if (( size > MAX )); then
                printf -- '- %s (%s MB)\n' "${f}" "$(( size / 1048576 ))" >> "${TMP}/skipped"; continue
            fi
        elif [[ -d "${p}" && ! -L "${p}" ]]; then
            printf -- '- %s (a repository inside this one)\n' "${f}" >> "${TMP}/skipped"; continue
        fi
        printf '%s\0' "${f}" >> "${TMP}/take"
    done < <(timeout 300 git -C "${PROJECT}" ls-files -z --modified --others --deleted --exclude-standard --deduplicate 2>/dev/null \
             || timeout 300 git -C "${PROJECT}" ls-files -z --modified --others --deleted --exclude-standard 2>/dev/null)

    index="$(g rev-parse --git-path index)"; [[ "${index}" == /* ]] || index="${PROJECT}/${index}"
    [[ -f "${index}" ]] && cp "${index}" "${TMP}/index"
    export GIT_INDEX_FILE="${TMP}/index"
    head="$(g rev-parse -q --verify HEAD)"
    if (cd "${PROJECT}" && timeout 300 git update-index --add --remove -z --stdin < "${TMP}/take") 2>"${TMP}/err" \
       && tree="$(g write-tree 2>>"${TMP}/err")"; then
        if [[ -n "${head}" && "${tree}" == "$(g rev-parse "${head}^{tree}")" ]]; then
            SNAP="nothing to snapshot: every file is in commit $(g rev-parse --short HEAD)"
        else
            who=(-c "user.name=$(g config user.name || echo agentic-arc)" -c "user.email=$(g config user.email || echo agentic-arc@localhost)")
            commit="$(g "${who[@]}" commit-tree "${tree}" ${head:+-p "${head}"} -m "autosave ${STAMP}: ${REASON}" 2>>"${TMP}/err")" \
                && g update-ref "refs/agentic-arc/autosave/${STAMP}" "${commit}" \
                && REF="refs/agentic-arc/autosave/${STAMP}"
        fi
    fi
    unset GIT_INDEX_FILE
    [[ -n "${REF}" ]] && SNAP="${REF}"
    [[ -z "${REF}" && -s "${TMP}/err" ]] && SNAP="FAILED: $(tail -1 "${TMP}/err")"
fi

show() {   # show <title> <command...>: a section, only when the command prints something
    local title="$1" text; shift
    text="$("$@" 2>/dev/null)"
    [[ -n "${text}" ]] && printf '\n## %s\n\n```\n%s\n```\n' "${title}" "${text}"
}
plans() {   # the three newest plans with the steps still open
    local f
    find "${PROJECT}/.kilo/plans" -maxdepth 1 -name '*.md' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -3 | cut -d' ' -f2- \
        | while IFS= read -r f; do printf '%s\n' "${f#"${PROJECT}"/}"; grep -E '^\s*- \[ \]' "${f}" | head -12; done
}
{
    printf '# Saved state: %s\n\n' "$(basename "${PROJECT}")"
    printf -- '- When: %s on %s%s\n' "$(date '+%F %T')" "$(hostname -s)" "${SLURM_JOB_ID:+, job ${SLURM_JOB_ID}}"
    printf -- '- Why: %s\n- Project: %s\n- File snapshot: %s\n' "${REASON}" "${PROJECT}" "${SNAP}"
    if [[ -n "${REF}" ]]; then
        printf '\nSee what it holds, or take one file back (from the project folder):\n\n```bash\n'
        printf 'git diff --stat HEAD %s\ngit show %s:path/to/file > file.recovered\n```\n' "${REF}" "${REF}"
    fi
    [[ -s "${TMP}/skipped" ]] && { printf '\n## Not in the snapshot (still on disk)\n\n'; head -40 "${TMP}/skipped"
        n="$(wc -l < "${TMP}/skipped")"; (( n > 40 )) && printf -- '- and %s more\n' "$(( n - 40 ))"; }
    if [[ "${GIT}" == true ]]; then
        printf '\n## Git\n\n- Branch: %s\n' "$(g branch --show-current)"
        ahead="$(g rev-list --count '@{upstream}..HEAD' 2>/dev/null)" && printf -- '- Commits not pushed: %s\n' "${ahead}"
        show 'Last commits' g log --oneline -8
        show 'Changed files' bash -c 'git -C "$1" status --short | head -60' _ "${PROJECT}"
        show 'Size of the changes' bash -c 'git -C "$1" diff HEAD --stat | tail -25' _ "${PROJECT}"
    fi
    show 'TASKS.md (top)' head -40 "${PROJECT}/TASKS.md"
    show 'Plans and their open steps' plans
    show 'memory-bank/progress.md (end)' tail -30 "${PROJECT}/memory-bank/progress.md"
    show 'Jobs in the queue' bash -c 'squeue -u "$(id -un)" -o "%.10i %.12P %.24j %.8T %.12M %.12L %R" | head -30'
    [[ -n "${NOTES}" && -r "${NOTES}" ]] && { printf '\n'; cat "${NOTES}"; }
} > "${OUT}/STATE.md"
ln -sfn "${STAMP}" "${BASE}/latest"
printf '%s\n' "${OUT}/STATE.md"
[[ "${SNAP}" == FAILED* ]] && { echo "file snapshot failed: ${SNAP#FAILED: }" >&2; exit 1; }
exit 0
