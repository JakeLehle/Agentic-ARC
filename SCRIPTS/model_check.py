#!/usr/bin/env python3
"""model_check.py: where does a model sit, and how fast is it? (Ollama)

  SCRIPTS/model_check.py                     every variant now loaded
  SCRIPTS/model_check.py gemma4-128k qwen4-256k     these, one at a time

Run it on the GPU node, in a terminal, while no Kilo session is working: it
unloads the loaded models, tests each named one alone, then loads the original
ones again. Nothing else is changed. For each model it reports:

  cards          memory used on each card, from nvidia-smi (trust this one)
  ollama says    Ollama's own figure. It can be far too low, and it says 100% GPU
                 even when a lookup table (Qwen4's n-gram table) is not on a card
  writing        tokens/s for three short answers on different subjects (thinking
                 counts). A slow first and faster later ones means warming up.
  settings       the LLAMA_ARG_* settings the model server really got
  server RAM     its own memory, and model file pages it has mapped in
  from disk      how much of the model file each of those answers had to read in
  reading        tokens/s for a prompt of a few thousand tokens
  next turn      how much of that prompt is read again when the chat continues.
                 Close to all of it means the prompt cache is not being reused.
  busy cards     peak utilization of each card during the test

Needs Python 3.6+ and nothing else. OLLAMA_HOST overrides 127.0.0.1:11434.
"""
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request

LOAD_TIMEOUT = 1200   # a cold load from /work can take minutes
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # never via a proxy


def base_url():
    host = os.environ.get("OLLAMA_HOST", "").strip() or "127.0.0.1:11434"
    host = re.sub(r"^https?://", "", host).rstrip("/")
    if ":" not in host:
        host += ":11434"
    return "http://" + host.replace("0.0.0.0", "127.0.0.1")


URL = base_url()


def api(path, body=None, timeout=LOAD_TIMEOUT):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(URL + path, data=data, headers={"Content-Type": "application/json"})
    try:
        with OPENER.open(req, timeout=timeout) as r:
            return json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        text = e.read().decode(errors="replace")
        try:
            text = json.loads(text).get("error", text)
        except ValueError:
            pass
        raise RuntimeError(text)


def loaded():
    return api("/api/ps", timeout=15).get("models") or []


def unload_all():
    for m in loaded():
        api("/api/generate", {"model": m["name"], "keep_alive": 0}, 60)
    for _ in range(60):
        if not loaded():
            return
        time.sleep(1)
    raise RuntimeError("models are still loaded after 60 s (is a session using them?)")


def gpus():
    """[(index, used MiB, total MiB, utilization %)], or [] without nvidia-smi."""
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=index,memory.used,memory.total,utilization.gpu",
             "--format=csv,noheader,nounits"], universal_newlines=True, timeout=20)
        return [tuple(int(re.sub(r"\D", "", x) or 0) for x in line.split(","))
                for line in out.strip().splitlines()]
    except (OSError, subprocess.SubprocessError, ValueError):
        return []


class Busy(threading.Thread):
    """Peak utilization of each card while a request runs."""

    def __init__(self):
        threading.Thread.__init__(self, daemon=True)
        self.peak, self.stop = {}, threading.Event()

    def run(self):
        while not self.stop.wait(0.5):
            for i, _, _, util in gpus():
                self.peak[i] = max(self.peak.get(i, 0), util)


def rate(count, ns):
    return count / (ns / 1e9) if count and ns else 0.0


def servers():
    """PIDs of my llama-server processes (one per loaded model)."""
    pids = []
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if os.stat("/proc/" + pid).st_uid != os.getuid():
                continue
            with open("/proc/%s/cmdline" % pid, "rb") as f:
                if b"llama-server" in f.read().split(b"\0")[0]:
                    pids.append(pid)
        except OSError:
            continue
    return pids


def file_pages():
    """(MiB of model file mapped in, major faults) summed over those processes."""
    mib = faults = 0
    for pid in servers():
        try:
            with open("/proc/%s/status" % pid) as f:
                mib += int(re.search(r"RssFile:\s+(\d+)", f.read()).group(1)) / 1024.0
            with open("/proc/%s/stat" % pid) as f:
                faults += int(f.read().rsplit(")", 1)[1].split()[9])
        except (OSError, AttributeError, IndexError, ValueError):
            continue   # it exited, or this kernel lacks the field
    return mib, faults


def server_facts():
    """What the model server is really running with, read from the process itself."""
    for pid in servers():
        try:
            with open("/proc/%s/environ" % pid, "rb") as f:
                env = [e.decode(errors="replace") for e in f.read().split(b"\0")
                       if e.startswith(b"LLAMA_ARG_")]
            row("settings", "  ".join(sorted(env)) or "no LLAMA_ARG_* set (tables stay on disk)")
            with open("/proc/%s/cmdline" % pid, "rb") as f:
                args = f.read().decode(errors="replace").split("\0")
            path = args[args.index("--model") + 1]
            fs = subprocess.check_output(["stat", "-f", "-c", "%T", path], universal_newlines=True)
            row("model file", "%.1f GB on %s (%s)" % (os.path.getsize(path) / 1e9, fs.strip(), os.path.dirname(path)))
            with open("/proc/%s/status" % pid) as f:
                s = f.read()
            row("server RAM", "  ".join("%s %.1f GiB" % (label, int(m.group(1)) / 1048576.0)
                for label, m in (("own", re.search(r"RssAnon:\s+(\d+)", s)),
                                 ("file", re.search(r"RssFile:\s+(\d+)", s))) if m))
        except (OSError, ValueError, IndexError, subprocess.SubprocessError):
            continue


SUBJECTS = ["how a read aligner uses an index", "why sourdough bread rises",
            "how a sailing boat moves against the wind"]


def row(label, text):
    print("  %-11s %s" % (label, text))


def check(name):
    print("\n==> %s" % name)
    t0 = time.time()
    api("/api/generate", {"model": name, "prompt": "", "stream": False})
    row("load", "%.0f s" % (time.time() - t0))
    for i, used, total, _ in gpus():
        row("card %d" % i, "%.1f of %.1f GiB used" % (used / 1024.0, total / 1024.0))
    mine = [m for m in loaded() if m["name"] in (name, name + ":latest")]
    share = 100.0
    if mine:
        m = mine[0]
        size, vram = m.get("size") or 0, m.get("size_vram") or 0
        share = 100.0 * vram / size if size else 0.0
        row("ollama says", "%.0f%% on GPU (%.1f of %.1f GB), context %s"
            % (share, vram / 1e9, size / 1e9, m.get("context_length", "?")))

    server_facts()
    busy = Busy()
    busy.start()
    # A different first line each run, so an earlier run's cache can't flatter it.
    text = "Run %d.\n" % int(time.time()) + "\n".join(
        "Sample %d: %d reads mapped, %d duplicates, batch %d."
        % (n, n * 7919 % 90000, n * 104729 % 9000, n % 7) for n in range(200))
    opts = {"num_predict": 32, "temperature": 0}
    a = api("/api/chat", {"model": name, "stream": False, "options": opts,
                          "messages": [{"role": "user", "content": text + "\nReply with OK."}]})
    read_n = a.get("prompt_eval_count") or 0
    read = rate(read_n, a.get("prompt_eval_duration"))
    b = api("/api/chat", {"model": name, "stream": False, "options": opts, "messages": [
        {"role": "user", "content": text + "\nReply with OK."},
        {"role": "assistant", "content": (a.get("message") or {}).get("content") or "OK"},
        {"role": "user", "content": "Reply with OK again."}]})
    # Time, not the token count: servers differ in whether the count includes cached tokens.
    again = (100.0 * (b.get("prompt_eval_duration") or 0) / a["prompt_eval_duration"]
             if a.get("prompt_eval_duration") else 0.0)
    speeds, disk, paged = [], [], 0.0
    for subject in SUBJECTS:
        mib0, faults0 = file_pages()
        c = api("/api/chat", {"model": name, "stream": False,
                              "options": {"num_predict": 128, "temperature": 0},
                              "messages": [{"role": "user", "content":
                                            "Explain in about 100 words %s." % subject}]})
        mib1, faults1 = file_pages()
        speeds.append(rate(c.get("eval_count"), c.get("eval_duration")))
        paged = mib1 - mib0   # keeps the last answer's
        disk.append("%.0f MiB (%d reads)" % (max(mib1 - mib0, 0), max(faults1 - faults0, 0)))
    busy.stop.set()
    busy.join(25)

    first, last = speeds[0], speeds[-1]
    row("writing", "  ".join("%.1f" % s for s in speeds) + " tokens/s")
    row("from disk", "  ".join(disk))
    row("reading", "%.0f tokens/s (%d-token prompt)" % (read, read_n))
    row("next turn", "%.0f%% of the first read's time" % again)
    if busy.peak:
        row("busy cards", "  ".join("%d: %d%%" % kv for kv in sorted(busy.peak.items())))

    if share < 99.5:
        row("[!!]", "%.0f%% of the model is on the CPU: this alone makes it crawl" % (100 - share))
    if last < 10 and paged > 4:
        row("[!!]", "a lookup table is read from disk for every word. 'settings' should show")
        row("", "LLAMA_ARG_LAZY_MODE=off and LLAMA_ARG_LOAD_MODE=none; if not, restart Ollama:")
        row("", "start_ai_session.sh --stop, then start_ai_session.sh --headless")
    elif last > 2 * first:
        row("[!!]", "it starts slow and speeds up: part of the model is still being read in")
    elif last < 10:
        row("[!!]", "still slow on the third answer: see 'from disk' and 'busy cards'")
    if again > 60:
        row("[!!]", "the prompt is read again every turn: long sessions will stall before each reply")
    return name, first, last, read, again


def main():
    args = sys.argv[1:]
    if any(a in ("-h", "--help") for a in args):
        print(__doc__)
        return 0
    try:
        before = [m["name"] for m in loaded()]
    except (OSError, RuntimeError) as e:
        print("cannot reach Ollama at %s: %s" % (URL, e))
        print("start it first: SCRIPTS/start_ai_session.sh --headless")
        return 1
    names = args or before
    if not names:
        print("no model is loaded; name one, e.g. model_check.py qwen4-256k")
        return 1
    print("Ollama %s on %s" % (api("/api/version", timeout=15).get("version", "?"), os.uname()[1]))
    print("loaded now: %s" % (", ".join(before) or "none"))
    results, failed = [], 0
    try:
        for n in names:
            try:
                unload_all()
                results.append(check(n))
            except (OSError, RuntimeError) as e:
                failed += 1
                print("  [xx] %s: %s" % (n, e))
    finally:
        print("\n==> Restoring")
        try:
            unload_all()
            for n in before:
                api("/api/generate", {"model": n, "prompt": "", "stream": False})
            print("  loaded: %s" % (", ".join(before) or "none"))
        except (OSError, RuntimeError) as e:
            failed += 1
            print("  [xx] could not restore: %s (rerun start_ai_session.sh)" % e)
    if results:
        print("\n%-24s %10s %10s %12s %10s" % ("model", "1st t/s", "3rd t/s", "reading t/s", "next turn"))
        for r in results:
            print("%-24s %10.1f %10.1f %12.0f %9.0f%%" % r)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
