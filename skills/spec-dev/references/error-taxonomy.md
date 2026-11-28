# Error Taxonomy & Prevention

Eight categories of errors observed in SPEC updates, with detection methods:

| Error Category | Example | Best Detection | Preventable? |
|---------------|---------|----------------|--------------|
| **Propagation failures** | Value/term updated in one section, stale in another; "data vs prose" variant most common | Propagation check (SKILL.md §9) | Yes |
| **Omission** | Requirement in changelog but missing from SPEC body | Validation gate (completeness lens) | Partially |
| **Stale content / example drift** | Config values from reports not deployed files; examples don't match implementation | Intelligent audit Stream 2 / config reality check | Yes — read deployed config directly |
| **Cross-reference break** | Section renumbered but references not updated | Validation gate (consistency lens) | Yes |
| **Intent drift / handoff drift** | Decision recorded in state but lost before drafting; handoff document not updated | Handoff maintenance | Yes — update handoff immediately |
| **Changelog-only update** | Changelog claims changes that weren't actually made to content | Verification checklist | Yes — always verify claims vs. content |
| **Compaction degradation** | Architectural understanding intact but specific values drifted in later sections | Fresh-session audit | Partially — plan drafting order, audit late sections |
| **Scope creep** | Discovered issues incorporated during drafting, expanding beyond original plan | Scope boundaries in pre-drafting | Yes — log for next version |
| **Reverse-stale content** | Deployed artifact optimized from its own state without checking if SPEC contains newer content not yet deployed | Compare SPEC version against deployed before optimizing | Yes — check both directions |
| **Ghost decision** | Decision made mid-session never logged in state files; invisible to subsequent sessions | Immediate decision logging | Yes — log to project-state when made, not at session end |

## Minimal-Effort Checklists

These three checks catch the highest-yield errors for the least effort:

### 1. Config Reality Check (moderate effort)
Diff config-heavy sections against deployed config files.
- Read actual deployed files (not reports about them)
- Compare model IDs, permissions, parameter values, agent counts
- Catches: stale content, example drift, compaction degradation of values

### 2. Numeric/Roster Consistency Sweep (quick)
Verify recurring values match across all sections that reference them:
- Agent counts (e.g., "12 active, 1 disabled" appears in §2.1, §5.3, Part VII)
- Model identifiers (canonical value matches every mention)
- Permission levels (consistent across definition and prose sections)
- Catches: propagation failures, data-vs-prose mismatches

### 3. Decision Sync Check (minimal)
Verify each recorded decision has been applied:
- Check decision log → SPEC mapping (every decision has a home)
- Check handoff document reflects current state
- Catches: intent drift, handoff drift, omission
