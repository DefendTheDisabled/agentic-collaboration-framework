# Tier 1 Automated Checks — per-check detail

Moved unchanged from `SKILL.md` Tier 1 during a review-efficiency change; the table there is the summary. Commands assume a TypeScript/npm project; use the project's own equivalents.

### 1.1 Type Checking

```bash
npm run typecheck    # or: npx tsc --noEmit
```

**Expected output**: Clean exit (no errors). Warnings are acceptable but review them.
**What it catches**: Type errors, missing imports, incorrect assignments, nullability violations.
**When to skip**: Never. This is the foundation.

### 1.2 Build Verification

```bash
npm run build
```

**Expected output**: Clean compilation to `dist/`. Verify output files exist and are non-empty.
**What it catches**: Build configuration issues, missing exports, declaration generation failures.
**When to skip**: Targeted audit of non-exported code.

### 1.3 Tests

```bash
npm test
```

**Expected output**: All tests pass. Zero failures.
**What it catches**: Logic errors, regressions, broken contracts between modules.
**When to skip**: Never. If tests fail, stop and fix before proceeding — all subsequent checks assume correct behavior.

### 1.4 Format Check (Prettier)

```bash
npm run format:check
```

**Expected output**: All files formatted correctly.
**What it catches**: Formatting inconsistencies that slipped past pre-commit hooks or were introduced during merge/rebase.
**When to skip**: Targeted audit where formatting is not in question. Always run for phase and pre-publication audits.

### 1.5 Linting (ESLint Type-Aware)

```bash
npx eslint . --max-warnings 0
```

**Expected output**: Zero errors, zero warnings. If warnings exist, review each — they are likely real issues.
**What it catches**:
- **Floating promises** (`no-floating-promises`) — the single most common async bug
- **Unsafe `any` propagation** (`no-unsafe-assignment`, `no-unsafe-return`) — type safety erosion
- **Strict boolean expressions** (`strict-boolean-expressions`) — truthy checks on non-booleans
- **Unused variables** (`no-unused-vars`) — dead code within files
- **Missing await** (`no-misused-promises`) — promises used where values expected
- **Complexity** (`complexity` rule) — functions too branchy to reason about safely

**When to skip**: Never once ESLint is configured. This catches what tsc cannot.

**Interpreting results**: ESLint errors are almost always real bugs. If a rule produces false positives in a specific context, suppress with inline `// eslint-disable-next-line` plus a comment explaining why — never disable rules globally without deliberation.

### 1.6 Dead Code Detection (Knip)

```bash
npx knip
```

**Expected output**: Report of unused files, unused exports, unused dependencies, unlisted dependencies.
**What it catches**:
- Exports that nothing imports (dead public API surface)
- Dependencies in package.json never used in code
- Files not reachable from entry points
- Missing dependencies (imported but not declared)

**When to skip**: Targeted audit of internal-only changes.

**Interpreting results**: Knip occasionally flags false positives on dynamic imports or plugin-convention files. Review each finding — most are real. Configure `knip.json` to ignore known dynamic patterns.

### 1.7 Circular Dependency Check

```bash
npx madge --circular --extensions ts lib/
```

**Expected output**: "No circular dependency found" or a list of cycle paths.
**What it catches**: Import cycles that cause initialization-order bugs, tight architectural coupling.
**When to skip**: Targeted audit that didn't change import structure.

**Interpreting results**: Any circular dependency in a plugin architecture is a design smell. Cycles between state management and hooks are particularly dangerous — they can cause undefined-at-runtime errors that only manifest under specific import orderings.

### 1.8 Code Coverage

```bash
npx c8 --all --include "lib/**/*.ts" --include "index.ts" node --import tsx --test tests/*.test.ts
npx c8 report --reporter=text
```

**Expected output**: Per-file coverage table (lines, branches, functions, statements).
**What it catches**: Code paths with zero test coverage. The `--all` flag ensures untested files show 0% rather than being invisible.

**When to skip**: Targeted audit that didn't change testable logic.

**Interpreting results**: Coverage is a necessary-but-insufficient metric. 100% coverage with weak assertions catches nothing. Use coverage to identify UNTESTED code — then prioritize testing by risk (state machine logic > utility functions > constants). Coverage below 50% on critical modules (state, control flow, persistence) warrants investigation.

### 1.9 Dependency Security Audit

```bash
npm audit
```

**Expected output**: Vulnerability report by severity (critical, high, moderate, low).
**What it catches**: Known CVEs in direct and transitive dependencies.
**When to skip**: Targeted audit of code-only changes. Always run for pre-publication.
