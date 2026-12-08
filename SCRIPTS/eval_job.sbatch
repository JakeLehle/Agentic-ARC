#!/bin/bash
# =============================================================================
# eval_job.sbatch — run a project's agent eval inside a batch job
#
# Brings the model server up headless (start_ai_session.sh reads config.yaml,
# including inference_backend), runs eval_agents.sh with the arguments you
# pass, and stops the server. A batch job keeps the GPU busy while it works and
# outlives your interactive session, so the idle-GPU policy is not a concern.
#
#   sbatch -p gpu2v100 ~/Agentic-ARC/SCRIPTS/eval_job.sbatch --repo /work/$USER/NIH-RePORTER-Retriever --label baseline
#
# Override the defaults below on the sbatch line (-p, -t, -c). The log goes to
# ~/.agentic-arc/logs/eval-<jobid>.out.
# =============================================================================
#SBATCH --job-name=agent-eval
#SBATCH --partition=gpu2v100
#SBATCH --time=06:00:00
#SBATCH --cpus-per-task=16
#SBATCH --output=%x-%j.out

set -uo pipefail

# sbatch copies the script to a spool directory, so locate the repo explicitly.
ARC="${AGENTIC_ARC_DIR:-${HOME}/Agentic-ARC}"
mkdir -p "${HOME}/.agentic-arc/logs"
exec > >(tee -a "${HOME}/.agentic-arc/logs/eval-${SLURM_JOB_ID:-local}.out") 2>&1

echo "[$(date '+%F %T')] agent eval on $(hostname), job ${SLURM_JOB_ID:-none}, args: $*"
[[ -x "${ARC}/SCRIPTS/start_ai_session.sh" ]] || { echo "Agentic-ARC not found at ${ARC} (set AGENTIC_ARC_DIR)"; exit 1; }

# The server, but no editor and no phone access for a batch run.
"${ARC}/SCRIPTS/start_ai_session.sh" --headless --no-remote || { echo "model server did not start"; exit 1; }

# start_ai_session.sh activated the env in its own shell; do the same here so
# kilo (and its Node) are on PATH for the eval.
CONDA_ENV="$(sed -n 's/^conda_env:[[:space:]]*//p' "${ARC}/config.yaml" | sed 's/[[:space:]]#.*$//; s/[[:space:]]*$//')"
if [[ -n "${CONDA_ENV}" ]] && command -v conda &>/dev/null; then
    set +u; source "$(conda info --base)/etc/profile.d/conda.sh"; conda activate "${CONDA_ENV}"; set -u
fi

"${ARC}/SCRIPTS/eval_agents.sh" "$@"
rc=$?

"${ARC}/SCRIPTS/start_ai_session.sh" --stop
echo "[$(date '+%F %T')] done (exit ${rc})"
exit "${rc}"
