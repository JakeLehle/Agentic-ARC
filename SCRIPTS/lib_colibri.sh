#!/bin/bash
# =============================================================================
# lib_colibri.sh — shared helpers for the colibri inference backend
#
# Sourced by install_colibri.sh and start_ai_session.sh, after lib_config.sh.
#
# Layout under colibri_dir (default /work/$USER/apps/colibri), shared storage:
#   src-cache/colibri/<sha>/   pinned source, fetched once (lib_third_party.sh)
#   <sha7>-sm70/, <sha7>-sm80/ one build tree per GPU architecture: V100 SASS
#                              and A100 SASS differ, so a build is per arch
#   home-sm70/, home-sm80/     COLI_SETUP_HOME per arch: setup.json (model,
#                              context, launcher args), logs, server state
#   cuda-home-12/              standard-layout view of the conda CUDA packages
#                              (colibri's Makefile expects $CUDA_HOME/{bin,lib64})
# Models are shared by every arch: colibri_models_dir (/work/$USER/colibri-models).
# =============================================================================

col_init() {   # col_init <script_dir> — read config, set COL_* variables
    COL_REPO="$(dirname "$1")"
    COL_DIR="$(aa_cfg colibri_dir "/work/${AA_USER}/apps/colibri")"
    COL_MODELS="$(aa_cfg colibri_models_dir "/work/${AA_USER}/colibri-models")"
    COL_MODEL="$(aa_cfg colibri_model qwen38-flash-next-iq2xs)"
    COL_CTX="$(aa_cfg colibri_ctx 0)"
    COL_SLOTS="$(aa_cfg colibri_kv_slots 1)"
    COL_ENV="$(aa_cfg colibri_conda_env colibri)"
    COL_MODULE="$(aa_cfg colibri_cuda_module '')"
    COL_TIMEOUT="$(aa_cfg colibri_startup_timeout 900)"
}

col_arch() {   # print sm_70 / sm_80 ... for this node's first GPU, or nothing
    local cc
    cc="$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null | head -n1 | tr -d ' ')"
    [[ "${cc}" =~ ^[0-9]+\.[0-9]+$ ]] || return 1
    printf 'sm_%s' "${cc/./}"
}

col_paths() {  # col_paths <sha> <arch> — set COL_TREE and COL_HOME
    COL_TREE="${COL_DIR}/${1:0:7}-${2/_/}"
    COL_HOME="${COL_DIR}/home-${2/_/}"
}

col_env_prefix() {  # print the prefix of the colibri conda env, if it exists
    command -v conda &>/dev/null || return 1
    conda env list 2>/dev/null | awk -v e="${COL_ENV}" '$1 == e {print $NF; exit}'
}

col_python() {  # the env's python (colibri needs 3.10+), else a usable system one
    local prefix p
    prefix="$(col_env_prefix)"
    for p in "${prefix:+${prefix}/bin/python3}" python3.12 python3.11 python3.10 python3; do
        [[ -n "${p}" ]] || continue
        p="$(command -v "${p}" 2>/dev/null)" || continue
        "${p}" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null && { printf '%s' "${p}"; return 0; }
    done
    return 1
}

col_coli() {    # col_coli <args...> — run the launcher of the current tree and home
    COLI_SETUP_HOME="${COL_HOME}" COLI_KV_SLOTS="${COL_SLOTS}" \
        "${COL_PY}" "${COL_TREE}/c/coli" "$@"
}

col_status_field() {  # col_status_field <python expr on the status dict r>
    col_coli status --json 2>/dev/null | "${COL_PY}" -c '
import json, sys
try:
    r = json.load(sys.stdin)
except ValueError:
    sys.exit(1)
s = r.get("server") or {}
v = eval(sys.argv[1], {"r": r, "s": s})
print("" if v is None else v)' "$1" 2>/dev/null
}

# ---- session control (start_ai_session.sh) ------------------------------------

col_select() {  # col_select — pick the tree/home for this node; sets COL_SHA COL_ARCH COL_PY
    local arch
    COL_SHA="$(awk '$1 == "colibri" {print $3; exit}' "${COL_REPO}/KILO/third_party.lock")"
    arch="$(col_arch)" || { bad "no GPU visible: colibri needs a GPU node"; return 1; }
    COL_ARCH="${arch}"
    col_paths "${COL_SHA}" "${arch}"
    if [[ ! -x "${COL_TREE}/c/coli" || ! -f "${COL_HOME}/setup.json" ]]; then
        bad "colibri is not installed for ${arch} (expected ${COL_TREE})"
        warn "install it on this partition: ${COL_REPO}/SCRIPTS/install_colibri.sh"
        return 1
    fi
    COL_PY="$(col_python)" || { bad "no Python 3.10+ for colibri (create the '${COL_ENV}' env)"; return 1; }
    # the build's rpath points at the CUDA it was built with; keep it on PATH too
    [[ -d "${COL_DIR}/cuda-home-12/bin" ]] && PATH="${COL_DIR}/cuda-home-12/bin:${PATH}"
    return 0
}

col_report() {  # one block of status lines; returns 0 if the server is ready
    local state model url tps ctx
    state="$(col_status_field 's.get("state")')"
    model="$(col_status_field 's.get("model_id") or (r.get("setup") or {}).get("model")')"
    url="$(col_status_field '(s.get("urls") or {}).get("openai_base_url")')"
    printf '  colibri:   %s (%s, %s)\n' "${COL_TREE##*/}" "${COL_ARCH}" "${model:-no model}"
    if [[ "${state}" == ready ]]; then
        ctx="$(curl -s --max-time 5 "${url}/models" 2>/dev/null | "${COL_PY}" -c '
import json, sys
try: print(json.load(sys.stdin)["data"][0].get("context_length", "?"))
except Exception: print("?")' 2>/dev/null)"
        tps="$(col_status_field 's.get("tokens_per_second")')"
        ok "serving ${model} at ${url}  (context ${ctx:-?}, ${COL_SLOTS} slot(s)${tps:+, last ${tps} tok/s})"
        COL_MODEL_ID="${model}"; COL_URL="${url}"
        return 0
    fi
    warn "server state: ${state:-not running}"
    return 1
}

col_start() {   # start in the background and wait until it answers
    col_report >/dev/null 2>&1 && { col_report; return 0; }
    printf '  starting colibri (logs: COLI_SETUP_HOME=%s %s %s/c/coli logs -n 50)\n' "${COL_HOME}" "${COL_PY##*/}" "${COL_TREE}"
    col_coli start --background --no-browser --no-ui >/dev/null 2>&1 || true
    local waited=0
    printf '  loading '
    while (( waited < COL_TIMEOUT )); do
        [[ "$(col_status_field 's.get("state")')" == ready ]] && break
        sleep 5; waited=$((waited + 5)); printf '.'
    done
    printf '\n'
    col_report || { bad "colibri did not become ready in ${COL_TIMEOUT}s"; col_coli logs -n 20 2>/dev/null | sed 's/^/      /'; return 1; }
}

col_stop() {
    col_coli stop >/dev/null 2>&1 && ok "stopped colibri" || printf '  colibri: not running\n'
}

col_check_kilo() {  # warn when kilo.jsonc has no provider entry for the served model
    local cfg_dir="$1"
    [[ -n "${COL_MODEL_ID:-}" ]] || return 0
    if ! grep -qs "\"${COL_MODEL_ID}\"" "${cfg_dir}"/kilo.json* 2>/dev/null; then
        warn "kilo.jsonc has no entry for colibri model '${COL_MODEL_ID}': Kilo can't select it yet"
        warn "add it under provider.colibri.models (see KILO/kilo.example.jsonc), then restart Kilo"
    fi
}
