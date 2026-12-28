#!/bin/bash
# =============================================================================
# start_ai_session.sh — bring up Ollama + Kilo inside an allocated GPU session
#
# Run this first thing in every new virtual desktop session on a GPU node, or
# install it as a desktop autostart entry so it runs on its own.
# Idempotent: anything already running is left alone.
#
#   start_ai_session.sh                      Ollama + kilo remote + VS Code
#   start_ai_session.sh qwen3.8-128k         preload only this model
#   start_ai_session.sh --headless           Ollama + kilo remote, no editor
#   start_ai_session.sh --no-code            no VS Code
#   start_ai_session.sh --no-remote          no kilo remote
#   start_ai_session.sh --status             report and exit
#   start_ai_session.sh --stop               stop kilo remote and Ollama
#   start_ai_session.sh --install-autostart  run automatically on GPU desktops
#   start_ai_session.sh --remove-autostart   undo the above
#
# inference_backend in config.yaml picks the model server: ollama (default) or
# colibri (SCRIPTS/install_colibri.sh first). --stop stops either.
#
# All settings come from ../config.yaml. Any OLLAMA_* variable already set in
# the environment overrides the config, so one-off changes work:
#   OLLAMA_KEEP_ALIVE=5m start_ai_session.sh
# =============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="${SCRIPT_DIR}/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib_config.sh
source "${SCRIPT_DIR}/lib_config.sh" || { echo "cannot source lib_config.sh" >&2; exit 1; }
# shellcheck source=lib_colibri.sh
source "${SCRIPT_DIR}/lib_colibri.sh" || { echo "cannot source lib_colibri.sh" >&2; exit 1; }

aa_init "${SCRIPT_DIR}" || exit 1

# Which server answers Kilo: ollama (the default) or colibri. One per node: both
# would compete for the same GPU memory. Switch back any time in config.yaml.
BACKEND="$(aa_cfg inference_backend ollama)"
case "${BACKEND}" in
    ollama|colibri) ;;
    *) bad "inference_backend must be ollama or colibri, not '${BACKEND}'"; exit 1 ;;
esac

MODEL_OVERRIDE=''
LAUNCH_CODE=true
aa_is_true "$(aa_cfg launch_vscode true)" || LAUNCH_CODE=false
LAUNCH_REMOTE=true
aa_is_true "$(aa_cfg kilo_remote true)" || LAUNCH_REMOTE=false
MODE=start        # start | status | stop | autostart | install-autostart | remove-autostart

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-code)           LAUNCH_CODE=false; shift ;;
        --no-remote)         LAUNCH_REMOTE=false; shift ;;
        --headless)          LAUNCH_CODE=false; shift ;;
        --status)            MODE=status; shift ;;
        --stop)              MODE=stop; shift ;;
        --autostart)         MODE=autostart; shift ;;
        --install-autostart) MODE=install-autostart; shift ;;
        --remove-autostart)  MODE=remove-autostart; shift ;;
        -h|--help)           sed -n '3,24p' "$0"; exit 0 ;;
        -*)                  echo "unknown option: $1" >&2; exit 2 ;;
        *)                   MODEL_OVERRIDE="$1"; shift ;;
    esac
done

# Models to load at startup: a name on the command line, else the
# preload_models list, else default_model.
if [[ -n "${MODEL_OVERRIDE}" ]]; then
    PRELOAD=("${MODEL_OVERRIDE}")
elif [[ -v CFG_PRELOAD_MODELS_LIST[@] && ${#CFG_PRELOAD_MODELS_LIST[@]} -gt 0 ]]; then
    PRELOAD=("${CFG_PRELOAD_MODELS_LIST[@]}")
else
    PRELOAD=("$(aa_cfg default_model 'qwen3-coder:latest')")
fi

PROJECT_ROOT="$(aa_cfg project_root "/work/${AA_USER}")"
VSCODE_BIN="$(aa_cfg vscode_dir "${AA_HOME}/VSCode-linux-x64")/bin/code"
OLLAMA_MODULE="$(aa_cfg ollama_module ollama)"
OLLAMA_BIN="$(aa_cfg ollama_bin '')"            # user-installed Ollama; empty = module
OLLAMA_MODELS_DIR="$(aa_cfg ollama_models_dir "/work/${AA_USER}/ollama/models")"
OLLAMA_SCREEN="$(aa_cfg screen_session ollama)"
TIMEOUT="$(aa_cfg startup_timeout 30)"
OLLAMA_URL="$(aa_ollama_url)"
CONDA_ENV="$(aa_cfg conda_env '')"
CONDA_BASE="$(aa_cfg conda_base '')"
KILO_SCREEN="$(aa_cfg kilo_screen_session kilo)"
KILO_DIR="$(aa_cfg kilo_remote_dir "/work/${AA_USER}")"
KILO_MIN_VERSION="7.4.2"     # first CLI whose remote sessions expose local models
NODE_MIN_MAJOR=18            # most MCP servers, Playwright included, need this

KILO_CFG_DIR="${KILO_CONFIG_DIR:-$(aa_cfg kilo_config_dir "${XDG_CONFIG_HOME:-${AA_HOME}/.config}/kilo")}"

# Superpowers' optional visual-companion logo ping (only if those skills are
# installed); Kilo, VS Code and kilo remote all inherit this.
export SUPERPOWERS_DISABLE_TELEMETRY=1

AUTOSTART_DIR="${AA_HOME}/.config/autostart"
AUTOSTART_FILE="${AUTOSTART_DIR}/agentic-arc.desktop"
LOG_DIR="${AA_HOME}/.agentic-arc/logs"


# =============================================================================
# helpers
# =============================================================================

# True if a screen session with exactly this name exists on this node.
# The listing is captured before grepping because `screen -ls` exits non-zero
# even when sessions exist, which under pipefail would fail a direct pipe.
# Entries marked "Dead ???" are skipped: on Arc the screen socket directory is
# shared between nodes, so another node's live session shows up here as dead.
# (Never `screen -wipe` from a script for the same reason: it would delete the
# other node's socket.)
screen_running() {
    local listing
    listing="$(screen -ls 2>/dev/null | grep -v 'Dead ???')"
    grep -qE "^[[:space:]]+[0-9]+\.${1}[[:space:]]" <<< "${listing}"
}

# Make the `module` command available. It is a shell function defined by the
# login profile, so it is missing in non-login contexts such as desktop
# autostart.
ensure_module() {
    type module &>/dev/null && return 0
    local f
    set +u
    for f in /etc/profile.d/lmod.sh /etc/profile.d/modules.sh \
             /usr/share/lmod/lmod/init/bash; do
        # shellcheck disable=SC1090
        [[ -r "${f}" ]] && source "${f}" && type module &>/dev/null && { set -u; return 0; }
    done
    set -u
    return 1
}

# Activate the configured conda environment, which provides the kilo CLI and a
# modern Node. Everything launched afterwards — VS Code, kilo remote, and the
# MCP servers they spawn — inherits this PATH.
activate_conda() {
    [[ -z "${CONDA_ENV}" ]] && return 0
    [[ "${CONDA_DEFAULT_ENV:-}" == "${CONDA_ENV}" ]] && return 0

    local base="${CONDA_BASE}" candidate
    if [[ -z "${base}" ]] && command -v conda &>/dev/null; then
        base="$(conda info --base 2>/dev/null)"
    fi
    if [[ -z "${base}" && -n "${CONDA_EXE:-}" ]]; then
        base="$(dirname "$(dirname "${CONDA_EXE}")")"
    fi
    if [[ -z "${base}" ]]; then
        for candidate in "${AA_HOME}/miniconda3" "${AA_HOME}/miniforge3" \
                         "${AA_HOME}/anaconda3" "/work/${AA_USER}/miniconda3" \
                         "/work/${AA_USER}/miniforge3" "/work/${AA_USER}/anaconda3"; do
            [[ -r "${candidate}/etc/profile.d/conda.sh" ]] && { base="${candidate}"; break; }
        done
    fi
    if [[ -z "${base}" || ! -r "${base}/etc/profile.d/conda.sh" ]]; then
        warn "cannot find conda — set conda_base in ${AA_CONFIG_FILE}"
        return 1
    fi

    # conda's activation scripts reference unset variables; relax -u around them
    set +u
    # shellcheck disable=SC1091
    source "${base}/etc/profile.d/conda.sh"
    conda activate "${CONDA_ENV}"
    local rc=$?
    set -u
    return "${rc}"
}

# 0 if version $1 >= version $2
version_ge() {
    [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" == "$2" ]]
}

has_gpu() {
    [[ -n "$(nvidia-smi -L 2>/dev/null)" ]]
}

# Report the agent kit from KILO/ (skills + brain memory server): installed or
# not, and whether the installed copy matches this checkout. After a git pull
# the repo can be ahead of what Kilo actually loads; this is where that shows.
# Paths follow install_kilo_kit.sh: environment > config.yaml > default.
report_agent_kit() {
    local kit_dir="${SCRIPT_DIR}/../KILO" skills_dir cfg_dir server py db s count
    local n_repo=0 n_ok=0 stale=()
    [[ -d "${kit_dir}/skills" ]] || return 0
    skills_dir="${KILO_SKILLS_DIR:-$(aa_cfg kilo_skills_dir "${AA_HOME}/.kilo/skills")}"
    cfg_dir="${KILO_CONFIG_DIR:-$(aa_cfg kilo_config_dir "${XDG_CONFIG_HOME:-${AA_HOME}/.config}/kilo")}"
    server="${AA_HOME}/.kilo/mcp/brain/brain_server.py"

    for s in "${kit_dir}"/skills/*/; do
        s="$(basename "${s}")"
        n_repo=$((n_repo + 1))
        if [[ -d "${skills_dir}/${s}" ]] && diff -rq "${kit_dir}/skills/${s}" "${skills_dir}/${s}" &>/dev/null; then
            n_ok=$((n_ok + 1))
        else
            stale+=("${s}")
        fi
    done

    if [[ ${n_ok} -eq 0 && ! -f "${server}" ]]; then
        warn "agent kit not installed — no skills, no long-term memory"
        warn "install once: ${SCRIPT_DIR}/install_kilo_kit.sh"
        return 0
    fi
    printf '  skills:    %s of %s current (%s)\n' "${n_ok}" "${n_repo}" "${skills_dir}"
    [[ ${#stale[@]} -gt 0 ]] && warn "missing or out of date: ${stale[*]} — re-run install_kilo_kit.sh"

    # dev-loop helpers: the planner and reviewer agents, and the plugin unless it is off
    local f want=() old=()
    for f in "${kit_dir}"/agents/*.md; do [[ -f "${f}" ]] && want+=("agents/$(basename "${f}")"); done
    aa_is_true "$(aa_cfg kilo_dev_loop true)" && want+=(plugin/dev-loop.ts)
    for f in "${want[@]}"; do cmp -s "${kit_dir}/${f}" "${cfg_dir}/${f}" || old+=("${f}"); done
    if [[ ${#old[@]} -eq 0 ]]; then
        printf '  dev loop:  planner, reviewer, reminder plugin %s\n' \
            "$(aa_is_true "$(aa_cfg kilo_dev_loop true)" && echo on || echo off)"
    else
        warn "dev loop missing or out of date: ${old[*]} — re-run install_kilo_kit.sh"
    fi

    if [[ ! -f "${server}" ]]; then
        warn "brain memory server not installed — re-run install_kilo_kit.sh"
        return 0
    fi
    cmp -s "${kit_dir}/mcp/brain/brain_server.py" "${server}" \
        || warn "installed brain server differs from this repo — re-run install_kilo_kit.sh"
    # grep -s: kilo.json, kilo.jsonc and the opencode.* names are all accepted
    if ! grep -qs 'brain_server.py' "${cfg_dir}"/kilo.json* "${cfg_dir}"/opencode.json*; then
        warn "brain is not registered in ${cfg_dir}/kilo.jsonc — re-run install_kilo_kit.sh"
        return 0
    fi
    py="${BRAIN_PYTHON:-$(aa_cfg brain_python '')}"
    [[ -x "${py}" ]] || py=/usr/bin/python3
    [[ -x "${py}" ]] || py="$(command -v python3 2>/dev/null)"
    db="${BRAIN_DB:-$(aa_cfg brain_db '')}"
    count="$(BRAIN_DB="${db}" timeout 10 "${py}" "${server}" --cli stats 2>/dev/null \
             | awk '$1 != "archived" && $2 ~ /^[0-9]+$/ { n += $2 } END { print n + 0 }')"
    printf '  memory:    %s entries in brain\n' "${count:-?}"
}


# =============================================================================
# autostart management — no allocation needed
# =============================================================================

if [[ "${MODE}" == install-autostart ]]; then
    mkdir -p "${AUTOSTART_DIR}"
    cat > "${AUTOSTART_FILE}" << EOF
[Desktop Entry]
Type=Application
Name=Agentic ARC session
Comment=Start Ollama and kilo remote when a desktop opens on a GPU node
Exec=${SCRIPT_PATH} --autostart
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
    ok "installed ${AUTOSTART_FILE}"
    printf '  Desktops on GPU nodes will now run this script at login.\n'
    printf '  Desktops without a GPU are skipped. Logs: %s\n' "${LOG_DIR}"
    exit 0
fi

if [[ "${MODE}" == remove-autostart ]]; then
    if rm -f "${AUTOSTART_FILE}"; then ok "removed ${AUTOSTART_FILE}"; fi
    exit 0
fi

if [[ "${MODE}" == autostart ]]; then
    # Runs with no terminal attached, so everything goes to a log file.
    mkdir -p "${LOG_DIR}"
    LOG_FILE="${LOG_DIR}/session-${SLURM_JOB_ID:-nojob}-$(hostname -s).log"
    exec >> "${LOG_FILE}" 2>&1
    _C_HEAD=''; _C_OK=''; _C_WARN=''; _C_BAD=''; _C_OFF=''
    printf '\n===== autostart %s =====\n' "$(date '+%F %T')"
    if ! has_gpu; then
        printf 'no GPU visible on %s — not a GPU desktop, nothing to do\n' "$(hostname)"
        exit 0
    fi
    LAUNCH_CODE=false
    aa_is_true "$(aa_cfg autostart_vscode true)" && LAUNCH_CODE=true
fi


# =============================================================================
# environment
# =============================================================================

aa_export_ollama_env

activate_conda || warn "could not activate conda env '${CONDA_ENV}'"

# With no ollama_bin set, an Ollama inside the active conda env still wins over
# the module. Otherwise the client on PATH would be the env's while the server
# started by the module was another version — the mismatch behind pulls failing
# with "requires a newer version of Ollama".
if [[ -z "${OLLAMA_BIN}" && -n "${CONDA_PREFIX:-}" && -x "${CONDA_PREFIX}/bin/ollama" ]]; then
    OLLAMA_BIN="${CONDA_PREFIX}/bin/ollama"
    printf '  using Ollama from the conda env: %s\n' "${OLLAMA_BIN}"
fi

if [[ -n "${OLLAMA_BIN}" ]]; then
    # A user-installed Ollama (conda env or install_ollama.sh) replaces the module. The
    # module is what normally sets OLLAMA_MODELS, so set it here instead.
    if [[ -x "${OLLAMA_BIN}" ]]; then
        PATH="$(dirname "${OLLAMA_BIN}"):${PATH}"
        export OLLAMA_MODELS="${OLLAMA_MODELS:-${OLLAMA_MODELS_DIR}}"
    else
        warn "ollama_bin is set but not executable: ${OLLAMA_BIN}"
        warn "falling back to the '${OLLAMA_MODULE}' module"
        OLLAMA_BIN=''
    fi
fi
if [[ -z "${OLLAMA_BIN}" ]]; then
    ensure_module || warn "no 'module' command — cannot load ${OLLAMA_MODULE}"
    # Loaded unconditionally so the ollama client is on PATH even when the
    # server was started by an earlier run.
    module load "${OLLAMA_MODULE}" &>/dev/null || warn "module load ${OLLAMA_MODULE} failed"
fi



# =============================================================================
# stop
# =============================================================================

if [[ "${MODE}" == stop ]]; then
    say "Stopping"
    for name in "${KILO_SCREEN}" "${OLLAMA_SCREEN}"; do
        if screen_running "${name}"; then
            screen -S "${name}" -X quit && ok "stopped screen session '${name}'"
        else
            printf '  %s: not running\n' "${name}"
        fi
    done
    # colibri too, whatever the backend setting: a server left over from an
    # earlier configuration would still hold GPU memory.
    col_init "${SCRIPT_DIR}"
    if col_select &>/dev/null; then col_stop; fi
    exit 0
fi


# =============================================================================
say "Session"
printf '  config:    %s\n' "${AA_CONFIG_FILE}"
printf '  host:      %s\n' "$(hostname)"
if [[ -n "${SLURM_JOB_ID:-}" ]]; then
    printf '  job:       %s   partition %s\n' \
        "${SLURM_JOB_ID}" "${SLURM_JOB_PARTITION:-?}"
    remaining="$(squeue -h -j "${SLURM_JOB_ID}" -o '%L' 2>/dev/null)"
    [[ -n "${remaining}" ]] && printf '  walltime:  %s remaining\n' "${remaining}"
else
    warn "no SLURM_JOB_ID — are you inside an allocation?"
fi

gpus="$(nvidia-smi --query-gpu=index,name,memory.used,memory.total \
        --format=csv,noheader 2>/dev/null)"
if [[ -n "${gpus}" ]]; then
    while IFS= read -r line; do printf '  gpu:       %s\n' "${line}"; done <<< "${gpus}"
else
    bad "nvidia-smi returned nothing — no GPU in this allocation"
    warn "relaunch the session on a GPU partition"
fi

[[ -n "${CONDA_ENV}" ]] && printf '  conda:     %s\n' "${CONDA_DEFAULT_ENV:-not active}"

KILO_BIN="$(command -v kilo 2>/dev/null || true)"
if [[ -n "${KILO_BIN}" ]]; then
    kilo_version="$(kilo --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
    printf '  kilo:      %s (%s)\n' "${kilo_version:-unknown version}" "${KILO_BIN}"
    if [[ -n "${kilo_version}" ]] && ! version_ge "${kilo_version}" "${KILO_MIN_VERSION}"; then
        warn "kilo ${kilo_version} is older than ${KILO_MIN_VERSION} — remote sessions"
        warn "will not offer your Ollama models. Upgrade with: kilo upgrade"
    fi
else
    warn "kilo CLI not found on PATH — set conda_env in ${AA_CONFIG_FILE}"
fi

node_version="$(node --version 2>/dev/null | tr -d v)"
if [[ -n "${node_version}" ]]; then
    printf '  node:      %s (%s)\n' "${node_version}" "$(command -v node)"
    if [[ "${node_version%%.*}" -lt "${NODE_MIN_MAJOR}" ]]; then
        warn "Node ${node_version} is too old for MCP servers (need ${NODE_MIN_MAJOR}+)"
        warn "fix: conda install -n ${CONDA_ENV:-<env>} -c conda-forge 'nodejs>=20'"
    fi
else
    warn "node not found — MCP servers will not start"
fi

report_agent_kit
if command -v python3 &>/dev/null && [[ -f "${SCRIPT_DIR}/context_budget.py" ]]; then
    budget="$(KILO_CONFIG_DIR="${KILO_CFG_DIR}" python3 "${SCRIPT_DIR}/context_budget.py" --short \
              --project "$(aa_cfg project_root "/work/${AA_USER}")" 2>/dev/null)"
    [[ -n "${budget}" ]] && printf '  context:   %s\n' "${budget}"
fi
printf '  backend:   %s  (inference_backend in config.yaml)\n' "${BACKEND}"


# =============================================================================
# colibri: big MoE models with experts streamed from RAM/disk (install_colibri.sh)
if [[ "${BACKEND}" == colibri ]]; then
    say "colibri"
    col_init "${SCRIPT_DIR}"
    if ! col_select; then
        bad "cannot start colibri on this node; set inference_backend: ollama to fall back"
        exit 1
    fi
    if [[ "${MODE}" == status ]]; then
        col_report || true
    else
        col_start || { bad "set inference_backend: ollama to fall back"; exit 1; }
    fi
    col_check_kilo "${KILO_CFG_DIR}"
fi


# =============================================================================
if [[ "${BACKEND}" == ollama ]]; then       # ---- Ollama: until the matching 'fi'
say "Ollama"
if aa_ollama_serving; then
    ok "already serving at ${OLLAMA_URL}"
    # It keeps the settings it was started with. Say so if config.yaml changed.
    running_env="$(cat $(pgrep -u "$(id -u)" -x ollama | sed 's#.*#/proc/&/environ#') \
                   2>/dev/null </dev/null | tr '\0' '\n')"
    if [[ -n "${running_env}" ]]; then
        for entry in "${AA_OLLAMA_EXPORTED[@]}"; do
            entry="${entry%% (from environment)}"
            grep -qxF -- "${entry}" <<< "${running_env}" && continue
            warn "the running server does not have ${entry}"
            stale=1
        done
        [[ -n "${stale:-}" ]] && warn "to apply it: $(basename "$0") --stop, then start again"
    fi
elif [[ "${MODE}" == status ]]; then
    warn "not running"
else
    if [[ -z "${OLLAMA_MODELS:-}" ]]; then
        warn "OLLAMA_MODELS is unset — the module normally sets it"
        warn "without it the server falls back to ~/.ollama and will report zero models"
    else
        printf '  models:    %s\n' "${OLLAMA_MODELS}"
    fi

    # The server's environment is passed in explicitly. With the module, the
    # screen session starts a fresh login shell, so the module load is
    # repeated there — skipping it is the classic cause of a server that
    # starts fine and reports {"models":[]}.
    env_exports=''
    for entry in "${AA_OLLAMA_EXPORTED[@]}"; do
        entry="${entry%% (from environment)}"
        env_exports+="export ${entry%%=*}='${entry#*=}'"$'\n'
    done

    if [[ -n "${OLLAMA_BIN}" ]]; then
        screen -dmS "${OLLAMA_SCREEN}" bash -c "
            export OLLAMA_MODELS='${OLLAMA_MODELS}'
            ${env_exports}
            exec '${OLLAMA_BIN}' serve
        "
    else
        screen -dmS "${OLLAMA_SCREEN}" bash -lc "
            module load ${OLLAMA_MODULE}
            ${env_exports}
            exec ollama serve
        "
    fi

    printf '  waiting for server '
    for _ in $(seq 1 "${TIMEOUT}"); do
        sleep 1
        printf '.'
        aa_ollama_serving && break
    done
    printf '\n'

    if aa_ollama_serving; then
        ok "started (screen session '${OLLAMA_SCREEN}')"
    else
        bad "server did not come up within ${TIMEOUT}s"
        bad "look at the log with: screen -r ${OLLAMA_SCREEN}"
        exit 1
    fi
fi

if aa_ollama_serving; then
    n="$(curl -s --max-time 5 "${OLLAMA_URL}/api/tags" | grep -o '"name"' | wc -l)"
    if [[ "${n}" -gt 0 ]]; then
        ok "${n} models visible"
    else
        bad "server is up but reports ZERO models"
        bad "OLLAMA_MODELS is wrong inside the screen session"
        bad "check with: screen -r ${OLLAMA_SCREEN}"
    fi
    if [[ ${#AA_OLLAMA_EXPORTED[@]} -gt 0 ]]; then
        printf '  settings:\n'
        printf '    %s\n' "${AA_OLLAMA_EXPORTED[@]}"
    else
        bad "no ollama_env_* settings were read from ${AA_CONFIG_FILE}"
        bad "Ollama is using its own defaults: a context sized to all GPU memory"
        bad "(256K on gpu2v100) and models unloading after 5 idle minutes"
    fi

    server_version="$(curl -s --max-time 5 "${OLLAMA_URL}/api/version" \
                      | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
    printf '  server:    Ollama %s\n' "${server_version:-unknown}"
    # Pulls are done by the server, so a newer client alone does not help: a
    # model needing a newer Ollama fails with "412 ... requires a newer
    # version" until the server itself is replaced.
    client_bin="${OLLAMA_BIN:-$(command -v ollama 2>/dev/null)}"
    if [[ -n "${client_bin}" && -n "${server_version}" ]]; then
        # With a server running, `ollama --version` prints the server version
        # first and "client version is X" last, so take the last match.
        client_version="$("${client_bin}" --version 2>/dev/null \
                          | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -1)"
        if [[ -n "${client_version}" && "${client_version}" != "${server_version}" ]]; then
            warn "the running server is ${server_version}, but ${client_bin} is ${client_version}"
            if [[ -z "${OLLAMA_BIN}" ]]; then
                warn "to use ${client_version}, set in ${AA_CONFIG_FILE}:"
                warn "  ollama_bin: ${client_bin}"
            fi
            warn "then restart: $(basename "$0") --stop, and start again"
        fi
    fi
fi

# --- context-length variants ---------------------------------------------------
# Each model_variants line is "<variant> <base model> <context>". A variant is
# the base model with num_ctx baked in, so every model gets its own context
# length instead of sharing OLLAMA_CONTEXT_LENGTH. Kilo talks to Ollama through
# the OpenAI-compatible API, which cannot pass num_ctx per request, so this is
# the only per-model control. Variants share the base model's weights on disk.
if aa_ollama_serving && [[ -v CFG_MODEL_VARIANTS_LIST[@] ]]; then
    say "Model variants"
    for spec in "${CFG_MODEL_VARIANTS_LIST[@]}"; do
        read -r v_name v_base v_ctx _ <<< "${spec}"
        if [[ -z "${v_ctx}" || ! "${v_ctx}" =~ ^[0-9]+$ ]]; then
            warn "skipping malformed line (want: name base context): ${spec}"
            continue
        fi
        if ollama show "${v_name}" &>/dev/null; then
            ok "${v_name}  (${v_base}, num_ctx ${v_ctx})"
        elif [[ "${MODE}" == status ]]; then
            warn "${v_name} not created yet"
        elif ! ollama show "${v_base}" &>/dev/null; then
            warn "${v_name}: base model ${v_base} not pulled — run: ollama pull ${v_base}"
        else
            modelfile="$(mktemp)"
            printf 'FROM %s\nPARAMETER num_ctx %s\n' "${v_base}" "${v_ctx}" > "${modelfile}"
            if ollama create "${v_name}" -f "${modelfile}" &>/dev/null; then
                ok "created ${v_name}  (${v_base}, num_ctx ${v_ctx})"
            else
                bad "could not create ${v_name} — try by hand: ollama create ${v_name} -f <Modelfile>"
            fi
            rm -f "${modelfile}"
        fi
    done
    printf '  To change a context length, give the variant a new name (e.g. -256k)\n'
    printf '  or remove the old one first: ollama rm <variant>\n'
fi
fi                                           # ---- end of the Ollama-only block


# =============================================================================
if [[ "${MODE}" == status ]]; then
    if [[ "${BACKEND}" == ollama ]]; then
        say "Loaded models"
        ollama ps 2>/dev/null | sed 's/^/  /' || warn "ollama ps unavailable"
    fi
    say "Kilo remote"
    if screen_running "${KILO_SCREEN}"; then
        ok "running (screen session '${KILO_SCREEN}', launched from ${KILO_DIR})"
    else
        warn "not running — --status only reports; start it with:"
        warn "  $(basename "$0") --headless    (keeps Ollama, skips VS Code)"
    fi
    exit 0
fi


# =============================================================================
if [[ "${BACKEND}" == ollama ]] && aa_is_true "$(aa_cfg preload_model true)"; then
    say "Preloading"
    # One 32 GB card holds one of these models. On a single-GPU node, loading
    # a second would evict the first, so only the first is preloaded — that
    # way a session launched from a phone onto any partition still comes up
    # sensibly. Point every Kilo role at that model on such nodes.
    gpu_count="$(nvidia-smi -L 2>/dev/null | grep -c '^GPU')"
    if [[ -z "${MODEL_OVERRIDE}" && "${gpu_count}" -eq 1 && ${#PRELOAD[@]} -gt 1 ]]; then
        warn "1 GPU on this node — preloading only ${PRELOAD[0]}"
        warn "(Kilo roles that use another model will swap it out; gpu2v100 avoids this)"
        PRELOAD=("${PRELOAD[0]}")
    fi
    # An empty prompt loads the weights (and allocates the KV cache for the
    # model's context length) without generating anything, getting the cold
    # start out of the way before the first real request.
    for m in "${PRELOAD[@]}"; do
        reply="$(curl -s --max-time 600 "${OLLAMA_URL}/api/generate" \
                 -d "{\"model\":\"${m}\",\"prompt\":\"\",\"stream\":false}")"
        if grep -q '"done"' <<< "${reply}"; then
            ok "loaded ${m}"
        else
            # Show Ollama's own reason rather than guessing at one. A model too
            # new for the server typically reports an unknown architecture.
            reason="$(sed -n 's/.*"error"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' <<< "${reply}")"
            warn "could not load ${m}: ${reason:-no reply from the server (timed out?)}"
            if [[ "${reason}" == *architecture* || "${reason}" == *newer* ]]; then
                warn "this model needs a newer Ollama than ${server_version:-the running server}"
            fi
        fi
    done
    ps_out="$(ollama ps 2>/dev/null)"
    [[ -n "${ps_out}" ]] && printf '  %s\n' "${ps_out//$'\n'/$'\n'  }"
    # PROCESSOR must read "100% GPU". "100% CPU" means no GPU is in use at all;
    # a split such as "40%/60% CPU/GPU" means the model did not fit in VRAM.
    if grep -q '100% CPU' <<< "${ps_out}"; then
        bad "models are running on the CPU only — the GPU is not being used"
        bad "likely a CPU-only Ollama build. Check: conda list ollama"
        bad "the build string must start with cuda_129 (CUDA 13 builds skip V100s):"
        bad "  conda install -n ${CONDA_ENV:-<env>} \"conda-forge::ollama=*=cuda_129*\""
        bad "then: $(basename "$0") --stop, and start again"
    elif grep -q 'CPU' <<< "${ps_out}"; then
        warn "part of a model is on the CPU — weights + KV cache did not fit the card"
        warn "use a shorter-context variant or a partition with more GPUs"
    fi
fi


# =============================================================================
# kilo remote makes this node reachable from the Kilo app and Cloud Agents
# dashboard. It does not create a session by itself: you start one from the
# phone and pick this machine as the destination. New sessions must be in a
# child folder of the directory it was launched from, so launch it from the
# folder that holds all your projects.
if [[ "${LAUNCH_REMOTE}" == true ]]; then
    say "Kilo remote"
    if screen_running "${KILO_SCREEN}"; then
        ok "already running (screen session '${KILO_SCREEN}')"
    elif [[ -z "${KILO_BIN}" ]]; then
        bad "kilo CLI not found — cannot start remote mode"
    elif [[ ! -d "${KILO_DIR}" ]]; then
        bad "kilo_remote_dir does not exist: ${KILO_DIR}"
    else
        # Plain bash -c, not a login shell: the PATH captured here already has
        # the conda env, and a login profile could reorder it. Passing PATH
        # keeps the modern Node first for any MCP servers kilo spawns.
        screen -dmS "${KILO_SCREEN}" bash -c \
            "export PATH='${PATH}'; cd '${KILO_DIR}' && exec '${KILO_BIN}' remote"
        sleep 5
        if screen_running "${KILO_SCREEN}"; then
            ok "running from ${KILO_DIR} (screen session '${KILO_SCREEN}')"
        else
            bad "kilo remote exited straight away"
            bad "run it by hand to see why: cd ${KILO_DIR} && kilo remote"
        fi
    fi
fi


# =============================================================================
if [[ "${LAUNCH_CODE}" == true ]]; then
    say "VS Code"
    if [[ ! -x "${VSCODE_BIN}" ]]; then
        bad "not found at ${VSCODE_BIN}"
        bad "run ${SCRIPT_DIR}/setup_vscode_arc.sh first"
    elif [[ ! -d "${PROJECT_ROOT}" ]]; then
        bad "project root does not exist: ${PROJECT_ROOT}"
        bad "fix project_root in ${AA_CONFIG_FILE}"
    else
        ok "launching on ${PROJECT_ROOT}"
        # Inherits this script's PATH, so the Kilo extension's MCP servers get
        # the conda env's Node rather than the system one.
        nohup "${VSCODE_BIN}" "${PROJECT_ROOT}" &>/dev/null &
        disown
    fi
fi


# =============================================================================
say "Ready"
if [[ "${BACKEND}" == colibri ]]; then
    SERVED="colibri serves ${COL_MODEL_ID:-its model} at ${COL_URL:-http://127.0.0.1:8000/v1}"
    PICK="a colibri/ model"
else
    SERVED="Ollama is at ${OLLAMA_URL} — use the IPv4 literal, not \"localhost\"."
    PICK="an ollama/ model"
fi
cat << EOF

  Kilo reads its model and provider settings from ~/.config/kilo/kilo.jsonc.
  ${SERVED}

  From your phone (Kilo app):
      new session -> pick this machine, not Cloud Agent -> a folder under
      ${KILO_DIR} -> ${PICK}

  From VS Code: type /remote in the Kilo panel to mirror that session too.

  First session in a project: ask the agent to run its project-onboarding
  skill (AGENTS.md, TASKS.md, memory-bank/, .kilo/kilo.jsonc).

  Before your walltime expires:
      - ask the agent to run its session-handoff skill (progress log,
        TASKS.md, commit, long-term memory)
      - push your work

  Handy:
      start_ai_session.sh --status
      screen -r ${KILO_SCREEN}        screen -r ${OLLAMA_SCREEN}
      ollama ps
      squeue -h -j \$SLURM_JOB_ID -o %L

EOF

