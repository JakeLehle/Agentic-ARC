// =============================================================================
// walltime.ts - Kilo plugin: no work is lost when the node's time runs out.
//
//   1. Every new chat is told when this SLURM job ends. A clock time, not a countdown,
//      so the text stays the same and the model server can reuse its prompt cache.
//   2. SAVE_AT minutes before the end, for each project worked on in this Kilo:
//      SCRIPTS/save_state.sh records its state and files at once, without the model, and
//      then each recent chat gets one "[walltime]" message asking for the full write-up
//      (session-handoff skill). At FINAL_AT minutes the files are recorded once more.
//
// It also notes the projects in use in ~/.agentic-arc/active/<job>/, so node_watch.sh can
// save them even if Kilo itself hangs. Outside a SLURM job it does nothing.
//
// Installed by SCRIPTS/install_kilo_kit.sh. Off: kilo_walltime: false in config.yaml,
// re-run the installer, restart Kilo.
// =============================================================================
import { execFile } from "node:child_process"
import { createHash } from "node:crypto"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs"
import { homedir, tmpdir } from "node:os"
import { join } from "node:path"

const SAVE_AT = 60 // minutes left
const FINAL_AT = 15
const RECENT_HOURS = 24 // chats used in this time get the message, newest first ...
const MAX_CHATS = 5 // ... but not more than this many
const CHECK_MS = Number(process.env.AGENTIC_ARC_WALLTIME_CHECK_MS) || 60_000
const REFRESH_MS = 10 * CHECK_MS // ask SLURM again: a job can be extended
const TAG = "[walltime]"
const AUTOMATIC = /^\[(walltime|progress-check|dev-loop)\]/ // messages from our plugins, not from you
const KIT_MARK = "kilo-agent-kit:begin"
const JOB = process.env.SLURM_JOB_ID

/** squeue %L (D-HH:MM:SS, HH:MM:SS, MM:SS) in minutes; undefined for UNLIMITED, INVALID, ... */
function minutes(left: string): number | undefined {
  const m = left.trim().match(/^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$/)
  if (!m) return
  return Number(m[1] ?? 0) * 1440 + Number(m[2] ?? 0) * 60 + Number(m[3]) + Number(m[4]) / 60
}

/** The Agentic-ARC folder: from start_ai_session.sh, or as the installer noted it. */
function repo() {
  if (process.env.AGENTIC_ARC_DIR) return process.env.AGENTIC_ARC_DIR
  try {
    return readFileSync(join(homedir(), ".agentic-arc", "dir"), "utf8").trim()
  } catch {
    return "/nonexistent"
  }
}

const run = (cmd: string, args: string[], timeout: number) =>
  new Promise<string>((done) => execFile(cmd, args, { timeout }, (err, out) => done(err && !out ? "" : String(out).trim())))

const clock = (ms: number) =>
  new Date(ms).toLocaleString("en-US", { weekday: "short", month: "short", day: "numeric", hour: "2-digit", minute: "2-digit", hour12: false })

export const Walltime = async ({ client, directory, worktree }: any) => {
  if (!JOB) return {}
  const root = worktree && worktree !== "/" ? worktree : directory
  const chats = new Map<string, { used: number; agent?: string; model?: any }>() // main chats
  const told = new Map<string, string>()
  const parents = new Map<string, string | null>()
  const script = join(repo(), "SCRIPTS", "save_state.sh")
  let end: number | undefined
  let asked = 0
  let saved = false
  let final = false
  let busy = false

  async function jobEnd() {
    if (Date.now() - asked > REFRESH_MS || end === undefined) {
      asked = Date.now()
      const m = minutes(await run("squeue", ["-h", "-j", JOB!, "-o", "%L"], 20000))
      if (m !== undefined) end = Date.now() + m * 60_000
    }
    return end
  }

  async function isHelper(id: string) {
    if (!parents.has(id)) {
      const r = await client.session.get({ path: { id } }).catch(() => undefined)
      if (!r?.data) return true
      parents.set(id, r.data.parentID ?? null)
    }
    return parents.get(id) !== null
  }

  function register() {
    try {
      const dir = join(homedir(), ".agentic-arc", "active", JOB!)
      mkdirSync(dir, { recursive: true, mode: 0o700 })
      writeFileSync(join(dir, createHash("sha1").update(root).digest("hex").slice(0, 16)), root + "\n")
    } catch {}
  }

  /** What was asked and answered last in each chat, for the write-up made without the model. */
  async function notes(ids: string[]) {
    let out = "# Chats\n"
    for (const id of ids) {
      const s = await client.session.get({ path: { id } }).catch(() => undefined)
      const r = await client.session.messages({ path: { id } }).catch(() => undefined)
      const said = (role: string, n: number) =>
        (r?.data ?? [])
          .filter((m: any) => m.info.role === role)
          .map((m: any) => m.parts.filter((p: any) => p.type === "text" && !p.synthetic).map((p: any) => p.text).join("\n").trim())
          .filter((t: string) => t && !AUTOMATIC.test(t))
          .slice(-n)
          .map((t: string) => "> " + t.slice(0, 1500).replace(/\n/g, "\n> "))
          .join("\n\n")
      out += `\n## ${s?.data?.title ?? id}\n\nChat ${id}. Last requests:\n\n${said("user", 3)}\n\nLast answers:\n\n${said("assistant", 2)}\n`
    }
    const file = join(mkdtempSync(join(tmpdir(), "arc-notes-")), "chats.md")
    writeFileSync(file, out, { mode: 0o600 })
    return file
  }

  async function saveFiles(ids: string[], left: number) {
    if (!existsSync(script)) return ""
    const out = await run(script, [root, "--reason", `${Math.round(left)} minutes left on the node`, "--notes", await notes(ids)], 600_000)
    return out.split("\n").pop() ?? ""
  }

  async function check() {
    const e = await jobEnd()
    if (e === undefined || !chats.size) return
    const left = (e - Date.now()) / 60_000
    if (left > SAVE_AT || left <= 0) {
      if (left > SAVE_AT + 5) saved = final = false // the job was extended
      return
    }
    const ids = [...chats]
      .filter(([, c]) => Date.now() - c.used < RECENT_HOURS * 3600_000)
      .sort((a, b) => b[1].used - a[1].used)
      .slice(0, MAX_CHATS)
      .map(([id]) => id)
    if (!saved) {
      saved = true
      if (left <= FINAL_AT) final = true
      const file = await saveFiles(ids, left)
      for (const id of ids) {
        const c = chats.get(id)!
        await client.session
          .promptAsync({
            path: { id },
            body: {
              agent: c.agent,
              model: c.model,
              parts: [
                {
                  type: "text",
                  text:
                    `${TAG} Automatic message from a plugin, not from the user. This node's job ends in ${Math.round(left)} minutes ` +
                    `(${clock(e)}). Save first, before anything else: bring the edit you are on to a state that runs, then follow the ` +
                    "session-handoff skill completely: progress entry, next steps in TASKS.md, plan ticks, running jobs, commit, " +
                    "brain_log_session. " +
                    (file ? `The files as they were just now are already recorded: ${file}. ` : "") +
                    "Then go on with the task if one is open, in small steps, committing each, and start nothing that cannot finish " +
                    `${FINAL_AT} minutes before the end. If this chat changed nothing since its last handoff, say so in one line and do nothing.`,
                },
              ],
            },
          })
          .catch(() => {})
      }
    } else if (!final && left <= FINAL_AT) {
      final = true
      await saveFiles(ids, left)
    }
  }

  const timer = setInterval(async () => {
    if (busy) return
    busy = true
    await check().catch(() => {})
    busy = false
  }, CHECK_MS)
  timer.unref?.()

  return {
    "experimental.chat.system.transform": async (input: any, output: any) => {
      const id = input?.sessionID
      if (!id || !output.system.some((t: string) => t.includes(KIT_MARK)) || (await isHelper(id))) return
      if (!told.has(id)) {
        const e = await jobEnd()
        told.set(
          id,
          e === undefined
            ? ""
            : `This node's SLURM job (${JOB}) ends ${clock(e)}. Compare with \`date\` before starting anything long. One hour before ` +
                `the end you get a "${TAG}" message: saving comes first then.`,
        )
      }
      if (told.get(id)) output.system[output.system.length - 1] += "\n\n" + told.get(id)
    },

    "chat.message": async (input: any, output: any) => {
      if (output?.parts?.some((p: any) => p.type === "text" && AUTOMATIC.test(p.text ?? ""))) return
      if (await isHelper(input.sessionID)) return
      chats.set(input.sessionID, {
        used: Date.now(),
        agent: input.agent ?? output?.message?.agent,
        model: input.model ?? output?.message?.model,
      })
      register()
    },

    "tool.execute.after": async (input: any) => {
      const c = chats.get(input.sessionID)
      if (c) c.used = Date.now()
    },

    event: async ({ event }: any) => {
      if (event.type === "session.created") parents.set(event.properties.info.id, event.properties.info.parentID ?? null)
      else if (event.type === "session.deleted") for (const m of [chats, told, parents]) m.delete(event.properties.info.id)
    },
  }
}
