#!/bin/bash
# =============================================================================
# node_watch.sh — looks after one GPU node until its time is up
#
# start_ai_session.sh runs it in a screen session (node_watch: in config.yaml);
# gpu_node.sbatch runs it as the job itself. While the job lasts it
#   - tells your phone when one hour is left, and saves the state of every project used
#     on this node if the Kilo plugin (walltime.ts) has not just done so; again near the end
#   - warns your phone when the GPUs have been idle for over an hour: Arc ends GPU jobs
#     that stay idle for about two. It never creates load to avoid that
#   - starts the tasks you queued with queue_work.sh, one at a time
#
# Phone messages need notify.sh --setup. Log: ~/.agentic-arc/logs/watch-<job>.log
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export AGENTIC_ARC_DIR="${AGENTIC_ARC_DIR:-$(dirname "${HERE}")}"
JOB="${SLURM_JOB_ID:-}"
[[ -n "${JOB}" ]] || { echo "node_watch.sh: not inside a SLURM job" >&2; exit 1; }

STEP="${WATCH_STEP:-20}"            # seconds between looks at the GPUs
MINUTE="${WATCH_MINUTE:-60}"        # seconds in a minute; smaller only in tests
IDLE_WARN=75                        # minutes
QUEUE_IDLE=30                       # minutes of idle GPU before a queued task starts ...
QUEUE_IDLE_FIRST=2                  # ... or this many on a fresh node, or after another task
QUEUE_MIN_LEFT=90                   # minutes a queued task needs before the end

DIR="${HOME}/.agentic-arc"
Q="${DIR}/queue"
mkdir -p "${DIR}/logs" "${Q}/running" "${Q}/done"
exec > >(tee -a "${DIR}/logs/watch-${JOB}.log") 2>&1
HOST="$(hostname -s)"
log()    { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
notify() { log "phone: $*"; "${HERE}/notify.sh" "$@"; }

# shellcheck source=lib_config.sh
source "${HERE}/lib_config.sh"
aa_init "${HERE}" > /dev/null || log "config.yaml could not be read; using defaults"
server_up() { [[ "$(aa_cfg inference_backend ollama)" != ollama ]] || aa_ollama_serving; }

minutes_left() {   # whole minutes, or nothing when SLURM gives no number
    local l; l="$(squeue -h -j "${JOB}" -o %L 2>/dev/null | tr -d ' ')"
    [[ "${l}" =~ ^(([0-9]+)-)?(([0-9]+):)?([0-9]+):([0-9]+)$ ]] || return 1
    echo $(( 10#${BASH_REMATCH[2]:-0} * 1440 + 10#${BASH_REMATCH[4]:-0} * 60 + 10#${BASH_REMATCH[5]} ))
}
gpu_busy() { nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null | awk '$1 > 0 { b = 1 } END { exit !b }'; }

save_projects() {   # save_projects <reason>: those not saved in the last ten minutes
    local f p base
    for f in "${DIR}/active/${JOB}"/*; do
        [[ -f "${f}" ]] || continue
        p="$(head -1 "${f}")"
        base="${DIR}/saves/$(basename "${p}")-$(printf '%s' "$(cd "${p}" 2>/dev/null && pwd -P)" | cksum | cut -d' ' -f1)"
        [[ -n "$(find "${base}/latest/" -name STATE.md -mmin -10 2>/dev/null)" ]] && { log "already saved: ${p}"; continue; }
        log "saving ${p}"; "${HERE}/save_state.sh" "${p}" --reason "$1"
    done
}

run_task() {   # run_task <file in queue/running>
    local dir task title log_file
    dir="$(head -1 "$1")"; task="$(tail -n +2 "$1")"; title="$(sed -n 2p "$1" | cut -c1-60)"
    log_file="${DIR}/logs/queue-$(basename "$1" .task).log"
    cd "${dir}" || exit 1
    # The default model of this node.
    # shellcheck disable=SC1090
    [[ -r "${DIR}/kilo-env.${HOST}.sh" ]] && source "${DIR}/kilo-env.${HOST}.sh"
    # A refused permission normally ends the whole run; here the agent goes on without it.
    local deny='"experimental":{"continue_loop_on_deny":true}}'
    if [[ "${KILO_CONFIG_CONTENT:-}" == '{"'*'}' ]]; then export KILO_CONFIG_CONTENT="${KILO_CONFIG_CONTENT%\}},${deny}"
    else export KILO_CONFIG_CONTENT="{${deny}"; fi
    exec kilo run --title "Queued: ${title}" -- "${task}

(Queued task: nobody is at the screen. Decide what you can and note open questions in TASKS.md. Whatever needs a permission is refused; go on without it. Do not start risky changes. Finish with session-handoff.)" \
        < /dev/null > "${log_file}" 2>&1
}

log "watching job ${JOB} on ${HOST}"
idle=0; warned=false; told=false; saved=false; final=false; fresh=true
task_pid=''; task_file=''; next=0; left=''; nokilo=false; noserver=false
while true; do
    if (( SECONDS >= next )); then
        next=$(( SECONDS + MINUTE )); left="$(minutes_left)" || left=''
        if [[ -n "${left}" ]]; then
            (( left > 65 )) && { told=false; saved=false; final=false; }      # extended
            if (( left <= 60 )) && [[ "${told}" == false ]]; then
                told=true; notify "About ${left} minutes left on ${HOST}. Your chats are saving their state now."
            fi
            # A little after the plugin, which also adds the chats.
            if (( left <= 57 )) && [[ "${saved}" == false ]]; then saved=true; save_projects "one hour left on the node"; fi
            if (( left <= 12 )) && [[ "${final}" == false ]]; then final=true; save_projects "the node is about to end"; fi
        fi
    fi

    if gpu_busy; then idle=0; warned=false; [[ -z "${task_pid}" ]] && fresh=false; else idle=$(( idle + STEP )); fi
    if (( idle >= IDLE_WARN * MINUTE )) && [[ "${warned}" == false ]]; then
        warned=true
        notify "The GPUs on ${HOST} have been idle for ${IDLE_WARN} minutes. Arc may end the job at about 2 hours: give your agent some work."
    fi

    if [[ -n "${task_pid}" ]] && ! kill -0 "${task_pid}" 2>/dev/null; then
        if wait "${task_pid}"; then how=finished
        elif grep -q 'auto-rejected permission' <<< "$(tail -5 "${DIR}/logs/queue-$(basename "${task_file}" .task).log")"; then
            how="finished, with some steps refused for lack of permission,"
        else how="stopped with an error"; fi
        mv "${task_file}" "${Q}/done/"; log "task ${how}: ${task_file##*/}"
        rest="$(find "${Q}" -maxdepth 1 -name '*.task' | wc -l)"
        notify "A queued task ${how} on ${HOST}. Still waiting: ${rest}."
        task_pid=''; idle=0; fresh=true
    fi
    if [[ -z "${task_pid}" ]] && { [[ -z "${left}" ]] || (( left >= QUEUE_MIN_LEFT )); }; then
        need="${QUEUE_IDLE}"; [[ "${fresh}" == true ]] && need="${QUEUE_IDLE_FIRST}"
        file="$(find "${Q}" -maxdepth 1 -name '*.task' | sort | head -1)"
        if [[ -n "${file}" ]] && ! command -v kilo > /dev/null; then
            [[ "${nokilo}" == true ]] || notify "${HOST}: queued tasks cannot start, the kilo command was not found."
            nokilo=true
        elif [[ -n "${file}" ]] && (( idle >= need * MINUTE )) && ! server_up; then
            [[ "${noserver}" == true ]] || log "queued tasks wait: the model server does not answer"
            noserver=true
        elif [[ -n "${file}" ]] && (( idle >= need * MINUTE )); then
            noserver=false
            task_file="${Q}/running/$(basename "${file}")"
            # Several nodes share this folder; only the one whose move succeeds runs it.
            if mv "${file}" "${task_file}" 2>/dev/null; then
                log "starting task ${task_file##*/} in $(head -1 "${task_file}")"
                (run_task "${task_file}") & task_pid=$!
            fi
        fi
    fi
    sleep "${STEP}"
done
