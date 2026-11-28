---
name: sub-correspondences
description: "Direct file-based agent discussion when subagents cannot exchange A2A. Load `/sub-relay-files` first, then load this skill BEFORE initiating or delegating user-requested correspondence, discussion, debate, dispute resolution, multi-round engagement with specific arguments, or an exchange used to preserve orchestrator context for synthesis. Owns workspace/exchange/line-range/monitoring mechanics; use remains Principal discretion."
---

# Agent Correspondence Protocol

## Purpose

Enable subagent-to-subagent discussion via file-based correspondence, bypassing the limitation that subagents cannot exchange A2A messages directly. Agents write detailed reports, read each other's positions, and append responses. The written format produces more substantive analysis than A2A returns; brief A2A summaries keep the orchestrator informed without full file reads.

## Prerequisites

Load `/sub-relay-files` before initiating correspondence. Workspace files live in the project's relay-files folder, as `/sub-relay-files` defines it (`Artifacts_Agents/relay-files/` unless the project's `AGENTS.md` names another location), written `<relay root>` below; reuse each agent's Task session across the read-respond cycle when prior context is needed.

## Workspace Structure

```
<relay root>/<topic-foldername>/
├── associate-opus.md            # Agent A's correspondence
├── associate-opus.index.md      # Agent A's index (auto-generated)
├── associate-gpt.md         # Agent B's correspondence
├── associate-gpt.index.md   # Agent B's index (auto-generated)
└── ...                          # Additional agents as needed
```

**Folder naming**: Descriptive name for the task/subject. Creates a bounded workspace for that topic.

**File naming**: `{agent-name}.md` for correspondence, `{agent-name}.index.md` for auto-generated indexes. One pair per agent.

## Protocol

### Phase 1: Setup

1. Create the workspace folder: `<relay root>/<topic-foldername>/`
2. Frame the question or issue for each participating agent
3. Task each agent to write their initial report/position to their file
4. Each agent includes a correspondence header:

```markdown
# [Topic/Question] — [Agent Name]
- **Correspondence**: [topic-foldername] | [full-agent-name]
- **Created**: [YYYY-MM-DDTHH:MM]
- **Subject**: [one-line description of the topic under discussion]

---

## Initial Position

[Agent's initial analysis, position, or report]
```

5. Capture `session_id` from each agent's Task response for session persistence
6. Each agent runs the index generator on their file after writing (see **Index Generation**)

### Phase 2: Exchange Rounds

For each round:

1. **Relay reading instructions**: Tell each agent what to read:
   - File path(s) of other agent(s)' correspondence file(s)
   - Line offset and limit for new content only (from index files)

2. **Task agent to respond** (continue persistent session). The agent:
   - Reads specified content from other agent(s)' file(s) using Read tool with offset
   - Appends their response to their OWN file (never edits another agent's file)
   - Uses a clear section header:

   ```markdown
   ---

   ## Response to [Other Agent] — Round [N]

   [Response content]
   ```

   - Runs the index generator on their file after appending

3. **A2A summary**: Each agent reports:
   - A summary of their position
   - Assessment: convergence, disagreement, or need further exchange

4. **Read indexes for next round**: Orchestrator reads updated index files to get line ranges for the next round's reading instructions.

### Phase 3: Resolution

Continue rounds until: consensus, persistent disagreement with articulated reasoning, sufficient analytical depth, or diminishing returns.

The orchestrating agent then reviews the final state (or delegates synthesis), integrates findings, and reports the outcome to the user.

## Agent Instructions Template

When tasking an agent to participate in correspondence:

```
You are participating in a structured correspondence with [other agent(s)]
on the topic of [topic].

**Your workspace file**: `<relay root>/<foldername>/<your-name>.md`
**Other agent's file(s)**: `<relay root>/<foldername>/<other-name>.md`
**Index generator**: `[skill-path]/references/index-generator.js`

**For this round**:
- Read [other-name].md at offset [N], limit [L] (their latest response)
- Append your response to YOUR file with header: "## Response to [name] — Round [N]"
- Run the index generator on your file:
  bun "[skill-path]/references/index-generator.js" "<your-file-path>"
- In your A2A return: (1) summary of your position, (2) convergence assessment

Write thoroughly — the file format allows full argumentation and evidence.
```

## Constraints

- **One file per agent**: Write only to your own file. Never edit another agent's file.
- **Shared-artifact variant exception**: standard correspondences are one-file-per-agent; the Sequence-Gated Co-Analysis variant uses a single shared deliverable with strict sequential, append-only, own-section turns (above).
- **Append-only**: Never modify earlier content. Preserves correspondence history and guarantees stable index line numbers.
- **Session persistence mandatory**: Agents need prior context for coherent multi-round responses.
- **Index generation after every write**: Run the index generator after writing or appending.

## Index Generation

### The Script

`references/index-generator.js` — standalone JavaScript script, run with Bun; Node.js, where installed, runs it too. Generates/updates `{agent-name}.index.md` alongside the correspondence file.

**Invocation**:
```bash
bun "[skills-dir]/sub-correspondences/references/index-generator.js" "<correspondence-file>"
```

**Behavior**: Scans for `## ` headers (code-block aware), calculates line ranges, preserves timestamps from previous entries, gives new entries the machine's local time with its UTC offset. Outputs section count and latest section to stdout.

### Index File Format

```markdown
# Index: associate-opus
Last Updated: 2026-03-07T14:30
Total Lines: 92

| Lines | Section | Added |
|-------|---------|-------|
| 8-20 | Initial Position | 2026-03-07T14:30 |
| 21-55 | Response to Associate-GPT — Round 1 | 2026-03-07T15:12 |
| 56-92 | Response to Associate-GPT — Round 2 | 2026-03-07T16:45 |
```

**Lines**: Start-end range mapping to Read tool's `offset` and `limit` parameters.

## When to Use

| Scenario | Correspondences | Standard Pattern |
|----------|:-:|:-:|
| Agents need to directly engage each other's arguments | ✅ | |
| Complex disagreement requiring multi-round resolution | ✅ | |
| Detailed written argumentation needed (not summaries) | ✅ | |
| Principal needs to stay context-clean while agents debate | ✅ | |
| Simple parallel review (no interaction needed) | | ✅ Relay-files |
| Quick validation or sequential workflow | | ✅ A2A / standard |

## Multi-Agent Variants

- **Two-agent debate**: Core pattern. Most common.
- **Panel (3+ agents)**: Each agent reads all others' latest responses per round. Richer but more coordination overhead.
- **Sequence-Gated Co-Analysis (sequenced independence)**: agents build independent analyses *before* reading peers, then co-produce one shared deliverable, review each other and revise their own contributions, and a fresh agent integrates. Yields convergence-as-signal plus mutual cross-check/enrichment. **Mechanics (a deliberate exception to one-file-per-agent):** each agent first completes its independent analysis privately (own session, or its own file); contributors then append to **one designated shared deliverable in strict sequential turns** — never parallel writes — each under its own named section header, never modifying prior sections; after the initial reports, each agent may **append a post-review revision** reflecting peers (initial sections preserved — the append-only record keeps independent positions and the convergence signal intact); run the index generator after each append. Actor-agnostic (first practiced with Principals; extends to N subagents). See `/sub-acf-workflows` → Sequence-Gated Co-Analysis.
- **Structured roles**: Assign specific stances or lenses (e.g., advocate, critic, evidence evaluator) via the framing question.
- **Asymmetric expertise**: Pair a domain specialist with a critical evaluator (e.g., Partner with research context + Associate-Fresh with no anchoring).
