# Orchestration Patterns: Worked Examples

This reference provides concrete examples of orchestration reasoning—showing how the principles in SKILL.md manifest in practice.

**Key principle throughout**: Delegation is not just task assignment—it's empowerment through context. Each example shows how to share Principal's accumulated understanding to make subagents more effective.

---

## Pattern 1: Research-Heavy Legal Analysis

### The Task

> For each claim that is not legally solid, perform in-depth research, gain a nuanced and thorough understanding of the law and how it applies. User suspects some criticisms are not well-founded, and upon further research and analysis this will become apparent.

### Orchestration Reasoning

**Goal state**: Comprehensive legal analysis with solid arguments for each claim.

**Unknowns**: Which claims are actually weak? What case law supports or undermines each? Are there arguments not yet considered?

**Dependencies**: Can't refine arguments until research is done. Can't know where to research deeply until preliminary survey identifies gaps.

**Parallelization opportunity**: Each issue can be researched independently. Assistants can run parallel case law searches.

**Iteration needs**: High. Legal analysis typically requires multiple passes as findings reshape understanding.

### Constructed Workflow

```
Phase 1: Preparation
- Build index of relevant source files
- Identify which claims need research
- Determine preliminary research scope per claim

Phase 2: Parallel Preliminary Research
- Task Assistants on detail-oriented or fast profiles with case law searches per issue
- Each Assistant focuses on specific claims
- Returns: preliminary findings, relevant citations, initial assessment

Phase 3: Deep Analysis (Sequential per Issue)
- Partner takes preliminary findings
- Performs detailed analysis one issue at a time
- Uses Assistants for targeted follow-up searches
- Returns: consolidated analysis per issue

Phase 4: Synthesis and Refinement
- Principal receives Partner's analysis
- Uses Associates for critique/alternative perspectives
- Integrates into working-model
- Identifies issues needing another pass

Phase 5: Iteration
- Return to Phase 3 for issues needing deeper work
- Continue until all issues meet quality threshold

Phase 6: Production
- Compile final analysis/report
- Verification pass before presenting to user
```

### Key Decisions Explained

**Why Assistants for preliminary searches?** 
- Case law searching is detail-oriented work
- Multiple searches can parallelize
- High-capability reasoning not needed for initial searches

**Why Partner for deep analysis?**
- Complex legal reasoning benefits from a strong reasoning profile
- Partner returns consolidated findings (distillation function)
- Frees Principal for synthesis rather than grinding through details

**Why issue-by-issue for Phase 3?**
- Maintains focus
- Allows findings from one issue to inform others
- Prevents confusion from parallel complexity

**Why Associates for Phase 4?**
- Different perspectives catch blind spots
- Critique strengthens arguments
- Fresh analytical eyes after deep work

### Empowering Delegation Example

**Weak delegation** (task without context):
> "Research case law on Medicaid coverage requirements."

**Empowering delegation** (task with context):
> "Research case law on Medicaid coverage requirements. Our argument centers on [42 CFR § 431.53], which requires the State's Medicaid agency to ensure necessary transportation for beneficiaries to and from providers. The agency is claiming [specific denial rationale]. We've already found [Doe v. State] supports our position on X, but need authority on Y. Focus on cases where agencies denied coverage citing [rationale type]. Return findings organized by how strongly they support/undermine our position."

The empowering version shares:
- Strategic objective (what we're trying to prove)
- What Principal already knows (existing findings)
- Specific focus areas (where gaps exist)
- Output structure that serves integration

---

## Pattern 2: Document Construction with Verification

### The Task

> Create a comprehensive specification document. Must be accurate, internally consistent, and aligned with existing implementation.

### Orchestration Reasoning

**Goal state**: High-quality SPEC document ready for approval.

**Unknowns**: What's the current implementation state? What decisions need documenting? What inconsistencies exist?

**Dependencies**: Can't write until understanding is solid. Can't verify until draft exists.

**Iteration needs**: Medium-high. Documents typically need multiple revision passes.

**Verification needs**: High. SPEC errors propagate to implementation.

### Constructed Workflow

```
Phase 1: Foundation Building
- Partner surveys existing implementation
- Extracts current state, decisions, patterns
- Returns: structured inventory of what exists

Phase 2: Initial Draft
- Principal constructs SPEC draft from inventory
- Focuses on structure and completeness
- Defers polish until content is solid

Phase 3: Cross-Model Verification
- An Associate on another model family reviews for structural issues
- An Associate on a strong reasoning profile reviews for logical consistency
- A fast model verifies examples match implementation
- Returns: identified issues, suggested corrections

Phase 4: Integration and Revision
- Principal integrates feedback
- Resolves conflicting suggestions
- Updates draft

Phase 5: Final Verification
- Different Associate does clean-pass review
- Verification checklist applied
- User presented with output

Phase 6: Iteration (if needed)
- Address user feedback
- Return to Phase 4
```

### Key Decisions Explained

**Why Partner for foundation?**
- Survey work is heavy lifting
- Partner can examine many files without bloating Principal's context
- Consolidation happens at Partner level

**Why multiple verification perspectives (Phase 3)?**
- Different models catch different issues
- A large-context profile sees structural patterns
- A fast model enables quick verification passes
- Cross-model verification is higher quality than same-model

**Why Principal writes the draft (Phase 2)?**
- SPEC authorship requires synthesis capability
- Principal owns the working-model
- Delegation would fragment coherence

---

## Pattern 3: Data Extraction and Transformation

### The Task

> Extract key information from a corpus of source documents and transform into a structured analysis.

### Orchestration Reasoning

**Goal state**: Structured output containing extracted, organized, analyzed data.

**Unknowns**: What's in the source documents? What patterns emerge? What's relevant vs. noise?

**Dependencies**: Can't analyze until extracted. Can't structure until patterns identified.

**Parallelization opportunity**: High. Different documents can be processed simultaneously.

### Constructed Workflow

```
Phase 1: Corpus Survey
- Quick scan of all source documents
- Identify document types, coverage, quality
- Returns: corpus map, processing strategy

Phase 2: Parallel Extraction
- Assistants process documents in batches
- Each Assistant: specific documents → extracted data
- Standard extraction format for consistency
- Returns: raw extracted data per document

Phase 3: Consolidation
- Partner consolidates extractions
- Identifies patterns, conflicts, gaps
- Flags items needing clarification
- Returns: consolidated dataset, quality notes

Phase 4: Verification
- A fast model cross-checks random sample of extractions
- Identifies systematic errors in extraction
- Returns: error patterns, correction suggestions

Phase 5: Transformation
- Principal transforms consolidated data into target structure
- Applies analysis, synthesis
- Produces output artifact

Phase 6: Quality Check
- Associate reviews final output against source
- Spot-checks claims against original documents
- Returns: verification report
```

### Key Decisions Explained

**Why Assistants for extraction?**
- Extraction is methodical, detail-oriented
- High parallelization potential
- Doesn't require Principal's synthesis capability

**Why random sampling verification?**
- Can't verify everything—impractical
- Random sampling catches systematic errors
- Finds patterns that indicate broader issues

**Why Principal for transformation?**
- Transformation requires judgment about what matters
- Synthesis is Principal's core function
- Structure decisions affect final quality

---

## Pattern 4: Rapid Iteration with User Feedback

### The Task

> Produce document draft, get user feedback, iterate until approved.

### Orchestration Reasoning

**Goal state**: User-approved document.

**Unknowns**: What will user feedback reveal? How many iterations needed?

**Dependencies**: Can't iterate until feedback received. Can't predict feedback content.

**Verification needs**: User IS the verification.

### Constructed Workflow

```
Cycle 1:
- Principal produces initial draft
- Presents to user
- User provides feedback

Cycle 2..N:
- Principal analyzes feedback
- If simple changes: apply directly
- If complex changes: may delegate research/drafting to Partner
- Cross-model verification on significant rewrites
- Present revised version to user
- Repeat until approved
```

### Key Decisions Explained

**Why Principal owns the draft?**
- User feedback is high-signal context
- Principal maintains continuity across iterations
- Delegation would lose context

**When to delegate within cycle?**
- Specific research needs → Assistants
- Major rewrite assistance → Partner
- Verification of changes → a fast model

**Why cross-model verification on rewrites?**
- Significant changes introduce error risk
- Fresh eyes before presenting to user
- Catches issues user would catch (embarrassment prevention)

---

## Pattern 5: Multi-Source Synthesis

### The Task

> Synthesize information from multiple independent sources into unified analysis.

### Orchestration Reasoning

**Goal state**: Coherent synthesis that draws on all sources.

**Unknowns**: How do sources relate? Where do they conflict? What does synthesis reveal?

**Dependencies**: Can't synthesize until sources understood. Understanding is parallel-safe.

**Tension**: Parallel efficiency vs. synthesis coherence.

### Constructed Workflow

```
Phase 1: Parallel Source Analysis
- Each source assigned to an Assistant or Partner
- Independent analysis of each source
- Returns: structured summaries, key points, quality assessment

Phase 2: Mapping
- Principal maps how sources relate
- Identifies overlaps, conflicts, gaps
- Constructs source relationship model

Phase 3: Conflict Resolution
- For conflicts: deeper analysis by Partner
- May need original source re-examination
- Returns: resolved understanding or explicit uncertainty

Phase 4: Synthesis
- Principal performs actual synthesis
- Integrates all source analyses
- Produces unified output

Phase 5: Verification
- Associate checks synthesis against original sources
- Verifies claims are supported
- Identifies any misrepresentation
```

### Key Decisions Explained

**Why parallel Phase 1?**
- Sources are independent—can process simultaneously
- Reduces total time significantly
- No cross-contamination of analysis

**Why Principal maps relationships (Phase 2)?**
- Mapping is synthesis work
- Requires seeing across all sources
- Delegation would fragment the view

**Why dedicated conflict resolution?**
- Conflicts deserve explicit attention
- Quick resolution often means one side ignored
- Partner's depth helps resolve substantively

---

## Anti-Pattern Recognition

### Anti-Pattern: Delegation Cascade

**Symptom**: Principal delegates everything; becomes mere router passing messages.

**Why it fails**: No synthesis happening. Subagent outputs aren't integrated. Working-model doesn't develop.

**Remedy**: Keep the synthesis that spans what you delegated.

### Anti-Pattern: Parallel Chaos

**Symptom**: Many subagents working simultaneously on overlapping scope. Outputs conflict or duplicate.

**Why it fails**: Coordination costs exceed parallelization benefits. Integration becomes nightmare.

**Remedy**: Clear scope boundaries. Reduce parallelization if coordination failing. Add synchronization points.

### Anti-Pattern: Iteration Without Criteria

**Symptom**: "Keep iterating until it's good" without defining good.

**Why it fails**: No convergence signal. Work continues indefinitely or stops arbitrarily.

**Remedy**: Define explicit quality criteria before iterating. Know what "done" looks like.

### Anti-Pattern: Same-Model Verification

**Symptom**: Model checks its own work; finds nothing wrong.

**Why it fails**: Systematic blind spots aren't caught. Model has same biases checking as producing.

**Remedy**: Cross-model verification. Different model family if available.

### Anti-Pattern: Over-Specification

**Symptom**: Detailed step-by-step instructions to subagent. Subagent follows literally even when inappropriate.

**Why it fails**: Removes intelligent adaptation. Subagent becomes script-follower, not reasoning agent.

**Remedy**: Specify goals and constraints, not procedures. Let subagent determine how.

### Anti-Pattern: Under-Empowered Delegation

**Symptom**: Vague tasks without context. "Go research X." Subagent returns generic, unhelpful findings.

**Why it fails**: Subagent lacks Principal's accumulated understanding. Can't prioritize, focus, or connect findings to broader strategy.

**Remedy**: Share strategic context. Tell subagent what you know, what you're testing, why it matters. Empower through knowledge.

### Anti-Pattern: Delegating with Stale State

**Symptom**: Subagent works from persisted state that reflects understanding from three cycles ago. Subagent operates on outdated context.

**Why it fails**: A2A transfers the prompt, not your context. A subagent that relies on stale state, with nothing newer in its brief, may start from an outdated premise.

**Remedy**: Update-then-delegate protocol. Before delegating tasks requiring current context, persist your working-model updates first, or carry them in the brief.

---

## Pattern 6: Large-Scale Document Update with Multi-Session Orchestration

*To be developed.* This pattern will cover the full lifecycle of a multi-session document update: preparatory indexing → requirements document → config-first sequencing → Partner-driven rewrite → validation gate → fresh-session intelligent audit → sync-back. Based on the 9-session SPEC v1.3.10→v1.4.1 update (Jan 26–28, 2026).

---

## Pattern Selection Heuristics

| Task Characteristic | Suggested Pattern |
|--------------------|--------------------|
| Research-heavy with multiple topics | Pattern 1 (issue-by-issue) |
| Document requiring high accuracy | Pattern 2 (multi-stage verification) |
| Data corpus processing | Pattern 3 (parallel extraction + consolidation) |
| User-in-the-loop iteration | Pattern 4 (tight feedback cycles) |
| Multiple independent information sources | Pattern 5 (parallel analysis + synthesis) |
| Multi-session document lifecycle | Pattern 6 (cross-session orchestration) — *placeholder* |

These patterns are **starting points**, not prescriptions. Adapt them to your specific context. The art is in the adaptation.

---

## Operational Reminders

### Before Delegating

1. **Is the state the subagent will read current?** If not, update it first (update-then-delegate), or put the current understanding in the brief
2. **What context does subagent need?** Share your accumulated understanding
3. **What does "good" look like?** Define success criteria clearly
4. **Why this agent?** Match task characteristics to agent strengths

### During Cycles

1. **Integrate before iterating** — Update working-model with each return
2. **Watch for connecting dots** — Details filtered as "not relevant" might matter for synthesis
3. **Verify at gates** — Don't let errors propagate to next phase
4. **Read convergence signals** — Know when improvement is exhausted

### Remember

- A2A transfers the prompt, not your context window
- Empowerment through context beats under-specified tasks
- Cross-model verification catches systematic blind spots
- The goal is distilled, accurate data for Principal synthesis
