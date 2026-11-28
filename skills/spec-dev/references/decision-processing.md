# Phase 4: User Decision Processing

## Collecting Decisions

Present audit findings as numbered items with clear questions. Separate:
- **Mechanical corrections** — can be applied without asking (e.g., wrong model ID, stale count)
- **Design decisions** — need user input (e.g., terminology choice, structural change, philosophy question)

## Processing Responses

Users often respond in a single prose document covering multiple items. Parse carefully:

| Response Type | Action |
|--------------|--------|
| Direct answer | Apply immediately |
| Nuanced decision with rationale | Record rationale alongside decision |
| Deferred item | Note deferral in project-state with reason |
| Detailed feedback requiring discussion | Continue dialogue before applying |

## Recording and Applying

1. Record each decision with rationale in the project's decision log (e.g., project-state Major Decisions table)
2. Map each decision to ALL affected SPEC sections (use a table: `| Decision | Sections Affected | Propagation Complexity |` — rate Low/Medium/HIGH to make high-propagation decisions visually obvious)
3. **Flag high-propagation decisions** — terminology changes and structural changes affect many sections
4. Apply in batches: **mechanical fixes first**, then design decisions
5. Run propagation checking (SKILL.md §9) after each batch

## Terminology Nuance

Not all terminology differences are propagation failures. The same concept may correctly use different phrasing in different contexts (e.g., taxonomy definition vs. operational directive to an agent). When flagging inconsistencies, assess whether the difference serves a function before treating it as an error.

## High-Propagation Decision Handling

Terminology changes and structural reorganizations are the most dangerous decision types:

- **Terminology**: Search for old term AND synonyms/paraphrases across entire SPEC
- **Structural**: Update all cross-references, section numbers, table of contents
- **Both types**: Run the "Data vs. Prose" check — verify prose sections reflect the change, not just structured sections
