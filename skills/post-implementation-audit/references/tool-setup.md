# Tool Setup Reference — Post-Implementation Audit

First-time setup guide. Run these once per project. After setup, use the audit protocol in SKILL.md.

---

## 1. ESLint with Type-Aware Rules

### Install

```bash
npm install --save-dev eslint @eslint/js @typescript-eslint/parser @typescript-eslint/eslint-plugin eslint-config-prettier
```

### Configuration — ESLint v9 Flat Config

Create `eslint.config.mjs` in the project root:

```javascript
import eslint from "@eslint/js"
import tseslint from "@typescript-eslint/eslint-plugin"
import tsparser from "@typescript-eslint/parser"
import prettier from "eslint-config-prettier"

export default [
    // Global ignores
    {
        ignores: ["dist/", "node_modules/", "scripts/", "tests/"],
    },

    // Base recommended rules
    eslint.configs.recommended,

    // TypeScript type-aware rules
    {
        files: ["**/*.ts"],
        languageOptions: {
            parser: tsparser,
            parserOptions: {
                project: "./tsconfig.json",
                tsconfigRootDir: import.meta.dirname,
                ecmaVersion: 2022,
                sourceType: "module",
            },
        },
        plugins: {
            "@typescript-eslint": tseslint,
        },
        rules: {
            // --- Bug prevention (highest value) ---

            // Catch unawaited promises — the #1 async bug class
            "@typescript-eslint/no-floating-promises": "error",

            // Prevent promises used where values expected
            "@typescript-eslint/no-misused-promises": "error",

            // Block unsafe `any` propagation through assignments
            "@typescript-eslint/no-unsafe-assignment": "warn",
            "@typescript-eslint/no-unsafe-return": "warn",
            "@typescript-eslint/no-unsafe-argument": "warn",
            "@typescript-eslint/no-unsafe-member-access": "warn",

            // Prevent truthy checks on non-boolean types (0, "", null confusion)
            "@typescript-eslint/strict-boolean-expressions": "warn",

            // Prefer ?? over || to avoid falsy-value bugs
            "@typescript-eslint/prefer-nullish-coalescing": "warn",

            // Catch unnecessary type assertions
            "@typescript-eslint/no-unnecessary-type-assertion": "error",

            // --- Code quality ---

            // Unused variables (with _ prefix exception)
            "@typescript-eslint/no-unused-vars": [
                "error",
                {
                    argsIgnorePattern: "^_",
                    varsIgnorePattern: "^_",
                    caughtErrorsIgnorePattern: "^_",
                },
            ],

            // Complexity ceiling — functions above 15 need refactoring
            complexity: ["warn", 15],

            // No explicit `any` — use `unknown` instead
            "@typescript-eslint/no-explicit-any": "warn",

            // Disable base rules that conflict with TS versions
            "no-unused-vars": "off",
            "no-undef": "off",
        },
    },

    // Prettier compatibility — MUST be last
    prettier,
]
```

**Important**: Type-aware rules (`no-floating-promises`, `no-misused-promises`, `strict-boolean-expressions`) require `parserOptions.project` pointing to `tsconfig.json`. Without this, these rules will error or lose type-aware behavior — either way, they miss the bugs they exist to catch.

### npm script

```json
{
    "scripts": {
        "lint": "eslint . --max-warnings 0",
        "lint:fix": "eslint . --fix"
    }
}
```

**Note on `--max-warnings 0`**: Without this flag, warnings accumulate silently. With it, any warning blocks the check — forcing explicit decisions about each finding (fix it or suppress it with a comment).

---

## 2. Code Coverage (c8)

### Install

```bash
npm install --save-dev c8
```

### npm scripts

```json
{
    "scripts": {
        "test:coverage": "c8 --all --include \"lib/**/*.ts\" --include \"index.ts\" node --import tsx --test tests/*.test.ts",
        "test:coverage:report": "c8 report --reporter=text --reporter=html",
        "test:coverage:check": "c8 check-coverage --lines 50 --branches 50 --functions 50"
    }
}
```

### Key flags

- `--all`: Include files with 0% coverage in the report. Without this, untested files are invisible — the coverage number looks better than reality.
- `--include`: Scope to source files only (exclude tests, scripts, dist).
- `--reporter=text`: Console table output — agents read this directly.
- `--reporter=html`: Browser-viewable report at `coverage/index.html`.

### Threshold guidance

Start with low thresholds and raise them as coverage improves:
- **Initial**: 50% lines, 50% branches (acknowledge the gap, don't block on it)
- **After test expansion**: 70% lines, 60% branches
- **Pre-publication target**: 80% lines, 70% branches

c8 supports source maps automatically — TypeScript coverage maps back to `.ts` files, not compiled `.js`.

---

## 3. Dead Code Detection (Knip)

### Install

```bash
npm install --save-dev knip
```

### Configuration

Knip auto-detects most project conventions. For explicit configuration, create `knip.json` in the project root:

```json
{
    "$schema": "https://unpkg.com/knip@latest/schema.json",
    "entry": ["index.ts"],
    "project": ["lib/**/*.ts", "index.ts"],
    "ignore": ["dist/**", "scripts/**"],
    "ignoreDependencies": [
        "@opencode-ai/plugin"
    ]
}
```

**`ignoreDependencies`**: Peer dependencies and dynamically-used packages may appear as false positives. Add them here after verifying they are actually used.

### npm script

```json
{
    "scripts": {
        "knip": "knip"
    }
}
```

### Interpreting output

Knip reports categories:
- **Unused files**: Not imported by anything reachable from entry points
- **Unused exports**: Exported but never imported elsewhere
- **Unused dependencies**: In package.json but never imported in source
- **Unlisted dependencies**: Imported in source but not in package.json

Review each finding. Most are real. Configure ignores only for verified false positives.

---

## 4. Circular Dependency Detection (madge)

### Install

```bash
npm install --save-dev madge
```

### npm script

```json
{
    "scripts": {
        "circular": "madge --circular --extensions ts lib/"
    }
}
```

### Configuration for TypeScript

If madge has trouble resolving TS paths, add a `.madgerc` file:

```json
{
    "tsConfig": "./tsconfig.json",
    "detectiveOptions": {
        "ts": {
            "skipTypeImports": true
        }
    }
}
```

`skipTypeImports: true` ignores `import type` statements — type-only imports cannot cause circular runtime issues.

---

## 5. Property-Based Testing (fast-check)

### Install

```bash
npm install --save-dev fast-check
```

### Integration

fast-check works with Node's built-in test runner. No additional configuration needed:

```typescript
import fc from "fast-check"
import { describe, it } from "node:test"
import assert from "node:assert/strict"

describe("my function properties", () => {
    it("invariant holds for all inputs", () => {
        fc.assert(
            fc.property(
                fc.integer(),
                fc.string(),
                (num, str) => {
                    // Assert properties that must hold for ALL inputs
                    const result = myFunction(num, str)
                    assert.equal(typeof result, "string")
                }
            )
        )
    })
})
```

### Configuration

fast-check defaults to 100 random runs per property. Increase for critical tests:

```typescript
fc.assert(
    fc.property(fc.integer(), (n) => {
        // ...
    }),
    { numRuns: 1000, verbose: true }
)
```

The `verbose` flag shows generated inputs on failure — invaluable for debugging.

---

## 6. AST Analysis (ts-morph)

### Install

```bash
npm install --save-dev ts-morph
```

### Script location

Create `scripts/audit/` directory for reusable audit scripts:

```
scripts/
  audit/
    check-state-completeness.ts
    check-config-alignment.ts
    check-dead-exports.ts
```

### Invocation

```bash
npx tsx scripts/audit/check-state-completeness.ts
```

See `references/ast-examples.md` for complete script examples.

---

## 7. Mutation Testing (Stryker)

### Install

```bash
npm install --save-dev @stryker-mutator/core @stryker-mutator/typescript-checker
```

### Configuration

Create `stryker.config.json` in the project root:

```json
{
    "$schema": "https://raw.githubusercontent.com/stryker-mutator/stryker/master/packages/core/schema/stryker-core.json",
    "mutate": [
        "lib/**/*.ts",
        "!lib/**/*.test.ts",
        "!lib/prompts/**/*.ts",
        "index.ts"
    ],
    "testRunner": "command",
    "commandRunner": {
        "command": "node --import tsx --test tests/*.test.ts"
    },
    "checkers": ["typescript"],
    "tsconfigFile": "tsconfig.json",
    "reporters": ["html", "clear-text", "progress"],
    "htmlReporter": {
        "fileName": "reports/mutation/index.html"
    },
    "thresholds": {
        "high": 80,
        "low": 60,
        "break": 50
    },
    "concurrency": 4,
    "timeoutMS": 30000,
    "incremental": true,
    "incrementalFile": ".stryker-tmp/incremental.json"
}
```

### Key configuration choices

- **`testRunner: "command"`**: ICM uses Node's built-in test runner, not Jest/Vitest. The command runner works but loses per-test coverage analysis. If the test suite migrates to Vitest in the future, switch to `@stryker-mutator/vitest-runner` for better performance.
- **`checkers: ["typescript"]`**: Filter out mutations that create type errors before running tests against them. Prevents noise from type-invalid mutants.
- **`incremental: true`**: Reuse previous results. Only re-test mutants in changed files. Essential for CI.
- **`mutate` excludes prompts**: Prompt `.ts` files (compiled from `.md`) contain string content, not logic. Mutating strings is noisy and uninformative.

### npm scripts

```json
{
    "scripts": {
        "test:mutate": "stryker run",
        "test:mutate:critical": "stryker run --mutate \"lib/state/**/*.ts\"",
        "test:mutate:incremental": "stryker run --incremental"
    }
}
```

### Performance guidance

Full mutation testing on 48 files will be slow (potentially 5-15 minutes). Strategies:
- **Scope to critical modules**: `--mutate "lib/state/**/*.ts"` for state machine logic
- **Use incremental mode**: Only re-tests changed files
- **Run in CI nightly**, not on every PR
- **Run scoped on PR**: Mutate only changed files

---

## 8. Complete package.json Scripts Section

After all tools are installed, the scripts section should include:

```json
{
    "scripts": {
        // preserve your project-specific dev, build, clean, generate scripts
        "build": "npm run clean && tsc",
        "clean": "rm -rf dist",
        "format": "prettier --write .",
        "format:check": "prettier --check .",
        "typecheck": "npm run generate:prompts && tsc --noEmit",
        "test": "node --import tsx --test tests/*.test.ts",
        "lint": "eslint . --max-warnings 0",
        "lint:fix": "eslint . --fix",
        "knip": "knip",
        "circular": "madge --circular --extensions ts lib/",
        "test:coverage": "c8 --all --include \"lib/**/*.ts\" --include \"index.ts\" node --import tsx --test tests/*.test.ts",
        "test:coverage:report": "c8 report --reporter=text --reporter=html",
        "test:coverage:check": "c8 check-coverage --lines 50 --branches 50 --functions 50",
        "test:mutate": "stryker run",
        "test:mutate:critical": "stryker run --mutate \"lib/state/**/*.ts\"",
        "audit": "npm run typecheck && npm run test && npm run format:check && npm run lint && npm run knip && npm run circular && npm run test:coverage",
        "audit:full": "npm run audit && npm run test:mutate:critical"
    }
}
```

The `audit` script chains all Tier 1 automated checks (typecheck, tests, format, lint, dead code, circular deps, coverage). The `audit:full` script adds Tier 2 mutation testing on critical modules.

**Note**: JSON does not support comments. The `// preserve your project-specific...` line above is illustrative — remove it and keep your existing `dev`, `generate:prompts`, and other project-specific scripts when adding these entries.

---

## 9. .gitignore Additions

Add these to `.gitignore` for audit tool artifacts:

```
# Coverage
coverage/

# Mutation testing
reports/
.stryker-tmp/

# ESLint cache
.eslintcache
```
