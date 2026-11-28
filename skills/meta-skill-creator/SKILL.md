---
name: meta-skill-creator
description: "Create meta-skills: conceptual frameworks that teach how to think rather than procedures to follow. Load when codifying “the art of X,” building a judgment-rich framework with multiple valid approaches, or adapting procedural skill guidance for non-procedural knowledge."
---

# Meta-Skill Creator

## Skills vs. Meta-Skills

| Dimension | Skills | Meta-Skills |
|-----------|--------|-------------|
| **Purpose** | Procedural guidance | Conceptual frameworks |
| **Form** | "For task X, do steps 1-2-3" | "Here's how to determine what your steps should be" |
| **Assumptions** | Specific sequence is optimal | Multiple approaches may be valid |
| **Agency** | Agent follows instructions | Agent constructs approach using principles |
| **Examples** | PDF rotation, API integration | Orchestration artistry, reasoning methodology |

**When to create a meta-skill** (not a regular skill):
- The domain involves judgment, discretion, adaptive capacity
- Multiple valid approaches exist depending on context
- You're codifying "the art of X" not "the procedure for X"
- Rigid procedures would constrain intelligent adaptation

---

## Core Principles for Meta-Skill Design

### 1. Frameworks Over Procedures

Meta-skills provide conceptual scaffolding from which agents construct their own approaches.

**Instead of**: "Step 1: Do X. Step 2: Do Y. Step 3: Do Z."
**Use**: "Consider these factors: [A, B, C]. Apply judgment based on context."

The agent's discretion is the point—the meta-skill informs that discretion without replacing it.

### 2. Appropriate Guidance, Not Maximum Guidance

Just as orchestrating agents should provide "appropriate context" (not "rich context"), meta-skills should provide appropriate guidance—what the agent needs to reason well, not everything you know.

**Avoid**:
- Over-explaining concepts agents already understand
- Providing rules for every situation
- Maximum verbosity as if more words = more useful

**Prefer**:
- Dense, substantive content where every sentence carries weight
- Guidance that unlocks reasoning rather than constraining it
- Principles that agents can apply to novel situations

### 3. Teach Decision-Making, Not Decisions

Meta-skills should help agents make good decisions, not prescribe which decisions to make.

**Questions a meta-skill should answer**:
- What factors should the agent consider?
- What trade-offs exist and when does each side win?
- How does the agent recognize when they're on track vs. off track?
- What failure modes should they watch for?

**Questions a meta-skill should NOT answer**:
- Exactly what to do in every situation
- Rigid rules that override judgment
- Prescriptions that assume one context fits all

### 4. Embrace Iteration

Meta-skills are NOT meant to be perfect on first creation. They evolve through:
1. Initial construction from conceptual understanding
2. Associate/peer review to identify flaws
3. User refinement based on domain expertise
4. Production use revealing what works
5. Iterative updates grounded in real data

The "final" meta-skill emerges from use, not from upfront specification.

---

## Meta-Skill Creation Process

### Phase 1: Understand the Domain

Before writing, understand:
- What is the "art" being codified?
- Why does this domain resist procedural capture?
- What distinguishes skilled practitioners from novices?
- What decisions must be made, and what informs good decisions?

Gather raw material: user notes, existing practices, examples of good and bad approaches.

### Phase 2: Extract Core Principles

Distill the domain to its essential principles—the 3-7 core ideas that, if understood deeply, enable good practice.

**Test for core principles**:
- Is this principle necessary? (Would removing it leave a gap?)
- Is this principle sufficient? (Does it enable real decisions?)
- Is this principle non-obvious? (Does it add what agents don't already know?)

### Phase 3: Draft the Meta-Skill

Structure for meta-skills:

```markdown
---
name: meta-[skill-name]
description: |
  META-SKILL: [What this teaches]. Use when: [trigger conditions].
---

# Meta-[Skill-Name]: [Framing]

## What This Meta-Skill Is (and Isn't)
[Explicit framing to prevent procedural misuse]

## Core Principles
[The 3-7 essential ideas]

## Decision Frameworks
[How to make decisions in this domain]

## Common Patterns
[Recurring situations and how to think about them]

## Failure Modes
[What goes wrong and how to recognize/prevent it]

## Refinement Through Use
[How this meta-skill evolves]
```

**Line budget**: 300-600 lines for SKILL.md. Meta-skills are concept-dense; unnecessary verbosity reduces clarity.

### Phase 4: Critical Review

Meta-skills benefit from adversarial review. Task Associates with:
- **Coherence check**: Do principles support each other or conflict?
- **Misinterpretation check**: What might agents misunderstand?
- **Actionability check**: Can agents actually USE this to make better decisions?
- **Completeness check**: What obvious situations aren't addressed?

**The "rich context" lesson**: Watch for language that could be over-interpreted. "Empower with context" became "add maximum context" in interpretation. Use precise language.

### Phase 5: Refine and Deploy

Address critical review findings. Focus on:
- Removing ambiguities that enable misuse
- Adding guidance where judgment needs more scaffolding
- Removing guidance where it constrains without benefit

Deploy with expectation of iteration. Track:
- What guidance proves useful
- What guidance proves confusing or counterproductive
- What situations arise that the meta-skill doesn't address

---

## What Distinguishes Good Meta-Skills

### High Internal Coherence

Principles should support each other, not conflict. If the meta-skill says "delegate heavy work" and "maintain tight control," it must explain how these coexist.

### Actionable Without Being Prescriptive

An agent loading the meta-skill should be able to make BETTER decisions than without it—not the SAME decisions because guidance is too abstract, and not IDENTICAL decisions because guidance is too rigid.

### Honest About Trade-offs

Meta-skills operate in domains with genuine trade-offs. Good meta-skills:
- Identify the trade-offs explicitly
- Explain when each side wins
- Don't pretend one answer fits all

### Self-Aware About Limitations

Good meta-skills acknowledge:
- What they can't teach (intuition, experience)
- Where judgment remains irreducibly necessary
- How the meta-skill itself should evolve

---

## Common Pitfalls

### The "Art" Overpromise

Framing as "the art of X" sets expectations that text instructions can deliver mastery. They can't. Meta-skills provide scaffolding for judgment—they don't replace judgment or guarantee artistic outcomes.

**Mitigation**: Frame meta-skills as "frameworks for thinking about X" not "complete guides to mastering X."

### Escape Hatches Everywhere

"Use discretion," "adapt to context," "apply judgment" without any guidance on HOW is permission, not teaching.

**Mitigation**: When invoking discretion, provide the factors that should inform it.

### Procedural Drift

Easy to slip into procedural language ("First, do X. Then, do Y.") when the domain actually requires adaptive response.

**Mitigation**: Review for procedural language. Ask: "Am I describing a sequence, or describing considerations?"

### Maximum Context Fallacy

Assuming more guidance is always better. In meta-skills, bloat reduces clarity.

**Mitigation**: Every section should justify its tokens. "Does this help agents think better, or is it just more words?"

---

## Relationship to skill-creator

**skill-creator** (Anthropic's standard skill creation guide, at https://github.com/anthropics/skills; not installed in this harness) is optimized for:
- Procedural workflows
- Deterministic scripts
- Domain documentation
- Step-by-step processes

**meta-skill-creator** (this guide) is for:
- Conceptual frameworks
- Judgment scaffolding
- Adaptive reasoning
- "The art of X"

When creating a new skill, first ask: **Is this a procedure to follow, or a framework for thinking?**

If procedure → use skill-creator
If framework → use meta-skill-creator
If hybrid → use skill-creator for procedural parts, meta-skill principles for framework parts

---

## Example: meta-acf-workflows

The first meta-skill created using these principles.

**Domain**: Multi-agent orchestration
**Why meta-skill**: Orchestration requires judgment—delegation decisions, iteration patterns, context provision all depend on context

**Core principles extracted**:
1. Appropriate context beats more context
2. Distillation orientation
3. Workflow emerges from structure
4. Deliberate delegation
5. Iterate to convergence with stop signals

**Key refinement**: Changed "rich context" / "share it" language to "appropriate context" after Associate review identified misinterpretation risk.

**Status**: v3 approved for refinement through production use.

See `meta-acf-workflows/v3/SKILL.md` for the complete meta-skill.

---

## Summary

Meta-skills codify conceptual frameworks for domains where judgment matters and procedures constrain.

**Creation process**:
1. Understand the domain (what makes this "art"?)
2. Extract core principles (3-7 essential ideas)
3. Draft with appropriate guidance (not maximum)
4. Critical review (coherence, misinterpretation, actionability)
5. Refine and deploy (iterate through use)

**Success criteria**:
- Agents make better decisions WITH the meta-skill than without
- Principles are coherent and support each other
- Guidance is actionable without being prescriptive
- The meta-skill acknowledges what it can't teach

The goal is not to capture all knowledge, but to scaffold good thinking.
