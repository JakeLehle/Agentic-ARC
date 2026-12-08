#!/bin/bash
# =============================================================================
# third_party.sh — inspect, fetch and bump the pinned third-party sources
#
#   third_party.sh --list                  every source: pin, cached?, selected?, installed?
#   third_party.sh --fetch [name ...]      fetch pinned commits into the cache
#                                          (default: what config.yaml selects, plus colibri)
#   third_party.sh --bump <name> [ref]     move a pin: fetch <ref> (a SHA, tag or branch;
#                                          default the repo's HEAD), show what changes in the
#                                          installed paths, and rewrite the lock line only
#                                          after you confirm (--yes skips the question)
#
# Pins live in ../KILO/third_party.lock; selection in config.yaml
# (kilo_third_party:). After a bump: review, commit the lock, re-run
# install_kilo_kit.sh. Nothing here installs anything into Kilo.
# =============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "${SCRIPT_DIR}")"
# shellcheck source=lib_config.sh
source "${SCRIPT_DIR}/lib_config.sh" || { echo "cannot source lib_config.sh" >&2; exit 1; }
# shellcheck source=lib_third_party.sh
source "${SCRIPT_DIR}/lib_third_party.sh" || { echo "cannot source lib_third_party.sh" >&2; exit 1; }

MODE=''; YES=false; ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --list)    MODE=list ;;
        --fetch)   MODE=fetch ;;
        --bump)    MODE=bump ;;
        --yes|-y)  YES=true ;;
        -h|--help) sed -n '3,17p' "$0"; exit 0 ;;
        -*)        echo "unknown option: $1" >&2; exit 2 ;;
        *)         ARGS+=("$1") ;;
    esac
    shift
done
[[ -n "${MODE}" ]] || { sed -n '3,17p' "$0"; exit 2; }

aa_init "${SCRIPT_DIR}" || exit 1
tp_init "${REPO_DIR}" || exit 1

selected() {   # 0 if <name> is listed under kilo_third_party: in config.yaml
    local s
    [[ -v CFG_KILO_THIRD_PARTY_LIST[@] ]] || return 1
    for s in "${CFG_KILO_THIRD_PARTY_LIST[@]}"; do [[ "${s}" == "$1" ]] && return 0; done
    return 1
}

case "${MODE}" in
list)
    say "Third-party sources (${TP_LOCK})"
    printf '  cache: %s\n\n' "${TP_CACHE}"
    printf '  %-16s %-12s %-6s %-9s %-9s %s\n' NAME PIN KIND CACHED SELECTED INSTALLED
    manifest="${TP_CACHE}/installed.manifest"
    for n in $(tp_names); do
        tp_load "${n}" || continue
        c=no;  tp_cached "${n}" && c=yes
        s=no;  selected "${n}" && s=yes
        [[ "${TP_KIND}" == app ]] && s='(app)'
        i='-'
        if [[ -r "${manifest}" ]]; then
            pin="$(awk -v n="${n}" '$2 == n {print $3; exit}' "${manifest}")"
            if [[ -n "${pin}" ]]; then
                [[ "${pin}" == "${TP_COMMIT}" ]] && i=yes || i="old ${pin:0:7}"
            fi
        fi
        printf '  %-16s %-12s %-6s %-9s %-9s %s\n' "${n}" "${TP_COMMIT:0:12}" "${TP_KIND}" "${c}" "${s}" "${i}"
    done
    printf '\n  select in config.yaml (kilo_third_party:), then run install_kilo_kit.sh\n'
    ;;

fetch)
    if [[ ${#ARGS[@]} -eq 0 ]]; then
        [[ -v CFG_KILO_THIRD_PARTY_LIST[@] ]] && ARGS=("${CFG_KILO_THIRD_PARTY_LIST[@]}")
    fi
    if [[ ${#ARGS[@]} -eq 0 ]]; then
        warn "nothing selected in config.yaml (kilo_third_party:) and no names given"
        exit 0
    fi
    say "Fetching pinned commits into ${TP_CACHE}"
    rc=0
    for n in "${ARGS[@]}"; do
        if tp_fetch "${n}"; then ok "${n} ${TP_COMMIT:0:12}  ${TP_DIR}"; else rc=1; fi
    done
    exit "${rc}"
    ;;

bump)
    [[ ${#ARGS[@]} -ge 1 ]] || { bad "usage: third_party.sh --bump <name> [ref]"; exit 2; }
    name="${ARGS[0]}"; ref="${ARGS[1]:-HEAD}"
    tp_load "${name}" || exit 1
    old="${TP_COMMIT}"
    say "Bump ${name}"
    new="$(tp_resolve "${TP_URL}" "${ref}")" || { bad "cannot resolve '${ref}' at ${TP_URL}"; exit 1; }
    printf '  pinned:  %s\n  target:  %s  (%s)\n' "${old}" "${new}" "${ref}"
    if [[ "${new}" == "${old}" ]]; then ok "already pinned there"; exit 0; fi

    tp_fetch "${name}" "${old}" || exit 1; olddir="${TP_DIR}"
    tp_fetch "${name}" "${new}" || exit 1; newdir="${TP_DIR}"
    tp_load "${name}" || exit 1

    report="${TP_CACHE}/${name}/bump-${old:0:7}-to-${new:0:7}.diff"
    : > "${report}"
    say "What changes in the installed paths"
    for p in "${TP_PATHS[@]}"; do
        if [[ ! -e "${newdir}/${p}" ]]; then
            bad "path '${p}' does not exist in ${new:0:12} — update the lock line by hand"
            exit 1
        fi
        diff -ruN "${olddir}/${p}" "${newdir}/${p}" >> "${report}"
    done
    if [[ ! -s "${report}" ]]; then
        ok "no changes in the installed paths"
    else
        # per-file +/- counts, then the first lines; the full diff is kept
        awk '/^\+\+\+ /{f=$2; sub(/.*\/'"${new}"'\//, "", f)}
             /^\+[^+]/{a[f]++} /^-[^-]/{d[f]++}
             END {for (k in a) printf "    %-60s +%d -%d\n", k, a[k], d[k]+0
                  for (k in d) if (!(k in a)) printf "    %-60s +0 -%d\n", k, d[k]}' "${report}" | sort
        printf '\n  full diff (%s lines): %s\n' "$(wc -l < "${report}")" "${report}"
    fi
    # our patches must still apply to the new commit
    if [[ -d "${TP_PATCHES}/${name}" ]]; then
        TP_COMMIT="${new}"
        tp_stage "${name}" "${TP_CACHE}/.stage/bump-${name}" && ok "KILO/patches/${name} still applies" || exit 1
        rm -rf "${TP_CACHE}/.stage/bump-${name}"
    fi

    if [[ "${YES}" != true ]]; then
        printf '\n  Rewrite the pin in %s? [y/N] ' "$(basename "${TP_LOCK}")"
        read -r answer
        [[ "${answer}" == [yY]* ]] || { warn "lock unchanged"; exit 0; }
    fi
    # replace the SHA on this source's line only
    tmp="${TP_LOCK}.tmp.$$"
    awk -v n="${name}" -v o="${old}" -v w="${new}" \
        '$1 == n && index($0, o) {sub(o, w)} {print}' "${TP_LOCK}" > "${tmp}" && mv "${tmp}" "${TP_LOCK}"
    tp_load "${name}" && [[ "${TP_COMMIT}" == "${new}" ]] || { bad "lock rewrite failed"; exit 1; }
    ok "pinned ${name} at ${new:0:12}"
    printf '  next: review, commit KILO/third_party.lock, re-run SCRIPTS/install_kilo_kit.sh\n'
    ;;
esac
