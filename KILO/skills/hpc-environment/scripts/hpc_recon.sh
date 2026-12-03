#!/bin/bash
# =============================================================================
# hpc_recon.sh — read-only survey of an HPC (SLURM + conda) session
#
# Never modifies anything. Every probe tolerates missing tools and times out,
# so it is safe on login nodes, compute nodes, and inside batch jobs.
#
#   bash hpc_recon.sh
# =============================================================================

set -uo pipefail

ME="${USER:-$(id -un 2>/dev/null)}"
have()    { command -v "$1" >/dev/null 2>&1; }
t()       { timeout "${T:-15}" "$@" 2>/dev/null; }          # bounded probe
section() { printf '\n===== %s =====\n' "$1"; }
warn()    { printf '[!!] %s\n' "$*"; }

# `module` is a shell function from the login profile; source it if missing.
if ! type module >/dev/null 2>&1; then
    for f in /etc/profile.d/lmod.sh /etc/profile.d/modules.sh /usr/share/lmod/lmod/init/bash; do
        [[ -r "$f" ]] && { set +u; source "$f" >/dev/null 2>&1; set -u; break; }
    done
fi

section "NODE"
echo "host:      $(hostname 2>/dev/null)"
[[ -r /etc/os-release ]] && . /etc/os-release && echo "os:        ${PRETTY_NAME:-?}"
echo "user:      ${ME}"
echo "cpus seen: $(nproc 2>/dev/null)   load: $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
have free && free -g | awk 'NR<=2{print "mem(GB):   " $0}'
sudo -n true 2>/dev/null && echo "sudo:      yes (unusual on HPC)" || echo "sudo:      no"
case "$(hostname 2>/dev/null)" in *login*) warn "this looks like a LOGIN node: do not run heavy work here" ;; esac

section "SLURM JOB"
if [[ -n "${SLURM_JOB_ID:-}" ]]; then
    echo "job:       ${SLURM_JOB_ID}  (${SLURM_JOB_NAME:-?})"
    echo "partition: ${SLURM_JOB_PARTITION:-?}"
    echo "walltime:  $(t squeue -h -j "${SLURM_JOB_ID}" -o %L) remaining (limit $(t squeue -h -j "${SLURM_JOB_ID}" -o %l))"
    echo "cpus:      ${SLURM_CPUS_ON_NODE:-?} on node, ${SLURM_CPUS_PER_TASK:-?} per task"
    echo "memory:    ${SLURM_MEM_PER_NODE:-${SLURM_MEM_PER_CPU:-?}} MB"
    echo "account:   ${SLURM_JOB_ACCOUNT:-?}"
else
    echo "no SLURM_JOB_ID: not inside an allocation"
fi
if have squeue; then
    echo "-- your jobs:"
    t squeue -u "${ME}" -o '%.10i %.12P %.20j %.2t %.10M %.10L %.4C %.6m %R' | head -n 15
fi

section "GPUS"
if have nvidia-smi; then
    t nvidia-smi --query-gpu=index,name,memory.used,memory.total,utilization.gpu --format=csv,noheader \
        || echo "nvidia-smi present but no GPU visible"
    echo "CUDA_VISIBLE_DEVICES=${CUDA_VISIBLE_DEVICES:-unset}"
else
    echo "no nvidia-smi (CPU node)"
fi

section "PARTITIONS"
if have sinfo; then
    t sinfo -s -o '%.14P %.5a %.10l %.16F %G' | head -n 25
    echo "(limit = max walltime; NODES = allocated/idle/other/total)"
fi
have sacctmgr && { echo "-- your associations:"; T=10 t sacctmgr -nP show assoc user="${ME}" format=account,partition,qos | head -n 15; }

section "STORAGE"
for d in "$HOME" "/work/${ME}" "/scratch/${ME}" "${TMPDIR:-/tmp}"; do
    [[ -d "$d" ]] || continue
    fs="$(stat -f -c %T "$d" 2>/dev/null)"
    printf '%-28s fs=%-10s %s\n' "$d" "${fs:-?}" "$(df -h "$d" 2>/dev/null | awk 'NR==2{print $2" size, "$4" free, "$5" used"}')"
done
echo "-- quotas (whichever tool exists):"
have quota      && t quota -s 2>/dev/null | tail -n +1 | head -n 10
have lfs        && [[ -d "/work/${ME}" ]] && t lfs quota -h -u "${ME}" "/work" | head -n 6
have mmlsquota  && t mmlsquota -u "${ME}" --block-size auto | head -n 10
have beegfs-ctl && t beegfs-ctl --getquota --uid "${ME}" | head -n 6
for d in "$HOME" "/work/${ME}"; do
    u="$(df --output=pcent "$d" 2>/dev/null | tail -1 | tr -dc 0-9)"
    [[ -n "$u" && "$u" -ge 85 ]] && warn "$d filesystem is ${u}% full"
done

section "MODULES"
if type module >/dev/null 2>&1; then
    echo "loaded: $(module -t list 2>&1 | grep -v '^Currently' | tr '\n' ' ')"
    for m in cellranger snakemake anaconda miniconda conda cuda ollama R; do
        hit="$(module -t avail "$m" 2>&1 | grep -iv 'avail\|^$\|^/' | head -n 3 | tr '\n' ' ')"
        [[ -n "$hit" ]] && echo "avail $m: $hit"
    done
else
    echo "no module command"
fi

section "CONDA"
if have conda; then
    echo "conda:     $(conda --version 2>&1)   base: $(conda info --base 2>/dev/null)"
    have mamba && echo "mamba:     $(mamba --version 2>&1 | head -n1)"
    echo "active:    ${CONDA_DEFAULT_ENV:-none}"
    echo "channels:  $(conda config --show channels 2>/dev/null | grep -- '-' | tr -d ' -' | tr '\n' ' ')"
    echo "priority:  $(conda config --show channel_priority 2>/dev/null | awk '{print $2}')"
    echo "pkgs_dirs: $(conda config --show pkgs_dirs 2>/dev/null | grep -- '-' | head -n1 | tr -d ' -')"
    echo "-- envs:"
    conda env list 2>/dev/null | grep -v '^#' | grep -v '^$' | head -n 30
    conda config --show channels 2>/dev/null | grep -q defaults && \
        conda config --show channels 2>/dev/null | grep -q conda-forge && \
        warn "channels mix 'defaults' and 'conda-forge' — a common cause of slow/broken solves"
else
    echo "conda not on PATH (try: module load anaconda, or source <base>/etc/profile.d/conda.sh)"
fi

section "TOOLS ON PATH"
for c in python3 snakemake cellranger kraken2 samtools fasterq-dump prefetch git gh node kilo ollama R; do
    if have "$c"; then
        v="$("$c" --version 2>&1 | grep -v '^Picked up' | head -n1)"
        printf '%-12s %-60s %s\n' "$c" "${v:0:60}" "$(command -v "$c")"
    fi
done
have snakemake && { sv="$(snakemake --version 2>/dev/null)"; [[ "${sv%%.*}" -ge 8 ]] 2>/dev/null && \
    echo "note: snakemake ${sv} — v8+ removed --cluster and the snakemake.snakemake() Python API"; }

section "PITFALLS"
ls -d "$HOME"/.local/lib/python3* >/dev/null 2>&1 && \
    warn "pip --user packages in ~/.local/lib — they leak into EVERY conda env ($(ls -d "$HOME"/.local/lib/python3* | tr '\n' ' '))"
[[ -n "${PYTHONPATH:-}" ]] && warn "PYTHONPATH is set (${PYTHONPATH}) — can shadow env packages"
[[ -f "$HOME/.ncbi/user-settings.mkfg" ]] && echo "sra-tools config: $(grep -E 'cache_amount|/repository/user/main/public/root' "$HOME/.ncbi/user-settings.mkfg" 2>/dev/null | tr '\n' ' ')"
[[ -d "$HOME/.snakemake" ]] && echo "~/.snakemake exists: $(du -sh "$HOME/.snakemake" 2>/dev/null | cut -f1)"
du -sh "$(conda info --base 2>/dev/null)/pkgs" 2>/dev/null | awk '{print "conda pkgs cache: "$1"  (conda clean -a frees it; ask first)"}'

section "GIT"
echo "user:      $(git config --global user.name 2>/dev/null) <$(git config --global user.email 2>/dev/null | sed 's/@.*/@.../')>"
ls "$HOME"/.ssh/id_* >/dev/null 2>&1 && echo "ssh keys:  $(ls "$HOME"/.ssh/id_*.pub 2>/dev/null | xargs -n1 basename | tr '\n' ' ')" || echo "ssh keys:  none"
have gh && echo "gh:        $(gh auth status 2>&1 | grep -o 'Logged in to [^ ]* account [^ ]*' | head -n1)"

section "DONE"
echo "Read-only survey complete. Save durable facts with brain_save (category cluster/tool)."
