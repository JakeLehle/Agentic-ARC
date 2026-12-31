// =============================================================================
// progress-check.ts - Kilo plugin: is this chat still getting closer to its goal?
//
// It has no list of allowed or forbidden commands, and it never refuses a call. It counts
// what can be measured, and at the right moment puts those facts and the original request
// in front of the agent, which then judges, updates its plan and goes on.
//
// A check is sent
//   - every EVERY tool calls (kilo_progress_every in config.yaml, default 100)
//   - early, after every SPIN quick calls that brought nothing new, or every FUTILE times
//     that a change was followed by the same failure
// The 2nd early check in a row asks for a fresh plan from the planner. The 4th stops the
// turn, with a message in the chat and, if SCRIPTS/notify.sh is set up, on your phone.
//
// "Nothing new": the same call with the same result, lines already read in a file that has
// not changed, or an edit that restores an earlier version. Something new takes NEWS off
// the count, so one new call now and then does not hide a loop.
// Waiting is not looping, whatever the command: a call that takes WAITING seconds or more
// (sleep, a test run), a wakeup the agent scheduled, or a file that changed starts the
// count at zero. So a job can be followed for days.
//
// Modelled on Magentic-One's progress ledger (request done? in a loop? progress? then
// re-plan after repeated stalls) and Gemini CLI's periodic loop check. The facts are counted
// here because agents that only judge themselves tend to see progress that is not there.
//
// Installed by SCRIPTS/install_kilo_kit.sh. Off: kilo_progress_check: false in config.yaml,
// re-run the installer, restart Kilo.
// =============================================================================
import { execFile } from "node:child_process"
import { createHash } from "node:crypto"
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs"
import { homedir } from "node:os"
import { isAbsolute, join, relative, resolve } from "node:path"

const SPIN = 15
const FUTILE = 4
const STOP_AT = 4 // early checks in a row
const NEWS = 5
const WAITING = Number(process.env.AGENTIC_ARC_WAITING_MS) || 20_000
const TAG = "[progress-check]"
const SCHEDULED = /^\[scheduled (wakeup|cron task)\]/ // the agent's own, not from you
const AUTOMATIC = /^\[(progress-check|dev-loop|walltime|scheduled wakeup|scheduled cron task)\]/
const EDITS = new Set(["write", "edit", "apply_patch", "patch", "notebook_edit"])
const SCHEDULES = new Set(["schedule_wakeup", "cron_create"])
const NEUTRAL = new Set(["todowrite", "question", "plan_exit", "goal", "goal_report", "cancel_wakeup"])

type Lines = { version: string; total: number; ranges: [number, number][] }
type State = {
  calls: number // since the last check
  spin: number
  edits: number // ever, to tell "changed something, failed again" from "looked again"
  futile: number
  failures: Map<string, { n: number; edits: number }>
  seen: Set<string>
  files: Map<string, Lines>
  repeated: Map<string, number> // since the last check
  changed: Set<string> // since the last check
  head?: string // git commit and plan at the last check
  plan?: string
  agent?: string
  model?: any
  asked: boolean // a check was sent and its turn has not ended yet
  stopping: boolean // no more messages until you write: stopped by this plugin or by you
}

const hash = (s: string) => createHash("sha1").update(s).digest("hex")
const stable = (v: any): any =>
  v && typeof v === "object" && !Array.isArray(v)
    ? Object.fromEntries(Object.keys(v).sort().filter((k) => k !== "description").map((k) => [k, stable(v[k])]))
    : v
const cut = (s: string, n: number) => ((s = s.replace(/\s+/g, " ").trim()), s.length > n ? s.slice(0, n) + " ..." : s)

/** The Agentic-ARC folder: from start_ai_session.sh, or as the installer noted it. */
function repo() {
  if (process.env.AGENTIC_ARC_DIR) return process.env.AGENTIC_ARC_DIR
  try {
    return readFileSync(join(homedir(), ".agentic-arc", "dir"), "utf8").trim()
  } catch {
    return "/nonexistent"
  }
}

/** kilo_progress_every from config.yaml; 0 means only early checks. */
function every() {
  try {
    const m = readFileSync(process.env.AGENTIC_ARC_CONFIG || join(repo(), "config.yaml"), "utf8").match(/^kilo_progress_every:\s*(\d+)/m)
    if (m) return Number(m[1])
  } catch {}
  return 100
}

/** Lines [from, to] are inside what was read before. */
function covered(ranges: [number, number][], from: number, to: number) {
  let next = from
  for (const [a, b] of [...ranges].sort((x, y) => x[0] - y[0])) {
    if (a > next) break
    if (b >= next) next = b + 1
    if (next > to) return true
  }
  return next > to
}

export const ProgressCheck = async ({ client, directory, worktree }: any) => {
  const root = worktree && worktree !== "/" ? worktree : directory
  const EVERY = every()
  const states = new Map<string, State>()
  const parents = new Map<string, string | null>()
  const started = new Map<string, number>() // running calls

  const get = (id: string) => {
    let s = states.get(id)
    if (!s)
      states.set(
        id,
        (s = {
          calls: 0, spin: 0, edits: 0, futile: 0, failures: new Map(), seen: new Set(), files: new Map(),
          repeated: new Map(), changed: new Set(), asked: false, stopping: false,
        }),
      )
    return s
  }
  const path = (p: unknown) => (typeof p === "string" && p ? (isAbsolute(p) ? p : resolve(directory, p)) : "")
  const version = (p: string) => {
    try {
      const st = statSync(p)
      return st.isFile() ? `${st.mtimeMs}:${st.size}` : ""
    } catch {
      return ""
    }
  }

  async function isHelper(id: string) {
    if (!parents.has(id)) {
      const r = await client.session.get({ path: { id } }).catch(() => undefined)
      parents.set(id, r?.data?.parentID ?? null)
    }
    return parents.get(id) !== null
  }

  /** What you asked: the first message of the chat and the latest, also after a compaction or restart. */
  async function request(id: string) {
    const r = await client.session.messages({ path: { id } }).catch(() => undefined)
    const said = (r?.data ?? [])
      .filter((m: any) => m.info.role === "user")
      .map((m: any) => m.parts.filter((p: any) => p.type === "text" && !p.synthetic).map((p: any) => p.text).join("\n").trim())
      .filter((t: string) => t && !AUTOMATIC.test(t))
    const both = said.length > 1 ? [said[0], said[said.length - 1]] : said
    if (!both.length) return ""
    return `The request${both.length > 1 ? ", first and latest" : ""}: ${both.map((t: string) => `"${cut(t, 600)}"`).join(" and ")}\n\n`
  }

  // --- the facts -------------------------------------------------------------
  const git = (...args: string[]) =>
    new Promise<string>((done) =>
      execFile("git", ["-C", root, ...args], { timeout: 5000 }, (err, out) => done(err ? "" : String(out).trim())),
    )

  /** The newest plan file: "3 of 8 steps ticked in .kilo/plans/x.md". */
  function plan() {
    try {
      const dir = join(root, ".kilo", "plans")
      const newest = readdirSync(dir)
        .filter((f) => f.endsWith(".md"))
        .map((f) => join(dir, f))
        .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0]
      if (!newest) return ""
      const boxes = [...readFileSync(newest, "utf8").matchAll(/^\s*(?:[-*]|\d+\.)\s+\[([ xX])\]/gm)].map((m) => m[1] !== " ")
      return `${boxes.filter(Boolean).length} of ${boxes.length} steps ticked in ${relative(root, newest)}`
    } catch {
      return ""
    }
  }

  async function facts(s: State) {
    const out = [`${s.calls} tool calls`]
    const files = [...s.changed].map((f) => (f.startsWith(root + "/") ? relative(root, f) : f))
    out.push(files.length ? `files changed: ${files.slice(0, 6).join(", ")}${files.length > 6 ? ` and ${files.length - 6} more` : ""}` : "no file changed with the edit tools")
    const head = await git("rev-parse", "HEAD")
    if (head && s.head) out.push(`commits: ${(await git("rev-list", "--count", `${s.head}..HEAD`)) || "?"}`)
    s.head = head
    const now = plan()
    if (now) out.push(`plan: ${now}${s.plan && s.plan !== now ? ` (before: ${s.plan.split(" in ")[0]})` : s.plan ? " (the same as at the last check)" : ""}`)
    s.plan = now
    const top = [...s.repeated].filter(([, n]) => n > 1).sort((a, b) => b[1] - a[1]).slice(0, 3)
    if (top.length) out.push(`calls that brought nothing new: ${top.map(([c, n]) => `${c} (${n} times)`).join("; ")}`)
    if (s.futile > 1) out.push(`the same failure came back after ${s.futile} different changes`)
    return out.map((l) => `- ${l}`).join("\n")
  }

  // --- the check -------------------------------------------------------------
  /** early: 0 for a routine check, otherwise how many early checks in a row, this one included. */
  async function check(id: string, s: State, early: number, why: string): Promise<string> {
    const helper = await isHelper(id)
    const measured = await facts(s)
    s.calls = 0
    s.repeated.clear()
    s.changed.clear()
    const replan = helper
      ? "stop here and report to the main agent what you know and what is missing"
      : "launch the `planner` helper with the request, these facts and what did not work, and follow its new plan; or, if a decision is missing, ask the user and end your turn"
    return (
      `${TAG} Automatic message from a plugin, not from the user. ${why}\n\n` +
      (await request(id)) +
      `Counted since the last check:\n${measured}\n\n` +
      (helper
        ? "Consider, from these facts and not from memory:\n"
        : "Answer in at most six short lines, from these facts and not from memory. Write the answers with the edit tool under " +
          "`## Progress` in the plan file (or in TASKS.md; only if there is neither, in the chat):\n") +
      "1. What is finished, and what proves it (a file, a commit, a check that passes)?\n" +
      "2. Does it bring the request closer, or is it a side track?\n" +
      "3. Are you repeating yourself without learning anything?\n" +
      "4. What is the next step?\n\n" +
      (helper
        ? ""
        : "Tick the finished steps there too. Save a `brain` memory only if you learned something that lasts. ") +
      (early >= 2
        ? `This is early check ${early} in a row, so the present approach is not working: ${replan}. `
        : `If you are making progress, go on with the next step in this same turn; do not stop to wait for a reply. If not, ${replan}. `) +
      "If the request is done, say so and finish. If you are waiting for a job, that is fine, but do not sit and poll: " +
      (helper ? "report its state. " : "call `schedule_wakeup`, end your turn and look again then. ") +
      (early === STOP_AT - 1 ? "If nothing new comes after this check either, the turn is stopped." : "")
    )
  }

  const say = (id: string, s: State, text: string) =>
    void client.session
      .promptAsync({ path: { id }, body: { agent: s.agent, model: s.model, parts: [{ type: "text", text }] } })
      .catch(() => {})

  /** A model may answer the check and stop there, with the work half done. Once per check. */
  async function goOn(id: string, s: State) {
    await new Promise((r) => setTimeout(r, 1000)) // "idle" can come before the news that you pressed stop
    const status = (await client.session.status().catch(() => undefined))?.data?.[id]?.type
    const all = (await client.session.messages({ path: { id } }).catch(() => undefined))?.data ?? []
    if (s.stopping || (status && status !== "idle") || all[all.length - 1]?.info.error) return
    const at = all.findLastIndex((m: any) => m.info.role === "user")
    if (!all[at]?.parts.some((p: any) => p.type === "text" && p.text?.startsWith(`${TAG} Automatic`))) return
    const ownWork = (p: any) => p.type === "tool" && !/(\.kilo\/plans\/|TASKS\.md|memory-bank\/)/.test(String(p.state?.input?.filePath ?? ""))
    const since = all.slice(at + 1)
    if (!since.length || since.some((m: any) => m.parts.some(ownWork))) return
    say(id, s, `${TAG} You answered the check and stopped. If the request is done, or you need the user, say so in one line. Otherwise go on with the next step now.`)
  }

  async function stopTurn(id: string, s: State, what: string) {
    if (s.stopping) return
    s.stopping = true
    const helper = await isHelper(id)
    await client.session.abort({ path: { id } }).catch(() => {})
    const text =
      `${TAG} Stopped by a plugin, not by the user: ${what}, and ${STOP_AT - 1} progress checks did not change that. ` +
      "To go on, send a message that says what to do differently. A new chat often works better than a stuck one."
    // Shown in the chat without starting a new answer.
    await client.session.prompt({ path: { id }, body: { noReply: true, parts: [{ type: "text", text }] } }).catch(() => {})
    const sh = join(repo(), "SCRIPTS", "notify.sh")
    if (!helper && existsSync(sh))
      execFile(sh, ["An agent was stopped because it no longer made progress. Open the chat to redirect it."], { timeout: 20000 }, () => {})
  }

  // --- what one call brought ---------------------------------------------------
  /** False when the agent learned and changed nothing with it. */
  function isNews(s: State, tool: string, args: any, text: string): boolean {
    if (tool === "read") {
      const p = path(args?.filePath)
      const v = version(p)
      const lines = [...text.matchAll(/^(\d+): /gm)].map((m) => Number(m[1]))
      if (v && lines.length) {
        let f = s.files.get(p)
        if (!f || f.version !== v) s.files.set(p, (f = { version: v, total: Infinity, ranges: [] }))
        const [from, to] = [lines[0], lines[lines.length - 1]]
        const known = covered(f.ranges, from, to)
        if (!known) f.ranges.push([from, to])
        return !known
      }
    }
    if (EDITS.has(tool)) {
      const touched = args?.filePath
        ? [path(args.filePath)]
        : [...String(args?.patchText ?? "").matchAll(/^\*\*\* (?:Add|Update|Delete) File: (.+)$/gm)].map((m) => path(m[1].trim()))
      let news = false
      for (const p of touched) {
        let content = "deleted"
        try {
          content = readFileSync(p, "utf8")
        } catch {}
        const k = hash(p + "\0" + content)
        if (!s.seen.has(k)) news = true
        s.seen.add(k)
        s.changed.add(p)
      }
      if (news) {
        s.edits++
        s.spin = 0
      }
      return news || !touched.length
    }
    // After a change, the same command may well give the same answer: that is a new fact.
    const k = hash(`${s.edits}\0${tool}${JSON.stringify(stable(args ?? {}))}\0${text}`)
    if (s.seen.has(k)) return false
    s.seen.add(k)
    return true
  }

  return {
    config: async (cfg: any) => {
      // Kilo's own guard (doom_loop) compares only the calls inside one message, and then
      // halts the chat until someone answers. A setting of yours wins.
      if (typeof cfg.permission === "string") return
      cfg.permission = { ...(cfg.permission ?? {}) }
      cfg.permission.doom_loop ??= "allow"
    },

    "chat.message": async (input: any, output: any) => {
      const s = get(input.sessionID)
      s.agent = input.agent ?? output?.message?.agent ?? s.agent
      s.model = input.model ?? output?.message?.model ?? s.model
      const text = (output?.parts ?? []).filter((p: any) => p.type === "text" && !p.synthetic).map((p: any) => p.text ?? "").join("\n").trim()
      if (AUTOMATIC.test(text)) {
        if (SCHEDULED.test(text)) s.spin = 0
        if (!text.startsWith(TAG)) s.stopping = false // a new turn has begun
        return
      }
      // You wrote: count from here.
      const { agent, model, head, plan } = s
      states.delete(input.sessionID)
      Object.assign(get(input.sessionID), { agent, model, plan, head: head ?? (await git("rev-parse", "HEAD")) })
    },

    "tool.execute.before": async (input: any) => {
      started.set(input.callID, Date.now())
    },

    "tool.execute.after": async (input: any, output: any) => {
      const took = Date.now() - (started.get(input.callID) ?? Date.now())
      started.delete(input.callID)
      const { sessionID: id, tool, args } = input
      const s = get(id)
      if (s.stopping || typeof output?.output !== "string") return
      s.calls++
      const text = output.output as string
      const file = path(args?.filePath)
      const label = `${tool} ${cut(String(args?.command ?? (file.startsWith(root + "/") ? relative(root, file) : args?.filePath) ?? args?.pattern ?? args?.query ?? ""), 80)}`.trim()

      const before = [s.spin, s.futile]
      if (SCHEDULES.has(tool)) s.spin = 0
      else if (!NEUTRAL.has(tool)) {
        const news = isNews(s, tool, args, text)
        if (!news) s.repeated.set(label, (s.repeated.get(label) ?? 0) + 1)
        if (took >= WAITING) s.spin = 0
        else s.spin = news ? Math.max(0, s.spin - NEWS) : s.spin + 1
      }

      // A change, then the same failure as before the change. Numbers (times, addresses) differ.
      const exit = output.metadata?.exit
      if (tool === "bash" && typeof exit === "number" && exit !== 0 && !/^\s*(\(no output\))?\s*$/.test(text)) {
        const k = hash(text.slice(-800).replace(/0x[0-9a-f]+|\d+/gi, "#"))
        const f = s.failures.get(k) ?? { n: 0, edits: -1 }
        if (f.edits !== s.edits) f.n++
        f.edits = s.edits
        s.failures.set(k, f)
        s.futile = f.n
      }

      let early = 0
      let why = ""
      if (s.spin > before[0] && s.spin % SPIN === 0) {
        early = s.spin / SPIN
        why = `The last ${s.spin} quick calls brought nothing new.`
      } else if (s.futile > before[1] && s.futile % FUTILE === 0) {
        early = s.futile / FUTILE
        why = `After ${s.futile} different changes the same failure came back, so they do not touch its cause.`
      }
      if (early >= STOP_AT) return stopTurn(id, s, why.replace(/\.$/, "").replace(/^[A-Z]/, (c) => c.toLowerCase()))
      if (!early && !(EVERY && s.calls >= EVERY)) return

      const message = await check(id, s, early, why || `Time to look up from the work: ${s.calls} tool calls since the last check.`)
      if (await isHelper(id)) output.output += `\n\n${message}`
      else if (!s.stopping) {
        s.asked = true
        say(id, s, message)
      }
    },

    event: async ({ event }: any) => {
      const p = event.properties
      if (event.type === "session.idle") {
        const s = states.get(p.sessionID)
        if (!s?.asked) return
        s.asked = false
        void goOn(p.sessionID, s)
      } else if (event.type === "session.error" && states.has(p.sessionID)) get(p.sessionID).stopping = true
      else if (event.type === "session.created") parents.set(p.info.id, p.info.parentID ?? null)
      else if (event.type === "session.deleted") {
        states.delete(p.info.id)
        parents.delete(p.info.id)
      } else if (event.type === "session.compacted" && states.has(p.sessionID)) {
        // The earlier results are gone from the chat, so looking again is right.
        const s = get(p.sessionID)
        s.files.clear()
        s.seen.clear()
        s.spin = 0
      }
    },
  }
}
