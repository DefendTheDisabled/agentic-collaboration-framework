---
name: opencode-recovery-and-field-testing
description: "Recover a file version, such as lost or overwritten uncommitted work, from OpenCode's snapshot store when Git history, reflogs, known checkouts, and user copies lack it. Load before inspecting snapshot objects or before cleanup that could destroy recovery evidence: deleting an OpenCode data directory, test home, session, or producing checkout, or running git gc, prune, or repack on the snapshot store or a repository it borrows objects from. Also load before preparing a pre-merge field test of a change to OpenCode or an every-session plugin that could disrupt ordinary work, and, while sessions are running, before switching or restarting OpenCode or saving an edit to a role prompt, a tool, an instruction file or a skill description."
---

# OpenCode Snapshot Recovery and Field Testing


The recovery reference describes snapshot layout, schema, and capture timing for acf-opencode on OpenCode v2.2.5; recheck them for another build. Use the reference for the operation in front of you.

- **Recover a missing version or protect recovery evidence:** read [Snapshot-object recovery](references/snapshot-object-recovery.md) before inspecting objects or proceeding with cleanup that could destroy recovery evidence. If the cleanup could destroy evidence for a needed version, pause it and tell whoever authorized disposal. If ordinary Git history, a reflog, a known checkout, or a user copy already has the exact version, recover from that instead.
- **Put a candidate through ordinary work before merging:** read [Field testing](references/field-testing.md) before provisioning or activating a candidate that can disrupt sessions or alter shared state. A field test uses the user's real runtime and work; an isolated test answers a different question.

Finding bytes does not authorize writing them. Qualifying a candidate does not authorize running it on live state or merging it.

## What a change costs running sessions

Switching builds, restarting the service, and saving an edit to a role prompt, a tool, an instruction file (`AGENTS.md`, `acf-system.md`) or a skill description can each change what running sessions send or read next. A provider that caches prompts reuses a session's cache only up to the first change in its next request. Tools and system text come first, so a change there makes each session that resumes rebuild nearly all of its cache, once; on Claude models that keep earlier thinking, a change before a kept thinking block also makes that block unusable, and from GPT-6.2 on, OpenAI's Responses API drops the model's earlier reasoning that follows content inserted or edited before it. A role prompt is system text and costs the same. An edit to an instruction file or a skill description reaches running sessions as an appended notice instead, and a switch or restart that leaves tools, system text and the way earlier messages are sent unchanged costs much less.

- Put nonurgent changes to tools or system text into one switch or save, at a time when fewer sessions with warm caches will resume: a session whose cache has expired rebuilds it anyway, but one that kept earlier reasoning still loses it. Do not hold back a needed fix to save cache.
- The detail and the evidence are in [What a switch costs running sessions](https://github.com/DefendTheDisabled/acf-opencode/blob/v2.4.3-acf.1/docs/acf/launcher.md#what-a-switch-costs-running-sessions) in acf-opencode's launcher guide.