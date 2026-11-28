---
name: deep-reasoning
description: "Parallel multi-agent exploration, cross-verification, and iterative refinement across 2–4 agents for complex analytical problems. Load when the user asks to “think deeply about” or “explore multiple approaches,” or when a problem benefits from exploring multiple solution paths or complementary aspects and cross-checking them—proofs, architecture, strategy, multifactor decisions, or intractable debugging. Load BEFORE delegating such work. Complements `/deep-research`: analytical depth versus research breadth."
---

# Deep Reasoning: Multi-Agent Parallel Exploration & Verification

## Purpose

Orchestrate multiple agents to reason through complex problems — parallel hypothesis exploration, cross-verification, and iterative refinement. Multiple agents explore different approaches simultaneously, verify each other's work, and converge on the strongest solution. Gains come from diversity (catching blind spots), verification (catching errors), and principled synthesis (combining strengths).

**What this does NOT do**: Replicate model-level RL-trained thinking or infrastructure-level compute scaling. This skill improves reasoning through diversity and verification — complementary to, not a substitute for, strong base model reasoning.

**Core insight**: A single model will miss alternatives, fail to catch its own errors, and converge prematurely. Multi-agent gains depend on task structure, approach diversity, and verifier quality — the quick test below helps determine when this investment is justified.

**Prerequisites**: Load `/sub-relay-files` before creating relay files. Load `/sub-correspondences`, if installed, when agents will debate disputed conclusions; without it, have them answer each other's positions in relay files.

---

## When to Use

**Good candidates**: Multi-approach problems (multiple valid strategies exist), high-stakes analysis, verification-critical reasoning (errors propagate), persistent difficulty (initial attempts unsatisfying), multi-factor decisions.

**Poor candidates**: Simple/well-structured problems, information retrieval (use `/deep-research`), time-sensitive responses, subjective/creative tasks, known-method problems.

**Quick test**: "Would exploring 3-4 different approaches and cross-checking them produce a meaningfully better answer than my best single attempt?" If yes → deep reasoning.

### Scale Selection

| Factor | Light | Standard | Heavy |
|--------|-------|----------|-------|
| Distinct approaches | 2 | 3-4 | 4+ with fundamentally different assumptions |
| Decision stakes | Moderate | High | Very high or irreversible |
| Problem complexity | Clear structure, uncertain answer | Multi-factor, some ambiguity | Novel, high uncertainty, many unknowns |
| Time available | Constrained | Flexible | Invest for quality |
| Prior attempts | None needed | Initial attempt unsatisfying | Multiple attempts failed |

**Dynamic alternative**: Start Light, assess difficulty signals (uncertainty, conflicting evidence, structural complexity), and escalate to Standard/Heavy only if warranted. Applying heavy compute to simple problems can degrade quality.

---

## Architecture

```
Principal (Orchestrator)
    ├── Phase 1: DECOMPOSE — Break problem into structure
    ├── Phase 2: EXPLORE — Parallel hypothesis exploration (2-4 agents)
    ├── Phase 3: VERIFY — Cross-verification between agents
    ├── Phase 4: SYNTHESIZE — Principal integrates best elements
    └── Phase 5: VALIDATE — Final quality gate
```

**Phases are logical structure, not rigid sequence.** Light-scale may collapse Phases 2-3; skilled orchestrators reorder, merge, or skip based on problem structure.

---

## Phase 1: DECOMPOSE

**Actor**: Principal (or Partner for complex decomposition)

Before launching exploration, establish:

| Element | Description |
|---------|-------------|
| **Problem statement** | Precise formulation of what to solve |
| **Approach variants** | 2-4 genuinely different approaches — not surface variations. Diversity dimensions: different methods (analytic vs. empirical, top-down vs. bottom-up), different assumptions (optimistic vs. conservative), different frameworks (theoretical lenses, analogies, reference classes), different decompositions (factoring along different axes) |
| **Evaluation criteria** | How to judge which approach produces the best result |
| **Shared constraints** | Constraints all approaches must satisfy |
| **Independence check** | Confirm approaches are genuinely different |

**Two decomposition strategies**:
- **Approach decomposition**: Agents explore different solutions to the SAME problem (e.g., "argue for event sourcing" vs. "argue for CRUD"). Use when the problem is "what to choose."
- **Problem decomposition**: Agents investigate different ASPECTS of the problem (e.g., "audit requirements," "query patterns," "team capability"). Use when the problem is "how to evaluate." Some problems benefit from both.

If you cannot identify 2+ genuinely different approaches, the problem may not benefit from deep reasoning.

---

## Phase 2: EXPLORE

**Actors**: 2-4 agents in parallel (Partner, Associates)

Launch parallel exploration with each agent assigned a distinct approach. By default, agents explore independently — not knowing what others are exploring prevents anchoring bias. Sharing partial results is the orchestrator's judgment call.

### Agent Selection

**Design perspectives first, then select agents.** What analytical lenses does this problem need? (e.g., mechanism-first, adversarial, cost-minimizing, implementation-realist) The table maps common perspectives to agents — the perspective drives selection.

| Approach Type | Best Agent | Why |
|---------------|-----------|-----|
| Primary/most-promising | **Partner** | Partner-tier reasoning |
| Alternative analytical | **Associate**, a strong reasoning profile | Strong reasoning, different context |
| Contrarian/stress-test | **Associate-Fresh** | No anchoring to prior context |
| Cross-model perspective | **Associate** on a model family the other approaches do not use | Different architecture catches different blind spots |

Cross-model diversity is structurally essential — different model families have different inductive biases; same-family instances for both exploration and verification risk shared blind spots going undetected.

### Exploration Prompt Guide

Structural guide, not a rigid template — adapt to your problem. For non-trivial prompts, load `/prompt-engineer`.

```
[Problem statement — precise, self-contained]
Explore using [specific approach/method/framework].
Constraints: [shared constraints]

Produce:
1. Your solution/analysis using this approach
2. Confidence assessment and weakest points (Confidence: High/Medium/Low — basis)
3. Key assumptions and their vulnerability
4. Self-challenge: try to break your own approach. Document the strongest counter-argument.
5. What would change your conclusion?

Write analysis to: [relay-file path]
Return a summary via A2A.
```

Relay files are structurally necessary — cross-verification requires agents to read each other's complete output, which is only possible through persistent files, not A2A returns.

### Execution Notes

- Launch all agents in same turn (parallel Task calls)
- Use relay-file output in a session subdirectory (`Artifacts_Agents/relay-files/deep-reasoning-[topic]/`)
- Capture session_ids if iterative refinement is anticipated
- **Watch for**: Premature convergence (same answer = correct, or approaches weren't different?), radical divergence (assumptions matter more than method), partial success (synthesis opportunity)

---

## Phase 3: VERIFY

**Actors**: Cross-assignment of verification duties

Each solution is verified by a different agent. Cross-verification is structurally superior to self-verification — self-reflection produces confirmation bias; independent agents introduce genuinely new reasoning paths (MAR, 2025).

### Verification Strategies

- **Round-robin** (default): A verifies B, B verifies C, C verifies A
- **Targeted** (one approach dominates): 2 verifiers on strongest candidate
- **Adversarial** (high-stakes): Verifiers actively try to break solutions — counterexamples, edge cases, hidden assumptions
- **Mechanical first** (verifiable problems): Run the code, check the math, verify the data — *before* prose critique
- **Process verification** (multi-step problems): Check the reasoning chain step-by-step, not just the final conclusion — catches errors at the step where they occur
- **Intervention-based** (high-stakes): Actively perturb assumptions — "What if constraint X were relaxed? Does the conclusion still hold?" Produces evidence about robustness, not just opinions about quality

**Verification discipline**: Frame as adversarial by default — "Your job is to find flaws, not confirm quality." A zero-issue verification deserves more suspicion than one finding several. Verification degrades quality when agents share correlated biases, rounds continue without stopping criteria, or diversity is absent — mitigate with cross-model diversity and convergence signals.

### Verification Prompt

```
Review this solution to [problem statement]: [relay-file path]

Evaluate against Phase 1 evaluation criteria AND general reasoning quality:
logical validity, assumption audit, edge cases, completeness,
robustness to assumption changes.

Rate: Strong / Adequate / Weak / Flawed
Identify the single biggest vulnerability.
```

### Handling Results

| Outcome | Action |
|---------|--------|
| All Strong | Proceed to synthesis — strong consensus |
| One Strong, others Weak | Examine why — genuinely better, or verifiers missed something? |
| All Adequate, different weaknesses | Synthesis opportunity — combine strengths |
| Fundamental flaw found | Backtrack; check if flaw affects other approaches |
| Verifiers disagree | The disagreement is information — investigate what drives it |
| All approaches share the same flaw | Likely a shared assumption, not approach-specific. Identify the common assumption, test it explicitly, consider a new approach relaxing that assumption |

**Convergence warning**: If all exploration agents reach similar conclusions, this is either a strong correctness signal OR a sign the approaches weren't genuinely different (especially if agents are from the same model family). Investigate before treating convergence as confirmation.

---

## Phase 4: SYNTHESIZE

**Actor**: Principal (not delegatable — this is the orchestrator's core contribution)

Read all exploration results and verification assessments. Construct the strongest answer:

**Context management**: For Standard scale, read relay files sequentially, distilling key points from each before loading the next. For Heavy scale, delegate initial extraction to Partner — provide relay-file paths and evaluation criteria, have Partner produce a compressed brief. This is delegation of extraction, not judgment; Principal retains synthesis authority.

1. **Map convergence/divergence** — Where do approaches agree? Disagree? Why?
2. **Evaluate by criteria** — Apply Phase 1 success criteria
3. **Construct best answer** — One dominates (adopt with refinements), complementary strengths (combine), or comparison reveals new insight
4. **Document reasoning** — Why this synthesis is stronger than any individual approach

**Anti-patterns**: Averaging (take strongest elements, not the mean), recency bias (read all before judging), verification authority (verifiers can be wrong too), ignoring minority positions (one dissent may be correct if others share a flawed assumption).

---

## Phase 5: VALIDATE

**Actor**: One agent (preferably cross-model from explorers)

Final quality gate. This agent sees only the synthesis — not exploration history — and evaluates it standalone against the original problem statement. Checks: fully addresses problem, internally consistent, conclusions supported, no obvious gaps.

**After validation**: Pass → deliver. Minor issues → Principal fixes. Significant issues → loop to Phase 2 with refined approaches. Fundamental problem → re-examine decomposition.

### Convergence Signals

Stop iterating when:
- **Cross-approach agreement**: Multiple approaches converge on the same core answer via genuinely different paths
- **Verification consensus**: Verifiers rate solutions Strong/Adequate without fundamental objections
- **Diminishing refinement**: Each iteration produces marginal rather than substantive improvement
- **Problem stability**: The decomposition still holds — no new factors have emerged

Escalate (don't iterate) when:
- Agent disagreement persists after verification → investigate whether it reflects genuine problem ambiguity
- Uncertainty is not decreasing across rounds → the problem likely needs reformulation or additional information

### Iteration Protocol

When iteration is needed:
1. **Reuse exploration agents** via persistent sessions (capture session_ids during Phase 2)
2. **Provide refinement context**: What was strong, where verification found weaknesses, what synthesis revealed
3. **Adjust approach definitions**: Narrow overly broad approaches, redirect approaches that missed the mark
4. **Preserve contrarian diversity**: If iterations converge quickly, maintain at least one genuinely dissenting path
5. **Feedback specificity matters**: "Improve this" produces diminishing returns after 1-2 rounds. Specific, actionable feedback sustains quality improvement for 3-4 rounds

---

## Scaling Guide

| Tier | Agents | Process |
|------|--------|---------|
| **Light** | 2 | Two parallel explorers, each verifies the other, Principal synthesizes |
| **Standard** | 3-4 | Full five-phase process as described above |
| **Heavy** | 4+ | See below |

**Heavy mode**: 4+ agents with maximally diverse approaches. Mid-point checkpoint: Principal reads intermediates, prunes weak branches, deepens promising ones, preserves at least one contrarian. Coordination rounds: parallel explore → share compressed findings → second exploration round. Use `/sub-correspondences`, if installed (otherwise relay files), for agents to debate contested points — structured debate is empirically the strongest disagreement-resolution mechanism.

For Standard/Heavy workflows, provide brief progress updates to the user between phases.

---

## Common Failure Modes and Recovery

| Failure | Recovery |
|---------|----------|
| Agent returns low-quality output | Prompt context first — most quality issues trace to insufficient input. Re-task with improved prompt before substituting agent |
| Agent returns nothing | Re-task via persistent session; if that fails, launch new agent with same brief |
| Context bloated from relay-file reading | Distill loaded content before loading more; delegate extraction to Partner |
| All approaches converge prematurely | Assess whether genuine (strong signal) or artificial (approaches not genuinely different). If artificial: add contrarian approach with different assumptions |
| Decomposition was wrong | Return to Phase 1 with what you now know. Document why the original decomposition failed |

Don't let one agent's failure block the entire workflow — proceed with available results and note the gap.

---

## Integration with ACF

| Capability | Use |
|------------|-----|
| **Persistent sessions** | Continue agents for iterative refinement |
| **Relay files** | Store exploration results and verifications |
| **Correspondences** | Agent debate for disputed conclusions (Heavy) |
| **Cross-model verification** | Different architectures catch different blind spots |
| **Associate-Fresh** | Unanchored exploration — no project context bias |

---

## Combining with Deep Research

When chaining with Deep Research, see the integration protocol in `/deep-research` "Combining with Deep Reasoning." Key points: hand off Phase 3 synthesis (not polished report), use fresh agents to avoid research-phase anchoring, plan for re-entry (often iterative, not linear).

---

## Worked Example: Architecture Decision

**Problem**: "Event sourcing or CRUD for the audit trail subsystem?"

**Decompose**: 3 approaches — (1) argue for event sourcing, (2) argue for CRUD, (3) evaluate hybrid. Criteria: audit completeness, implementation complexity, operational overhead, team fit.

**Explore**: Three agents each build the strongest case for their approach via relay files.

**Verify**: Round-robin. Each advocate reviews the opposing case.

**Synthesize**: Principal discovers event sourcing advocate identified audit completeness requirements CRUD underweighted, but CRUD advocate identified operational costs event sourcing minimized. Hybrid captured the right balance but was vague on implementation. Result: event sourcing for audit-critical paths, CRUD for non-audit operations, with clear boundary.

**Validate**: An Associate on another model family confirms coverage, flags one edge case. Principal fixes.
