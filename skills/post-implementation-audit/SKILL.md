---
name: post-implementation-audit
description: "Code validation and audit across Targeted, Phase, and Pre-publication scales. Load BEFORE delegating an audit and when implementation is complete and needs validation, before release/publication, on code-audit or quality-check requests, after significant refactoring, rebase, or upstream merge, or before committing to a major implementation direction. Covers automated checks, AST/mutation testing, and agent SPEC-traceability review. Tool setup, when a selected check needs it: `references/tool-setup.md`."
---

# Post-Implementation Audit

Structured protocol for validating code AFTER implementation. Complements type checking and unit tests with static analysis, advanced testing, and agent-driven analytical review.

## When to Use This Skill

- Implementation of a feature or phase is complete
- Preparing code for publication or release
- User requests a code audit, quality check, or validation pass
- After significant refactoring or architectural changes
- Before committing to a major implementation direction (verify existing code is solid)
- After a rebase or merge from upstream (verify structural integrity)

## Core Principle

Validation has three layers, ordered by automation:

1. **Automated** — agent runs a tool, reads output, reports findings (fast and comprehensive; findings still need a relevance check)
2. **Semi-automated** — agent runs a tool, then applies judgment to interpret results (slower, deeper)
3. **Analytical** — agent reads code with a specific lens, no external tooling (slowest, catches what tools cannot)

Run the applicable automated checks first, with the project's own toolchain; they are fast and catch the highest volume of issues. Fix blocking failures before checks that depend on them; a recorded baseline failure need not stop checks whose evidence it does not affect. Record checks the project's toolchain does not support as SKIPPED or NOT INSTALLED (see Reporting Results).

---

## Audit Scales

Not every audit needs every check. Choose the scale that matches the work completed.

For any audit of a change to existing code, also apply the Do-No-Harm Code Audit (§3.6) as a default lens — scaling its depth (and whether to commission an independent cross-family checker) to the change's blast radius.

For any audit of a change that adds or materially changes mechanisms or their ordinary-use costs, also apply the Efficiency-Fit Code Audit (§3.7) as a default lens — scaling its depth to the change's stakes, interactions and expected burden; a targeted audit may need only a sentence.

### Targeted Audit (after a specific change)

Run after implementing a feature, fixing a bug, or modifying a module.

| Run | Skip |
|-----|------|
| Tier 1: tsc, tests, build, ESLint | Mutation testing |
| Tier 1: Knip (if exports changed) | Full coverage report |
| Tier 3: Relevant SPEC section trace | Full SPEC traceability |
| Tier 3: Error handling in changed files | AST queries (unless structural change) |

### Phase Audit (after phase completion)

Run after completing an implementation phase, milestone, or significant body of work.

| Run | Skip |
|-----|------|
| All Tier 1 checks (including format:check) | — |
| Tier 2: Coverage report + gap analysis | Full mutation testing (scope to changed modules) |
| Tier 2: AST queries (if state machine or config changes) | — |
| Tier 3: SPEC traceability for completed phase sections | Sections not yet implemented |
| Tier 3: State machine completeness (if state logic changed) | — |

### Pre-Publication Audit (before release)

Run before publishing a package, creating a release, or submitting upstream.

| Run | Notes |
|-----|-------|
| All Tier 1 checks (including format:check) | Zero tolerance for failures |
| All Tier 2 checks including mutation testing | Scope Stryker to critical modules if full run is too slow |
| All Tier 3 checks | Full SPEC traceability, all analytical lenses |
| `npm audit` for dependency CVEs | Block on critical/high severity |
| Bundle/output analysis | Verify dist/ contains expected files, no unexpected inclusions |

---

## Prerequisites: Tool Setup

**First-time setup only.** If tools are already installed, skip to Tier 1.

See `references/tool-setup.md` for installation commands, configuration files, and package.json scripts.

### Install Priority Order

1. **Install first** (high value, low effort): ESLint (type-aware), c8, Knip, fast-check
2. **Install second** (high value, medium effort): ts-morph, madge, Stryker
3. **Defer** (lower priority or situational): Biome, SonarQube, tracey

---

## Tier 1: Automated Checks

Run these sequentially. Each check is fast and produces parseable output. Stop and fix blocking issues before proceeding to Tier 2. Commands assume a TypeScript/npm project; use the project's own equivalents. Per-check detail: `references/automated-checks.md` — read the selected cards when planning scope or interpreting results needs more than this table. References below to §1.x or Tier 1.x point to those cards.

| Check | Command | Skip when |
|---|---|---|
| 1.1 Type checking | `npm run typecheck` or `npx tsc --noEmit` | Never, in a typed project |
| 1.2 Build | `npm run build` | Targeted audit of non-exported code |
| 1.3 Tests | `npm test` | Never; fix failures before later checks |
| 1.4 Format (Prettier) | `npm run format:check` | Targeted audit where formatting is not in question |
| 1.5 Lint (type-aware ESLint) | `npx eslint . --max-warnings 0` | Never, once ESLint is configured |
| 1.6 Dead code (Knip) | `npx knip` | Targeted audit of internal-only changes |
| 1.7 Circular dependencies (madge) | `npx madge --circular --extensions ts lib/` | Targeted audit that did not change import structure |
| 1.8 Coverage (c8) | see the reference | Targeted audit that did not change testable logic |
| 1.9 Dependency security | `npm audit` | Targeted audit of code-only changes; always before publication |

---

## Tier 2: Semi-Automated Checks

These checks produce output that requires agent judgment to interpret. They are slower to run and the results need analytical reasoning, not just pass/fail assessment.

### 2.1 Mutation Testing (Stryker)

```bash
npx stryker run                              # full run
npx stryker run --mutate "lib/state/**/*.ts"  # scoped to critical modules
```

**What it does**: Introduces small code mutations (flip `>` to `>=`, replace `true` with `false`, remove statements) and checks whether tests catch them.

**Expected output**: Mutation score (percentage of mutants killed by tests). HTML report in `reports/mutation/`.

**What it catches**: Tests that execute code without actually protecting it. A test with 100% coverage but no assertions will score 0% on mutation testing.

**Interpreting results**:
- **Killed**: Test caught the mutation. Good.
- **Survived**: Test did NOT catch the mutation. This is the signal — the assertion is too weak or the edge case is untested.
- **No coverage**: No test runs this code at all. Same signal as coverage report.
- **Timeout**: Mutation caused an infinite loop. Usually indicates the mutated path is reachable but has no termination check.

**Focus on surviving mutants in**:
1. Boundary conditions (threshold comparisons, off-by-one)
2. State transitions (phase entry/exit logic)
3. Boolean logic (flag checks, guard clauses)

**When to skip**: Targeted audit. Run for phase and pre-publication audits. Scope to changed or critical modules — full mutation runs on a large codebase are slow.

### 2.2 Property-Based Testing

Property-based testing generates hundreds of random inputs and verifies that invariant properties always hold. It finds edge cases humans never think to test.

**Framework**: `fast-check` (~10M weekly npm downloads, TypeScript-native, works with node:test).

```typescript
import fc from "fast-check"
import { describe, it } from "node:test"
import assert from "node:assert/strict"

// Example: threshold logic invariant
it("should never exit when above managementPhaseThreshold", () => {
    fc.assert(
        fc.property(
            fc.integer({ min: 90, max: 100 }),
            fc.boolean(),
            fc.integer({ min: 0, max: 100 }),
            (pct, turnBoundary, steps) => {
                const result = evaluateExitCondition({
                    ...defaults,
                    thresholdPct: pct,
                    turnBoundaryExit: turnBoundary,
                    stepsSinceManagement: steps,
                })
                assert.equal(result.shouldExit, false)
            }
        )
    )
})
```

**Model-based testing for state machines** — fast-check's `fc.commands()` + `fc.modelRun()` is purpose-built for verifying stateful systems:

1. Define a simplified model of the state machine
2. Define Commands (actions the system supports) as classes implementing `fc.Command<Model, Real>`
3. Each Command has `check()` (precondition), `run()` (execute on both model and real, then assert equality)
4. fast-check generates random command sequences and verifies the real system matches the model

This is **exceptionally suited** to state machines with phase transitions, thresholds, and cooldowns. A model-based test suite can discover sequence-dependent bugs that example-based tests miss.

**When to write**: During phase audits when state machine logic has changed. Model-based tests are reusable — write them once, they keep finding bugs as the code evolves.

### 2.3 AST-Based Analysis (ts-morph)

Use AST queries when you need **structural guarantees across files** that reading alone cannot provide.

**When AST analysis adds value**:
- **Rebase/merge operations**: Understanding rename propagation, signature changes, import restructuring. Highest AST value even at small scales.
- **State machine completeness**: Verify all enum/union members have handling in switch/if chains.
- **Config-to-code alignment**: Every config property in the schema reaches code that reads it.
- **Large codebases (100+ files)**: Cross-file reference tracing that agents can't reliably do by reading alone.

**When agent reasoning suffices** (no AST needed):
- Small codebases (<50 files) with straightforward structure — Grep + Read is faster and sufficient.
- Single-file changes with no cross-file impact.
- Logic review within a single function.

**Invocation** (scripts in `scripts/audit/`):
```bash
npx tsx scripts/audit/check-state-completeness.ts
npx tsx scripts/audit/check-config-alignment.ts
npx tsx scripts/audit/check-dead-exports.ts
```

See `references/ast-examples.md` for ts-morph script examples.

### 2.4 Coverage Gap Analysis

After generating a coverage report (Tier 1.8), apply judgment:

1. **Identify critical uncovered modules**: State management, threshold logic, message transformation — these need tests. UI utilities and constants are lower priority.
2. **Identify uncovered branches**: Coverage tools show branch coverage. An if/else with only the `if` branch tested is a specific gap to address.
3. **Cross-reference with SPEC**: If a SPEC section describes behavior and the implementing code has 0% coverage, that's a high-priority gap.
4. **Prioritize by risk**: State machine transitions > data transformation > configuration loading > logging > constants.

---

## Tier 3: Agent Analytical Checks

No external tooling — the agent reads code with a specific analytical lens. These checks catch what automated tools cannot: design intent violations, semantic gaps, and architectural drift.

### 3.1 SPEC-to-Implementation Traceability

**Default approach**: Agent-driven structured review.

**Protocol**:
1. Open the SPEC document (or relevant sections for targeted audit)
2. For each section that specifies behavior:
   a. Identify the requirement (what the code MUST do)
   b. Locate the implementing code (file, function, line range)
   c. Verify the implementation matches the SPEC's intent (not just its letter)
   d. Check whether a test exercises this behavior
   e. Record: `TRACED` (implemented + tested), `IMPLEMENTED` (code exists, no test), `MISSING` (no implementation found), `DIVERGED` (implementation contradicts SPEC)
3. Report findings as a traceability matrix

**What this catches**: Implementation drift (code diverged from SPEC), missing requirements, partial implementations, untested requirements.

**When to run**: Phase audit (sections completed in that phase). Pre-publication (full SPEC).

**Optional upgrade — annotation-based tracing**: Add comments referencing SPEC sections in code (`// SPEC §5.3: management phase entry`). This creates searchable reference points. The `eslint-plugin-traceability` package or the `tracey` tool (Rust, MCP-integrated) can validate annotations against a requirements source. Defer this until the annotation overhead is justified by project scale.

### 3.2 State Machine Completeness

For any module implementing state machine logic:

1. **Enumerate all states**: Find the type/enum defining states. List every member.
2. **Enumerate all transitions**: For each state, identify which transitions are valid.
3. **Verify handling**: Every valid transition has implementing code. Every invalid transition either has an explicit error/guard or is structurally impossible.
4. **Check exhaustiveness**: Switch statements on state types should be exhaustive (TypeScript's `never` check helps, but verify it's actually applied).
5. **Verify test coverage**: Each transition path has at least one test.

**What this catches**: Missing transition handlers, unreachable states, states that can be entered but never exited, untested transitions.

### 3.3 Error Handling Audit

Read each module with the lens: "What happens when things go wrong?"

1. **External calls**: Every call that can fail (file I/O, network, parsing) has error handling.
2. **Invalid input**: Functions that receive external data validate it before processing.
3. **Error propagation**: Errors propagate meaningfully — not silently swallowed, not thrown without context.
4. **Error messages**: Messages are actionable ("Config file not found at {path}" not "Error occurred").
5. **Graceful degradation**: Plugin failures don't crash the host application.

### 3.4 Configuration Completeness

For plugin/configurable systems:

1. **Schema-to-code alignment**: Every property in the config schema (e.g., `icm.schema.json`) reaches code that reads and acts on it.
2. **Default values**: Every config property has a documented default. Defaults are applied consistently (single source, not scattered).
3. **Validation**: Invalid config values produce clear warnings, not silent misbehavior.
4. **Documentation**: Config options are documented in README or schema descriptions.

### 3.5 API Surface Review

For published packages:

1. **Intentional exports**: Every export from the package entry point is intentional public API.
2. **No internal leakage**: Internal utilities, types, or constants are not accidentally exported.
3. **Stable interfaces**: Public function signatures match documented API.
4. **Type exports**: Types needed by consumers are exported. Internal types are not.

### 3.6 Do-No-Harm Code Audit

The code-stage half of the regression-preservation discipline (full framework, defect classes, and anti-patterns: `/pre-implementation-review` §5.5). The design-stage audit verifies the *plan* preserves behavior; this verifies the *implemented diff* preserves it — **empirically**, using the codebase's tests and tools, not analysis alone. Apply as a default lens for any audit of a change to existing code, scaling depth (and whether to commission an independent cross-family checker) to blast radius.

1. **Diff-scoped preservation enumeration + blast-radius footprint** (analytical) — from the actual diff, enumerate every symbol changed/removed and trace its full footprint in the post-change tree; verify every consumer still behaves as before. Then run the preservation table's boundary-first population (defined in `/sub-cp-authoring`) against the shared boundaries the diff touches. Use AST/ts-morph (§2.3) for footprint at scale; Grep+Read for small diffs. Carry forward the full **preservation table** from the design-stage audit as the checklist.
2. **Regression test execution** (§1.3, preservation lens) — the existing suite is the primary empirical preservation check, but verify it actually covers each preservation-table item. Where an item has no test, the diff is *unverified* for regression there — add a regression test (the preservation table tells you what).
3. **Mutation + coverage on the blast radius** (§2.1, §2.4) — run mutation testing scoped to the changed modules AND their immediate consumers; surviving mutants on preserved-behavior paths mean weak regression protection.
4. **Independent unanchored checker + verdict** — for high-blast-radius changes, as in the design stage, an agent not invested in the implementation runs the verification; produce the verdict; fix → re-audit to CLEAN.

**Input artifact:** the preservation table from the design-stage do-no-harm audit. Each preservation-table item → is there a passing regression test / killed mutant proving it survived the implementation, across any set the row states? Record the result, and the set the evidence actually covers, in the audit report (see Reporting Results). Closure follows `/sub-cp-authoring`: evidence for part of a stated set leaves the rest unestablished.

### 3.7 Efficiency-Fit Code Audit

The code-stage half of `/pre-implementation-review` §5.6 (questions, report, worked example). Code gives firmer evidence: actual sizes, the normal-use cost it imposes (probes, locks, enumerations, waits), and tests or mutants that show what each mechanism protects. A recommended cut or simplification changes the approved design: report it with its removal risk, and route it as a CP amendment or follow-up with its own re-test, not as an edit inside the audit.

---

## Reporting Results

Structure audit findings as:

```markdown
## Audit Report: [Scope Description]
Audit scale: [Targeted | Phase | Pre-Publication]
Date: [YYYY-MM-DD]

### Environment
| Item | Value |
|------|-------|
| Node.js | [node -v] |
| TypeScript | [tsc -v] |
| Platform | [OS + arch] |

### Tier 1: Automated Checks
| Check | Result | Findings |
|-------|--------|----------|
| tsc --noEmit | PASS/FAIL | [details if FAIL] |
| npm test | PASS/FAIL (N passed, N failed) | [failures] |
| Build | PASS/FAIL | [details if FAIL] |
| format:check | PASS/FAIL | [files with issues] |
| ESLint | PASS/FAIL (N warnings) | [list warnings] |
| Knip | PASS/FAIL | [unused items found] |
| madge --circular | PASS/FAIL | [cycles found] |
| c8 coverage | N% lines, N% branches | [critical gaps] |
| npm audit | N vulnerabilities | [severity breakdown] |

For checks where a tool is not installed, mark as NOT INSTALLED.
For checks intentionally skipped at this audit scale, mark as SKIPPED with reason.

### Tier 2: Semi-Automated Analysis
[Mutation score, AST findings, coverage gap analysis]

### Tier 3: Agent Analytical Review
[SPEC traceability matrix, state machine findings, error handling gaps]

### Do-No-Harm Preservation (changes to existing code)
| Preservation-table item | Footprint / interaction path verified | Regression test / killed mutant | Preserved? |
|---|---|---|---|
| … | Y/N | test name or mutant id | Y / N / AT-RISK |
Verdict: CLEAN / ISSUES (with severity-rated regression risks; name any accepted residual and link its Design Decision)

### Efficiency Fit (changes to mechanisms or their ordinary-use costs; a sentence may suffice for a small change)
| Mechanism | Provides or protects · how real | Size · normal-use cost | Disposition | Risk of the disposition |
|---|---|---|---|---|
| … | … | … | keep / simplify / consolidate / cut / add | … |

### Recommendations
[Prioritized list: MUST FIX / SHOULD FIX / CONSIDER]
```

Classify findings by severity:
- **MUST FIX**: Blocks release. Type errors, security vulnerabilities, missing critical test coverage, SPEC violations.
- **SHOULD FIX**: Address before next phase. Surviving mutants in critical paths, dead code, complexity hotspots.
- **CONSIDER**: Improve over time. Coverage gaps in low-risk code, style inconsistencies, optional tooling upgrades.

---

## Relationship to Other Skills

- `/pre-implementation-review` — the design-stage counterpart. The Do-No-Harm Code Audit (§3.6) is the code-stage half of the discipline whose framework lives in `/pre-implementation-review` §5.5; the preservation table carries between them.
- `/sub-cp-authoring` — CPs define WHAT to implement. This skill validates the implementation AFTER.
- `/spec-dev` — SPEC defines requirements. Tier 3.1 traces implementations back to SPEC.
- `/sub-acf-workflows` — Multi-agent audit orchestration. Parallel Associate audits are a Tier 3 pattern (run 2-3 Associates on the same code with different analytical lenses).
