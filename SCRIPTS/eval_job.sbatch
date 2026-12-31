#!/bin/bash
# =============================================================================
# eval_job.sbatch — run a project's agent eval inside a batch job
#
# Brings the model server up headless (start_ai_session.sh reads config.yaml,
# including inference_backend), runs eval_agents.sh with the arguments you
# pass, and stops the server. A batch job keeps the GPU busy while it works and
# outlives your interactive session, so the idle-GPU policy is not a concern.
#
#   sbatch -p gpu2v100 <Agentic-ARC>/SCRIPTS/eval_job.sbatch --repo <project dir> --label baseline
#   ... --repo <project dir> --label qwen4-256k --model ollama/qwen4-256k
#
# Override the defaults below on the sbatch line (-p, -t, -n). Arc rejects jobs
# that leave --ntasks blank and counts cores with it, hence --ntasks, not
# --cpus-per-task. The log goes to ~/.agentic-arc/logs/eval-<jobid>.out (and
# agent-eval-<jobid>.out in the directory you submitted from).
# =============================================================================
#SBATCH --job-name=agent-eval
#SBATCH --partition=gpu2v100
#SBATCH --time=06:00:00
#SBATCH --nodes=1
#SBATCH --ntasks=16
#SBATCH --output=%x-%j.out

set -uo pipefail

# Find this repo. sbatch runs a spooled copy of the script, so its own path says
# nothing; try, in order: $AGENTIC_ARC_DIR, the path this job was submitted with
# (scontrol), the submit directory and its parent, then ~/Agentic-ARC.
find_arc() {
    local c cmd
    cmd="$(scontrol show job -o "${SLURM_JOB_ID:-0}" 2>/dev/null | grep -o 'Command=[^ ]*' | cut -d= -f2)"
    for c in "${AGENTIC_ARC_DIR:-}" "${cmd:+$(dirname "$(dirname "${cmd}")")}" \
             "${SLURM_SUBMIT_DIR:-}" "$(dirname "${SLURM_SUBMIT_DIR:-/}")" "${HOME}/Agentic-ARC"; do
        [[ -n "${c}" && -x "${c}/SCRIPTS/start_ai_session.sh" ]] && { (cd "${c}" && pwd); return 0; }
    done
    return 1
}

mkdir -p "${HOME}/.agentic-arc/logs"
exec > >(tee -a "${HOME}/.agentic-arc/logs/eval-${SLURM_JOB_ID:-local}.out") 2>&1

echo "[$(date '+%F %T')] agent eval on $(hostname), job ${SLURM_JOB_ID:-none}, args: $*"
ARC="$(find_arc)" || { echo "Agentic-ARC not found: submit with AGENTIC_ARC_DIR=/path/to/Agentic-ARC sbatch ..."; exit 1; }
echo "Agentic-ARC: ${ARC}"

# Check the project before spending GPU time on starting a model server.
repo=''; prev=''
for a in "$@"; do [[ "${prev}" == --repo ]] && repo="${a}"; prev="${a}"; done
if [[ -z "${repo}" || ! -d "${repo}/eval/tasks" ]]; then
    echo "no eval/tasks in --repo '${repo}': pass the project directory that holds eval/"
    exit 1
fi

# The model under test: with --model ollama/<variant>, load only that one (e.g.
# a Qwen4 variant that needs both cards); otherwise what
# start_ai_session.sh picks for this node. One slot either way, so runs compare.
serve_model=''
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [[ "${args[i]}" == --model && "${args[i+1]:-}" == ollama/* ]] && serve_model="${args[i+1]#ollama/}"
done

# A model named in eval.conf counts too: Kilo runs every model name on the one loaded here.
if [[ -z "${serve_model}" ]]; then
    serve_model="$(sed -n 's/^model:[[:space:]]*ollama\/\([^[:space:]#]*\).*/\1/p' "${repo}/eval/eval.conf" 2>/dev/null | head -1)"
fi

# The server, but no editor and no phone access for a batch run.
"${ARC}/SCRIPTS/start_ai_session.sh" --headless --no-remote --slots 1 ${serve_model:+"${serve_model}"} \
    || { echo "model server did not start"; exit 1; }

# start_ai_session.sh activated the env in its own shell; do the same here so
# kilo (and its Node) are on PATH for the eval.
CONDA_ENV="$(sed -n 's/^conda_env:[[:space:]]*//p' "${ARC}/config.yaml" | sed 's/[[:space:]]#.*$//; s/[[:space:]]*$//')"
if [[ -n "${CONDA_ENV}" ]] && command -v conda &>/dev/null; then
    set +u; source "$(conda info --base)/etc/profile.d/conda.sh"; conda activate "${CONDA_ENV}"; set -u
fi

# Kilo's default model for this node, small_model included, and its name for the
# results table.
kilo_env="${HOME}/.agentic-arc/kilo-env.$(hostname -s).sh"
if [[ -r "${kilo_env}" ]]; then
    source "${kilo_env}"
    [[ -n "${serve_model}" ]] || grep -qs '^model:[[:space:]]*[^[:space:]#]' "${repo}/eval/eval.conf" \
        || args+=(--model "ollama/${AGENTIC_ARC_MODEL}")
fi

"${ARC}/SCRIPTS/eval_agents.sh" "${args[@]}"
rc=$?

"${ARC}/SCRIPTS/start_ai_session.sh" --stop
echo "[$(date '+%F %T')] done (exit ${rc})"
exit "${rc}"
