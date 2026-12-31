#!/bin/bash
# =============================================================================
# queue_work.sh — line up work that starts by itself when a GPU node is free
#
#   queue_work.sh add <project dir> "what the agent should do"
#   queue_work.sh list
#   queue_work.sh remove <number from list>
#
# node_watch.sh runs the tasks one at a time, oldest first: right after a node comes up,
# and later when its GPUs have been idle for half an hour. Each is a normal Kilo chat
# (kilo run) in that project. Nobody is there to answer, so anything the project's
# permissions would ask about is refused: queue work the agent may do alone.
#
# Files: ~/.agentic-arc/queue/ (waiting), queue/running, queue/done; logs in
# ~/.agentic-arc/logs/queue-*.log
# =============================================================================
set -uo pipefail
Q="${HOME}/.agentic-arc/queue"
umask 077; mkdir -p "${Q}/running" "${Q}/done"
waiting() { find "${Q}" -maxdepth 1 -name '*.task' | sort; }

case "${1:-}" in
    add)
        [[ $# -ge 3 ]] || { echo "usage: $0 add <project dir> \"task\"" >&2; exit 2; }
        dir="$(cd "$2" 2>/dev/null && pwd)" || { echo "no such directory: $2" >&2; exit 1; }
        shift 2
        f="${Q}/$(date +%Y%m%d-%H%M%S-%N).task"
        printf '%s\n%s\n' "${dir}" "$*" > "${f}.tmp" && mv "${f}.tmp" "${f}"
        echo "  queued (number $(waiting | wc -l)) for ${dir}" ;;
    list)
        n=0
        while IFS= read -r f; do n=$((n + 1)); printf '  %2d  %s: %s\n' "${n}" "$(head -1 "${f}")" "$(sed -n 2p "${f}" | cut -c1-90)"; done < <(waiting)
        for f in "${Q}"/running/*.task; do [[ -e "${f}" ]] && printf '  running  %s: %s\n' "$(head -1 "${f}")" "$(sed -n 2p "${f}" | cut -c1-90)"; done
        (( n == 0 )) && echo "  nothing waiting" ;;
    remove)
        f="$(waiting | sed -n "${2:-0}p" 2>/dev/null)"
        [[ -n "${f}" ]] || { echo "no task number '${2:-}': see $0 list" >&2; exit 1; }
        mv "${f}" "${Q}/done/$(basename "${f}").removed" && echo "  removed" ;;
    *) sed -n '3,/^# ====/p' "$0" | sed '$d' ;;
esac
exit 0
