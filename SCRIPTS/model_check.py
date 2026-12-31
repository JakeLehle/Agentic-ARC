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

How many chats fit, and how long may they get?

  SCRIPTS/model_check.py --chats 2                    two chats at once, on the loaded model
  SCRIPTS/model_check.py --chats 2 --sizes 100000,200000   at these sizes (tokens)
  SCRIPTS/model_check.py --chats 2 --minutes 40       go on for longer (default 20)

It lets that many chats grow together, to 10, 20, 40 and 75% of the window, and
reports at each size: the memory used on the cards, how long reading a whole chat
of that size takes when it is no longer in memory, how long the next turn takes to
start, and the writing speed of each chat. Nothing is unloaded, but it uses the
slots: run it while no Kilo session is working. Chats read their prompts again
once afterwards.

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


def launched():
    """(window of one slot, slots) of the running model server, or (0, 0)."""
    for pid in servers():
        try:
            with open("/proc/%s/cmdline" % pid, "rb") as f:
                args = f.read().decode(errors="replace").split("\0")
            slots = int(args[args.index("-np") + 1])
            return int(args[args.index("-c") + 1]) // slots, slots
        except (OSError, ValueError, IndexError):
            continue
    return 0, 0


class Chat(threading.Thread):
    """One request, timed: how long until the first word, and the speed after it."""

    def __init__(self, model, messages, words=64):
        threading.Thread.__init__(self, daemon=True)
        self.body = {"model": model, "messages": messages, "stream": True,
                     "options": {"num_predict": words, "temperature": 0}}
        self.first, self.reply, self.last, self.error = 0.0, "", {}, None

    def run(self):
        t0 = time.time()
        req = urllib.request.Request(URL + "/api/chat", data=json.dumps(self.body).encode(),
                                     headers={"Content-Type": "application/json"})
        try:
            with OPENER.open(req, timeout=7200) as r:
                for line in r:
                    d = json.loads(line.decode())
                    if d.get("error"):
                        raise RuntimeError(d["error"])
                    m = d.get("message") or {}
                    if not self.first and (m.get("content") or m.get("thinking") or d.get("done")):
                        self.first = time.time() - t0
                    self.reply += m.get("content") or ""
                    if d.get("done"):
                        self.last = d
            if not self.last:
                raise RuntimeError("the answer broke off")
        except (OSError, RuntimeError, ValueError) as e:
            self.error = str(e)


def together(chats):
    for c in chats:
        c.start()
    for c in chats:
        c.join()
    for c in chats:
        if c.error:
            raise RuntimeError(c.error)
    return chats


def clock(s):
    return "%.1f s" % s if s < 10 else "%.0f s" % s if s < 120 else "%.1f min" % (s / 60.0)


def sample(chat, start, lines):
    """Text that no other chat has, so nobody profits from another one's cache."""
    return "\n".join("Chat %d, sample %d: %d reads mapped, %d duplicates, batch %d."
                     % (chat, n, n * 7919 % 90000, n * 104729 % 9000, n % 7)
                     for n in range(start, start + lines))


def capacity(name, chats, sizes, minutes):
    window, slots = launched()
    if not window:
        print("cannot see the model server's settings; run this on the node itself")
        return 1
    print("\n==> %s: %d chats at once; the server has %d slots of %d tokens" % (name, chats, slots, window))
    if chats > slots:
        row("[!!]", "%d of them have to wait for a slot" % (chats - slots))
    sizes = sorted(sizes or [int(window * f) for f in (0.10, 0.20, 0.40, 0.75)])
    if sizes[-1] > window - 2000:
        print("a chat of %d tokens does not fit a window of %d" % (sizes[-1], window))
        return 1
    run = int(time.time())
    first = together([Chat(name, [{"role": "user", "content": "Run %d.\n%s" % (run, sample(0, 0, 200))}], 4)])[0]
    per_line = (first.last.get("prompt_eval_count") or 6000) / 200.0
    talks = [[] for _ in range(chats)]
    at, read, t0, done = 0, 0.0, time.time(), []
    print("\n  %10s  %14s  %12s  %14s  %10s" % ("each chat", "reading it all", "next turn", "writing (each)", "cards"))
    for size in sizes:
        guess = read / at * (size - at) if at else 0
        if time.time() - t0 + guess > minutes * 60:
            print("  %10d  skipped: needs about %s more (--minutes %d to include it)"
                  % (size, clock(guess), int((time.time() - t0 + guess) / 60) + 5))
            break
        start, lines = int(at / per_line), max(int((size - at) / per_line), 1)
        for i, talk in enumerate(talks):
            talk.append({"role": "user", "content": "Run %d, chat %d.\n%s\nReply with OK."
                         % (run, i + 1, sample(i + 1, start, lines))})
        a = together([Chat(name, t, 16) for t in talks])
        read += max(c.first for c in a)
        at = size
        for talk, c in zip(talks, a):
            talk += [{"role": "assistant", "content": c.reply or "OK"},
                     {"role": "user", "content": "Describe the numbers in a few sentences."}]
        b = together([Chat(name, t, 128) for t in talks])
        for talk, c in zip(talks, b):
            talk.append({"role": "assistant", "content": c.reply or "OK"})
        nxt = max(c.first for c in b)
        speed = min(rate(c.last.get("eval_count"), c.last.get("eval_duration")) for c in b)
        cards = gpus()
        done.append((size, read, nxt, speed))
        print("  %10d  %14s  %12s  %10.0f t/s  %s" % (size, clock(read), clock(nxt), speed,
              "  ".join("%.1f/%.0f" % (u / 1024.0, t / 1024.0) for _, u, t, _ in cards) or "-"))
        sys.stdout.flush()
    print("")
    cards = gpus()
    if cards:
        row("free", "%.0f GiB on all cards together, %.1f GiB on the fullest one. It does not shrink as"
            % (sum(t - u for _, u, t, _ in cards) / 1024.0, min(t - u for _, u, t, _ in cards) / 1024.0))
        row("", "chats grow: every slot's window is set aside when the model loads")
    server_facts()
    if done:
        size, read, nxt, _ = done[-1]
        if nxt > 60 and nxt > read / 4:
            row("[!!]", "chats are read again at every turn: more slots or smaller chats needed")
        elif read > 300:
            row("note", "a chat of %d tokens takes %s to read back. Kilo gives up after 5 minutes" % (size, clock(read)))
            row("", "unless it was started by start_ai_session.sh, which allows an hour")
        elif chats <= slots:
            row("ok", "%d chats of %d tokens work side by side" % (chats, size))
    return 0


def option(args, name, default):
    """Take --name VALUE out of args."""
    if name not in args:
        return default
    i = args.index(name)
    if i + 1 >= len(args) or not re.match(r"^[1-9][0-9]*(,[1-9][0-9]*)*$", args[i + 1]):
        sys.exit("%s needs a number (see --help)" % name)
    value = args[i + 1]
    del args[i:i + 2]
    return value


def main():
    args = sys.argv[1:]
    if any(a in ("-h", "--help") for a in args):
        print(__doc__)
        return 0
    chats = option(args, "--chats", "")
    sizes = option(args, "--sizes", "")
    minutes = option(args, "--minutes", "20")
    if any(a.startswith("-") for a in args) or "," in chats + minutes or (sizes and not chats):
        sys.exit("unknown or incomplete options: %s (see --help)" % " ".join(sys.argv[1:]))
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
    if chats:
        try:
            if not before:
                api("/api/generate", {"model": names[0], "prompt": "", "stream": False})
            return capacity(names[0], int(chats), [int(s) for s in sizes.split(",") if s], int(minutes))
        except (OSError, RuntimeError) as e:
            print("  [xx] %s" % e)
            return 1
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
