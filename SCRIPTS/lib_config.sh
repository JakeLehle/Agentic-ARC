#!/bin/bash
# =============================================================================
# lib_config.sh — shared config loader and output helpers for Agentic ARC
#
# Sourced by the other scripts in this directory. Not meant to be run directly.
#
# Parses a flat subset of YAML:
#   key: value        ->  $CFG_KEY
#   key:              ->  $CFG_KEY_LIST  (bash array)
#     - item
#
# Deliberately not a real YAML parser: no nested maps, no multi-line strings,
# no anchors. The config format is kept flat so this stays ~40 lines with zero
# dependencies and fails in obvious ways.
#
# $USER, $HOME and a leading ~/ are expanded by string substitution. Values are
# never passed through eval.
#
# Requires bash 4.3+ for namerefs (RHEL 8 ships 4.4).
# =============================================================================

# --- output helpers ----------------------------------------------------------
# Colour only when stdout is a terminal, so piped output stays clean.
if [[ -t 1 ]]; then
    _C_HEAD=$'\033[1;36m'; _C_OK=$'\033[0;32m'
    _C_WARN=$'\033[0;33m'; _C_BAD=$'\033[0;31m'; _C_OFF=$'\033[0m'
else
    _C_HEAD=''; _C_OK=''; _C_WARN=''; _C_BAD=''; _C_OFF=''
fi

say()  { printf '\n%s==> %s%s\n' "${_C_HEAD}" "$*" "${_C_OFF}"; }
ok()   { printf '  %s[ok]%s %s\n'  "${_C_OK}"   "${_C_OFF}" "$*"; }
warn() { printf '  %s[!!]%s %s\n'  "${_C_WARN}" "${_C_OFF}" "$*"; }
bad()  { printf '  %s[xx]%s %s\n'  "${_C_BAD}"  "${_C_OFF}" "$*" >&2; }

# --- identity ----------------------------------------------------------------
# $USER is not guaranteed to be set — it is absent in some batch and cron
# contexts. Without a fallback, "/work/$USER" silently becomes "/work/", which
# fails later in a way that points nowhere near the cause.
AA_USER="${USER:-$(id -un 2>/dev/null)}"
AA_HOME="${HOME:-$(getent passwd "${AA_USER}" 2>/dev/null | cut -d: -f6)}"

# --- value cleanup -----------------------------------------------------------
aa__clean() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"          # ltrim
    s="${s%"${s##*[![:space:]]}"}"          # rtrim
    if [[ ${#s} -ge 2 ]]; then              # strip one layer of matching quotes
        [[ "$s" == \"*\" ]] && s="${s:1:${#s}-2}"
        [[ "$s" == \'*\' ]] && s="${s:1:${#s}-2}"
    fi
    s="${s//\$\{USER\}/${AA_USER}}"
    s="${s//\$USER/${AA_USER}}"
    s="${s//\$\{HOME\}/${AA_HOME}}"
    s="${s//\$HOME/${AA_HOME}}"
    [[ "$s" == '~/'* ]] && s="${AA_HOME}/${s:2}"
    printf '%s' "$s"
}

# --- locate the config file --------------------------------------------------
# Order: $AGENTIC_ARC_CONFIG, then repo-relative (works wherever it is cloned),
# then the conventional location in $HOME.
aa_find_config() {
    local script_dir="$1" candidate
    for candidate in \
        "${AGENTIC_ARC_CONFIG:-}" \
        "${script_dir}/../config.yaml" \
        "${script_dir}/../config.yml" \
        "${HOME}/Agentic-ARC/config.yaml"
    do
        [[ -n "${candidate}" && -r "${candidate}" ]] || continue
        # Resolve to an absolute path without requiring realpath
        printf '%s' "$(cd "$(dirname "${candidate}")" && pwd)/$(basename "${candidate}")"
        return 0
    done
    return 1
}

# --- parse -------------------------------------------------------------------
aa_load_config() {
    local file="$1"
    if [[ ! -r "${file}" ]]; then
        bad "config not readable: ${file}"
        return 1
    fi

    # Lines the parser could not use, as "<line number>: <text>", and how many
    # keys it did read. aa_init reports both, so a mangled file fails loudly
    # instead of silently falling back to defaults.
    AA_CONFIG_IGNORED=()
    AA_CONFIG_KEYS=0

    local line key val item current='' n=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        n=$((n + 1))
        line="${line%$'\r'}"                                 # tolerate CRLF
        [[ ${n} -eq 1 ]] && line="${line#$'\xEF\xBB\xBF'}"     # tolerate a UTF-8 BOM
        [[ "${line}" =~ ^[[:space:]]*# ]] && continue        # whole-line comment
        [[ "${line}" =~ ^(.*[^[:space:]])[[:space:]]+#.*$ ]] \
            && line="${BASH_REMATCH[1]}"                     # trailing comment
        [[ -z "${line//[[:space:]]/}" ]] && continue         # blank

        if [[ "${line}" =~ ^[[:space:]]+-[[:space:]]*(.*)$ ]]; then
            # list item, belongs to the most recent bare key
            if [[ -z "${current}" ]]; then
                AA_CONFIG_IGNORED+=("${n}: ${line}  (list item with no key above it)")
                continue
            fi
            item="$(aa__clean "${BASH_REMATCH[1]}")"
            [[ -z "${item}" ]] && continue
            local -n _arr="CFG_${current}_LIST"
            _arr+=("${item}")

        elif [[ "${line}" =~ ^([A-Za-z_][A-Za-z0-9_]*):[[:space:]]*(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            val="$(aa__clean "${BASH_REMATCH[2]}")"
            AA_CONFIG_KEYS=$((AA_CONFIG_KEYS + 1))
            if [[ -z "${val}" ]]; then
                current="${key^^}"                           # a list follows
                unset "CFG_${current}_LIST" 2>/dev/null || true
                declare -g -a "CFG_${current}_LIST"
            else
                declare -g "CFG_${key^^}=${val}"
                current=''
            fi
        else
            # Usually an indented key (keys must start at column 1), or a
            # character that only looks like a space or colon.
            AA_CONFIG_IGNORED+=("${n}: ${line}")
        fi
    done < "${file}"
}

# --- scalar getter with default ----------------------------------------------
aa_cfg() {
    local name="CFG_${1^^}"
    printf '%s' "${!name:-${2-}}"
}

# --- booleans ----------------------------------------------------------------
aa_is_true() {
    case "${1,,}" in
        true|yes|y|1|on) return 0 ;;
        *)               return 1 ;;
    esac
}

# --- OLLAMA_* passthrough ----------------------------------------------------
# Every ollama_env_<name> key becomes OLLAMA_<NAME>. Add a line to the config
# and it is exported here with no change to any script.
#
# An OLLAMA_* variable already set in the environment wins, so a one-off
# override on the command line still works:
#   OLLAMA_KEEP_ALIVE=5m ./start_ai_session.sh
aa_export_ollama_env() {
    local var suffix target
    AA_OLLAMA_EXPORTED=()
    while IFS= read -r var; do
        case "${var}" in
            CFG_OLLAMA_ENV_*) suffix="${var#CFG_OLLAMA_ENV_}"; target="OLLAMA_${suffix}" ;;
            # llama_arg_*: settings of the llama-server that Ollama starts.
            *)                target="${var#CFG_}" ;;
        esac
        if [[ -n "${!target:-}" ]]; then
            AA_OLLAMA_EXPORTED+=("${target}=${!target} (from environment)")
        else
            export "${target}=${!var}"
            AA_OLLAMA_EXPORTED+=("${target}=${!var}")
        fi
    done < <(compgen -v | grep -E '^CFG_(OLLAMA_ENV|LLAMA_ARG)_' | sort)
}

# --- ollama endpoint ---------------------------------------------------------
aa_ollama_url() {
    printf 'http://%s:%s' \
        "$(aa_cfg ollama_host 127.0.0.1)" \
        "$(aa_cfg ollama_port 11434)"
}

aa_ollama_serving() {
    curl -s --max-time 3 "$(aa_ollama_url)/api/tags" &>/dev/null
}

# --- load, with reporting ----------------------------------------------------
# Convenience wrapper: find, parse, export, and say where it came from.
aa_init() {
    local script_dir="$1" cfg
    if [[ -z "${AA_USER}" ]]; then
        bad "cannot determine the current username (\$USER unset and 'id -un' failed)"
        return 1
    fi
    if ! cfg="$(aa_find_config "${script_dir}")"; then
        bad "no config.yaml found"
        bad "looked in: \$AGENTIC_ARC_CONFIG, ${script_dir}/../config.yaml, ${AA_HOME}/Agentic-ARC/config.yaml"
        return 1
    fi
    aa_load_config "${cfg}" || return 1
    AA_CONFIG_FILE="${cfg}"

    if [[ ${AA_CONFIG_KEYS} -eq 0 ]]; then
        bad "no settings could be read from ${cfg}"
        bad "keys must start at the beginning of a line, as  key: value"
        aa__report_ignored
        return 1
    fi
    if [[ ${#AA_CONFIG_IGNORED[@]} -gt 0 ]]; then
        warn "${#AA_CONFIG_IGNORED[@]} line(s) in ${cfg} were not understood and are ignored:"
        aa__report_ignored
    fi
    return 0
}

# Print ignored config lines with invisible characters made visible (tabs,
# non-breaking spaces and the like show up as escapes, e.g. $'\302\240').
aa__report_ignored() {
    local entry num text shown=0
    local LC_ALL=C                          # so [:print:] means printable ASCII
    for entry in "${AA_CONFIG_IGNORED[@]}"; do
        num="${entry%%: *}"
        text="${entry#*: }"
        if [[ "${text}" == *[![:print:]]* ]]; then
            printf '      line %s: %s   <- contains invisible characters\n' "${num}" "$(printf '%q' "${text}")"
        else
            printf '      line %s: "%s"\n' "${num}" "${text}"
        fi
        shown=$((shown + 1))
        if [[ ${shown} -ge 8 && ${#AA_CONFIG_IGNORED[@]} -gt 8 ]]; then
            printf '      ... and %d more\n' "$(( ${#AA_CONFIG_IGNORED[@]} - shown ))"
            break
        fi
    done
}



# The Kilo plugins of the kit that are switched on in config.yaml, one file name per line.
aa_kit_plugins() {
    aa_is_true "$(aa_cfg kilo_dev_loop true)"   && echo dev-loop.ts
    aa_is_true "$(aa_cfg kilo_progress_check true)" && echo progress-check.ts
    aa_is_true "$(aa_cfg kilo_walltime true)"   && echo walltime.ts
    return 0
}

# Activate the conda env $1, wherever conda is installed: conda_base: in config.yaml,
# PATH, then the usual places. Nothing to do when it is active already.
aa_activate_conda() {
    local env="$1"
    [[ -z "${env}" ]] && return 0
    [[ "${CONDA_DEFAULT_ENV:-}" == "${env}" ]] && return 0

    local base candidate; base="$(aa_cfg conda_base '')"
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
    conda activate "${env}"
    local rc=$?
    set -u
    return "${rc}"
}
