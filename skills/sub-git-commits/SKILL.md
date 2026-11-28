---
name: sub-git-commits
description: "Commit message quality standards optimized for agent navigation of codebases. Load when drafting git commits for patched codebases (kernel, tools, utilities, drivers, KDE modules) where future agents will need to navigate history to understand why and where changes were made."
---

# Git Commit Quality Protocol

Load when writing commits in any repo where future agents will need to navigate the history to understand code.

## Core Principle

Commits optimize for **agent navigation**, not human style preferences. Future agents searching a codebase need to find the commit that added a function, changed a constant, or implemented a decision. Commit messages are search fodder and context anchors, not prose.

## Subject Line

Format: `subsystem: concrete action`

- 50-72 characters
- Lowercase subsystem, imperative action
- Concrete enough that `git log --oneline | grep <subsystem>` finds it

Good: `btrfs: add ptime field to inode_item on-disk structure`
Bad: `Implement provenance time for Btrfs`

## Body

Blank line after subject. Wrap at 72 characters. Include in this order as applicable:

1. **What changed** — the concrete modification, not "improve X"
2. **Why** — the reason, linking to an authoritative decision or SAMS entry when relevant
3. **Where** — file paths and function names for searchability
4. **Context** — related commits, specs, prior decisions

## What Helps Agents

- **Function names** in the message (`btrfs_update_inode`, `send_utimes`)
- **File paths** when localized (`fs/btrfs/delayed-inode.c`)
- **Numeric constants** added (bit values, syscall numbers, magic numbers)
- **Decision references** (`Ref: Decision #49`)
- **Semantic reasoning** — why this approach, not alternatives
- **Related commits** — hashes or subject lines when there's a chain

## What Adds Noise

- Repeating the diff in prose
- Marketing adjectives ("elegant", "clean", "robust")
- "This commit..." preambles
- Self-criticism or apologies
- Restating that the commit exists
- Test pass counts in the message body (belongs in the PR description, not the commit)

## Example

**Good (agent-navigable)**:
```
btrfs: add ptime field to btrfs_inode_item on-disk structure

Reserves 12 bytes (sec:u64 + nsec:u32) in the existing reserved[]
area of struct btrfs_inode_item for provenance_time storage. Zero
value is the sentinel for "no ptime set".

Normal inodes go through delayed-inode path, so read/write happens
in delayed-inode.c, not fill_inode_item directly.

Ref: Decision #49 (native vs mapped ptime architecture)
Files: fs/btrfs/btrfs_tree.h, fs/btrfs/delayed-inode.c
```

**Bad (human-oriented, noise)**:
```
Implement provenance time for Btrfs

This commit adds a new feature called provenance_time (ptime) to
the Btrfs filesystem. Provenance time is a new timestamp concept
that allows preservation of file creation dates across filesystem
operations. The implementation uses an elegant approach that
maintains backward compatibility. All 12 tests pass.
```

The first lets an agent grep-find the commit by `btrfs_inode_item`, `reserved[]`, `delayed-inode`, or `Decision #49`. The second is prose the agent must parse to extract anything searchable.

## Decision and State Cross-Reference

When a commit implements a recorded decision, cite it with `Ref: Decision #N` or a stable SAMS entry ID when available. The commit points to the governing rationale; return the commit hash as state-worthy information so the director can route any reciprocal state reference through state-manager.

Use the same pattern for spec references: `Ref: spec/kernel-ptime-spec.md §3.2`.

## When Writing for Upstream (KDE, Linux Kernel)

Upstream projects often prefer shorter, less-referenced commit messages. When submitting upstream:

- **Keep**: subject line format, function/file names, semantic reasoning for non-obvious choices
- **Trim**: body to minimum necessary context
- **Drop**: internal decision references (upstream reviewers do not have access to the project's private state)
- **Never**: marketing language, test pass counts, or diff prose

The "agent-navigable" and "upstream-acceptable" formats overlap significantly. The main difference is whether to include internal cross-references. When in doubt for upstream, err shorter.

## When Amending or Splitting Commits

- **Amending**: Only amend the most recent commit and only if it hasn't been pushed. The amended message should still meet the standards above.
- **Splitting a patch into commits**: When converting a monolithic patch into logical commits, each commit should independently meet the standards. Don't create "fixup" commits that require reading earlier commits to make sense.
- **Merge commits**: Default message is usually fine. If you write a custom merge message, it should describe *why* the merge was made, not *what* was merged (that's visible in the graph).
