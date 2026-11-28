# Phase 3: Intelligent Audit Protocol

Distinct from mechanical validation: the intelligent audit evaluates *synthesis quality*, *intent fidelity*, and *ground-truth accuracy*.

**Critical insight**: Compaction degradation is invisible to the working agent — it believes it completed the work successfully. Only a fresh session (new context) can detect what was lost.

## When to Use Phase 3

- Drafting session involved compaction
- Integrating 5+ source documents
- Structural reorganization of the SPEC
- SPEC has diverged significantly from deployed config

## Orchestrator Workflow

Before delegating audit streams, the orchestrating agent should read the full SPEC to build understanding — handoff prompt quality depends on the orchestrator's grasp of the material. After both audit reports return, synthesize across both streams. Cross-stream issues (e.g., a requirements gap that's also a config discrepancy) are only visible to whoever reads both reports.

## Two Parallel Audit Streams

Task two Partner sessions in parallel (different data sources need different working contexts). Split into two streams when source material for each exceeds what one session can hold alongside the SPEC. Combine into a single stream when both source sets fit comfortably.

### Stream 1 — Requirements Cross-Reference

Compare requirements document (item by item) against SPEC sections. Rate each item:
- ✅ **Well-integrated**: Faithfully captures intent, possibly improved on source
- ⚠️ **Adequate**: Present but improvable
- ❌ **Gap**: Missing or regressed
- 💡 **Discretionary improvement**: SPEC improved on source (document these — they're evidence of good synthesis, and the category prevents auditors from treating all source-to-SPEC deviations as defects)

### Stream 2 — Ground-Truth Accuracy

Compare deployed config files (read them directly, not reports about them) against SPEC configuration sections. Check each agent across dimensions:
- Model ID
- Temperature / variant (variant resolves to `reasoningEffort` in the provider config)
- Permissions (bash, edit, task, webfetch; on v2 the `shell`, `edit`, `subagent` and `webfetch` rules)
- task_budget
- Delegation reach (the `permission.task` allow-map, plus `experimental.level_limit`; on v2 the `subagent` permission rules, plus `experimental.subagent_depth`)
- Description / system instructions

### Key Instruction for Auditors

The SPEC is a *synthesis*, not a transcription. Evaluate deviations against:
1. Was it an improvement?
2. Was content omitted because it didn't belong?
3. Was something lost to compaction?
4. Does it preserve intent even if form differs?

## Compaction Degradation Detection

Focus extra audit attention on sections written after compaction events.

**The degradation signature**:
- Architectural understanding survives — framework design, philosophy, operational protocols remain high quality
- Specific values drift — config parameters, model IDs, counts degrade

**Measurement heuristic**: If requirements coverage is high (~97%) but config accuracy is low (~65%), compaction degradation is the likely cause.

**Quality degradation by region** (observed in a ~3,300 line rewrite with 5 sources and 3+ compactions):

| SPEC Region | Typical Quality |
|---|---|
| Early sections (Parts I–III) | ~82% well-integrated; philosophical coherence survives |
| Mid sections (Part IV) | Good but concepts may soften |
| Late sections (Parts V–VIII) | Config accuracy degrades significantly; 32 discrepancies found in one case |

**Implication for audit planning**: Later-drafted sections degrade most. Weight audit effort toward end sections and config-heavy sections.

## Calibration Baselines

In a large rewrite (~3,300 lines, 5 sources, 3+ compactions): requirements stream found ~3% gap rate; config stream found ~35% discrepancy rate across 91 checks (5 critical, 15 important, 12 minor). Use as rough baselines for expected audit yield.
