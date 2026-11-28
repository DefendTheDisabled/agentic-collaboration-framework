---
name: sub-git-hygiene
description: "Rare Git hygiene for nested repositories, embedded gitlinks, and linked worktrees. Load when a nested `.git` or mode-160000 entry appears, before broad staging around nested repos, or when creating, removing, or rehoming a linked worktree. Prevents accidental gitlinks, stale worktree metadata, and loss of uncommitted work."
---

# Git Hygiene: Rare-but-Critical Situations


Load-on-demand home for git rules that surface infrequently but cause silent, hard-to-reverse damage — the failure mode is usually no error, just a repo that accumulates noise or loses work. Extend with new rare-but-critical domains as they're encountered.

Current coverage: **nested repositories and embedded gitlinks**, and **linked Git worktrees**.

---

## Nested Repositories & Embedded Gitlinks

A parent repo contains a subfolder that is itself a git repo (its own `.git`) — an actively-developed tool, a forked dependency, a published package, or an accidental stray `.git`. How the parent tracks it (if at all) throws no error when wrong; it silently pollutes the parent's history and `git status`. Worth understanding, not guessing.

### Mechanics

- **Gitlink** — `git add`-ing a folder that has its own `.git` records *not* its files but a single tree entry (mode `160000`) holding the commit **SHA** the nested repo is on. The parent tracks a pointer, not contents.
- **Submodule** — a gitlink **+** a registered `.gitmodules` (the nested repo's URL + path). The SHA is the version pin; `.gitmodules` makes it resolvable and managed, so `git submodule` commands work and a fresh clone knows where to fetch the pinned commit.
- **Stale pointer** — the parent records SHA-X; you commit inside the nested repo (HEAD → Y); the parent now reports the folder **"modified (new commits)"** though no parent file changed. Clearing it means re-`git add`-ing just to bump the pointer — for an independent repo, perpetual noise after every nested commit, for zero benefit.

### Dispositions — three good, one bad

| Disposition | What it is | When it's right |
|-------|-----------|-----------------|
| **Absorbed** | Remove the nested `.git`; its files become ordinary parent content | The folder shouldn't be its own repo — a stray `.git` from a copy-in or scaffold |
| **Ignored** *(default for an independent repo)* | Parent `.gitignore`s the folder and tracks none of it | The nested repo is independent / self-published — its own remote, history, cadence; the parent is a workspace, not its versioner |
| **Submodule** | Gitlink **+** `.gitmodules`; the parent pins an exact commit | The parent must reproduce an exact version (vendored dependency) and you'll bump the pointer deliberately |
| **Half-tracked gitlink** *(BAD)* | Gitlink with **no** `.gitmodules` | Never intentionally — the accidental `git add` state: all of a submodule's stale-pointer cost, none of its function |

**Resolve / decide** (for a half-tracked gitlink, or any nested repo): (1) Should it be a separate repo at all? **No →** absorb. **Yes →** (2) must the parent pin a specific version? **No →** gitignore (independent / self-published). **Yes →** real submodule. In a tree with nested repos, prefer scoped `git add <paths>` over `git add -A` so you don't silently re-add a gitlink.

**Nested-repository convention.** Project-level Git tracks the project's own files. Each independently versioned nested codebase is tracked by its own Git repository; before creating its Git metadata, add its root-anchored path to the parent `.gitignore` and verify that parent Git ignores it, and do not let parent Git record it as a gitlink/submodule unless the user deliberately configures a true submodule.

**Byte-stability for the new repository.** Where Git's `core.autocrlf` is `true` (`git config --show-origin core.autocrlf` shows where it is set; this skill changes no Git configuration), a repository without an applicable `.gitattributes` rule has Git rewrite line endings whenever Git writes a file — moving the file's bytes and its SHA-256 with no content change. What to do depends on what you are actually creating:
- **Initializing a repository here** (`git init`, no commits yet) — decide as `/init-acf` does for `.gitattributes`: if the files already include a `.gitattributes`, leave it unchanged and report its end-of-line rules; if there is none, propose a root `.gitattributes` containing `* -text` and create it once the user approves. At creation this costs nothing: no blobs to restate, no `git blame` to disturb. `-text` stops Git's own conversion; it does not normalize line endings.
- **A clone or vendored import you now control** — it already has history, so this is a **retrofit, not creation**: it needs an accompanying `git add --renormalize` commit that restates blobs and reattributes `git blame`. Treat that per-repository retrofit as a separate, authorized change. Do **not** add the file by itself, which leaves the repository half-fixed.
- **A fork tracking upstream** — leave it alone. It takes whatever upstream provides; a divergent attributes file is permanent rebase friction.

### Detection

- `git status` shows a nested folder **modified ("new commits")** with no parent file changes.
- A diff shows `±Subproject commit <sha>` with no file content.
- `git ls-files -s <folder>` → mode **`160000`**.
- `git add` printed **`warning: adding embedded git repository`** and there's no `.gitmodules`.
- Any `git submodule` command → **`fatal: no submodule mapping found in .gitmodules for path '<folder>'`** — a loud fingerprint of a *tracked* gitlink with no registration.

### Fixes

The commits in these fixes, in the parent and inside a nested repository, are made only where a user-confirmed *Git Authority* record (`acf-system.md`, *Commit Authority and Discretion*) covers that repository and the operation, or where the user asks for them now. Otherwise describe the fix and its commit to the user and ask; do not run or stage any of it. A Git Authority record covers commits, not the history *Absorb* deletes, which needs its own step below.

**→ Ignore** — un-track without touching the nested repo's files or history (`--cached` un-tracks only):
```bash
git rm --cached <folder>
# add "<folder>/" to the parent's .gitignore
git add .gitignore && git commit -m "git: stop tracking nested repo <folder> as embedded gitlink"
```
Commit *inside* the nested repo from its own working dir (or `git -C <folder> ...`); don't bump the parent's pointer for an ignored repo. Reversible — re-add anytime.

**→ Absorb** — when it shouldn't be a separate repo. It deletes the nested repo's *own* history, which may exist nowhere else, and Git Authority does not cover that. Absorb only when the user approves absorbing this repository, having been told what will be lost. If they want its history kept, preserve it first and check the copy before deleting: for example `git -C <folder> bundle create <file outside the folder> --all`, then check it without the original: `git clone --mirror <file> <temporary folder outside the project>`, and confirm with `git -C <temporary folder> show-ref` that the branches, tags and stash the user wants are there (a `--bare` clone leaves out the stash). A bundle keeps the repository's branches, tags and newest stash, not its reflogs, older stashes, uncommitted work, or its own settings and hooks. Then:
```bash
rm -rf <folder>/.git
git add <folder> && git commit -m "git: absorb <folder> into parent (was an embedded repo)"
```

**→ Submodule** — only when pinning an exact version is genuinely needed:
```bash
git submodule add <url> <path>     # registers .gitmodules + the gitlink
```
Treat pointer bumps as deliberate dependency updates (commit the new SHA in the parent, with *why*). Converting an *existing* tracked gitlink isn't the bare command — it errors `'<path>' already exists in the index`; first `git rm --cached <folder>` and commit, then `git submodule add <url> <folder>`. Most accidental gitlinks should be ignored or absorbed, not converted.

---

## Linked Git Worktrees

**Local convention:** canonical repositories remain at their established project paths. New task-scoped linked checkouts go under the worktrees root (Platform Notes), where it names one: `<project>\<repository>\<task>\worktree\`; existing declared in-repo `.worktrees/` remain valid exceptions. The pool never replaces or relocates a canonical repository. Confirm disposal authority before any removal. Removing a dispositioned linked checkout through the procedure below leaves the canonical repository, committed Git history, and retained branches intact; checkout-local uncommitted and ignored content is not Git history and can be lost, so make it durable or record an abandonment authorized by that confirmed authority first.

- Create from the canonical repo with an explicit new branch, existing branch, or intentional detached mode; record the full base commit and verify `git worktree list --porcelain`.
- Before removal, inspect the target checkout itself: run `git -C "<worktree>" status --porcelain=v1 --untracked-files=all` and `git -C "<worktree>" clean -ndX` (dry-run only), and inspect each initialized submodule's tracked, untracked, and ignored content. Make useful or non-reproducible findings durable or record an abandonment authorized by a confirmed disposal authority; ignored never means disposable.
- Locks, unresolved submodule content, or partial-removal state are stop conditions. Do not use `--force` or raw recursive deletion to bypass uncertainty; preserve the path and Git metadata and hand the case to the canonical-repository owner if safe recovery is not established.
- When a task agent has already made useful work durable, confirmed exact disposal authority, and explicitly classified any owner-created generated roots, prefer the guarded external command documented by `/sub-workspace-hygiene` at `references/worktree-cleanup.md`. It derives the common Git directory from the exact linked target, requires no primary-checkout path, and queues only a Windows sharing/access block observed after full validation. This pointer does not replace the stop conditions or confer disposal authority.
- On Windows, remove a checkout that holds no links — none in its ignored content or its linked admin directory (`<common>\worktrees\<id>`, which Git's removal also deletes), and no junction in place of a tracked directory — from the canonical repo with `git -C "<canonical-repo>" -c core.longpaths=true worktree remove "<worktree>"` (without that setting Git for Windows cannot remove a path over 260 characters, and its removal stops partway after deleting the registration); a checkout that may hold links, such as any Bun-installed tree, goes only through the guarded command above, because Git's removal follows a junction and deletes its target's files. On Linux every checkout goes only through the guarded command: Git's removal descends into a mount in the checkout or in the linked admin directory it also deletes, and `git status` shows neither (`/sub-workspace-hygiene` explains). Where the installation has set no worktree pool, or the checkout lies outside it, the guarded command cannot take the checkout: stop and hand it to the user, telling them why, or follow a procedure the user has separately approved that first checks the checkout and its linked admin directory for links and mounts. The user's approval to remove the checkout does not make plain Git safe. When the guarded command refuses or cannot take a checkout, resolve or hand off what it names; plain Git is not the fallback. Then verify that the target path is absent and `git -C "<canonical-repo>" worktree list --porcelain` no longer lists it. Use `git -C "<canonical-repo>" worktree prune` only for confirmed-stale metadata whose admin directories hold no junction (Windows) or mount (Linux): prune deletes each stale `worktrees/<id>` recursively, through either.
- After removal, decide/report the original branch; retention is valid, omission is not. Worktree disposal does not authorize ref disposal. Detached: report no branch. False-retain is low-cost, so retain/report is the safe default.
  - **Merit:** Weigh whether the name, reflog, branch-local config, or workflow role still serves review, provenance, handoff, resumption, dependent/stacked work, maintenance/coordination, or a deliberate bookmark/recovery point. Reachability preserves the current tip and ancestors—not the local name, reflog, config, or workflow role. Retain when any serves or when purpose, exclusive ownership, or authority is unsettled. Resolve intent/authority from records; routine uncertainty retains/reports. Only when removal is affirmatively wanted and records cannot resolve them, ask the named owner/user whether the branch still serves a workflow—not which Git mechanism to use. Delete only when both task and branch-name role are complete. Where a user-confirmed *Git Authority* record (`acf-system.md`, *Commit Authority and Discretion*) covers rewriting this project's unpushed commits, Principal/Partner discretion to drop their own unpushed commits extends to strictly less-destructive deletion only for a branch their workflow created and still exclusively owns, after independent tip retention and within task-artifact closeout; deletion otherwise requires fresh owner/user authority under that bounded question.
  - **Gate:** Establish that no other agent/process is writing refs in the canonical repository during final classification/deletion; if uncertain, retain. Capture `<captured-tip>` with `git -C "<canonical-repo>" rev-parse --verify "refs/heads/<branch>^{commit}"`; `git -C "<canonical-repo>" for-each-ref --contains=<captured-tip> --format='%(refname)' refs/heads refs/tags` must name selected `<retained-ref>`—another intended-retained local head/tag, never self or also deleted; `git -C "<canonical-repo>" worktree list --porcelain` must show no checkout. Immediately re-read tip/worktrees; drift restarts classification. This narrows, not closes, the race.
  - **Delete:** Use only `git -C "<canonical-repo>" branch -d -- "<branch>"`; its native guard decides. Native deletion removes the local branch ref/reflog and may clean branch-local config; it does not rewrite the commit graph or mutate remote branches, remote-tracking refs, or tags. Never change/override `HEAD` or upstream or use `-D`/`update-ref`; no independent config-mutation authority follows.
  - **Report:** For either disposition, record authority source and semantic/workflow rationale; retained owner/reason goes in retained-manifest `disposition.rationale` or closeout. After attempted deletion, `git -C "<canonical-repo>" rev-parse --verify --quiet "refs/heads/<branch>"`: `1` absent; `0` present/retained. After `1`, `git -C "<canonical-repo>" for-each-ref --contains=<captured-tip> --format='%(refname)' refs/heads refs/tags` must include exact `<retained-ref>`; `git -C "<canonical-repo>" config --local --get-regexp '^branch\.<regex-escaped-branch>\.'` uses regex-escaped `<branch>`, never raw: `1` absent; `0` + output residue. Other exit or missing retainer = unknown/error; no completion. If observed evidence shows the deleted tip differed from `<captured-tip>`, classify `raced deletion / unresolved`, never complete; report/hand off without improvised reconstruction or stronger ref action. Complete = ref absent + selected retainer present + config absent; ref absent + residue = partial, never retained. Report `-d` output, former tip, retainer, and no-expected-OID race; never improvise cleanup.
- Rehome an existing linked checkout only through a deliberate `git worktree move`; no automatic worktree or repository migration.

Load `/sub-workspace-hygiene` for runtime binding and artifact-retention judgment.
