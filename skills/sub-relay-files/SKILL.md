---
name: sub-relay-files
description: "Relay-file protocol for high-fidelity agent exchange in `Artifacts_Agents/relay-files/`. Load BEFORE creating, writing, consuming, or referencing any relay file; creating a handoff, delegation, review, report, or index; or delegating a relay-file write. It owns the mandatory filename schema, relay types, and headers; do not infer them or load it after the operation."
---

# Relay-File Protocol

## Purpose

Relay files move information between agents via the filesystem with higher fidelity than A2A messaging through intermediaries. They bypass the information degradation that occurs when content passes through an agent's context and is reconveyed.

Two functions:
- **Bypass**: Route existing content (A2A responses, analysis) to a file so a receiving agent gets the full original
- **Authored transfer**: Write purpose-built documents (handoffs, delegations, rich context) for another agent's consumption

## Directory

ACF's default path, which a project uses unless its `AGENTS.md` names another location for relay files (the filename schema below applies in either):

```
Artifacts_Agents/relay-files/
```

If the directory does not exist, the agent creating the first relay file creates it.

It holds relay files and their companions. A companion is a file or folder a relay carries with it — a patch, a receipt, an evidence file or bundle, the frozen copy of an instrument a result came from — named with the relay's filename stem (its name without `.md`) and a suffix: `{stem}.evidence.json`, `{stem}.evidence.zip`, `{stem}.evidence/`. A script meant to be run again is a tool, not a companion: it goes where the project keeps scripts, `Artifacts_Agents/scripts/{topic}/` unless the project's AGENTS.md names another place, and a relay cites its path. Raw run output stays in its run root (`/sub-workspace-hygiene`, *Run output*); what a relay's claims cite is committed as its companions.

## Filename Schema

```
{YYYY-MM-DDTHH-MM}_{type}_{description}.md
```

- `_` (underscore) separates structural fields
- `-` (hyphen) separates words within a field
- All lowercase, no spaces or special characters

### Relay Types

| Type | Function |
|------|----------|
| `handoff` | Session or phase transition document |
| `review` | Evaluation, critique, or validation of an artifact |
| `report` | Analysis, findings, research output |
| `delegation` | Task instructions and context for a subagent |
| `index` | Dataset maps, file inventories, structural catalogs |
| `response` | General agent output not fitting other types |

**Multi-successor handoffs.** Where a work sequence spans several sessions — a coordinated CP set, a phased implementation — one handoff kept current as work lands serves better than a new one per session. The form earns its place where each successor session would otherwise re-derive the same sequence, gates, and cross-artifact obligations from the source documents: substantive analysis, and its context cost is paid again every session.

## File Header (Mandatory)

```markdown
# {Descriptive Title}
- **Relay**: {type} | {full-agent-name} → {target-agent-or-role}
- **Created**: {YYYY-MM-DDTHH:MM}
- **Subject**: {one-line description of content and purpose}
- **Related**: {other relay files, session IDs, source artifacts — optional}

---
```

Agent identity is captured in the header, not the filename. Target may be a specific agent, a role, or `any`.

## Protocol

**Bypass** (existing content → file → receiving agent):
1. Obtain agent output via A2A
2. Write full response to relay file — no regeneration needed
3. Task receiving agent with file path(s); include context; use `task_id` (v2: `sessionID`) if continuing
4. Receiving agent reads, investigates, acts

**Authored transfer** (agent writes for another agent's consumption):
1. Author relay file directly — handoff, delegation, analysis, or findings
2. Deliver path via task prompt, session continuation, or state file
3. Target agent reads and acts

## Agent Discretion

Agents may adapt or extend the schema for project-specific needs (new types, additional header fields, adjusted conventions). **Requirement**: notify the user when schema modifications are made.

## Lifecycle

Choose a relay's home by its **immediate, prospective, or credible potential utility** to the project. Keep it as a current or archived project file while it supports active work or while current-file citation or SAMS search materially serves projected use. Use Git-only retention when an exact committed version preserves the needed evidence or rationale, expected retrieval is low, and a stable commit/path reference remains. Delete it entirely only when the “Stop rather than delete” authority gate in `/sub-workspace-hygiene` is satisfied and no credible utility, unique evidence, live dependency, or unresolved reference remains.

Load `/sub-workspace-hygiene` and read its `references/artifact-retention.md` for the full disposition criteria.

## Cross-Project Relay Files

Written to the **source project's** relay-files directory. The file header documents the target project. The receiving project may copy or reference at its discretion.
