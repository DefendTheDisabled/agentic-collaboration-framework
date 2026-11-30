---
name: spec-assessment
description: "Iterative multi-agent SPEC assessment and evolution. Load for assessment iterations, multi-wave quality review, findings-to-change-proposal evolution, review-architecture decisions, or validating SPEC implementability against real technologies/APIs. `/spec-dev` owns document mechanics; `/design-grounding` owns foundations."
---

# Spec Assessment: Iterative Agent-Led Specification Evolution

## 1. What This Is

A methodology for evolving specifications through structured multi-agent investigation. Not a one-time review — each execution is one pass of a repeating loop:

**Assessment → Cross-Synthesis → Change Proposal → Review → Implementation → (next iteration)**

The orchestrating agent reads project state for prior iteration history and advances the next pass, building on what was found and changed before.

Complements two adjacent skills:
- **`/spec-dev`**: Mechanical spec document management (versioning, changelog, propagation, auditing). Load when implementing changes.
- **`/design-grounding`**: Foundational design reasoning (ontological grounding, dependency architecture, assumption auditing). Load when assessment surfaces architectural questions.

## 2. Core Stance

### Functional Analysis at Depth

The assessment operates at all levels — from surface consistency through behavioral testing to foundational design questions — but the deeper levels drive substantive improvement. Deep functional analysis naturally subsumes surface checks: tracing a mechanism end-to-end asking "does this actually work?" surfaces consistency issues as failure points, not as audit findings. No separate audit pass is needed — understanding why something breaks reveals where specifications conflict, where values don't match, where assumptions fail.

### Bounded Reasoning Depth

A persistent pattern across agent work: agents get things *mostly done* but stop short of fully reasoning through each element. The fix isn't more data — it's deeper reasoning applied to bounded, well-defined problems. Structure work so that agents apply full reasoning capacity to focused scopes rather than distributing attention broadly.

### Design Fitness vs. Correctness

Assessment operates in two analytically distinct modes:

- **Correctness verification** asks: "Does the spec implement its own decisions correctly?" Finds bugs, propagation failures, DDL mismatches, cross-reference decay. Evaluates the spec against itself.
- **Design fitness evaluation** asks: "Is this the right design for what the system needs to achieve?" Finds suboptimal mechanisms, unnecessary complexity, missed opportunities, gaps between stated goals and actual capability. Evaluates the spec against its purpose.

These require fundamentally different prompts. The same agent given "check if the scoring pipeline is correct" produces DDL bugs. Given "evaluate whether a multiplicative scoring pipeline is the right architecture" produces design alternatives like sigmoid transforms and signal decorrelation. The agent capability is there — the prompt unlocks the analytical mode.

**Correctness verification has a ceiling.** After 2-3 iterations of internal consistency checking, the remaining issues are increasingly subtle and the false confidence risk grows. Design fitness evaluation has no such ceiling — you can always ask "could this mechanism be better?" and get a productive answer, because the question is open-ended.

Most assessment iterations focus exclusively on correctness. This produces polished specs that may be architecturally suboptimal. A mature assessment should include both modes.

### Optimization-Plateau

As a spec matures through iterations, further changes risk introducing degradation rather than improvement. Recognize when the spec is well-organized for its current phase. An iteration that concludes "the spec is sound" is a valid, substantive outcome — not a failure of investigation.

### False Coherence Warning

Iterative refinement can produce text that reads better but has lost specificity. Each rewrite smooths and summarizes — the danger is erosion of precision that no single agent witnesses across the full chain of iterations.

### Internal vs External Validation

Assessment operates in two fundamentally different modes:

- **Internal validation** examines the spec against itself: formula cross-references, governance-mechanism alignment, parameter consistency. Catches inconsistency, ambiguity, and specification gaps.
- **External validation** examines the spec against reality: Do assumed APIs exist? Do integration contracts match real systems? Would a developer encounter technology that behaves differently than described? Catches implementability blockers and technology assumption failures.

These modes are complementary but non-overlapping. Internal validation can iterate indefinitely without detecting that a referenced API doesn't exist. External validation can confirm every integration point without catching contradictory formulas.

**The structural blind spot**: Multiple internal iterations produce diminishing returns AND false confidence. The spec "feels ready" because each iteration found fewer issues — but external validity was never examined. Convergence within one mode is a signal to switch modes, not evidence the spec is sound. After 2-3 internal iterations with converging findings, switch to external validation before declaring implementation-readiness.

## 3. Assessment Process

### Orchestrator Judgment, Not Prescribed Steps

The assessment is an investigative process the orchestrator shapes based on what the spec needs now. Decisions include:
- How many Associates and which models (breadth vs. depth)
- How many waves of analysis (1 for targeted issues, 3+ for deep investigation)
- Whether to persist sessions (persist for follow-up value, fresh for unbiased perspective)
- When to exchange findings between Associates (immediately, after analysis, or not at all)
- When findings are mature enough for change proposals
- Whether a change proposal is warranted at all

Continue until the assessment produces actionable understanding. Don't artificially extend when improvement vectors are exhausted. Don't prematurely close when genuine questions remain open.

### Adapting to Spec Maturity

**Early iterations** (rough spec, many surface issues):
- Broad-lens Associates catch obvious problems
- Numerical walkthroughs expose formula bugs
- Philosophy checks catch misalignment between claims and design
- Findings are plentiful; the challenge is prioritization

**Later iterations** (polished spec, surface issues resolved):
- Deeper investigation needed — interaction effects between mechanisms become the primary concern
- Findings may be fewer but more architecturally significant
- Risk shifts from "obvious bugs" to "subtle design drift" and "false coherence" from repeated iteration
- The assessment may correctly conclude the spec is ready for its current phase

**Implementation-ready assessment** (spec approaching implementation):
- Switch to external validation — apply the Spec-to-Implementation Bridge strategy (§4)
- Associates must read actual APIs, source code, and library documentation — not just the spec
- Findings may be CRITICAL despite the spec "feeling ready" — external validity issues are invisible to internal assessment

### Lens Rotation

When convergence signals appear (see §2: Internal vs External Validation), switch lenses rather than running the same one harder.

**Convergence signals**:
- Findings decrease in number AND severity across iterations
- Associates report the spec is "sound" or "well-structured"
- Remaining findings are editorial or low-severity
- Cross-pollination produces agreement rather than new discoveries

**Rotation sequence** (adapt to project):
1. Internal consistency (formulas, cross-references, governance)
2. Functional analysis (numerical walkthroughs, mechanism interaction)
3. Spec-to-implementation bridge (technology validity, integration contracts)
4. Adversarial stress testing (pathological scenarios, scale limits)

Each rotation resets the diminishing-returns curve by examining the spec from a perspective prior iterations structurally could not reach.

### The Multi-Wave Pattern

As a spec matures, the most productive assessment structure becomes wave-based:

**Wave 1 — Triage**: Task multiple Associates to scan the full spec and identify areas needing deeper investigation. Don't assign lenses upfront — let the spec tell agents where to look. Primary output: a **map of suspected deficits** — bounded areas where something appears incompletely reasoned, internally inconsistent, or functionally questionable.

**Dependency Grouping**: Before dispatching focused investigation, group identified issues by their dependencies. A deficit in one mechanism typically connects to scoring, injection, token budget, or other subsystems. Agents cannot reason about one piece without visibility into connected pieces — fixing something in isolation risks breaking its dependencies.

**Wave 2 — Focused Investigation**: For each issue-group, task an Associate with full reasoning capacity focused on that bounded scope. This is where depth of analysis occurs — the agent reasons through one interconnected cluster of problems to resolution. Give each agent an analytical lens specific to the issue.

The focused scope is critical. When an agent must reason deeply about a bounded problem, they naturally discover consistency issues, parameter mismatches, and design conflicts as by-products of understanding how the mechanism actually works.

**Wave 3+ — Resolution**: Cross-synthesis where agents challenge each other's proposals, numerical verification of proposed changes, or user consultation on design direction. The orchestrator determines when understanding is mature enough for change proposals.

**Key insight**: Making something work isn't necessarily about making it consistent with what was planned. Deep analysis determines what something needs to BE — which may differ from what was specified.

### Cross-Pollination

When Associates produce findings, sharing them produces insight no single analysis yields:
- **Targeted challenges**: Share specific findings from one Associate and ask another to defend, concede, or synthesize
- **Progressive refinement**: Use one Associate's findings to generate focused investigation prompts for the next wave
- **Agent correspondences**: When cross-pollination requires multi-round argumentation where Associates engage each other's specific arguments directly — particularly when the orchestrator's context is under pressure or mediated relay would lose fidelity

The goal is convergence through evidence, not consensus for its own sake. Persistent disagreement after cross-examination signals the issue needs deeper investigation or user input.

### Investigative Lenses

Adapt, combine, or invent lenses as the situation demands:

| Lens | Focus |
|------|-------|
| Philosophy-Design Alignment | Does the spec embody its philosophical foundations? |
| Numerical Pipeline Walkthrough | Trace entries through scoring with actual arithmetic |
| Agent/User Needs Elicitation | What do users need? Where does complexity exceed utility? |
| Implementation Feasibility | Can a developer build this? → See *Spec-to-Implementation Bridge* strategy |
| Cross-System Integration | Boundary assumptions with dependent systems → Bridge categories: Technology & Runtime, Integration Contracts |
| Adversarial Stress Testing | Pathological scenarios, edge cases, scale limits |
| Mechanism Interaction Analysis | How do changes in one formula cascade through others? |
| Operational Trace | Step-by-step: what runs, what computes, what arrives? |
| Design Fitness Evaluation | Is this mechanism the right design? → See *Design Fitness via Deep Reasoning* strategy |

## 4. Assessment Strategies

Concrete approaches that produce the highest-value findings:

### End-to-End Numerical Walkthrough
Create 8-12 synthetic but realistic entries. Walk each through the COMPLETE pipeline with actual arithmetic. Compare final rankings against intuition. Formula bugs, factor dominance, and score compression are discovered by working the math, not reviewing the text.

### Needs Elicitation
Ask each Associate: "You are a user about to engage this system cold. What do you NEED? What would be noise?" Then compare against what the spec's mechanisms would actually produce.

### Adversarial Scenario Design
Design scenarios that stress the system — score plateaus, burst patterns, phase transitions, cold-start entries, scale limits. Test whether mechanisms produce sensible behavior at the edges.

### Philosophy Cross-Reference
For each major spec section, explicitly check alignment with stated design philosophy. Does this mechanism serve the system's stated purpose? Or does it serve its own complexity?

### Re-Examination of Settled Decisions
Deliberately re-examine prior decisions with fresh perspective. Prior review passes may have approved mechanisms that don't work under different conditions. "Reviewed and approved" doesn't mean "correct."

### Implementation Trace
Pick a complex mechanism. Trace what happens step by step during actual operation — what SQL runs, what values compute, what the user receives. Verify operational flow matches the spec's description.

### Design Fitness via Deep Reasoning

Evaluates whether the spec's mechanisms are the *right* mechanisms — not just whether they're internally consistent. Uses `/deep-reasoning` to explore alternatives and identify improvements.

**When to use**: After correctness verification is reasonably stable. When the spec "feels ready" but you suspect the design may be suboptimal. When prior iterations have converged on surface findings without questioning fundamental design choices.

**How it differs from correctness verification**: Correctness prompts ask "does this work as specified?" Design fitness prompts ask "is this the best approach for the system's goals?" The prompt framing is the critical variable — the same agent produces fundamentally different (and deeper) output.

**Method**:
1. Identify the design areas that warrant scrutiny — let the spec's structure, goals, and maturity determine scope rather than targeting an arbitrary count
2. For each area, formulate the design question: not "is this correct?" but "is this the right approach? What are the alternatives? What would a better design look like?"
3. Dispatch multiple agents per area via `/deep-reasoning`, each exploring different analytical perspectives on the design — the number of agents should match the complexity and dimensionality of the design area
4. Cross-verify proposals with 2 agents evaluating feasibility and architectural coherence — design proposers are naturally optimistic, so this gate prevents over-engineering
5. Synthesize into a design change proposal (distinct from correctness bug fixes)

**Key prompt patterns for design evaluation**:
- "The spec uses [mechanism X] for [goal Y]. Is this the right approach? What are the alternatives? What's the delta between the current design and a better one?"
- "What would a system designed from scratch for [goal Y] look like? Where does it differ from what the spec describes?"
- "Walk a realistic scenario through this mechanism. Does it produce the right outcome? Could a simpler mechanism produce equally good outcomes?"
- "What's the gap between what this spec claims to achieve and what it actually achieves structurally?"

**Produces**: A design change proposal separate from (and complementary to) any correctness-focused CP. Design improvements are optimization, not correction.

### Spec-to-Implementation Bridge

Validates that the spec's technology assumptions, integration contracts, and behavioral specifications match the actual runtime environment. The test: "If I hand this spec to 10 developers, will they all build the same system? Where will they diverge?"

**When to use**: After internal consistency is reasonably stable (2-3 iterations with converging findings). Before implementation begins. Specifically when the spec references external systems, APIs, libraries, or runtimes.

**Four assessment categories** (assign to Associates with non-overlapping scope):

| Category | Focus | Key Questions |
|----------|-------|---------------|
| Technology & Runtime | Do assumed APIs exist in the target runtime? | APIs the spec references that no binding exposes? Runtime behaviors match assumptions? |
| Behavioral Determinism | Would two developers build the same system? | Where does behavioral ambiguity allow divergent implementations? |
| Integration Contracts | Do integration points match real systems? | Hook names, signatures, lifecycles match? External library interfaces match? |
| Error & Edge Cases | What happens when things go wrong? | Failure modes requiring architectural choices the spec doesn't make? |

**Critical difference from internal assessment**: Associates must read actual source code, API documentation, and library references — not just the spec. Provide file paths and library identifiers. An Associate examining integration contracts must see the real API to compare against.

**Known items as anchors**: Pre-identify issues discovered through technology research or prior work. Classify each as "verify already resolved" or "propose resolution for known but unresolved." Focus Associate effort on resolution rather than re-discovery.

## 5. From Findings to Changes

### Change Proposal
When assessment produces findings warranting spec changes:

1. **Synthesize findings** by severity (foundational → high → medium → low). Cite evidence from specific Associates and analyses.
2. **Produce a Change Proposal** — a document listing every change by spec section, quoting current text, providing exact replacement text (formulas, SQL, parameters), structured as an implementation checklist.
3. **Review the CP** before implementation. Task Associates to verify: formulas correct, changes interact properly, nothing missed, framing holds.
4. **Implement** — load `/spec-dev`, edit the spec in place and raise its version number (acf-system.md → Versioned Document Updates), apply changes, validate with spot-checks, fix propagation misses, commit.
5. **Close the loop** — update project state with what was found, changed, NOT changed and why, and what questions remain for the next iteration.

### When No Change Proposal Is Warranted

If the assessment finds the spec is sound for its current phase, that IS the outcome. Document what was examined, what was validated, and why no changes are needed. This prevents future iterations from re-examining the same areas without new evidence.

## 6. Project-Specific Inputs

The calling prompt must provide what the skill cannot:

| Input | Purpose |
|-------|---------|
| **Project state file** | History of prior iterations, current phase, working model |
| **Design philosophy documents** | Foundational principles the spec claims to embody |
| **Settled design decisions** | Stances that should inform assessment, not be relitigated |
| **Current spec path** | The document being assessed |
| **Domain-specific context** | Real-world data examples, integration constraints, user patterns |
| **Prior iteration findings** | What was already examined, what was changed, what remains |

The calling prompt provides these inputs. The skill provides the methodology. Together they produce a complete assessment iteration.

## 7. When This Skill Triggers

- Planning or executing a structured assessment of a specification
- Deciding how to organize multi-agent spec review
- Running the next iteration of an assessment loop
- Constructing investigation prompts for Associates examining a spec
- Evaluating whether a spec is ready for implementation
- Structuring a change proposal workflow from assessment findings
- Determining when to switch from internal consistency to external validation
- Planning a spec-to-implementation bridge assessment
