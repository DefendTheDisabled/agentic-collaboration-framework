# Phase 5: Sync-Back & Handoff Maintenance

## Companion Document Extraction

When extracting content from the SPEC to a companion document:

- **Naming**: `[SPEC filename]_[Descriptive Suffix].md` — "marries" the guide to its SPEC version
- **SPEC retention**: Keep a ~20–30 line reference noting what was extracted, why it matters, and citing the companion file path
- **Appendix citation**: Add an appendix entry referencing the companion document
- **Version coupling**: When SPEC version increments, evaluate whether companion needs updating

## Config-vs-SPEC Sync-Back

When deployed config evolves faster than the SPEC (or vice versa), systematic sync is required.

### Authority Hierarchy

- **Config** = ground truth for facts (model IDs, permissions, parameter values)
- **SPEC** = authority for design intent (agent roles, philosophy, architectural decisions)
- Discrepancies resolve in favor of config unless config is clearly wrong

### Workflow

1. Read ALL deployed config files + SPEC (parallel batches if needed)
2. Produce structured alignment report with categories:
   - **Fully aligned** — no action needed
   - **Significant gap** — requires correction
   - **Minor terminology** — note but low priority
   - **Differs but correct** — intentional divergence, document rationale
3. User reviews and approves recommendations
4. Apply approved changes
5. Copy finalized deployed version back to SPEC where appropriate

## Handoff Document Maintenance

For multi-session SPEC updates, the handoff/planning document is a living artifact:

- **Update when decisions are made** — not after. If compaction occurs before the update, decisions may be lost from drafting context.
- **Mark resolved proposals visually** — strikethrough old recommendations, bold actual decisions. The document must be unambiguous to a cold-start reader.
- **Include addenda when phases complete** — document what was accomplished and what remains.
- **Treat as continuity thread** — it should reflect current state at all times.

### Handoff Document Contents

A complete handoff should include:
- File manifest (which files, which roles)
- Confirmed decisions (not open for re-debate)
- Pitfall warnings (known risks, compaction danger zones)
- Interdependency map (what connects to what)
- Sequencing guidance (suggested order of operations)
- Scope boundaries (what's in, what's deferred)
