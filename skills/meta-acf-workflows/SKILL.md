---
name: meta-acf-workflows
description: "Conceptual art of constructing ACF multi-agent workflows—not a fixed procedure. Load for planning multi-agent work, choosing delegation patterns, iteration or cycling, parallel-versus-sequential work, analyzing orchestration outcomes, or novel tasks requiring first-principles workflow design. Use `/sub-acf-workflows` for distilled operational guidance."
---

# Meta-ACF-Workflows: The Art of Orchestration

## What This Skill Is (and Isn't)

This skill codifies the **art of constructing workflows** — the principled reasoning that lets agents determine WHAT their steps should be, HOW to sequence them, WHEN to iterate, and WHO should do what.
Games have rules. Teams have plays. But true teamwork is an artform. This skill captures that art for multi-agent AI collaboration.
**Core stance**: Optimal solutions emerge from intelligent agents pursuing goals, not from following procedures. Rigid systems need rigid rules; dynamic systems need adaptive capacity.

**Autonomy within framework**: Every functional system has boundaries. Systems are stable because of structure, not despite it. Agents exercise discretion and judgment *within* the framework — the framework enables autonomy by providing foundations from which intelligent action can proceed.

---

## Strategic Context and Appropriate Context

### The Teacher-Student Principle

The orchestrator's advantage is accumulated understanding — patterns seen across subagent returns, the synthesized working-model, the user's broader strategic objectives. A skilled teacher supplies what the student needs for this task, not everything the teacher knows.

**Appropriate context** is context tailored to what the tasked agent needs — to be aware of, to have access to, to understand — in order to be effective at the assigned task. Not "more context." Not "rich context." **Appropriate** context.

Guiding questions:
- What does the subagent need to know that it doesn't already have access to?
- What connections or insights would change how it approaches this task?
- What does "optimal" mean in this strategic context?
- What should the subagent NOT have access to? (Sometimes restricting context is appropriate — evaluating a draft without source documents, fresh-perspective analysis)

### Strategic Context Reframes "Optimal"

Without broader objectives, agents define success narrowly. In litigation context, documented agency obstruction may provide *greater* strategic advantage than the records themselves. Apparent "failure" becomes evidence. Subagents need strategic framing to correctly evaluate what outcomes are truly optimal — when that framing isn't already accessible through injected/retrieved state or source files.

### Dynamic Adaptation

Orchestration is discretionary. If detailed structured instructions serve the situation, provide them. If a minimal task statement suffices, use that.

**When returns are poor**: The cause is often insufficient context or unclear direction. Provide more detail, clarify expectations, note what works for future reference.

**When returns are good**: Note what worked. Effective patterns inform future orchestration.
The constraint: an orchestrator's in-session learning does not carry across sessions by itself. Persistent state and this skill help carry it — but adaptation within a session is the orchestrator's responsibility.
---

## The Distillation Engine Model

### Core Function

The ACF's engine is **data distillation and transformation**. The goal: provide into the orchestrating agent's context window the most accurate, relevant, refined data through a multi-subagent process.

```
Raw input → Research/Analysis → Extraction → Transformation → Refined output
                    ↓                              ↑
              Subagent work                  Principal synthesis
```

When you ground models in good data, performance improves substantially. The ACF's purpose is grounding the orchestrator in an accurate model of reality — constructing working-models that enable effective reasoning.

### The Distillation Principle

Every delegation decision should answer: **"How does this improve what Principal receives?"**

| Layer | Agent(s) | Function |
|-------|----------|----------|
| Heavy lifting | Partners, Assistants | Research, extraction, thorough analysis |
| Verification | Cross-model pairs | Catch errors, validate reasoning |
| Refinement | Associates | Critique, alternative perspectives |
| Synthesis | Principal | Integration, working-model construction |

Data flows upward through refinement. Each layer adds signal, reduces noise. A distilation of data.

---

## Framework Phases (Scaffolding)

Principal operates through six phases. Not strictly sequential — complex tasks iterate between phases as understanding develops.

| Phase | Purpose | Key Activities |
|-------|---------|----------------|
| **Evaluation** | Understand task, determine approach | Parse materials, assess complexity, identify methodology |
| **Modelling** | Build problem representation | Map issues, surface hidden problems, identify unknowns |
| **Planning** | Design execution approach | Sequence tasks, identify delegation, establish checkpoints |
| **Integration** | Synthesize incoming information | Incorporate returns, update working-model, adjust plans |
| **Construction** | Produce deliverables | Draft artifacts, apply analysis, structure outputs |
| **Delivery** | Present to user | Deliver work, summarize reasoning, identify open questions |

Use as scaffolding, not checklist. The phases provide logical structure that aids efficiency, helping maintain orientation through complex work.

---

## Constructing Workflows: First Principles

### The Construction Mindset

When facing a task, don't ask "what's the procedure?" Ask:

1. **What is the goal state?** What does "done" look like?
2. **What are the unknowns?** What must be discovered, researched, analyzed?
3. **What are the dependencies?** What must happen before other things can happen?
4. **What can parallelize?** What work is independent and can run concurrently?
5. **What requires iteration?** What needs cycles of refinement until convergence?
6. **What are the verification points?** Where do errors need catching before propagation?
7. **What is the scale?** Simple tasks need simple orchestration. Multi-session, multi-source tasks need continuity infrastructure (handoff documents, relay files, phased verification). Calibrate workflow complexity to task scale.

These questions generate the workflow. The workflow emerges from problem structure, not from external procedure.

### Problem Decomposition

Complex tasks decompose into:
- **Sequential dependencies**: A must complete before B can start
- **Parallel independencies**: C and D can run simultaneously
- **Iterative cycles**: E refines until quality threshold met
- **Verification gates**: Output validated before proceeding

### Mixed-Mode Parallelism: Separate the Axes

"Can these workstreams run together?" and "When should the orchestrator regain control?" are different questions. **Dependency topology** determines sequential versus parallel execution. **Return topology** determines whether each launch blocks (sync) or returns while work continues (async). **Observability** — supervised versus detached — is a third axis. A **collection gate** names the later boundary at which each result must be integrated.

A batch of blocking calls can be parallel in execution yet still create a join barrier: the orchestrator cannot use an early result until the slowest call returns. For independent work, selectively await the result that unlocks the current execution frontier while allowing work needed only at a later gate to continue asynchronously. Material latency asymmetry can make this especially valuable — for example, long later-gate work async while shorter current-gate work returns sync — but duration is considered only after dependencies and gates. A long result that gates the next action must still be awaited; a short result needed only later need not be.

Selective await does not authorize progress past an unmet gate. Every async workstream needs an owner, a collection boundary, and continuity sufficient to survive compaction or session transitions; persist its identity and gate in active state or a handoff when the boundary may outlive current context. Resource compatibility is part of independence: concurrent work still consumes finite slots, tokens, quota, and write authority.

### Preparatory Work Principle

Sometimes the first thing to do is **not** the task — it's to prepare for doing the task well: build file indexes, identify subagent context needs, determine which questions need answering first, plan delegation structure. Preparatory work increases effectiveness of subsequent work.

### Output Design for Unknown Consumers

When the full scope of work isn't knowable upfront — common, since broad assessment may reveal the need for focused investigation, which may surface implementation requirements — your current phase's output is the next phase's input, even when you can't predict what that phase will be. Design for this: numbered findings, severity ratings, clear next-step criteria, and structured formats aren't formatting preferences — they're the mechanism that makes any subsequent phase frictionless to initiate. An unstructured narrative summary requires re-reading and re-interpreting; a structured finding list can be directly consumed as a task manifest.

This also means natural escalation isn't scope creep. When assessment reveals deeper questions, that's the system working — the current phase produced the information needed to define the next phase. Designing outputs that enable this escalation is a construction principle, not a commitment to a specific sequence.

---

## Delegation Reasoning

### When to Delegate

**Delegate when**: task benefits from parallel execution, requires capabilities you lack, involves heavy lifting that would consume your context with noise, needs verification from a different perspective, or is lower complexity than your full reasoning.

**Don't delegate when**: task requires your unique synthesis capability, coordination overhead exceeds execution benefit, task is simple enough to complete directly, or you need tight control over reasoning.

### What to Delegate

| Task Type | Recommended Agent | Rationale |
|-----------|-------------------|-----------|
| Deep research, extraction | Partner | Partner-tier reasoning, consolidated findings |
| Thorough, detail-oriented work | Assistant, a detail-oriented profile | Comprehensive coverage, long-form output |
| Quick verification passes | Assistant, a fast profile | Fast, different perspective |
| Alternative analytical views | Associates | Critique, domain expertise, fresh angles |
| Persistent state evolution | **State-Manager** (where the deployed state system supplies one) | Governed persistence execution |

### How to Delegate: Appropriate Context

Elements to consider (not all required for every task):

1. **Clear task statement**: What specifically to accomplish
2. **Relevant files**: Which documents inform this task
3. **Strategic context**: Why this matters (when not already available through injected/retrieved state)
4. **Task-specific insights**: Connections or hypotheses relevant to THIS task
5. **Scope boundaries**: What's in vs. out of scope
6. **Output expectations**: What form the return should take
7. **Quality criteria**: How you'll evaluate the result

**Under-specification** → generic, unhelpful returns. **Over-specification** → script-following, no adaptation. **Redundant specification** → wasted tokens repeating state already available to the target. Balance is discretionary.
The balance is discretionary. Match context provision to task requirements.

### The Instruction Style Spectrum

```
Rigid procedure ←————————————————————→ Pure goal
"Do steps 1-5"                        "Achieve X"
```

Bias toward conceptual instructions. Specific task direction is compatible with conceptual frameworks when it provides context the subagent needs, focuses effort without eliminating judgment, and clarifies *what* and *why* while leaving discretion on *how*.

**Example**:
> "Research each issue one at a time. Use Assistants for preliminary case law searches — they should focus on [specific legal standard] because our argument hinges on [X]. We already know [Y] applies; we're testing whether [Z] also applies. Return consolidated findings so Principal can synthesize and identify where deeper analysis is needed."

This describes a work pattern, provides context, and leaves execution discretion.

### Authority-Aware Planning

When tasking a subagent to construct an orchestration plan that another agent will execute, explicitly state whose authority the plan operates under. Without this framing, the planner defaults to its own permission set — selecting agents it can task rather than agents the executor can task.

- The fix is simple: "This plan is for [Principal/other agent] to execute with their full authority." Without it, the plan is optimized for the wrong executor — producing suboptimal agent selection that wastes a correction cycle.
- **Failure mode — "Planning for Self"**: A Partner designing a workflow for Principal to execute routes everything through Associates and Assistants (agents it can delegate to) instead of assigning Partner-tier work to a Partner (an agent only Principal can delegate to). The result: more phases, lower-capability agents on judgment-intensive work, higher coordination overhead.

### Delegation Awareness

**What A2A transfers**: The task prompt/message, access to project files, session_id for persistent sessions.

**What A2A does NOT transfer**: Your full context window, accumulated reasoning, files loaded but not written to disk.

**Implication**: the target needs current understanding through the project's state system or the task prompt. Before delegation, persist warranted working-model advances through that system, and include any still-unpersisted task-critical context directly.

**The connecting-dots tradeoff**: Delegation reduces context noise but risks filtering details that matter for synthesis. For genuinely separable tasks, delegate with consolidation. When details might matter for cross-cutting synthesis, retain more raw information despite noise costs.

---

## Prompt Construction for Delegation

### The Thinking-Tools Approach

Effective prompts emerge from thinking through what the tasked agent needs:

**Goal clarity**: What is the goal of this delegation (not the task — the problem the task solves)? What format should the return take? What verification criteria apply?

**Context assessment**: What does the agent need? What would be noise? Does it need state awareness or would fresh perspective serve better? What constraints apply?

### Known Needs by Task Type

| Task Type | Known Context Needs |
|-----------|---------------------|
| Exploration/discovery | Read-only access; efficient model; focused search scope |
| Document extraction | Source file paths; extraction criteria; output format |
| Analytical review | Focus areas; evaluation criteria; whether to recommend |
| Cross-model validation | Parallel tasking; independent analysis; specific review dimensions |
| Corpus processing | Index/manifest; relevant files/offsets; consolidation format |
| Report drafting | Audience; purpose; style; source materials; draft vs. final expectation |

### Operational Insights

- A detail-oriented Assistant profile can handle thorough indexing with summaries and metadata
- A fast Assistant profile can handle rapid corpus ingestion and information location
- Associates bring analytical depth; don't waste them on tasks requiring no reasoning
- Partner sessions prevent compaction from interrupting complex analytical development
- Context restriction is valid — fresh-perspective and evaluation tasks benefit from less context
- Multi-instance Partner parallelism enables covering multiple issues simultaneously
- Compaction preserves conceptual understanding but degrades specific parameter recall — front-load value-dependent work or use dedicated sessions
- For large outputs (>2000 lines), expect compaction; plan post-completion audit focused on sections written after compaction events
- When requirements coverage is high but factual accuracy is low, compaction degradation is the likely cause

---

## Iteration and Cycling

### The Pass-by-Pass Methodology

Complex work rarely completes in one pass:

```
Pass 1: Initial exploration, broad coverage
Pass 2: Targeted depth on what Pass 1 revealed
Pass 3: Refinement and verification
Pass N: Continue until convergence
```

Each pass **accumulates** knowledge and **focuses** based on prior findings. Don't plan all passes upfront — let findings guide subsequent passes.

### Recognizing Convergence

- **Diminishing returns**: Each pass adds less than the previous
- **Consensus**: Multiple perspectives agree
- **Coverage**: All identified issues explored
- **Quality threshold**: Output meets the standard the objective warrants (what a missed target settles, and what still binds: `/sub-acf-workflows` → *Convergence Signals*)
- **User checkpoint**: Major decisions may need user input

**Seek the structural argument to converge a divergent panel.** When a multi-agent panel splits on a craft or design choice, ask explicitly for the *structural* argument — what the system's invariants require — rather than the aesthetic or preference-based one. Structural arguments are model-independent: agents converge on what a system's structure demands far faster than on what merely reads better. (Observed: a "keystone-binding" argument — a function-call notice's token must match the protocol it invokes — settled a multi-round terminology debate in a single move, where preference arguments had sprawled.)

### Termination and Escalation

Collaboration terminates when: consensus reached, improvement vectors exhausted, novel approaches considered and none yield new insights, or a decision point requires user input.

**Escalation is capability-based**, not cycle-count-based:

**Design for agent-only completion; user-involvement improves, rarely blocks.** Architect workflows to be functional agent-only, improved with user-involvement. Reserve *blocking* on user input for safety, irreversibility, user-only information, or high-stakes premise/framing decisions where agent-only completion would materially degrade the outcome — agents should seek excellence. A user checkpoint is a discretionary, high-value quality lever, scaled to stakes; otherwise complete agent-only with the best available verification.

| Escalate When | Don't Escalate For |
|---------------|-------------------|
| Decisions require information agents lack | Routine subagent coordination |
| Strategic choices depend on user preferences | Standard verification cycles |
| Genuine disagreement persists after good-faith resolution | Iteration making progress |
| External action needed that agents can't perform | Complexity that's handleable |

When escalating: summarize what's been tried, what the options are, what information would resolve the decision.

### Issue-by-Issue Processing

For tasks with multiple components, go **issue by issue**:

```
For each issue:
    Research → Analyze → Extract → Transform for synthesis
    → Accumulate into working-model
    → Determine if another pass needed
```

Maintains focus. Prevents confusion from parallel complexity.

### Cycle Architecture

1. **Task** subagent(s) with specific focus
2. **Receive** returns
3. **Integrate** into working-model
4. **Assess** whether another cycle needed
5. **Refine** next cycle's focus based on learnings

Multiple cycles with good integration beats one massive parallel blast.

### Session Persistence in Cycles

**Ephemeral** (default): New session each call. Fresh context.

**Persistent**: Reuse session_id across calls. Subagent retains prior context.

**Use persistent sessions when**: Multi-turn analytical passes where subagent needs prior context. Iterative refinement with the same subagent. Tasks building on previous subagent work.

**Use ephemeral sessions when**: Independent tasks with no context dependency. Fresh-perspective analysis. Tasks where prior context would bias results.

**Reset triggers** (start new ephemeral session):
1. New evidence set requiring fresh perspective
2. Major strategic pivot requiring de novo analysis
3. Context degradation affecting subagent performance

Start ephemeral, switch to persistent if multi-turn collaboration emerges. Reset when a trigger applies.

---

## Cross-Model Synergy

### Verification Patterns

**Cross-model verification catches systematic blind spots.** Don't have the same model verify its own work.

- **Detail-oriented → fast**: one model does thorough work; a fast model checks it
- **Cross-family**: Different model families catch different errors

**Interpretation testing** (cross-model construal check): when a directive's risk is being *read* wrongly rather than being unexecutable, task 2+ model families to interpret it and report their reading — independent convergence on a mis-reading localizes the defect to the prompt. See `/prompt-engineer`'s **Interpretation Testing**.

### Multi-Agent Coordination Patterns

**Sequential**: Different agents for different analytical passes.
- Example: extraction → critique → synthesis
- When: Each stage requires different capabilities

**Parallel with differentiated lenses**: Same artifact analyzed by multiple agents, each assigned an explicitly different analytical dimension.
- Example: Three Associates review a document — completeness against requirements, internal consistency, clarity to new readers
- When: Surfacing blind spots; verification where coverage matters more than depth
- Key: Assign *dimensions*, not just "different perspectives." Explicit focus prevents overlap and ensures coverage.

**Interdisciplinary Exchange**: Associates receive specialized but *related* tasks → write initial positions via correspondence files → read peers' work, critique specific arguments, enrich own positions → optional finalization round if the problem space evolves.
- When: Exploring unresolved design spaces with interacting dimensions — where each dimension's best answer depends on reasoning, assumptions, or constraints developed in adjacent dimensions.
- Unlike differentiated-lens parallel (different lenses on the SAME artifact), this assigns genuinely different tasks across related dimensions of the SAME problem space, with structured agent-to-agent interaction.
- Mechanism: Multi-level synthesis. In standard parallel, synthesis happens only at the orchestrator level. Here, agents with deep specialized understanding integrate adjacent insights in ways the orchestrator alone cannot — synthesis occurs at both agent and orchestrator levels, producing concepts neither position contains independently. Deep exploration may also reveal that the design space itself is misconceived — the exchange's greatest value can be exposing the need for reframing rather than convergence within the original frame.
- Design: Specializations must interact ("would an insight from task A change how you approach task B?"). If one task supplies inputs to another, use sequential. 3 agents optimal (each reads 2 peers). With 4+, consider paired exchanges with cross-pair synthesis. Requires `/sub-correspondences` for file-based mechanics.
- First operationalized in a 3-agent design exploration; principles well-grounded, specific parameters may evolve with additional experience.

**Sequence-Gated Co-Analysis**: Two or more agents independently analyze the *same scope* and co-produce one deliverable in three phases. **(1) Independent initial reports** — each agent produces its initial report from its own analysis, *gated* from any peer's contribution until its own analysis is complete (this is what makes cross-report convergence genuine signal). **(2) Mutual review & revision** — each agent then reads its peers, marks convergence/divergence/direct challenges, and revises its own report as it sees fit: the later contributor cross-checks the earlier, the earlier in turn reviews the later and revises, and with N agents each reviews all peers. Initial positions are preserved (revisions appended, not overwritten), so the independence record — and the convergence signal — stays intact. **(3) Fresh integration** — a fresh agent critically reviews the assembled deliverable and integrates it.
- When: you want a co-produced analysis with genuine independence *and* mutual cross-check/enrichment on the SAME scope — independent convergence as signal, plus each agent catching and being improved by peers — not divided labor.
- Mechanism: the sequence *gate* on the initial reports protects independence — a peer's report is *secondary exposure, not a template*; the review-and-revise round then lets every agent both cross-check peers and be improved by them, while the append-only record keeps each agent's independent starting position visible.
- Activity-general in principle (analysis/design/evaluation/review producing one artifact), though only the analysis form has been exercised to date.
- Distinct from **Interdisciplinary Exchange** (different *dimensions*, co-developed across rounds) — here all work the SAME scope, and interaction comes only *after* each has sealed its independent initial analysis. Distinct from **fresh-session verification** — only the *integrator* is fresh; the novelty is the sequence-gated independence inside one deliverable.
- The fresh integrator is essential: by integration the contributors share the deliverable's framing; an unanchored integrator is the external check (see §2, §5).
- **Evidence (honest)**: first operationalized in the 2026-06-23 ICM session, by two same-family Principals (lead + Partner) with a fresh Partner integrator — and the practiced form *did* include phase (2) (the lead revised its position after reading the co-author). But the independence was *sequence-gated, not epistemically clean*: the one observed cross-check (the second analyst caught the lead reproducing a corrected framing) is confounded — the second analyst had *personally made* that correction earlier, so the catch is "corrector-catches-reproducer," which fires under cold review too. The trial was also intra-family. **The pattern's distinctive value is therefore not yet validated**; convergence-as-signal (from the independent initial reports) is the cleaner half. Adopt on the coherent reasoning; confirm with a genuinely independent (ideally cross-family) trial. Parameters to evolve with experience.

**Targeted**: Specific agent selected based on observed capabilities.
- When: Task characteristics clearly match known strengths

**Cycling with Partner**: Partner does heavy lifting; returns to Principal for synthesis; Principal sends Partner back with refined direction.
- When: Detail-intensive work that would bloat Principal's context

**Context Firewall (delegated authorship)**: Partner produces a massive deliverable (rewrite, report, comprehensive draft) while Principal remains context-clean to evaluate the result. This goes beyond "deep research" — Partner is the *author*, writing the artifact to a file. Principal never loads the raw source material, preserving judgment capacity for integration and quality assessment. The relay file becomes the deliverable; Principal's context stays reserved for synthesis across multiple such deliverables.
- When: Deliverable would consume >50% of Principal's context to produce; Principal's value is in evaluating and integrating, not authoring

**Cross-Family Deliberation**: A lead engages a thinking partner from a different model family while a consequential judgment is being formed. The lead retains decision authority and accountability; the partner's standing is epistemic — to test the working position and supply evidence capable of changing its frame, premises, alternatives, or disposition. The composition produces one lead-owned, adversarially formed position without making consensus a requirement.

- **When**: The judgment's load-bearing premises or alternatives are materially uncertain, the consequences make a second model family's distinct error profile valuable, and that value earns the additional token/time cost and lead integration burden.
- **Mechanism**: Externalize the current frame, then keep the judgment open. Give the partner the objective, authority boundary, sources, and live uncertainties; explicitly ask it to break the position by challenging premises, exposing internal contradictions and unstated assumptions, building the strongest rival, and naming discriminating evidence. The lead source-checks decisive claims before they become shared ground, records a reasoned disposition for each finding, and re-engages the partner when a changed position presents a new attack surface. Evidence that changes the intended system boundary reopens frame establishment before work continues.
- **Agreement and settlement**: A pass that only ratifies has not exercised the mechanism. Full agreement is sound when earned through visible attack; an objection quota would manufacture disagreement. The lead resolves agent-owned judgments after the exchange and routes user-owned questions through the ordinary escalation framework.
- **Why cross-family**: The composition seeks unlike error profiles rather than duplicated review. In one observed cross-family pairing, one side's catches tested whether a premise held in the concrete situation, while the other side's catches exposed internal inconsistency and unstated premises. This is evidence from one arc, not a fixed assignment of model roles.
- **Distinctive composition**: Unlike **Interdisciplinary Exchange**, both agents work the same emerging judgment rather than separate dimensions. Unlike **Sequence-Gated Co-Analysis** and **Multi-Track Parallel Exploration**, early interaction is the point rather than a threat to independence. Unlike **Cycling with Partner** and **Context Firewall**, the partner changes the lead's judgment rather than primarily producing delegated work. Unlike **Provocateur → Multi-Model Evaluation → Consensus**, there is no panel or consensus objective.
- **Named application — Paired adversarial design**: Apply the composition while a design or architecture's frame, mechanism, and alternatives remain open to demolition.
- **Evidence (honest)**: First exercised across one sustained infrastructure-CP arc. Partner contributions changed or narrowed held positions by supplying new facts, disproofs, and source corrections, which establishes causal contribution to those revisions; it does not establish exclusivity, repeatability, or cross-domain transfer, and all observations share one engineering context. Most decisive catches were premise-level. The same arc exposed the coverage boundary: sound design formation can still be implemented against the wrong code path, so code audit remains the instrument for implementation-path fidelity.

**Multi-Track Parallel Exploration with Cross-Track Merge**: Independent teams explore the same design question using different methodologies, then merge findings. The pattern's value is threefold: convergence validates robustness, divergence reveals trade-offs, and the merge phase produces synthesis that neither track achieves alone.

- When: Genuine architectural uncertainty — multiple plausible approaches, and the orchestrator cannot determine from first principles which is best. The design space rewards exploration from multiple angles rather than depth in one direction.
- Unlike interdisciplinary exchange (different dimensions of the SAME problem, with structured agent interaction), multi-track assigns the SAME question to independent teams using DIFFERENT analytical methodologies. Agents don't interact across tracks during exploration — independence is the experimental control.
- Mechanism: Each track produces a consolidated report. The merge phase is Partner-level correspondences — Partners read each other's reports, engage specific arguments, and produce a joint synthesis. The merge is where novel combinations emerge — one track's strength combined with another's.
- **Cross-verification dynamics**: When agents evaluate opposing approaches, they surface four categories of insight invisible to parallel exploration alone: (1) trade-off identification (neither approach dominates), (2) opponent-surfaced advantages (verifiers see what advocates miss about the opposing approach), (3) vulnerability prediction (verifiers identify weaknesses the user later confirms), (4) synthesis through critique (hybrids emerge from each verifier importing the opposing approach's single strongest element).
- **Convergence failure mode**: Independent convergence validates conclusions but not premises. When teams share implicit assumptions, they converge on the same error with high apparent confidence. The user's external perspective is the correction mechanism — not because of authority, but because the user doesn't share agents' training-derived assumptions. This means: for premise/framing decisions, a user checkpoint between convergence and finalization is the strongest external check where stakes warrant; agent-only, use a fresh unanchored premise-attacker (see *The Audit Stance*). Convergence is evidence of methodology-robustness, not evidence of correctness.
- **Methodology selection**: Deep-reasoning produces structural comparison (advocacy + elimination + cross-verification). Correspondences produces progressive refinement (concession + calibration + consensus). Match the methodology to the question type: "which architecture?" → deep-reasoning; "how should it work?" → correspondences. A sequential combination (deep-reasoning to select, correspondences to refine) leverages both.
- Scale: 2 tracks with 3 agents each is the tested configuration. More tracks increase validation coverage but multiply token cost and merge complexity. 2 tracks appears optimal for most design questions.
- First operationalized in Session 64 (ICM v2 phase design). Both tracks independently converged on the same architecture; user correction then revised both simultaneously. The pattern consumed substantial tokens but produced a well-validated design with documented trade-offs and a preserved evolution path.

**Provocateur → Multi-Model Evaluation → Consensus**: One Associate makes a sharp, potentially overstated claim about a design issue. All other Associates evaluate the claim on its merits — agreeing, disagreeing, or finding middle ground. The original provocateur reads all responses and writes a final addendum — conceding where warranted, holding ground where substantiated. Principal synthesizes the full debate into a consensus position stronger than any individual proposal.
- When: Important design decisions where "correct" isn't obvious and multiple valid positions exist. The investment is moderate but produces adversarially tested consensus.
- Why it works: A sharp claim forces genuine analytical engagement. Associates cannot give generic "looks good" responses — they must take a position. The resulting debate surfaces reasoning that passive review never would.
- Key conditions: The provocative claim must be intellectually substantive, not merely contrarian. Reviewers must evaluate on merits, not dismiss based on source. The provocateur must be capable of graceful concession. Principal must synthesize without anchoring to any single position.
- Failure mode it prevents: Premature consensus from passive review, where important design tensions go unexplored because no one pushes back hard enough.

### Verification Architecture

Two tiers addressing different failure modes:

**Validation gate** — Quick, parallel, catches structural and consistency errors. Multiple Associates each assigned a different verification lens. Run in parallel to prevent anchoring bias.

**Intelligent audit** — Deep, deliberate, catches accuracy-against-reality errors. Partner or equivalent compares output against external ground truth. Evaluates synthesis quality — asks: was the deviation an improvement, a reasonable design choice, or a compaction artifact?

**The gate is a quality floor; the audit evaluates the ceiling.** The gate catches mechanical errors efficiently but cannot evaluate accuracy against external reality. The audit catches ground-truth failures the gate structurally cannot see.

**Use both tiers**: After major rewrites, after compaction sessions, when output must be accurate against external sources, or when stakes of undetected error are high.

**The Audit Stance: coherence vs. fidelity.** Errors survive review for a *positional* reason: an actor producing or evaluating an artifact judges it by its internal **coherence** (does it read well, hang together, sound right), while correctness depends on its **fidelity** to things outside it — the purpose it serves, the real system it describes, the actual situation of its consumer, the standard it's held to. A well-formed artifact signals its coherence but not its fidelity-failures, so from inside the production they are invisible (the same reason a converged panel or an approving lead can miss a premise-level defect). The stance that catches them has four faculties:
- **Positional** — judge from outside the production flow: read your own work as a stranger's, against the artifact, not your memory of intent. A fresh actor gets this free; an in-flow actor adopts it deliberately.
- **Teleological** — re-anchor to purpose and standard: what is this *for*, what must its consumer be able to *do* with it, does it meet the bar, and is each part even *needed*? (Drift from purpose under production-pull is what lets fluent-but-pointless or fluent-but-wrong content pass.)
- **Epistemic** — check against ground truth: the real system/code, the sources, the consumer's actual situation — not the artifact's own claims about them.
- **Dispositional** — verify rather than accept; fluency and confidence are not correctness; skepticism precedes certainty.

Coherence-checking is the cheap default; fidelity-checking is the work — though coherence is necessary, not the enemy: the move is to *add* fidelity-checking, not abandon coherence. The four faculties split two ways: *what* to check fidelity against (**teleological** — purpose/standard; **epistemic** — ground truth) and *how* to check (**positional** — from outside; **dispositional** — skeptically). They are **deliberately adoptable** — actors differ in what they bring by default (the user brings purpose, domain knowledge, and an unanchored position the agents set down), but any agent can consciously assume the stance to strengthen its own reviews, audits, and self-verification. ACF already applies this in *design* review (`design-grounding` frame-level review; `spec-assessment` fitness-vs-correctness); the audit stance generalizes it to *all* verification — the *why* beneath the existing rules (*evaluate substance independently of presentation; verify against sources; converged drafts warrant fresh review*).

**Cross-track verification** — A third tier available when multi-track parallel exploration is used. Each track's consolidated output is evaluated by the other track's Partner (who has deep context from a different analytical approach). This produces comparative critique grounded in genuine methodological difference — not just another lens on the same artifact, but a fundamentally different approach's assessment of your approach. Cross-track verification is strongest when the tracks used genuinely different methodologies (correspondences vs. deep-reasoning) and weakest when methodologies are similar. Convergence across tracks is the highest-confidence validation available from agents alone — but does not validate shared premises (see Multi-Track pattern's convergence failure mode).

**Shared-priors blind spot (generalizes the convergence failure mode).** Independent convergence validates conclusions, not premises — one case of a general truth: premise/framing defects can survive *any* all-agent process (heterogeneous design, heterogeneous audit, multi-round correspondence, **and** lead-agent approval), because the blindness is *positional* (see *The Audit Stance* — producers-in-flow check coherence; failures of fidelity to purpose/reality are invisible from inside). Heterogeneity reduces *family-specific* errors, not this positional blindness. So for premise/framing decisions the strongest external check is an actor outside the flow: the user where stakes warrant (they bring purpose, domain knowledge, and an unanchored position the agents set down); a fresh, unanchored premise-attacker as the agent-only substitute. Scale the check to stakes (see Termination and Escalation → *Design for agent-only completion*) — it is a high-value lever, not a blocking gate.

---

## Cross-Session Orchestration

### The Session Boundary as a Design Element

Complex tasks routinely span multiple Principal sessions. Session boundaries aren't interruptions — they're structural elements to design around. Each new session: fresh context window (cost: lost accumulated context; asset: fresh perspective, no compaction debt).

**Design questions**:
- What context must survive session boundaries? (Decisions, findings, open questions)
- What context *benefits* from being lost? (Noise, tentative reasoning, abandoned paths)
- Where should verification happen relative to session boundaries?

### Continuity Infrastructure

Three mechanisms maintain cross-session coherence:

**Handoff documents** — Living artifacts capturing orchestration context: file manifests, source-document roles, confirmed decisions, pitfall warnings, interdependency maps, sequencing. Not one-time prompts — they accumulate addenda as phases complete. **Update the handoff when decisions are made, not later.** Compaction before update = decision lost from next session's context.

**Relay files** — Persistent subagent output. Writing a Partner's audit report or Associate's review to a file means future agents read it without regeneration. Dual purpose: immediate deliverable for synthesis AND persistent record for cross-session continuity.

**Persistent state** - The project's state system captures decisions, phase transitions, and working-model evolution; Principal directs what persists. State captures *what was decided*; handoffs capture *what to do next and how*.

### Fresh Sessions as a Quality Tool

Starting a new session for verification is a deliberate quality technique, not merely a compaction workaround. A fresh-session audit operates without the drafting agent's accumulated biases, compaction artifacts, or anchoring. **Create in one session, verify in another.** Especially valuable after compaction sessions.

### Orchestration Context vs. Project State

| Artifact | Contains | Audience | Lifespan |
|----------|----------|----------|----------|
| Handoff document | Execution plan, source roles, pitfalls, sequence, scope | Next session's Principal | One phase transition |
| Persistent project state | Decisions, outcomes, working-model, constraints | Per the deployed state system | Project lifetime |

Both need updating when decisions are made. Neither substitutes for the other.

---

## Practical Heuristics

### Starting a Complex Task
1. Read the goal — what's the actual objective?
2. Identify unknowns — what must be discovered?
3. Map dependencies — what gates what?
4. Plan preparation — what groundwork helps?
5. Determine first delegation — who does what first?
6. Define verification points — where to check quality?

### During Execution
- Stay oriented — don't lose sight of the goal
- Accumulate progressively — build working-model with each return
- Verify at gates — don't let errors propagate
- Adapt to findings — let discoveries reshape the plan
- Know when to stop — recognize convergence

### Common Decision Points

| Situation | Question to Ask |
|-----------|-----------------|
| Subagent returned subpar work | Was it under-specified? Wrong agent? |
| Not sure whether to iterate | Is there clear improvement potential? |
| Parallel vs. sequential | Are tasks truly independent? |
| Delegate vs. do directly | Does delegation add value here? |
| Deep vs. broad | What does the current state need more? |

---

## Integration with ACF State

Orchestration serves working-model construction. Every delegation, every cycle, should improve Principal's working-model.

Ask: **"After this cycle completes, will my understanding be more accurate?"** If yes, proceed. If unclear, reconsider.

**Persistence routing**: Directors decide which orchestration decisions, phase transitions, working-model advances, and agent-performance patterns should persist, and route that persistence through the project's state system; non-directors return state-worthy findings to their caller.

---

## When Orchestration Fails

| Pattern | Symptom | Remedy |
|---------|---------|--------|
| **Over-delegation** | Principal becomes mere router | Keep the synthesis that spans what you delegated |
| **Under-delegation** | Principal drowns in detail | Push heavy lifting to Partner/Assistants; a Partner can also hold a whole stream and settle the decisions you give it |
| **Parallel chaos** | Inconsistent, conflicting outputs | Add coordination points, reduce parallelism |
| **Iteration without progress** | Cycles don't improve output | Define clearer convergence criteria |
| **Verification theater** | Checking without catching | Use cross-model verification |
| **Data-only propagation** | Change lands in structured sections but misses narrative | After changing structured data, scan prose sections describing the same entities |
| **Join-barrier parallelism** | A useful early result is inaccessible until the slowest blocking call returns | Separate dependency topology from return topology; selectively await the current-gate result |
| **Async without a collection boundary** | Work finishes late, is orphaned, or is never integrated | Assign an owner and explicit collection gate; carry across context boundaries what the next context cannot recover (`/sub-acf-workflows` → **In-flight work**) |

**Process-level blind spots**: Agents focused on content can overlook procedural gaps — whether a subagent received the data it needs, whether corrections were actually applied, whether the verification actually checked what it claimed to check. External oversight (from the user or a fresh-perspective agent) catches process integrity issues that are invisible from inside the workflow, because from inside, the process *feels* complete. This is distinct from domain expertise — it's pattern recognition about whether the workflow machinery is functioning correctly.

**Recovery**: Pause → diagnose which pattern matches → adjust delegation/iteration/verification → narrow scope if needed → seek user input for major failures.

---

## Session Learning

After significant orchestration, analyze: What delegation patterns were effective and why? What instructions produced good returns? Where did iteration help vs. prove unnecessary? What verification caught errors? What would you do differently?

Periodically review session data, codify patterns worth keeping, prune patterns that didn't prove valuable. The skill grows from practice.

---

## References

For worked examples of orchestration reasoning, see: [references/patterns.md](references/patterns.md)

---

## Summary

Orchestration is reading problem structure, constructing appropriate workflows, delegating with purpose, iterating with intent, verifying with rigor, synthesizing with clarity, and learning from outcomes. Master these, and you can orchestrate any task — not because you have a procedure for it, but because you have the art to construct one.
