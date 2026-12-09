#!/bin/bash
# =============================================================================
# lib_third_party.sh — pinned third-party sources: read the lock, fetch, cache
#
# Sourced after lib_config.sh (uses AA_HOME and the say/ok/warn/bad helpers).
# Not meant to be run directly; see third_party.sh for the command line.
#
# The lock (KILO/third_party.lock) pins every source to a FULL commit SHA. A
# fetch takes exactly that commit — never a branch — into a cache:
#
#     <cache>/<name>/<sha>/          default cache: ~/.kilo/third_party
#
# Home is shared storage on Arc, so a version is fetched once for every node.
# A cached copy is reused forever (offline installs keep working); a missing
# one is fetched; a fetch that does not produce the pinned commit is refused.
#
# Our own changes never touch the cache: KILO/patches/<name>/*.patch are applied
# to a staging copy at install time (tp_stage), and fail loudly if they no
# longer apply after a bump.
# =============================================================================

# tp_init <repo_dir>  — locate the lock, the patches and the cache
tp_init() {
    TP_REPO="$1"
    TP_LOCK="${TP_REPO}/KILO/third_party.lock"
    TP_PATCHES="${TP_REPO}/KILO/patches"
    TP_CACHE="${KILO_THIRD_PARTY_CACHE:-$(aa_cfg kilo_third_party_cache "${AA_HOME}/.kilo/third_party")}"
    if [[ ! -r "${TP_LOCK}" ]]; then
        bad "lock file not found: ${TP_LOCK}"
        return 1
    fi
}

# tp_lines — the lock's entries, comments and blank lines removed
tp_lines() {
    sed -e 's/[[:space:]]#.*$//' -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "${TP_LOCK}"
}

# tp_names [kind] — every source name, optionally only one kind
tp_names() {
    local want="${1:-}" name url commit lic kind rest
    while read -r name url commit lic kind rest; do
        [[ -z "${want}" || "${kind}" == "${want}" ]] && printf '%s\n' "${name}"
    done < <(tp_lines)
    return 0
}

# tp_load <name> — sets TP_NAME TP_URL TP_COMMIT TP_LICENCE TP_KIND TP_PATHS[]
tp_load() {
    local name url commit lic kind rest
    while read -r name url commit lic kind rest; do
        [[ "${name}" == "$1" ]] || continue
        TP_NAME="${name}"; TP_URL="${url}"; TP_COMMIT="${commit}"
        TP_LICENCE="${lic}"; TP_KIND="${kind}"
        read -r -a TP_PATHS <<< "${rest}"
        if [[ ! "${TP_COMMIT}" =~ ^[0-9a-f]{40}$ ]]; then
            bad "${name}: commit must be a full 40-character SHA, got '${TP_COMMIT}'"
            return 1
        fi
        if [[ -z "${TP_KIND}" || ${#TP_PATHS[@]} -eq 0 ]]; then
            bad "${name}: malformed lock line (want: name url commit licence kind path...)"
            return 1
        fi
        return 0
    done < <(tp_lines)
    bad "no source named '$1' in ${TP_LOCK}"
    return 1
}

# tp_dir <name> [sha] — cache directory for a source at a commit (default: pinned)
tp_dir() {
    printf '%s/%s/%s' "${TP_CACHE}" "$1" "${2:-${TP_COMMIT}}"
}

# tp_cached <name> [sha] — 0 if that commit is already in the cache
tp_cached() {
    [[ -f "$(tp_dir "$1" "${2:-}")/.tp-commit" ]]
}

# tp_resolve <url> <ref> — print the commit a ref names (HEAD, branch, tag, SHA)
tp_resolve() {
    local url="$1" ref="${2:-HEAD}" out
    if [[ "${ref}" =~ ^[0-9a-f]{40}$ ]]; then printf '%s' "${ref}"; return 0; fi
    # an annotated tag's ^{} line is the commit it points at; prefer it
    out="$(timeout 60 git ls-remote "${url}" "${ref}" "${ref}^{}" "refs/tags/${ref}^{}" 2>/dev/null)" || return 1
    [[ -n "${out}" ]] || return 1
    awk '$2 ~ /\^\{\}$/ {peeled=$1} {first = first ? first : $1} END {print peeled ? peeled : first}' <<< "${out}"
}

# tp_fetch <name> [sha] — make sure that commit is in the cache; sets TP_DIR
# Uses the lock's pin unless a SHA is given (third_party.sh --bump passes one).
tp_fetch() {
    local name="$1" sha dest tmp got
    tp_load "${name}" || return 1
    sha="${2:-${TP_COMMIT}}"
    dest="$(tp_dir "${name}" "${sha}")"
    TP_DIR="${dest}"
    if tp_cached "${name}" "${sha}"; then
        return 0
    fi
    mkdir -p "$(dirname "${dest}")" || return 1
    tmp="${dest}.partial.$$"
    rm -rf "${tmp}"
    mkdir -p "${tmp}"
    # init + fetch-by-SHA instead of clone: takes exactly one commit, shallow,
    # and works for any commit GitHub can reach (tags, old pins, not just HEAD).
    # GIT_LFS_SKIP_SMUDGE: none of these sources needs LFS objects to install.
    if ! { git -C "${tmp}" init -q \
           && git -C "${tmp}" remote add origin "${TP_URL}" \
           && GIT_LFS_SKIP_SMUDGE=1 timeout 900 git -C "${tmp}" fetch -q --depth 1 origin "${sha}" \
           && git -C "${tmp}" -c advice.detachedHead=false checkout -q FETCH_HEAD; } 2>"${tmp}.err"; then
        bad "${name}: could not fetch ${sha:0:12} from ${TP_URL}"
        sed 's/^/        /' "${tmp}.err" | tail -n 5 >&2
        rm -rf "${tmp}" "${tmp}.err"
        return 1
    fi
    rm -f "${tmp}.err"
    got="$(git -C "${tmp}" rev-parse HEAD)"
    if [[ "${got}" != "${sha}" ]]; then
        bad "${name}: fetched ${got:0:12}, but the pin is ${sha:0:12} — refusing"
        rm -rf "${tmp}"
        return 1
    fi
    # The cache keeps the files, not the history: a pin never changes, and
    # bumps compare two cached trees with diff.
    rm -rf "${tmp}/.git"
    printf '%s %s %s\n' "${sha}" "${TP_URL}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${tmp}/.tp-commit"
    if [[ -e "${dest}" ]]; then
        rm -rf "${tmp}"            # another node fetched it meanwhile
    else
        mv "${tmp}" "${dest}"
    fi
    return 0
}

# tp_skill_targets <name> — after tp_load: "<skill dir name> <path in repo>" per line
# A path ending in SKILL.md is a lone skill file: installed as a folder named
# after the source (humanizer). Anything else is a skill folder: its basename.
tp_skill_targets() {
    local p
    for p in "${TP_PATHS[@]}"; do
        if [[ "$(basename "${p}")" == "SKILL.md" ]]; then
            printf '%s %s\n' "${TP_NAME}" "${p}"
        else
            printf '%s %s\n' "$(basename "${p}")" "${p}"
        fi
    done
}

# tp_stage <name> <stage_dir> — copy the pinned paths, apply our patches
# Prints nothing on success. A patch that does not apply fails the stage.
tp_stage() {
    local name="$1" stage="$2" src p patch
    src="$(tp_dir "${name}")"
    rm -rf "${stage}"
    mkdir -p "${stage}"
    for p in "${TP_PATHS[@]}"; do
        if [[ ! -e "${src}/${p}" ]]; then
            bad "${name}: path '${p}' is not in commit ${TP_COMMIT:0:12}"
            return 1
        fi
        mkdir -p "${stage}/$(dirname "${p}")"
        cp -R "${src}/${p}" "${stage}/${p}"
    done
    if [[ -d "${TP_PATCHES}/${name}" ]]; then
        for patch in "${TP_PATCHES}/${name}"/*.patch; do
            [[ -e "${patch}" ]] || continue
            if ! (cd "${stage}" && git apply --whitespace=nowarn "${patch}") 2>/dev/null; then
                bad "${name}: patch $(basename "${patch}") no longer applies to ${TP_COMMIT:0:12}"
                bad "fix or drop it in ${TP_PATCHES}/${name}/"
                return 1
            fi
        done
    fi
    return 0
}

# tp_skill_name <SKILL.md> — the frontmatter name: value
tp_skill_name() {
    awk 'NR==1 && $0 != "---" {exit} NR>1 && $0 == "---" {exit}
         NR>1 && /^name:/ {sub(/^name:[[:space:]]*/, ""); gsub(/["'"'"']/, ""); print; exit}' "$1"
}
