# Prompt-Craft Development Workflow

Status: **ACTIVE** — the validated workflow for evolving `/prompt-craft` itself (its `SKILL.md` and reference corpus). Load when integrating new prompt-craft insights, reviewing a prompt-craft CP, or when the user invokes "the prompt-craft development workflow." Worked instance of record: ACF's change on verification proxies and runtime claim fidelity, with its committed evaluation.

## The bar

A candidate ships only if it **materially improves the skill for the agents that use it — demonstrated behaviorally**, not editorially. Well-crafted text that moves no behavior is bloat under the skill's own merit gate. Agent-side QA is primary; the user screens the final draft — served with behavioral consequences in plain terms, before/after strings side-by-side with one-line annotations, and explicit lowest-confidence flags directing their scrutiny. The zero-new-principles prior holds: evolve existing homes in place (corpus §5); a new peer principle requires genuine novelty against the whole corpus.

## The pipeline (each stage gates the next)

1. **Source verification.** Re-derive every Current block, insertion anchor, and evidence claim against the live files and source records — never trust the CP's own quotations. Line positions drift; quotes verify verbatim or the CP revises before review proceeds.
2. **Unanchored cross-family red-team.** One strong agent outside the drafting flow, given a verified-facts pack with the lead reviewer's conclusions withheld, assigned merit/bloat/architecture lenses, bounded return length. Premise-level errors are historically caught only from outside the drafting flow.
3. **Adjudicated revision.** Converge lead + red-team findings into an R-list; apply it; then a negative/positive-control sweep — every replaced form absent, every new form present, counted rather than skimmed.
4. **Two-phase construal pass.** Two fresh reviewers from different model families: phase 1, cold construal of the revised strings *before* reading the review record; phase 2, claimed≠shipped verification of each R-fix. This pass catches undocumented losses and self-application defects the reviser cannot see (instance: a production word silently dropped; a revision note asserting future finality inside the note announcing that principle).
5. **Paired sealed evaluation.** Bundles: baseline (current production) plus one treatment per candidate, SHA-256-hashed and line-counted before dispatch. Scenarios are disclosure-clean — raw situation facts only, never naming the tested condition — and include countercases where the strong or rich claim is *correct* (a calibration text must not induce hedging). Recipients: fresh unanchored sessions (Associate-Fresh), one per cell, both major families. Grading is blind: executor-graders never hold the arm map (orchestrator keeps it); read-back-verify transcription. Any contested cell goes to a replication round before adjudication.
6. **Adjudication per the pre-registered ship rule.** Shipping requires a **replicated** baseline error-class elimination with countercases held. A behaviorally inert candidate withdraws — no production residue by default; its evidence and re-entry conditions stay in the CP record. Evidential nulls are results, not instrument failures.
7. **Implementation.** Fresh rebaseline reads of every anchor; corpus first, then `SKILL.md`; verification controls (each new form exactly once in its home, old forms gone, diagnostics uniquely homed, family architecture untouched, diff scoped to intended files); follow CONTRIBUTING.md; verify byte parity with the evaluated text and preserve the change record. Fidelity check of record: the shipped `SKILL.md` should hash-match the evaluated treatment bundle — the shipping surface *is* the evaluated artifact.

## Hard-won instrument lessons

- **Scenario ambiguity produces family-axis artifacts** — arm-inert, but they pollute per-family scores. Pin every boundary a scenario turns on (one ambiguous scope phrase produced identical category errors in both arms of one family).
- **Single cells are hypotheses.** A one-pair positive halved under replication in one prior CP; in this workflow's instance three N=1 failures all dissolved at N=3 while the real effect replicated 3/3.
- **Seal before dispatch; never edit after.** The eval workspace — bundles, frozen prompts, verbatim outputs, unblinding record — is committed evidence.
- **Verification-side meta-guidance runs inert.** Two consecutive CPs' check-design candidates produced zero behavioral effect against the mature corpus; claim-calibration content produced a replicated elimination. Weigh new candidates' priors accordingly.

## Pointers

Governance: agents own specialist prompt-craft review; the user screens and reviews the final draft.
