#!/bin/bash
# =============================================================================
# install_colibri.sh — build colibri for this node's GPU and set up a model
#
# Run on a GPU node of the partition you will use (the build is per GPU
# architecture: V100 = sm_70, A100 = sm_80). Idempotent: re-running reuses the
# env, the source, the build and any finished download.
#
#   install_colibri.sh                 env + pinned source + build + download + configure
#   install_colibri.sh --background    the same, detached (downloads take hours); log in
#                                      <colibri_dir>/home-smXX/install-<date>.log
#   install_colibri.sh --list          which models fit this node (colibri's own estimate)
#   install_colibri.sh --check         report what is installed, change nothing
#   install_colibri.sh --model ID --ctx N   override colibri_model / colibri_ctx
#
# Settings come from the "Inference backend" section of ../config.yaml. The
# source is pinned in ../KILO/third_party.lock (release v2.4.0); colibri's
# own setup does the build, the download (resumable) and the run configuration.
# Switch Kilo to it with inference_backend: colibri, then start_ai_session.sh.
# =============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=lib_config.sh
source "${SCRIPT_DIR}/lib_config.sh" || { echo "cannot source lib_config.sh" >&2; exit 1; }
# shellcheck source=lib_third_party.sh
source "${SCRIPT_DIR}/lib_third_party.sh" || { echo "cannot source lib_third_party.sh" >&2; exit 1; }
# shellcheck source=lib_colibri.sh
source "${SCRIPT_DIR}/lib_colibri.sh" || { echo "cannot source lib_colibri.sh" >&2; exit 1; }

MODE=install; BACKGROUND=false; MODEL_OVR=''; CTX_OVR=''
while [[ $# -gt 0 ]]; do
    case "$1" in
        --list)       MODE=list ;;
        --check)      MODE=check ;;
        --background) BACKGROUND=true ;;
        --model)      MODEL_OVR="$2"; shift ;;
        --ctx)        CTX_OVR="$2"; shift ;;
        -h|--help)    sed -n '3,21p' "$0"; exit 0 ;;
        *)            echo "unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

aa_init "${SCRIPT_DIR}" || exit 1
col_init "${SCRIPT_DIR}"
[[ -n "${MODEL_OVR}" ]] && COL_MODEL="${MODEL_OVR}"
[[ -n "${CTX_OVR}" ]] && COL_CTX="${CTX_OVR}"
tp_init "${REPO_DIR}" || exit 1
TP_CACHE="${COL_DIR}/src-cache"          # 65 MB of source: /work, not home
tp_load colibri || exit 1
SHA="${TP_COMMIT}"

say "colibri ${SHA:0:12} (${TP_LICENCE})"
printf '  dir:     %s\n  models:  %s\n  model:   %s   context: %s   slots: %s\n' \
    "${COL_DIR}" "${COL_MODELS}" "${COL_MODEL}" "$([[ "${COL_CTX}" == 0 ]] && echo auto || echo "${COL_CTX}")" "${COL_SLOTS}"

ARCH="$(col_arch)"
if [[ -z "${ARCH}" ]]; then
    bad "no GPU visible on $(hostname): run this on a GPU node of the partition you will use"
    exit 1
fi
col_paths "${SHA}" "${ARCH}"
printf '  gpu:     %s (%s)\n' "$(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2>/dev/null | head -n1)" "${ARCH}"

# ---- conda env -------------------------------------------------------------------
activate_env() {
    local base
    base="$(conda info --base 2>/dev/null)" || { bad "conda not found"; return 1; }
    set +u; source "${base}/etc/profile.d/conda.sh"; conda activate "${COL_ENV}"; local rc=$?; set -u
    return "${rc}"
}
say "Environment '${COL_ENV}'"
PREFIX="$(col_env_prefix)"
if [[ -z "${PREFIX}" ]]; then
    if [[ "${MODE}" == check ]]; then warn "missing (conda env create -f ${REPO_DIR}/ENV/colibri.yml)"
    else
        printf '  creating it from ENV/colibri.yml (a few minutes)\n'
        conda env create -q -f "${REPO_DIR}/ENV/colibri.yml" -n "${COL_ENV}" || { bad "env creation failed"; exit 1; }
        PREFIX="$(col_env_prefix)"
    fi
fi
[[ -n "${PREFIX}" ]] && ok "${PREFIX}"

# ---- CUDA toolchain ----------------------------------------------------------------
# colibri's Makefile wants $CUDA_HOME/bin/nvcc and $CUDA_HOME/lib64. A module gives
# that layout; conda's CUDA packages keep headers and libraries under
# targets/x86_64-linux, so a small directory of symlinks provides the layout.
setup_cuda() {
    if [[ -n "${COL_MODULE}" ]]; then
        type module &>/dev/null || { for f in /etc/profile.d/lmod.sh /etc/profile.d/modules.sh; do [[ -r "$f" ]] && { set +u; source "$f"; set -u; }; done; }
        module load "${COL_MODULE}" || { bad "module load ${COL_MODULE} failed"; return 1; }
        CUDA_HOME="${CUDA_HOME:-$(dirname "$(dirname "$(command -v nvcc)")")}"
    else
        local shim="${COL_DIR}/cuda-home-12" t="${CONDA_PREFIX}/targets/x86_64-linux"
        [[ -x "${CONDA_PREFIX}/bin/nvcc" ]] || { bad "no nvcc in ${CONDA_PREFIX}"; return 1; }
        mkdir -p "${shim}"
        ln -sfn "${CONDA_PREFIX}/bin" "${shim}/bin"
        if [[ -d "${t}" ]]; then ln -sfn "${t}/include" "${shim}/include"; ln -sfn "${t}/lib" "${shim}/lib64"
        else ln -sfn "${CONDA_PREFIX}/include" "${shim}/include"; ln -sfn "${CONDA_PREFIX}/lib" "${shim}/lib64"; fi
        CUDA_HOME="${shim}"
    fi
    export CUDA_HOME PATH="${CUDA_HOME}/bin:${PATH}"
    local v
    v="$(nvcc --version 2>/dev/null | sed -n 's/.*release \([0-9.]*\).*/\1/p')"
    [[ -n "${v}" ]] || { bad "nvcc does not run"; return 1; }
    if [[ "${ARCH}" == sm_70 && "${v%%.*}" -ge 13 ]]; then
        bad "CUDA ${v} cannot build for V100 (sm_70): use a CUDA 12.x toolkit"; return 1
    fi
    ok "CUDA ${v}  (CUDA_HOME=${CUDA_HOME})"
}

if [[ -n "${PREFIX}" ]]; then
    activate_env || { bad "cannot activate ${COL_ENV}"; exit 1; }
    say "CUDA toolchain"
    setup_cuda || [[ "${MODE}" == check ]] || exit 1
fi
COL_PY="$(col_python)" || { bad "no Python 3.10+ found"; exit 1; }

# ---- source tree for this architecture ------------------------------------------------
say "Source (pinned in KILO/third_party.lock)"
if [[ -x "${COL_TREE}/c/coli" ]]; then ok "${COL_TREE}"
elif [[ "${MODE}" == check ]]; then warn "no build tree for ${ARCH} yet (${COL_TREE})"
else
    tp_fetch colibri || exit 1
    cp -a "${TP_DIR}" "${COL_TREE}" || { bad "cannot create ${COL_TREE}"; exit 1; }
    ok "${COL_TREE}  (from ${TP_DIR})"
fi
mkdir -p "${COL_HOME}" 2>/dev/null

if [[ "${MODE}" == check ]]; then
    say "Setup for ${ARCH}"
    if [[ -x "${COL_TREE}/c/coli" ]]; then col_coli status 2>&1 | sed 's/^/  /'; else printf '  not installed\n'; fi
    for d in "${COL_DIR}"/*-sm*; do [[ -d "${d}" ]] && printf '  build tree: %s\n' "${d##*/}"; done
    exit 0
fi

if [[ "${MODE}" == list ]]; then
    say "Models against this node (colibri's estimate)"
    col_coli setup --list --dir "${COL_MODELS}"
    exit $?
fi

# ---- build + download + configure -----------------------------------------------------
# CUDA_ARCH pins the build to this node's GPU (the Makefile default, "native",
# would do the same here; explicit keeps the tree's name and contents in step).
export CUDA_ARCH="${ARCH}"
mkdir -p "${COL_MODELS}"
SETUP_ARGS=(setup --yes --no-start --backend cuda --model "${COL_MODEL}" --dir "${COL_MODELS}")
[[ "${COL_CTX}" != 0 ]] && SETUP_ARGS+=(--ctx "${COL_CTX}")

say "Build, download and configure (${COL_MODEL})"
printf '  runs: COLI_SETUP_HOME=%s %s c/coli %s\n' "${COL_HOME}" "${COL_PY##*/}" "${SETUP_ARGS[*]}"
cd "${COL_TREE}" || exit 1
if [[ "${BACKGROUND}" == true ]]; then
    log="${COL_HOME}/install-$(date +%Y%m%d-%H%M%S).log"
    COLI_SETUP_HOME="${COL_HOME}" nohup "${COL_PY}" c/coli "${SETUP_ARGS[@]}" > "${log}" 2>&1 &
    ok "running in the background (pid $!)"
    printf '  follow: tail -f %s\n  status: %s --check\n' "${log}" "$0"
    exit 0
fi
COLI_SETUP_HOME="${COL_HOME}" "${COL_PY}" c/coli "${SETUP_ARGS[@]}" || {
    bad "colibri setup failed: COLI_SETUP_HOME=${COL_HOME} ${COL_PY} ${COL_TREE}/c/coli logs --install"
    exit 1
}

say "Done"
cat << EOF
  colibri for ${ARCH} is configured with ${COL_MODEL}.

  To use it from Kilo:
    1. config.yaml:  inference_backend: colibri
    2. start_ai_session.sh  (starts colibri instead of Ollama, prints the model id
       and the context it serves)
    3. add that model under provider.colibri.models in ~/.config/kilo/kilo.jsonc
       (KILO/kilo.example.jsonc has the block), with limit.context equal to the
       served context, and point "model" / "small_model" at colibri/<model id>

  Back to Ollama at any time: inference_backend: ollama
EOF
