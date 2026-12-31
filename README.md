# Agentic ARC

Run a large language model on a UTSA Arc GPU node and drive it with
[Kilo Code](https://kilo.ai), an agentic coding assistant that edits files, runs
commands, and works through tasks on your code — with the model and the code on the same
machine. Steer it from VS Code on the node, or from the Kilo app on your phone.

Inference runs inside your own SLURM allocation: no API keys, no per-token cost, and
the model never leaves the node. If you turn on remote mode for phone control, your
session's messages are relayed through Kilo's servers — keep that in mind for
unpublished work.

> Written for Arc, UTSA's HPC cluster. Should adapt to any SLURM cluster running Open
> OnDemand with an Ollama module.

---

## What you end up with

- Local LLMs served by Ollama on a GPU compute node, in tiers — a strong workhorse and a
  fast helper — with long contexts sized to fit the V100s
- Kilo Code running on that node — in VS Code, and as a background `kilo remote` process
  the Kilo phone app can start sessions on
- Agents that know how to work here: skills for conda envs, Snakemake pipelines, SLURM
  jobs, testing and debugging, and the cluster's guardrails
- Long-term memory shared by every agent, project and node, so what one session learns
  (a partition limit, a conda fix, a pipeline gotcha) isn't relearned by the next
- A working loop for code changes: plan with pass/fail checks, implement, test, a review by a
  second agent with fresh eyes, then saved lessons
- Optional third-party skills (prose, diagrams, scope discipline, debugging and review),
  each pinned to an exact commit so nothing changes under you
- A repeatable evaluation of the agents on your own projects, so every change to the setup
  is measured rather than guessed
- Optionally, much bigger models through [colibri](https://github.com/JustVugg/colibri),
  which keeps most of a large model in RAM and leaves GPU memory for a long context
- One command (or no command, with autostart) to bring the whole session up, or a batch job that
  waits for a GPU node, starts everything the moment it gets one and messages your phone
- Every project saved one hour before a node's time is up, and agents that check their own progress against your request
- One file, `config.yaml`, that configures everything

---

## Before you start

- An Arc account with access to a GPU partition
- A free [Kilo](https://kilo.ai) account, the same one on the node and on your phone
- A conda installation in your home or `/work` directory
- A few GB of free space in your `/work` directory for model weights
- Roughly 45 minutes for first-time setup

No admin privileges or software install requests are needed. Everything goes in your home
directory or a conda environment.

---

## Why not VS Code Remote-SSH?

The obvious approach — run VS Code on your laptop, connect over SSH to a compute node —
**does not work on Arc**, and it is worth knowing why before you spend an evening on it.

Compute nodes are not reachable from outside the cluster. Their hostnames do not resolve
in public DNS, and inbound SSH is filtered. This is intentional cluster architecture, not
a configuration gap.

Jumping through a login node (`ProxyJump`) does work from a POSIX SSH client, but VS Code
cannot use it:

- Windows OpenSSH mishandles `ProxyCommand` (it runs through `cmd.exe`) and has never
  supported connection multiplexing, so every channel triggers its own Duo prompt
- VS Code's Remote-SSH always invokes the Windows SSH client, and `remote.SSH.path` takes
  an executable path only — you cannot point it at WSL's SSH
- Remote-SSH cannot be installed into a WSL window either; it is pinned local-side

**This approach avoids the problem entirely:** VS Code and Kilo run *on* the node, so
there is no inbound connection to establish. Phone control works for the same reason —
`kilo remote` connects *out* from the node, and GPU nodes on Arc have outbound internet.

Terminal-only SSH into a node you hold works fine from WSL, Linux, or macOS using
`ProxyJump` through a login node. It just cannot be handed to VS Code.

---

## Install

Clone into your home directory — it is shared storage on Arc, so one copy works from
every node:

```bash
cd ~
git clone https://github.com/JakeLehle/Agentic-ARC.git Agentic-ARC
cd Agentic-ARC
chmod +x SCRIPTS/*.sh KILO/skills/*/scripts/*.sh
```

What's in it:

- `SCRIPTS/` runs the session: Ollama, `kilo remote` and VS Code. It also installs the agent kit.
- `KILO/` is what gets installed **into** Kilo: an example config, the skills, the `brain`
  memory server, and global agent instructions.
- `ENV/` holds the conda environments.
- `config.yaml` configures all of it.

Then set your paths in `config.yaml`:

```yaml
project_root: /work/$USER/my-project     # where VS Code opens
kilo_remote_dir: /work/$USER             # folder holding all your projects
conda_env: agentic-arc                   # env from ENV/agentic-arc.yml (setup step 2)
```

`$USER`, `$HOME` and a leading `~/` are expanded.

---

## Setup

### 1. Start a virtual desktop on a GPU node

Go to `portal.arc.utsa.edu` → **Interactive Apps** → **Arc Virtual Desktop**.

Two fields:

| Field | What to enter |
|---|---|
| Number of hours | Up to 72. Start with 1 for testing, 4–8 for real work. |
| Partition | `gpu2v100` is a good default (2 × 32 GB V100S) |

**How GPU count is chosen.** The portal exposes no GPU field — the count comes from SLURM
partition defaults, and the partition name tells you what you get:

| Partition | GPUs | VRAM | Cores |
|---|---|---|---|
| `gpu1v100` | 1 × V100 | 32 GB | 40 |
| `gpu2v100` | 2 × V100S | 64 GB total | 40 |
| `gpu4v100` | 4 × V100 | 128 GB total | 40 |
| `gpu1a100` | 1 × A100 | — | 16 |

Pick the partition that fits your model. GPU nodes are in demand, so don't request four
cards for an 18 GB model.

Launch, wait for the session to start, click through to the desktop, open a terminal.

Sanity check:

```bash
nvidia-smi                      # should list your GPUs
echo $CUDA_VISIBLE_DEVICES      # e.g. 0,1
```

### 2. Create the `agentic-arc` environment — once

Everything the session runs on comes from one conda environment, defined in
`ENV/agentic-arc.yml`: a GPU build of Ollama new enough for current models, the CUDA 12.9
libraries it loads, and Node.js for Kilo. Keeping it separate from your analysis
environments matters — inside a large environment the solver can quietly pick an old
Ollama, or the CPU-only build, to satisfy other packages.

Create it on a GPU node, so conda can see the NVIDIA driver:

```bash
conda env create -f ~/Agentic-ARC/ENV/agentic-arc.yml
conda activate agentic-arc
npm install -g @kilocode/cli        # the Kilo CLI, into this env
kilo --version                      # 7.4.2 or newer
```

(On a login node, prefix the create with `CONDA_OVERRIDE_CUDA=12.9`.)

Set `conda_env: agentic-arc` in `config.yaml`. The start script activates it before
launching anything, so Ollama, VS Code, `kilo remote`, and every MCP server they spawn
come from here rather than from Arc's module or `/usr/bin/node` — which is v10, and its
`npx` does not even understand `npx -y`.

Run `kilo` once and sign in with your Kilo account. Credentials are stored in your home
directory, so this carries across nodes.

### 3. Install VS Code and the Kilo extension — once

```bash
~/Agentic-ARC/SCRIPTS/setup_vscode_arc.sh
```

Tests network reachability, downloads the Linux build of VS Code into your home
directory, extracts it, and installs the extensions listed in `config.yaml` (Kilo Code
by default).

Idempotent — re-run any time. `--check` reports state without changing anything:

```bash
~/Agentic-ARC/SCRIPTS/setup_vscode_arc.sh --check
```

Extensions persist across sessions, since `~/.vscode/extensions` is in your home
directory.

**If the marketplace is unreachable** from your node, download the `.vsix` for each
extension from the marketplace website on any machine with a browser, copy them into the
directory named by `vsix_dir` in `config.yaml`, and re-run. (On Arc's GPU nodes the
marketplace is reachable, so this is a fallback.)

### 4. Check Ollama and pull the models — once

Arc's `ollama` module is 0.15.6, and the model library has moved well past it: Qwen3.8,
the recommended workhorse below, needs **0.32.12 or newer**, and Qwen4 **0.40.21 or
newer**. The `agentic-arc`
environment provides one, and the start script uses it automatically whenever the
active environment contains Ollama — or set `ollama_bin` to point at a specific binary.

Run `start_ai_session.sh --headless` and check two lines of its output:

- `server:` reads 0.40.21 or newer. If not, an older server is still running:
  `--stop`, then start again. An env made before Qwen4 upgrades in place:
  `conda install -n agentic-arc 'conda-forge::ollama>=0.40.21=cuda_129*'`.
- `ollama ps` shows `100% GPU`. `100% CPU` means a CPU-only build got installed.

Not using conda? Unpack the official Linux release of Ollama into `/work` (no root
needed) and point `ollama_bin` at its `bin/ollama`. Current builds still run on V100s:
CUDA 13 dropped Volta, but Ollama ships a CUDA 12 runner alongside it and falls back to it
on its own. Either way, the NVIDIA driver must be 550 or newer — check the header of
`nvidia-smi`.

Pull the models (see [Models](#models) for why these):

```bash
ollama pull qwen3.8:27b          # workhorse
ollama pull qwen3-coder:30b      # fast helper (skip if you have qwen3-coder:latest)
ollama pull qwen4:35b-a3b        # optional: Qwen4 trial, see Models
```

The start script then creates the context-length variants listed in `config.yaml`.

### 5. Point Kilo at Ollama — once

The VS Code extension and the CLI share one config file,
`~/.config/kilo/kilo.jsonc`. Ollama models do not appear in Kilo's model picker until
they are registered there. Start from the example in this repo:

```bash
mkdir -p ~/.config/kilo
cp ~/Agentic-ARC/KILO/kilo.example.jsonc ~/.config/kilo/kilo.jsonc   # or merge by hand
```

Already have a `kilo.jsonc`? When a pull adds models to the example, copy just those:

```bash
~/Agentic-ARC/SCRIPTS/install_kilo_kit.sh --models --check   # list what is missing
~/Agentic-ARC/SCRIPTS/install_kilo_kit.sh --models           # add it
```

It only adds models to providers you already have. Your entries, `model`/`small_model` and
comments stay as they are, and the original is backed up next to it. A normal
`install_kilo_kit.sh` run says when there is something to add.

It routes Kilo's roles to two local tiers — the workhorse for coding and planning, the
fast model for side tasks and chores. What matters in it:

- **Model keys must match `ollama list` exactly**, and `model` is `ollama/` plus that
  key. The keys here are the variants the start script creates.
- **`tool_call: true`** — agent mode depends on tool calling.
- **`limit.context` must equal the variant's context** in `config.yaml`, so Kilo
  compacts long conversations before the server starts truncating them.
- **`limit.output` is carved out of the context, not added to it.** The prompt and the
  reply share one window; setting output equal to the context would leave no room for the
  conversation. 16–32K is plenty for any single reply, thinking included.
- **Set `small_model` explicitly.** When it is unset and you are signed in to Kilo, it
  can fall back to Kilo's hosted `kilo-auto/small` — quietly sending chores off the node.
- **`127.0.0.1`, not `localhost`.** Node resolves `localhost` to IPv6 `::1` first while
  Ollama binds IPv4 only, which surfaces as an opaque `ECONNREFUSED`.
- `.jsonc` allows comments and trailing commas, but a missing comma between keys makes
  the whole file invalid — and Kilo then silently falls back to defaults.

If you see an `ollama-cloud/...` model in the picker, that is Kilo's hosted service, not
your node.

**Turn off Browser Automation** (Kilo settings → Web Tools) unless you need it. It
launches a headless Chromium, which needs system libraries Arc's nodes may not have, and
its tool definitions take a large bite out of the context.

### 6. Install the agent kit — once, and after each `git pull`

```bash
~/Agentic-ARC/SCRIPTS/install_kilo_kit.sh
```

This gives the agent its skills and long-term memory (see
[Skills and long-term memory](#skills-and-long-term-memory)):

- copies the skills in `KILO/skills/` to `~/.kilo/skills/`
- installs the helper agents to `~/.config/kilo/agents/` and three plugins to
  `~/.config/kilo/plugin/` (see [The dev loop](#the-dev-loop), [When an agent loops](#when-an-agent-loops)
  and [Saved before the time is up](#saved-before-the-time-is-up))
- adds `"interleaved"` to the thinking models in your `kilo.jsonc` that lack it, so that the model gets
  its own earlier reasoning back
- installs the `brain` memory server to `~/.kilo/mcp/brain/` and registers it in
  `~/.config/kilo/kilo.jsonc`. It edits the file in place, so **your comments survive**.
  The original is backed up first, and if the edited file doesn't validate, nothing is written.
- adds the `brain_*` tools to your `permission` block, so routine memory saves don't stop
  for approval
- adds the instructions in `KILO/AGENTS.global.md` to `~/.config/kilo/AGENTS.md`, which
  every session reads
- installs any third-party skills you selected in `config.yaml` (see
  [Third-party skills](#third-party-skills)). Nothing third-party is selected by default.
  It also removes the retired `phone-plan` agent if an earlier install added it.

Run it after step 5, so there is a `kilo.jsonc` to add to. It's idempotent, and `--check`
reports what would change without changing anything. It runs anywhere: no GPU needed, and
no conda env needs to be active. The memory server is a single standard-library Python file,
run by the system `/usr/bin/python3`, so rebuilding conda envs can't break it.

### 7. Start a session — every time

```bash
~/Agentic-ARC/SCRIPTS/start_ai_session.sh
```

This:

- prints your node, job ID, partition, **walltime remaining**, per-GPU memory, and the
  Kilo and Node versions it will use, warning if either is too old
- starts Ollama in a `screen` session with the environment from `config.yaml`
- waits for it to come up, verifies your models are visible, and reports the server
  version
- creates any missing context-length variants
- picks the model for the node and the number of projects you asked for
  ([Several projects on one node](#several-projects-on-one-node)), loads it so your first request
  isn't slow, and makes it Kilo's default model there
- reports whether the agent kit is installed and matches this checkout (after a `git pull`,
  it tells you to re-run `install_kilo_kit.sh`), and how many memories `brain` holds
- starts `kilo remote` in a second `screen` session, so your phone can reach the node
- launches VS Code on your project root

Options:

```bash
start_ai_session.sh --slots 2            # two projects at once
start_ai_session.sh --restart --slots 2  # the same, when a session is already running
start_ai_session.sh --status             # report, change nothing
start_ai_session.sh --headless           # Ollama + kilo remote, no editor
start_ai_session.sh --no-remote          # no phone access
start_ai_session.sh --notify             # message your phone when it is ready (or failed)
start_ai_session.sh --stop               # stop kilo remote and Ollama
start_ai_session.sh qwen3-coder-next-256k   # preload only this model
```

#### Several projects on one node

A **slot** is one context window in GPU memory. `slots:` in `config.yaml`, or `--slots` for one
session, says how many projects you want to work on at once. The start script does the rest:

| Node | 1 slot (default) | 2 slots | 3 or 4 slots | 5 to 8 slots |
|---|---|---|---|---|
| `gpu4v100` | 1M | 512K each | 256K each | 128K each |
| `gpu2v100` | 512K | 256K each | 128K each | too many |

The GPU memory of the node sets how much context fits in total (1M on `gpu4v100`, 512K on `gpu2v100`),
and the slots share it. The sizes are the variants `qwen4-1m`, `qwen4-512k`, `qwen4-256k` and
`qwen4-128k`; the start script creates a missing one, which takes no extra disk space. The window is
fixed while the server runs: to change it, restart with another number of slots.

- **Windows are separate.** A chat that fills its own window compacts; it can't take room from another.
- **Speed is shared.** Two busy chats each write slower than one alone. A chat beyond the last slot
  waits until a slot is free, which looks like a stall.
- **One model per node.** Every chat and helper runs on the model the node was started with, whatever
  model it names; the app shows the others as "(this node runs qwen4-256k)". Otherwise Ollama loads
  what each one asks for, and two chats can throw each other's model out at every turn. That includes
  helpers: Kilo remembers the model last picked for an agent, above any setting.
  - A chat continues with the window of the node it is opened on. If it is already longer, Kilo
    compacts it first. To keep a long one whole, open it on a node with fewer slots.
  - For another model on the whole node: `start_ai_session.sh --restart gemma4-128k`.
  - For two at once, if both fit: name the second in `preload_models`, e.g. `auto` and `gemma4-128k`.
    A named model is left alone.
- **Memory does not fill up as chats grow.** The whole window of every slot is set aside when the
  model loads. If it loaded with `100% GPU`, it fits.
- **Changing it.** With desktop autostart the session is already up when you log in, so set `slots:`
  before you open the desktop, or use `--restart --slots 2`. A restart stops the chats in progress;
  they are saved and can be reopened. A plain re-run changes nothing.
- **Other choices.** Name a size to set it yourself: `start_ai_session.sh --restart --slots 2 qwen4-256k`.
  `auto_total_context` in `config.yaml` changes the total that is shared. A model name in `preload_models` instead of `auto` turns the choice off.

**How much memory it takes.** Measured with `nvidia-smi` (December 2026):

| Node | Slots | GPU memory |
|---|---|---|
| `gpu2v100` | 1 × 256K | 34 of 64 GiB |
| `gpu4v100` | 1 × 256K | 45 of 128 GiB |
| `gpu4v100` | 2 × 256K | 59 of 128 GiB |

Each 256K holds 7.5 GiB of cache, whichever slot it belongs to. On top of that every card needs working
memory, which grows with the size of one window. The splits of 1M on `gpu4v100` therefore need about
the same as 1 × 1M, which runs there. 2 × 1M most likely does not fit. After a start with a new size,
`ollama ps` must say `100% GPU`; the start script warns if not.

**The practical limit is reading time.** A chat that continues is not read again: its prompt stays in
the slot or in the RAM cache. After a restart, or on another node, all of it is. At the 816 tokens/s
measured on `gpu2v100` with a short prompt, 100K tokens take at least 2 minutes, 200K at least 4, and
twice that when two chats are read together. Kilo itself gives up after 5 minutes without a first
word, shows "Considering" with no error, and tries again. The start script raises that to an hour.

Measure your own node, with no Kilo session working:

```bash
SCRIPTS/model_check.py --chats 2
```

It grows that many chats together to 10, 20, 40 and 75% of the window and reports the memory on each
card, how long reading a whole chat of that size takes, how soon the next turn starts, and the writing
speed. It stops after about 20 minutes (`--minutes`); `--sizes 100000,200000` picks the sizes.

The default model reaches Kilo through the environment (`KILO_CONFIG_CONTENT`), not `kilo.jsonc`,
because all nodes share that file. It wins over the `model` lines in `kilo.jsonc` and in a project.
Before running `kilo` by hand in a terminal, load the same
setting with `source ~/.agentic-arc/kilo-env.$(hostname -s).sh`.

**Smoke test:** in the Kilo panel, ask the agent to run `hostname`. It should return your
compute node's name, confirming its terminal tool calling executes on the node. Then:

- `kilo mcp list` (or `/mcps` in the TUI) shows `brain` connected
- ask *"What skills do you have?"* All the skills in `KILO/skills/` should be listed.

**First session ever:** ask *"Use the hpc-environment skill and save what you find."* The
agent surveys your partitions, storage, quotas, modules and conda envs without changing
anything, and saves the facts to long-term memory, so later sessions start informed.

**Before opening a real project,** exclude large data directories from Kilo's codebase
indexing. Pointing an indexer at multi-gigabyte data files on shared storage will hang it.
The first time you work in a project, ask *"Use project-onboarding on this repo."* It
creates the resumable-session files described in
[Making sessions resumable](#making-sessions-resumable), including a "Don't read" list for
those directories.

---

## Using it from your phone

Install the Kilo app (iOS or Android) and sign in with the same Kilo account.

### Two kinds of remote

- **`kilo remote`** (started by the script) makes the node itself available. It does not
  create a session — nothing shows up in the app until you start one. In the app, start a
  new session, pick **your machine** as the destination, choose a project folder, and pick
  an `ollama/` model. Sessions must be in a child folder of `kilo_remote_dir`, which is why
  it defaults to `/work/$USER` rather than a single project.
- **`/remote` typed in the VS Code Kilo panel** mirrors that one conversation to your
  phone, so you can start at the desk and carry on away from it. VS Code has no way to
  send this command from the command line, so it has to be typed.

**Cloud Agents are a different thing.** The app also offers Cloud Agents, which run in
Kilo's cloud on Kilo's hosted models. They cannot see your node, your files, or your
Ollama models. If a session isn't touching your code, check that its destination is your
machine.

### A node that starts itself

For a node you wait a day for, submit a batch job instead of a portal desktop:

```bash
sbatch ~/Agentic-ARC/SCRIPTS/gpu_node.sbatch
```

It asks for `gpu4v100` for 72 hours (`-p gpu2v100` or `-t 24:00:00` before the script name change
that; `--slots 2` after it is passed on). When SLURM grants the node, it messages your phone, starts the
model server and `kilo remote` with the default model, and messages again when the model is loaded, or
when it did not load. Then open the Kilo app. If the start fails the job stays up, so you can fix it
without queueing again: `srun --jobid <job> --overlap --pty bash`. `scancel <job>` gives the node back.
Logs: `~/.agentic-arc/logs/node-<job>.log` and `watch-<job>.log`.

**Phone messages.** Once:

```bash
~/Agentic-ARC/SCRIPTS/notify.sh --setup
```

It prints a random topic name; subscribe to it in the free **ntfy** app (iPhone or Android), then run
`notify.sh --test`. These are push messages, not SMS: AT&T, T-Mobile and Verizon have closed or are
closing their free e-mail-to-text gateways. The topic works like a password, and the messages pass
through ntfy.sh, so they name the node and the hours left, never a project. `--setup email ADDRESS`
and `--setup command 'CMD'` are the alternatives. The setting lives outside the repo.

**Work that starts by itself.** Queue it while you wait for the node:

```bash
~/Agentic-ARC/SCRIPTS/queue_work.sh add /work/$USER/my-project "Finish phase 2 of TASKS.md"
```

Queued tasks run one at a time as normal Kilo chats. They start about two minutes after the node is up;
once you have used the node yourself, only after its GPUs have been idle for 30 minutes. None start in the
last 90 minutes of the job. Nobody is there
to approve anything, so whatever your permissions would ask about is refused and the agent goes on without
it. Queue work it may do alone. `queue_work.sh list` and `remove N` manage the queue.

### Launching without a computer

The other way is a portal desktop. Install autostart once:

```bash
~/Agentic-ARC/SCRIPTS/start_ai_session.sh --install-autostart
```

From then on, opening an Arc Virtual Desktop on a GPU partition runs the start script on
its own. Desktops on CPU partitions are detected and skipped. Output goes to
`~/.agentic-arc/logs/session-<jobid>-<node>.log`.

So the whole flow from a phone is:

1. Open `portal.arc.utsa.edu` in the phone's browser and launch an Arc Virtual Desktop on
   `gpu2v100`
2. Wait for the "ready" message, or a minute or two once it shows **Running** — no need to open
   the desktop
3. In the Kilo app, start a session on your machine

If nothing appears, read the log above. Autostart depends on the desktop environment
honouring `~/.config/autostart`; if it doesn't, start the script by hand once from the
desktop. `--remove-autostart` undoes the install.

### Security

While remote mode is on, anyone with access to your Kilo account can send commands to
your node, with your cluster permissions. Use a strong, unique password; if you sign in
to Kilo through GitHub or Google, enable two-factor authentication on that account. Run
`start_ai_session.sh --stop` and end the portal session when you are done.

---

## Configuration

Everything lives in `config.yaml` at the repo root. All three scripts read it, so there are no
settings duplicated in code.

The format is a deliberately flat subset of YAML:

```yaml
key: value          # a scalar

key:                # a list
  - item
  - item
```

It is not a full YAML parser — no nested maps, no multi-line strings, no anchors. Flat is
the point: the parser is about forty lines of bash with zero dependencies, and it fails in
obvious ways rather than subtle ones.

The Kilo-related keys:

| Key | Default | Purpose |
|---|---|---|
| `conda_env` | `agentic-arc` | Env from `ENV/agentic-arc.yml`: Ollama, Node, the kilo CLI |
| `conda_base` | auto | Where conda lives; set it if autostart cannot find conda |
| `kilo_remote` | `true` | Start `kilo remote` with the session |
| `kilo_remote_dir` | `/work/$USER` | Launch folder; phone sessions must be inside it |
| `kilo_screen_session` | `kilo` | `screen -r kilo` to see its output |
| `autostart_vscode` | `true` | Also open VS Code when run from autostart |

And the model-related keys:

| Key | Purpose |
|---|---|
| `ollama_bin` | A specific Ollama binary; unset = the conda env's, else the module |
| `ollama_models_dir` | Model store for `ollama_bin` (the module's location by default) |
| `model_variants` | `<variant> <base> <context>` lines; created at startup |
| `slots` | Projects at once, each with its own context window (`--slots` for one session) |
| `auto_model` | The model `auto` stands for; its window follows the node and the slots |
| `auto_total_context` | Context shared by the slots, in tokens (default: 1048576 from 100 GiB of GPU memory, 524288 from 50) |
| `preload_models` | Loaded at startup; `auto` picks for the node, a name is loaded everywhere |

The agent-kit keys (all optional; commented out in `config.yaml`). As with `ollama_env_*`,
an environment variable that is already set wins:

| Key | Default | Purpose |
|---|---|---|
| `kilo_config_dir` | `~/.config/kilo` | Where `kilo.jsonc` and the global `AGENTS.md` live (`KILO_CONFIG_DIR`) |
| `kilo_skills_dir` | `~/.kilo/skills` | Global skills dir Kilo scans (`KILO_SKILLS_DIR`) |
| `brain_python` | `/usr/bin/python3` if 3.6+ | Python that runs the memory server (`BRAIN_PYTHON`) |
| `brain_db` | `~/.local/share/kilo-brain/brain.db` | Memory database; home is shared, so one serves every node (`BRAIN_DB`) |
| `kilo_dev_loop` | `true` | The dev-loop plugin: memory briefing at session start, one reminder when code went unreviewed. Re-run the installer after changing it |
| `kilo_progress_check` | `true` | The progress-check plugin ([When an agent loops](#when-an-agent-loops)). Re-run the installer after changing it |
| `kilo_progress_every` | `100` | Tool calls between two routine checks; `0` = only the early ones |
| `kilo_walltime` | `true` | The walltime plugin ([Saved before the time is up](#saved-before-the-time-is-up)). Re-run the installer after changing it |
| `node_watch` | `true` | Run `node_watch.sh` with each session: phone messages, back-up saves, idle warning, queued work |

Third-party skills:

| Key | Default | Purpose |
|---|---|---|
| `kilo_third_party` | empty list | Sources from `KILO/third_party.lock` to install (`humanizer`, `diagram-design`, `ponytail`, `superpowers`) |
| `kilo_third_party_cache` | `~/.kilo/third_party` | Where pinned commits are cached (`KILO_THIRD_PARTY_CACHE`) |

The inference backend:

| Key | Default | Purpose |
|---|---|---|
| `inference_backend` | `ollama` | `ollama` or `colibri`: which server answers Kilo |
| `colibri_dir` | `/work/$USER/apps/colibri` | colibri's source, per-GPU builds and settings |
| `colibri_models_dir` | `/work/$USER/colibri-models` | Model files (80-190 GB each) |
| `colibri_model` | `qwen38-flash-next-iq2xs` | Model id from colibri's catalog (`install_colibri.sh --list`) |
| `colibri_ctx` | `0` (automatic) | Context length the server starts with |
| `colibri_kv_slots` | `1` | Conversations served at once, each with its own KV cache |
| `colibri_conda_env` / `colibri_cuda_module` | `colibri` / unset | Toolchain: the conda env, or a CUDA 12 module instead |
| `colibri_startup_timeout` | `900` | Seconds to wait for the model to load |

Kilo's own settings — model, providers, permissions, MCP servers — live in
`~/.config/kilo/kilo.jsonc` (global) and `.kilo/kilo.jsonc` (per project), not here.
`KILO/kilo.example.jsonc` is the starting point for the global one.

### Adding Ollama settings

Any key beginning `ollama_env_` is exported as `OLLAMA_<rest of the name, uppercased>`.
Add a line and the scripts pick it up with no code change:

```yaml
ollama_env_sched_spread: 1      # becomes OLLAMA_SCHED_SPREAD=1
```

A variable already set in your environment wins over the config, so one-off overrides
work:

```bash
OLLAMA_KEEP_ALIVE=5m ~/Agentic-ARC/SCRIPTS/start_ai_session.sh
```

### Config file discovery

Scripts look in order: `$AGENTIC_ARC_CONFIG`, then `config.yaml` beside the repo root
(relative to the script, so it works wherever you cloned it), then
`~/Agentic-ARC/config.yaml`.

---

## Models

Ollama stores models under `/work/$USER/ollama/models`. Because `/work` is shared
storage, **a model pulled once is available from every node**.

```bash
ollama list
ollama pull qwen3.8:27b      # needs a running server: start_ai_session.sh --headless
```

### What the V100s can hold

Every Arc GPU partition except `gpu1a100` is V100: 32 GB per card, compute 7.0, no bf16.
Two numbers decide what fits on a card — the weights, and the KV cache, which grows with
context. A model must fit weights plus cache, or Ollama spills layers to the CPU and it
slows to a crawl (`ollama ps` then shows a CPU share).

| Model | Weights (Q4_K_M) | KV cache / token | Fits one 32 GB card at |
|---|---|---|---|
| `qwen3.8:27b` | 18 GB | 64 KiB | 128K (~26 GB); 256K with q8_0 KV |
| `qwen3-coder:30b` | 19 GB | 96 KiB | 64K (~25 GB); 128K is too tight |
| `qwen3-coder-next` | 51 GB | 24 KiB | two cards, 256K (~57 GB) |
| `qwen4:35b-a3b` | 24-37 GB | 30 KiB | two cards: 256K measured at 33.5 GiB; 1M runs on `gpu4v100` |
| `gemma4:31b` | ~20 GB | - | two cards: 128K measured at 41.6 GiB (writing model) |

Qwen3.8, Qwen3-Coder-Next and Qwen4 are hybrids: only one layer in four is ordinary attention
with a growing KV cache, the rest are Gated DeltaNet linear attention with a fixed-size
state. That is why they reach long contexts cheaply.

Long context costs time as well as memory. The first request in a session processes the
whole prompt; later turns reuse Ollama's prompt cache, so only new tokens are processed.

### Recommended tiers

**Default since December 2026: Qwen4 for every Kilo role.** Its window follows the node and the number
of slots (table in "Several projects on one node").
One model means nothing gets evicted. More cards add memory, not speed. The tiers below are for
`gpu1v100`, or for comparing models.

| Tier | Model | Speed on V100 | Use in Kilo |
|---|---|---|---|
| Workhorse | `qwen3.8:27b` at 128K | moderate — dense 27B | Code and Plan agents, compaction |
| Fast | `qwen3-coder:30b` at 64K | fast — 3B active (MoE) | subagents, titles, commit messages |
| Heavy | `qwen3-coder-next` at 256K | fast — 3B active, but 51 GB | big-context sessions on `gpu4v100` |

- **Qwen3.8 27B** (Aug 2026, Apache-2.0) is the strongest model that fits one V100 card,
  with tools, thinking, vision and 256K native context. It is dense, so every token reads
  all 27B weights — slower per token than the MoE models.
- **Qwen3-Coder 30B-A3B** only activates ~3B parameters per token, so it is quick, with
  reliable tool calling. Good for the many small calls an agent makes.
- **Qwen3-Coder-Next 80B-A3B** is also fast per token but needs most of two cards on its
  own, so it cannot share a `gpu2v100` node with the other tiers.

On `gpu2v100` the workhorse and the fast model sit on one card each, both resident. On
`gpu1v100` load only the workhorse and point every Kilo role at it.

Skip these on V100: `-mlx` and `-nvfp4` tags (Apple and Blackwell formats), Qwen3.8's
`-mtp-` tags (the speculative-decoding head is a net loss under Ollama's GGUF path), and
`bf16` tags (Volta has no bf16). Frontier open models — GLM-5.3, Kimi K3, DeepSeek V4 —
need hundreds of GB and are out of reach here.

### Qwen4 35B-A3B

Qwen4-35B-A3B (Dec 2026, Apache-2.0) has 35B parameters with 3B active per token, tools,
thinking, vision and a **1M-token native context**. It replaces both tiers with one model. Measured
on `gpu2v100` with the settings below: **83-91 tokens/s writing, 816 tokens/s reading**.

- Ollama tag `qwen4:35b-a3b` (37 GB). Variants `qwen4-256k` and `qwen4-1m` are in
  `config.yaml`. `install_kilo_kit.sh --models` adds them to `kilo.jsonc`. The start script
  loads one of them and points both Kilo roles at it.
- On `gpu2v100`, `qwen4-256k` uses 33.5 GiB over both cards (December 2026). It does not fit
  `gpu1v100`.
- The 37 GB includes a 20B **n-gram table**, a lookup the model reads a few rows of per
  token. It is not on the cards, and `ollama ps` does not count it. By default its rows are
  read from `/work` for every token, and it wrote about 2 tokens/s that way, on two cards and
  on four. `llama_arg_lazy_mode: off` with `llama_arg_load_mode: none` in `config.yaml` copies
  the table into RAM instead, which made writing about 40 times faster. `SCRIPTS/model_check.py` shows the settings and the speed.
- KV cache: 10 of its 40 layers keep one, about 22 KiB a token in f16. That is 5.6 GiB at
  256K, and 22 GiB at 1M (about 11 GiB with `ollama_env_kv_cache_type: q8_0`).
- 1M is a ceiling, not a target. On a V100, processing a prompt that long takes many
  minutes before the first token. Compaction usually keeps agent sessions far below it.
- Skip the `-nvfp4` and `-dflash2-nvfp4` tags (Blackwell-only) and `bf16`.

### Writing model: Gemma 4 31B

For drafting and revising text (manuscripts, grants, READMEs) rather than code, the variant
`gemma4-128k` runs **Gemma 4 31B** (Google, Apache-2.0). It is a dense model with tool calling
and a 256K native context, about 20 GB at Q4_K_M.

```bash
ollama pull gemma4:31b
~/Agentic-ARC/SCRIPTS/install_kilo_kit.sh --models     # adds gemma4-128k to kilo.jsonc
```

Start the node with it: `start_ai_session.sh --restart gemma4-128k`. On a node started for another
model, picking it in the app runs that model instead (see "Several projects on one node").

Why this one (December 2026):

- **Prose.** Writing benchmarks score fiction, not science, so they are only a proxy. On
  EQ-Bench Longform, Gemma 4 31B is reported ahead of Qwen3.8-27B (56.5 against 53.3). The
  open models that score far higher (GLM-5.3, Kimi K3) have hundreds of billions of
  parameters.
- **Fit.** 128K uses 41.6 GiB, so it needs both cards of `gpu2v100`. In `model_check.py` it
  wrote 37.6 tokens/s alone on the node. Beside another large model it gets evicted.
- **Tools.** Ollama lists tool support for every Gemma 4 size, which Kilo needs to read and
  edit files.
- **Faster option:** `gemma4:26b` (MoE, 3.8B active, 18 GB) trades some quality for speed,
  like Qwen4.

Considered and not picked:

- **DeepSeek V4.1 Flash (1214, MIT):** 552B parameters plus a 196B lookup table, about
  510 GB. On Ollama it is a `:cloud` tag, which would send your drafts off the cluster.
  colibri runs it at about 0.2 tokens/s.
- **GLM-5.3-Flash (321B, colibri):** the strongest open writing family. Even at 2-bit it is
  95 GB and a few tokens/s at best. Worth a colibri trial after the partition survey, not
  as a daily model.
- **Muse Glimmer 1.5 30B (Meta, Apache-2.0):** built for coding agents, with no published
  writing scores.

Scientific writing depends more on discipline than on the model: no invented citations,
claims tied to your data, your own voice. Those rules live with the coding agent, not in a
separate agent: the global `AGENTS.md` forbids invented facts (gaps become `[ADD: ...]`), and the
`jakes-voice` skill carries your voice profile, AI-tell count and claim ladder. Use any model
with it; start the node with `gemma4-128k` when the work is mostly prose.

### Changing a model's context

Kilo reaches Ollama through its OpenAI-compatible API, which cannot pass a context length
per request, so each model's context is baked into a variant. In `config.yaml`:

```yaml
model_variants:
  - qwen3.8-128k qwen3.8:27b 131072
```

The start script creates missing variants; they share the base model's weights, so they
cost no disk space. To change a context, add a variant with a new name (`qwen3.8-256k`),
then update `limit.context` in `kilo.jsonc` to match. `ollama_env_context_length` is
only the fallback for models without a variant.

Agentic tools lean hard on tool calling. If the agent starts producing malformed tool
calls, trying a different model is often faster than debugging prompts.

---

## Two settings worth understanding

The scripts handle both, but these are the ones that cause confusion when they are wrong.

### Context length

On a multi-GPU node, Ollama sums the visible VRAM and picks an enormous default context:

```
msg="vram-based default context" total_vram="64.0 GiB" default_num_ctx=262144
```

A 256K KV cache alongside your weights will crowd or exceed VRAM, and the symptom looks
like a broken model rather than a bad default. Every model gets an explicit context
instead — a variant per model, and a 65536 fallback for the rest.

### Keep-alive

By default Ollama unloads an idle model after five minutes, so the next request pays a
~9 second reload. `config.yaml` sets `-1` to hold it resident.

That removes reload latency. It does **not** help with the idle-GPU policy below, which
measures utilization rather than memory.

---

## Working with the idle-GPU policy

**Arc terminates GPU jobs after 2 hours of GPU inactivity, measured by utilization.**
Maximum job runtime is 72 hours, but the idle policy is what you will actually hit.

A model sitting loaded in VRAM produces no utilization between requests. Reading code,
stepping away for lunch, or an agent **waiting for you to approve a command on your
phone** all look idle to the scheduler.

Please don't generate synthetic GPU load to keep an allocation alive. GPU nodes are a
scarce shared resource, the policy exists because of real demand, and it would show in
utilization logs.

Work with it instead:

- Treat a session as a **focused burst** — a couple of hours of active work, not an
  editor left open all day
- Set Kilo's permissions so routine actions don't stop for approval (next section) — an
  agent that keeps working keeps the GPU busy
- Request realistic walltime; a 72-hour request you abandon after an hour helps nobody
- Make resumption cheap, so losing a session costs minutes
- Queue real work with `queue_work.sh`; it runs when the GPUs fall idle, overnight for example
- Set up phone messages: after 75 idle minutes you are warned, while there is still time to give the
  agent something to do
- For long non-interactive runs, use `sbatch` — batch jobs generate continuous load and
  the idle policy never fires

---

## Making sessions resumable

Since any session can end, the goal is that picking up again costs minutes rather than
re-explaining your whole project. Two layers do this:

| Layer | Holds | Lives in | Survives |
|---|---|---|---|
| **Project memory bank** | this project's rules, task list, progress, decisions | plain markdown in the repo, committed | anything git survives |
| **`brain`** | what helps *any* project: cluster facts, conda fixes, pipeline gotchas, your preferences | `~/.local/share/kilo-brain/brain.db` (home is shared) | node changes, new projects |

### The project memory bank

Keep working state in plain markdown **in your repo**, on the cluster filesystem, and
commit it. No servers, nothing to break, and it survives landing on a different node.

```
your-project/
├── AGENTS.md                # project rules and current state — Kilo reads it automatically
├── TASKS.md                 # the checklist the agent works through
├── .kilo/
│   └── kilo.jsonc           # project permissions
└── memory-bank/
    ├── progress.md          # append-only log of what changed
    └── decisions.md         # settled questions, so they aren't relitigated
```

You don't need to write these by hand. In a new project, ask the agent: *"Use
project-onboarding on this repo."* It reads the repo (README, envs, CLI, Snakefile) without
opening data files, creates whichever of these files are missing (it never overwrites), and
fills in `AGENTS.md`: current state, how to run and test, conda env names, and a "Don't read"
list of data and results directories. The scaffold script also works on its own:

```bash
bash ~/.kilo/skills/project-onboarding/scripts/init_project_memory.sh /work/$USER/my-project
bash ~/.kilo/skills/project-onboarding/scripts/init_project_memory.sh --check .   # report only
```

The `.kilo/kilo.jsonc` it writes uses Kilo's permission rules. Each tool is `allow`, `ask` or
`deny`, and when several patterns match, the **later** one wins, so the catch-all comes first.
Read-only inspection, dry runs (`snakemake -n`, `--lint`), `squeue`/`sacct` and local commits
are allowed. Everything else asks. These are denied: `rm -rf`, force pushes, `git reset --hard`,
`pip install --user`, `conda env remove`, and installs into `base` or `agentic-arc`:

```jsonc
{
  "permission": {
    "read": "allow",
    "edit": "allow",
    "bash": {
      "*": "ask",
      "snakemake -n*": "allow",
      "squeue*": "allow",
      "git commit*": "allow",
      "rm -rf*": "deny",
      "conda install -n agentic-arc*": "deny"
      // ... full list in the generated file
    }
  }
}
```

Kilo caches project config when it first opens a workspace — restart the session after
editing it.

### Two habits make this work

1. **End each session** by asking the agent to run its `session-handoff` skill. It ticks off
   `TASKS.md`, appends to `progress.md` (what changed, what was verified, what's open, what's next),
   records decisions, commits the specific files it changed, saves new cross-project facts to
   `brain`, and lists any SLURM jobs still running. The agent also does this on its own one hour
   before the job ends.
2. **Push before your walltime expires.** Every time. Agents commit, but push only where a
   project's `AGENTS.md` says they may.

### Saved before the time is up

The rule for every agent is to save in full one hour before the job ends. So that nothing depends on a
model remembering it, three things happen without one:

- Each new chat is told when the node's time is up, as a clock time.
- With 60 minutes left, `save_state.sh` records every project used on the node, and the chats of the
  last 24 hours (five at most) each get one `[walltime]` message: save first, then go on in small steps.
  A second record is made at 15 minutes. If Kilo hangs, `node_watch.sh` makes the records.
- Your phone gets a message at one hour.

A record is `~/.agentic-arc/saves/<project>-<number>/<time>/STATE.md` (`latest` points at the newest):
branch, commits, changed files, open tasks and plan steps, last progress notes, running jobs and the end
of each chat. In a git project all uncommitted and new files also go into a hidden commit,
`refs/agentic-arc/autosave/<time>`, without touching your branch, index or files. `STATE.md` gives the
command to get them back. Left out, and listed there: ignored files, files over 5 MB, and names that look
like passwords or keys. A project without git gets the write-up only. To make a record any time:

```bash
~/Agentic-ARC/SCRIPTS/save_state.sh /work/$USER/my-project
```

`kilo_walltime: false` and `node_watch: false` turn these off.

---

## Skills and long-term memory

`SCRIPTS/install_kilo_kit.sh` (setup step 6) installs everything in `KILO/`. The agent sees
each skill's one-line description and loads the full instructions only when a task matches.
You can also name a skill directly: *"use the test-pipeline skill"*.

### The dev loop

For any change beyond one code file or about 20 lines, the Code agent follows the `dev-loop` skill:

1. **Plan.** The read-only `planner` studies the code and drafts a plan; the agent corrects it and writes
   it to `.kilo/plans/` with checks: commands that plainly pass or fail. If the change is risky
   (scientific results, data, envs, long jobs) it stops and waits for your OK.
2. **Implement and test.** One step at a time, running the checks. It may not weaken a check to pass.
   Bugs start with a test that fails, refactors with tests that pass.
3. **Review.** It launches the read-only `reviewer`, which starts with an empty context, reads the diff,
   reruns the checks and reports defects. Each needs a line number and an input that goes wrong; finding
   nothing is a fine result. After three rounds without a pass the agent stops and asks you.
4. **Learn.** It saves what would help next time to `brain`, with how it was checked.

You still talk to one agent in one session. The helpers are child sessions it opens with
Kilo's `task` tool; each sends its own prompt to the same model and returns a report. They run one
after another, so a project still needs only one slot. llama-server keeps the main session's prompt in
system RAM meanwhile. The start script allows 32 GiB for that, or a quarter of the job's RAM if that is
less (`llama_arg_cache_ram`): a prompt over the limit is dropped and has to be read again.

A small plugin covers what a model tends to forget: it puts the memory briefing in each new session,
and when a session stops with unreviewed changes it sends one message starting `[dev-loop]` (two at
most per message of yours, none after you press stop). It counts edits made with Kilo's edit tools,
not files changed by shell commands. `kilo_dev_loop: false` turns it off.

`planner` and `reviewer` cannot use the edit tools, and commits, pushes, deletes, installs and `sbatch`
are denied to all helpers. Those are command patterns, not a sandbox: a test they run can still write
files.

### Specialists

Helpers for a piece of work that needs one, launched by the main agent or by you (*"have the r-expert
check this script"*). Each is told to write, fix or check:

| Agent | For |
|---|---|
| `python-expert` | scanpy/AnnData, pandas, pysam, command-line tools, plots, notebooks |
| `r-expert` | Seurat/Signac, DESeq2/edgeR, GenomicRanges, tidyverse, ggplot2, R Markdown |
| `shell-expert` | bash, SLURM scripts and job arrays, awk/sed |
| `snakemake-expert` | rules, checkpoints, config, per-rule envs, SLURM profiles |
| `performance-expert` | slow or memory-hungry code, measured before and after |
| `cleanup-expert` | refactoring and dead code, with results pinned by a test |
| `memory-keeper` | finds old decisions, files what a session taught, tidies duplicates |

They share the model with your chat, so they add no model knowledge. What they bring is a checklist of what
goes wrong in that language and a fresh context; each launch costs a new read of the code.
`memory-keeper` may edit only `memory-bank/` and cannot delete memories.

### When an agent loops

Two causes were found in Kilo 7.8.40 with Ollama:

1. **The model could not see its own reasoning.** Kilo sent the earlier thinking back in a field Ollama
   does not read, so each step showed the model that it had read a file but not why. `"interleaved":
   {"field": "reasoning"}` on the model in `kilo.jsonc` fixes that; the installer adds it. Chats fill up
   somewhat faster, because the thinking now stays in them.
2. **Kilo's own loop check misses it.** It compares calls within one answer, and these models make one
   call per answer.

The progress-check plugin covers the second. It does not try to list which commands are a loop and which are
normal; no such list is ever complete. It counts, and lets the agent judge with the facts in front of it.

**Every 100 tool calls** (`kilo_progress_every`) the agent gets a `[progress-check]` message with your request
and what was measured since the last one: files changed, commits, plan steps ticked, calls that brought
nothing new, failures that came back. It answers four questions (what is finished, is it closer to the
request, am I repeating myself, what is next) in a few lines under `## Progress` in the plan file, and goes on.
If it answers and stops, it is asked once to go on. You see all of this in the chat, also on the phone.

**Earlier**, when it is going nowhere:

| Measured | Check at | Turn stopped at |
|---|---|---|
| quick calls that brought nothing new (same call and result, lines already read, an edit undone) | 15, 30, 45 | 60 |
| changes followed by the same failure as before | 4, 8, 12 | 16 |

From the second early check in a row it is told to get a new plan from `planner`, or to ask you. A stopped
chat says so, and for main chats your phone gets a message: say what to do differently.

**Waiting is not looping.** A call that takes 20 seconds or more, a wakeup the agent scheduled for itself, or a
changed file starts the count at zero, whatever the command is. So an agent can follow a job for days.
Nothing is ever refused.

The design follows [Magentic-One](https://github.com/microsoft/autogen), which asks "is it done, are we in a
loop, are we making progress?" and re-plans after repeated stalls, and the periodic loop check in
[Gemini CLI](https://github.com/google-gemini/gemini-cli). The facts are counted by the plugin because agents
that only judge themselves tend to report progress that is not there
([Park and Choi, 2026](https://arxiv.org/abs/2607.25152), a preliminary draft). `kilo_progress_check: false` turns it off.

The idea and parts of the wording of the dev loop come from [ECC](https://github.com/affaan-m/ECC) (MIT), rewritten
for Kilo, local models and pipelines; see `KILO/THIRD_PARTY_NOTICES.md`.

### Skills

| Skill | The agent uses it to |
|---|---|
| `dev-loop` | plan, implement, test, get a review and save lessons for normal and risky code changes |
| `long-term-memory` | load `brain` at the start of every task, save durable facts, keep them current |
| `session-handoff` | close out a session: memory bank, commit, `brain` log; triggered by low walltime |
| `project-onboarding` | orient in a new repo and scaffold its memory bank |
| `hpc-environment` | survey the allocation read-only: job, walltime, partitions, quotas, modules, conda |
| `safe-cluster-work` | guardrails before deleting, touching data or envs, `scancel`, or pushing |
| `conda-envs` | build, verify and repair envs, including per-rule Snakemake envs |
| `snakemake-pipelines` | follow the click CLI + Snakemake layout; Snakemake 7 vs 8; pipeline hand-offs |
| `test-pipeline` | verify in tiers: static checks, lint and dry run, tiny data, then `sbatch` |
| `debug-pipeline` | find the right log, reproduce inside the rule's env, match symptom to fix |
| `literature-search` | search PubMed, screen, summarize and check citations, with a repeatable search log |
| `gget` | look up a few genes or sequences: Ensembl IDs, sequences, small BLAST, enrichment |
| `slurm-jobs` | send long or heavy work to `sbatch` instead of the interactive session |
| `house-style` | write code and READMEs the way your existing projects do |
| `jakes-voice` | draft, rewrite or audit prose in your voice: AI-tell count, claim ladder, house style |
| `learn-my-voice` | turn your edits of a draft (or your own papers) into confirmed rules in the voice profile |

They are written for this setup:

- **Local models.** Most skills are a short checklist of about 700 tokens. Listing all of them
  costs about 1.4K tokens. With AGENTS.md and the memory tools the standing cost is about 3.5K,
  plus up to 3K for the memory briefing.
- **The idle-GPU policy.** Long builds and pipeline runs go to `sbatch`, where they don't hold
  the GPU node your model runs on.
- **This environment.** No sudo or Docker; `base` and `agentic-arc` are off-limits; `/tmp` is
  node-local; never `cat` FASTQ/BAM/h5ad files.

Skills are plain Markdown in `KILO/skills/<name>/SKILL.md`. Edit them to match your work, then
re-run the installer. A skill's `name` must stay lowercase-hyphenated and match its folder.

### The `brain` memory server

A local MCP server (`KILO/mcp/brain/brain_server.py`): one standard-library Python file storing
memories in SQLite with ranked full-text search. Kilo starts it over stdio with each session.
There's no daemon, no port and no network. Its tools are `brain_context` (a briefing at the start
of a task), `brain_search`, `brain_save`, `brain_update`, `brain_forget` (archives;
recoverable), `brain_list` and `brain_log_session`.

- **Shared across nodes.** The database is in your home directory. On network filesystems
  (NFS, GPFS, Lustre) the server switches SQLite from WAL to rollback journaling, because WAL's
  shared-memory file is unsafe across nodes.
- **Facts carry their evidence.** `brain_save` takes `evidence` (the command and its result) and
  `supersedes` (the id of the fact it replaces). The old one is archived and points to the new one.
- **No secrets.** It refuses tokens, keys, passwords and credentials in URLs, and tells the agent
  to record where a secret lives instead.
- **Inspect it yourself:**
  ```bash
  B=~/.kilo/mcp/brain/brain_server.py
  python3 $B --cli stats                    # counts, journal mode, filesystem type
  python3 $B --cli context my-project       # what an agent sees for that project
  python3 $B --cli search "snakemake slurm"
  python3 $B --cli add preference "Pin snakemake<8 until run_config is ported"
  python3 $B --cli forget 42                # archive; `restore 42` undoes
  python3 $B --cli export > ~/brain-$(date +%F).json
  ```

`brain` uses keyword search. Semantic retrieval with local embeddings (`nomic-embed-text` runs
on the node) would be a later upgrade. The keyword layer covers most of the need, at no extra
operational cost.

`KILO/README.md` has the details: categories, environment variables, and what the installer
changes and backs up.

---

## Third-party skills

Some of the best agent skills are other people's projects. The kit can install them, but never
"the latest version": every source is pinned to one exact commit in `KILO/third_party.lock`.

| Source | Skills | Use | Phase |
|---|---|---|---|
| [humanizer](https://github.com/blader/humanizer) (MIT) | `humanizer` | rewrite AI-sounding prose in READMEs, docs, PR text | 1 |
| [diagram-design](https://github.com/cathrynlavery/diagram-design) (MIT) | `diagram-design` | architecture and data-flow diagrams as self-contained HTML/SVG | 1 |
| [ponytail](https://github.com/dietrichgebert/ponytail) (MIT) | `ponytail`, `ponytail-review`, `ponytail-audit` | smallest complete change; reviews that read beyond the diff | 2 |
| [superpowers](https://github.com/obra/superpowers) (MIT) | `systematic-debugging`, `verification-before-completion`, `test-driven-development`, `requesting-code-review`, `receiving-code-review` | process discipline; **only these five**, no bootstrap, no brainstorming | 3 |

Turn one on by uncommenting its line under `kilo_third_party:` in `config.yaml` and re-running
`install_kilo_kit.sh`. Comment it out again and the next run removes its skills. Add them one
phase at a time, and run the [evaluation](#evaluating-agents) before and after.

How it works:

- **Fetch once, by commit.** The installer fetches exactly the pinned commit into
  `~/.kilo/third_party/<name>/<sha>/` and checks it got that commit. Home is shared, so it's one
  download for every node. After that it installs from the cache, offline too.
- **Our changes are patches, not edits.** `KILO/patches/<name>/*.patch` are applied to a copy at
  install time. The one shipped shortens `diagram-design`'s description: upstream it lists all 54
  diagram types, which Kilo would put in every session's prompt.
- **Our skills come first.** A third-party skill with the same name as one of ours is refused.
  `AGENTS.global.md` sets the order when instructions conflict: your request, then the project's
  AGENTS.md, then cluster safety, then house style, then third-party process skills. Ponytail
  limits scope; house style decides form, so comments and docstrings stay.
- **Updating is deliberate:**
  ```bash
  ~/Agentic-ARC/SCRIPTS/third_party.sh --list                 # pins, cached, selected, installed
  ~/Agentic-ARC/SCRIPTS/third_party.sh --bump ponytail        # to upstream HEAD (or a SHA/tag)
  ```
  `--bump` fetches the new commit, shows per-file changes in the installed paths (the full diff
  is kept), checks that our patches still apply, and rewrites the lock line only when you
  confirm. Commit the lock, then re-run the installer.

`start_ai_session.sh` prints the standing context cost (skill descriptions, AGENTS.md, memory
tools). `python3 ~/Agentic-ARC/SCRIPTS/context_budget.py` gives the per-skill breakdown. Every
skill you add costs a little in every session, so keep only what earns it.

---

## Evaluating agents

To know whether a skill, model or prompt change helped, run the same tasks before and after.
Each project keeps its tasks in `eval/tasks/*.md`: a short header (`agent`, `timeout`, optional
`setup` patch, `check` command), then the prompt as you'd type it.

```bash
~/Agentic-ARC/SCRIPTS/eval_agents.sh --init /work/$USER/my-project     # skeleton, once
~/Agentic-ARC/SCRIPTS/eval_agents.sh --repo /work/$USER/my-project --label baseline
sbatch -p gpu2v100 ~/Agentic-ARC/SCRIPTS/eval_job.sbatch --repo /work/$USER/my-project --label colibri-iq2
~/Agentic-ARC/SCRIPTS/eval_agents.sh --summary /work/$USER/my-project  # compare labels
~/Agentic-ARC/SCRIPTS/eval_agents.sh --repo /work/$USER/my-project --label baseline --only 01,06   # rerun some tasks
```

`--summary` shows each task's latest run under a label, so rerunning a few tasks with `--only` under
the same label updates them in the comparison. `--timeline <project> <label> <task>` replays one run
step by step (tool calls, errors, tokens), for runs that time out or go astray.

The agent and the checks run with `PYTHONPATH` set to the task's worktree. Projects installed with
`pip install -e .` would otherwise import the package from the main checkout, so the tests would
check unchanged code instead of the agent's.

- **Isolated.** Each task runs in a throwaway git worktree of HEAD. The harness removes `eval/`
  from that worktree before the agent starts, so the agent can't read the checks or a planted
  bug's patch.
- **Measured.** It records whether the check passed, wall time, steps, input/output tokens, peak
  context, which skills fired, and the lines changed (useful for the ponytail A/B), together
  with the Kilo version, model and backend.
  - Results: `eval/results/<label>.tsv`. Commit these.
  - Logs and diffs: `eval/runs/` (git-ignored).
- **Batch-friendly.** `eval_job.sbatch` brings the model server up inside a batch job (it reads
  `inference_backend`), runs the eval and stops the server. That keeps the GPU busy, so the
  idle policy never fires, and you don't need to keep a session open.
  With `--model ollama/<variant>` it loads only that model. Use this to test a model that
  needs the whole node:
  ```bash
  sbatch -p gpu2v100 ~/Agentic-ARC/SCRIPTS/eval_job.sbatch --repo /work/$USER/my-project \
      --label qwen4-256k --model ollama/qwen4-256k
  ```
  That model is used for Kilo's side calls (titles, summaries) too. Without `--model` the job uses what
  the start script picks for the node, always with one slot, and records its name in the results.

NIH-RePORTER-Retriever is the first project with a set: planning a feature, adding a setting, a
planted bug, tests, a README section, a diagram and a review. See its `eval/README.md`. Planning
from the phone is judged by hand (count the exchanges); the eval checks the plan file.

---

## Bigger models with colibri

[colibri](https://github.com/JustVugg/colibri) (Apache-2.0) is a model server like Ollama, built
for mixture-of-experts models. Each word uses only a small part of such a model. colibri keeps
the always-used weights and the most-used experts on the GPUs, and the rest in RAM or on disk.
A 125B model then runs on cards that couldn't hold it, and the GPU memory it frees goes to the
KV cache, which is what limits context length.

The target is **Qwen3.8-Flash-Next** (125B MoE, with tool calling, native context 262,144
tokens):

| Build | Size | Notes |
|---|---|---|
| `qwen38-flash-next-iq2xs` | 80 GB | 2-bit experts; check tool-call quality |
| `qwen38-flash-next-iq3` | 88 GB | 3-bit experts; better quality where it fits |

Compare: today's 27B at 128K. colibri also runs the current models (`qwen38-27b`,
`qwen3-coder`), which is the fair like-for-like test.

**Qwen4 on colibri.** The same engine runs Qwen4-35B-A3B (`qwen4-35b-iq3`: 14 GB of weights
on the card; `qwen4-35b`: 24 GB), keeping the n-gram table in RAM and adding speculative
decoding with the model's MTP head. Ollama can hold this model whole, so colibri's streaming
gains little for it on `gpu2v100`. Its use case is one card (`gpu1v100`) at long context, and
the like-for-like comparison against Ollama.

**Status: wired in, not yet run on Arc.** Ollama stays the default until the steps below have
been measured.

1. **Survey the partitions** (read-only, a few minutes each). The reports land in
   `~/.agentic-arc/survey/`; ask an agent to save their facts to `brain`.
   ```bash
   sbatch -p gpu2v100 ~/Agentic-ARC/SCRIPTS/survey_partition.sbatch
   ```
2. **Install on a GPU node of the partition you'll use.** The build is per GPU type: V100 =
   `sm_70`, A100 = `sm_80`. V100s need CUDA 12.x, which the `colibri` conda env provides (or set
   `colibri_cuda_module`).
   ```bash
   ~/Agentic-ARC/SCRIPTS/install_colibri.sh --list          # what fits this node
   ~/Agentic-ARC/SCRIPTS/install_colibri.sh --background    # env, pinned source, build, download
   ~/Agentic-ARC/SCRIPTS/install_colibri.sh --check         # progress / what is installed
   ```
   The download is 80 GB or more and resumable; it goes to `/work`, never home.
3. **Switch:** set `inference_backend: colibri`, then run `start_ai_session.sh`. It starts
   colibri in the background, waits for the model, and prints the model id and the context it
   serves.
4. **Tell Kilo:** add that id under `provider.colibri.models` in `~/.config/kilo/kilo.jsonc` (the
   block is in `KILO/kilo.example.jsonc`). Set `limit.context` to the context reported in step 3,
   and point `model` and `small_model` at `colibri/<id>`. The start script warns until this matches.
5. **Measure:** run the evaluation under a new label and compare it with the Ollama baseline.

On context versus side calls: colibri serves one model. Either give it the full context with
one slot, or set `colibri_kv_slots: 2` and about half the context, so Kilo's titles and commit
messages run beside the main turn. Pick from measurements.

Back to Ollama at any time: `inference_backend: ollama`. `--stop` stops whichever server runs.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `ollama list` → `could not connect` | Server not running | `start_ai_session.sh --headless` |
| Server starts, `{"models":[]}` | `module load ollama` not run **inside** the screen session | Screen starts a fresh shell. Use the script, which handles it. |
| Ollama model missing from Kilo's picker | Not registered in `kilo.jsonc`, or the file has a syntax error | See setup step 5 |
| Pull fails with `412 … requires a newer version of Ollama` | The running server is old, even if `ollama --version` shows a new client | Check the `server:` line; `--stop` and start again (setup step 4) |
| `the running server is X, but ollama_bin is Y` | Server was started before you switched binaries | `--stop`, then start again |
| `ollama ps` shows `100% CPU` | CPU-only Ollama build (conda-forge's default pick) | Recreate the env from `ENV/agentic-arc.yml`, which pins the `cuda_129` build |
| `ollama ps` shows a CPU/GPU split | Weights + KV cache don't fit the card | Shorter-context variant, q8_0 KV cache, or a bigger partition |
| `unknown model architecture` on preload | Server older than the model — e.g. a large env's solve picked an old Ollama | Use the `agentic-arc` env (setup step 2); check the `server:` line |
| Workhorse keeps reloading | Two models competing for one card | On `gpu1v100`, point every Kilo role at one model |
| Kilo: `ECONNREFUSED` | Base URL uses `localhost` | Use `http://127.0.0.1:11434/v1` |
| `Playwright browser automation could not connect (MCP error -32000)` | Node too old, or Chromium can't run on the node | Turn off Browser Automation in Web Tools; check `node --version` |
| `npx -y ...` prints npx's help text | System Node v10 — its `npx` predates `-y` | Activate the conda env with Node 18+ (setup step 2) |
| `kilo remote stops at once` | Login expired, api.kilo.ai not reachable, or the chat database in use by Kilo on another node | The start script prints Kilo's own message and what to do; the full text is in `~/.agentic-arc/logs/kilo-remote-<node>.log` |
| `kilo remote` running, nothing in the phone app | It exposes the machine, not a session | In the app, start a new session and pick your machine |
| Phone session can't see your files | It's a Cloud Agent | Start the session on your machine instead |
| Phone can't pick a folder | Outside `kilo_remote_dir` | Widen `kilo_remote_dir`, then `--stop` and restart |
| Autostart did nothing | Desktop ignores `~/.config/autostart`, or conda not found | Read `~/.agentic-arc/logs/`; set `conda_base` |
| Chats sit at "Considering" for minutes or hours, no error | Kilo's 5-minute limit for the first word, or chats and helpers on different models reloading each other | Start Kilo with `start_ai_session.sh`, which fixes both. To see it: `grep -rh "Request timed out" ~/.local/share/kilo/log/ \| tail` |
| Model loads but is very slow | Part of it on the CPU, the prompt re-read every turn, or models swapping | `SCRIPTS/model_check.py <variant>` on the node, with no session working: it shows placement on each card, tokens/s, and whether the prompt is re-read every turn. |
| Session dies after ~2 hours | Idle-GPU policy | Expected. See above. |
| `nvidia-smi` finds nothing | Non-GPU partition | Relaunch on a `gpu*` partition |
| `project root does not exist` | `config.yaml` points somewhere that doesn't exist | Fix `project_root` |
| Job rejected for CPU count | Core counts halved when hyperthreading was disabled | Check with `scontrol show partition <name>` |
| `sbatch: error: The number of tasks is left blank` | Arc requires `--ntasks` and counts cores with it | Ask for cores with `-N 1 -n <cores>`, not `--cpus-per-task` alone |
| `Agentic-ARC not found` from a batch job | sbatch runs a copy of the script, so it can't see where the repo is | Submit with the full path to the script, or `AGENTIC_ARC_DIR=/path/to/Agentic-ARC sbatch ...` |
| Agent indexing hangs | Pointed at large data files | Exclude data directories from indexing |
| An agent repeats itself and no `[progress-check]` comes | Plugin not installed, or Kilo not restarted since | `start_ai_session.sh --status`; re-run `install_kilo_kit.sh`, restart kilo remote. `grep interleaved ~/.config/kilo/kilo.jsonc` should list your models |
| A chat stopped with `[progress-check]` | Three early checks changed nothing | Tell it what to do differently; the count starts at zero |
| No phone messages | Not set up, or the topic differs from the one in the app | `notify.sh --test`; `notify.sh --setup` makes a new topic |
| Queued work does not start | No server, no `kilo` command, under 90 minutes left, or the GPUs are busy | `~/.agentic-arc/logs/watch-<job>.log` |
| No `[dev-loop]` message or memory briefing in a new session | Plugin not installed, turned off, or Kilo not restarted since | `start_ai_session.sh --status` shows the `dev loop` line; re-run `install_kilo_kit.sh`, then restart kilo remote |
| The reviewer asks for approval on the phone | It ran a command your project's permissions don't allow | Approve it, or add the command to `.kilo/kilo.jsonc` |
| A model is missing from Kilo's picker | Not in `kilo.jsonc` (a normal install leaves models alone), or no Ollama variant yet | `install_kilo_kit.sh --models`; check `ollama list` for the variant; restart kilo remote, new session |
| `brain` missing from `kilo mcp list` | Not registered, or `kilo.jsonc` has a syntax error | Re-run `install_kilo_kit.sh`: it reports a file that doesn't parse. Then restart the session. |
| `brain` listed but fails to start | The Python it was registered with is gone (e.g. a removed conda env) | Set `brain_python: /usr/bin/python3` in `config.yaml`, then re-run the installer |
| Every memory save asks for approval | `brain_*` missing from your `permission` block | Re-run the installer (it adds them), or copy them from `KILO/kilo.example.jsonc` |
| Agent says it has no skills / a skill is missing | Not installed, or the session predates the install | `install_kilo_kit.sh`, then `/reload` or a new session. `start_ai_session.sh --status` shows how many are current. |
| `start_ai_session.sh` says skills are out of date | `git pull` updated `KILO/` | Re-run `install_kilo_kit.sh` (changed skills are backed up to `~/.kilo/backups/`) |
| `database is locked` from `brain` | Several sessions writing at once on a slow network filesystem | Retry; check `--cli stats` shows `journal: DELETE` on network storage. Force it with `BRAIN_JOURNAL=delete`. |
| Agent forgets context between sessions | No memory bank in the project, or the session ended without a handoff | `project-onboarding` once; `session-handoff` before walltime runs out |
| `could not fetch <sha>` for a third-party source | No network to GitHub on this node, or the commit is gone upstream | Run the installer where GitHub is reachable once; the cache serves every node afterwards |
| `patch ... no longer applies` | A bump moved upstream code our patch edits | Fix or drop the patch in `KILO/patches/<name>/`; `third_party.sh --bump` checks this before rewriting the lock |
| A third-party skill `has the same name as one of our skills` | Name collision | Ours win by design; drop that path from the lock line |
| `colibri is not installed for sm_70` (or `sm_80`) | Built on another GPU type | `install_colibri.sh` on a node of this partition (builds are per GPU type) |
| `colibri did not become ready` | Model still loading, or not enough RAM/VRAM | `colibri_startup_timeout`, the log the script points to, a smaller build (`--list`); or `inference_backend: ollama` |
| `kilo.jsonc has no entry for colibri model …` | Kilo doesn't know the served model id yet | Add it under `provider.colibri.models` (setup step 4 of the colibri section) |
| `CUDA 13.x cannot build for V100` | Wrong toolkit on PATH | Use the `colibri` env (CUDA 12.6) or a CUDA 12 module (`colibri_cuda_module`) |
| Eval: `uncommitted changes ... are NOT part of the eval` | Tasks run on HEAD | Commit first |

### Useful commands

```bash
start_ai_session.sh --status                # everything at a glance
squeue -u $USER                             # your jobs
squeue -h -j $SLURM_JOB_ID -o %L            # walltime remaining
sinfo -p gpu2v100 -o "%n %t %G"             # what's free on a partition
sacctmgr show assoc user=$USER format=partition,account   # partitions you can use
sbatch SCRIPTS/gpu_node.sbatch              # wait for a node; everything starts by itself
SCRIPTS/queue_work.sh list                  # work waiting for a node
SCRIPTS/save_state.sh <project>             # record a project's state now
screen -r ollama                            # attach to the server log (Ctrl-A D to leave)
screen -r kilo                              # attach to kilo remote
ollama ps                                   # what's loaded, and until when
SCRIPTS/third_party.sh --list               # third-party pins and what's installed
python3 SCRIPTS/context_budget.py           # standing context cost, per skill
SCRIPTS/install_colibri.sh --check          # colibri builds, setup, server
SCRIPTS/eval_agents.sh --summary <project>  # compare eval runs
```

Leave `screen` with **Ctrl-A D**, not Ctrl-C — Ctrl-C stops the process inside it.

### Diagnosing a failed portal launch

Each session writes a directory under your home:

```
~/ondemand/data/sys/dashboard/batch_connect/sys/bc_desktop/<cluster>/output/<session-uuid>/
```

`output.log` holds session stdout. `job_script_options.json` shows the `sbatch` arguments
the portal built, which is the fastest way to confirm what was actually requested.

---

## Repository layout

```
Agentic-ARC/
├── README.md
├── config.yaml                      # all settings live here
├── ENV/
│   ├── agentic-arc.yml              # session env: Ollama (CUDA 12.9), Node, zstd
│   ├── colibri.yml                  # colibri toolchain: CUDA 12.6, gcc 12, Python 3.11
│   └── AGI.yml                      # optional agent-framework env (langchain, aider, pytorch)
├── SCRIPTS/                         # run on the cluster
│   ├── lib_config.sh                # shared config parser and output helpers
│   ├── lib_third_party.sh           # pinned sources: lock, fetch-by-commit, cache, patches
│   ├── lib_colibri.sh               # colibri build/run helpers (per GPU type)
│   ├── setup_vscode_arc.sh          # one-time: install VS Code + extensions
│   ├── install_kilo_kit.sh          # one-time (+ after pulls): skills, agents, plugin, brain into Kilo
│   ├── kilo_models.py               # install_kilo_kit.sh --models / --drop-model: Kilo's model list
│   ├── model_check.py               # placement and speed of a model on this node's cards
│   ├── third_party.sh               # list / fetch / bump the pinned third-party sources
│   ├── install_colibri.sh           # optional: build colibri for this GPU type + get a model
│   ├── start_ai_session.sh          # per-session: Ollama or colibri + kilo remote + VS Code
│   ├── gpu_node.sbatch              # batch job: wait for a GPU node, start all, message the phone
│   ├── node_watch.sh                # per node: one-hour save, idle warning, queued work
│   ├── queue_work.sh                # line up tasks for the next free node
│   ├── save_state.sh                # record a project's state without a model
│   ├── notify.sh                    # messages to your phone
│   ├── eval_agents.sh               # run a project's eval tasks, record results
│   ├── eval_job.sbatch              # the same inside a batch job (server included)
│   ├── eval_parse.py                # metrics from kilo's JSON logs; result summaries
│   ├── context_budget.py            # standing context cost of the installed setup
│   └── survey_partition.sbatch      # read-only facts about a partition's nodes
└── KILO/                            # installed INTO Kilo (~/.config/kilo, ~/.kilo)
    ├── README.md                    # reference: installer details, brain tools, third-party
    ├── kilo.example.jsonc           # global Kilo config: Ollama + colibri providers
    ├── AGENTS.global.md             # instructions every session reads
    ├── third_party.lock             # every third-party source, pinned to a full commit SHA
    ├── patches/<name>/*.patch       # our changes to third-party sources, applied at install
    ├── eval-template/               # what eval_agents.sh --init copies into a project
    ├── agents/                      # planner, reviewer, language specialists, memory-keeper
    ├── plugin/dev-loop.ts           # memory briefing at start, reminder to review
    ├── plugin/progress-check.ts     # every 100 calls: still getting closer to the request?
    ├── plugin/walltime.ts           # one hour before the end: record projects, tell the chats
    ├── THIRD_PARTY_NOTICES.md       # licence of the ECC text adapted for the dev loop
    ├── mcp/brain/brain_server.py    # long-term memory MCP server (stdlib Python 3.6+)
    └── skills/<name>/SKILL.md       # our skills (some with scripts/)
```

`lib_*.sh` files are sourced by the other scripts, not run directly. Edit files in `KILO/` here,
not their installed copies: the next install replaces those (after backing them up).

---

## Notes and contributions

Verified on Arc in November 2026 with Ollama 0.15.6 and OnDemand 4.0.1 on the `gpu2v100`
partition, with the Kilo Code VS Code extension and Kilo CLI. Module versions, partition
defaults, policies, and Kilo itself change quickly — if something here is stale or wrong
on your account, corrections are welcome.

For Arc account and policy questions, go through the UTSA Service Now portal rather than
this repository.
