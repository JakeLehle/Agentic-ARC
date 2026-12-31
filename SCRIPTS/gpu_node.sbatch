#!/bin/bash
# =============================================================================
# gpu_node.sbatch — wait for a GPU node, start everything on it, text your phone
#
#   sbatch <Agentic-ARC>/SCRIPTS/gpu_node.sbatch                 4x V100, 72 hours
#   sbatch -p gpu2v100 <Agentic-ARC>/SCRIPTS/gpu_node.sbatch     2x V100
#   sbatch <Agentic-ARC>/SCRIPTS/gpu_node.sbatch --slots 2       two projects at once
#
# The moment SLURM gives you the node it messages your phone (notify.sh --setup once),
# starts the model server and kilo remote as start_ai_session.sh --headless does, and
# sends "Ready". Then you work from the Kilo app; no desktop is needed. Work queued with
# queue_work.sh starts by itself. For a terminal on the node:
#   srun --jobid <job> --overlap --pty bash
#
# Options after the script name go to start_ai_session.sh. Override -p, -t and -n on the
# sbatch line. If the model server does not start, the job stays up so you can fix it
# (you waited for that node); scancel <job> gives it back.
# =============================================================================
#SBATCH --job-name=ai-node
#SBATCH --partition=gpu4v100
#SBATCH --time=72:00:00
#SBATCH --nodes=1
#SBATCH --ntasks=16
#SBATCH --output=/dev/null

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
exec >> "${HOME}/.agentic-arc/logs/node-${SLURM_JOB_ID:-local}.log" 2>&1
echo "[$(date '+%F %T')] $(hostname), job ${SLURM_JOB_ID:-none}, args: $*"
ARC="$(find_arc)" || { echo "Agentic-ARC not found: submit with AGENTIC_ARC_DIR=/path/to/Agentic-ARC sbatch ..."; exit 1; }
export AGENTIC_ARC_DIR="${ARC}"

"${ARC}/SCRIPTS/start_ai_session.sh" --headless --notify --no-watch "$@" \
    || echo "start_ai_session.sh failed; staying up so it can be fixed from a terminal"

# kilo, for queued tasks, comes from the conda env.
# shellcheck source=lib_config.sh
source "${ARC}/SCRIPTS/lib_config.sh"
aa_init "${ARC}/SCRIPTS" && aa_activate_conda "$(aa_cfg conda_env '')" \
    || echo "no conda env: queued tasks need the kilo command"
exec "${ARC}/SCRIPTS/node_watch.sh"
