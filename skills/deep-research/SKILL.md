---
name: deep-research
description: "Parallel multi-agent research orchestration, synthesis, cross-reference, and gap analysis across web, documents, code, and other sources. Load when the user asks to “research this thoroughly,” “deep dive into,” or “investigate all aspects,” or when a question needs multi-source coverage beyond single-pass search—technology evaluation, competitive analysis, literature review, due diligence, or another comprehensive investigation. Load BEFORE delegating such work. Complements `/deep-reasoning`: research breadth versus analytical depth."
---

# Deep Research: Multi-Agent Investigation & Synthesis

## Purpose

Orchestrate multiple agents to conduct comprehensive research — decomposing complex questions into parallel investigation streams, gathering from diverse sources, cross-referencing findings, filling gaps, and producing synthesized reports. Turns a complex question into structured multi-agent investigation where agents explore different facets simultaneously, findings are cross-referenced, gaps identified and filled, and a comprehensive synthesis produced.

**What this does NOT do**: Provide analytical depth. If the challenge is reasoning quality rather than information coverage, use Deep Reasoning. They combine well: Deep Research gathers evidence, Deep Reasoning analyzes it.

**Prerequisites**: Load `/sub-relay-files` before creating relay files.

---

## When to Use

**Good candidates**: Multi-faceted questions spanning domains/sources, technology evaluations, competitive analysis, literature review, due diligence, unknown-unknowns exploration.

**Poor candidates**: Single-source questions, well-known facts, analytical depth problems (use `/deep-reasoning`), time-critical queries.

**Quick test**: "Would assigning 3-4 researchers to investigate different aspects simultaneously, then combining their findings, produce substantially better coverage than sequential searching?" If yes → deep research.

### Scale Selection

| Factor | Light | Standard | Heavy |
|--------|-------|----------|-------|
| Investigation streams | 2 | 3-4 | 5+ covering distinct domains |
| Decision stakes | Moderate | High | Very high or irreversible |
| Information landscape | Well-defined sources | Multiple source types needed | Novel domain, unknown unknowns |
| Time available | Constrained | Flexible | Invest for coverage |
| Source diversity needed | Low | Moderate | Must triangulate across many sources |

**Dynamic alternative**: Start Light, assess coverage after Phase 3 synthesis, and escalate to Standard/Heavy only if gaps are significant. Applying heavy compute to well-documented questions wastes resources.

---

## Architecture

```
Principal (Orchestrator)
    ├── Phase 1: SCOPE — Analyze question, design research streams
    ├── Phase 2: INVESTIGATE — Parallel research (2-5 agents)
    ├── Phase 3: SYNTHESIZE — Cross-reference, identify gaps
    ├── Phase 4: FILL GAPS — Targeted follow-up (conditional)
    ├── Phase 5: REPORT — Structured deliverable
    └── Phase 6: AUDIT — Independent quality gate (Standard/Heavy)
```

**Phases are logical structure, not rigid sequence.** Light-scale may collapse Phases 3-5 into a single synthesis step.

---

## Phase 1: SCOPE

**Actor**: Principal (or quick Partner assist for unfamiliar domains)

Before launching investigators, establish:

| Element | Description |
|---------|-------------|
| **Core question** | Research question in precise form |
| **Sub-questions** | 3-6 independent investigation streams |
| **Source strategy** | What sources each stream should prioritize |
| **Depth calibration** | Survey (breadth) vs. deep dive per stream |
| **User-intent calibration** | What will the user do with this answer? What level of detail do they need? |
| **Deliverable format** | What the user receives |

For Standard/Heavy scale: consider presenting the research plan to the user before launching. Catches scope misalignment early.

### When You Can't Scope Without Research

For novel/ambiguous questions where sub-questions aren't clear: bootstrap search (1-2 agents, ~5 minutes) to map the landscape before full decomposition. Prevents poorly scoped investigations — a larger waste than the bootstrap cost.

### Sub-Question Design

Good sub-questions are **independent** (researchable without other streams), **collectively exhaustive** (cover the full question), **actionable** (specific enough to direct investigation), and **balanced** (similar scope).

**Decomposition strategies**: Sub-question decomposition (by topic) works best when the research question has clear topical boundaries. Perspective-based decomposition (assign agents to simulate different expert viewpoints — the security analyst, the end user, the operations engineer) works best when breadth of viewpoint matters. Hybrid: use perspectives to generate sub-questions.

**Example** — "Best options for real-time data processing in our stack?":
1. Technical capabilities (throughput, latency, scalability)
2. Operational considerations (deployment, monitoring, maintenance)
3. Ecosystem and community (docs, support, adoption)
4. Cost analysis (licensing, infrastructure, ramp-up)

---

## Phase 2: INVESTIGATE

**Actors**: 2-5 agents in parallel (Partner, Associates, Assistants)

### Agent Selection

**Design perspectives first, then select agents.** What viewpoints does this question need? The table maps common profiles to agents — the perspective drives selection.

| Task Profile | Best Agent | Why |
|-------------|-----------|-----|
| Complex technical analysis | **Partner** | Partner-tier reasoning, thorough extraction |
| Broad web research | **Associate**, a profile whose context fits the corpus | Synthesizes many sources |
| Cross-model perspective | **Associate** on a model family the other streams do not use | Different search strategies and source preferences |
| Critical/contrarian investigation | **Associate-Fresh** | No project anchoring, different framing |
| Quick factual gathering | **Assistant**, a fast profile | Fast, efficient for defined extraction |
| Structured data extraction | **Assistant**, a detail-oriented profile | Thorough, detail-oriented tabulation |

Select for cross-model diversity and tool access relevant to the investigation stream.

### Investigation Prompt Structure

Each agent needs a self-contained research brief. Adapt to your question; for non-trivial prompts, load `/prompt-engineer`:

```
Research question: [specific sub-question]
Context: [why this matters — what larger question it feeds]

Search strategy: Broad queries first → narrow to high-value sources.
Agents default to overly specific queries — counteract explicitly.
Refine using results: extract terms, follow citations, try counterexamples
and different phrasings. 2-3 search iterations minimum.
Prioritize [authoritative/recent/technical] sources.

Report: key findings, source quality assessment,
confidence levels (Confidence: High/Medium/Low — basis),
gaps (what you couldn't find), surprises (what challenges assumptions).
Include source URLs and dates for all claims.

Write findings to: [relay-file path]
Return a summary via A2A.
```

Relay files are structurally necessary — cross-referencing requires agents to read each other's complete output, which is only possible through persistent files, not A2A returns.

### Source Strategy

| Source Type | Tools | Best For |
|------------|-------|----------|
| Web (current) | `websearch`, `webfetch`; Exa's `web_search_exa` where configured | News, announcements, current state |
| Documentation | The Context7 MCP server's tools (`context7_*`), if installed; otherwise `webfetch` on the official documentation | API details, specifications |
| Academic | Exa's `web_search_exa` (category filter) where configured; otherwise `websearch`, then `webfetch` on the papers and indexes it finds | Research papers, reviews |
| Code examples | The grep.app MCP server's `grep_app_searchGitHub`, if installed; otherwise `websearch` for repositories and `webfetch` on their files | Usage patterns, adoption |
| Project files | `read`, `glob`, `grep` | Internal context, existing decisions |
| Domain | The user's domain research tools (for example a case-law MCP server) | Domain-specific sources |

Starting heuristic — official documentation can be outdated or aspirational; practitioner reports may be more reliable for operational reality. Evaluate source quality in context.

### When to Stop Searching

- **Coverage signals**: Multiple independent sources corroborate key findings; new searches return diminishing novel information
- **Budget signals**: Reasonable search count per stream reached; time awareness for overall research session
- **Partial completion**: If budget is reached before coverage, produce partial report marking completed vs. incomplete sections

### Execution

Launch all agents in the same turn. Use relay-file output in a session subdirectory (`Artifacts_Agents/relay-files/deep-research-[topic]/`). Follow `/sub-relay-files` naming conventions.

---

## Phase 3: SYNTHESIZE

**Actor**: Principal (or delegate to Partner for large-volume synthesis)

**Context management**: For Standard scale, read investigation files sequentially, distilling each before loading the next. For Heavy scale (5+ streams), delegate synthesis to Partner: provide relay-file paths, the research question, and evaluation criteria. Partner produces the four synthesis outputs; Principal reviews for integration.

Produce consolidated synthesis:

1. **Cross-reference** — Where do streams corroborate? Contradict?
2. **Map coverage** — What's well-covered? What's thin?
3. **Identify gaps** — What remains unanswered?
4. **Assess confidence** — Per major finding, based on source quality and corroboration
5. **Resolve contradictions** — Weight by credibility (official docs > primary research > expert analysis > tech blogs > forums) and recency. If unresolvable: Phase 4 tiebreakers, `/deep-reasoning` for high-stakes disagreements, or present both perspectives.

### Synthesis Outputs

| Output | Purpose |
|--------|---------|
| **Consolidated findings** | Integrated picture from all streams |
| **Gap inventory** | What remains unknown and its importance |
| **Contradiction register** | Where sources disagree, with reliability assessment |
| **Confidence map** | High/medium/low per major finding |

### Proceed to Report or Fill Gaps?

- **Gaps significant** for user's decision → Phase 4
- **Contradictions unresolvable** from current data → Phase 4
- **Coverage adequate** for stated deliverable → Phase 5

---

## Phase 4: FILL GAPS (Conditional)

**Actors**: 1-3 agents with targeted assignments

Execute only when Phase 3 reveals significant gaps or unresolved contradictions. Use targeted queries, alternative source types, and direct verification searches.

```
During research on [topic], we identified a gap: [specific gap]
Existing findings suggest: [what we know]
Specifically investigate: [targeted questions]
Focus on [source type]. Append findings to: [relay-file path]
```

### Convergence Signals

- **Coverage adequacy**: All dimensions of the original question have findings with at least Medium confidence
- **Source saturation**: New searches return sources already found
- **Contradiction resolution**: Major contradictions resolved or acknowledged with analysis
- **Gap significance decline**: Remaining gaps are in low-priority areas

If gaps persist after one targeted round, note them as limitations rather than launching additional rounds.

---

## Phase 5: REPORT

**Actor**: Principal or Partner

Produce the deliverable per Phase 1 format. Templates below are starting points — essential elements: executive summary, findings with confidence levels, limitations, sources.

**Comprehensive report** (template skeleton):
```markdown
## Executive Summary
[1-2 paragraph synthesis of key findings and recommendation]

## Key Findings
### [Finding Area 1]
- Finding: [specific claim]
- Confidence: [High/Medium/Low] — basis: [why]
- Sources: [citations]
[Repeat per finding area]

## Analysis & Implications
[What the findings mean for the user's specific context]

## Limitations & Gaps
[What remains unknown, what couldn't be verified, caveats]

## Sources
[All sources cited, with dates and access method]
```

**Comparison/evaluation**: Summary recommendation → comparison matrix → per-option analysis (strengths, weaknesses, best-for) → decision framework.

**Brief/summary**: Key findings (numbered) → confidence assessment → gaps → recommendation.

---

## Phase 6: AUDIT (Standard/Heavy)

**Actor**: One fresh agent (preferably cross-model from investigators)

Independent quality gate before delivery. The auditor sees only the report and original question:

**Check**: Claim-to-source grounding, source freshness, contradiction handling, coverage of original question, confidence calibration. Flag specific issues with locations.

**Handling audit results**: Pass → deliver. Minor issues → fix directly. Significant issues → fix, re-audit specific areas (not full report). Coverage failure → loop to Phase 4.

For Light-scale research, Principal self-reviews.

---

## Scaling Guide

| Tier | Agents | Process |
|------|--------|---------|
| **Light** | 2 | Two parallel streams, Principal synthesizes, brief format |
| **Standard** | 3-4 | Full six-phase process, report + audit |
| **Heavy** | 5+ | Partner-led synthesis, dedicated gap-fill, comprehensive report, sub-investigations if scope is enormous |

For Standard/Heavy workflows, provide brief progress updates to the user between phases.

---

## Common Failure Modes and Recovery

| Failure | Recovery |
|---------|----------|
| Agent returns low-quality output | Prompt context first — most quality issues trace to insufficient input. Re-task with improved prompt before substituting agent |
| Agent returns nothing | Re-task via persistent session; if that fails, launch new agent with same brief |
| Context bloated from relay-file reading | Distill loaded content before loading more; delegate synthesis to Partner |
| Investigation streams overlap heavily | Revise scoping — sub-questions weren't independent. Merge overlapping streams |
| Scoping was wrong | Return to Phase 1 with what you now know. Document why the original scope failed |

Don't let one agent's failure block the entire workflow — proceed with available results and note the gap.

---

## Integration with ACF

| Capability | Use |
|------------|-----|
| **Relay files** | Store investigation findings for cross-reference |
| **Persistent sessions** | Continue agents for gap-filling |
| **Web/search tools** | Primary investigation instruments |
| **Context7** (if installed) | Documentation-focused streams |
| **GitHub search** (grep.app, if installed) | Code-level investigation (adoption, patterns) |
| **Cross-model diversity** | Different models find different sources, frame differently |

---

## Combining with Deep Reasoning

For complex challenges requiring both breadth and depth, chain the two skills:

### Integration Protocol

1. **Handoff artifact**: Hand off the Phase 3 synthesis (findings + gaps + contradictions + confidence map), NOT the Phase 5 polished report. Reasoning benefits from engaging with uncertainty, not smoothed conclusions.

2. **Reformulation step**: Between research and reasoning, convert research findings into a precise reasoning problem with approach variants. Which findings are analytically contestable? Which are settled? What decision does the evidence frame? This is the most intellectually demanding step in the combined pipeline.

3. **Agent reuse**: Use fresh agents for reasoning to avoid research-phase anchoring, unless an agent's domain expertise from research is specifically valuable for a reasoning approach.

4. **Context optimization**: Assess whether Principal's remaining context supports both phases. Options: (a) delegate research synthesis to Partner as a context-firewall deliverable, (b) compress/distill research outputs before starting reasoning, (c) treat the research report as an input artifact rather than carrying raw findings.

5. **Phase disambiguation**: Use phase names (SCOPE, INVESTIGATE, DECOMPOSE, EXPLORE) or prefix with skill name (Research-Phase 3, Reasoning-Phase 2) when discussing the combined pipeline.

6. **Iterative model**: Research → Reasoning is not always linear. Research may reveal conflicting evidence → Reasoning identifies which contradiction matters → Targeted research reopens → Reasoning updates. Plan for re-entry when needed.

7. **Cross-skill scaling**: Scale each phase independently. Research scaling depends on information landscape breadth; Reasoning scaling depends on analytical complexity.

---

## Worked Example: Technology Evaluation

**Question**: "Choose a vector database for our RAG pipeline."

**Scope**: 4 streams — (1) technical capabilities, (2) operational profile, (3) integration ecosystem, (4) pricing/licensing. Deliverable: comparison report.

**Investigate**: Four agents with web search, Context7 for docs, GitHub for adoption.

**Synthesize**: Strong convergence on top 3 options. Gap: no stream investigated failure modes. Contradiction: Stream 1 says Option A best performance; Stream 4 says Option B most cost-effective.

**Fill Gaps**: One agent investigates failure incidents for top 3. Another resolves performance-vs-cost contradiction (benchmark methodology differences).

**Report**: Comparison matrix + per-option analysis + decision framework (performance-first vs. cost-first vs. operational-simplicity-first).

**Key principle**: The orchestrator asks the right questions and synthesizes. Investigation is delegated; integration and quality judgment are the orchestrator's core contribution.
