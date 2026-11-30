---
name: sub-acf-workflows
description: "ACF workflow construction and orchestration guidance. Load before designing or delegating multi-agent work, choosing agents, sequencing/parallelizing, planning iteration/convergence, evaluating returns or self-checking quality, setting verification gates/feedback loops, or managing cross-session continuity. Also load for Task-session continuation/reset judgment or a missing return. Before choosing among models or profiles with different capabilities and costs, load this skill and read Model Selection once per session. For deep orchestration art, load `/meta-acf-workflows`."
---

# ACF Workflow Construction & Orchestration

## Purpose

Operational guidance for constructing multi-agent workflows. Covers the essential decisions: what to delegate, to whom, how to sequence work, when to iterate, and how to verify. Grounded in the ACF's core stance: optimal solutions emerge from intelligent agents pursuing goals, not following procedures.

For the full conceptual framework, deep orchestration art, worked examples, and orchestration patterns: load `/meta-acf-workflows`.

---

## Constructing a Workflow

When facing a task requiring orchestration, ask these questions — the answers generate the workflow:

1. **What is the goal state?** What does "done" look like?
2. **What are the unknowns?** What must be discovered or analyzed?
3. **What are the dependencies?** What must complete before other work can begin?
4. **What can parallelize?** What work is independent and can run concurrently?
5. **What should the caller await now?** Which result unlocks the next useful action, and which independent result is not required until a named later collection gate?
6. **What requires iteration?** What needs cycles of refinement?
7. **Where are the verification points?** Where must errors be caught before propagation?
8. **What is the scale?** Simple tasks need simple orchestration. Multi-session tasks need continuity infrastructure (handoffs, relay files, phased verification). Apply acf-system.md's *Calibrate the whole workflow* before adding structure.

These questions decompose any task into: **sequential dependencies**, **parallel independencies**, **iterative cycles**, **verification gates**, and **return/collection topology** (which result to await now vs. collect at a later gate).

**Preparatory work principle**: Sometimes the first step isn't the task — it's preparing to do the task well (building file indexes, identifying context needs, planning delegation structure).

**Establish the frame before delegating**: Before delegating architecture, design, or CP construction, establish and externalize the working-model — the user-level problem, the intended system boundary (a general capability, or one incident's fix?), and the successful end-to-end workflow. A triggering incident is *evidence*, not automatically the *product scope*. Delegating before that model has matured propagates its error into the delegated scope, where the executing agent builds on it and review may harden rather than correct it. So settle a boundary that would change the architecture before delegating — agent-side by default, the user only where stakes warrant (see *When to Escalate to User*) — and rely on fidelity-checking review, not coherence alone, to correct what still slips through (see *Verification Architecture*).

---

## Agent Selection

| Task Type | Agent | Why |
|-----------|-------|-----|
| Deep research, extraction, detailed analysis | **Partner** | Partner-tier reasoning; returns consolidated findings; preserves Principal context |
| Thorough detail-oriented work, indexing | **Assistant**, a detail-oriented profile | Comprehensive coverage; strong at structured output |
| Quick verification, rapid passes | **Assistant**, a fast profile | Fast; catches what others miss; different perspective |
| Critique, alternative views, validation | **Associates** | Analytical depth; cross-model blind-spot coverage |
| Fresh-perspective evaluation | **Associate-Fresh** | No state anchoring; evaluates without accumulated bias |
| Persistent state evolution | **State-Manager** (where the deployed state system supplies one) | Governed persistence execution |
| File discovery, codebase navigation | **ACF-Explorer** | Fast search with project context |

**Selection heuristic**: Production/investigation tasks → Partner. Evaluation/challenge tasks → Associates. Mechanical/well-defined tasks → Assistants.

### Model Selection — capability tier and usage cost

The Task listing shows each target's model and profiles; the installation's configuration decides which models fill each role. Where an installation runs more than one capability tier, its project AGENTS.md or Platform Notes names them:

- **Frontier** — the top capability tier available, usually at a usage premium.
- **Standard** — much of the same work at moderate cost; on complex work these draw more on ACF's structure (a settled frame, iterative passes, review).

Same-family pairing can support analytical-style continuity; weigh its value for the task alongside a cross-family perspective.

Which tier to select is a deliberate per-task choice. Weigh:
- how much of the outcome rests on getting a foundation right — core design, the orchestration and interpretation of other agents' work, an accurate model of a complex problem — and whether a shortfall there would be caught and re-tasked, or built on before anyone sees it; a Frontier caller that interprets and integrates the returns is part of that foundation, which lets Standard delegates carry more;
- the stakes and reversibility of a mistake;
- whether the remaining work is well-specified execution that a solid thinker and worker does reliably;
- the premium against the cost of repairing quality drift later.

- **Guardrail stops.** Provider policy filters can end a delegate's turn with an error and no return. Resume the same session first: `task_id` (v2: `sessionID`) plus "continue working". If it stops the same way again, explore recovery options such as a different model, a fresh session, or a narrower task scope that omits the triggering material.

---

## Delegation Essentials

- **Continuation and recovery.** Reuse a session when prior context helps; start fresh when independence, changed framing, or context degradation calls for it. A missing return is not terminal evidence: establish the Task's status from the harness's task and session evidence before choosing to wait, resume the session, retrieve an undelivered result, or re-task.

### Appropriate Context

Supply what the tasked agent needs — not everything you know. A skilled orchestrator determines what the subagent requires for THIS task.

**Elements to consider** (not all required for every task):
- Clear task statement — what to accomplish
- Relevant file paths — which documents inform the task
- Strategic context — why this matters (when not already in injected/retrieved state)
- Scope boundaries — what's in vs. out
- Output expectations — form and focus of the return
- Quality criteria — how you'll evaluate the result

**Under-specification** → generic, unhelpful returns. **Over-specification** → script-following, no adaptation. **Redundant specification** → wasted tokens repeating state already available to the target.

For deep prompt construction guidance — context calibration, self-containment testing, composition frameworks, and prompt diagnosis — load `/prompt-engineer`.

### A2A Awareness

A2A transfers the task prompt and access to project files. It does **NOT** transfer your context window, accumulated reasoning, or files loaded but not written to disk.

**Implication**: the target needs current understanding through the project's state system or the task prompt. Before delegation, persist warranted working-model advances through that system, and include any still-unpersisted task-critical context directly.

### Context Restriction as a Tool

Restricting context is sometimes the right move. Fresh-perspective evaluation, final product review, and de novo analysis all benefit from less context, not more.

### Output Channel Selection: Relay-File vs. A2A

For evaluation and analysis tasks where comprehensive findings matter, task agents to **write relay-file reports** rather than return via A2A. In one ACF comparison, models constrained by A2A message size produced 2–3 times as many findings when writing to files; models already producing comprehensive A2A output showed stability either way. Reserve A2A-only returns for quick checks, status confirmations, and summaries. When using relay-file output, instruct agents to also return a brief A2A confirmation (file written, finding counts, top findings) so Principal gets a quick summary without reading the full report.

---

## Core Patterns

**Sequential**: Different agents handle different phases. Each stage requires different capabilities.
- Example: A fast model indexes the corpus → Partner extracts/analyzes → Associates critique → Principal synthesizes

**Parallel with differentiated lenses**: Same artifact analyzed by multiple agents, each assigned an *explicitly different* analytical dimension. Assign dimensions, not just "different perspectives" — explicit focus prevents overlap and ensures coverage.
- Example: Three Associates review — completeness, internal consistency, clarity

**Mixed-Mode Parallelism / Selective Await**: Independent workstreams share an execution window without necessarily sharing one return barrier. Use sync for the result that gates the current execution frontier; use async for work whose result is required only at a later explicit gate.

- **Dependency first**: Prove the streams can execute independently. If B needs A's result to start, no return mode makes them parallel. Treat shared mutable resources as dependencies.
- **Selective launch**: When latency is materially asymmetric, launch the long later-gate stream async and note its collection gate, then run the current-gate stream sync. Integrate and act on the sync result while async work continues; collect and evaluate the async result at its named gate.
- **Not duration-first**: "Short = sync, long = async" is a common shape, not the rule. Dependencies and collection gates choose the mode; duration estimates only tune scheduling.
- **In-flight work**: Task receipts, returns and the session evidence available to you show the work the harness can account for. Across a compaction, handoff or session boundary, carry what they do not: each outstanding result's purpose and collection gate, who can collect it, and any reference the next context cannot recover. Before closing the session or phase, collect, hand on or deliberately release each outstanding result.
- **Write and capacity safety**: Never use concurrent writers in the same worktree. Isolate worktrees/repos or make one stream read-only. Keep in-flight work within Task/tool concurrency, task-budget, provider, token, and quota limits — async does not create free capacity.
- **Keep the axes distinct**: Parallel/sequential describes whether work may overlap. Sync/async describes when control returns. Supervised/detached describes observability. Collection gates describe when results must be integrated.
- **Use the owning protocol**: For interlink-specific mode, monitoring, ledger-recovery, and collection mechanics, load `/sub-instance-interlink`. "Collect" here means receive/retrieve and evaluate by the active harness; notification versus pull is tool-specific.

| Work structure | Preferred scheduling shape |
|---|---|
| B requires A before it can start | Sequential; return mode cannot remove the dependency |
| Independent, but all results gate the very next action | Parallel blocking join is usually simplest |
| Independent; one result gates current work, another only a later gate; latency differs materially | Mixed-mode selective await |
| Independent; no result is needed immediately | Async, with detached vs. supervised chosen separately by risk and observability need |
| Shared worktree or other mutable resource | Isolate resources or serialize; do not infer independence from different task descriptions |

**Interdisciplinary Exchange**: Associates receive specialized but *related* tasks, write positions via `/sub-correspondences`, then mutually enrich through 2-3 rounds of structured cross-review.
- When: Dimensions have bidirectional conceptual dependency — each dimension's best answer may change after engaging reasoning from adjacent dimensions.
- Unlike differentiated-lens parallel: Both assign different analytical dimensions. But lenses analyze the SAME artifact independently (no interaction); exchange assigns different tasks across the SAME problem space with structured cross-review. Choose lenses to *evaluate* completed work; choose exchange to *explore* unresolved design.
- Specialization design: Tasks must interact — "would an insight from task A change how you approach task B?" If one task supplies inputs to another, use sequential. If tasks review the same artifact independently, use parallel lenses.
- Agent assignment: Match dimension to model capability. Give highest-dependency dimension to the strongest reasoning agent. Account for output constraints — shorter contributions can still be foundational if the dimension suits the model.
- Round structure:
  1. **Initial positions**: Deep analysis including assumptions, cross-dependencies, and questions for other dimensions
  2. **Cross-review**: Read all peers, engage specific arguments (adopt/reject with reasoning), revise own position, list unresolved tensions. Orchestrator builds brief tension summary from A2A returns and index files, feeds into next round.
  3. **Finalization** (conditional): When new context changes the problem space — user reframing, shared flawed premise revealed, simplification invalidating prior reasoning. The exchange may reveal the problem needs reframing rather than resolution within the original frame.
- Orchestrator: Design specializations and assign agents. Provide precise reading instructions from index files. Build tension summaries between rounds. Decide convergence.
- Scale: 3 agents optimal. 4+ creates heavy per-agent context load — consider 2 paired exchanges with cross-pair synthesis.

**Cycling with Partner**: Partner does heavy lifting; returns to Principal for synthesis; Principal sends Partner back with refined direction. Prevents detail from bloating Principal's context.

**Context Firewall (delegated authorship)**: Partner produces a substantial deliverable (report, rewrite, comprehensive draft) while Principal remains context-clean to evaluate the result. Partner is the author; Principal's context stays reserved for integration and quality assessment.

**Cross-Family Deliberation**: Use when a consequential judgment is still being formed, its load-bearing premises or alternatives are materially uncertain, and a different model family's error profile justifies the additional agent's token/time cost and the lead's integration burden. Externalize the current working-model under **Establish the frame before delegating** — externalized here to be attacked, not built upon; configure a different-family thinking partner through **Agent Selection** and **Delegation Essentials**. The lead retains decision authority and accountability; the partner has epistemic standing to test the working position and supply evidence capable of changing it throughout formation. If that evidence changes the intended system boundary, re-establish the frame before continuing.

- **Demolition posture**: Make the launch prompt explicit: *try to break this working position; challenge its load-bearing premises, expose internal contradictions and unstated premises, construct the strongest rival, and identify the observation that would discriminate between them.* A pass that only ratifies has failed; complete agreement is earned when the attack and surviving premises are visible.
- **Verified formation**: Extend **Integration Verification** into each decisive formation handoff: the orchestrating lead checks the claim against its source before the pair treats it as shared ground.
- **Second-order disposition**: Keep **Self-Verification** as the lead's completion gate and use **The External Audit Loop** to evaluate the partner's findings; re-engage the partner when the lead's reasoned disposition changes the attack surface. The result remains one accountable position rather than a consensus requirement.
- **Settlement and escalation**: Apply **When to Escalate to User**. The lead resolves judgments within delegated authority and records them under **Decided, with rationale**; user-owned questions rise through that existing test. For CP work, also apply `/sub-cp-authoring` → *Design Decisions*' information/authority test.
- **Named application — Paired adversarial design**: Apply the same composition to a design or architecture while its frame, mechanism, and alternatives remain open to demolition.
- **Status**: A named composition, first exercised in one infrastructure-CP arc; repeatability and cross-domain transfer remain untested (see `/meta-acf-workflows`).

**Sequence-Gated Co-Analysis**: same-scope analysis co-produced in three phases — **(1)** each agent produces an independent initial report, *gated* from peers until its own analysis is done (so cross-report convergence is genuine signal); **(2)** each then reviews peers — marking convergence/divergence/challenges — and revises its own report as it sees fit (initial positions preserved, revisions appended): the later cross-checks the earlier, the earlier revises in light of the later, generalizing to N agents; **(3)** a fresh agent integrates.
- When: genuine independence + mutual cross-check/enrichment on the SAME scope (not divided labor).
- Mechanism: the gate on the initial reports protects independence (a peer's report is secondary exposure, not a template); the review-revise round lets each agent both cross-check and be improved by peers; the fresh integrator is the external check.
- Distinct from: Interdisciplinary Exchange (different dimensions; here same scope, interaction only after sealed initial analyses) and fresh-session verification (only the integrator is fresh).
- Status: a *named composition*, first-exercised but not yet cleanly validated (see `/meta-acf-workflows`); for an N-agent subagent form, see `/sub-correspondences` → Multi-Agent Variants.

**Multi-Track Parallel Exploration**: Two or more Partner-led teams work the same design question independently using different methodologies, then merge findings through Partner-level correspondences. Teams are unaware of each other during exploration — they focus on developing an optimal solution within their track.

- **Track setup**: Each Partner reads the same source materials and design context, then orchestrates Associates using a different methodology (e.g., Track A uses `/sub-correspondences`, Track B uses `/deep-reasoning`). Different methodology, same problem, same inputs.
- **Independence**: Associates must NOT know about the parallel track. No cross-contamination during exploration. Each track develops its strongest proposal independently.
- **Merge phase**: After both tracks produce consolidated reports, Principal orchestrates Partners to read each other's reports and correspond. Partners may persist their Associate sessions for consultation during the merge. The merge produces a joint synthesis.
- **When to use**: Complex questions with genuine uncertainty where multiple plausible approaches exist and the best path isn't determinable from first principles alone. The token investment is substantial — reserve for high-stakes decisions where the cost of choosing wrong exceeds the cost of parallel exploration (e.g., system architecture, case strategy, modeling disease etiology, policy framework design).
- **What it validates**: Independent convergence confirms the design is robust (not path-dependent on methodology). Divergence identifies genuine trade-offs requiring synthesis or user judgment.
- **Critical limitation**: Convergence tests methodology-dependence but NOT shared assumptions. If both tracks share an implicit premise, they converge on the same error — and the convergence makes the error look robust. User feedback checkpoints between convergence and finalization are the strongest external check where stakes warrant; agent-only, use a fresh unanchored premise-attacker.
- **Methodology selection**: Deep-reasoning for structural approach selection ("which of N architectures?"). Correspondences for approach refinement ("how should this work in detail?"). A combined workflow — deep-reasoning first to explore/eliminate, then correspondences to refine the survivor — sequences both strengths.

---

## Iteration & Convergence

### Pass-by-Pass

Complex work rarely completes in one pass. Each pass accumulates knowledge and focuses based on prior findings. Don't plan all passes upfront — let findings guide subsequent passes.

### Convergence Signals — When to Stop

- **Diminishing returns**: Each pass adds less than the previous
- **Consensus**: Multiple perspectives agree
- **Coverage**: All identified issues explored
- **Quality threshold**: Output meets the standard the objective warrants. A miss against a target or estimate set in advance is evidence about the candidate and about the target or estimate; it does not by itself settle the need. Required checks and authorizations must be satisfied, and binding limits observed, for the action they govern
- **User checkpoint**: Decision requires user input
- **Cross-track convergence**: Independent teams using different methodologies reach the same conclusion — strongest available agent-only validation. BUT: check for shared premises before treating as settled. User checkpoint recommended where stakes warrant.

### When a Workflow Halts on Its Own Limit

When a workflow stops by tripping a governing limit — an iteration budget, cost ceiling, or a failed *required* convergence condition — and not when an ordinary convergence signal above is satisfied, it has produced an *outcome*, and FRP 14.5 applies before options are packaged. Lead the halt report with the premise layer: name the requirement(s) the failed or expensive machinery was serving; state how each earned its scope (user-decided as made? agent-formalized beyond the decision? inferred and never gated?); name the observation that would test the doubtful one — operational (route it to its holder, often the user: operational frequency, actual caller behavior, and priorities live outside the artifacts agents read) or structural (what does the substrate already guarantee? — it may sit in evidence already traced and unused). A genuinely settled decision stays fenced: the audit asks whether the machinery extends *beyond* it, never whether it should be re-made. When successive repairs keep failing inside the same subsystem — each pass fixing the last defect and minting the next — escalate the audit one layer: the question is no longer which premise the machinery serves but which frame makes the machinery necessary at all (the charter's **Calibrate the whole workflow**: reassess the frame before hardening it again); a requirement can be *legitimately derived inside a frame nobody ordered*. Options-within-the-frame come after that audit, not instead of it: "three ways to keep building this" is not an answer to "should this exist?" Evidence: in one ACF change proposal, successive cycles concentrated their unresolved findings in machinery for an agent-formalized scope no one decided; a second arc the same day refined rules inside a reconciliation frame the substrate's own semantics dissolved. The premise question was one sentence away.

### When to Escalate to User

**Design for agent-only completion; user-involvement improves, rarely blocks.** Architect workflows to be functional agent-only, improved with user-involvement. Reserve *blocking* on user input for safety, irreversibility, user-only information, or high-stakes premise/framing decisions where agent-only completion would materially degrade the outcome — agents should seek excellence. A user checkpoint is a discretionary, high-value quality lever, scaled to stakes; otherwise complete agent-only with the best available verification.

| Escalate | Don't Escalate |
|----------|----------------|
| Decisions needing information agents lack | Routine subagent coordination |
| Choices depending on user preferences | Standard verification cycles |
| Premise/framing finalization where stakes are high or the decision is hard to reverse (agent review tests path-dependence, not the positional blindness all in-flow agents share) | Low-stakes or reversible premise/framing calls (proceed agent-only; a fresh, unanchored premise-check suffices) |
| Genuine disagreement persisting after resolution attempts | Iteration that's making progress |
| External actions agents can't perform | Complexity that's handleable |

---

## Verification Architecture

Three verification modes address different points in a workflow (see acf-system.md §Verification and Critical Evaluation for the governing principle):

### Integration Verification

When a subagent returns findings or recommendations, corroborate before integrating:

- **Check claims against sources**: Re-read the referenced material. Does the finding hold? Did the subagent misread, over-interpret, or miss context?
- **Test against broader context**: The subagent worked with the context you provided — they may lack the full picture. Does the recommendation hold given what you know that they didn't?
- **Evaluate substance independently of presentation**: The natural tendency is to scrutinize less when output is well-structured and confident. Quality of form doesn't guarantee quality of content.
- **Distinguish categories**: Actual defects vs. design choices the subagent lacked context for vs. genuine improvements vs. subjective preferences.

**More warranted**: Direction-changing findings, multi-surface recommendations, novel claims, results feeding into working-model or further delegation. **Less warranted**: Simple confirmations, mechanical outputs, results verifiable by inspection.

### Self-Verification

Before considering work complete or returning results, step back and re-examine:

- **Switch perspective**: Read your output as if reviewing someone else's work
- **Check assumptions**: What did you take as given? Is it actually established?
- **Test completeness**: Did you address all aspects, or did complexity narrow scope without noting what was dropped?
- **Verify against sources**: Do your claims accurately reflect what source materials say?
- **Treat it as a completion gate for substantive deliverables**: verify *before* (a) reporting complete, (b) handoff/delegation, (c) committing, and (d) optimizing away the construction context (verify before compacting/pruning it — you cannot verify against context you no longer hold). Scale to stakes — a gate on work products, not a tax on every action.

Especially valuable for deliverables acted on directly (reports, file modifications, recommendations) and findings an orchestrator will integrate into broader decisions. If self-verification reveals issues, fix and re-check — iterate until quality meets the situation's demands.

### The External Audit Loop

Associates in audit mode operate with high recall, variable precision — they flag broadly. The evaluating agent (typically Principal) checks each finding against the actual work, project context, and design intent to distinguish actual defects from design choices, subjective preferences, or issues where Associates lacked context. When uncertain, verify against source materials before acting.

**Converged drafts warrant fresh review.** A draft a multi-agent panel *converged* on is a high-value audit target, not a finished one — convergence can mask shared-assumption errors the panel cannot see from inside (the same failure mode noted for multi-track convergence). A fresh, heterogeneous review by agents who did not produce the draft catches what convergence hid; merit-adjudicate their findings against the bar rather than adopting wholesale. This extends beyond *panel* convergence — a *Principal-approved* draft is also a high-value external-check target. The lead shares the same positional blindness as the panel (see *The Audit Stance*). Where stakes warrant — high-impact or hard-to-reverse premise/framing decisions — the user is the strongest external eye; agent-only, use a fresh unanchored premise-attacker. The workflow completes agent-only; the user checkpoint *improves* it where stakes justify (see When to Escalate to User → *Design for agent-only completion*).

**The audit stance (deliberately adoptable).** Effective review judges an artifact's *fidelity* to what lies outside it — its purpose, the real system it describes, its consumer's actual situation, the standard it's held to — not its internal *coherence* (does it read well), which is the cheap default that lets a fluent artifact's defects stay invisible from inside (coherence is necessary, not the enemy — *add* fidelity-checking, don't abandon it). Adopt four faculties: **positional** (judge from outside the flow — read your work as a stranger's, against the artifact not your intent; a fresh actor gets this free, an in-flow actor adopts it deliberately), **teleological** (re-anchor to purpose/standard — what is this for, can its consumer use it, is each part needed), **epistemic** (check against ground truth — system/code/sources/consumer's real situation), **dispositional** (verify rather than accept; fluency ≠ correctness). This is the stance behind Integration, Self, and External verification — apply across all three. ACF already applies it in design review (`/design-grounding`, `/spec-assessment`); here it generalizes to all verification.

### Audit Tiers

Two tiers addressing different failure modes:

**Validation gate** — Quick, parallel. Multiple agents each assigned a different verification lens. Catches structural and consistency errors. Run in parallel to prevent anchoring bias.

**Intelligent audit** — Deep, deliberate. Partner or equivalent compares output against external ground truth. Evaluates whether deviations are improvements, design choices, or errors.

**The gate is a quality floor; the audit evaluates the ceiling.** Use both after major rewrites, compaction sessions, or when stakes of undetected error are high.

### Agent Selection by Audit Complexity

| Scope | Agents | When |
|-------|--------|------|
| **Standard** | Two models from different families | Most audit/validation work |
| **Complex / Critical** | Add two independent model families where available | Critical components, complex integrations, first comprehensive pass on high-stakes work |

Broader coverage for the first comprehensive pass on critical work. Subsequent passes can narrow if the first pass found only minor issues. Over-auditing standard work wastes tokens without proportional quality gain.

### Cross-Model Verification and Re-Audit

**Cross-model verification** catches systematic blind spots. Avoid having the same model verify its own work. The complexity tiers above embody this — more models means more independent perspectives on higher-stakes work.

**Re-audit when**: Fixes were substantial enough to introduce new issues, original audit found systemic patterns, or stakes demand confirmation. **Skip re-audit when**: Fixes were mechanical/isolated and original findings were surface-level.

---

## Cross-Session Continuity

Complex tasks often span multiple Principal sessions. Three mechanisms maintain coherence:

- **Handoff documents**: Capture orchestration context — file manifests, confirmed decisions, pitfall warnings, sequencing. Update when decisions are made, not later.
- **Relay files**: Persistent subagent output written to files. Future agents read without regeneration. Load `/sub-relay-files` for schema.
- **Persistent state**: The project's state system captures decisions and working-model evolution. State captures *what was decided*; handoffs capture *what to do next and how*.
- **Async in-flight work**: When async work crosses a compaction or session boundary, carry in active state or a handoff what **In-flight work** (under Mixed-Mode Parallelism) names; use **Continuation and recovery** under Delegation Essentials for Task-session continuation and missing-return decisions.

**Fresh sessions as quality tool**: Creating in one session, verifying in another avoids accumulated biases and compaction artifacts.

---

## Common Failures

| Pattern | Symptom | Remedy |
|---------|---------|--------|
| Over-delegation | Principal becomes mere router | Keep the synthesis that spans what you delegated |
| Under-delegation | Principal drowns in detail | Push heavy lifting to Partner/Assistants; a Partner can also hold a whole stream and settle the decisions you give it |
| Parallel chaos | Conflicting, inconsistent outputs | Add coordination points; reduce parallelism |
| Iteration without progress | Cycles don't improve output | Define clearer convergence criteria |
| Verification theater | Checking without catching | Use cross-model verification |
| Under-empowered delegation | Vague tasks, generic returns | Share strategic context; empower through knowledge |
| Delegating with stale state | Subagent operates on outdated context | Retrieve current state, persist warranted advances through the project's state system, and reinforce task-critical context |
| Planning for Self | Subagent designs workflow within its own permission constraints, not the executor's | Explicitly state whose authority the plan executes under |
| Locally defensible overgrowth | Each addition has a rationale, but aggregate workflow risk or cost outruns the assurance added | Reassess the frame and architecture; retain safeguards justified by the bounded claim and plausible blast radius |
| Join-barrier parallelism | A short actionable return is hidden behind the slowest blocking call | Use mixed-mode selective await when dependencies and gates permit |
| Orphaned async work | In-flight task is forgotten across compaction, handoff, or session close | Carry across the boundary what **In-flight work** names, and account for each outstanding result before closing |
| Integrating past an unmet gate | Caller treats async as "optional" and finalizes before a required result | Name the collection gate at launch; do not cross it until result or explicit failure disposition |
| Delegating a malformed frame | Architecture, design, or CP work is delegated before the working-model has matured; the immature frame's error propagates into the delegated scope, and review hardens the wrong frame rather than correcting it | Establish and externalize problem, boundary/general-applicability, and success workflow before delegating; treat an incident as evidence, not automatic scope |
| Options-inside-the-frame at a workflow-limit halt | Halt report offers ways to continue; never asks which premise the machinery served or who ordered it | Premise audit before options — name the requirements served and how each earned its scope; route the doubtful one (see *When a Workflow Halts on Its Own Limit*) |

**Recovery**: Pause → diagnose which pattern → adjust → narrow scope if needed → seek user input for major failures.

---

## Summary

Construct workflows from problem structure. Delegate with purpose and appropriate context. Iterate with intent. Verify with cross-model rigor. Maintain continuity across sessions. The workflow emerges from understanding the task — not from following a template.

For deep orchestration frameworks, worked examples, and the full art of orchestration: `/meta-acf-workflows`.
