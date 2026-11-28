---
name: sub-cp-authoring
description: "Change Proposal standards for ACF projects. MUST load BEFORE writing, reviewing, or implementing a CP, or delegating any CP-related work. Owns design-intent and implementation-detail structure, operational evaluability, complete surface enumeration, and incomplete-CP prevention; project AGENTS.md owns local paths, numbering, and archive workflow."
---

# Change Proposal Protocol

## Purpose

Standards for writing, reviewing, and implementing Change Proposals (CPs). These are baselines — deviate when the CP demands it. As with everything in ACF, the objective comes first; protocols serve excellence, not compliance.

## Two Audiences: Design Intent and Implementation Detail

A CP speaks to two audiences, and serves both:

- **Design intent** — for the **user and reviewing/orchestrating agents**: the *why* and *what-it-achieves*. The problem, what the change accomplishes, the reasoning and trade-offs, and the thinking behind non-obvious choices — set out so a reader can follow them **without opening the code**. This is what lets a user weigh the direction and an orchestrating peer grasp the purpose.
- **Implementation detail** — for **implementing agents**: the *what / where / how*. Precise surfaces (file:line), exact changes, test specs, edge cases, ordering. This is what lets a peer build it correctly.

The two halves are not symmetric in cost. Implementation detail is transcribed: the surfaces and changes exist in the code, and reading them off preserves them. Design intent has no external source — it exists only in the working-model built during the analysis, and is lost when that state is discarded. That asymmetry is why intent is the half left implicit: restating what you currently hold feels redundant. It is redundant only to you.

## The Design-Intent Opening

For non-trivial changes — especially ones with subtle or non-obvious rationale — open with one, and keep the intent visible through the rest (a *Design Decisions* entry reads better when it gives the *why*, not only the *what*). It is the CP's standalone record of design intent, read on its own: by the decision-maker, and by agents taking in this CP without the whole document or reading it beside others to follow a line of design work. Write it to carry the design and its decisions with none of the rest of the document behind it.

### What it states

Make the opening **operationally evaluable**, not merely fluent — a why/benefit paragraph can read well yet still leave a reviewer unable to judge the proposal. State the **user-level problem** and the **intended system boundary** (a general capability, or one incident's fix?), then name — *in concrete nouns* — **what changes and what kind of thing it is**, **who invokes or uses it**, **how it selects what to act on**, the **normal and failure/fallback flows**, and the **relevant non-goals**. Define a coined term only after its concrete referent; a *helper* or *reconciler* left undefined hides the actor it names. Schemas, authority concepts, and other implementation detail stay welcome wherever they help — but they must not depend on a problem model or boundary the opening leaves unstated. The governing distinction: **design intent must state the model the implementation detail depends on.**

### When it is ready

A CP is review-ready when a decision-maker can name — *from the opening, without reconstructing them from file paths or schemas* — the problem, boundary, actor, mechanism, trigger, flows, and limits. It has failed if a reader must ask what the thing is, who runs it, or what it touches: reviewer attention is finite and belongs on whether the design is right, not on what it is. When they can't name those, treat that basic actor/flow/scope confusion as a signal to recheck the prose **and** the underlying problem model and boundary, before adding more detail or another review pass. This is ordinary decision-maker evaluability — not a mandate for formal construal testing, which stays stakes-calibrated and single-homed in `/prompt-engineer`.

### How it reads

Plain, analytical, clear — generally intelligible, not maximally simple. Difficulty belongs in the ideas, not in recovering what a sentence says: text that must be decoded, and text simplified below what it must convey, fail the same way — the reader's capacity goes somewhere other than the analysis. *Plain* here means directly parseable, not informal — exact terms in the right register, ordinary words where they carry the idea, and no experiential analogy standing in for a description of what is happening. The reader's available capacity is not constant.

The measure is efficiency, not brevity: every sentence should advance the reader's understanding of the design and its decisions, and length follows from that rather than being the target. Note the pull — the additions that close an incompleteness also add density, and only completeness is easy to check. Route by audience: file paths, signatures, schema detail, and version mechanics serve the implementer and belong below.

This register and measure govern the opening, and apply equally to **any section a decision-maker must act on** — the *Design Decisions* table foremost, where an unreadable section means the decision is made without comprehension, or not made at all.

### Vocabulary and order

Write for a reader who does not hold your working-model, and explain in the order that reader builds the understanding rather than the order the finished design is structured — a section drafted after the whole design inherits that design's compression. Introduce each term where the explanation first needs it, and state a one-off plainly rather than minting a label for it. A glossary earns its keep for genuinely new or obscure terms; one that defines vocabulary the reader already holds adds unnecessary bulk.

---

Apply **Calibrate the whole workflow** to the proposal itself: each major mechanism and verification gate should name the user requirement or evidenced risk it retires — drop or defer any that can't. For each such mechanism, and for any shared activity or resource whose ordinary-use burden the proposal materially changes, state in one line the expected burden, who bears it, and what remains unknown — substantiated where it could change the decision. State plainly what the proposal adds, replaces, and removes. Name, too, the existing structures the problem runs through that the proposal keeps: for each, what it exists to provide or avoid, and whether that need holds here, checked against this system's own figures (its scale, costs and data) rather than the practice the structure came from. Warrant can lapse after it is earned: when a later decision changes a mechanism's justification — what it guards against, what that failure would cost, or what it must provide — or review fold-ins add or materially change mechanisms, re-ask **Earn the mechanism** for the mechanisms affected (method: `/pre-implementation-review` §5.6).

## CP Structure

Every CP should include these sections. Adapt scope and depth to the change — a 3-line governance fix needs less than a multi-system redesign.

### Required Sections

1. **Problem Statement** — What's broken, missing, or suboptimal. Evidence, not assertion.
2. **Changes** — Enumerated, specific. "Update file X line Y" not "update X to reflect new behavior." For exact-text edits, see *Presenting Text Changes* below.
3. **Surfaces Enumeration** — See below. The primary mechanism for catching incomplete CPs.
4. **Design Decisions** — Questions requiring user/reviewer judgment, explicitly called out with options and recommendations. Before treating an interpretation, corner, or interaction as a decision or giving it a mechanism, apply an admission test — Theory and Practice: the case it turns on must be observed in operation, or credibly expected from real agent behavior — a named production path, not an imaginable one — including behavior the proposed instructions are expected to induce. Bare constructibility is insufficient, and a frequency claim you cannot observe routes to its holder rather than resting on your prior. Naming and dispositioning a theory-only case under the ordinary rules already in force is sound engineering; if a case fails admission, do exactly that — accepted default, failure recoverable, no corner-specific machinery — and neither route it upward as a decision nor build a mechanism for it. A mechanism built for an inadmissible case rides the manufactured question through later gates, which test service to the frame, never the frame's right to exist. Test each candidate by naming what you lack. Missing **information** the user holds — roadmap, priorities, constraints never written down — makes it theirs until you ask, and asking may convert it into something you can decide. Missing **authority** — product direction, risk acceptance, scheduling, resource allocation — makes it theirs whatever you learn. Lacking neither, it is not a decision. A **fact about the system** gets stated with its source; an **engineering judgment** you decide yourself and record as a design position under **Decided, with rationale** — what was chosen, what was rejected, and what would reverse it. Routing your own judgment through the table launders it as user-approved without ever defending it, and buries the genuine decisions among the rest. Sort by *who decides*; surface by *reversal cost* — a public address or a schema commitment becomes expensive to change once others depend on it, so put such a judgment in front of the reviewer even when you have decided it. Two checks before shipping the table: a row that cannot answer *what is this for, and what happens if we do nothing?* is usually not a decision; and a decision whose options all feel partly right is usually malformed — one term doing two jobs — where decomposing the term dissolves the question, and more explanation only makes it longer.
5. **Implementation Order** — When changes have dependencies. Omit if order doesn't matter.

### Recommended Sections

- **Relationship to prior CPs** — what this extends, fixes, or supersedes
- **Status tracking** — for CPs with implemented + pending changes
- **Test specifications** — what new tests are needed and what they verify
- **Preservation table** — for any change to an existing/mature system, enumerate what MUST survive it. Include two populations: (1) behaviors and invariants the change touches; and (2) ordinary operations whose outcome, safety, availability, or failure mode can change without their own code changing. Find the first from the change's surfaces, documented invariants, and outward traces from changed symbols. Find the second boundary-first: for each shared interception point, ownership gate, event bus, registry, or policy the change touches, **enumerate the ingress and event families that traverse it**, then identify which now behave differently. Five columns: *behavior / invariant / operation* · *dependency or interaction path (file:line, shared state, event, or policy)* · *change's effect on it* · *preserved? (Y / N / AT-RISK)* · *evidence / resolution*. For a row that asserts preservation, its status may claim no more than its evidence establishes about that row's own property: where the evidence leaves any part of that property unestablished, the status shows it — as `AT-RISK`, as a stated condition, or with the unestablished part given its own row — rather than closing over it. Accepting the risk is a *Design Decision* with a named owner; it authorises proceeding, not a preserved status. Where footprint or boundary-first analysis identifies distinct routes, input classes, configurations, or callers the property is owed across, name them and what establishes them; evidence covering only some of them leaves the rest unestablished. This table feeds the **Do-No-Harm (Regression-Preservation) Audit** at design (`/pre-implementation-review` §5.5) and code (`/post-implementation-audit` §3.6); both audits use the row universe defined here. Populate it during footprint analysis and carry it into the post-implementation audit.

When writing a CP for an established project, review the project's archived CPs, in the location its `AGENTS.md` names or otherwise in ACF's default `Artifacts_Agents/proposals/archived/`, to understand the conventions and quality level that have worked.

---

## Surfaces Enumeration

The surfaces table is why this skill exists. The recurring pattern of incomplete CPs — code changed but adjacent documentation, skills, configs, and tests missed — is caught here.

The table also holds the work a CP assigns elsewhere: text another owner must write, a change in another project, a follow-up or deferral for later. Those rows fail in a different way. The CP's build order, gates and deploy steps cover its builder's own work, and the receiving owner works from its own records, not from this CP, so a row that exists only here reaches no one. Each row therefore has an **owner** and a **status at landing**:

- **built** — the commit or install that made it;
- **commissioned** — the entry, cited by ID, in a record the receiving owner works from: an amendment to its CP, a row in its checklist or tracker, a SAMS or registry entry, an Interlink task. A message, even one the owner answers, delivers the work; it is handed over once it sits in such a record;
- **deferred** — the registry, SAMS or roadmap entry that names it; a "later" written only in the CP is not a deferral;
- **dropped** — why, and who decided.

When every row is the builder's own, its status is the commit that made it.

### For Codebase Projects

| Surface Category | What to List |
|-----------------|-------------|
| Source code | File paths with line numbers where practical |
| Specifications | Section numbers, line references |
| Skills / instruction files | All deployment locations |
| Agent config files | Agent role configs, system prompts |
| Test files | New tests needed + existing tests affected |
| Deployed configs | Files agents load at runtime (AGENTS.md, sams.json, etc.) |
| Other owners and later stages | Text, changes, follow-ups or deferrals the CP assigns to another project, owner or a later stage |

**Multi-location awareness**: Some projects have skills and instructions that exist in multiple synchronized locations (e.g., source templates, deployed configs, and specification documentation). Check the project's AGENTS.md for multi-location update rules — missing one location creates drift.

### For Non-Codebase Projects

| Surface Category | What to List |
|-----------------|-------------|
| Specifications / design docs | Document paths, section references |
| Skills / instruction files | Skill paths, AGENTS.md sections |
| Other owners and later stages | Other projects affected by the change, and anything the CP assigns to another owner or a later stage |

### Verification

Review should verify the surfaces table is complete by asking: "If I make only the changes listed here, will the system be fully consistent?" If a reviewer can name a surface that should change but isn't listed, the CP is incomplete.

At landing the table closes: every row carries one of the four statuses. A row still open keeps the CP pending (*CP Lifecycle*).

---

## Presenting Text Changes

Present each changed passage of exact text — prompt bodies, schema descriptions, skill passages — as three elements, adapted to what the CP's reviewer needs:

- **CURRENT** — the exact current text, fenced, unmarked
- **PROPOSED** — the exact proposed text, fenced, unmarked
- **CHANGE** — the PROPOSED text verbatim, unfenced, with `<mark>` marking what changed

Where nothing is visible to mark — a whitespace change, a deletion — state the change in CHANGE instead.

---

## Implementation Discipline

When implementing an approved CP:

1. **Follow the enumerated changes** in the specified order when dependencies exist.
2. **Verify each surface** from the enumeration is actually updated — don't skip "documentation-only" surfaces (skills, configs, prompts). These are the surfaces that get dropped when agents focus on code.
3. **Run tests** after code changes. Write the new tests specified in the CP.
4. **Commit with CP reference** — e.g., `CP-abc-037: session_agents governance + session ID injection`.
5. **Close the surfaces table at landing.** Record each row's status (*Surfaces Enumeration*). Commission another owner's row into that owner's record and cite the entry; the builder's own gates do not reach it.
6. **If you discover a surface the CP missed** during implementation, update the CP (or note it for the reviewer) rather than silently fixing it. The CP is the record.

---

## CP Lifecycle

| Stage | Location | Convention |
|-------|----------|------------|
| Draft | `Artifacts_Agents/proposals/pending/CP-<code>-NNN-description.md` | Project-specific directory |
| Review | Same file, updated with review findings | Revision history in header |
| Approved | Same location until implemented | User confirms design decisions |
| Applied | Move to `Artifacts_Agents/proposals/archived/` | After every surfaces row is closed |

These are ACF's default locations; where the project's `AGENTS.md` names other locations for CPs, use those.

A CP whose own build has landed while rows stay open remains in pending, with its header listing the open rows and their owners; it moves to archived when that list is empty.

**Evidence a CP carries** — results, captures, frozen instruments its claims cite — sits beside it as a companion named with the CP's filename stem, `{CP stem}.evidence/` or `{CP stem}.evidence.<ext>`, and moves with the CP when it is archived, unless the project's AGENTS.md names another place. Raw run output stays in its run root (`/sub-workspace-hygiene`, *Run output*).

**Version-control the CP document itself.** Once a Draft is a mature, commit-worthy deliverable, the discretion-holder commits it — and its later material revisions — to preserve its authoring history, not to authorize the change it proposes, per acf-system.md → *Git Commit Protocol* (its role-scope, exact-path staging, and publication gates govern). Record CP revisions in header notes and ordinary commits, not the SPEC changelog/tag ritual of *Versioned Document Updates*.

This document-commit is distinct from *Implementation Discipline* step 4, which governs commits made while implementing an approved CP. Likewise, write a CP's *authority boundary* as withholding **implementation** authority (e.g., "no implementation authority"); read a bare "commit" in such a boundary as an *implementation* commit — never a bar on version-controlling the CP file itself.

### Naming and project codes

`CP-<code>-NNN-short-description.md` — `<code>` is the originating project's three-letter code, `NNN` its own sequential number. The code goes immediately after `CP-` in every CP identifier: numbered CPs, topic-named pipeline CPs (`CP-<code>-<topic>_<date>.md`), commit messages, and prose references. It makes a CP nameable across projects — two projects can each have a `CP-028`, but `CP-abc-028` and `CP-xyz-028` are plainly different documents — and gives conversation a spoken form: "abc CP-028".

Each project's AGENTS.md assigns its code; if a project has none, ask the user for one rather than coining it. Non-development work does not use CPs.

**Do not rename existing CPs.** The code applies from a project's next CP forward, and that project's numbering continues unbroken across the boundary. A legacy CP is already unambiguous by location — cite it by naming its project ("sample-project CP-007") and leave the filename alone.

---

## Stance

These standards prevent the class of error where agents produce CPs that look complete but miss surfaces — the "it compiles but the docs are wrong" pattern. They're structured enough to catch gaps, loose enough to not constrain a CP that needs a different shape. If a CP genuinely needs a different structure, use it and note why.
