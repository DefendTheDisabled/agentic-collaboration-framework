---
name: pre-implementation-review
description: "Software-engineering methods for pre-implementation design/SPEC review. Load BEFORE delegating review, constructing focused reviewer prompts, or conducting a substantial design review; also load for “review this SPEC,” “pre-implementation review,” “plan the SPEC review,” technique or reviewer-perspective selection, or an ad-hoc review needing analytical structure. Supplies PBR, invariant/state-transition, boundary, data-flow, cognitive-walkthrough, FMEA, decision-table, contract/interface, and traceability analysis; `/spec-assessment` owns process orchestration."
---

# Pre-Implementation Review: Analytical Techniques for Design/SPEC Review

## 1. What This Is

A toolkit of established software engineering analysis techniques adapted for agent-led review of design specifications before implementation. Each technique has decades of empirical validation — this skill codifies how to apply them with LLM agents.

**Relationship to other skills:**
- `/spec-assessment` provides the PROCESS (multi-wave orchestration, iteration, findings→changes)
- `/pre-implementation-review` (this skill) provides the TECHNIQUES (what analytical methods to apply)
- `/design-grounding` provides FOUNDATIONS (ontological reasoning, assumption auditing)
- `/spec-dev` provides MECHANICS (versioning, changelog, document maintenance)

Load this skill alongside `/spec-assessment` when orchestrating review; `/spec-assessment` is an optional skill, and where it is not installed, plan the review's waves and iterations yourself, with `/sub-acf-workflows` for the delegation. For multi-agent technique orchestration (assigning 3-4 Associates to different techniques), also load `/sub-acf-workflows` for delegation patterns. This skill answers "WHICH techniques?" — spec-assessment answers "HOW to orchestrate?" — sub-acf-workflows answers "HOW to delegate?"

## 2. Why Structured Techniques Matter

Ad-hoc review ("read this and find problems") relies on reviewer experience and catches surface issues. Structured analytical techniques systematically expose defect classes invisible to unguided reading:

- **Invariant analysis** finds violations no scenario-based review would construct
- **Data flow tracing** finds lifecycle gaps invisible to section-by-section reading
- **PBR** produces significantly better defect coverage than same reviewers without perspectives (NASA/GSFC studies; magnitude varies by document complexity)
- **Boundary analysis** catches threshold interaction effects no ad-hoc reader thinks to check

**Empirical validation (Session 66):** Three review rounds on a 2100-line SPEC:
- Round 1 (directed lenses): Found type errors, schema gaps, stale labels — surface issues directed review catches
- Round 2 (scenario-based): Found state violations, UX bugs, logic bugs — required simulating execution
- Round 3 (established techniques: invariant analysis, data flow, cognitive walkthrough): Found frozen-map behavioral changes, undocumented code paths, compaction gaps, compound-reference ambiguity — issues INVISIBLE to prior rounds

The research literature predicts exactly this hierarchy. Systematic techniques outperform scenario-based review, which outperforms ad-hoc reading.

## 3. Three-Tier Review System

Not every SPEC needs every technique. Scale effort to stakes and complexity.

For any review of a change to an existing system, also apply the Do-No-Harm audit (§5.5) as a default lens — scaling its depth (and whether to commission an independent cross-family checker) to the change's blast radius.

For any implementation-readiness review of a design that adds or materially changes mechanisms or their ordinary-use costs, also apply the Efficiency-Fit Review (§5.6) as a default lens — scaling its depth to the change's stakes, interactions and expected burden.

### Tier 1: Minimum Viable Review
**Apply to:** Every design document before implementation, at a depth proportional to its size and stakes.

| Technique | What It Catches |
|-----------|----------------|
| Checklist-Based Reading | Omissions, ambiguities, missing error handling |
| Boundary/Threshold Analysis | Off-by-one at thresholds, undefined boundary behavior |
| Cognitive Walkthrough (1-2 paths) | Agent/user confusion, missing feedback, dead-end states |
| Traceability Spot-Check | Orphan mechanisms, unaddressed goals |

### Tier 2: Standard Review
**Apply to:** SPECs >200 lines, multi-component designs, state-machine architectures.

All of Tier 1, plus:

| Technique | What It Catches |
|-----------|----------------|
| Perspective-Based Reading (3+ perspectives) | Perspective-specific defects with minimal overlap |
| State Transition Completeness | Missing transitions, undefined state×event pairs, unreachable states |
| Decision Table Analysis | Missing condition combinations, contradictory rules |
| Data Flow Analysis (key fields) | Uninitialized state, stale data, orphaned fields |
| Interface/Contract Analysis | Boundary mismatches, incompatible assumptions |

### Tier 3: Deep Review
**Apply to:** SPECs >500 lines, critical/high-stakes designs, pre-v1.0 implementations.

All of Tiers 1-2, plus:

| Technique | What It Catches |
|-----------|----------------|
| Invariant Enumeration & Exhaustive Verification | Invariants violated by operation sequences no scenario constructs |
| Design-by-Contract Analysis | Caller/callee assumption mismatches, broken invariant chains |
| FMEA (per-component failure enumeration) | Unknown unknowns — failure modes never considered |
| Inductive Invariant Verification | Invariants that hold "usually" but fail for specific operation sequences |
| Full Operational Trace | End-to-end execution gaps, timing issues, ordering dependencies |

## 4. Technique Selection Heuristics

When uncertain which techniques to apply beyond the tier minimum, use these signals:

| SPEC Characteristic | Technique to Add | Why |
|---------------------|-----------------|-----|
| Has state machines / phase transitions | State Transition Completeness | Most common source of undefined behavior |
| Has numeric thresholds / parameters | Boundary/Threshold Analysis (deep) | Threshold interactions are invisible to reading |
| Has complex conditional logic / config | Decision Table Analysis | Combinatorial gaps hide in prose |
| Has component interfaces / hooks | Interface/Contract Analysis | Each side assumes the other handles edge cases |
| Has agent-facing prompts / injections | Cognitive Walkthrough | Prompt misinterpretation is a primary failure mode |
| Is large (>500 lines) | PBR (4 perspectives) | Coverage without overlap |
| References external systems / APIs | Spec-to-Implementation Bridge (/spec-assessment §4) | External validity is invisible to internal review |
| Has safety/data-integrity constraints | FMEA + Invariant Analysis | Failure must be anticipated, not discovered |
| Has lifecycle-managed data | Data Flow Analysis | Lifecycle gaps cause subtle, hard-to-diagnose bugs |

## 5. Perspective-Based Reading (PBR) — Featured Technique

### Why PBR Is the Highest-ROI Addition

Standard multi-model review (tasking 3 Associates with "review this SPEC") produces overlap because all agents read from the same generic perspective. PBR assigns SPECIFIC PERSPECTIVES, causing each reviewer to:
1. Focus on different aspects of the document
2. Create different mental models (work products) from the text
3. Find different defect types with minimal redundancy

NASA/GSFC research demonstrated: PBR teams achieve significantly better defect coverage than same-size teams using their usual technique, AND have less overlap in findings. This maps directly to the observation that "unanimous findings have HIGH confidence; unique findings are VALUABLE."

### The Four Perspectives for SPEC Review

**IMPLEMENTER perspective:**
> "Read this SPEC as a developer who must build every mechanism described. For each section: Can you implement this unambiguously? Where would you need to make decisions the SPEC doesn't make? Where is behavior under-specified? Where would two developers build different systems?"

Catches: Ambiguity, under-specification, implementation-blocking gaps, behavioral non-determinism.

**TESTER perspective:**
> "Read this SPEC as a QA engineer who must write verification tests for every behavior described. For each mechanism: Can you write a test that passes if and only if this works correctly? What are the acceptance criteria? What's untestable? Where would you need to ask 'but what SHOULD happen when...?'"

Catches: Missing acceptance criteria, untestable specifications, undefined edge-case behavior, missing error definitions.

**AGENT-USER perspective:**
> "Read this SPEC as the agent who will receive these prompts, see these injections, and use these tools during a real session. For each interaction point: Will you understand what the system expects? Will the injected content guide you correctly? Where would you be confused about what action to take or what 'success' means?"

Catches: Prompt ambiguity, confusing injection content, unclear tool semantics, cognitive dead-ends, missing feedback signals.

**MAINTAINER perspective:**
> "Read this SPEC as a developer who must modify this system in 6 months when requirements change. For each mechanism: What implicit assumptions would break if one parameter changed? Where are hidden dependencies between sections? What's the blast radius of changing any single decision?"

Catches: Hidden coupling, implicit assumptions, fragile dependencies, poor extensibility, missing change-impact paths.

*(The Maintainer lens — blast-radius and hidden-coupling reasoning — is a building block of the Do-No-Harm audit (§5.5), which formalizes it into a change-preservation workflow.)*

### PBR Output Format

Each perspective produces a defect list classified by type:
- **OMISSION**: Something needed for this perspective is absent
- **AMBIGUITY**: Multiple valid interpretations exist
- **INCONSISTENCY**: Contradicts another part of the SPEC
- **INFEASIBILITY**: Cannot be implemented/tested/used as written
- **FRAGILITY**: Works now but breaks under reasonable change

## 5.5 Do-No-Harm (Regression-Preservation) Audit

The rest of this skill evaluates whether a design is GOOD — complete, correct, implementable. The do-no-harm audit evaluates whether a CHANGE to an existing system is SAFE — does it preserve what must survive it, or break/regress something? The defect class is **preservation failure**: changes that look like fixes or cleanups but break or fail to preserve load-bearing mechanics. This class is invisible to completeness/correctness review — a change can be entirely correct about its own goal while silently breaking adjacent behavior.

**When to run it (and how hard).** Make it your **default lens for any review of a change to an existing/mature codebase**, invoked at your discretion and **scaled to blast radius** — consistent with the three-tier system and *Proportionality* (this is a disposition toward preservation, not a mandatory gate on every edit). The blast-radius signals that raise the depth: the change removes, retires, deprecates, renames, or "cleans up" anything (the highest-risk signal); refactors shared code or changes the semantics of a widely-used field, flag, function, or config key; touches core/load-bearing systems (state, control flow, persistence, accounting, phase/lifecycle, caching); or reorders operations / alters timing. For those, the full workflow below — including an independent cross-family checker — should be the norm. For small, localized, low-footprint edits, a lightweight author preservation check may suffice. Greenfield design needs none.

**Workflow (scale each step to blast radius):**
1. **Preservation enumeration** — at the start of the review, before assessing the change, enumerate both populations defined for the preservation table in `/sub-cp-authoring`, applying its outward and boundary-first discovery directions. This "what must survive" list is the audit's organizing artifact.
2. **Blast-radius footprint analysis** (highest-yield step) — for EVERY symbol the change modifies, removes, or repurposes (function, field, flag, config key, entry point), trace its COMPLETE footprint across the codebase: every consumer, reader, caller. A change's *enumerated surfaces* are not the same as a symbol's *full footprint* — verify the latter. This catches the two most damaging defects: load-bearing removal (a "retire/vestigial" change that breaks a consumer) and adjacent-consumer omission.
3. **Change-impact / preservation verification** — for each change, trace what existing behavior depends on the changed code and verify the change preserves it. Apply, scaled to blast radius: data-flow analysis (field lifecycles — catches adjacent load-bearing blocks and ordering windows), invariant preservation, ordering/timing analysis (does the change open a window?), and the Maintainer PBR lens (hidden coupling, assumptions that break).
4. **Independent, unanchored checker** (the decisive instrument) — for any change whose blast radius warrants it, the audit should be performed, or independently re-performed, by an agent NOT invested in the change; for high-blast-radius changes (removals, shared-semantics, core systems) treat this as the default. The author (and any design-invested reviewer) rationalizes "it's fine"; an unanchored checker asks "what breaks?" Prefer a different model family — cross-model independence catches what one model normalizes. Author self-audit is necessary but, for high-blast-radius changes, not sufficient. (Assign the independent check to a different model family than the author's.) **Scope-completeness check.** An unanchored checker challenges the conclusion within the set the document states; it does not establish that the set is complete. Where a member cannot be settled by reading — because its behaviour lives outside the code under review, or varies by configuration — commission a task whose own success requires the claim to hold beyond the evidenced subset: port it, add another caller, run it against another configuration. Record the set that task actually exercised; a pass does not establish untested members.
5. **Preservation verdict + fix loop** — complete the preservation table defined in `/sub-cp-authoring`; produce a severity-rated list of regression risks and a CLEAN/ISSUES verdict. On issues: fix, then **re-verify** (the same checker confirms its findings are resolved AND that the fixes introduced no new regression). Iterate to CLEAN before implementation. An explicitly accepted residual keeps its row `AT-RISK` and the verdict at ISSUES; its *Design Decision* may authorise implementation without converting the finding to CLEAN.

**The preservation table (the audit's core artifact).** One row per item in the row universe defined in `/sub-cp-authoring`:

| Behavior / invariant / operation | Dependency or interaction path (file:line, shared state, event, or policy) | Change's effect on it | Preserved? | Evidence / resolution |
|---|---|---|---|---|
| … | … | … | Y / N / AT-RISK | … |

Worked example (a CP fixing a context-accounting bug; every row came back N until fixed):

| Behavior | Depends on | Change's effect | Preserved? | Evidence / resolution |
|---|---|---|---|---|
| Phase exit still fires — across the 20 uses of the flag in 7 files | `phase-transitions.ts:111-119` (reads `lastStepHadManagementTool`) | CP retired the flag as "vestigial" | N — breaks exit | footprint = 20 uses / 7 files → **retain the flag** |
| Status-line estimate label still renders — at both call sites in inject.ts | `inject.ts:44,63` (same flag) | file marked "no change" | N — adjacent consumer missed | **add inject.ts as a surface** |
| Baseline survives restart (the fix's *own* goal) | tool-handler save ordering | save ran *before* the new arming site | N — restart window | **relocate save after arming** |
| Resume derives the same accumulated total | block inside the replaced branch | adjacent block unenumerated | N — at-risk | **enumerate; run clean-step-only** |
| Message ordering stays correct across generated and caller-supplied IDs | message-id ordering assumptions | id-only breaks on caller-supplied id | N — unsafe edge | **createdAt + id hybrid** |
| Reset leaves state consistent | the real `/reset` entry point | targeted the wrong file | N — mislocated | **correct the surface** |

**Two stages, one discipline:** run this at the DESIGN stage (on the CP, here) AND at the CODE stage (on the implemented diff — `/post-implementation-audit` §3.6). A clean design does not guarantee a clean implementation. "The plan preserves behavior" and "the code preserves behavior" are different assurances.

**Defect classes it targets:** load-bearing removal · adjacent-consumer omission · adjacent load-bearing block · ordering/timing window · rippling semantics change · unsafe simplification (works common-case, breaks at an edge) · surface mislocation.

**Why it matters (the mature-codebase rationale):** agents (and people) default to *change-focus* — "does my change accomplish its goal?" The blast-radius question — "what else depends on the code I'm touching, and did I preserve it?" — requires a deliberate, separate analysis that does not happen by default. Greenfield work hides this; mature codebases punish it, where the dominant failure mode is regression. The do-no-harm audit forces the preservation analysis agents skip.

**Anti-patterns (failure modes of this audit):**
- **Change-focus tunnel vision** — reviewing only whether the change works, never its blast radius. The root failure the audit counters.
- **Author-as-sole-checker** — the author (or a design-invested reviewer) rationalizes preservation. For high-blast-radius changes, an independent, unanchored checker (ideally cross-model) is the norm.
- **Surfaces ≠ footprint** — trusting a CP's enumerated surfaces as the complete footprint. A symbol's full footprint must be independently traced (grep all consumers).
- **"Cleanup" complacency** — treating removals/retirements/refactors as low-risk. They are the HIGHEST-risk changes (the vestigial-flag class).

## 5.6 Efficiency-Fit Review

The techniques above find what a design lacks and what could go wrong, and their findings tend to become mechanisms. This lens asks the complementary question — does the design do everything it must, with each mechanism worth its size and cost under the current decisions? — applying **Earn the mechanism** and **Know what it costs**. Outcomes: keep, simplify, consolidate, cut, or add; keeping everything is a legitimate result. Required capabilities and safety properties stay; what is weighed is the form and cost of the mechanisms that provide them.

**When.** As the default lens in §3; the code-stage half is `/post-implementation-audit` §3.7. When a review is split by lens, name who weighs value and cost. Warrant can lapse after it is earned: re-run the lens for the mechanisms affected when a later decision changes a mechanism's justification, including what its failure would cost, or when post-review fold-ins add or materially change mechanisms. For that re-check, derive what the design now requires and compare it with what remains (`/design-grounding` → The Minimum Derivation); asked one mechanism at a time, "what does this protect?" always finds an answer.

**For each major mechanism:**
1. **What does it provide or protect, and how necessary is that?** For a failure it prevents: the consequence, its reversibility, and who bears it.
2. **What does it add once the rest of the design is in place?** `/sub-cp-authoring`'s admission test decides whether a failure case earns any mechanism; it does not size one. Weigh the marginal contribution, including failures and interactions of other safeguards; overlap alone does not establish redundancy.
3. **What does it cost when nothing fails, and how can it fail** — including by causing the harm it exists to prevent?
4. **Would a simpler form meet the same requirement** — or would accepting a recoverable residual, recorded with its owner?

Across mechanisms, look for overlapping guards, cumulative normal-use cost, and machinery that serves only other machinery. Size and cost inform the weighing; they are never its target.

**Report.** For a small change, a sentence suffices. Where several mechanisms or costs interact, tabulate: mechanism · what it provides, and how real the need is · size and normal-use cost · disposition · risk of the disposition.

*Worked example* (an ACF implementation audit). Both mechanisms passed admission at design; proportion separated them.

| Mechanism | Provides · how real | Size · cost | Disposition · risk |
|---|---|---|---|
| Before adopting a newly listening server, check that its parent is this startup's own runner | Prevents adopting, then stopping, another program's server. Never observed, but a person or launcher starting a server on that port could cause it; the worst harm the design can do | ≈66 lines · one process query per start | **Keep** — removal reopens stopping the wrong program |
| Before deleting a startup record whose server has not appeared, enumerate every Bun process | Prevents deleting the record while its runner is still starting. Two existing checks already leave only a seconds-wide window, and the failure is an untracked server, never a wrong stop | ≈100 source and 200 test lines · up to 10 s holding the port lock | **Cut** — one ambiguous Bun process anywhere keeps every such record, which can recreate the blocked-port problem the CP set out to fix |

## 6. Technique Reference Cards

### 6.1 Checklist-Based Reading

**What:** Review against a domain-tailored checklist of known defect types.
**Catches:** Omissions, ambiguities, inconsistencies, missing error handling.
**Prompt pattern:**
> "Review this SPEC against the following checklist. For each item, state PASS, FAIL (with evidence), or N/A: [checklist items]"

**Domain checklist seeds** (adapt per project):
- Every state has defined entry/exit conditions?
- Every error condition has a defined response?
- Every config parameter has valid range + default + what happens at boundaries?
- Every component interface specifies: inputs, outputs, preconditions, error cases?
- Every temporal claim (intervals, timeouts, sequences) is precise?

### 6.2 Boundary/Threshold Analysis

**What:** For every numeric threshold, verify behavior at-value, just-below, just-above; verify threshold interactions.
**Catches:** Off-by-one errors, undefined boundary behavior, threshold interaction effects.
**Prompt pattern:**
> "Identify every numeric threshold, limit, and parameter in this SPEC. For each: (1) What happens AT the threshold? (2) What happens at threshold-1 and threshold+1? (3) Are these behaviors explicitly specified or inferred? (4) When two thresholds can be crossed simultaneously or in rapid succession, what happens?"

**Key insight:** Threshold INTERACTIONS are where bugs hide. Individual thresholds are usually correct; it's the combinatorial space (activation=88% AND managementPhase=90% crossed in same turn) that goes unspecified.

**Best agents:** Partner (interaction tracing).

### 6.3 State Transition Completeness

**What:** For each state machine: enumerate all states × all events. Mark each pair as "valid transition (to where)," "explicitly prevented," or "UNDEFINED."
**Catches:** Missing transitions, undefined behavior, unreachable states, states with no exit, deadlocks.
**Prompt pattern:**
> "Construct a complete state×event matrix for [state machine]. List every state and every event/trigger. For each cell: specify the transition (target state + actions), 'blocked (reason)', or 'UNDEFINED — the SPEC does not specify.' Flag all UNDEFINED cells as potential bugs."

**Key insight:** "UNDEFINED" cells are the bugs. A state×event pair with no specified behavior means an implementer must invent behavior — different implementers will invent differently.

### 6.4 Data Flow Analysis

**What:** Trace each key data field from creation through all transformations to consumption/destruction.
**Catches:** Uninitialized fields, stale data, orphaned state, missing cleanup, lifecycle gaps.
**Prompt pattern:**
> "For each of the following fields/state variables: [list], trace the complete lifecycle: Where is it created/initialized? What operations read it? What operations modify it? When is it invalidated or cleaned up? Are there paths where it's read before initialization or after invalidation?"

### 6.5 Cognitive Walkthrough (Agent-Adapted)

**What:** Step through the system from the agent/user perspective, asking at each interaction point: (1) Will they know what to do? (2) Is the correct action visible/available? (3) Will they associate available actions with their goal? (4) Will they see progress?
**Catches:** Prompt confusion, missing affordances, unclear feedback, cognitive dead-ends.
**Prompt pattern:**
> "Walk through [scenario] as the agent receiving these prompts and injections. At each decision point: (1) What does the agent see/know? (2) What action should it take? (3) Would the prompt/injection content guide it to that action? (4) After acting, does the agent receive feedback confirming it acted correctly? Flag every point where the answer to any question is 'uncertain' or 'no.'"

**Best agents:** Associate-Fresh (unanchored perspective).

### 6.6 Invariant Enumeration & Verification

**What:** Enumerate all properties that must ALWAYS hold, then verify each against every operation that could violate it.
**Catches:** Invariant violations from unexpected operation sequences, state corruption.
**Prompt pattern:**
> "Enumerate every invariant (property that must always hold) in this SPEC. Then for EACH invariant, examine EVERY operation/transition that modifies relevant state. Can any operation sequence violate this invariant? If yes, describe the violating sequence."

**Key insight:** The verification step matters more than the enumeration. An invariant "obviously always true" may be violated by a sequence of operations no scenario-based review would construct.

### 6.7 Decision Table Analysis

**What:** For complex conditional logic: enumerate all condition combinations and verify each has a specified action.
**Catches:** Missing combinations, contradictory rules, redundant logic.
**Prompt pattern:**
> "For [conditional logic area]: list all conditions and their possible values. Construct the full decision table (all combinations). For each row: what action does the SPEC specify? Flag rows where the action is unspecified, contradictory, or must be inferred."

**Best agents:** Partner (interaction tracing).

### 6.8 Interface/Contract Analysis

**What:** For every boundary between components: verify parameter types, value ranges, error conditions, protocol sequences, and that both sides agree on responsibilities.
**Catches:** Interface mismatches, incompatible assumptions, missing error propagation.
**Prompt pattern:**
> "For each interface/boundary in this SPEC: (1) What does the caller assume? (2) What does the callee guarantee? (3) Do these match? (4) What happens when the callee cannot fulfill its guarantee — does the caller handle this? (5) Are there implicit ordering constraints?"

### 6.9 Design-by-Contract Analysis

**What:** For each major function: state preconditions (must be true on entry), postconditions (guaranteed on exit), and class invariants (always true). Verify: callers satisfy preconditions; implementations guarantee postconditions.
**Catches:** Caller/callee assumption mismatches, broken invariant chains, unverified assumptions.
**Prompt pattern:**
> "For each major function/operation in this SPEC: state the implicit preconditions, postconditions, and invariants. Then check: Does every CALLER guarantee this function's preconditions? Does every implementation path guarantee the postconditions? Does any operation break a class invariant?"

### 6.10 FMEA (Failure Modes & Effects Analysis)

**What:** For each component: enumerate ALL ways it could fail, trace the effect of each failure through the system, assess severity and detectability.
**Catches:** Unhandled failure modes, cascading failures, insufficient detection.
**Prompt pattern:**
> "For [component]: enumerate every way it could fail (wrong output, no output, delayed output, partial output, corrupted state). For EACH failure mode: (1) What is the immediate effect? (2) How does it propagate to other components? (3) Is it detected? How? (4) What is the system response? (5) What is the severity if undetected?"

**Key insight:** The value is in EXHAUSTIVE enumeration of failure modes — not just the ones you think of. Prompt agents to enumerate past the obvious modes before analyzing. Enumeration finds failure modes; it does not decide which earn a guard — before recommending one, weigh it with §5.6's questions.

### 6.11 Requirements Traceability

**What:** Bidirectional mapping: every design goal → SPEC mechanism(s); every SPEC mechanism → design goal(s). Identify orphans in both directions.
**Catches:** Orphan mechanisms (complexity without purpose), unaddressed goals, over-engineering.
**Prompt pattern:**
> "Construct a bidirectional trace: (1) For each stated design goal/requirement, which SPEC mechanism(s) address it? Flag goals with no mechanism. (2) For each SPEC mechanism, which goal(s) does it serve? Flag mechanisms with no clear goal (potential over-engineering)."

A mechanism with a goal can still be oversized for it; §5.6 weighs proportion.

### 6.12 Operational Trace

**What:** Pick a complex mechanism and trace what happens step-by-step during actual operation — what computes, what state changes, what the agent/user experiences.
**Catches:** Execution gaps, timing issues, ordering dependencies, mechanism interaction bugs.
**Prompt pattern:**
> "Trace the complete execution of [scenario] step by step: What triggers? What state is read? What computes? What state is written? What is emitted/injected? In what order? With what timing constraints? Where would the implementation need to make decisions the SPEC doesn't make?"

## 7. Integration with /spec-assessment

**Clear boundary:** This skill provides TECHNIQUES. `/spec-assessment` provides PROCESS.

**Typical combined usage:**

1. Load `/spec-assessment`, if installed, for orchestration structure (waves, cross-pollination, findings→changes)
2. Load `/pre-implementation-review` (this skill) for technique selection
3. Plan review using `/spec-assessment` Wave structure. A natural starting pattern:
   - **Wave 1 (Triage):** Apply Tier 1 techniques → identify areas needing deeper analysis
   - **Wave 2 (Focused):** Apply Tier 2 techniques targeted at triage findings
   - **Wave 3 (Deep):** Apply Tier 3 techniques on critical areas
   Adapt based on findings — this is a starting pattern, not a fixed correspondence. The orchestrator may skip Tier 2 and go straight to Tier 3 on areas flagged in Tier 1.
4. Use `/spec-assessment` lens rotation signals: when findings from one technique tier decrease, escalate to next tier

**Technique synergies** (techniques that feed each other):
- PBR findings → targeted Invariant Analysis (perspective-specific invariants)
- Boundary Analysis → State Transition at threshold boundaries (thresholds that trigger transitions)
- Interface Analysis → Design-by-Contract (interfaces as contract boundaries)
- Cognitive Walkthrough → Operational Trace (expand confusion points into full execution traces)
- FMEA → Decision Table (failure combinations as decision table inputs)

## 8. Technique Synergies and Ordering

When applying multiple techniques at Tier 2+ scope, this ordering maximizes value:

1. **PBR** first — broad coverage, identifies areas needing deeper analysis
2. **Boundary + State Transition** — systematic analysis of thresholds and states
3. **Data Flow + Interface Analysis** — trace data through boundaries
4. **Invariant + Design-by-Contract** — deep verification of correctness properties
5. **FMEA** — failure imagination informed by all prior findings
6. **Operational Trace** — validates the full picture with end-to-end simulation

Each technique's findings inform the next. PBR's implementer-perspective gaps become boundary analysis targets. State transition undefined cells become FMEA failure modes. Data flow orphans become interface analysis focal points.

## 9. Anti-Patterns

**"Review everything with every technique"** — Produces diminishing returns and exhausts agent context. Use the tier system and selection heuristics. A 50-line design needs Tier 1; a 2000-line SPEC needs selective Tier 3.

**"Same prompt to all Associates"** — Produces overlapping findings. Assign different perspectives (PBR) or different techniques to different agents. Overlap is waste; complementarity is value.

**"Techniques as checklists"** — These are analytical METHODS, not items to tick off. An agent performing boundary analysis should REASON about threshold interactions, not just list thresholds. Prompt for analysis, not enumeration.

**"Skipping Tier 1 because we're doing Tier 3"** — Tier 1 catches surface issues that confuse Tier 3 analysis. Clean the surface first. A type error in a threshold value wastes entire invariant analyses that reason about the wrong number.

**"One giant prompt listing all techniques"** — Each technique requires focused cognitive effort. Task agents with ONE technique per invocation (or two closely related ones). Breadth per-agent produces shallower results than depth.

**Do-no-harm-specific failure modes** (change-focus tunnel vision, author-as-sole-checker, surfaces ≠ footprint, "cleanup" complacency) are listed in §5.5.
