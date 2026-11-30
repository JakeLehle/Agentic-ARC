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
- One command (or no command, with autostart) to bring the whole session up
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
chmod +x SCRIPTS/*.sh
```

Then set your paths in `config.yaml`:

```yaml
project_root: /work/$USER/my-project     # where VS Code opens
kilo_remote_dir: /work/$USER             # folder holding all your projects
conda_env: agentic-arc                   # env from environment.yml (setup step 2)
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
`environment.yml`: a GPU build of Ollama new enough for current models, the CUDA 12.9
libraries it loads, and Node.js for Kilo. Keeping it separate from your analysis
environments matters — inside a large environment the solver can quietly pick an old
Ollama, or the CPU-only build, to satisfy other packages.

Create it on a GPU node, so conda can see the NVIDIA driver:

```bash
conda env create -f ~/Agentic-ARC/environment.yml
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
the recommended workhorse below, needs **0.32.12 or newer**. The `agentic-arc`
environment provides one, and the start script uses it automatically whenever the
active environment contains Ollama — or set `ollama_bin` to point at a specific binary.

Run `start_ai_session.sh --headless` and check two lines of its output:

- `server:` reads 0.32.12 or newer. If not, an older server is still running:
  `--stop`, then start again.
- `ollama ps` shows `100% GPU`. `100% CPU` means a CPU-only build got installed.

Not using conda? `SCRIPTS/install_ollama.sh` installs the official Linux build into
`/work` without root; point `ollama_bin` at the path it prints. Current builds still run
on V100s: CUDA 13 dropped Volta, but Ollama ships a CUDA 12 runner alongside it and falls
back to it on its own. Either way, the NVIDIA driver must be 550 or newer — check the
header of `nvidia-smi`.

Pull the models (see [Models](#models) for why these):

```bash
ollama pull qwen3.8:27b          # workhorse
ollama pull qwen3-coder:30b      # fast helper (skip if you have qwen3-coder:latest)
```

The start script then creates the context-length variants listed in `config.yaml`.

### 5. Point Kilo at Ollama — once

The VS Code extension and the CLI share one config file,
`~/.config/kilo/kilo.jsonc`. Ollama models do not appear in Kilo's model picker until
they are registered there. Start from the example in this repo:

```bash
mkdir -p ~/.config/kilo
cp ~/Agentic-ARC/examples/kilo.jsonc ~/.config/kilo/kilo.jsonc   # or merge by hand
```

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

### 6. Start a session — every time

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
- preloads the models in `preload_models` so your first request isn't slow
- starts `kilo remote` in a second `screen` session, so your phone can reach the node
- launches VS Code on your project root

Options:

```bash
start_ai_session.sh --status             # report, change nothing
start_ai_session.sh --headless           # Ollama + kilo remote, no editor
start_ai_session.sh --no-remote          # no phone access
start_ai_session.sh --stop               # stop kilo remote and Ollama
start_ai_session.sh qwen3-coder-next-256k   # preload only this model
```

**Smoke test:** in the Kilo panel, ask the agent to run `hostname`. It should return your
compute node's name, confirming its terminal tool calling executes on the node.

**Before opening a real project,** exclude large data directories from Kilo's codebase
indexing. Pointing an indexer at multi-gigabyte data files on shared storage will hang it.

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

### Launching without a computer

Install autostart once:

```bash
~/Agentic-ARC/SCRIPTS/start_ai_session.sh --install-autostart
```

From then on, opening an Arc Virtual Desktop on a GPU partition runs the start script on
its own. Desktops on CPU partitions are detected and skipped. Output goes to
`~/.agentic-arc/logs/session-<jobid>-<node>.log`.

So the whole flow from a phone is:

1. Open `portal.arc.utsa.edu` in the phone's browser and launch an Arc Virtual Desktop on
   `gpu2v100`
2. Wait a minute or two once it shows **Running** — no need to open the desktop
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

Everything lives in `config.yaml` at the repo root. Both scripts read it, so there are no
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
| `conda_env` | `agentic-arc` | Env from `environment.yml`: Ollama, Node, the kilo CLI |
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
| `preload_models` | Loaded at startup, each onto its own GPU where they fit |

Kilo's own settings — model, providers, permissions, MCP servers — live in
`~/.config/kilo/kilo.jsonc` (global) and `.kilo/kilo.jsonc` (per project), not here.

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

Qwen3.8 and Qwen3-Coder-Next are hybrids: only one layer in four is ordinary attention
with a growing KV cache, the rest are Gated DeltaNet linear attention with a fixed-size
state. That is why they reach long contexts cheaply.

Long context costs time as well as memory. The first request in a session processes the
whole prompt; later turns reuse Ollama's prompt cache, so only new tokens are processed.

### Recommended tiers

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
- For long non-interactive runs, use `sbatch` — batch jobs generate continuous load and
  the idle policy never fires

---

## Making sessions resumable

Since any session can end, the goal is that picking up again costs minutes rather than
re-explaining your whole project.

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

An `AGENTS.md` worth copying:

```markdown
# Project: <name>

## Current state
<architecture in three or four sentences>

## How to work here
- Work through TASKS.md top to bottom; tick items off as they are done
- Run the tests after every change; a task is done when they pass
- Surgical edits only — no full-file rewrites unless asked
- At the end of a session, append what changed to memory-bank/progress.md and commit

## Don't read
data/raw/, results/, logs/
```

Project permissions in `.kilo/kilo.jsonc`. Each tool is `allow`, `ask`, or `deny`; when
several patterns match, the **later** one wins, so put the catch-all first:

```jsonc
{
  "permission": {
    "read": "allow",
    "edit": "allow",
    "bash": {
      "*": "ask",
      "pytest*": "allow",
      "git status*": "allow",
      "git diff*": "allow",
      "git add*": "allow",
      "git commit*": "allow",
      "rm -rf*": "deny",
      "git push --force*": "deny"
    }
  }
}
```

Kilo caches project config when it first opens a workspace — restart the session after
editing it.

Two habits make this work:

1. **End each session** by asking the agent to append what changed to `progress.md`.
   Thirty seconds, and it's what makes tomorrow's session start informed.
2. **Commit and push before your walltime expires.** Every time.

For retrieving knowledge *across* many projects, a vector store with local embeddings
(`nomic-embed-text` runs on the node) is the right tool — but get the markdown layer
working first. It solves most of the problem with none of the operational cost.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `ollama list` → `could not connect` | Server not running | `start_ai_session.sh --headless` |
| Server starts, `{"models":[]}` | `module load ollama` not run **inside** the screen session | Screen starts a fresh shell. Use the script, which handles it. |
| Ollama model missing from Kilo's picker | Not registered in `kilo.jsonc`, or the file has a syntax error | See setup step 5 |
| Pull fails with `412 … requires a newer version of Ollama` | The running server is old, even if `ollama --version` shows a new client | Check the `server:` line; `--stop` and start again (setup step 4) |
| `the running server is X, but ollama_bin is Y` | Server was started before you switched binaries | `--stop`, then start again |
| `ollama ps` shows `100% CPU` | CPU-only Ollama build (conda-forge's default pick) | Recreate the env from `environment.yml`, which pins the `cuda_129` build |
| `ollama ps` shows a CPU/GPU split | Weights + KV cache don't fit the card | Shorter-context variant, q8_0 KV cache, or a bigger partition |
| `unknown model architecture` on preload | Server older than the model — e.g. a large env's solve picked an old Ollama | Use the `agentic-arc` env (setup step 2); check the `server:` line |
| Workhorse keeps reloading | Two models competing for one card | On `gpu1v100`, point every Kilo role at one model |
| Kilo: `ECONNREFUSED` | Base URL uses `localhost` | Use `http://127.0.0.1:11434/v1` |
| `Playwright browser automation could not connect (MCP error -32000)` | Node too old, or Chromium can't run on the node | Turn off Browser Automation in Web Tools; check `node --version` |
| `npx -y ...` prints npx's help text | System Node v10 — its `npx` predates `-y` | Activate the conda env with Node 18+ (setup step 2) |
| `kilo remote` running, nothing in the phone app | It exposes the machine, not a session | In the app, start a new session and pick your machine |
| Phone session can't see your files | It's a Cloud Agent | Start the session on your machine instead |
| Phone can't pick a folder | Outside `kilo_remote_dir` | Widen `kilo_remote_dir`, then `--stop` and restart |
| Autostart did nothing | Desktop ignores `~/.config/autostart`, or conda not found | Read `~/.agentic-arc/logs/`; set `conda_base` |
| Model loads but is very slow | CPU offload — model too big for VRAM | `ollama ps` shows the CPU/GPU split. Smaller model, or bigger partition. |
| Session dies after ~2 hours | Idle-GPU policy | Expected. See above. |
| `nvidia-smi` finds nothing | Non-GPU partition | Relaunch on a `gpu*` partition |
| `project root does not exist` | `config.yaml` points somewhere that doesn't exist | Fix `project_root` |
| Job rejected for CPU count | Core counts halved when hyperthreading was disabled | Check with `scontrol show partition <name>` |
| Agent indexing hangs | Pointed at large data files | Exclude data directories from indexing |

### Useful commands

```bash
start_ai_session.sh --status                # everything at a glance
squeue -u $USER                             # your jobs
squeue -h -j $SLURM_JOB_ID -o %L            # walltime remaining
sinfo -p gpu2v100 -o "%n %t %G"             # what's free on a partition
sacctmgr show assoc user=$USER format=partition,account   # partitions you can use
screen -r ollama                            # attach to the server log (Ctrl-A D to leave)
screen -r kilo                              # attach to kilo remote
ollama ps                                   # what's loaded, and until when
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
├── config.yaml                  # all settings live here
├── environment.yml              # conda env: Ollama (CUDA 12.9), Node, zstd
├── examples/
│   └── kilo.jsonc               # Kilo config: Ollama provider and model tiers
└── SCRIPTS/
    ├── lib_config.sh            # shared config parser and output helpers
    ├── install_ollama.sh        # one-time: a current Ollama in /work
    ├── setup_vscode_arc.sh      # one-time: install VS Code + extensions
    └── start_ai_session.sh      # per-session: Ollama + kilo remote + VS Code
```

`lib_config.sh` is sourced by the other scripts, not run directly.

---

## Notes and contributions

Verified on Arc in November 2026 with Ollama 0.15.6 and OnDemand 4.0.1 on the `gpu2v100`
partition, with the Kilo Code VS Code extension and Kilo CLI. Module versions, partition
defaults, policies, and Kilo itself change quickly — if something here is stale or wrong
on your account, corrections are welcome.

For Arc account and policy questions, go through the UTSA Service Now portal rather than
this repository.
