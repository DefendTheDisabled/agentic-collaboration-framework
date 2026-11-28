---
name: spec-dev
description: "Formal specification creation, update, versioning, and integrity. Load for new/revised SPEC versions, post-change consistency verification, changelog-vs-content review, or post-compaction recovery that may have dropped updates."
---

# SPEC Development Skill

## 1. Overview

Frameworks for SPEC updates at every scale — from small config corrections to multi-session rewrites.

**Core insight**: The changelog is a **verification tool** and **compaction recovery checkpoint**, not just documentation. Changelog claims can be cross-referenced against actual content to detect discrepancies.

### Scale Assessment

Before starting any SPEC update, classify its scale. Scale determines which phases apply and how much rigor is warranted.

| Scale | Indicators | Phases That Apply |
|-------|-----------|-------------------|
| **Small** | <500 lines changed, <3 Parts affected, single source | 1 (drafting), 5 (finalization), verification checklist |
| **Medium** | 500–1500 lines, 3–5 Parts, multiple sources | 0 (pre-drafting), 1, 2 (validation gate), 4 (decisions), 5 |
| **Large** | >1500 lines, >5 Parts, multi-session | ALL phases, including Phase 3 (intelligent audit) |

Agent discretion applies — a small update touching a load-bearing concept (e.g., terminology rename) may warrant medium-scale rigor due to propagation risk. Large updates with interdependent changes should usually be done in a single version — phasing interdependent changes creates more coordination cost than it saves.

## 2. SPEC Update Lifecycle

```
Phase 0: Pre-Drafting → Phase 1: Drafting → Phase 2: Validation Gate
    → Phase 3: Intelligent Audit → Phase 4: User Decisions → Phase 5: Finalization
```

Not every update needs every phase. Small updates skip directly to Phase 1. The lifecycle is a framework, not a mandatory pipeline.

## 3. Phase 0: Pre-Drafting Requirements (Medium/Large)

Before drafting, produce or verify:

- **Requirements document**: Map each required change to specific SPEC sections. Format: `| Change ID | Description | SPEC Sections Affected |`. This becomes the drafting checklist and audit reference. **Late adoption**: If prior work produced artifacts capturing what needs to change (update documents, review findings, audit reports), assess whether they satisfy this role. Adopt and refine what exists rather than creating redundant artifacts. An ad hoc change manifest from a prior session IS a requirements document if it maps changes to SPEC sections — formalize it, don't duplicate it.
- **Source-priority hierarchy**: (1) Deployed config = ground truth for values, (2) User decisions = authority for design, (3) Planning documents = guidance, (4) Historical documents = context only.
- **Conflict register**: Known conflicts between sources with resolution directives.
- **Confirmed decisions list**: Decisions NOT open for re-debate during drafting. Format: `| Decision | Rationale | Source |`.
- **Scope boundaries**: What's in, what's out, and the rule: "New discoveries → log for next version, don't expand current scope." Note: this applies to agent-discovered additions. User decisions that add requirements mid-process are legitimate scope changes — integrate immediately.

**Key pattern**: Requirements often come from *system drift* — compare deployed config/code against current SPEC to discover de facto changes.

For detailed format examples and templates, load [`references/pre-drafting-templates.md`](references/pre-drafting-templates.md).

## 4. Phase 1: Drafting

### Three-Phase Changelog Strategy

The changelog serves dual purposes: documentation AND recovery checkpoint. Write it in phases to engineer redundancy against context loss.

**Phase 1A — Draft Changelog FIRST** (before full SPEC load):
1. Capture what needs to change from session knowledge, requirements document, or any existing change manifest from prior work
2. Update the version number in the document header (edit in place — do not create a file copy)
3. Write draft changelog entries to the paired `_CHANGELOG.md` file

If loading the full SPEC triggers compaction, the draft changelog in the paired file survives as recovery data. When a requirements document exists, the draft changelog is derived from it — not invented independently.

**Phase 1B — Load, Review, Revise**:
1. Read the full SPEC — understand existing structure
2. Search for all affected locations by relevant terms
3. Make changes throughout — find every reference, not just one section
4. Discover additional changes the full context reveals

**Phase 1C — Finalize Changelog** (in paired `_CHANGELOG.md` file):
1. Review draft against actual changes made
2. Add changes discovered during 1B
3. Remove draft items that proved unnecessary
4. Update item statuses — the changelog has three states across its lifecycle:
   - **Pre-edit** (Phase 1A): Plan of what to change, understood relative to the actual SPEC structure
   - **During edit** (Phase 1B): Working checklist being checked off as changes are applied
   - **Post-edit** (Phase 1C): Record of what actually happened — which may diverge from the plan
   
   Items may need richer status than checked/unchecked: APPLIED, MODIFIED (with note explaining divergence), DEFERRED (with rationale), REJECTED (with rationale). Mid-edit decisions not captured elsewhere are where the changelog's recovery value is highest — record them immediately.

For changelog structure and templates, load [`references/changelog-format.md`](references/changelog-format.md).

### Drafting Delegation (Large Updates)

When tasking Partner or another agent with a SPEC rewrite, the prompt must address:

1. Current SPEC file path
2. All source documents with their roles
3. Source-priority hierarchy
4. Specific conflict resolutions with fix instructions
5. Stale value warnings — which source values can't be trusted
6. Confirmed user decisions list
7. Methodology directive: "Use spec-dev three-phase changelog strategy"
8. Scope constraint: "New discoveries → log for next version"
9. Compaction risk awareness — which sections are most at risk

**Multi-source integration technique**: Work section-by-section (pulling from whichever sources apply to each section), not source-by-source. This prevents fragmented drafting where each source's content is applied in isolation.

**Config-first principle**: When implementation has evolved ahead of the SPEC, update deployed config *before* drafting so the SPEC documents proven reality. Direct the drafting agent to read deployed config files directly — reports are point-in-time snapshots.

**Drafting sequence risk**: Front-to-back sequential drafting means later sections degrade after compaction. For large rewrites: split by Part groups across sessions, draft config-heavy sections in a dedicated session, priority-order highest-risk sections while context is freshest.

### Consistency Registry

After section updates but before finalizing changelog, create a table of values that must be identical across multiple sections:

| Value | Canonical | Sections Where It Appears |
|-------|-----------|--------------------------|
| Agent count | 12 active, 1 disabled | §2.1, §5.3, Part VII |

Verify each value is consistent. This catches propagation failures compaction-degraded drafting creates.

## 5. Phase 2: Validation Gate (Medium/Large)

Parallel Associate reviews with differentiated analytical lenses:

| Associate | Focus | What They Read |
|-----------|-------|----------------|
| Strongest model | **Completeness**: All requirements addressed? Every confirmed decision reflected? | SPEC + requirements doc |
| Extended-context model | **Consistency**: Cross-references correct? Values match across sections? | SPEC only (holistic read) |
| Alternative model | **Clarity**: Clear to new reader? Terms defined at first use? Redundancy? | SPEC only (fresh read) |

Each Associate writes findings to a relay file. Principal reads all, applies targeted fixes for clear errors, exercises judgment on subjective items.

**Critical limitation**: This gate catches internal consistency but **NOT config accuracy**. It validates the SPEC against itself, not deployed ground truth. The validation gate is a quality floor, not a quality ceiling. For ground-truth accuracy, use Phase 3. For medium-scale updates, a quick config reality check (see error taxonomy) may suffice in lieu of full Phase 3.

## 6. Phase 3: Intelligent Audit (Large Updates)

Evaluates *synthesis quality*, *intent fidelity*, and *ground-truth accuracy*. A major rewrite **cannot** be reliably audited by the session that produced it — compaction degradation is invisible to the working agent.

**When to use**: Drafting involved compaction, 5+ source documents, structural reorganization, or significant config divergence.

**Two parallel streams**: (1) Requirements cross-reference — item-by-item against SPEC, (2) Ground-truth accuracy — deployed config files read directly vs. SPEC config sections.

For detailed audit protocol, auditor instructions, and degradation detection heuristics, load [`references/audit-protocol.md`](references/audit-protocol.md).

## 7. Phase 4: User Decision Processing

Present audit findings as numbered items with clear questions. Separate mechanical corrections (apply without asking) from design decisions (need user input).

Users often respond in a single prose document. Parse carefully: direct answers → apply; nuanced decisions → record rationale; deferred items → return as state-worthy information for director/state-manager routing; detailed feedback → may need discussion.

For detailed collection, parsing, recording, and application workflows, load [`references/decision-processing.md`](references/decision-processing.md).

## 8. Phase 5: Finalization & Sync

**Version commit and tag**: After all changes are finalized, commit and tag the version where a user-confirmed *Git Authority* record (`acf-system.md`, *Commit Authority and Discretion*) covers this project and these operations, or the user asks now; a local tag is covered like a commit. Otherwise propose the commands below without running them:
```bash
git add path/to/SPEC.md path/to/SPEC_CHANGELOG.md
git commit -m "SPEC v1.5.3: [description of changes]"
git tag spec-v1.5.3
```
The paired changelog file is committed alongside the SPEC. The git tag enables retrieval of any version via `git show` and diffing between versions via `git diff`.

**Companion document extraction**: Name as `[SPEC filename]_[Descriptive Suffix].md`. Keep ~20-30 line SPEC reference noting what was extracted and why. Add appendix citation. Evaluate companion updates when SPEC increments.

**Config-vs-SPEC sync-back**: Config = ground truth for facts; SPEC = authority for design intent. Workflow: read all deployed config + SPEC → structured alignment report → user approval → apply changes.

For detailed sync-back workflow and handoff document maintenance, load [`references/sync-and-handoff.md`](references/sync-and-handoff.md).

---

## Cross-Cutting Practices

## 9. Propagation Checking

After applying changes, explicitly check propagation. Applies during Phase 1 (drafting), Phase 4 (user decisions), and Phase 5 (sync-back).

**Value changes** (model ID, permission, parameter): Search for ALL occurrences of the old value across the entire SPEC. Replace each one.

**Terminology changes** (e.g., "peer collaborator" → "directed collaborator"): Search for the old term AND synonyms/paraphrases. Terminology propagates through natural language, not just exact strings.

**Structural changes** (section extraction, reorganization): Update ALL cross-references and section numbers. Verify table of contents if present.

### The "Data vs. Prose" Pattern

The most common propagation failure: changes applied to config/definition sections but missed in descriptive prose sections.

**The pattern**: Fix §5.3 config tables (the "data") but miss §1.x overview, §2.x role descriptions, §6.x system instructions (the "prose"). Prose uses indirect references ("Associate-Fresh uses a different model") rather than direct values.

**The rule**: After updating ANY config/definition section, ALWAYS scan corresponding prose sections across the full SPEC.

## 10. Compaction Resilience

**Post-compaction recovery from draft changelog**:
1. Read the draft changelog — your pre-compaction self documented intended changes
2. Assess what was completed before compaction
3. Resume from changelog as checklist
4. Continue to Phase 1C when updates complete

**Working with someone else's incomplete update**: Read changelog → audit document for referenced terms → identify discrepancies → fix missed updates.

**Multi-session guidance** (large SPECs): Split by Part groups. Each session loads only relevant source material. Changelog bridges sessions. Config-heavy sections get dedicated sessions. Maintain handoff document as continuity thread.

**Degradation awareness**: Later-drafted sections degrade most. Plan drafting order accordingly. Focus post-compaction audit on those sections. If requirements coverage is high (~97%) but config accuracy is low (~65%), compaction degradation is the likely cause.

For session examples of changelog recovery, see [`references/session-examples.md`](references/session-examples.md).

## 11. Error Prevention

For the full error taxonomy (8 categories with detection methods) and minimal-effort checklists that catch the highest-yield errors, load [`references/error-taxonomy.md`](references/error-taxonomy.md).

**Three quick checks** (always worth doing):
1. **Config reality check**: Diff config-heavy sections against deployed files
2. **Numeric/roster consistency sweep**: Verify recurring values match across all sections
3. **Decision sync check**: Verify each recorded decision is applied to SPEC and handoff

## 12. Verification Checklist

For the full pre-finalization verification checklist, load [`references/verification-checklist.md`](references/verification-checklist.md).

## 13. When This Skill Triggers

- Creating a new version of a specification document
- Updating SPEC content (features, architecture, configuration)
- Post-compaction: verifying recent SPEC work was complete
- Reviewing: checking if changelog matches actual content
- Auditing: evaluating SPEC accuracy against deployed config
- Multi-session: managing handoffs between SPEC update sessions
- Debugging: finding why SPEC and implementation don't match
