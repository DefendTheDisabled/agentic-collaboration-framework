---
name: skill-dev
description: "Development of existing ACF skills. Load to update/improve a skill from session evidence, review a skill-update proposal, plan multi-agent evidence gathering, assess staleness, or when the user says “develop/update/improve/add to skill,” “skill is stale,” or “skill update.”"
---

# Skill Development Workflow

Procedures for developing, updating, and maintaining existing ACF skills based on evidence from session work. For creating new skills, see `/meta-skill-creator` (conceptual frameworks), or Anthropic's skill-creator for eval-driven creation (https://github.com/anthropics/skills; not installed in this harness).

## Core Principle: Evidence-Based Skill Development

Skills encode patterns that WORKED in practice. Every pattern added to a skill should trace to real experience where it was observed, tested, or where its absence caused a problem. Evidence can come from:

- **Session transcripts**: Retrospective analysis via `session_read` / `session_search`
- **Lived experience**: Patterns recognized during the current session's work
- **User feedback**: Iterative refinement where the user corrects or sharpens the skill's guidance
- **Failure observation**: Cases where the skill's absence or staleness caused problems

What matters is that the evidence is real, not theoretical.

## When to Update a Skill

- **New evidence**: Session work reveals patterns that refine, contradict, or extend what the skill teaches
- **Staleness**: The skill assumes a narrow use case that no longer reflects how agents actually work (e.g., assuming one evidence source when multiple exist)
- **Scope drift**: The skill has accumulated content that belongs elsewhere (project-specific content in a general skill, creation guidance in a development skill)
- **Gap**: The skill is missing guidance that agents need — observed through repeated mistakes or user corrections
- **NOT when**: The improvement is obvious to capable models, or the evidence comes from a single anecdote without broader applicability

The "2+ sessions" heuristic is useful for gauging evidence strength, but not absolute. A single deep session with iterative user refinement can produce sufficient evidence, if the pattern was tested through multiple revision cycles or complex workflows.

## Phase 1: Evidence Gathering

### From Session Transcripts (Retrospective)
1. **Read the source session(s)** via `session_read` — look for:
   - Corrections (user or agent fixing a process mistake the skill should prevent)
   - Decisions that shaped workflow design
   - Workflow steps that succeeded or failed
   - Repeated structures across different tasks
2. **Read subagent sessions** if accessible — subagent returns visible in Principal's context contain distilled findings. Note: subagent `session_id`s may not be visible via `session_read` of the parent (known platform limitation). Work from Principal's context when subagent sessions are inaccessible.

### From Lived Experience (Current Session)
When you recognize during active work that a skill is missing guidance or has stale assumptions, capture the evidence immediately:
- What did the skill say (or fail to say)?
- What actually happened?
- What would the correct guidance be?

### Multi-Agent Evidence Gathering
Task 2-3 agents independently to extract patterns from the same source material. Different models notice different things. Synthesize concordant findings — agreement increases confidence. Unique findings from one agent may still be valid but warrant closer examination.

**Principal's orchestration-level view**: Principal observes patterns that subagents cannot — decisions between agent calls, progressive trust calibration, workflow escalation. After subagents complete their extraction, Principal should add patterns visible only from the orchestration seat.

## Phase 2: Evidence Validation

Before adding a pattern to an existing skill, validate it:

| Criterion | Question |
|-----------|----------|
| **Observed** | Did this actually happen? Can you cite the evidence? |
| **Causal** | Did the pattern cause the outcome, or was it coincidental? |
| **Repeatable** | Would this pattern apply beyond the specific session/project? |
| **Non-obvious** | Would a capable model do this naturally, or does it need to be taught? |
| **Structurally compatible** | Does it fit the existing skill's structure and type? |

Discard patterns that fail the first four criteria. For the fifth — if the pattern is valid but doesn't fit the skill's structure, it may indicate the skill needs structural revision rather than an additive update.

## Phase 3: Update Proposal

Don't go directly from evidence to skill edits. Write an update proposal first.

### Why Proposals Matter
- Creates a reviewable artifact before changes are applied
- Enables audit-before-application (another agent can review)
- Preserves provenance (which session, project, agent produced the evidence)
- Separates "what patterns exist" from "how to integrate them"

### Proposal Format
Write to `update_Skill/pending/` with:

```markdown
# [Skill Name] Update Recommendations
Author: [agent name]
Date: [YYYY-MM-DD]
Project: [source project]
Source: [session_id or description of evidence source]
```

**Contents:**
1. **New patterns to add** — with evidence, when/how/why, and where in the skill they belong
2. **Existing content to strengthen** — where the skill has the right idea but evidence refines it
3. **Content to remove or relocate** — stale guidance, scope drift, project leakage
4. **Failure modes to document** — anti-patterns observed with mitigations
5. **Cross-reference** — how findings relate to prior proposals
6. **Prioritized recommendations** — ordered by impact

## Phase 4: Applying Updates

1. Read the current skill file fully — understand its structure, voice, and type
2. Read the update proposal
3. Apply changes, preserving the skill's existing structure and voice
4. For additions: match the skill's structural pattern (don't add procedural steps to a conceptual framework, or abstract principles to a protocol skill)
5. Verify the updated skill reads coherently end-to-end — updates shouldn't create internal contradictions
6. Commit with descriptive message

For large revisions (structural changes, scope correction, major staleness), treat as a guided rewrite rather than incremental edits. The proposal serves as the guide.

## Phase 5: Review

1. **Self-review**: Does the updated skill pass the non-obvious test? Would loading it change agent behavior?
2. **Cross-check**: Does new content contradict existing content? Does it duplicate AGENTS.md or other skills?
3. **Scope check**: Has the update introduced project-specific content that should be in a template instead? Has it expanded scope beyond the skill's purpose?

## Writing Principles

When writing skill updates:

- **Imperative voice**: "Do X" not "One should consider X"
- **Specificity matches fragility**: Exact procedures for things that break easily; principles for things that are flexible
- **No filler**: Every sentence teaches something the model doesn't already know
- **Trigger words over restatement**: When referencing protocols documented in AGENTS.md or other skills, use trigger language that activates existing knowledge rather than restating it. Every duplicated line is a line that can drift out of sync.
- **Match the skill's voice**: Updates should read as part of the original, not as additions bolted on
- **Progressive disclosure**: Core in SKILL.md (<500 lines), detailed references in `references/` subdirectory

## Staleness Detection

Skills go stale when the practices they encode no longer match how agents actually work. Signs:

- The skill assumes a narrow use case that doesn't reflect current practice
- Agents work around the skill's guidance rather than following it
- The skill's scope has drifted from its stated purpose
- Key sections reference tools, patterns, or workflows that have been superseded
- User corrections repeatedly address the same gap

When staleness is detected, the fix may be an update (Phase 3-4), a structural revision (guided rewrite), or scope correction (removing content that belongs elsewhere).

## Anti-Patterns

### Theoretical Pattern Inflation
Adding patterns that "make sense" but weren't observed in practice. If a pattern seems important but lacks evidence, note it as a hypothesis for future validation — don't codify it as established.

### Skill Bloat
Adding every observation as a separate pattern. Apply the non-obvious test aggressively. The skill should change behavior, not confirm existing behavior.

### Project Leakage
Adding project-specific content (file paths, domain examples, settled decisions) to a skill meant to be general. These belong in the calling prompt or project-level template, not the skill.

### Scope Creep
Expanding a skill beyond its stated purpose. A skill for developing existing skills shouldn't accumulate guidance for creating new ones. A skill for document mechanics shouldn't absorb assessment methodology. When content doesn't fit, it belongs in a different skill or a new one.

### Orphaned Updates
Writing update proposals that never get applied. Proposals in `pending/` should be processed within 1-2 sessions or explicitly deferred with a reason.

### Restatement Instead of Reference
Restating AGENTS.md content or other skills' content instead of using trigger words. Duplication is a maintenance liability.
