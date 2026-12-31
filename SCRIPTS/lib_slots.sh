#!/bin/bash
# =============================================================================
# lib_slots.sh — how many projects run at once on this node, and with which model
#
# Sourced by start_ai_session.sh after lib_config.sh. Sets:
#   SLOTS       chats served at the same time, each with its own context window
#   PRELOAD     models to load at startup ("auto" already resolved)
#   KILO_MODEL  the model new Kilo sessions on this node should default to, or ''
#
# A slot is one context window in GPU memory. Slots never share or shrink each
# other's window; they do share the cards' speed. A chat beyond the last slot
# waits its turn.
# =============================================================================

# Total memory of the visible GPUs in GiB, 0 when unknown.
slots_gpu_gib() {
    nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null \
        | awk '$1 ~ /^[0-9]+$/ { s += $1 } END { print int(s / 1024) }'
}

# A variable from the environment of the running Ollama server ('' if none).
slots_running() {
    local pid
    for pid in $(pgrep -u "$(id -u)" -x ollama 2>/dev/null); do
        tr '\0' '\n' < "/proc/${pid}/environ" 2>/dev/null | sed -n "s/^$1=//p"
    done | head -1
}

# auto: the window follows the node and the slots. The node's GPU memory sets how much
# context fits in total, and the slots share it: auto_total_context in config.yaml, else
#   100 GiB or more (gpu4v100)  1M     1 slot 1M,   2 slots 512K, 3-4 slots 256K, 5-8 128K
#    50 GiB or more (gpu2v100)  512K   1 slot 512K, 2 slots 256K, 3-4 slots 128K
# Rounded down to a power of two, never under 128K. Measured for Qwen4: 34 GiB for one
# 256K slot on gpu2v100, 45 for one and 59 for two on gpu4v100; 1M in one slot runs on
# gpu4v100. Each 256K holds 7.5 GiB of cache, and every card needs working memory that
# grows with the window. On a smaller or unknown card, or for another model without
# auto_total_context, it is auto_model as it stands.
#
# The sizes are variants of auto_model (qwen4-256k -> qwen4-512k); one that is not in
# model_variants is added to the list here, and start_ai_session.sh creates it.
SLOTS_MIN_WINDOW=131072
slots_size_name() {   # 524288 -> 512k, 1048576 -> 1m
    if (( $1 % 1048576 == 0 )); then printf '%sm' "$(( $1 / 1048576 ))"; else printf '%sk' "$(( $1 / 1024 ))"; fi
}

# Adds NAME to the variants if it is another size of auto_model.
slots_add_variant() {
    local want="$1" auto spec name base n
    auto="$(aa_cfg auto_model qwen4-256k)"
    [[ "${want}" =~ ^(.+)-([1-9][0-9]*)([km])$ && "${auto}" == "${BASH_REMATCH[1]}"-* ]] || return 0
    n=$(( BASH_REMATCH[2] * 1024 )); [[ "${BASH_REMATCH[3]}" == m ]] && n=$(( n * 1024 ))
    for spec in "${CFG_MODEL_VARIANTS_LIST[@]:-}"; do
        read -r name _ <<< "${spec}"; [[ "${name}" == "${want}" ]] && return 0
    done
    for spec in "${CFG_MODEL_VARIANTS_LIST[@]:-}"; do
        read -r name base _ <<< "${spec}"
        [[ "${name}" == "${auto}" ]] && { CFG_MODEL_VARIANTS_LIST+=("${want} ${base} ${n}"); return 0; }
    done
}

# The context size of a variant, or nothing.
slots_context() {
    local spec name ctx
    for spec in "${CFG_MODEL_VARIANTS_LIST[@]:-}"; do
        read -r name _ ctx _ <<< "${spec}"
        [[ "${name}" == "$1" && "${ctx}" =~ ^[1-9][0-9]*$ ]] && { printf '%s' "${ctx}"; return; }
    done
}

# Sets AUTO_MODEL for <slots> on <GiB>.
slots_auto_model() {
    local slots="$1" gib="$2" total window=1
    AUTO_MODEL="$(aa_cfg auto_model qwen4-256k)"
    total="$(aa_cfg auto_total_context '')"
    if [[ ! "${total}" =~ ^[1-9][0-9]{4,8}$ ]]; then
        [[ "${AUTO_MODEL}" == qwen4-* ]] || return      # the sizes below are Qwen4's
        if   (( gib >= 100 )); then total=1048576
        elif (( gib >= 50 ));  then total=524288
        else return; fi
    fi
    # Only names like qwen4-256k tell which sizes belong together.
    [[ "${AUTO_MODEL}" =~ -[1-9][0-9]*[km]$ && -n "$(slots_context "${AUTO_MODEL}")" ]] || return
    while (( window * 2 * slots <= total && window < 1048576 )); do window=$(( window * 2 )); done
    if (( window < SLOTS_MIN_WINDOW )); then
        window="${SLOTS_MIN_WINDOW}"
        warn "${slots} slots are more than this node has room for; try fewer"
    fi
    AUTO_MODEL="${AUTO_MODEL%-*}-$(slots_size_name "${window}")"
}

# System RAM (MiB) for prompts that are not in a slot right now. When a reviewer
# or a second chat takes a slot, the prompt that was there is kept here and comes
# back without being read again; one that is larger than the limit is dropped.
# A long 1M chat needs up to about 22 GiB. Default: 32 GiB, but at most a quarter
# of the RAM this job may use, and never under llama-server's own 8 GiB.
slots_cache_mib() {
    local mib lim dir
    mib="$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo 2>/dev/null)"
    mib="${mib:-0}"
    lim="${SLURM_MEM_PER_NODE:-0}"
    [[ "${lim}" =~ ^[1-9][0-9]*$ && "${lim}" -lt "${mib}" ]] && mib="${lim}"
    # The limit SLURM enforces on the job: the smallest one from here upwards
    # (memory.limit_in_bytes in cgroup v1, memory.max in v2).
    dir="$(sed -n 's/^[0-9]*:memory:/\/memory/p; s/^0::/\//p' /proc/self/cgroup 2>/dev/null | head -1)"
    while [[ -n "${dir}" && "${dir}" != / ]]; do
        for lim in "/sys/fs/cgroup${dir}"/memory.limit_in_bytes "/sys/fs/cgroup${dir}"/memory.max; do
            lim="$(cat "${lim}" 2>/dev/null)"
            [[ "${lim}" =~ ^[0-9]{1,18}$ ]] || continue
            lim=$(( lim / 1048576 ))
            [[ "${lim}" -gt 0 && "${lim}" -lt "${mib}" ]] && mib="${lim}"
        done
        dir="${dir%/*}"
    done
    mib=$(( mib / 4 ))
    [[ "${mib}" -gt 32768 ]] && mib=32768
    [[ "${mib}" -lt 8192 ]] && mib=8192
    printf '%s' "${mib}"
}

# slots_resolve <--slots value or ''> <model from the command line or ''>
# Slots: --slots, else what the running server has, else slots: in config.yaml
# (or ollama_env_num_parallel in an older one), else 1. $OLLAMA_NUM_PARALLEL is
# ignored: terminals inside VS Code inherit the value of an earlier start.
slots_resolve() {
    local want="$1" model="$2" m running='' running_model='' resolved=() from_auto=false
    if aa_ollama_serving; then
        running="$(slots_running OLLAMA_NUM_PARALLEL)"
        running_model="$(slots_running AGENTIC_ARC_MODEL)"
    fi
    SLOTS_RUNNING="${running}"
    SLOTS="${want:-${running:-$(aa_cfg slots "$(aa_cfg ollama_env_num_parallel 1)")}}"
    if [[ ! "${SLOTS}" =~ ^[1-9][0-9]?$ ]]; then
        bad "slots must be a whole number from 1 to 99, not '${SLOTS}'"
        return 1
    fi
    GPU_GIB="$(slots_gpu_gib)"

    if [[ -n "${model}" ]]; then
        PRELOAD=("${model}")
    elif [[ -n "${running_model}" ]]; then
        PRELOAD=("${running_model}")            # a plain re-run changes nothing
    elif [[ -v CFG_PRELOAD_MODELS_LIST[@] && ${#CFG_PRELOAD_MODELS_LIST[@]} -gt 0 ]]; then
        PRELOAD=("${CFG_PRELOAD_MODELS_LIST[@]}")
    else
        PRELOAD=("$(aa_cfg default_model auto)")
    fi
    for m in "${PRELOAD[@]}"; do
        if [[ "${m}" == auto ]]; then
            slots_auto_model "${SLOTS}" "${GPU_GIB}"
            m="${AUTO_MODEL}"
            from_auto=true
        fi
        slots_add_variant "${m}"
        resolved+=("${m}")
    done
    PRELOAD=("${resolved[@]}")

    # With a hand-written preload_models list, kilo.jsonc keeps the say.
    KILO_MODEL=''
    if [[ "${from_auto}" == true || -n "${model}" || -n "${running_model}" ]]; then
        KILO_MODEL="${PRELOAD[0]}"
        [[ "${KILO_MODEL}" =~ ^[A-Za-z0-9._:/-]+$ ]] || { bad "not a model name: ${KILO_MODEL}"; return 1; }
    fi

    # Hand both to Ollama through the usual ollama_env_* / llama_arg_* route.
    unset OLLAMA_NUM_PARALLEL
    CFG_OLLAMA_ENV_NUM_PARALLEL="${SLOTS}"
    [[ -n "${CFG_LLAMA_ARG_CACHE_RAM:-}" ]] || CFG_LLAMA_ARG_CACHE_RAM="$(slots_cache_mib)"
}

# True if Kilo can use this model: listed in kilo.jsonc, or another size of auto_model,
# whose entry is then the pattern for it.
slots_kilo_ready() {
    local auto; auto="$(aa_cfg auto_model qwen4-256k)"
    slots_kilo_has "$1" "$2" && return 0
    [[ "${1%-*}" == "${auto%-*}" && -n "$(slots_context "$1")" ]] && slots_kilo_has "${auto}" "$2"
}

# True if kilo.jsonc offers this Ollama model (commented-out lines don't count).
slots_kilo_has() {
    local f
    for f in "$2"/kilo.jsonc "$2"/kilo.json "$2"/opencode.jsonc "$2"/opencode.json; do
        [[ -r "${f}" ]] || continue
        grep -qE "\"${1//./\\.}\"[[:space:]]*:" <<< "$(grep -v '^[[:space:]]*//' "${f}")" && return 0
    done
    return 1
}

# Kilo's settings for this node, as JSON on one line (KILO_CONFIG_CONTENT):
#   - the default model is the one loaded here;
#   - Kilo waits up to an hour for the first word. Its own limit is 5 minutes, after
#     which it drops the request and shows "Considering" without an error. Reading a
#     long chat, or waiting for a slot, can take longer than that;
#   - every other Ollama model in kilo.jsonc runs on the loaded one. A chat or helper
#     that asks for another one would make Ollama load it, and two of them can throw
#     each other's model out at every turn. Kilo also remembers the model last picked
#     for an agent (~/.local/state/kilo/model.json), above any setting of ours.
#     Models named in preload_models are left alone, unless they are another context
#     size of the loaded one: Ollama keeps only one of those in memory.
# A size that kilo.jsonc does not list is described after auto_model's entry.
# slots_kilo_config <Kilo config dir>
SLOTS_KILO_TIMEOUT_MS=3600000
slots_kilo_config() {
    local dir="$1" spec name base my_base='' m keep=() out=''
    for spec in "${CFG_MODEL_VARIANTS_LIST[@]:-}"; do
        read -r name base _ <<< "${spec}"
        [[ "${name}" == "${KILO_MODEL}" ]] && my_base="${base}"
    done
    for m in "${CFG_PRELOAD_MODELS_LIST[@]:-}"; do
        [[ -n "${m}" && "${m}" != auto ]] || continue
        for spec in "${CFG_MODEL_VARIANTS_LIST[@]:-}"; do
            read -r name base _ <<< "${spec}"
            [[ "${name}" == "${m}" && -n "${my_base}" && "${base}" == "${my_base}" ]] && continue 2
        done
        keep+=(--keep "${m}")
    done
    out="$(python3 "${SCRIPT_DIR}/kilo_models.py" --config-dir "${dir}" --node "${KILO_MODEL}" \
        --timeout "${SLOTS_KILO_TIMEOUT_MS}" "${keep[@]}" \
        --like "$(aa_cfg auto_model qwen4-256k)" --context "$(slots_context "${KILO_MODEL}")" 2>/dev/null)"
    [[ "${out}" == '{"model":'*'}' ]] || out="$(printf \
        '{"model":"ollama/%s","small_model":"ollama/%s","provider":{"ollama":{"options":{"timeout":%s}}}}' \
        "${KILO_MODEL}" "${KILO_MODEL}" "${SLOTS_KILO_TIMEOUT_MS}")"
    printf '%s' "${out}"
}
