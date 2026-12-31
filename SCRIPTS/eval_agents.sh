#!/bin/bash
# =============================================================================
# eval_agents.sh — run a project's repeatable agent tasks and record the numbers
#
# The same tasks, re-run after every change to the setup (a skill added, a
# model or backend switched, a prompt edited), are how we know a change helped.
#
#   eval_agents.sh --repo DIR [--label NAME] [--only ID[,ID]] [--model P/M] [--keep]
#                                  run DIR/eval/tasks/*.md, append to DIR/eval/results/<label>.tsv
#   eval_agents.sh --init DIR      add an eval/ skeleton to a project (never overwrites)
#   eval_agents.sh --summary DIR   compare every label recorded in DIR/eval/results/
#   eval_agents.sh --repair DIR LABEL   recompute a label's metric columns from its saved logs
#   eval_agents.sh --timeline DIR LABEL TASK   what the agent did, step by step (from its log)
#   eval_agents.sh --repo DIR --dry-run   show what would run
#
# Each task runs in its own throwaway git worktree of HEAD, so tasks cannot see
# each other's changes and your working copy is never touched. Commit first:
# uncommitted changes are not part of the eval.
#
# Task file (eval/tasks/NN-name.md): a flat key: value header between --- lines,
# then the prompt the agent receives.
#   agent:   code | plan | debug | ask        (default: code)
#   timeout: seconds                                         (default: 1800)
#   setup:   a patch, relative to the repo, applied before the run (e.g. a planted bug)
#   setup_message: the commit message the setup is recorded under (default "Update");
#            the agent sees it in git log, so keep it neutral or make it the story
#   check:   shell command run in the worktree afterwards; exit 0 = pass
#
# eval/ itself is removed from every worktree before the agent starts, so it
# cannot read the tasks, the checks or a planted bug's patch.
#
# eval/eval.conf (flat key: value): conda_env (where checks run), model
# (provider/model passed to kilo run; default: Kilo's configured model),
# work_dir (worktrees; default /work/$USER/tmp/agent-eval).
#
# Long runs: submit SCRIPTS/eval_job.sbatch instead, which brings the model
# server up inside a batch job (continuous GPU use, no idle-policy kills).
# =============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=lib_config.sh
source "${SCRIPT_DIR}/lib_config.sh" || { echo "cannot source lib_config.sh" >&2; exit 1; }

MODE=run; REPO=''; LABEL=''; ONLY=''; MODEL=''; KEEP=false; DRY=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo)    REPO="$2"; shift ;;
        --label)   LABEL="$2"; shift ;;
        --only)    ONLY="$2"; shift ;;
        --model)   MODEL="$2"; shift ;;
        --keep)    KEEP=true ;;
        --dry-run) DRY=true ;;
        --init)    MODE=init; REPO="$2"; shift ;;
        --summary) MODE=summary; REPO="$2"; shift ;;
        --repair)  MODE=repair; REPO="$2"; LABEL="${3:-}"; shift; shift ;;
        --timeline) MODE=timeline; REPO="$2"; LABEL="${3:-}"; ONLY="${4:-}"; shift; shift; shift ;;
        -h|--help) sed -n '3,38p' "$0"; exit 0 ;;
        *)         echo "unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
[[ -n "${REPO}" ]] || { sed -n '3,38p' "$0"; exit 2; }
REPO="$(cd "${REPO}" 2>/dev/null && pwd)" || { bad "no such directory: ${REPO}"; exit 1; }
EVAL="${REPO}/eval"
PY="$(command -v python3 || echo /usr/bin/python3)"

# ---- init ---------------------------------------------------------------------
if [[ "${MODE}" == init ]]; then
    say "Adding eval/ to ${REPO}"
    for f in $(cd "${REPO_ROOT}/KILO/eval-template" && find . -type f | sed 's#^\./##'); do
        if [[ -e "${EVAL}/${f}" ]]; then ok "eval/${f} exists (left untouched)"; continue; fi
        mkdir -p "$(dirname "${EVAL}/${f}")"
        cp "${REPO_ROOT}/KILO/eval-template/${f}" "${EVAL}/${f}"
        printf '  [+]  eval/%s\n' "${f}"
    done
    if [[ -d "${REPO}/.git" ]]; then
        git -C "${REPO}" check-ignore -q eval/runs/x 2>/dev/null \
            || warn "add 'eval/runs/' to .gitignore (logs are large)"
        # a pipeline's own "results/" rule also matches eval/results/
        git -C "${REPO}" check-ignore -q eval/results/x.tsv 2>/dev/null \
            && warn "eval/results/ is git-ignored (a 'results/' rule?): add '!eval/results/' to .gitignore"
    fi
    printf '\n  Next: write 4-8 tasks from the real backlog in eval/tasks/, then run:\n'
    printf '    %s --repo %s --label baseline\n' "$0" "${REPO}"
    exit 0
fi

# ---- summary --------------------------------------------------------------------
if [[ "${MODE}" == summary ]]; then
    shopt -s nullglob
    files=("${EVAL}"/results/*.tsv)
    [[ ${#files[@]} -gt 0 ]] || { warn "no results in ${EVAL}/results"; exit 0; }
    "${PY}" "${SCRIPT_DIR}/eval_parse.py" summary "${files[@]}"
    exit 0
fi

# ---- repair ---------------------------------------------------------------------
if [[ "${MODE}" == repair ]]; then
    [[ -n "${LABEL}" && -f "${EVAL}/results/${LABEL}.tsv" ]] || { bad "usage: $0 --repair DIR LABEL (no ${EVAL}/results/${LABEL}.tsv)"; exit 1; }
    "${PY}" "${SCRIPT_DIR}/eval_parse.py" repair "${EVAL}/results/${LABEL}.tsv" "${EVAL}/runs/${LABEL}"
    exit $?
fi

# ---- timeline -------------------------------------------------------------------
if [[ "${MODE}" == timeline ]]; then
    f="$(ls "${EVAL}/runs/${LABEL}/${ONLY}"*.jsonl 2>/dev/null | head -n1)"
    [[ -n "${f}" ]] || { bad "usage: $0 --timeline DIR LABEL TASK (no log for '${ONLY}' under ${EVAL}/runs/${LABEL})"; exit 1; }
    "${PY}" "${SCRIPT_DIR}/eval_parse.py" timeline "${f}"
    exit $?
fi

# ---- run ------------------------------------------------------------------------
aa_init "${SCRIPT_DIR}" >/dev/null || exit 1
[[ -d "${EVAL}/tasks" ]] || { bad "no ${EVAL}/tasks — create it with: $0 --init ${REPO}"; exit 1; }
git -C "${REPO}" rev-parse HEAD &>/dev/null || { bad "${REPO} is not a git repository with a commit"; exit 1; }

conf() {   # conf <key> [default] — from eval/eval.conf, flat key: value
    local v=''
    [[ -r "${EVAL}/eval.conf" ]] && v="$(sed -n "s/^$1:[[:space:]]*//p" "${EVAL}/eval.conf" | sed 's/[[:space:]]#.*$//; s/[[:space:]]*$//' | head -n1)"
    v="${v//\$USER/${AA_USER}}"; v="${v//\$HOME/${AA_HOME}}"
    printf '%s' "${v:-${2-}}"
}
field() {  # field <task.md> <key> — header value
    awk -v k="$2" 'NR==1 && $0!="---" {exit} NR>1 && $0=="---" {exit}
                   NR>1 { i=index($0, ":"); if (i && substr($0,1,i-1)==k) { v=substr($0,i+1); sub(/^[ \t]+/,"",v); sub(/[ \t]+$/,"",v); print v; exit } }' "$1"
}
body() {   # body <task.md> — the prompt (everything after the header)
    awk 'NR==1 && $0=="---" {h=1; next} h && $0=="---" {h=0; started=1; next} !h' "$1" | sed '/./,$!d'
}

CONDA_ENV="$(conf conda_env '')"
MODEL="${MODEL:-$(conf model '')}"
# On a node started for one model, Kilo runs every other name on that one too, and the
# results would carry the wrong name.
if [[ "${MODEL}" == ollama/* && "${KILO_CONFIG_CONTENT:-}" == *"\"${MODEL#ollama/}\":{\"id\":"* ]]; then
    bad "this node runs ollama/${AGENTIC_ARC_MODEL:-another model}, not ${MODEL}, for every request"
    bad "start it with that model first: start_ai_session.sh --restart ${MODEL#ollama/}"
    exit 1
fi
WORK="$(conf work_dir "/work/${AA_USER}/tmp/agent-eval")"
[[ -d "$(dirname "${WORK}")" ]] || WORK="${TMPDIR:-/tmp}/agent-eval-${AA_USER}"
LABEL="${LABEL:-$(date +%Y%m%d-%H%M)}"
LABEL="${LABEL//[^A-Za-z0-9._-]/-}"
RUNS="${EVAL}/runs/${LABEL}"
RESULTS="${EVAL}/results/${LABEL}.tsv"
BACKEND="$(aa_cfg inference_backend ollama)"
KILO_V="$(kilo --version 2>/dev/null | head -n1)"
HEAD_SHA="$(git -C "${REPO}" rev-parse --short HEAD)"

say "Agent eval: $(basename "${REPO}") @ ${HEAD_SHA}  label '${LABEL}'"
printf '  kilo:    %s\n  model:   %s\n  backend: %s\n  checks:  %s\n' \
    "${KILO_V:-not found}" "${MODEL:-Kilo default}" "${BACKEND}" "${CONDA_ENV:-current PATH}"
[[ -n "$(git -C "${REPO}" status --porcelain --untracked-files=no)" ]] && \
    warn "uncommitted changes in ${REPO} are NOT part of the eval (tasks run on HEAD)"
command -v kilo &>/dev/null || [[ "${DRY}" == true ]] || { bad "kilo not on PATH (activate the agentic-arc env)"; exit 1; }

shopt -s nullglob
TASKS=("${EVAL}"/tasks/*.md)
[[ ${#TASKS[@]} -gt 0 ]] || { bad "no tasks in ${EVAL}/tasks"; exit 1; }
mkdir -p "${RUNS}" "$(dirname "${RESULTS}")" "${WORK}"
COLS="date label task agent model backend kilo head exit check wall_s steps tok_in tok_out peak_ctx tools skills errors files_changed lines_added lines_removed"
[[ -s "${RESULTS}" ]] || printf '%s\n' "${COLS// /$'\t'}" > "${RESULTS}"

n_pass=0; n_fail=0; n_none=0
for task in "${TASKS[@]}"; do
    id="$(basename "${task}" .md)"
    if [[ -n "${ONLY}" ]] && [[ ",${ONLY}," != *",${id},"* && ",${ONLY}," != *",${id%%-*},"* ]]; then continue; fi
    agent="$(field "${task}" agent)";   agent="${agent:-code}"
    tmo="$(field "${task}" timeout)";   tmo="${tmo:-1800}"
    setup="$(field "${task}" setup)"
    setup_msg="$(field "${task}" setup_message)"
    check="$(field "${task}" check)"
    prompt="$(body "${task}")"
    say "${id}  (agent ${agent}, timeout ${tmo}s)"
    if [[ "${DRY}" == true ]]; then
        printf '  setup: %s\n  check: %s\n  prompt: %s\n' "${setup:-none}" "${check:-none}" "$(head -c 160 <<< "${prompt}" | tr '\n' ' ')..."
        continue
    fi

    wt="${WORK}/$(basename "${REPO}")-${LABEL}-${id}"
    git -C "${REPO}" worktree remove --force "${wt}" &>/dev/null
    rm -rf "${wt}"
    if ! git -C "${REPO}" worktree add -q --detach "${wt}" HEAD; then bad "cannot create worktree ${wt}"; continue; fi
    gitq() { git -C "${wt}" -c user.name=agent-eval -c user.email=agent-eval@localhost "$@"; }
    # One "prepare" commit: eval/ removed (no peeking at tasks or planted patches)
    # and the setup patch applied. The agent's own changes are measured against it.
    gitq rm -r -q --ignore-unmatch eval &>/dev/null; rm -rf "${wt}/eval"
    if [[ -n "${setup}" ]] && ! gitq apply "${REPO}/${setup}"; then
        bad "setup patch failed: ${setup}"
        git -C "${REPO}" worktree remove --force "${wt}" &>/dev/null
        continue
    fi
    gitq add -A && gitq commit -q --allow-empty -m "${setup_msg:-Update}"

    log="${RUNS}/${id}.jsonl"
    args=(run --auto --format json --agent "${agent}" --dir "${wt}")
    [[ -n "${MODEL}" ]] && args+=(--model "${MODEL}")
    t0="$(date +%s)"
    # PYTHONPATH: a project installed with `pip install -e .` would otherwise import
    # its package from the MAIN checkout, so both the agent's own test runs and the
    # check below would test the unchanged code instead of the worktree's.
    wt_pp="${wt}${PYTHONPATH:+:${PYTHONPATH}}"
    PYTHONPATH="${wt_pp}" timeout "${tmo}" kilo "${args[@]}" "${prompt}" > "${log}" 2> "${RUNS}/${id}.stderr"
    rc=$?
    wall=$(( $(date +%s) - t0 ))
    [[ ${rc} -eq 124 ]] && warn "timed out after ${tmo}s"

    result=none
    if [[ -n "${check}" ]]; then
        if [[ -n "${CONDA_ENV}" ]]; then
            (cd "${wt}" && PYTHONPATH="${wt_pp}" conda run -n "${CONDA_ENV}" --no-capture-output bash -c "${check}") > "${RUNS}/${id}.check" 2>&1
        else
            (cd "${wt}" && PYTHONPATH="${wt_pp}" bash -c "${check}") > "${RUNS}/${id}.check" 2>&1
        fi
        if [[ $? -eq 0 ]]; then result=pass; else result=fail; fi
    fi
    case "${result}" in pass) n_pass=$((n_pass+1)); ok "check passed";; fail) n_fail=$((n_fail+1)); bad "check failed (see ${RUNS}/${id}.check)";; *) n_none=$((n_none+1));; esac

    # what the agent changed, relative to HEAD + setup
    gitq add -A &>/dev/null
    gitq diff --cached HEAD > "${RUNS}/${id}.diff" 2>/dev/null
    # Bare tab-separated values, read straight into variables: no sed, whose
    # handling of \t in brackets differs between versions (RHEL 8 vs newer).
    IFS=$'\t' read -r files added removed < <("${PY}" "${SCRIPT_DIR}/eval_parse.py" diffstat "${RUNS}/${id}.diff")
    IFS=$'\t' read -r m_steps m_in m_out m_peak m_tools m_skills m_errors \
        < <("${PY}" "${SCRIPT_DIR}/eval_parse.py" values "${log}")
    printf '  %s wall, %s steps, %s in / %s out tokens, peak context %s, skills: %s, %s files +%s -%s\n' \
        "${wall}s" "${m_steps}" "${m_in}" "${m_out}" "${m_peak}" "${m_skills}" "${files}" "${added}" "${removed}"
    row=("$(date +%F_%T)" "${LABEL}" "${id}" "${agent}" "${MODEL:-default}" "${BACKEND}" "${KILO_V:-?}" "${HEAD_SHA}" \
         "${rc}" "${result}" "${wall}" "${m_steps}" "${m_in}" "${m_out}" "${m_peak}" \
         "${m_tools}" "${m_skills}" "${m_errors}" "${files}" "${added}" "${removed}")
    (IFS=$'\t'; printf '%s\n' "${row[*]}") >> "${RESULTS}"

    if [[ "${KEEP}" == true ]]; then printf '  worktree kept: %s\n' "${wt}"
    else git -C "${REPO}" worktree remove --force "${wt}" &>/dev/null || rm -rf "${wt}"; fi
done
git -C "${REPO}" worktree prune &>/dev/null

[[ "${DRY}" == true ]] && exit 0
say "Done: ${n_pass} passed, ${n_fail} failed, ${n_none} without a check"
printf '  results: %s\n  logs:    %s\n  compare: %s --summary %s\n' "${RESULTS}" "${RUNS}" "$0" "${REPO}"
