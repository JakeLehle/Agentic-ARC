#!/usr/bin/env python3
"""kilo_models.py - add the model entries from KILO/kilo.example.jsonc that are
missing from Kilo's global config (~/.config/kilo/kilo.jsonc).

Only adds. A model already in your config is left exactly as it is (a different
limit.context is reported, not changed), and so are "model", "small_model",
comments and everything else. Providers you have not set up (e.g. colibri) are
reported, not added. Every edit is re-parsed and checked before the file is
written, and the original is backed up next to it.

    kilo_models.py --example KILO/kilo.example.jsonc --config-dir ~/.config/kilo [--check]

Run through install_kilo_kit.sh --models. Python 3.6+, stdlib only.
Output lines start with OK, ADD, NOTE or MANUAL (the installer colours them).
"""
import argparse
import json
import os
import re
import shutil
import sys
import time

CONFIG_NAMES = ["kilo.jsonc", "kilo.json", "opencode.jsonc", "opencode.json", "config.json"]


# --- JSONC helpers (the same rules as the brain registration in install_kilo_kit.sh)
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
    j = i + 1
    while j < len(text) and text[j] != '"':
        j += 2 if text[j] == "\\" else 1
    return j


def find_object(text, path):
    """Index of the '{' that opens the object at key path, e.g. ["provider", "ollama",
    "models"]. None if absent or not an object. Strings and comments are skipped."""
    keys, i, n = [], 0, len(text)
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
                        return v
                    keys.append(token); i = v + 1; continue
            i = j + 1; continue
        if c in "{[": keys.append(None)
        elif c in "}]" and keys: keys.pop()
        i += 1
    return None


def line_indent(text, i):
    start = text.rfind("\n", 0, i) + 1
    return re.match(r"[ \t]*", text[start:]).group(0)


def block(entries, pad):
    """Render {name: entry} as JSONC lines to go right after an object's '{'."""
    out = "\n%s// added by install_kilo_kit.sh --models" % pad
    for name, entry in entries:
        body = json.dumps(entry, indent=2).replace("\n", "\n" + pad)
        out += "\n%s%s: %s," % (pad, json.dumps(name), body)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--example", required=True)
    ap.add_argument("--config-dir", required=True)
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()

    try:
        example = json.loads(strip_jsonc(open(a.example).read()))
    except (IOError, ValueError) as e:
        print("MANUAL cannot read %s (%s)" % (a.example, e)); return 0
    ex_providers = example.get("provider") or {}

    existing = [f for f in CONFIG_NAMES if os.path.exists(os.path.join(a.config_dir, f))]
    if not existing:
        print("MANUAL no Kilo config in %s - copy %s to %s/kilo.jsonc (setup step 5)"
              % (a.config_dir, a.example, a.config_dir)); return 0
    target = os.path.join(a.config_dir, existing[0])
    raw = open(target).read()
    try:
        data = json.loads(strip_jsonc(raw)) if raw.strip() else {}
    except ValueError as e:
        print("MANUAL %s does not parse (%s) - Kilo may be ignoring it; fix it first" % (target, e))
        return 0
    mine = data.get("provider") if isinstance(data.get("provider"), dict) else {}

    # What is missing, per provider the user already has.
    plan = []                                    # (provider, [(name, entry), ...])
    for prov, pdef in ex_providers.items():
        ex_models = (pdef or {}).get("models") or {}
        if prov not in mine:
            print("NOTE provider %r is not in your config (%d models in the example); copy its block "
                  "from %s when you use it" % (prov, len(ex_models), os.path.basename(a.example)))
            continue
        have = mine[prov].get("models") if isinstance(mine[prov], dict) else None
        if not isinstance(have, dict):
            print("MANUAL provider %r has no \"models\" object; add the models from the example by hand" % prov)
            continue
        missing = [(m, e) for m, e in ex_models.items() if m not in have]
        for m, e in ex_models.items():
            if m in have and isinstance(have[m], dict):
                want = (e.get("limit") or {}).get("context")
                got = (have[m].get("limit") or {}).get("context")
                if want is not None and got != want:
                    print("NOTE %s/%s: your limit.context is %s, the example's %s (left as yours)"
                          % (prov, m, "not set" if got is None else got, want))
        if missing:
            plan.append((prov, missing))

    if not plan:
        print("OK every example model is already in %s" % target); return 0
    for prov, missing in plan:
        for m, _ in missing:
            print("ADD %s/%s" % (prov, m))
    if a.check:
        print("OK --check: nothing written"); return 0

    has_comments = raw != strip_jsonc(raw) or target.endswith(".jsonc")
    if has_comments:
        new = raw
        for prov, missing in plan:              # one insert per provider, re-located each time
            at = find_object(new, ["provider", prov, "models"])
            if at is None:
                print("MANUAL could not locate provider.%s.models in %s; nothing changed" % (prov, target))
                return 0
            pad = line_indent(new, at) + "  "
            new = new[:at + 1] + block(missing, pad) + new[at + 1:]
    else:
        for prov, missing in plan:
            data["provider"][prov]["models"].update(missing)
        new = json.dumps(data, indent=2) + "\n"

    # Check: the added models are as in the example, and nothing else changed.
    try:
        check = json.loads(strip_jsonc(new))
        for prov, missing in plan:
            for m, e in missing:
                assert check["provider"][prov]["models"][m] == e, "%s/%s not as intended" % (prov, m)
        added = set((p, m) for p, ms in plan for m, _ in ms)
        for k in data:
            if k != "provider":
                assert check[k] == data[k], "key %s changed" % k
        for prov, pdef in mine.items():
            if not isinstance(pdef, dict):
                continue
            for k, v in pdef.items():
                if k != "models":
                    assert check["provider"][prov][k] == v, "provider %s.%s changed" % (prov, k)
            for m, e in (pdef.get("models") or {}).items():
                assert check["provider"][prov]["models"][m] == e, "model %s/%s changed" % (prov, m)
            extra = set(check["provider"][prov].get("models", {})) - set(pdef.get("models") or {})
            assert all((prov, m) in added for m in extra), "unexpected models in %s" % prov
        assert set(check["provider"]) == set(mine), "provider list changed"
    except Exception as e:
        print("MANUAL automatic edit of %s failed validation (%s); nothing changed" % (target, e))
        return 0

    backup = "%s.bak-%s" % (target, time.strftime("%Y%m%d-%H%M%S"))
    shutil.copy2(target, backup)
    with open(target, "w") as f:
        f.write(new)
    n = sum(len(ms) for _, ms in plan)
    print("OK added %d model%s to %s%s (backup: %s)"
          % (n, "" if n == 1 else "s", target, ", comments preserved" if has_comments else "",
             os.path.basename(backup)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
