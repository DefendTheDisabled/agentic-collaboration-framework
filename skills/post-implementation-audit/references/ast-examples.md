# AST Analysis Examples — ts-morph Scripts

Reusable audit scripts for `scripts/audit/`. Each is a standalone script runnable via `npx tsx scripts/audit/<name>.ts`.

All scripts follow the same pattern: create a ts-morph Project from `tsconfig.json`, query the AST, report findings to stdout.

---

## When AST Analysis Adds Value

**At any scale — rebase/merge operations**: AST provides structural diff understanding that text diffs cannot. After a rebase from upstream, an AST query can answer: "Did every renamed function get updated at all call sites?" or "Did the new parameter get threaded through all callers?" Text-based grep is fragile for this — AST understands scope, type, and reference chains.

**Small codebases (~50 files)**: Agent reasoning + Grep/Read is sufficient for most structural checks. Use AST scripts for recurring checks you want to automate (state machine completeness, config alignment) — the investment in writing the script pays off through repeated execution.

**Large codebases (100+ files)**: AST queries provide cross-file structural guarantees that agents cannot get by reading alone. Finding all callers of a function, all implementors of an interface, or all locations that access a specific property — these require the Language Service that ts-morph wraps.

---

## 1. State Machine Completeness Check

Verifies that every member of a union type or enum used as a state discriminant has handling in switch statement exhaustiveness checks.

```typescript
// scripts/audit/check-state-completeness.ts
import { Project, SyntaxKind, Node } from "ts-morph"

const project = new Project({ tsConfigFilePath: "tsconfig.json" })

// Configure: type names that represent states, and files that handle them
const STATE_TYPES = ["ManagementPhase", "ExitTier", "InjectionMode"]

for (const typeName of STATE_TYPES) {
    // Find the type declaration
    const typeDecl = project
        .getSourceFiles()
        .flatMap((f) => [...f.getTypeAliases(), ...f.getEnums()])
        .find((t) => t.getName() === typeName)

    if (!typeDecl) {
        console.log(`WARNING: Type '${typeName}' not found in project`)
        continue
    }

    // Extract union members (for type aliases) or enum members
    let members: string[] = []
    if (Node.isTypeAliasDeclaration(typeDecl)) {
        const typeNode = typeDecl.getTypeNode()
        if (typeNode && Node.isUnionTypeNode(typeNode)) {
            members = typeNode
                .getTypeNodes()
                .map((t) => t.getText())
                .map((t) => t.replace(/['"]/g, ""))
        }
    } else if (Node.isEnumDeclaration(typeDecl)) {
        members = typeDecl.getMembers().map((m) => m.getName())
    }

    if (members.length === 0) {
        console.log(`WARNING: No members found for '${typeName}'`)
        continue
    }

    console.log(`\n=== ${typeName} (${members.length} members) ===`)
    console.log(`Members: ${members.join(", ")}`)

    // Find all switch statements that switch on a variable of this type
    const switchStatements = project
        .getSourceFiles()
        .flatMap((f) => f.getDescendantsOfKind(SyntaxKind.SwitchStatement))

    for (const switchStmt of switchStatements) {
        const expr = switchStmt.getExpression()
        const exprType = expr.getType().getText()

        // Check if this switch operates on our state type
        if (!exprType.includes(typeName)) continue

        const file = switchStmt.getSourceFile().getBaseName()
        const line = switchStmt.getStartLineNumber()
        const cases = switchStmt
            .getCaseBlock()
            .getClauses()
            .filter((c) => Node.isCaseClause(c))
            .map((c) => {
                const caseClause = c as any
                return caseClause.getExpression()?.getText()?.replace(/['"]/g, "") ?? ""
            })
            .filter(Boolean)

        const hasDefault = switchStmt
            .getCaseBlock()
            .getClauses()
            .some((c) => Node.isDefaultClause(c))

        const missing = members.filter(
            (m) => !cases.some((c) => c.includes(m))
        )

        if (missing.length > 0) {
            console.log(
                `\n  ${file}:${line} — INCOMPLETE switch on ${typeName}`
            )
            console.log(`  Handled: ${cases.join(", ")}`)
            console.log(`  Missing: ${missing.join(", ")}`)
            console.log(`  Has default clause: ${hasDefault}`)
        } else {
            console.log(`\n  ${file}:${line} — OK (all ${members.length} cases handled)`)
        }
    }
}
```

**What it catches**: Missing cases in switch statements on state types. A state added to the type but not handled in a switch will be reported. The `default` clause check warns if exhaustiveness relies on a catch-all rather than explicit handling.

---

## 2. Configuration Schema-to-Code Alignment

Verifies that every property defined in a JSON schema file is actually read somewhere in the source code.

```typescript
// scripts/audit/check-config-alignment.ts
import { Project, SyntaxKind } from "ts-morph"
import { readFileSync } from "fs"

const project = new Project({ tsConfigFilePath: "tsconfig.json" })

// Load the config schema
const schemaPath = "icm.schema.json"
const schema = JSON.parse(readFileSync(schemaPath, "utf-8"))

// Extract all property names from schema (recursively)
function extractProperties(
    obj: any,
    prefix = ""
): { path: string; description: string }[] {
    const results: { path: string; description: string }[] = []
    if (obj.properties) {
        for (const [key, value] of Object.entries(obj.properties) as [
            string,
            any,
        ][]) {
            const path = prefix ? `${prefix}.${key}` : key
            results.push({ path, description: value.description || "" })
            if (value.properties) {
                results.push(...extractProperties(value, path))
            }
        }
    }
    return results
}

const schemaProperties = extractProperties(schema)
console.log(`=== Config Schema Alignment (${schemaProperties.length} properties) ===`)
console.log(`NOTE: Results are candidates requiring manual verification.\n`)

// For each property, search for usage in source files
for (const prop of schemaProperties) {
    const leafName = prop.path.split(".").pop()!

    // Search for property access patterns: config.X, options.X, .X =, ["X"]
    let found = false
    const locations: string[] = []

    for (const sourceFile of project.getSourceFiles()) {
        const text = sourceFile.getFullText()

        // Simple heuristic: look for the property name as an identifier
        // in property access expressions
        const propertyAccesses = sourceFile
            .getDescendantsOfKind(SyntaxKind.PropertyAccessExpression)
            .filter((pa) => pa.getName() === leafName)

        if (propertyAccesses.length > 0) {
            found = true
            locations.push(
                `${sourceFile.getBaseName()}:${propertyAccesses[0].getStartLineNumber()}`
            )
        }

        // Also check string literals (for dynamic access like config["key"])
        const stringLiterals = sourceFile
            .getDescendantsOfKind(SyntaxKind.StringLiteral)
            .filter((sl) => sl.getLiteralText() === leafName)

        if (stringLiterals.length > 0) {
            found = true
            locations.push(
                `${sourceFile.getBaseName()}:${stringLiterals[0].getStartLineNumber()} (string)`
            )
        }
    }

    if (!found) {
        console.log(`CANDIDATE UNUSED: ${prop.path}`)
        if (prop.description) console.log(`        "${prop.description}"`)
    } else {
        console.log(`OK:     ${prop.path} → ${locations.slice(0, 3).join(", ")}`)
    }
}
```

**What it catches**: Config properties defined in the schema but never read in code (dead config), and confirms where each property is consumed. After adding a new config option, run this to verify the code actually uses it.

**Limitations**: Heuristic-based — deeply nested property access or destructured config objects may not match. The script catches the common cases; edge cases need manual verification.

---

## 3. Dead Export Detection

Finds exports that are never imported by another file in the project. Complements Knip with AST-level precision.

```typescript
// scripts/audit/check-dead-exports.ts
import { Project, Node, SyntaxKind } from "ts-morph"

const project = new Project({ tsConfigFilePath: "tsconfig.json" })

console.log("=== Dead Export Detection ===\n")

let totalExports = 0
let deadExports = 0

for (const sourceFile of project.getSourceFiles()) {
    const filePath = sourceFile.getBaseName()

    // Skip the main entry point — its exports ARE the public API
    if (filePath === "index.ts") continue

    // Get all exported declarations
    const exported = [
        ...sourceFile.getExportedDeclarations().entries(),
    ]

    for (const [name, declarations] of exported) {
        totalExports++

        for (const decl of declarations) {
            // Find all references to this declaration
            const refs = (decl as any).findReferencesAsNodes?.()
            if (!refs) continue

            // Filter out self-references (the declaration itself and its file)
            const externalRefs = refs.filter(
                (ref: any) =>
                    ref.getSourceFile().getFilePath() !==
                    sourceFile.getFilePath()
            )

            // Split external refs into test-only and production
            const testRefs = externalRefs.filter((ref: any) =>
                ref.getSourceFile().getFilePath().includes("test")
            )
            const productionRefs = externalRefs.filter((ref: any) =>
                !ref.getSourceFile().getFilePath().includes("test")
            )

            if (productionRefs.length === 0) {
                deadExports++
                const line = decl.getStartLineNumber()
                const kind = decl.getKindName()

                if (testRefs.length > 0) {
                    console.log(`TEST-ONLY: ${filePath}:${line} — export ${kind} '${name}'`)
                    console.log(`      (referenced in ${testRefs.length} test file(s) only — consider making non-exported)`)
                } else {
                    console.log(`DEAD: ${filePath}:${line} — export ${kind} '${name}'`)
                }
            }
        }
    }
}

console.log(`\nTotal: ${totalExports} exports, ${deadExports} dead (${((deadExports / totalExports) * 100).toFixed(1)}%)`)
```

**What it catches**: Exports that nothing else imports — dead public API surface. The test-only check is particularly useful: if an export is only used in tests, it should probably be a non-exported function tested via its public callers.

**Note**: This uses the TypeScript Language Service (`findReferencesAsNodes`) which requires a full project load. For projects with many files, this is slower than Knip but more precise — it understands re-exports, barrel files, and type-level references.

---

## 4. Rebase Structural Diff Analysis

After rebasing onto upstream changes, verify that structural changes propagated correctly. This is where AST provides the most value at any project scale — text diffs show WHAT changed, AST analysis shows WHETHER the change is complete.

```typescript
// scripts/audit/check-rebase-integrity.ts
// Run after a rebase to verify structural consistency
import { Project, SyntaxKind, Node } from "ts-morph"

const project = new Project({ tsConfigFilePath: "tsconfig.json" })

console.log("=== Post-Rebase Structural Integrity ===\n")

// 1. Find all functions/methods and check for parameter mismatches at call sites
console.log("--- Parameter Count Consistency ---")
for (const sourceFile of project.getSourceFiles()) {
    const functions = [
        ...sourceFile.getFunctions(),
        ...sourceFile
            .getClasses()
            .flatMap((c) => c.getMethods()),
    ]

    for (const fn of functions) {
        const params = fn.getParameters()
        const requiredParams = params.filter(
            (p) => !p.isOptional() && !p.hasInitializer()
        )

        // Find all call sites
        const refs = fn.findReferencesAsNodes()
        for (const ref of refs) {
            const parent = ref.getParent()
            if (parent && Node.isCallExpression(parent)) {
                const args = parent.getArguments()
                if (args.length < requiredParams.length) {
                    console.log(
                        `MISMATCH: ${sourceFile.getBaseName()}:${fn.getStartLineNumber()} ` +
                        `'${fn.getName()}' has ${requiredParams.length} required params, ` +
                        `but called with ${args.length} args at ` +
                        `${ref.getSourceFile().getBaseName()}:${ref.getStartLineNumber()}`
                    )
                }
            }
        }
    }
}

// 2. Find unresolved references (imports that don't resolve)
console.log("\n--- Unresolved Imports ---")
for (const sourceFile of project.getSourceFiles()) {
    const imports = sourceFile.getImportDeclarations()
    for (const imp of imports) {
        const moduleSpecifier = imp.getModuleSpecifierValue()
        const resolvedFile = imp.getModuleSpecifierSourceFile()

        // Skip external packages (bare specifiers like "zod", "fuzzball", etc.)
        if (!moduleSpecifier.startsWith(".") && !moduleSpecifier.startsWith("/")) continue

        if (!resolvedFile) {
            console.log(
                `UNRESOLVED: ${sourceFile.getBaseName()}:${imp.getStartLineNumber()} ` +
                `— cannot resolve '${moduleSpecifier}'`
            )
        }

        // Check named imports resolve to actual exports
        for (const named of imp.getNamedImports()) {
            const name = named.getName()
            if (resolvedFile) {
                const exportedDecls = resolvedFile.getExportedDeclarations()
                if (!exportedDecls.has(name)) {
                    console.log(
                        `MISSING EXPORT: ${sourceFile.getBaseName()}:${named.getStartLineNumber()} ` +
                        `imports '${name}' from '${moduleSpecifier}', but it is not exported`
                    )
                }
            }
        }
    }
}

// 3. Check for type errors the compiler might catch but with more context
console.log("\n--- Diagnostic Summary ---")
const diagnostics = project.getPreEmitDiagnostics()
if (diagnostics.length === 0) {
    console.log("No type errors detected.")
} else {
    console.log(`${diagnostics.length} diagnostic(s):`)
    for (const diag of diagnostics.slice(0, 20)) {
        const file = diag.getSourceFile()?.getBaseName() ?? "unknown"
        const line = diag.getLineNumber() ?? "?"
        const msg = diag.getMessageText()
        const msgText =
            typeof msg === "string" ? msg : (msg as any).getMessageText?.() ?? String(msg)
        console.log(`  ${file}:${line} — ${msgText}`)
    }
    if (diagnostics.length > 20) {
        console.log(`  ... and ${diagnostics.length - 20} more`)
    }
}
```

**What it catches after a rebase**:
- Functions whose signatures changed upstream but whose call sites in ICM code still pass old argument counts
- Imports that reference names that no longer exist in the upstream module (renamed exports)
- Modules that moved or were removed but are still imported

**When to run**: After any rebase from upstream, after merging branches with structural changes, or after large-scale renames.

---

## 5. Interface Implementation Audit

Verify that TypeScript interfaces declared in the project have at least one concrete implementation, and that implementors satisfy all required members.

```typescript
// scripts/audit/check-interface-implementations.ts
import { Project, Node, SyntaxKind } from "ts-morph"

const project = new Project({ tsConfigFilePath: "tsconfig.json" })

console.log("=== Interface Implementation Audit ===\n")

for (const sourceFile of project.getSourceFiles()) {
    const interfaces = sourceFile.getInterfaces().filter((i) => i.isExported())

    for (const iface of interfaces) {
        const name = iface.getName()
        const members = iface.getProperties().map((p) => p.getName())
        const methods = iface.getMethods().map((m) => m.getName())

        // Find implementations via reference search
        const refs = iface.findReferencesAsNodes()
        const implementors = refs.filter((ref) => {
            const parent = ref.getParent()
            // Check for `implements X` clauses
            if (parent && Node.isExpressionWithTypeArguments(parent)) {
                const heritage = parent.getParent()
                if (heritage && Node.isHeritageClause(heritage)) {
                    return true
                }
            }
            // Check for type annotations on object literals
            return false
        })

        if (implementors.length === 0 && (members.length > 0 || methods.length > 0)) {
            console.log(
                `NO IMPL: ${sourceFile.getBaseName()} — interface '${name}' ` +
                `(${members.length} props, ${methods.length} methods) has no detected implementors`
            )
        } else {
            console.log(
                `OK:      ${sourceFile.getBaseName()} — '${name}' ` +
                `(${implementors.length} implementor(s))`
            )
        }
    }
}
```

---

## 6. Complexity Hotspot Report

Identify functions with high branching complexity — candidates for refactoring or extra test attention.

```typescript
// scripts/audit/check-complexity.ts
import { Project, SyntaxKind, Node, type FunctionDeclaration, type MethodDeclaration } from "ts-morph"

const project = new Project({ tsConfigFilePath: "tsconfig.json" })
const THRESHOLD = 10

interface ComplexityResult {
    file: string
    name: string
    line: number
    complexity: number
}

const results: ComplexityResult[] = []

for (const sourceFile of project.getSourceFiles()) {
    // Collect named functions, class methods, and arrow/function-expression variables
    const functions: { node: Node; name: string }[] = [
        ...sourceFile.getFunctions().map((f) => ({ node: f, name: f.getName() || "(anonymous)" })),
        ...sourceFile.getClasses().flatMap((c) =>
            c.getMethods().map((m) => ({ node: m, name: `${c.getName()}.${m.getName()}` }))
        ),
        ...sourceFile.getVariableDeclarations()
            .filter((v) => {
                const init = v.getInitializer()
                return init && (Node.isArrowFunction(init) || Node.isFunctionExpression(init))
            })
            .map((v) => ({ node: v.getInitializerOrThrow(), name: v.getName() })),
    ]

    for (const { node: fn, name: fnName } of functions) {
        // Count branching constructs (simplified cyclomatic complexity)
        let complexity = 1 // base path
        complexity += fn.getDescendantsOfKind(SyntaxKind.IfStatement).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.ConditionalExpression).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.SwitchStatement).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.ForStatement).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.ForInStatement).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.ForOfStatement).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.WhileStatement).length
        complexity += fn.getDescendantsOfKind(SyntaxKind.CatchClause).length
        // Count logical operators (&&, ||, ??)
        complexity += fn.getDescendantsOfKind(SyntaxKind.BinaryExpression)
            .filter((b) => {
                const op = b.getOperatorToken().getKindName()
                return ["AmpersandAmpersandToken", "BarBarToken", "QuestionQuestionToken"].includes(op)
            }).length

        results.push({
            file: sourceFile.getBaseName(),
            name: fnName,
            line: fn.getStartLineNumber(),
            complexity,
        })
    }
}

// Sort by complexity descending
results.sort((a, b) => b.complexity - a.complexity)

console.log("=== Complexity Hotspots ===\n")
console.log(`Threshold: ${THRESHOLD}\n`)

const hotspots = results.filter((r) => r.complexity >= THRESHOLD)
if (hotspots.length === 0) {
    console.log("No functions exceed the complexity threshold.")
} else {
    console.log(`${hotspots.length} function(s) above threshold:\n`)
    for (const r of hotspots) {
        console.log(`  ${r.complexity.toString().padStart(3)} | ${r.file}:${r.line} — ${r.name}`)
    }
}

// Show top 10 regardless of threshold for awareness
console.log(`\nTop 10 by complexity:`)
for (const r of results.slice(0, 10)) {
    const flag = r.complexity >= THRESHOLD ? " ⚠" : ""
    console.log(`  ${r.complexity.toString().padStart(3)} | ${r.file}:${r.line} — ${r.name}${flag}`)
}
```

**What it catches**: Functions that have accumulated too many branches to reason about safely. These are prime candidates for either refactoring (extract sub-functions) or extra test attention (more branches = more paths to test).

---

## General Pattern for Custom Audit Scripts

All scripts follow this structure:

```typescript
import { Project } from "ts-morph"

// 1. Load the project
const project = new Project({ tsConfigFilePath: "tsconfig.json" })

// 2. Query the AST
for (const sourceFile of project.getSourceFiles()) {
    // ... navigate nodes, check properties, find references
}

// 3. Report findings to stdout
// Use consistent prefixes: OK, WARNING, DEAD, MISMATCH, UNUSED, MISSING, etc.
```

**Writing new scripts**: When an audit check needs to be repeated, write it as a ts-morph script. The investment is small (~30-50 lines) and the script becomes a reusable project asset. For one-off structural questions, agent reasoning with Grep/Read is faster.

**Running scripts**: All scripts go in `scripts/audit/` and are invoked via:
```bash
npx tsx scripts/audit/<script-name>.ts
```
