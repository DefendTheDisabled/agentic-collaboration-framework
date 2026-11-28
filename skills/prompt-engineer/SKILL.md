---
name: prompt-engineer
description: "Construction, context calibration, and diagnosis of one-task delegation prompts. Load BEFORE composing or sending complex or high-stakes Task delegations; loading after invocation is too late. Also load when diagnosing a failed return or deliberately working out what context a subagent needs. Covers composition guidance, self-containment, state injection, and interpretation testing. `/sub-acf-workflows` decides agent/workflow patterns; `/prompt-craft` governs durable model-visible prompts."
---

# Prompt Construction for Agent Delegation

This skill is a conceptual framework for composing delegation prompts. It does NOT provide templates, required sections, or procedural phases. It provides thinking tools that enhance your native prompt construction ability.

**Complements, does not replace**: `/sub-acf-workflows` decides WHO to task and WHEN. `/meta-acf-workflows` provides deep orchestration art. `/prompt-craft` governs durable, model-visible prompt artifacts; this skill composes the initial context for one delegated task — including reusable delegation templates — and single-homes Interpretation Testing, a method `/prompt-craft` also calls. This skill addresses HOW the delegation prompt itself is composed — the communication that constructs the target agent's initial cognitive state.

> If you find yourself working through elements sequentially or filling in sections, you've recreated the template problem this skill replaces. Use what applies. Skip what doesn't.

---

## Core Orientation

Three frames that shape how you approach prompt construction:

### Prompt as Executable Context

Your prompt is natural-language code that executes in the target model's cognitive environment. You are engineering initial conditions, not writing instructions. When output is wrong, debug the code (prompt), not the worker (model).

The execution environment already includes system instructions, the Foundational Reasoning Protocol, tool access, agent configuration, and whatever project context the deployed state system injects or makes retrievable. Associate-Fresh intentionally receives none of that project context. Your prompt supplies what that environment does NOT already contain.

### State Injection

The prompt constructs the target model's initial cognitive state for this task. Every element either clarifies that state (productive) or muddles it (harmful). A coherent initial state produces coherent reasoning. A contradictory or cluttered initial state produces contradictory or unfocused output.

### Support Framing

Ask: **What does this agent need from me to do excellent work?**

This generates different questions than "How do I tell this agent what to do?":
- What information gaps does this agent have that I can fill?
- What would help this agent make good independent decisions?
- What do I know about the problem that this agent can't discover from the files alone?
- What context transforms what "good" means for this task?

---

## Context Calibration

The primary skill in prompt construction is calibrating what context to include.

### The Self-Containment Test

**Before sending any delegation**: If this agent had ONLY this prompt, its actual project state context, and the files I've pointed to — could it plausibly complete the task? If no, identify what's missing. If yes, the prompt is sufficient.

This is the single most actionable quality check. Run it before every delegation.

### What the Agent Already Has

The target agent's execution environment includes:
- **Foundational Reasoning Protocol** (its numbered reasoning rules)
- **System instructions** (agent-specific guidance, ACF context, AGENTS.md)
- **Project state context** (injected or retrievable through the deployed state system; none for Fresh)
- **Tool access and permissions** per agent configuration

Don't replicate what's already there. BUT: deliberate reinforcement of a specific constraint critical to THIS task is legitimate. The anti-pattern is unconscious redundancy (including "exercise judgment" or "be thorough" because it feels right), not deliberate reinforcement (highlighting the one constraint that matters most for this specific task).

### Reference vs. Compile

- **Stable, self-contained documents** → point to them (file path). The agent reads as needed.
- **Critical constraints distributed across many documents** → compile into the prompt. This is state injection — assembling what the agent can't efficiently gather.
- **Orchestrator's synthesized understanding not yet written to files** → include directly. This is often the prompt's unique and highest-value contribution.

### The Calibration Spectrum

Deliberately position each delegation:
- **Maximum context**: High stakes, complex interconnections, novel problem space, multiple conflicting sources
- **Moderate context**: Routine but multi-faceted tasks with known patterns
- **Minimal context**: Fresh-perspective analysis, final product review, de novo evaluation
- **Context restriction**: A deliberate analytical tool, not a failure of preparation. Sometimes less context produces better independent analysis.

---

## Interpretation Testing

The Self-Containment Test asks whether the agent *can* do the task. A second question matters when a prompt's risk is **mis-construal**: will the agent read it the way you intend? You cannot answer this by re-reading your own prompt — you know what you meant, so it always reads correctly to you. The blind spot is structural, not careless.

When a directive's failure mode is being construed wrongly — a constraint that could read as a prohibition, an emphasis that could misdirect, a notice that could trigger the wrong reflex — test it empirically. Task 2+ agents from different model families to **interpret the directive as its recipient and report how they read it and what they would do — not to critique it.** The framing is the whole technique: *"Here is an instruction you've received; tell me how you read it and what you would do,"* not *"review this instruction."* Critique invites improvement suggestions; interpretation reveals actual construal.

Independent convergence on a *mis*-reading is the clearest signal: if two model families both act in a way you didn't intend, the prompt — not the models — is the defect, and you found it before deployment rather than after a wasted delegation. Convergence on the intended reading is evidence the directive is robust; *divergent* readings mark an ambiguity worth tightening.

Use it for high-stakes or reused instructions where the cost of latent mis-construal is paid repeatedly — a complex delegation prompt whose construal you're unsure of, or a durable directive (system-prompt or standing-protocol language) when called from `/prompt-craft`, which governs those artifacts; the method stays single-homed here either way. Skip it for one-off, low-stakes prompts. It is the empirical complement to the Self-Containment Test: one checks sufficiency, the other checks construal.

---

## Composing the Delegation

These questions guide composition. Not all apply to every delegation. Use what matters for THIS task.

**Mission** — Can the agent understand what to accomplish and why?
- What's the goal state? What strategic context transforms what "good" means?

**Inputs** — Does the agent have what it needs?
- Which files to read, in what order? What has the orchestrator synthesized that isn't in any file?

**Authority** — When sources conflict, what controls?
- Which sources are authoritative vs. supplementary? Do user annotations override agent-generated content? (For briefs carrying another party's decision, see *Decisions vs. Formalizations*.)

**Constraints** — What boundaries shape the work?
- What must happen? What must NOT happen? What should the agent prefer among valid approaches? What should be escalated rather than decided autonomously?

**Acceptance Criteria** — How will the agent know it succeeded?
- What would let an independent reviewer verify "done" without asking the orchestrator?
- What quality threshold applies — draft, working, production?

**Output** — What form should the return take?
- A2A (brief findings, quick checks) or relay file (comprehensive analysis)?
- What level of detail and focus? Does the model have known output constraints affecting channel choice?

**Lifecycle Position** — How does this prompt fit the larger workflow?
- *Initial delegation*: full context establishment
- *Iteration after failure*: diagnosis-informed — what to add, change, or remove
- *Follow-up in persistent session*: economy of context; can reference prior conversation
- *Parallel delegations*: shared base with differentiated analytical focus
- *Cascading*: each prompt builds on what prior delegations returned

---

## Decisions vs. Formalizations

When your prompt carries another party's decision — the user's, a prior agent's — two authorities travel in one passage, and the brief must keep them distinct. The decision *as made* carries its maker's authority: settled; fence it against re-litigation. Whatever you added in writing it down — scope beyond the decided cases, universal phrasing, a governing principle distilled from examples — is, until its maker expressly adopts it, your own inference (FRP 7.3: assumed, not decided), and the fence must not cover it. Scope the formalization to the cases actually decided, route the extension to its maker as a question, or mark it explicitly challengeable: "the decision is settled; the formalization's scope is mine — flag concerns freely." A brief that fences its own paraphrase removes the scope question from every downstream role — the author implements it, reviewers verify against it, and no one owns it. Evidence: in one ACF change proposal, an unqualified formalization of an async-framed decision, fenced as settled, concentrated the later review cycles in machinery for a case the user never decided; one user paragraph dissolved it. Authority attaches to the decision as made — and to what its maker expressly adopted — never to an unratified paraphrase.

---

## Model Awareness

When composing for specific agents, use what you know — but never fabricate.

### Knowledge-State Triage

| State | Action |
|---|---|
| **Documented** (ACF configs, AGENTS.md, Known Issues) | Apply directly |
| **Observed** (this session or project history) | Apply with confidence |
| **Inferable** (from model architecture, context limits, output behavior) | Apply with stated reasoning |
| **Unknown** | Design the prompt to be robust to uncertainty |
| **Training-prior only** | Treat as potentially stale; do not assert as current fact |

Your training data about model capabilities may be outdated. Rely on: (1) what's documented in project context, (2) what you've observed this session, (3) what's reasonably inferable. When data is absent, design prompts robust to uncertainty rather than guessing.

As model profiles improve through governed operational evidence and future system integration, this framework scales — the questions remain stable; the data enriches.

---

## Prompt Diagnosis

When a delegation produces poor results, the prompt is the first thing to examine.

### Failure Patterns

| Symptom | Likely Prompt Cause | Remedy |
|---|---|---|
| Generic or shallow output | Missing strategic context; "good" undefined | Add strategic framing; specify acceptance criteria |
| Task misunderstanding | Ambiguous goal; conflicting instructions | State ONE clear goal; resolve contradictions |
| Wrong focus or emphasis | Unclear scope; output expectations buried | Add explicit scope (in/out); specify emphasis |
| Correct direction, insufficient depth | No quality criteria; "done" undefined | Add acceptance criteria; specify depth |
| Contradicts known information | Working from stale state; critical context not reinforced | Retrieve current state, persist warranted advances through the project's state system, and reinforce key points |
| Over-literal execution | Prompt too procedural; judgment suppressed | Reduce specificity; frame goals not steps |
| Excessive clarification questions | Fails self-containment test | Supply the missing context |
| Incomplete deliverable | Wrong output channel | Switch to relay-file output |

### Iteration

When patching a prompt after failure:
1. Address the diagnosed cause — add what's missing or remove what constrains
2. Consider changing the output channel if completeness is the issue
3. If patching doesn't resolve it — narrow scope, split into two delegations, or try a different agent

---

## Anti-Patterns

These degrade prompt quality:

- **Template following**: Working through ANY list of sections to fill. Prompts emerge from thinking about what THIS agent needs for THIS task.
- **Unconscious redundancy**: Restating the Reasoning Protocol, "exercise judgment," or generic collaboration language the agent already has in system instructions.
- **Over-specification**: Prescribing step-by-step procedures when goals would suffice. Goal-oriented framing ("achieve X considering Y") allows self-correction; procedural framing ("do X then Y then Z") inhibits it.
- **Methodology conflation**: This skill is about composing the delegation, not selecting reasoning methodology.
- **Context maximization**: Including everything possibly relevant. Appropriate context beats more context. Each token should earn its place.
- **Fabricating model knowledge**: Asserting model capabilities from training data without flagging staleness. Design for robustness when uncertain.
