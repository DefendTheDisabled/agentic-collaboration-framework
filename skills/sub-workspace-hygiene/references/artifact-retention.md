# Artifact Retention


## Governing property

A file's value is its **immediate, prospective, or credible potential utility to the project**. For relays and handoffs, disposition never depends on read/open telemetry, whether observed or inferred; read/open status is neither retention evidence nor deletion evidence.

Utility determines retention value and home; it does not grant disposal authority. Before any removal below, apply `SKILL.md`'s disposal-authority and other stop conditions; absent or unknown authority stops.

Fast path:

- keep material that is active, uniquely evidentiary/causal, or credibly useful to future project work, including as an archive (an old study, benchmark, or research result);
- remove material that is idle, reproducible, fully represented elsewhere, and not worth its storage or retrieval noise; and
- hold genuinely uncertain material with an owner and review trigger. The trigger causes reassessment, never automatic deletion.

## Durable home and file discoverability

Git preserves committed history. Where the installed state system indexes current project files, a report in an indexed path remains discoverable through the search it provides; a deleted Git-history version generally does not.

Choose the least costly home that preserves the expected utility:

- **Current/archive project file:** likely future semantic/keyword discovery, direct citation, or cross-file use.
- **The owning project's `Artifacts_Data/`:** data that cannot be regenerated and is too large for Git (acf-system.md, Artifact Directories).
- **Git history only:** low expected retrieval, stable commit/path reference, and keeping the file current would add duplication or search noise.
- **Governed state:** synthesized understanding that should shape future reasoning; not a substitute for exact evidence.
- **Delete:** no credible utility, live dependency, unique evidence, or unresolved reference.

Indexability alone does not justify retention. Verify that the path is within project-file ingestion scope and that expected retrieval value exceeds the noise of obsolete, duplicate, or misleading content.

## Decision factors

When the fast path is insufficient, weigh:

1. ownership and liveness;
2. unique evidence, causality, or rationale;
3. credible future design, audit, implementation, or research use;
4. benefit from the installed state system's file discovery, where available, or a current cross-reference;
5. fidelity of any replacement and cost of reproduction; and
6. storage, duplication, staleness, and search-noise costs.

For relays and handoffs, use the same factors. A cancelled handoff with no remaining utility may be removed; a superseded report may still merit a project archive when future hybrid search or decision reconstruction is useful.

**Database boundary:** a disposable test database is disposed as one owned unit—the `.db` and its `-wal`/`-shm` sidecars—through the owner's close/checkpoint. Ignored never means delete-safe.

## Promote before purge

When durable signal sits inside transient bulk, move the exact evidence or a fidelity-preserving synthesis into the right durable/searchable home, preserve provenance, verify future consumers can act without the bulk and, where the home is Git, that what you promoted is committed and any exact copy is byte-identical to its original, then clean through its owner. When exact evidence matters, retain the exact report or a stable reference rather than smoothing it into an unverifiable summary.

## Applying the decision at closeout

After deciding the artifact's utility:

- preserve or promote the useful content in the selected home;
- repair or retire references that would otherwise break;
- use `/sub-git-hygiene` for worktree removal, and for a child/test root its parent or owner, through `scripts/remove-test-root.ps1` (`SKILL.md` → *Remove a plain test root*);
- report cleanup failure separately from the primary task/test result; and
- hand unresolved material to a named owner.

The database rule above is the SQLite-specific application of those stop conditions.
