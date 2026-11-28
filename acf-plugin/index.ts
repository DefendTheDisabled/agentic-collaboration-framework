import type { Context, Plugin } from "@opencode/plugin/promise/plugin"
import type { SessionDomain, SessionHooks, StoredNotice } from "@opencode/plugin/promise/session"
import { randomUUID } from "node:crypto"
import { lstat, mkdir, readFile, rename, stat, unlink, writeFile } from "node:fs/promises"
import { homedir } from "node:os"
import { dirname, join, resolve } from "node:path"

// Keep the test doubles small without copying the fork's hook and method types.
// These imports are type-only; installing the plugin does not require the SDK.
type Hooks = {
  prompt: Pick<SessionHooks["prompt"], "sessionID" | "metadata" | "notices">
  context: Pick<SessionHooks["context"], "sessionID" | "notices" | "system">
}
type SessionAPI = {
  hook<K extends keyof Hooks>(name: K, fn: (event: Hooks[K]) => Promise<void>): Promise<unknown>
  get(input: Parameters<SessionDomain["get"]>[0]): Promise<Pick<Awaited<ReturnType<SessionDomain["get"]>>, "parentID">>
  synthetic(input: Parameters<SessionDomain["synthetic"]>[0]): Promise<unknown>
  /** acf-opencode's stored rows of a session; absent on stock hosts. */
  messages?(input: { sessionID: string; type: "synthetic" }): Promise<ReadonlyArray<unknown>>
}
type AgentRow = Awaited<ReturnType<Context["agent"]["list"]>>["data"][number]
type AgentAPI = { list(): Promise<{ data: readonly Pick<AgentRow, "id" | "system">[] }> }

const id = "acf.hub"
const blankRoleNotice = "acf-role-prompts-blank"
const sections = [
  { heading: "User Profile Parameters", slug: "user-profile-parameters" },
  { heading: "Platform Notes", slug: "platform-notes" },
  { heading: "Authorized Directories", slug: "authorized-directories" },
  { heading: "Host", slug: "host" },
] as const
type Section = (typeof sections)[number]
const titleLine = /^\uFEFF?# ACF system protocols[\t ]*$/m
const expiryMs = 2 * 60 * 60 * 1000
const clockSkewMs = 5 * 60 * 1000

export function hostDirectories(env = process.env, home = homedir()) {
  // The CLI service treats an empty override as unset, not its working directory.
  const override = env.OPENCODE_CONFIG_DIR === "" ? undefined : env.OPENCODE_CONFIG_DIR
  return {
    config: resolve(override ?? join(env.XDG_CONFIG_HOME || join(home, ".config"), "opencode")),
    state: resolve(join(env.XDG_STATE_HOME || join(home, ".local", "state"), "opencode")),
  }
}

function missingSections(text: string): readonly Section[] {
  const present = new Set<Section>()
  let levelTwo: Section | undefined
  let levelThree: Section | undefined
  let fence: string | undefined
  let inComment = false
  const markContent = (line: string) => {
    if (!line.trim()) return
    if (levelTwo) present.add(levelTwo)
    if (levelThree) present.add(levelThree)
  }
  const lines = text.split(/\r\n?|\n/)
  // A paragraph's first line followed by an underline of = or - is a Setext heading (levels 1 and 2). Only a line that
  // starts a paragraph qualifies: after a blank line, a heading, a fence or a comment, or at the start of the file.
  // A list item or quoted line followed by --- is a thematic break, not a heading.
  let paragraphStart = true
  for (let index = 0; index < lines.length; index++) {
    const line = lines[index] ?? ""
    const startsParagraph = paragraphStart
    paragraphStart = !line.trim()
    if (inComment) {
      if (line.includes("-->")) inComment = false
      paragraphStart = true
      continue
    }
    const delimiter = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line)
    if (fence) {
      if (delimiter?.[1]?.startsWith(fence) && !delimiter[2]?.trim()) {
        fence = undefined
        paragraphStart = true
      } else markContent(line)
      continue
    }
    if (delimiter?.[1]) {
      fence = delimiter[1]
      continue
    }
    // A commented-out template isn't an installation section or its body.
    if (/^ {0,3}<!--/.test(line)) {
      inComment = !line.includes("-->")
      paragraphStart = true
      continue
    }
    const atx = /^ {0,3}(#{1,6})(?:[\t ]+(.*)|$)/.exec(line)
    const underline = /^ {0,3}(=+|-+)[\t ]*$/.exec(lines[index + 1] ?? "")?.[1]
    const setext =
      !atx && underline && startsParagraph && /^ {0,3}\S/.test(line) && !/^ {0,3}(?:[-*+>]|\d{1,9}[.)])(?:[\t ]|$)/.test(line)
        ? { level: underline.startsWith("=") ? 1 : 2, text: line }
        : undefined
    if (setext) index++
    if (setext || atx) paragraphStart = true
    const level = setext?.level ?? atx?.[1]?.length
    if (level === undefined) {
      markContent(line)
    } else if (level <= 3) {
      const heading = (setext?.text ?? atx?.[2] ?? "")
        .replace(/<!--.*?-->/g, "")
        .replace(/(?:^|[\t ])#+[\t ]*$/, "")
        .trim()
        .toLowerCase()
      const section = /^user-\S(?:.*\S)? profile parameters$/.test(heading)
        ? sections[0]
        : sections.find((section) => section.heading.toLowerCase() === heading)
      if (level < 3) levelTwo = level === 2 ? section : undefined
      levelThree = level === 3 ? section : undefined
    }
  }
  return sections.filter((section) => !present.has(section))
}

type Inspection = {
  missing: readonly Section[]
  issue?: "unreadable" | "not-utf8"
}
const absent: Inspection = { missing: sections }
const unreadable: Inspection = { missing: sections, issue: "unreadable" }
const errorCode = (error: unknown) => (error as NodeJS.ErrnoException | null)?.code

function inspectFile(path: string) {
  let cached: { signature: string; inspection: Inspection } | undefined
  return async (): Promise<Inspection> => {
    try {
      const file = await stat(path, { bigint: true })
      if (!file.isFile()) {
        cached = undefined
        return unreadable
      }
      const signature = `${file.dev}:${file.ino}:${file.mode}:${file.size}:${file.mtimeNs}:${file.ctimeNs}`
      if (cached?.signature === signature) return cached.inspection
      const bytes = await readFile(path)
      let text: string | undefined
      try {
        text = new TextDecoder("utf-8", { fatal: true }).decode(bytes)
      } catch (error) {
        if (!(error instanceof TypeError)) throw error
      }
      const inspection: Inspection =
        text === undefined ? { missing: sections, issue: "not-utf8" } : { missing: missingSections(text) }
      cached = { signature, inspection }
      return inspection
    } catch (error) {
      cached = undefined
      return errorCode(error) === "ENOENT" ? absent : unreadable
    }
  }
}

// A managed home has one service. Locations and reloads can evaluate distinct
// copies of this module, so serialize lease transitions across them, not just
// within one activation. "wx" also fences simultaneous creation on disk.
const transitionKey = Symbol.for("agentic-collaboration-framework.onboarding.transitions")
const reportKey = Symbol.for("agentic-collaboration-framework.delivery.reported")
const processScope = globalThis as typeof globalThis & {
  [transitionKey]?: Map<string, Promise<void>>
  [reportKey]?: Set<string>
}
const transitions = (processScope[transitionKey] ??= new Map())
const reported = (processScope[reportKey] ??= new Set())

async function serialized<T>(path: string, action: () => Promise<T>): Promise<T> {
  const result = (transitions.get(path) ?? Promise.resolve()).then(action)
  const settled = result.then(
    () => undefined,
    () => undefined,
  )
  transitions.set(path, settled)
  try {
    return await result
  } finally {
    if (transitions.get(path) === settled) transitions.delete(path)
  }
}

async function removeMarker(path: string) {
  await unlink(path).catch((error: unknown) => {
    if (errorCode(error) !== "ENOENT") throw error
  })
}

function hasMarker(path: string) {
  return lstat(path).then(
    () => true,
    (error: unknown) => {
      if (errorCode(error) === "ENOENT") return false
      throw error
    },
  )
}

async function readMarker(path: string): Promise<{ sessionID?: string; updatedAt: number } | undefined> {
  try {
    const file = await lstat(path)
    if (!file.isFile()) throw new Error(`Expected a regular marker file at ${path}`)
    const bytes = await readFile(path, "utf8")
    try {
      const row = JSON.parse(bytes)
      if (
        typeof row?.sessionID === "string" &&
        row.sessionID &&
        Number.isSafeInteger(row.updatedAt) &&
        row.updatedAt >= 0
      )
        return { sessionID: row.sessionID, updatedAt: row.updatedAt }
    } catch {
      // A crash after exclusive open can leave an incomplete file.
    }
    // Treat an incomplete marker as live until its normal expiry.
    return { updatedAt: file.mtimeMs }
  } catch (error) {
    if (errorCode(error) === "ENOENT") return undefined
    throw error
  }
}

type Lease = { sessionID: string; updatedAt: number }
const markerText = (lease: Lease) => JSON.stringify(lease) + "\n"

export async function tryCreateMarker(path: string, lease: Lease) {
  try {
    await writeFile(path, markerText(lease), { flag: "wx", mode: 0o600 })
    return true
  } catch (error) {
    if (errorCode(error) === "EEXIST") return false
    throw error
  }
}

async function holdMarker(path: string, sessionID: string, updatedAt: number) {
  const prior = await readMarker(path)
  const lease = { sessionID, updatedAt }
  if (prior?.sessionID === sessionID) {
    const staged = `${path}.${randomUUID()}.tmp`
    try {
      await writeFile(staged, markerText(lease), { flag: "wx", mode: 0o600 })
      await rename(staged, path)
    } finally {
      await removeMarker(staged)
    }
    return true
  }
  const age = prior === undefined ? Infinity : updatedAt - prior.updatedAt
  if (age >= -clockSkewMs && age < expiryMs) return false
  if (prior) await removeMarker(path)
  else await mkdir(dirname(path), { recursive: true })
  return tryCreateMarker(path, lease)
}

const offerKey = "acf-onboarding"

// acf-opencode keeps one stored copy of a notice per producer and key in a session, and drops a later copy, so a
// session whose history already holds the offer cannot receive it again. The host's stored rows are the record: a
// prompt cancelled before admission stores nothing, and a rewind that removes the row makes the session eligible.
function holdsOffer(rows: ReadonlyArray<unknown>) {
  return rows.some((row) => {
    const stored = (row as { metadata?: { stored_notice?: { producer?: unknown; key?: unknown } } } | null)?.metadata
      ?.stored_notice
    return stored?.producer === id && stored.key === offerKey
  })
}

const notice = (key: string) => ({ producer: id, key, kind: "event" }) as const satisfies StoredNotice

// Native Interlink doesn't use the prompt hook. Where Core stamps origins,
// also skip known non-user prompts (such as the Interlink CLI). Ordinary API
// prompts may have no attribution; don't mistake "unknown" for non-user.
function nonUserPrompt(metadata: Hooks["prompt"]["metadata"]) {
  const origin = (metadata?.acf as { origin?: { kind?: unknown; channel?: unknown } } | undefined)?.origin
  return origin?.kind === "agent" || origin?.kind === "system" || origin?.channel === "interlink-cli"
}

function onboardingText(path: string, protocols: string, found: Inspection) {
  const names = found.missing.map((section) => section.heading).join(", ")
  const files = found.missing.map((section) => `\`${section.slug}.md\``).join(", ")
  const problem = found.issue
    ? `\`${path}\` ${found.issue === "not-utf8" ? "is not UTF-8" : "could not be read"}. Show the user what is there, if accessible, before writing.`
    : `\`${path}\` lacks nonempty sections with standard headings for ${names}.`
  return (
    `ACF onboarding: at prompt admission, ${problem}\n` +
    "Re-read the file first and look for an equivalent section under another name. " +
    "If one exists, ask the user whether to add the standard heading to it or rename its heading to the standard one; " +
    "until a standard heading is there, this offer returns in later sessions. Never write a duplicate section. " +
    `If the user is in this conversation, offer the matching protocols in \`${protocols}\` now, later, or not at all: ${files}. ` +
    "On deferral, write nothing; a later session can offer again. " +
    "Write only with the user's approval. To record a decline, use the protocol's heading and decline line."
  )
}

export function createPlugin(
  paths = hostDirectories(),
  now = Date.now,
  log: (line: string) => void = (line) => console.warn(line),
) {
  const globalFile = join(paths.config, "AGENTS.md")
  const protocols = join(paths.config, "acf-onboarding")
  const marker = join(paths.state, "acf", "onboarding.json")
  const systemFile = join(paths.config, "acf-system.md")
  const warn = (line: string) => {
    try {
      log(line)
    } catch {
      // A diagnostic sink must not make a user prompt or model request fail.
    }
  }
  return {
    id,
    async setup({ agent, session }: { agent: AgentAPI; session: SessionAPI }) {
      const inspect = inspectFile(globalFile)
      const contained = <K extends keyof Hooks>(name: K, fn: (event: Hooks[K]) => Promise<void>) =>
        session.hook(name, async (event) => {
          try {
            await fn(event)
          } catch (error) {
            warn(`${id}: ${name} check failed: ${error instanceof Error ? error.message : String(error)}`)
          }
        })

      const reportWarning = async (
        sessionID: Hooks["context"]["sessionID"],
        canStore: boolean,
        key: string,
        text: string,
      ) => {
        const { parentID } = await session.get({ sessionID })
        warn(`${id}: ${parentID === undefined ? "top-level" : "subagent"} ${sessionID}: ${text}`)
        // On the supported fork the policy is present even under "allow".
        // Without it an ordinary, potentially waking synthetic is not safe.
        if (parentID !== undefined || !canStore) return
        await session.synthetic({ sessionID, text, metadata: { stored_notice: notice(key) } })
      }

      const checkRolePrompts = async (sessionID: Hooks["context"]["sessionID"], canStore: boolean) => {
        try {
          const { data } = await agent.list()
          // Disabled agents aren't in the catalog. Omitted text is normal for
          // stock prompts; explicit blanks include failed file substitutions.
          const names = data
            .filter(({ system }) => system !== undefined && !system.trim())
            .map(({ id }) => id)
            .sort()
          if (!names.length) return
          const text =
            `ACF role prompt check: These agents loaded blank \`system\` text: ${JSON.stringify(names)}. ` +
            "Blank role text supplies no role instructions; an empty value falls back to OpenCode's default prompt. " +
            "If a custom role prompt was expected, check the affected agents' `system` settings and any files or environment variables they reference. " +
            "Let the user know if they are here and an expected role prompt is missing."
          await reportWarning(sessionID, canStore, blankRoleNotice, text).catch(() =>
            warn(`${id}: could not deliver the role prompt warning for ${sessionID}`),
          )
        } catch {
          // A catalog error can contain configuration data. Log no values.
          warn(`${id}: could not complete the role prompt check for ${sessionID}`)
        }
      }

      await contained("prompt", async (event) => {
        if (nonUserPrompt(event.metadata)) return
        if (!Array.isArray(event.notices)) {
          warn(`${id}: this host does not supply stored prompt notices`)
          return
        }
        if (!(await inspect()).missing.length && !(await hasMarker(marker))) return
        if ((await session.get({ sessionID: event.sessionID })).parentID !== undefined) return
        await serialized(marker, async () => {
          // The file may have changed during lookup or while waiting for a lease transition.
          const found = await inspect()
          if (!found.missing.length) return await removeMarker(marker)
          // A session whose history already holds the offer keeps refreshing a live hold it has, but never takes a
          // hold for an offer the host would drop: that would keep other sessions from being offered until it lapses.
          // The lookup comes before the hold, so a failed lookup leaves no hold behind.
          const lease = await readMarker(marker)
          const live = lease?.sessionID === event.sessionID && now() - lease.updatedAt < expiryMs
          if (!live && session.messages && holdsOffer(await session.messages({ sessionID: event.sessionID, type: "synthetic" })))
            return
          if (!(await holdMarker(marker, event.sessionID, now()))) return
          // Travel with the prompt: admission can still be cancelled. The host
          // decides delivery-time dedupe. Leave the provenance label next to
          // its user prompt, regardless of which of these two hooks ran first.
          event.notices.unshift({
            text: onboardingText(globalFile, protocols, found),
            stored_notice: notice(offerKey),
          })
        })
      })

      await contained("context", async (event) => {
        const { sessionID, notices } = event
        const report = `${paths.state}\0${sessionID}`
        const roleCheck = `${report}\0${blankRoleNotice}`
        if (!reported.has(roleCheck)) {
          reported.add(roleCheck)
          // Run after activation, but never gate a model request on this read
          // or the resulting warning write. Capture no mutable request data.
          const canStore = notices !== undefined
          setImmediate(() => void checkRolePrompts(sessionID, canStore))
        }
        if (event.system.some((part) => titleLine.test(part.text))) return
        if (reported.has(report)) return
        // Claim before awaiting to cover re-renders, continuations and reloads.
        reported.add(report)
        // The notice can arrive after a fix. A session can also retain its old
        // system text when Core delivers changed instructions in its history.
        const text = `The ACF system protocols title was missing from the system text of a request in this session. If the user is here, let them know. Verify in a fresh session; if the title is still missing, check that \`${systemFile}\` exists and that the \`instructions\` setting points to it (normally with an absolute path).`
        await reportWarning(sessionID, notices !== undefined, "acf-system-missing", text)
      })
    },
  } satisfies Plugin
}

export default createPlugin()
