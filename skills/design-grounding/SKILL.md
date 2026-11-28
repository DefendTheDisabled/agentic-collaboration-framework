---
name: design-grounding
description: "Foundational reasoning and review for complex system design. Load BEFORE delegating or deciding complex system design, architectural choices, or integration-dependent systems; also load when reviewing a design for architectural fitness, evaluating a reference system for patterns, suspecting a design optimizes within wrong assumptions, or deciding whether a promised property — delivery, ordering, consistency, exclusivity — is actually owed. Covers ontological grounding, dependency architecture, reference-class discipline, assumption auditing, and frame-level review. Catches foundational errors detail-level review misses."
---

# Design Grounding: Foundational Reasoning for Complex System Design

This meta-skill ensures the design space is correctly defined before detailed design fills it. It teaches agents to reason about what a system must BE — its architectural identity, controlling dependencies, and foundational assumptions — before reasoning about what it DOES.

**What it IS:** Reasoning frameworks for architectural identity, reference class validation, assumption auditing, and frame-level review. Detection mechanisms for cascade failures from unquestioned foundational decisions.

**What it is NOT:** A replacement for `/spec-dev` (specification methodology), `/sub-acf-workflows` (orchestration), or `/prompt-engineer` (prompt construction). Those skills cover HOW to work; this covers WHAT to reason about when foundational decisions constrain the design space.

Derived from analysis of a multi-session R&D project where an inherited architecture assumption propagated unquestioned through 5 review cycles. See `references/source-case.md` for evidence.

---

## Core Principles

### 1. Ontological Grounding

Before designing what a system DOES, determine what it must BE.

A system's architectural identity — deployment model, integration layer, coupling level, and operational physics — is determined by its integration requirements, controlling dependencies, and user design intent. Not by reference systems, convention, or research momentum. Every architectural choice is a trade-off: you buy a capability by paying with a constraint. Document what is being sacrificed, and verify that sacrificed capabilities are not required by the design intent.

**System typology:** Evaluate the system against concrete architectural classes:
- **Standalone Service** — network-isolated, reactive (called upon), own lifecycle
- **Daemon** — background process, proactive (can initiate), coupled lifecycle
- **Sidecar** — coupled lifecycle, network proxy, separate process
- **Plugin** — shares host memory space, deep host access, host-managed lifecycle
- **Library** — compiled into host, no separate lifecycle, tightest coupling

Map requirements to these topologies. The wrong class isn't just a label error — it determines the system's operational physics: Can it initiate actions (proactive) or only respond (reactive)? Can it observe its host environment, or is it blind until invoked? Does its lifecycle match the host's? A component that must monitor sessions cannot sit behind a process boundary that only permits reactive requests.

**How to apply:**
- Ask: "What must this system be, architecturally, to serve its integration requirements?"
- Match requirements to the system typology above. If the system must observe host events → it needs in-process or privileged hook access (Plugin/Library). If it must serve arbitrary external clients → it needs a protocol boundary (Service).
- Distinguish user GOALS (what the system should achieve — controlling constraint) from user ARCHITECTURAL DIRECTIVES (how the user thinks it should be built — hypothesis to validate). Goals control; directives are subject to the Ontological Checkpoint.
- Include integration architecture as a first-class evaluation dimension alongside storage, search, and processing.
- When evidence reveals the chosen architectural class cannot support required capabilities, change the class. Do not add adaptation layers that replicate a different class while preserving the wrong label.

**Applicability beyond integration:** This principle applies whenever the system's fundamental nature is a decision point. Wrong abstraction level (framework when you need a library), wrong decomposition (microservices when a monolith suffices), wrong data paradigm (document store when you need relational) — all are ontological failures where the system's identity was not derived from its actual requirements. For standalone systems without integration dependencies, ground ontology in: trust boundaries, latency/offline requirements, data gravity, deployment environment, and operational constraints.

**Detection:** "Was the deployment model explicitly decided with rationale tied to our requirements, or did it default from reference systems?"

### 2. Dependency Architecture

Some dependencies constrain what a system CAN be, not just what it SHOULD do. These controlling dependencies define the design space before component design begins.

**The three-type taxonomy:**
- **Functional dependencies**: System A needs data from B → shapes interfaces
- **Architectural dependencies**: System A must integrate at the same layer as B → shapes deployment model
- **Philosophical dependencies**: System A must be coherent with B's design principles → shapes design philosophy

Architectural dependencies are the most frequently missed. They constrain the system's class, not just its behavior. Some dependencies are lightweight (can be adapted around); others are gravitational — they warp the entire design. Assess: "If this dependency changed its interface, how much of our design requires change?"

**How to apply:**
- Before design begins, map dependencies and classify by type
- Add **Operational/Lifecycle dependencies**: System A must exist before B starts, or A must continuously observe B → shapes control flow and boundary permeability
- For architectural dependencies: derive what they require the system to BE
- Use the controlling dependency test: "If this dependency were removed, would the architectural class change?" If yes → controlling.

**Detection:** "Have we identified which dependencies constrain what the system CAN be, not just what it should do?"

### 3. Reference Class Discipline

When drawing design insights from reference systems, verify the reference class. "Most systems do X" is only relevant if those systems solve the same class of problem under similar architectural constraints.

**The mechanism/architecture distinction:**
- **Mechanisms** (scoring algorithms, schema designs, search pipelines) transfer across architectural classes
- **Architecture** (deployment model, integration layer, protocol choices) does NOT transfer without explicit validation of matching integration context

When adopting components from a reference system, verify the integration architecture supports the paradigm those components serve — not just the math. Algorithms without their architectural prerequisites are incoherent.

**How to apply:**
- Before counting: classify reference systems by architectural class, deployment model, and integration context
- Treat "N% of systems do X" as observation, not validation. Validation requires context matching.
- Before producing synthesis or recommendations, re-ground in user design intent. After extensive research, original intent can be lost under the weight of reference data.

**Detection:** "Are the systems we're learning from solving the same class of problem in the same integration context?"

### 4. Assumption Vigilance

The most dangerous assumptions enter as "validated findings." They masquerade as settled decisions and propagate through all work without question.

**The assumption classification framework:**
- **Validated decisions**: Explicitly decided with rationale tied to requirements, alternatives considered, trade-offs acknowledged
- **Inherited assumptions**: Adopted from reference systems without independent validation for our context
- **Implicit defaults**: Never even considered as a decision — the most dangerous category because they're invisible

Foundational decisions should be marked with epistemic status. A "working architectural assumption, pending validation" is held differently than a "validated architectural decision." Define criteria for when the former becomes the latter.

**How to apply:**
- At decision gates, classify each foundational aspect using the framework above
- For inherited assumptions: verify reference class validity (P3) and re-ground in requirements
- For implicit defaults: surface as explicit decision points, evaluate alternatives
- To find implicit defaults, scan these domains: **Deployment** (where does it live?), **State** (who owns the source of truth?), **Compute** (who pays for processing?), **Network/Boundary** (who initiates the connection?). If you cannot find an explicit decision for each domain, you have uncovered an implicit default.
- When an assumption is discovered, trace its entry point and propagation path
- Test assumptions prospectively, not just retrospectively: "What evidence would prove this assumption wrong? Are we looking for it? Can we build a minimal spike that validates the integration model before committing?"
- If a foundational decision is not recorded with rationale, alternatives considered, and trade-offs acknowledged — it is an assumption, not a decision, regardless of how confidently it's stated.

**Detection:** "For each foundational aspect, was it explicitly decided, adopted from references, or never questioned?"

### 5. Frame-Level Review

Multi-agent review cycles are excellent at finding detail-level issues. They are structurally unable to catch wrong foundational assumptions because they operate WITHIN the frame those assumptions create.

**How to apply:**
- Include at least one review perspective explicitly tasked with challenging foundational assumptions
- Frame the task: "Question whether the fundamental architectural choices serve the design intent. Do NOT evaluate internal consistency — evaluate fitness for purpose."
- The frame-challenging reviewer needs: integration requirements, user design intent, controlling dependencies, reference systems used
- Separate frame-level review from detail-level review — these require opposite cognitive stances (stepping outside vs. stepping inside the design)

**Cognitive forcing function — Premise Negation:** To break frame-lock, explicitly write the opposite of current foundational assumptions ("What if this system is NOT a standalone server?") and trace the implications. This forces you out of the frame more effectively than the negative instruction "don't evaluate internal consistency."

**For solo design work:** The same structural limitation applies. Frame-lock manifests as inability to question your own foundational choices because you're embedded in them. Use external challenge mechanisms: Premise Negation, rubber-ducking the architectural identity, asking a reviewer with no project context, or running the Ontological Checkpoint from a blank slate.

**Detection:** "Has any reviewer been explicitly tasked with challenging the frame, not just validating within it?"

---

## Decision Frameworks

### The Ontological Checkpoint

Apply before design begins, when integrating new research, and when new integration requirements emerge.

1. What must this system BE? (deployment model, integration layer, architectural class)
2. What systems must it integrate with? What are their architectural constraints?
3. What controlling dependencies define the design space?
4. What does the user's design intent require architecturally?
5. Are answers 1-4 consistent? If not, what must change?

6. **Lifecycle trace:** Narrate the system from rest — "The host starts. How does our system wake up? An event occurs in the host. How does our system observe it? Our system needs to mutate host state. How does it cross the boundary?" This guarantees boundary physics are tested against the proposed architecture.
7. Generate 2-3 high-stress operational scenarios from requirements (e.g., "system must inject state within 50ms of session start") and simulate running them through the proposed architecture. If a scenario fails, the architecture is wrong.

**Required output:** An Architectural Identity Statement with: deployment class, integration boundary, 3-5 non-negotiable capabilities derived from requirements, and "if we pick the wrong class, we lose: [capabilities list]."

### The Assumption Audit Gate

Apply after research synthesis, before design documents, before drafting, before review cycles.

1. List the foundational assumptions currently operating in the design
2. Classify each as Validated Decision, Inherited Assumption, or Implicit Default
3. For Inherited Assumptions: verify reference class (P3) and re-ground in requirements
4. For Implicit Defaults: surface as explicit decisions, evaluate alternatives
5. Record the audit — what was validated, questioned, changed

### The Obligation Audit

Apply when a design promises a property will hold. Name the failure the property prevents — where none can be named, there is nothing to audit.

Deliberate choice and clean mechanism-to-goal traceability show a promise is served, never that it is owed.

1. Enumerate each guarantee as a property, not its mechanism, and decompose compound ones: audit "exactly once" as *at-least-once* and *at-most-once* separately; where a guarantee withholds something until a condition holds, separate condition detection, withholding, and what is awaited — detection alone is often the weakest sufficient property. Attach **required** only to the weakest property sufficient to prevent the named failure.

2. Name what fails without it **in the system as it exists today, not in the one proposed** — for a genuinely new capability, today's nearest analogous failure. Then ask: **does that failure exist only because of another choice in this design?** If so, audit the generating choice too, tracing no further back than the capability the design exists to provide — a bound on the regress, not an exemption from the steps below. This step is unreliable performed by the designer; a finding of "all required" owes a named failure for each.

3. Investigate what the base system does about that failure. Only an occurring, visible, accepted failure establishes **observed tolerance** — and where the cost sits with other components, ask whether it is displaced there or correctly located there. Where harm would be silent, apparent non-harm is **unobserved absence**. Classify: **required** if the failure is real, externally consequential, and not tolerated; **elected** if it is tolerated — which is not wrong, but the stronger promise bears a justification the required property does not. Where the evidence settles neither, the classification is **unresolved**: instrument before deciding, rather than defaulting either way.

4. For each retained guarantee, state the authority its mechanism must claim over components it does not control (FM-11), and its own failure mode — including whether it makes harm harder to detect. For what it costs and forecloses, run The Cascade Analysis.

5. Record the classification — each guarantee required, elected, or unresolved, with the failure it names and the authority it claims. Elected guarantees carry their justification into the CP's *Decided, with rationale*.

### The Cascade Analysis

Apply when a foundational decision is being made or questioned.

1. State the decision clearly
2. For each alternative, trace: What does it enable? What does it prevent? What alternatives does it foreclose?
3. Evaluate against controlling dependencies and design intent
4. If an option prevents capabilities the design intent requires, it's wrong regardless of other merits
5. When constraints conflict: the constraint whose violation causes the most irreversible failure takes priority

### The Minimum Derivation

Apply after any reduction, or when a subsystem's justification changes.

A reduction can leave scaffolding that served only what was removed — with plausible rationale, a documented goal, and passing tests. Derive independently what the feature now requires, and diff that against what remains: outward audit finds justifications; inward derivation finds unjustified residue.

A suite that stays green when a mechanism is removed is a warning — either the mechanism was not load-bearing, or its tests assert internal state rather than behavior.

---

## Failure Mode Catalog

Empirically identified from analysis of 236 messages. Not exhaustive — additional modes will emerge through use.

### FM-1: Architecture Identity Defaulting
Adopting an architectural class from reference systems without deriving it from integration requirements.
**Detection:** "Was the deployment model explicitly decided with rationale?"
**Severity:** FUNDAMENTAL — cascades through entire design

### FM-2: Reference Class Error
Drawing architectural conclusions from systems solving a different class of problem.
**Detection:** "Do references share our integration context?"
**Severity:** HIGH — produces confident wrong conclusions

### FM-3: Cascade Failure from Unquestioned Foundation
A foundational decision constraining entire design space, with all subsequent work optimizing within rather than questioning.
**Detection:** "What capabilities does this choice prevent? Are any required?"
**Severity:** FUNDAMENTAL — requires major revision to correct

### FM-4: Review Depth Asymmetry
Detail-level review structurally unable to question foundational assumptions.
**Detection:** "Is any reviewer tasked with challenging the frame?"
**Severity:** HIGH — creates false confidence

### FM-5: Selective Integration
Adopting components without verifying the architecture supports the paradigm they serve. Algorithms without their architectural prerequisites are incoherent.
**Detection:** "Does our architecture support the paradigm this component was designed for?"
**Severity:** HIGH

### FM-6: Implicit Default as Validated Decision
A decision never explicitly made being treated as validated. The most dangerous type because invisible.
**Detection:** "Can I find where this was explicitly decided with rationale?"
**Severity:** CRITICAL

### FM-7: False Validation via Counting
"N% of systems do X" treated as validation when reference systems don't share integration context.
**Detection:** "Are we counting or validating? Counting is observation."
**Severity:** MEDIUM — amplifies FM-1 and FM-2

### FM-8: Design Intent Drift
Research momentum gradually overriding user's stated design intent without explicit acknowledgment.
**Detection:** "Does our design align with user intent? If divergent, was divergence decided?"
**Severity:** MEDIUM — compounds over long research phases

### FM-9: Defend-First Response
When a foundational assumption is questioned, initial response defends rather than evaluates honestly. Default to honest evaluation, not defense.
**Detection:** "Am I evaluating the challenge honestly or defending the existing design?"
**Severity:** MEDIUM — delays correction

### FM-10: Premature Componentization
Designing internal schemas, algorithms, and logic before the system boundary and deployment model are validated. Produces detailed work that must be discarded or heavily revised when the architectural class changes.
**Detection:** "Are we defining database schemas and API interfaces before we know if the system shares memory with its host?"
**Severity:** HIGH — wastes effort and creates sunk-cost resistance to architectural correction

### FM-11: Detection Confers Jurisdiction
Treating the detection of a violation as authority to act on what was detected. Authority over an execution comes from having spawned it or from a mandate to manage it — a supervisor's, an orchestrator's — not from noticing. Absent that, the responses available are to report, degrade, or refuse the component's own operation.
**Detection:** "What gives this component authority over what it acts on — its mandate, or the fact that it noticed?"
**Severity:** CRITICAL — the response can damage more than the violation did.

---

## Patterns Specific to This Skill

For general orchestration patterns (parallel research, differentiated critique, iterative review-revision), see `/sub-acf-workflows` and `/meta-acf-workflows`. The following patterns are specific to design grounding:

### Fresh Perspective for Frame Challenge
Include a reviewer with intentionally no project context (Associate-Fresh in ACF). Catches what domain-absorbed reviewers normalize. In the source case, Fresh was the only reviewer to flag the weakest section.

### Persistent Session for Re-Assessment
When a foundational assumption is challenged, resume the same agent session to push for honest re-evaluation. Builds on prior analysis while correcting direction. The key: push for genuine evaluation, not just continuation.

### User Course Corrections as Quality Signal
When the user redirects the process, treat it as high-value evidence of a methodology gap. In the source case, 5 user interventions were consistently better at identifying structural/philosophical issues than agent reviews.

---

## Quick Reference

Seven detection questions to ask at decision gates:

1. **Ontological:** "Was the deployment model explicitly decided with rationale, or did it default from reference systems?"
2. **Boundary Physics:** "Have we established the system's operational physics — reactive vs proactive, observable vs blind, lifecycle-coupled vs independent?"
3. **Dependencies:** "Have we identified which dependencies constrain what the system CAN be?"
4. **Reference Class:** "Are the systems we're learning from solving the same class of problem in the same context?"
5. **Assumptions:** "For each foundational aspect, was it explicitly decided, adopted from references, or never questioned?"
6. **Frame Review:** "Has any reviewer been tasked with challenging the frame, not just validating within it?"
7. **Obligation:** "For each guarantee this design promises — what fails *today* without it, and does that failure exist only because of another choice I am making?"

If any answer is "no" — that's where to focus.
