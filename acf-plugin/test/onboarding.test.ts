import { afterEach, describe, expect, test } from "bun:test"
import { mkdir, mkdtemp, readFile, rm, stat, unlink, utimes, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { dirname, join } from "node:path"
import { createPlugin, hostDirectories, tryCreateMarker } from "../index.ts"

type PluginContext = Parameters<ReturnType<typeof createPlugin>["setup"]>[0]
type SessionAPI = PluginContext["session"]
type ListAgents = PluginContext["agent"]["list"]
type Synthetic = Parameters<SessionAPI["synthetic"]>[0]
type Admission = {
  text: string
  stored_notice: { producer: string; key: string; kind: "event" }
}
const title = "# ACF system protocols"
const offerKey = "acf-onboarding"
const blankRoleKey = "acf-role-prompts-blank"
const full =
  [
    "## User Profile Parameters\nFunction: a test fixture.",
    "## Platform Notes\nLocal fixture.",
    "## Authorized Directories\nFixture root only.",
    "## Host\nacf-opencode.",
  ].join("\n\n") + "\n"
const declined =
  [
    "## User Profile Parameters\nuser declined UPP construction",
    "## Platform Notes\nuser declined Platform Notes construction",
    "## Authorized Directories\nuser declined Authorized Directories construction",
    "## Host\nuser declined Host construction",
  ].join("\n\n") + "\n"
const zero = 1_750_000_000_000
const twoHours = 7_200_000
const roots: string[] = []
const flushChecks = () => new Promise<void>((resolve) => setImmediate(resolve))

afterEach(async () => {
  for (const root of roots.splice(0)) await rm(root, { recursive: true, force: true })
})

async function install({
  writeLog,
  beforeLookup,
  listAgents = async () => ({ data: [] }),
  beforeSynthetic,
}: {
  writeLog?: (line: string) => void
  beforeLookup?: () => Promise<void>
  listAgents?: ListAgents
  beforeSynthetic?: () => Promise<void>
} = {}) {
  const root = await mkdtemp(join(process.env.OPENCODE_WORK_DIR || tmpdir(), "acf-plugin-test-"))
  roots.push(root)
  const config = join(root, "config")
  const state = join(root, "state")
  const file = join(config, "AGENTS.md")
  const marker = join(state, "acf", "onboarding.json")
  await mkdir(config)
  let time = zero
  // The host's stored rows, kept across activations as the database is: one copy of each producer and key per
  // session, stored when an admitted prompt's notice is promoted. A cancelled prompt stores nothing.
  const stored = new Map<string, Admission[]>()
  const storeNotice = (sessionID: string, notice: Admission) => {
    const rows = stored.get(sessionID) ?? []
    const same = (row: Admission) =>
      row.stored_notice.producer === notice.stored_notice.producer && row.stored_notice.key === notice.stored_notice.key
    if (!rows.some(same)) rows.push(notice)
    stored.set(sessionID, rows)
  }
  let messagesFail = false
  async function activate() {
    const synthetics: Synthetic[] = []
    const logs: string[] = []
    const lookup: string[] = []
    let catalogReads = 0
    const hooks = new Map<string, (event: unknown) => Promise<void>>()
    const api: SessionAPI = {
      async hook(name, fn) {
        hooks.set(name, fn as (event: unknown) => Promise<void>)
      },
      async get({ sessionID }) {
        lookup.push(sessionID)
        await beforeLookup?.()
        if (sessionID === "no-record") throw new Error("session lookup failed")
        return sessionID === "child" ? { parentID: "window-a" } : {}
      },
      async synthetic(input) {
        await beforeSynthetic?.()
        synthetics.push(input)
      },
      async messages({ sessionID, type }) {
        if (messagesFail) throw new Error("message lookup failed")
        expect(type).toBe("synthetic")
        return (stored.get(sessionID) ?? []).map(({ text, stored_notice }) => ({
          type: "synthetic",
          text,
          metadata: { stored_notice },
        }))
      },
    }
    await createPlugin(
      { config, state },
      () => time,
      (line) => {
        logs.push(line)
        writeLog?.(line)
      },
    ).setup({
      session: api,
      agent: {
        list() {
          catalogReads++
          return listAgents()
        },
      },
    })
    return {
      synthetics,
      logs,
      lookup,
      catalogReads: () => catalogReads,
      async prompt(sessionID = "window-a", metadata?: Record<string, unknown>, notices: Admission[] = []) {
        await hooks.get("prompt")!({ sessionID, notices, metadata })
        for (const notice of notices) storeNotice(sessionID, notice)
        return notices
      },
      /** A prompt whose admission is cancelled: the hook ran, but nothing is stored. */
      async cancelledPrompt(sessionID = "window-a") {
        const notices: Admission[] = []
        await hooks.get("prompt")!({ sessionID, notices, metadata: undefined })
        return notices
      },
      async context(sessionID: string, ...parts: string[]) {
        const event = {
          sessionID,
          notices: { requestOnly: "refuse" },
          system: parts.map((text) => ({ type: "text", text })),
          messages: [{ text: "User input should stay untouched." }],
        }
        const before = structuredClone(event)
        await hooks.get("context")!(event)
        expect(event).toEqual(before)
      },
      unsupportedPrompt: () => hooks.get("prompt")!({ sessionID: "window-a" }),
      unsupportedContext: (...parts: string[]) =>
        hooks.get("context")!({ sessionID: "window-a", system: parts.map((text) => ({ type: "text", text })) }),
    }
  }
  return {
    config,
    state,
    file,
    marker,
    activate,
    ...(await activate()),
    write: (text: string | Uint8Array) => writeFile(file, text),
    time: (value: number) => {
      time = value
    },
    readMarker: async () => JSON.parse(await readFile(marker, "utf8")),
    storeNotice,
    failMessages: (value: boolean) => {
      messagesFail = value
    },
  }
}

test("resolve the fork's explicit config, XDG and home paths independently", () => {
  const home = process.cwd()
  const config = join(home, "other-config")
  const xdgConfig = join(home, "xdg-config")
  const xdgState = join(home, "xdg-state")
  expect(
    hostDirectories(
      {
        OPENCODE_CONFIG_DIR: config,
        XDG_CONFIG_HOME: xdgConfig,
        XDG_STATE_HOME: xdgState,
      },
      home,
    ),
  ).toEqual({ config, state: join(xdgState, "opencode") })
  expect(hostDirectories({ XDG_CONFIG_HOME: xdgConfig, XDG_STATE_HOME: xdgState }, home)).toEqual({
    config: join(xdgConfig, "opencode"),
    state: join(xdgState, "opencode"),
  })
  expect(hostDirectories({}, home)).toEqual({
    config: join(home, ".config", "opencode"),
    state: join(home, ".local", "state", "opencode"),
  })
  expect(
    hostDirectories(
      {
        OPENCODE_CONFIG_DIR: "",
        XDG_CONFIG_HOME: xdgConfig,
        XDG_STATE_HOME: "",
      },
      home,
    ),
  ).toEqual({
    config: join(xdgConfig, "opencode"),
    state: join(home, ".local", "state", "opencode"),
  })
})

describe("prompt-hook headings", () => {
  test.each([
    ["all four present", full],
    ["declines under the standard headings", declined],
    ["a named profile with spaces and Unicode", full.replace("User Profile", "User-Ana María Profile")],
    ["level-three headings in mixed case", full.replaceAll("## ", "### ").toUpperCase()],
    ["CRLF", full.replaceAll("\n", "\r\n")],
    ["UTF-8 byte-order mark", "\uFEFF" + full],
  ])("no notice for %s", async (_label, text) => {
    const f = await install()
    await f.write(text)
    expect(await f.prompt()).toEqual([])
    expect(f.logs).toEqual([])
    expect(f.lookup).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
    expect(await readFile(f.file, "utf8")).toBe(text)
  })

  test("empty level-two and level-three headings do not borrow from peer sections", async () => {
    const f = await install()
    for (const heading of ["##", "###"]) {
      await f.write(full.replace("## Host\nacf-opencode.", `${heading} Host\n\t \n${heading} Other\nNonempty.`))
      expect((await f.prompt())[0]?.text).toContain("`host.md`")
    }
  })

  test("renamed and wrong-level headings aren't standard sections", async () => {
    const f = await install()
    await f.write(full.replace("## User Profile Parameters", "## About me").replace("## Host", "#### Host"))
    expect((await f.prompt())[0]?.text).toContain("`user-profile-parameters.md`, `host.md`")
  })

  test("a nested Authorized Directories is present; a differently named host section is not matched", async () => {
    const f = await install()
    const nested = full
      .replace("## User Profile Parameters", "## uSeR-Fixture PROFILE PARAMETERS")
      .replace("## Authorized Directories", "### AUTHORIZED directories")
      .replace("## Host", "### Custom OpenCode Build")
    await f.write(nested)
    const [offer] = await f.prompt()
    expect(offer?.text).toContain("`host.md`")
    for (const slug of ["user-profile-parameters", "platform-notes", "authorized-directories"])
      expect(offer?.text).not.toContain(`\`${slug}.md\``)
    expect(offer?.text).toContain("Re-read the file first and look for an equivalent section under another name.")
    expect(offer?.text).toContain(
      "ask the user whether to add the standard heading to it or rename its heading to the standard one; " +
        "until a standard heading is there, this offer returns in later sessions. Never write a duplicate section.",
    )
    expect(await readFile(f.file, "utf8")).toBe(nested)
  })

  test("a Setext level-two heading is a standard section; a level-one underline is not, as with #", async () => {
    const f = await install()
    const setext = full
      .replace("## Platform Notes\n", "Platform Notes\n--------------\n")
      .replace("## Authorized Directories\n", "  authorized directories  \n---\n")
      .replace("## Host\n", "Host\n====\n")
    await f.write(setext)
    const [offer] = await f.prompt()
    expect(offer?.text).toContain("`host.md`")
    for (const slug of ["user-profile-parameters", "platform-notes", "authorized-directories"])
      expect(offer?.text).not.toContain(`\`${slug}.md\``)
    expect(await readFile(f.file, "utf8")).toBe(setext)
  })

  test("a Setext heading's text line is not body text of the section before it", async () => {
    const f = await install()
    await f.write(full.replace("## Host\nacf-opencode.", "## Host\n\nOther notes\n-----------\nBody."))
    expect((await f.prompt())[0]?.text).toContain("`host.md`")
  })

  test.each([
    ["after a list item", "## Host\n- acf-opencode\n---\n"],
    ["after a blank line", "## Host\nacf-opencode.\n\n---\n"],
    ["after a quoted line", "## Host\n> acf-opencode\n---\n"],
  ])("--- %s is a thematic break, not a heading", async (_label, host) => {
    const f = await install()
    await f.write(full.replace("## Host\nacf-opencode.\n", host))
    expect(await f.prompt()).toEqual([])
  })

  test("neither a fenced template nor an HTML comment supplies a section", async () => {
    const f = await install()
    await f.write(
      full.replace("## Host\nacf-opencode.\n", "`````md\n## Host\nExample\n`````\n<!--\n## Host\nHidden\n-->\n"),
    )
    expect((await f.prompt())[0]?.text).toContain("`host.md`")
  })

  test("comment-only body and an empty fenced block do not complete a section", async () => {
    const f = await install()
    await f.write(full.replace("acf-opencode.", "<!-- TODO -->\n~~~md\n~~~"))
    expect((await f.prompt())[0]?.text).toContain("`host.md`")
  })

  test("a prose comment token cannot swallow a later heading or turn a comment line into one", async () => {
    const f = await install()
    await f.write(full.replace("Fixture root only.", "A literal `<!--` in prose."))
    expect(await f.prompt()).toEqual([])
    await f.write(full.replace("## Host", "<!-- example --> ## Host"))
    expect((await f.prompt())[0]?.text).toContain("`host.md`")
  })

  test("absent file yields one admission notice, not a synthetic, and no user-file write", async () => {
    const f = await install()
    const entries = await f.prompt()
    expect(entries).toHaveLength(1)
    expect(entries[0]?.stored_notice).toEqual({
      producer: "acf.hub",
      kind: "event",
      key: offerKey,
    })
    for (const name of ["user-profile-parameters.md", "platform-notes.md", "authorized-directories.md", "host.md"])
      expect(entries[0]?.text).toContain(name)
    expect(entries[0]?.text).toContain(join(f.config, "acf-onboarding"))
    expect(entries[0]?.text).not.toContain("damaged")
    expect(entries[0]?.text).toContain("user's approval")
    expect(f.synthetics).toEqual([])
    await expect(stat(f.file)).rejects.toMatchObject({ code: "ENOENT" })
  })

  test.each(["Windows-1252 rather than UTF-8", "directory in place of file"])("all missing: %s", async (kind) => {
    const f = await install()
    const wrongEncoding = kind.startsWith("Windows-1252")
    if (wrongEncoding) await f.write(Uint8Array.from([...new TextEncoder().encode(full), 0xe9]))
    else await mkdir(f.file)
    const [entry] = await f.prompt()
    expect(entry?.stored_notice.key).toBe(offerKey)
    expect(entry?.text).toContain(wrongEncoding ? "is not UTF-8" : "could not be read")
    expect(entry?.text).not.toContain("damaged")
    expect(entry?.text).toContain("Show the user what is there, if accessible, before writing")
    for (const slug of ["user-profile-parameters", "platform-notes", "authorized-directories", "host"])
      expect(entry?.text).toContain(`\`${slug}.md\``)
  })

  test("editing or removing the file is noticed at the next prompt in the same activation", async () => {
    const f = await install()
    await f.write(full)
    expect(await f.prompt()).toEqual([])
    await f.write(full.replace("## Host", "## Hoss")) // Same byte count, different heading.
    await utimes(f.file, new Date(zero), new Date(zero))
    expect((await f.prompt())[0]?.text).toContain("`host.md`")
    await unlink(f.file)
    expect((await f.prompt())[0]?.text).toContain("`user-profile-parameters.md`, `platform-notes.md`")
  })

  test("no second stored offer when one of two missing sections is finished", async () => {
    const f = await install()
    const partial = full.replace("## Authorized Directories\nFixture root only.\n\n", "")
    await f.write(partial.replace("## Host\nacf-opencode.\n", ""))
    const first = await f.prompt()
    expect(first).toHaveLength(1)
    expect(first[0]?.text).toContain("`authorized-directories.md`, `host.md`")
    await f.write(partial)
    const next = await f.prompt()
    expect(next).toHaveLength(1)
    expect(next[0]?.text).toContain("`authorized-directories.md`")
    expect(next[0]?.text).not.toContain("`host.md`")
    // Model per-session delivery-time dedupe without making the plugin own it.
    const delivered = new Set<string>()
    const store = ({ stored_notice: { producer, key } }: Admission) => delivered.add(`${producer}:${key}`)
    first.forEach(store)
    next.forEach(store)
    expect([...delivered]).toEqual([`acf.hub:${offerKey}`])
  })

  test("onboarding precedes an already attached terminal marker and accepts unknown origin", async () => {
    const f = await install()
    const terminal: Admission = {
      text: "[From user · terminal · 12:34]",
      stored_notice: {
        producer: "acf.interlink",
        key: "marker:fixture",
        kind: "event",
      },
    }
    const withMarker = await f.prompt("window-a", { acf: { origin: { channel: "tui", kind: "user" } } }, [terminal])
    expect(withMarker.map((entry) => entry.stored_notice.producer)).toEqual(["acf.hub", "acf.interlink"])
    expect(withMarker.at(-1)).toBe(terminal)
    const unknown = await f.prompt("window-a", {
      acf: { origin: { channel: "api", kind: "unknown" } },
    })
    expect(unknown[0]?.stored_notice.key).toBe(offerKey)
  })

  test("does not attach an old missing-section result after the file is completed during the session lookup", async () => {
    let completeFile: () => Promise<void>
    const f = await install({ beforeLookup: () => completeFile() })
    completeFile = () => f.write(full)
    expect(await f.prompt()).toEqual([])
    expect(f.lookup).toEqual(["window-a"])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
  })

  test("no onboarding or lease for subagents, known agent prompts or a failed lookup", async () => {
    const f = await install()
    expect(await f.prompt("child")).toEqual([])
    expect(
      await f.prompt("script", {
        acf: { origin: { channel: "interlink-cli", kind: "unknown" } },
      }),
    ).toEqual([])
    expect(
      await f.prompt("plugin", {
        acf: { origin: { channel: "plugin:fixture", kind: "agent" } },
      }),
    ).toEqual([])
    expect(await f.prompt("no-record")).toEqual([])
    expect(f.lookup).toEqual(["child", "no-record"])
    expect(f.logs).toEqual(["acf.hub: prompt check failed: session lookup failed"])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
  })

  test("a host without prompt notices does not take the lease", async () => {
    const f = await install()
    await f.unsupportedPrompt()
    expect(f.logs).toEqual(["acf.hub: this host does not supply stored prompt notices"])
    expect(f.lookup).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
  })
})

describe("onboarding marker", () => {
  test("exclusive create itself has only one winner, without the in-process queue", async () => {
    const f = await install()
    await mkdir(dirname(f.marker), { recursive: true })
    const a = { sessionID: "window-a", updatedAt: zero }
    const b = { sessionID: "window-b", updatedAt: zero + 1 }
    const won = await Promise.all([tryCreateMarker(f.marker, a), tryCreateMarker(f.marker, b)])
    expect(won.filter(Boolean)).toHaveLength(1)
    expect(await f.readMarker()).toEqual(won[0] ? a : b)
  })

  test("simultaneous prompts in distinct activations have one winner", async () => {
    const f = await install()
    const other = await f.activate()
    const [a, b] = await Promise.all([f.prompt("window-a"), other.prompt("window-b")])
    expect(a.length + b.length).toBe(1)
    expect(await f.readMarker()).toEqual({
      sessionID: a.length ? "window-a" : "window-b",
      updatedAt: zero,
    })
  })

  test("only the holder refreshes the clock; a different session can win at expiry", async () => {
    const f = await install()
    expect(await f.prompt()).toHaveLength(1)
    f.time(zero + twoHours - 1)
    expect(await f.prompt("window-b")).toEqual([])
    expect(await f.readMarker()).toEqual({
      sessionID: "window-a",
      updatedAt: zero,
    })
    expect(await f.prompt()).toHaveLength(1)
    expect(await f.readMarker()).toEqual({
      sessionID: "window-a",
      updatedAt: zero + twoHours - 1,
    })
    f.time(zero + 2 * twoHours - 2)
    expect(await f.prompt("window-b")).toEqual([])
    f.time(zero + 2 * twoHours - 1)
    expect(await f.prompt("window-b")).toHaveLength(1)
    expect(await f.readMarker()).toEqual({
      sessionID: "window-b",
      updatedAt: zero + 2 * twoHours - 1,
    })
  })

  test("contenders in one service cannot both replace an expired marker", async () => {
    const f = await install()
    await f.prompt()
    f.time(zero + twoHours)
    const other = await f.activate()
    const [b, c] = await Promise.all([f.prompt("window-b"), other.prompt("window-c")])
    expect(b.length + c.length).toBe(1)
    expect(await f.readMarker()).toEqual({
      sessionID: b.length ? "window-b" : "window-c",
      updatedAt: zero + twoHours,
    })
  })

  test("a small clock rollback keeps the lease; a far-future timestamp cannot pin it", async () => {
    const f = await install()
    expect(await f.prompt()).toHaveLength(1)
    f.time(zero - 1_000)
    expect(await f.prompt("window-b")).toEqual([])
    f.time(zero - 300_001)
    expect(await f.prompt("window-b")).toHaveLength(1)
    expect(await f.readMarker()).toEqual({
      sessionID: "window-b",
      updatedAt: zero - 300_001,
    })
  })

  test("an incomplete marker waits out the same expiry and then recovers", async () => {
    const f = await install()
    await mkdir(dirname(f.marker), { recursive: true })
    await writeFile(f.marker, "{")
    await utimes(f.marker, new Date(zero), new Date(zero))
    expect(await f.prompt()).toEqual([])
    f.time(zero + twoHours)
    expect(await f.prompt()).toHaveLength(1)
  })

  test("another root can clear the marker after all four sections are present", async () => {
    const f = await install()
    await f.prompt()
    await f.write(full)
    expect(await f.prompt("child")).toEqual([])
    expect(await f.readMarker()).toEqual({
      sessionID: "window-a",
      updatedAt: zero,
    })
    expect(await f.prompt("window-b")).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
  })

  test("a session already offered never takes the hold again, after a restart too; a fresh session gets the offer", async () => {
    const f = await install()
    expect(await f.prompt()).toHaveLength(1)
    await f.write(full)
    expect(await f.prompt()).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
    // A section removed later: the host stores one copy of the offer per session, so window-a cannot receive another.
    await f.write(full.replace("## Host\nacf-opencode.\n", ""))
    expect(await f.prompt()).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
    const restarted = await f.activate()
    expect(await restarted.prompt()).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
    const offer = await restarted.prompt("window-b")
    expect(offer).toHaveLength(1)
    expect(offer[0]!.text).toContain("Host")
    expect(await f.readMarker()).toEqual({ sessionID: "window-b", updatedAt: zero })
    // The holder's own later prompts still refresh its live hold.
    f.time(zero + 1_000)
    expect(await restarted.prompt("window-b")).toHaveLength(1)
    expect(await f.readMarker()).toEqual({ sessionID: "window-b", updatedAt: zero + 1_000 })
  })

  test("a holder whose offer is stored does not renew its hold once it has lapsed", async () => {
    const f = await install()
    expect(await f.prompt()).toHaveLength(1)
    f.time(zero + twoHours)
    expect(await f.prompt()).toEqual([])
    expect(await f.readMarker()).toEqual({ sessionID: "window-a", updatedAt: zero })
    expect(await f.prompt("window-b")).toHaveLength(1)
    expect(await f.readMarker()).toEqual({ sessionID: "window-b", updatedAt: zero + twoHours })
  })

  test("a cancelled prompt stores no offer, so its session can receive one later", async () => {
    const f = await install()
    expect(await f.cancelledPrompt()).toHaveLength(1)
    expect(await f.readMarker()).toEqual({ sessionID: "window-a", updatedAt: zero })
    f.time(zero + twoHours)
    expect(await f.prompt("window-b")).toHaveLength(1)
    await f.write(full)
    expect(await f.prompt("window-b")).toEqual([])
    await f.write(full.replace("## Host\nacf-opencode.\n", ""))
    // window-b's history holds the offer; window-a's does not.
    expect(await f.prompt("window-b")).toEqual([])
    expect(await f.prompt()).toHaveLength(1)
    expect(await f.readMarker()).toEqual({ sessionID: "window-a", updatedAt: zero + twoHours })
  })

  test("an offer already in a session's history blocks the hold even if this plugin never attached it", async () => {
    const f = await install()
    f.storeNotice("window-c", { text: "earlier offer", stored_notice: { producer: "acf.hub", key: offerKey, kind: "event" } })
    expect(await f.prompt("window-c")).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
    expect(await f.prompt("window-d")).toHaveLength(1)
  })

  test("a failed history lookup leaves no hold, and the next session can take it", async () => {
    const f = await install()
    f.failMessages(true)
    expect(await f.prompt()).toEqual([])
    await expect(stat(f.marker)).rejects.toMatchObject({ code: "ENOENT" })
    expect(f.logs.some((line) => line.includes("prompt check failed"))).toBe(true)
    f.failMessages(false)
    expect(await f.prompt("window-b")).toHaveLength(1)
    expect(await f.readMarker()).toEqual({ sessionID: "window-b", updatedAt: zero })
  })
})

describe("delivery check", () => {
  test("title as a line in a system part adds no stored notice or log", async () => {
    const f = await install()
    // No real acf-system.md on disk: inspect delivery, not the filesystem.
    await f.context("window-a", "Role prompt", `Instructions from: other/path.md\r\n${title}\r\nBody`)
    expect(f.synthetics).toEqual([])
    expect(f.logs).toEqual([])
    expect(f.lookup).toEqual([])
  })

  test.each([true, false])("title absent creates the exact stored notice (file exists: %s)", async (exists) => {
    const f = await install()
    const path = join(f.config, "acf-system.md")
    if (exists) await writeFile(path, title)
    await f.context("window-a", `A role mentions ${title}, without delivering it.`)
    expect(f.synthetics).toEqual([
      {
        sessionID: "window-a",
        text: expect.stringContaining(path),
        metadata: {
          stored_notice: {
            producer: "acf.hub",
            key: "acf-system-missing",
            kind: "event",
          },
        },
      },
    ])
    expect(f.synthetics[0]?.text).toContain("`instructions`")
    expect(f.synthetics[0]?.text).toContain("Verify in a fresh session")
    expect(f.logs).toHaveLength(1)
    expect(f.logs[0]).toContain("top-level window-a")
  })

  test("many steps across activations and concurrent renders report one warning per session", async () => {
    const f = await install()
    const other = await f.activate()
    await f.context("window-a", title) // Seeing the title once doesn't hide a later miss.
    await Promise.all([f.context("window-a", "No title"), other.context("window-a", "Same step, new render")])
    for (let step = 0; step < 10; step++) await other.context("window-a", "Tool continuation")
    expect([...f.lookup, ...other.lookup]).toEqual(["window-a"])
    expect(f.logs.length + other.logs.length).toBe(1)
    expect(f.synthetics.length + other.synthetics.length).toBe(1)

    await other.context("window-b", "No title in another session either")
    expect(other.lookup.at(-1)).toBe("window-b")
    expect(other.synthetics.at(-1)?.sessionID).toBe("window-b")
  })

  test("subagent requests with the title absent only log", async () => {
    const f = await install()
    await f.context("child", "Role prompt")
    await f.context("child", "Child continuation")
    expect(f.synthetics).toEqual([])
    expect(f.logs).toHaveLength(1)
    expect(f.logs[0]).toContain("subagent child")
    expect(f.lookup).toEqual(["child"])
  })

  test("without the fork's context notice policy, log instead of sending a plain synthetic", async () => {
    const f = await install()
    await f.unsupportedContext()
    expect(f.logs).toHaveLength(1)
    expect(f.synthetics).toEqual([])
  })

  test("a broken diagnostic sink cannot reject a prompt or stop the stored warning", async () => {
    const f = await install({
      writeLog: () => {
        throw new Error("diagnostic sink unavailable")
      },
    })
    expect(await f.prompt("no-record")).toEqual([])
    await f.context("window-a", "Role prompt")
    expect(f.synthetics).toHaveLength(1)
    expect(f.logs).toHaveLength(2)
  })
})

describe("role prompt check", () => {
  test("nonblank and omitted system fields pass without a session lookup", async () => {
    const f = await install({
      listAgents: async () => ({ data: [{ id: "fixture-role", system: "Valid role text." }, { id: "stock" }] }),
    })
    await f.context("window-a", title)
    await flushChecks()
    await f.context("window-a", title)
    await flushChecks()
    expect(f.catalogReads()).toBe(1)
    expect(f.lookup).toEqual([])
    expect(f.logs).toEqual([])
    expect(f.synthetics).toEqual([])
  })

  test("report only blank roles by ID, independently of the shared instructions title", async () => {
    const f = await install({
      listAgents: async () => ({
        data: [
          { id: "partner", system: "" },
          { id: "associate", system: " \t\n" },
          { id: "build" },
          { id: "principal", system: "Do not include this fixture prompt in a diagnosis." },
        ],
      }),
    })
    await f.context("window-a", title)
    await flushChecks()
    expect(f.lookup).toEqual(["window-a"])
    expect(f.logs).toHaveLength(1)
    expect(f.synthetics).toEqual([
      {
        sessionID: "window-a",
        text: expect.stringContaining('["associate","partner"]'),
        metadata: { stored_notice: { producer: "acf.hub", key: blankRoleKey, kind: "event" } },
      },
    ])
    expect(f.synthetics[0]?.text).not.toMatch(/fixture prompt|principal|build/)
    expect(f.logs[0]).not.toMatch(/fixture prompt|principal|build/)
  })

  test("check and write are not awaited by the hook and a concurrent render or reload cannot start a second scan", async () => {
    const catalog = Promise.withResolvers<Awaited<ReturnType<ListAgents>>>()
    const write = Promise.withResolvers<void>()
    const f = await install({ listAgents: () => catalog.promise, beforeSynthetic: () => write.promise })
    const other = await f.activate()
    await Promise.all([f.context("window-a", title), other.context("window-a", title)])
    await flushChecks()
    expect(f.catalogReads() + other.catalogReads()).toBe(1)
    expect(f.lookup.length + other.lookup.length).toBe(0)
    catalog.resolve({ data: [{ id: "partner", system: "" }] })
    await flushChecks()
    expect(f.lookup.length + other.lookup.length).toBe(1)
    expect(f.synthetics.length + other.synthetics.length).toBe(0)
    await other.context("window-a", title)
    write.resolve()
    await flushChecks()
    expect(f.synthetics.length + other.synthetics.length).toBe(1)
    expect(f.catalogReads() + other.catalogReads()).toBe(1)

    await other.context("window-b", title)
    await flushChecks()
    expect(f.catalogReads() + other.catalogReads()).toBe(2)
    expect(other.synthetics.at(-1)?.sessionID).toBe("window-b")
  })

  test("child and unsupported host contexts log without writing a synthetic", async () => {
    const f = await install({ listAgents: async () => ({ data: [{ id: "partner", system: "" }] }) })
    await f.context("child", title)
    await f.unsupportedContext(title)
    await flushChecks()
    expect(f.logs).toHaveLength(2)
    expect(f.logs).toContainEqual(expect.stringContaining("subagent child: ACF role prompt check:"))
    expect(f.logs.every((line) => line.includes('"partner"'))).toBe(true)
    expect(f.synthetics).toEqual([])
  })

  test("catalog failure stays off the request path and logs no configuration values", async () => {
    const f = await install({
      listAgents: async () => {
        throw new Error("private fixture value")
      },
    })
    await f.context("window-a", title)
    await flushChecks()
    expect(f.logs).toEqual(["acf.hub: could not complete the role prompt check for window-a"])
    expect(f.lookup).toEqual([])
    expect(f.synthetics).toEqual([])
  })

  test("a rejected warning write cannot reject the model hook or retry in the same session", async () => {
    const f = await install({
      listAgents: async () => ({ data: [{ id: "partner", system: "" }] }),
      beforeSynthetic: async () => {
        throw new Error("fixture inbox unavailable")
      },
    })
    await f.context("window-a", title)
    await flushChecks()
    await f.context("window-a", title)
    await flushChecks()
    expect(f.logs).toEqual([
      expect.stringContaining('"partner"'),
      "acf.hub: could not deliver the role prompt warning for window-a",
    ])
    expect(f.lookup).toEqual(["window-a"])
    expect(f.synthetics).toEqual([])
  })
})
