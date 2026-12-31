#!/bin/bash
# =============================================================================
# notify.sh — send a short message to your phone
#
#   notify.sh --setup                 push messages through the free ntfy app (default)
#   notify.sh --setup email YOU@...   plain e-mail with the cluster's mail command
#   notify.sh --setup command 'CMD'   any program of yours; the message is its last argument
#   notify.sh --test                  send a test message
#   notify.sh "message"               send one (does nothing when not set up)
#   notify.sh --once KEY "message"    send it only the first time this KEY is used
#
# ntfy: install the "ntfy" app (iPhone or Android), run --setup, and subscribe in the
# app to the topic it prints. The topic is a random name and works like a password:
# anyone who knows it can read the messages. They pass through ntfy.sh, a public
# service, so the kit's own messages name the node and hours left, never a project.
#
# Your choice is kept in ~/.agentic-arc/notify.conf (readable only by you), outside
# the repo. Delete that file to turn messages off.
# =============================================================================
set -uo pipefail

DIR="${HOME}/.agentic-arc"
CONF="${DIR}/notify.conf"
get() { sed -n "s/^$1: //p" "${CONF}" 2>/dev/null | head -1; }

send() {   # send <message>; 0 when it was handed over
    local method; method="$(get method)"
    case "${method}" in
        ntfy)    curl -fsS --max-time 15 --retry 2 -o /dev/null -H 'Title: Agentic ARC' \
                      -d "$1" "$(get server)/$(get topic)" ;;
        email)   printf '%s\n' "$1" | mail -s "Agentic ARC: $1" "$(get address)" ;;
        command) bash -c "$(get command) \"\$1\"" notify "$1" ;;
        *)       return 3 ;;
    esac
}

case "${1:-}" in
    ''|-h|--help) sed -n '3,/^# ====/p' "$0" | sed '$d'; exit 0 ;;
    --setup)
        mkdir -p "${DIR}"
        if [[ -f "${CONF}" ]]; then
            cp -p "${CONF}" "${CONF}.bak" && echo "  (previous setting kept in ${CONF}.bak)"
        fi
        umask 077
        case "${2:-ntfy}" in
            ntfy)
                topic="arc-$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
                printf 'method: ntfy\nserver: https://ntfy.sh\ntopic: %s\n' "${topic}" > "${CONF}"
                printf '\n  1. Install the app "ntfy" on your phone.\n  2. In it: + , subscribe to topic, and type:\n\n      %s\n\n' "${topic}"
                printf '  3. Then run: %s --test\n\n  Keep the topic to yourself: whoever has it can read the messages.\n' "$0" ;;
            email)
                [[ "${3:-}" == *@* ]] || { echo "usage: $0 --setup email you@example.edu" >&2; exit 2; }
                command -v mail >/dev/null || { echo "no 'mail' command here; use ntfy instead" >&2; exit 1; }
                printf 'method: email\naddress: %s\n' "$3" > "${CONF}"; echo "  saved; now run: $0 --test" ;;
            command)
                [[ -n "${3:-}" ]] || { echo "usage: $0 --setup command 'my-program'" >&2; exit 2; }
                printf 'method: command\ncommand: %s\n' "$3" > "${CONF}"; echo "  saved; now run: $0 --test" ;;
            *) echo "unknown method: $2 (ntfy, email or command)" >&2; exit 2 ;;
        esac
        chmod 600 "${CONF}"; exit 0 ;;
    --test)
        [[ -f "${CONF}" ]] || { echo "not set up yet: run $0 --setup" >&2; exit 1; }
        if send "Test message from $(hostname -s). Phone messages work."; then echo "  sent; check your phone"
        else echo "  could not send (method: $(get method))" >&2; exit 1; fi
        exit 0 ;;
esac

[[ -f "${CONF}" ]] || exit 0
mark=''
if [[ "$1" == --once ]]; then
    [[ $# -ge 3 ]] || { echo "usage: $0 --once KEY message" >&2; exit 2; }
    mkdir -p "${DIR}/sent"
    mark="${DIR}/sent/${2//[^A-Za-z0-9._-]/_}"
    # Creating the file is the test, so two starts at the same moment send one message.
    (set -o noclobber; : > "${mark}") 2>/dev/null || exit 0
    shift 2
fi
send "$*" && exit 0
rc=$?
[[ -n "${mark}" ]] && rm -f "${mark}"      # not sent: a later call may try again
echo "notify.sh: message not sent" >&2
exit "${rc}"
