---
name: init-acf
description: "ACF project initialization and AGENTS.md refresh. Load for new-project ACF setup, \"initialize acf,\" or structural changes requiring AGENTS.md refresh. Creates or updates static project reference data, verifies directories, and establishes how the project will maintain persistent understanding."
---
<!--
Date: 2026-01-26
-->

# Initialize ACF Project

Set up the Agentic Collaboration Framework by creating:

1. **Project-level AGENTS.md** — Static project reference (structure, conventions, build commands)
2. **State-persistence setup** — Where a state system is deployed, follow its setup/onboarding guidance; otherwise establish how the project will maintain persistent understanding (global *State Persistence and Working Models*)
3. **`.gitignore` entries, proposed** — in a Git repository, the entries of the baseline below that the project needs, written once the user approves them
4. **`.gitattributes`, proposed** — byte-stable Git handling, so checkout performs no end-of-line conversion: created once the user approves it, where the repository has none and tracks no upstream project, and kept only where it restates no stored file (`## .gitattributes`)
5. **Directory structure**, unless the project's `AGENTS.md` names other locations for these artifacts — `Artifacts_Agents/`, `Artifacts_User/`, and optionally `Artifacts_Agents/relay-files/`; for a project that files non-SPEC change proposals, `Artifacts_Agents/proposals/pending/` and `Artifacts_Agents/proposals/archived/`; and, only for a project with a separate SPEC-update pipeline, `update_SPEC/pending/` and `update_SPEC/archive/`. `Artifacts_Data/` is not created here: its ignore line is in the `.gitignore` baseline below, and the folder and its index are created when the project first keeps data there (acf-system.md, Artifact Directories)
6. **The root commit** — made from `.gitignore` and `.gitattributes` when the project has no commits, and marked with a tag and a note, since OpenCode v2 can use it as the project's ID (`## The root commit`)

An existing project-level AGENTS.md makes the static-reference work a **refresh**. It does not establish or change how the project persists understanding.

---

## The Separation Principle

AGENTS.md and persistent project state serve different purposes. They MUST NOT overlap.

| | AGENTS.md | Persistent state (the deployed state system) |
|---|---|---|
| **Nature** | Static reference | Dynamic, evolving |
| **Changes** | When project structure changes | When understanding warrants persistence |
| **Content** | What IS here | What we're DOING here |
| **Answers** | "How is this project organized?" | "Where are we in this project?" |
| **Loaded** | Always (OpenCode auto-merges with global) | Retrieved or injected as the deployed state system provides |

**Rule**: If it changes as understanding evolves, it is state, persisted through the project's state system. If it describes project structure and conventions any agent needs regardless of current phase, it belongs in AGENTS.md.

---

## Project-Level AGENTS.md

Scan the project, then create AGENTS.md at the project root using this structure:

```markdown
# AGENTS.md - [Project Name]
<!-- Author: [executing-agent] [verified timestamp per /sub-datetime-protocol] — created via /init-acf -->

## Repository Overview

[1-2 sentences: what this project is and its purpose.]

### Repository Structure

~~~
[Actual directory tree from scan]
~~~

---

## Build/Lint/Test Commands

[For coding projects: table of commands extracted from package.json, Makefile, etc.]
[For non-coding projects: explicit statement that no build system exists and what
 kind of work this project involves.]

---

## File Conventions

[File types present with counts and purpose. Naming patterns observed.]

---

## Project-Specific Context

[Domain knowledge agents need regardless of current phase. Varies by project type:]
[- Documentation: key documents and their roles]
[- Coding: stable architecture overview, external dependencies]
[- Legal/Research: case identification, source material organization]

---

## Workspace and Test Exceptions

[Emit only under Customization Rule 6. Fill from verified evidence or a user-approved value; delete nonapplicable lines and never leave a bracketed placeholder.]

- In-repo worktree convention: [path + reason]
- Isolated runtime/test environment: [path + purpose]
- Project-local staging exception: [path + reason]

---

## State Management

Follow the global **State Persistence and Working Models** section and any setup, onboarding, or project-specific guidance the deployed state system supplies.
[Where no state system has been established, record here where Principal's established means of preserving project understanding lives; otherwise omit this line.]
```

### Customization Rules

1. **NEVER duplicate acf-system.md** — Don't repeat ACF protocols, state management rules, git procedures, agent roles, compaction guidance. The shared ACF instructions cover those. Project-level AGENTS.md is additive.

2. **Only project-specific data** — Structure, file types, build commands, domain context unique to this project.

3. **Omit empty sections** — If no build system, say so explicitly (agents need to know there's nothing to run). But don't include empty tables or placeholder sections.

4. **Accuracy over aspiration** — Map what exists now, not what might exist later.

5. **Conciseness** — AGENTS.md loads into every agent's context. Every line costs tokens.

6. **Workspace/Test Exceptions is evidence-gated** — emit `## Workspace and Test Exceptions` only when the scan finds a non-default in-repo worktree convention, isolated runtime/test environment, or project-local staging requirement that agents cannot reliably infer. Omit default managed-pool use and canonical repository locations; never leave a bracketed placeholder.

---

## State-Persistence Setup

1. **Where a state system is deployed** — Follow its setup/onboarding guidance and skills. Do not infer its lifecycle from missing injection, missing files, or database/config presence; ask when authority is unclear.
2. **Where no state system has been established for the project** — Principal establishes a proportionate means of preserving and recovering project understanding under the global **State Persistence and Working Models** section. Record where that system lives in the project AGENTS.md's State Management section.

---

## .gitignore

In a Git repository, propose the entries of this baseline that the project needs, and write them only once the user approves the exact lines: the device names where OpenCode runs on Windows, the secret patterns unless the project tracks such files on purpose, `.state/` only where SAMS is used, and `/Artifacts_Data/` (acf-system.md, Artifact Directories). Create `.gitignore` at the project root if none exists; otherwise merge the approved entries into it, preserving its content. Add project-type entries only from an actual toolchain/output scan (below). A project that is not a Git repository gets neither `.gitignore` nor `.gitattributes`. The baseline:

```
# Windows reserved device names (breaks OpenCode snapshot system)
nul
con
aux
prn
com[1-9]
lpt[1-9]

# OS
.DS_Store
Thumbs.db

# Secrets
.env
.env.local
*.pem
*.key

# Logs
*.log

# SAMS local state, where SAMS is deployed; without SAMS, this line ignores
# any other .state/ folder. SAMS writes .state/.gitignore itself after it
# opens the database and never edits this file; this line also keeps .state/
# ignored before that file exists, or if SAMS cannot write it.
.state/

# Artifacts_Data/: large data that cannot be regenerated, backed up but kept out
# of Git and OpenCode snapshots (acf-system.md, Artifact Directories)
/Artifacts_Data/
```

**Coding/test projects** additionally ignore build/test output **only as an actual toolchain/output scan confirms** (e.g. `node_modules/`, `dist/`, `*.tsbuildinfo`, `.test-bootstrap/`), checked against intentionally tracked paths so nothing deliberately versioned is ignored. Treat `*.db-wal`/`*.db-shm` as generated runtime/test-state patterns only — ignoring keeps them out of Git but never establishes that deleting them is safe (see `/sub-workspace-hygiene`). Add `.worktrees/` **only** when a scan finds an existing/grandfathered in-repo worktree convention, or project guidance declares one — it is not a universal default.

---

## .gitattributes

**Take the first branch that matches. The branches are mutually exclusive by construction — each one assumes the preceding ones did not match.**

1. **Does this repository track an upstream project?** → **Leave it unchanged**; the rest of this section does not apply. It takes whatever upstream provides; a divergent `.gitattributes` is permanent rebase friction.
2. **Otherwise, does a `.gitattributes` already exist?** → **Leave it unchanged**; never replace or edit the file here, and report its end-of-line-relevant rules. Only if the user asks for a different default, first check the effective `text` and `eol` policy, including `eol`-only rules and rules from any other attributes file, then propose a scoped change and apply it once the user approves. A leading `* -text` is not neutral: Git overrides attributes one at a time, `-text` sets `text` to false, and an `eol` attribute turns on conversion only where `text` is unspecified, so a later rule that sets only `eol=lf` would stop converting. Existing rules may be load-bearing — one repository in this workspace pins an externally approved package byte-for-byte through per-path rules.
3. **Otherwise** → propose creating it at the project root with this single rule, and create it once the user approves:

```
# Git performs no end-of-line conversion in this repository: line endings are
# stored as written and re-emitted unchanged, so a checkout does not rewrite them.
#
# -text rather than eol=lf is deliberate. A project may have several independent
# writers that do not agree — agents write LF; where SAMS is deployed, its
# templates are mixed LF and CRLF and it overwrites deployed files that do not
# match its template byte-for-byte; vendored files arrive as upstream ships them.
# Enforcing a convention puts Git in permanent conflict with those writers;
# -text gives Git no opinion to enforce.
#
* -text
```

**Then, if you created the file (branch 3) and the repository already has commits** (`git rev-parse --verify HEAD` succeeds), what the rule would change decides whether this is initialization or retrofit. Begin with no uncommitted changes to tracked files, since they would be staged below too: commit any that are yours first, not a stash, whose restore rewrites line endings on this machine. Run `git add .gitattributes` and `git add --renormalize .`, then list the staged files (`git diff --cached --name-only`):

- **Only `.gitattributes`** → the rule restates no stored file: commit it. Nothing staged means the file already had the rule.
- **Any other file** → **this is retrofit work, not initialization.** Unstage everything and put `.gitattributes` back as it was (delete it if you created it). Report what is actually present: if a root `.gitattributes` existed, its end-of-line-relevant rules, since the repository may already be byte-stable or may need only a partial reconciliation; if none existed, that the repository is byte-unstable. Either way, leave any per-repository retrofit to a separate, authorized change: adding the attribute where it restates stored files needs an accompanying `git add --renormalize` commit that restates their blobs and reattributes `git blame`, a deliberate history-affecting act. **This applies whether or not the project has an `AGENTS.md`**: an established repository entering ACF for the first time is exactly the case that would otherwise slip through.

**Why at creation.** Where `core.autocrlf=true` is set and no applicable attributes override it, Git rewrites line endings whenever it writes a file to disk. A file's bytes — and its SHA-256 — then change on any checkout, reset, or clone, with no content change and nothing for `git status` to report. Any check that compares hashes, and any tool that compares deployed content byte-for-byte, is unsound in such a repository. Shebang-bearing scripts are worse than unsound: `#!/bin/bash\r` is not a valid interpreter. The rule stops Git's own conversion; it does not normalize line endings, so a file written with CRLF keeps them.

While the rule restates no stored file, adding it costs nothing — no blobs to restate, no `git blame` to disturb, no acceptance test. **Retrofitting it later costs all three.**

**Exception**: a repository that tracks an upstream project takes whatever upstream provides; a divergent `.gitattributes` is permanent rebase friction.

**Never retroactive — in refresh mode or in initial setup.** The gate above keys on **what the rule would change**, not on mode or on whether commits exist. A project's first commits, made before /init-acf ran, usually hold nothing the rule restates, so it goes in as initialization; an established repository initialized into ACF for the first time must not have its files restated as a side effect. Any per-repository retrofit is a separate, authorized change.

---

## The root commit

While a Git project has no remote, OpenCode v2 takes the project's ID from its root commit (the lowest-sorting root, if a merge brought in more than one), unless the repository holds a legacy `.git/opencode` file from v1. Amending, rebasing or squashing the root, or merging in an unrelated history whose root sorts lower, therefore gives the project a new ID, and its existing sessions stay under the old one. The root commit, its tag and its note, like the commit in `## .gitattributes`, are Git operations under *Commit Authority and Discretion* in `acf-system.md`: make them where a user-confirmed Git Authority record covers this project, or the user asks for them now; otherwise propose them.

- **No commits yet:** make the root commit from `.gitignore` and `.gitattributes` alone, with the subject `Project root (OpenCode project ID): never amend, rebase or squash`. Commit the rest of the setup after it.
- **Then, and wherever a root is not yet marked**, whether or not the project has a remote now, mark it without changing it, with an annotated tag and a note. `<root>` is the lowest-sorting hash `git rev-list --max-parents=0 HEAD` prints:
  - `git tag -a opencode-project-root <root> -m "OpenCode project root: never amend, rebase or squash this commit"`
  - `git notes add -m "OpenCode project root: while this repository has no remote, OpenCode v2 uses this commit's hash as the project's ID. Never amend, rebase or squash it." <root>`

  Leave an existing tag or note in place, and add whichever is missing.

---

## Refresh Mode

When project-level AGENTS.md already exists:

1. Scan current project structure and update only the **evidence-proven-stale** values (directory tree, file counts, build commands, available skills, and—when present—`Workspace and Test Exceptions`). Where the scan is ambiguous, ask rather than guess; never replace a real value with a bracketed placeholder.
2. Preserve unrecognized sections verbatim. Within recognized sections, preserve content the scan cannot reconstruct or that project guidance/provenance marks as user-controlled; absence of such a marker does not itself establish edit authority. If authority to edit the specific content or the intended change is ambiguous, present the proposed diff and ask before changing it.
3. Add one dated update note, using `/sub-datetime-protocol` for a verified timestamp: `<!-- Updated by init-acf ([executing-agent]) on [verified timestamp] -->`. Update the existing note in place; do not stack repeated update comments.
4. Do not alter how the project persists understanding during a static refresh.
5. If the project has no `.gitattributes`, follow `## .gitattributes`: its gate keys on what the rule would change, not on refresh mode.
6. Mark the root commit if it is not yet marked (`## The root commit`).

---

## Scope Boundaries

This skill:
- **Does NOT** configure OpenCode agents (that's acf-opencode's configuration, normally `opencode.json` or `opencode.jsonc` in its configuration folder)
- **Does NOT** set up build tooling — documents what exists, doesn't create it
- **Does NOT** create, migrate, or remove external roots, linked worktrees, isolated XDG/runtime environments, or staging paths — it only **documents** paths that already exist or that the user has approved. Provisioning and cleanup are the agents' runtime work under `/sub-workspace-hygiene`, not a bootstrap side effect.

### Relationship to Other Skills

| Skill | Relationship |
|-------|-------------|
| `/sub-workspace-hygiene` | Workspace/worktree/runtime isolation, retention, and cleanup the project's agents will use |
| `/sub-git-hygiene` | Nested-repo, gitlink, and linked-worktree hygiene |

#### Skills present where SAMS is deployed

| Skill | Relationship |
|-------|-------------|
| `/sams-state-update` *(external SAMS integration)* | Prepares state-worthy understanding for state-manager |
| `/state-migration` *(external SAMS integration)* | Migrates confirmed legacy sources or bootstraps from session history |
| `/fallback-state-update` *(external SAMS integration)* | State-manager-only mechanics for authorized legacy/emergency markdown modes |
