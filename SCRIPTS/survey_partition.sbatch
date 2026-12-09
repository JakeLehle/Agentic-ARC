#!/bin/bash
# =============================================================================
# survey_partition.sbatch — what a partition's nodes offer, for sizing models
#
# Submit once per GPU partition you might use; each job takes a few minutes:
#
#   sbatch -p gpu2v100 <Agentic-ARC>/SCRIPTS/survey_partition.sbatch
#   sbatch -p gpu4v100 <Agentic-ARC>/SCRIPTS/survey_partition.sbatch
#   sbatch -p gpu1a100 <Agentic-ARC>/SCRIPTS/survey_partition.sbatch
#
# Reports CPU, RAM, GPUs (model, memory, compute capability), local disks,
# /tmp, the filesystem and read speed of /work, CUDA modules, and — when
# colibri is installed for that GPU type — colibri's own model-fit estimate.
# The report goes to ~/.agentic-arc/survey/<partition>-<node>-<job>.txt; give
# it to an agent with "save the survey facts to brain".
#
# Read-only apart from one temporary file: the /work read test writes
# SURVEY_IO_GB (default 4) GB under /work/$USER/tmp, reads it back uncached and
# deletes it. SURVEY_IO_GB=0 skips the test.
# =============================================================================
#SBATCH --job-name=survey
#SBATCH --time=00:20:00
#SBATCH --nodes=1
#SBATCH --ntasks=4
#SBATCH --output=/dev/null

set -uo pipefail
ME="${USER:-$(id -un)}"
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
ARC="$(find_arc || true)"
OUT_DIR="${HOME}/.agentic-arc/survey"
mkdir -p "${OUT_DIR}"
OUT="${OUT_DIR}/${SLURM_JOB_PARTITION:-nopart}-$(hostname -s)-${SLURM_JOB_ID:-local}.txt"
exec > "${OUT}" 2>&1

section() { printf '\n===== %s =====\n' "$1"; }
have()    { command -v "$1" >/dev/null 2>&1; }

echo "partition survey  $(date '+%F %T')  node $(hostname)  partition ${SLURM_JOB_PARTITION:-?}  job ${SLURM_JOB_ID:-?}"

section "CPU AND MEMORY"
lscpu 2>/dev/null | grep -E '^(Model name|Socket|Core|Thread|CPU\(s\)|NUMA node\(s\))' | sed 's/  */ /g'
free -g | awk 'NR<=2'
echo "allocated to this job: ${SLURM_CPUS_ON_NODE:-?} CPUs, ${SLURM_MEM_PER_NODE:-?} MB"
echo "partition limits: $(scontrol show partition "${SLURM_JOB_PARTITION:-}" 2>/dev/null | grep -oE '(MaxTime|DefMemPerCPU|MaxMemPerNode|DefMemPerNode|TRES)=[^ ]+' | tr '\n' ' ')"

section "GPUS"
if have nvidia-smi; then
    nvidia-smi --query-gpu=index,name,memory.total,compute_cap,driver_version --format=csv
    nvidia-smi topo -m 2>/dev/null | head -n 8
else
    echo "no nvidia-smi"
fi

section "LOCAL DISKS AND /tmp"
lsblk -d -o NAME,SIZE,ROTA,TYPE,MODEL 2>/dev/null | head -n 12
echo "(ROTA 0 = SSD/NVMe)"
df -hT "${TMPDIR:-/tmp}" /tmp 2>/dev/null | sort -u
for d in /scratch /local /lscratch /tmp/local; do [[ -d "${d}" ]] && df -hT "${d}" | tail -n1; done

section "/work"
WORK="/work/${ME}"
df -hT "${WORK}" 2>/dev/null | tail -n1
have lfs && lfs quota -h -u "${ME}" /work 2>/dev/null | head -n 4
have mmlsquota && mmlsquota -u "${ME}" --block-size auto 2>/dev/null | head -n 6
IO_GB="${SURVEY_IO_GB:-4}"
if [[ "${IO_GB}" -gt 0 && -d "${WORK}" ]]; then
    mkdir -p "${WORK}/tmp"
    f="${WORK}/tmp/.survey-io-${SLURM_JOB_ID:-$$}"
    echo "write ${IO_GB} GB:"; dd if=/dev/zero of="${f}" bs=1M count=$((IO_GB * 1024)) conv=fsync 2>&1 | tail -n1
    echo "read back, uncached:"
    dd if="${f}" of=/dev/null bs=1M iflag=direct 2>&1 | tail -n1 \
        || dd if="${f}" of=/dev/null bs=1M 2>&1 | tail -n1
    rm -f "${f}"
    echo "(colibri streams model experts at roughly this read speed when they do not fit in RAM+VRAM)"
fi

section "CUDA TOOLKITS"
for f in /etc/profile.d/lmod.sh /etc/profile.d/modules.sh; do [[ -r "$f" ]] && { source "$f" >/dev/null 2>&1; break; }; done
if type module >/dev/null 2>&1; then
    module -t avail cuda 2>&1 | grep -i cuda | head -n 12
else
    echo "no module command"
fi
gcc --version 2>/dev/null | head -n1

section "COLIBRI MODEL FIT"
if [[ -n "${ARC}" && -x "${ARC}/SCRIPTS/install_colibri.sh" ]] && have nvidia-smi; then
    "${ARC}/SCRIPTS/install_colibri.sh" --list 2>&1 | tail -n 40
else
    echo "colibri not installed for this GPU type yet (SCRIPTS/install_colibri.sh)"
fi

section "SUMMARY"
gpus="$(nvidia-smi --query-gpu=name,memory.total,compute_cap --format=csv,noheader 2>/dev/null | sort | uniq -c | sed 's/^ *//' | tr '\n' ';')"
ram="$(free -g | awk '/^Mem:/ {print $2}')"
echo "${SLURM_JOB_PARTITION:-?}: ${ram} GB RAM; GPUs: ${gpus:-none}; /tmp $(df -h /tmp | awk 'NR==2 {print $2}')"
echo "report: ${OUT}"
