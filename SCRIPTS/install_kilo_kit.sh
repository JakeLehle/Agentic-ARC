#!/bin/bash
# =============================================================================
# install_kilo_kit.sh — install the agent kit into Kilo: skills + "brain" memory
#
# Copies KILO/skills/ into Kilo's global skills dir, installs the third-party
# skills selected in config.yaml (pinned in KILO/third_party.lock), installs the
# agents in KILO/agents/ and the plugins in KILO/plugin/, installs the brain MCP server (KILO/mcp/brain/),
# registers it in ~/.config/kilo/kilo.jsonc (comments preserved, original backed
# up), and adds KILO/AGENTS.global.md to Kilo's global AGENTS.md.
# Run it once after setup step 5, and again after a git pull.
# Idempotent — re-run any time. $HOME is shared storage, so one install serves
# every node.
#
#   install_kilo_kit.sh              install / update
#   install_kilo_kit.sh --check      report what would change, change nothing
#   install_kilo_kit.sh --uninstall  remove skills + server (keeps memory DB and config)
#   install_kilo_kit.sh --models     only add the models from KILO/kilo.example.jsonc
#                                    that kilo.jsonc lacks (with --check: list them)
#   install_kilo_kit.sh --drop-model ollama/NAME
#                                    remove one model from kilo.jsonc's list (backed up;
#                                    refuses the model or small_model in use)
#
# Paths come from the "Agent kit" section of ../config.yaml. As with the
# ollama_env_* keys, a variable already set in the environment wins:
#   KILO_CONFIG_DIR   (kilo_config_dir)  default ~/.config/kilo
#   KILO_SKILLS_DIR   (kilo_skills_dir)  default ~/.kilo/skills
#   BRAIN_PYTHON      (brain_python)     default: system python3 if 3.6+
#   BRAIN_DB          (brain_db)         default ~/.local/share/kilo-brain/brain.db
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "${SCRIPT_DIR}")"
KIT_DIR="${REPO_DIR}/KILO"
# shellcheck source=lib_config.sh
source "${SCRIPT_DIR}/lib_config.sh" || { echo "cannot source lib_config.sh" >&2; exit 1; }
# shellcheck source=lib_third_party.sh
source "${SCRIPT_DIR}/lib_third_party.sh" || { echo "cannot source lib_third_party.sh" >&2; exit 1; }

DRY=0; MODE=install; DROP=''
while [[ $# -gt 0 ]]; do
  a="$1"; shift
  case "$a" in
    --check|--dry-run) DRY=1 ;;
    --uninstall)       MODE=uninstall ;;
    --models)          MODE=models ;;
    --drop-model)      MODE=models; DROP="${1:-}"; shift || true
                       [[ "$DROP" == */* ]] || { echo "--drop-model needs provider/name, e.g. ollama/qwen3.8-128k" >&2; exit 2; } ;;
    -h|--help)         sed -n '3,28p' "$0"; exit 0 ;;
    *)                 echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

aa_init "${SCRIPT_DIR}" || exit 1
[[ -d "${KIT_DIR}/skills" ]] || { bad "kit not found at ${KIT_DIR} — run this from a full clone"; exit 1; }

# environment > config.yaml > default
CFG_DIR="${KILO_CONFIG_DIR:-$(aa_cfg kilo_config_dir "${XDG_CONFIG_HOME:-${AA_HOME}/.config}/kilo")}"
SKILLS_DIR="${KILO_SKILLS_DIR:-$(aa_cfg kilo_skills_dir "${AA_HOME}/.kilo/skills")}"
BRAIN_PYTHON="${BRAIN_PYTHON:-$(aa_cfg brain_python '')}"
BRAIN_DB="${BRAIN_DB:-$(aa_cfg brain_db '')}"
[[ -n "${BRAIN_DB}" ]] && export BRAIN_DB      # so the smoke test uses the same database

# Backups live OUTSIDE the skills dir: Kilo scans every folder in it, and a
# "name.bak" copy would load as a duplicate skill whose name mismatches its folder.
BACKUP_DIR="${AA_HOME}/.kilo/backups/$(date +%Y%m%d-%H%M%S)"
MCP_DIR="${AA_HOME}/.kilo/mcp/brain"
SERVER="${MCP_DIR}/brain_server.py"
TS="$(date +%Y%m%d-%H%M%S)"
RETIRED_SKILLS="server-recon safe-server-changes test-project debug-service deploy-service"

do_()  { if [[ "$DRY" == 1 ]]; then echo "  [check] would run: $*"; else "$@"; fi; }

printf '  config:    %s\n' "${AA_CONFIG_FILE}"
printf '  kit:       %s\n' "${KIT_DIR}"

SKILLS=$(cd "$KIT_DIR/skills" && ls -d */ | tr -d '/')

# Third-party skills (KILO/third_party.lock, selected by kilo_third_party: in
# config.yaml) and our agent files are tracked in manifests, so a skill or agent
# deselected later is removed — and only things this installer put there.
tp_init "${REPO_DIR}" || exit 1
TP_MANIFEST="${TP_CACHE}/installed.manifest"          # <skill dir> <source> <commit>
AGENTS_DIR="${CFG_DIR}/agents"
AGENTS_MANIFEST="${AA_HOME}/.kilo/agents.manifest"    # <agent file name>
PLUGIN_DIR="${CFG_DIR}/plugin"
PLUGIN_MANIFEST="${AA_HOME}/.kilo/plugins.manifest"   # <plugin file name>

backup() {   # backup <path>  -> moves it under $BACKUP_DIR, keeping its name
  do_ mkdir -p "$BACKUP_DIR"
  do_ mv "$1" "$BACKUP_DIR/"
  warn "moved $(basename "$1") to $BACKUP_DIR/"
}

# Single files (agents, plugins) go into a folder that may hold the user's own files,
# so a manifest records which ones are ours; only those are ever replaced or removed.
files_uninstall() {   # files_uninstall <kind> <dest dir> <manifest>
  local f
  [[ -r "$3" ]] || return 0
  while read -r f; do
    [[ -f "$2/$f" ]] && do_ rm -f "$2/$f" && ok "removed $1 ${f%.*}"
  done < "$3"
  do_ rm -f "$3"
}
files_install() {     # files_install <kind> <dest dir> <manifest> [file...]
  local kind="$1" dir="$2" manifest="$3" f name dest new
  shift 3
  do_ mkdir -p "$dir"
  new="$(mktemp)"
  for f in "$@"; do
    name="$(basename "$f")"; dest="$dir/$name"
    if [[ -f "$dest" ]] && cmp -s "$f" "$dest"; then ok "${name%.*} (unchanged)"
    else
      if [[ -f "$dest" ]] && ! grep -qx "$name" "$manifest" 2>/dev/null; then
        backup "$dest"          # someone else's file with the same name
      fi
      do_ cp "$f" "$dest"; ok "${name%.*}"
    fi
    echo "$name" >> "$new"
  done
  if [[ -r "$manifest" ]]; then
    while read -r name; do
      grep -qx "$name" "$new" && continue
      [[ -f "$dir/$name" ]] && { do_ rm -f "$dir/$name"; warn "removed $kind ${name%.*} (no longer selected)"; }
    done < "$manifest"
  fi
  if [[ "$DRY" == 1 ]]; then rm -f "$new"
  else mkdir -p "$(dirname "$manifest")" && sort -u "$new" > "$manifest" && rm -f "$new"; fi
}

# --------------------------------------------------------------------------- uninstall
if [[ "$MODE" == uninstall ]]; then
  say "Uninstalling the agent kit"
  for s in $SKILLS; do [[ -d "$SKILLS_DIR/$s" ]] && do_ rm -rf "$SKILLS_DIR/$s" && ok "removed skill $s"; done
  [[ -d "$MCP_DIR" ]] && do_ rm -rf "$MCP_DIR" && ok "removed $MCP_DIR"
  if [[ -r "$TP_MANIFEST" ]]; then
    while read -r s n _; do
      [[ -d "$SKILLS_DIR/$s" ]] && do_ rm -rf "$SKILLS_DIR/$s" && ok "removed third-party skill $s ($n)"
    done < "$TP_MANIFEST"
    do_ rm -f "$TP_MANIFEST"
  fi
  files_uninstall agent "$AGENTS_DIR" "$AGENTS_MANIFEST"
  files_uninstall plugin "$PLUGIN_DIR" "$PLUGIN_MANIFEST"
  warn "Left in place: the memory DB (~/.local/share/kilo-brain/), the 'brain' entry in"
  warn "$CFG_DIR/kilo.json(c), and the agent-kit block in $CFG_DIR/AGENTS.md."
  exit 0
fi

# --------------------------------------------------------------------------- models
# Model entries in KILO/kilo.example.jsonc that kilo.jsonc lacks. Only adds; your
# existing entries, model/small_model and comments are left alone (kilo_models.py).
models_sync() {   # models_sync <python> [--check] [--fixes]
  local line out
  out="$("$1" "${SCRIPT_DIR}/kilo_models.py" --example "${KIT_DIR}/kilo.example.jsonc" \
         --config-dir "$CFG_DIR" ${DROP:+--drop "$DROP"} "${@:2}")"
  while IFS= read -r line; do
    case "$line" in
      OK\ *)     ok "${line#OK }" ;;
      DROP\ *)   printf '  removing: %s\n' "${line#DROP }" ;;
      ADD\ *)    printf '  %s %s\n' "$([[ "$*" == *--check* ]] && echo 'missing:' || echo 'adding: ')" "${line#ADD }" ;;
      SET\ *)    printf '  setting:  %s\n' "${line#SET }" ;;
      NOTE\ *)   warn "${line#NOTE }" ;;
      MANUAL\ *) warn "${line#MANUAL }" ;;
      *)         [[ -n "$line" ]] && printf '      %s\n' "$line" ;;
    esac
  done <<< "$out"
}

if [[ "$MODE" == models ]]; then
  say "Models -> $CFG_DIR (from KILO/kilo.example.jsonc)"
  MPY=''
  for cand in "${BRAIN_PYTHON:-}" /usr/bin/python3 "$(command -v python3 2>/dev/null || true)"; do
    [[ -n "$cand" && -x "$cand" ]] && "$cand" -c 'import sys; sys.exit(sys.version_info < (3, 6))' 2>/dev/null \
      && { MPY="$cand"; break; }
  done
  [[ -n "$MPY" ]] || { bad "no python3 >= 3.6 found"; exit 1; }
  models_sync "$MPY" $([[ "$DRY" == 1 ]] && echo --check)
  if [[ "$DRY" == 0 ]]; then
    printf '\n  Kilo reads this at start. Restart kilo remote (screen -S kilo -X quit, then\n'
    printf '  start_ai_session.sh --headless) and open a new session in the app.\n'
    [[ -n "$DROP" ]] || printf '  Ollama models also need their variant: start_ai_session.sh creates it once\n'
    [[ -n "$DROP" ]] || printf '  the base model is pulled.\n'
  fi
  exit 0
fi

# --------------------------------------------------------------------------- python
# Prefer the system python3: it does not disappear when a conda env is removed or
# rebuilt. The server needs only the standard library and runs on Python 3.6+
# (RHEL 8's /usr/bin/python3 is 3.6).
say "Checking prerequisites"
PY=''
for cand in "${BRAIN_PYTHON:-}" /usr/bin/python3 /usr/local/bin/python3 "$(command -v python3 2>/dev/null || true)"; do
  [[ -n "$cand" && -x "$cand" ]] || continue
  if "$cand" -c 'import sys, sqlite3; sys.exit(0 if sys.version_info >= (3, 6) else 1)' 2>/dev/null; then
    PY="$cand"; break
  fi
done
if [[ -z "$PY" ]]; then
  bad "no python3 >= 3.6 with sqlite3 found"
  bad "fix: set brain_python in ${AA_CONFIG_FILE} (any conda env's python3 works)"
  exit 1
fi
ok "$("$PY" -V 2>&1) at $PY"
case "$PY" in
  */envs/*|*conda*|*mamba*|*miniforge*)
    warn "this python lives in a conda install: if that env is removed, brain stops starting."
    warn "set brain_python: /usr/bin/python3 in config.yaml and re-run, if the system one is 3.6+" ;;
esac
if "$PY" -c 'import sqlite3; c=sqlite3.connect(":memory:"); c.execute("create virtual table t using fts5(x)")' 2>/dev/null; then
  ok "SQLite FTS5 available (ranked full-text search)"
else
  warn "SQLite FTS5 not available: memory search falls back to simple keyword matching"
fi
command -v kilo >/dev/null 2>&1 && ok "kilo CLI: $(kilo --version 2>/dev/null | head -n1)" \
  || warn "kilo CLI not on PATH here (normal outside the agentic-arc env)"

# --------------------------------------------------------------------------- MCP server
say "Installing brain MCP server -> $SERVER"
do_ mkdir -p "$MCP_DIR"
do_ install -m 0755 "$KIT_DIR/mcp/brain/brain_server.py" "$SERVER"
ok "server installed"

# --------------------------------------------------------------------------- skills
say "Installing skills -> $SKILLS_DIR"
do_ mkdir -p "$SKILLS_DIR"
for s in $RETIRED_SKILLS; do
  [[ -d "$SKILLS_DIR/$s" ]] && { backup "$SKILLS_DIR/$s"; warn "retired skill '$s' (replaced by the HPC skills)"; }
done
for s in $SKILLS; do
  dest="$SKILLS_DIR/$s"
  if [[ -d "$dest" ]]; then
    # __pycache__: written when a skill's scripts run; not a change worth a backup
    if diff -rq -x __pycache__ "$KIT_DIR/skills/$s" "$dest" >/dev/null 2>&1; then ok "$s (unchanged)"; continue; fi
    backup "$dest"
  fi
  do_ cp -R "$KIT_DIR/skills/$s" "$dest"
  [[ -d "$KIT_DIR/skills/$s/scripts" ]] && do_ chmod +x "$dest"/scripts/*
  ok "$s"
done
# Old installs put backups inside the skills dir; move them out so Kilo stops loading them.
for b in "$SKILLS_DIR"/*.bak-*; do [[ -d "$b" ]] && backup "$b"; done

# --------------------------------------------------------------------------- third-party skills
# Each selected source is fetched at its pinned commit (or taken from the cache),
# staged with our KILO/patches applied, and its skill folders copied in. A source
# that cannot be fetched keeps whatever version was installed before.
say "Third-party skills (pinned in KILO/third_party.lock)"
TP_WANT=()
[[ -v CFG_KILO_THIRD_PARTY_LIST[@] ]] && TP_WANT=("${CFG_KILO_THIRD_PARTY_LIST[@]}")
[[ ${#TP_WANT[@]} -eq 0 ]] && printf '  none selected (kilo_third_party: in config.yaml)\n'
declare -A OURS=()
for s in $SKILLS; do OURS[$s]=1; done
TP_NEW="$(mktemp)"
keep_previous() {   # carry a source's old manifest lines over (fetch/stage failed)
  [[ -r "$TP_MANIFEST" ]] && awk -v n="$1" '$2 == n' "$TP_MANIFEST" >> "$TP_NEW"
  return 0
}
for n in "${TP_WANT[@]}"; do
  tp_load "$n" || { warn "skipping '$n'"; continue; }
  if [[ "$TP_KIND" != skill ]]; then
    warn "$n is kind '$TP_KIND': it has its own installer (e.g. SCRIPTS/install_colibri.sh)"
    continue
  fi
  if [[ "$DRY" == 1 ]]; then
    if tp_cached "$n"; then echo "  [check] would install $n ${TP_COMMIT:0:12} from the cache"
    else echo "  [check] would fetch and install $n ${TP_COMMIT:0:12}"; fi
    keep_previous "$n"; continue
  fi
  if ! tp_fetch "$n"; then
    warn "$n: not updated (no network and no cached copy); keeping any installed version"
    keep_previous "$n"; continue
  fi
  stage="${TP_CACHE}/.stage/$n"
  if ! tp_stage "$n" "$stage"; then keep_previous "$n"; continue; fi
  while read -r skill path; do
    if [[ -n "${OURS[$skill]:-}" ]]; then
      bad "$n: '$skill' has the same name as one of our skills; not installed"; continue
    fi
    src="$stage/$path"
    if [[ "$(basename "$path")" == SKILL.md ]]; then     # a lone SKILL.md becomes a folder
      mkdir -p "$stage/.as-dir/$skill" && cp "$src" "$stage/.as-dir/$skill/SKILL.md"
      src="$stage/.as-dir/$skill"
    fi
    if [[ ! -f "$src/SKILL.md" ]]; then bad "$n: no SKILL.md in $path"; continue; fi
    declared="$(tp_skill_name "$src/SKILL.md")"
    if [[ "$declared" != "$skill" ]]; then
      bad "$n: $path declares name '$declared' but installs as '$skill'; Kilo needs them equal"; continue
    fi
    dest="$SKILLS_DIR/$skill"
    if [[ -d "$dest" ]] && diff -rq "$src" "$dest" >/dev/null 2>&1; then
      ok "$skill ($n, unchanged)"
    else
      [[ -d "$dest" ]] && backup "$dest"
      cp -R "$src" "$dest"
      ok "$skill ($n ${TP_COMMIT:0:7}, $TP_LICENCE)"
    fi
    printf '%s %s %s\n' "$skill" "$n" "$TP_COMMIT" >> "$TP_NEW"
  done < <(tp_skill_targets)
  rm -rf "$stage"
done
# Skills we installed earlier whose source is no longer selected
if [[ -r "$TP_MANIFEST" ]]; then
  while read -r s n _; do
    grep -q "^$s " "$TP_NEW" && continue
    if [[ -d "$SKILLS_DIR/$s" ]]; then backup "$SKILLS_DIR/$s"; warn "removed $s ($n is no longer selected)"; fi
  done < "$TP_MANIFEST"
fi
if [[ "$DRY" == 1 ]]; then rm -f "$TP_NEW"
else mkdir -p "$TP_CACHE" && sort -u "$TP_NEW" > "$TP_MANIFEST" && rm -f "$TP_NEW"; fi

# --------------------------------------------------------------------------- agents, plugins
# KILO/agents/*.md -> ~/.config/kilo/agents/: the helpers the main agent can launch.
# KILO/plugin/*.ts -> ~/.config/kilo/plugin/: dev-loop (briefing, review reminder),
# progress-check and walltime; each has a switch in config.yaml (aa_kit_plugins).
shopt -s nullglob
say "Agents -> $AGENTS_DIR"
files_install agent "$AGENTS_DIR" "$AGENTS_MANIFEST" "$KIT_DIR"/agents/*.md
say "Plugins -> $PLUGIN_DIR"
PLUGINS=()
for f in $(aa_kit_plugins); do PLUGINS+=("$KIT_DIR/plugin/$f"); done
[[ ${#PLUGINS[@]} -eq 0 ]] && printf '  none (all switched off in config.yaml)\n'
# The plugins call scripts of this repo; this tells them where it is.
[[ "$DRY" == 1 ]] || { mkdir -p "${AA_HOME}/.agentic-arc" && printf '%s\n' "$REPO_DIR" > "${AA_HOME}/.agentic-arc/dir"; }
files_install plugin "$PLUGIN_DIR" "$PLUGIN_MANIFEST" "${PLUGINS[@]}"
shopt -u nullglob

# --------------------------------------------------------------------------- kilo config
say "Registering the MCP server in Kilo's global config ($CFG_DIR)"
do_ mkdir -p "$CFG_DIR"
CFG_OUT=$(DRY="$DRY" CFG_DIR="$CFG_DIR" SERVER="$SERVER" PY="$PY" TS="$TS" BRAIN_DB_CFG="${BRAIN_DB}" "$PY" - <<'PYEOF'
import json, os, re, shutil, sys
cfg_dir, server, py, ts = os.environ["CFG_DIR"], os.environ["SERVER"], os.environ["PY"], os.environ["TS"]
dry = os.environ["DRY"] == "1"

entry = {"type": "local", "command": [py, server], "enabled": True,
         "environment": {"BRAIN_AGENT": "kilo"}, "timeout": 10000}
if os.environ.get("BRAIN_DB_CFG"):
    entry["environment"]["BRAIN_DB"] = os.environ["BRAIN_DB_CFG"]
perms = {"brain_context": "allow", "brain_search": "allow", "brain_list": "allow",
         "brain_save": "allow", "brain_update": "allow", "brain_log_session": "allow",
         "brain_forget": "ask"}

def scan(text):
    """Yield (index, char, in_code) skipping strings/comments; used to strip and to locate."""
    i, n, in_str = 0, len(text), False
    while i < n:
        c = text[i]
        if in_str:
            if c == "\\":
                yield i, c, False; i += 1
                if i < n: yield i, text[i], False
                i += 1; continue
            if c == '"': in_str = False
            yield i, c, False; i += 1; continue
        if c == '"':
            in_str = True; yield i, c, False; i += 1; continue
        if text.startswith("//", i):
            j = text.find("\n", i); i = n if j < 0 else j; continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        yield i, c, True; i += 1

def strip_jsonc(text):
    out, i, n, in_str = [], 0, len(text), False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1]); i += 2; continue
            if c == '"': in_str = False
            i += 1; continue
        if c == '"':
            in_str = True; out.append(c); i += 1; continue
        if text.startswith("//", i):
            j = text.find("\n", i); i = n if j < 0 else j; continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        out.append(c); i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))

def _skip(text, i):
    """Skip whitespace and comments from i; return the next significant index."""
    n = len(text)
    while i < n:
        if text[i] in " \t\r\n": i += 1
        elif text.startswith("//", i):
            j = text.find("\n", i); i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2); i = n if j < 0 else j + 2
        else: break
    return i

def _string_end(text, i):
    """i at an opening quote; return the index of the closing quote."""
    j = i + 1
    while j < len(text) and text[j] != '"':
        j += 2 if text[j] == "\\" else 1
    return j

def _close(text, i):
    """i at '{' or '['; return the index of its matching close (strings/comments skipped)."""
    depth, n = 0, len(text)
    while i < n:
        i2 = _skip(text, i)
        if i2 != i: i = i2; continue
        c = text[i]
        if c == '"': i = _string_end(text, i) + 1; continue
        if c in "{[": depth += 1
        elif c in "}]":
            depth -= 1
            if depth == 0: return i
        i += 1
    return None

def find_value_span(text, path):
    """(start, end) of the OBJECT value at key path, e.g. ["mcp", "brain"]; end is
    the closing brace's index. None if absent or not an object. Comments are skipped."""
    keys, i, n = [], 0, len(text)          # keys: path of the object we are inside
    while i < n:
        i2 = _skip(text, i)
        if i2 != i: i = i2; continue
        c = text[i]
        if c == '"':
            j = _string_end(text, i)
            token, k = text[i + 1:j], _skip(text, j + 1)
            if k < n and text[k] == ":":
                v = _skip(text, k + 1)
                if v < n and text[v] == "{":
                    if keys[1:] + [token] == path:
                        return v, _close(text, v)
                    keys.append(token); i = v + 1; continue
            i = j + 1; continue
        if c in "{[": keys.append(None)
        elif c in "}]" and keys: keys.pop()
        i += 1
    return None

def indent_json(obj, pad):
    return json.dumps(obj, indent=2).replace("\n", "\n" + pad)

def snippet(with_perm=True):
    d = {"mcp": {"brain": entry}}
    if with_perm: d["permission"] = perms
    return json.dumps(d, indent=2)

def perm_lines():
    return "\n".join('    "%s": "%s",' % kv for kv in perms.items())

def write(path, text):
    if not dry:
        with open(path, "w") as f: f.write(text)

names = ["kilo.jsonc", "kilo.json", "opencode.jsonc", "opencode.json", "config.json"]
existing = [f for f in names if os.path.exists(os.path.join(cfg_dir, f))]

if not existing:
    path = os.path.join(cfg_dir, "kilo.json")
    data = {"$schema": "https://app.kilo.ai/config.json", "mcp": {"brain": entry}, "permission": perms}
    write(path, json.dumps(data, indent=2) + "\n")
    print("OK created " + path); sys.exit(0)

target = os.path.join(cfg_dir, existing[0])
raw = open(target).read()
try:
    data = json.loads(strip_jsonc(raw)) if raw.strip() else {}
except ValueError as e:
    print("MANUAL %s does not parse (%s) - Kilo may be ignoring it. Fix it, then add:\n%s" % (target, e, snippet()))
    sys.exit(0)

mcp = data.get("mcp")
if (isinstance(mcp, dict) and isinstance(mcp.get("brain"), dict)
        and mcp["brain"].get("command") == entry["command"]
        and (mcp["brain"].get("environment") or {}).get("BRAIN_DB") == entry["environment"].get("BRAIN_DB")):
    print("OK already registered in " + target); sys.exit(0)

has_comments = raw != strip_jsonc(raw) or target.endswith(".jsonc")
perm = data.get("permission")

if not has_comments:
    data.setdefault("mcp", {})["brain"] = entry
    if perm is None: data["permission"] = dict(perms)
    elif isinstance(perm, dict):
        for k, v in perms.items(): perm.setdefault(k, v)
    if not dry: shutil.copy2(target, target + ".bak-" + ts)
    write(target, json.dumps(data, indent=2) + "\n")
    print("OK updated %s (backup: %s.bak-%s)" % (target, os.path.basename(target), ts)); sys.exit(0)

# JSONC with comments: edit the text in place so comments survive. Every edit is
# validated by re-parsing; on any doubt nothing is written.
new, action = raw, "added brain to"
brace = next((i for i, c, code in scan(raw) if code and c == "{"), None)
if brace is None:
    print("MANUAL could not find the opening { in %s. Add:\n%s" % (target, snippet())); sys.exit(0)
if mcp is None:
    block = '\n  // brain: shared long-term memory MCP (Agentic-ARC agent kit)\n  "mcp": ' + \
            indent_json({"brain": entry}, "  ") + ","
    new = new[:brace + 1] + block + new[brace + 1:]
elif isinstance(mcp, dict):
    bspan = find_value_span(new, ["mcp", "brain"])
    if bspan and bspan[1] is not None:                 # replace the existing brain entry
        new = new[:bspan[0]] + indent_json(entry, "    ") + new[bspan[1] + 1:]
        action = "updated brain in"
    elif "brain" in mcp:
        print("MANUAL %s has an \"mcp.brain\" entry that is not an object; replace it with:\n%s"
              % (target, indent_json(entry, "  "))); sys.exit(0)
    else:                                              # add beside the user's other servers
        mspan = find_value_span(new, ["mcp"])
        if not mspan:
            print("MANUAL could not locate \"mcp\" in %s. Add inside it:\n  \"brain\": %s,"
                  % (target, indent_json(entry, "  "))); sys.exit(0)
        new = new[:mspan[0] + 1] + '\n    // brain: shared long-term memory (Agentic-ARC agent kit)\n    "brain": ' + \
              indent_json(entry, "    ") + "," + new[mspan[0] + 1:]
else:
    print("MANUAL \"mcp\" in %s is not an object; nothing changed." % target); sys.exit(0)

perm_note = ""
if perm is None:
    brace = next((i for i, c, code in scan(new) if code and c == "{"), None)
    new = new[:brace + 1] + '\n  "permission": ' + indent_json(perms, "  ") + "," + new[brace + 1:]
elif isinstance(perm, dict):
    # Add only the missing brain_* keys, at the start of the block. Order does not
    # matter for exact tool names (only overlapping patterns are order-sensitive).
    missing = [k for k in perms if k not in perm]
    if missing:
        pspan = find_value_span(new, ["permission"])
        if not pspan:
            perm_note = "\nNOTE add these to your \"permission\" block so memory tools don't prompt:\n" + perm_lines()
        else:
            lines = "".join('\n    "%s": "%s",' % (k, perms[k]) for k in missing)
            new = new[:pspan[0] + 1] + "\n    // brain memory tools (Agentic-ARC agent kit)" + lines + new[pspan[0] + 1:]
else:
    perm_note = "\nNOTE top-level \"permission\" is %r, so brain_* entries were not added (Kilo will prompt)." % (perm,)

try:
    check = json.loads(strip_jsonc(new))
    assert check["mcp"]["brain"] == entry, "brain entry not as intended"
    for k, v in (mcp or {}).items():
        if k != "brain":
            assert check["mcp"][k] == v, "mcp server %s changed" % k
    if isinstance(perm, dict):
        for k, v in perm.items():
            assert check["permission"][k] == v, "existing permission %s changed" % k
        if not perm_note:
            assert all(k in check["permission"] for k in perms)
    for k in data:
        if k not in ("mcp", "permission"):
            assert check[k] == data[k], "key %s changed" % k
except Exception as e:
    print("MANUAL automatic edit of %s failed validation (%s); nothing changed. Add:\n%s" % (target, e, snippet()))
    sys.exit(0)
if not dry: shutil.copy2(target, target + ".bak-" + ts)
write(target, new)
print("OK %s %s, comments preserved (backup: %s.bak-%s)%s"
      % (action, target, os.path.basename(target), ts, perm_note))
PYEOF
)
while IFS= read -r line; do
  case "$line" in
    OK\ *)     ok "${line#OK }" ;;
    MANUAL\ *) warn "${line#MANUAL }" ;;
    NOTE\ *)   warn "${line#NOTE }" ;;
    *)         printf '      %s\n' "$line" ;;
  esac
done <<< "$CFG_OUT"

say "Model settings"
models_sync "$PY" --fixes $([[ "$DRY" == 1 ]] && echo --check)

if [[ "$DRY" == 0 ]]; then
  MISSING="$("$PY" "${SCRIPT_DIR}/kilo_models.py" --example "${KIT_DIR}/kilo.example.jsonc" \
             --config-dir "$CFG_DIR" --check | grep -c '^ADD ' || true)"
  [[ "${MISSING:-0}" -gt 0 ]] && warn "${MISSING} model(s) in kilo.example.jsonc are not in your config: run $(basename "$0") --models"
fi

# --------------------------------------------------------------------------- global AGENTS.md
say "Agent instructions -> $CFG_DIR/AGENTS.md"
AG="$CFG_DIR/AGENTS.md"
if [[ "$DRY" == 1 ]]; then
  echo "  [check] would insert/refresh the agent-kit block in $AG"
else
  AG="$AG" BLOCK="$KIT_DIR/AGENTS.global.md" TS="$TS" "$PY" - <<'PYEOF'
import io, os, re, shutil
ag = os.environ["AG"]
block = io.open(os.environ["BLOCK"], encoding="utf-8").read().strip() + "\n"
cur = io.open(ag, encoding="utf-8").read() if os.path.exists(ag) else u""
pat = re.compile(r"<!-- kilo-agent-kit:begin.*?<!-- kilo-agent-kit:end -->\n?", re.S)
new = pat.sub(lambda m: block, cur) if pat.search(cur) else ((cur.rstrip() + "\n\n") if cur.strip() else "") + block
if new != cur:
    if cur: shutil.copy2(ag, ag + ".bak-" + os.environ["TS"])
    io.open(ag, "w", encoding="utf-8").write(new)
    print("  [ok] AGENTS.md updated")
else:
    print("  [ok] AGENTS.md already up to date")
PYEOF
fi

# --------------------------------------------------------------------------- smoke test
if [[ "$DRY" == 0 ]]; then
  say "Smoke-testing the MCP server"
  OUT=$(printf '%s\n%s\n%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"installer","version":"0"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | "$PY" "$SERVER" 2>/dev/null || true)
  if grep -q '"log_session"' <<< "$OUT"; then ok "server answers MCP initialize + tools/list"
  else bad "server did not respond as expected:"; echo "$OUT"; fi
  "$PY" "$SERVER" --cli stats | sed 's/^/      /'
fi

say "Done"
cat <<EOF
  Skills:      ${SKILLS_DIR}/  ($(echo $SKILLS | wc -w) skills)
  MCP server:  ${SERVER}  (Kilo name "brain", run by ${PY})
  Helpers:     $(wc -l < "$AGENTS_MANIFEST" 2>/dev/null || echo 0) agents; plugins: $(sed 's/\.ts$//' "$PLUGIN_MANIFEST" 2>/dev/null | paste -sd, | sed 's/,/, /g')
  Memory DB:   ${BRAIN_DB:-${AA_HOME}/.local/share/kilo-brain/brain.db}

Next (README, setup step 7):
  1. Start a session: SCRIPTS/start_ai_session.sh   (already running? /reload in Kilo)
  2. Check: kilo mcp list   -> brain connected;   ask Kilo "What skills do you have?"
  3. Seed cluster memory once: "Use the hpc-environment skill and save what you find."
  4. In each project: "Use project-onboarding on this repo." (then restart the session)
  Inspect memory any time:  ${PY} ${SERVER} --cli context
EOF
