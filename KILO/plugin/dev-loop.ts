// =============================================================================
// dev-loop.ts - Kilo plugin: the parts of the dev loop that should not depend on
// the model remembering them. The loop itself is the dev-loop skill.
//
//   1. Memory   - puts the brain briefing for this project into a new session's
//                 instructions, once per session, so the text stays the same and
//                 the model server can keep reusing its prompt cache.
//   2. Review   - when a session stops with sizeable code changes that no reviewer
//                 has seen, sends one "[dev-loop]" message asking for the review.
//                 At most MAX_REMINDERS per message from you; never after you
//                 press stop, and never inside a planner or reviewer.
//   3. Compaction - keeps the plan file and the unreviewed files in the summary.
//
// It never edits files, runs project commands or approves anything. Only edits made
// with the edit/write/patch tools are counted, not files changed by shell commands.
//
// Installed to ~/.config/kilo/plugin/ by SCRIPTS/install_kilo_kit.sh. Turn it off
// with kilo_dev_loop: false in config.yaml, re-run the installer, restart Kilo.
// =============================================================================
import { execFile } from "node:child_process"
import { basename, extname, isAbsolute, relative } from "node:path"
import { tmpdir } from "node:os"

const MIN_FILES = 2 // remind at this many changed code files, or ...
const MIN_LINES = 20 // ... above this many changed lines (the skill's "small" limit)
const MAX_REMINDERS = 2
const BRIEFING_CHARS = 12000 // about 3,000 tokens
const TAG = "[dev-loop]"
// Messages from our plugins, or that the agent scheduled for itself; not from you.
const AUTOMATIC = /^\[(dev-loop|walltime|progress-check|scheduled wakeup|scheduled cron task)\]/
const KIT_MARK = "kilo-agent-kit:begin" // from AGENTS.global.md; absent in title/summary calls
const NOT_CODE = new Set([".md", ".txt", ".rst", ".log", ".csv", ".tsv"])

type State = {
  files: Set<string>
  lines: number
  reminders: number
  stopped: boolean
  plan?: string
  agent?: string
  model?: { providerID: string; modelID: string }
}

const count = (s: unknown) => (typeof s === "string" && s ? s.split("\n").length : 0)

/** [path, changed lines] for each file an edit tool call touched. */
function edits(tool: string, args: any): [string, number][] {
  if (tool === "write") return [[args?.filePath, count(args?.content)]]
  if (tool === "edit") return [[args?.filePath, Math.max(count(args?.oldString), count(args?.newString))]]
  if (tool === "apply_patch" || tool === "patch") {
    const out: [string, number][] = []
    for (const line of String(args?.patchText ?? "").split("\n")) {
      const m = line.match(/^\*\*\* (?:Add|Update|Delete) File: (.+)$/)
      if (m) out.push([m[1].trim(), 0])
      else if (out.length && /^[+-]/.test(line)) out[out.length - 1][1]++
    }
    return out
  }
  return []
}

export const DevLoop = async ({ client, directory, worktree }: any) => {
  const root = worktree && worktree !== "/" ? worktree : directory
  const states = new Map<string, State>()
  const parents = new Map<string, string | null>() // null: a main session
  const briefings = new Map<string, Promise<string>>()
  let brain: any

  const state = (id: string): State => {
    let s = states.get(id)
    if (!s) states.set(id, (s = { files: new Set(), lines: 0, reminders: 0, stopped: false }))
    return s
  }

  async function parentOf(id: string): Promise<string | null> {
    if (!parents.has(id)) {
      const r = await client.session.get({ path: { id } })
      if (!r?.data) throw new Error("no session " + id)
      parents.set(id, r.data.parentID ?? null)
    }
    return parents.get(id)!
  }

  async function mainSession(id: string): Promise<string> {
    for (let up = await parentOf(id); up; up = await parentOf(id)) id = up
    return id
  }

  const isCode = (file: string) => {
    if (NOT_CODE.has(extname(file).toLowerCase())) return false
    if (/(^|\/)(\.kilo|memory-bank)\//.test(file)) return false
    if (isAbsolute(file) && file.startsWith(tmpdir() + "/") && !root.startsWith(tmpdir() + "/")) return false
    return true
  }
  const short = (file: string) => {
    const r = isAbsolute(file) ? relative(root, file) : file
    return r.startsWith("..") ? file : r
  }
  const names = (s: State) => {
    const all = [...s.files].map(short)
    return all.slice(0, 8).join(", ") + (all.length > 8 ? ` and ${all.length - 8} more` : "")
  }

  function briefing(): Promise<string> {
    const [python, ...rest] = brain.command as string[]
    const args = [...rest, "--cli", "context", basename(root), "--max-chars", String(BRIEFING_CHARS)]
    const env = { ...process.env, ...(brain.environment ?? {}), PYTHONIOENCODING: "utf-8" }
    return new Promise((done) =>
      execFile(python, args, { env, timeout: 10000, maxBuffer: 1 << 20 }, (err, out, errOut) =>
        done(
          !err && out.trim()
            ? `${out.trim()}\n\n(Loaded by the dev-loop plugin for project '${basename(root)}' when this session started. ` +
                "This is your brain_context: no need to call it again.)"
            : `The memory briefing could not be loaded (${String(errOut || err || "no output").trim().split("\n").pop()}). ` +
                "Call brain_context yourself.",
        ),
      ),
    )
  }

  return {
    config: async (cfg: any) => {
      const b = cfg?.mcp?.brain
      if (b?.enabled !== false && Array.isArray(b?.command) && b.command.length > 1) brain = b
    },

    "experimental.chat.system.transform": async (input: any, output: any) => {
      const id = input?.sessionID
      if (!id || !brain || !output.system.some((t: string) => t.includes(KIT_MARK))) return
      try {
        if (await parentOf(id)) return // planner and reviewer search memory when they need it
      } catch {
        return
      }
      if (!briefings.has(id)) briefings.set(id, briefing())
      // Added to the last block, not pushed as a new one: Kilo sends each block as its own
      // system message, and Qwen chat templates may reject more than one.
      const text = await briefings.get(id)!
      output.system[output.system.length - 1] += "\n\n" + text
    },

    "chat.message": async (input: any, output: any) => {
      const s = state(input.sessionID)
      s.agent = input.agent ?? output?.message?.agent ?? s.agent
      s.model = input.model ?? output?.message?.model ?? s.model
      if (output?.parts?.some((p: any) => p.type === "text" && AUTOMATIC.test(p.text ?? ""))) return
      s.reminders = 0
      s.stopped = false
    },

    "tool.execute.after": async (input: any) => {
      if (input.tool === "task") {
        if (input.args?.subagent_type !== "reviewer") return
        const s = state(await mainSession(input.sessionID))
        s.files.clear()
        s.lines = 0
        return
      }
      const touched = edits(input.tool, input.args)
      if (!touched.length) return
      const s = state(await mainSession(input.sessionID))
      for (const [file, n] of touched) {
        if (!file) continue
        if (/(^|\/)\.kilo\/plans\/.+\.md$/.test(file)) s.plan = file
        if (!isCode(file)) continue
        s.files.add(file)
        s.lines += n
      }
    },

    "experimental.session.compacting": async (input: any, output: any) => {
      const s = states.get(input.sessionID)
      if (!s) return
      if (s.plan) output.context.push(`The current plan file is ${short(s.plan)}. Name it in the summary; re-read it before continuing.`)
      if (s.files.size) output.context.push(`Changed since the last review (list them in the summary): ${names(s)}`)
    },

    event: async ({ event }: any) => {
      const p = event.properties
      if (event.type === "session.created") parents.set(p.info.id, p.info.parentID ?? null)
      else if (event.type === "session.deleted") for (const m of [states, parents, briefings]) m.delete(p.info.id)
      else if (event.type === "session.error" && p.sessionID) state(p.sessionID).stopped = true
      if (event.type !== "session.idle") return

      const id = p.sessionID
      const s = states.get(id)
      if (!s || s.stopped || s.reminders >= MAX_REMINDERS) return
      if (s.files.size < MIN_FILES && s.lines <= MIN_LINES) return
      if (await parentOf(id)) return
      s.reminders++
      void remind(id, s)
    },
  }

  async function remind(id: string, s: State) {
    // "idle" can arrive before the news that you pressed stop: look at how the answer ended.
    await new Promise((r) => setTimeout(r, 1000))
    const all = (await client.session.messages({ path: { id } }).catch(() => undefined))?.data ?? []
    const last = all[all.length - 1]?.info
    // A chat that waits for its own next job check is not finished: ask after the last one.
    // The same for one that stopped at a progress check: that plugin first asks it to go on.
    const asked = all.filter((m: any) => m.info.role === "user").pop()
    const atCheck = asked?.parts?.some((p: any) => p.type === "text" && p.text?.startsWith("[progress-check] Automatic"))
    const status = (await client.session.status().catch(() => undefined))?.data?.[id]?.type
    if (s.stopped || status === "scheduled" || atCheck || last?.role !== "assistant" || last.error) {
      s.reminders--
      return
    }
    await client.session
      .promptAsync({
        path: { id },
        body: {
          agent: s.agent,
          model: s.model,
          parts: [
            {
              type: "text",
              text:
                `${TAG} Automatic message from a plugin, not from the user. Code changed and no reviewer has seen it: ` +
                `${names(s)}. Follow step 4 of the dev-loop skill now: rerun the checks, launch the reviewer with the ` +
                "task tool, and handle what it finds. If you are waiting for the user, or a review makes no sense " +
                "here, change nothing and say why in one line.",
            },
          ],
        },
      })
      .catch(() => {})
  }
}
