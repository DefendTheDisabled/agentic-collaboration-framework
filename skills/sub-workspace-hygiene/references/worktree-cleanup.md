# Exact Worktree Cleanup and Deferred Retry


---

This reference describes the cleanup command and its sibling unlink command. It is a short-lived
external command, not a lifecycle manager. The finishing task agent remains
responsible for deciding that one exact linked checkout is disposable and for
making useful work durable first.

## Pool root

Cleanup and unlink reach only linked checkouts beneath one folder, the pool
root, and run one Git. Both are recorded in the installation's pool-root file;
the programs accept no per-call or environment override and look for Git
nowhere else (not on `PATH`, not through `GIT_*` variables, not from a
repository). The file is at one fixed location per user:

- Windows: `<local application data>\ACF\worktree-cleanup\pool-root.json`. The
  folder is resolved from the registry (the profile path for the user's SID,
  and the user's `Local AppData` shell folder), not through the known-folder
  API, which follows `USERPROFILE` and `LOCALAPPDATA` in the environment a
  process starts with.
- Linux: `<passwd home>/.config/acf/worktree-cleanup/pool-root.json`, the home
  from the passwd database, never `HOME` or `XDG_CONFIG_HOME`.

The file is UTF-8 without a byte-order mark, at most 4 KB, and exactly
`{"schema": 2, "pool_root": "<path>", "git": "<path>"}`. It is read once per call, before the
lock; a change applies from the next call. Each failed check refuses (exit 20)
before anything is created or deleted, with its reason at the start of the
message. A few malformed `pool_root` values (on Windows a stream suffix such as
`:s` or an embedded newline; on both platforms a lone surrogate escape), and a
`git` value holding a lone surrogate escape, end instead as `error` (exit 40),
also before any change:

| Check | Refusal |
|---|---|
| The file exists | `pool_root_unconfigured`, naming the expected file |
| No link, junction or reparse point (Linux: bind mount) in the file's path; the file itself ordinary | `pool_root_file_link_in_path`, `pool_root_file_mount_in_path`, `pool_root_file_not_ordinary` |
| Contents as above | `pool_root_file_too_large`, `pool_root_file_not_utf8`, `pool_root_file_malformed`, `pool_root_file_members`, `pool_root_file_schema`; a schema-1 file, written before Git was recorded, `pool_root_file_outdated`, naming the `set-pool-root.ps1 ... -Replace` command that records Git |
| The root is absolute and local: a drive-letter path (Windows), not UNC or `\\?\`/`\\.\` | `pool_root_not_absolute`, `pool_root_unsupported_form`, `pool_root_not_local` |
| The root is written canonically: no trailing separator, `.`/`..` step, doubled separator, and on Windows no forward slash or short name | `pool_root_not_canonical` (the message gives the canonical form) |
| The root is its own final path, not reached through an alias such as a substituted drive | `pool_root_alias` |
| The root exists, is a directory, and is not a drive or filesystem root | `pool_root_missing`, `pool_root_not_directory`, `pool_root_filesystem_root` |
| No link, junction or reparse point from the volume root to the root | `pool_root_link_in_path` |
| Neither the root nor the file's folder is inside a Git working tree or Git directory: no ancestor holds a `.git` entry or is shaped as one (`HEAD`, `objects/`, `refs/`) | `pool_root_in_repository`, `pool_root_file_in_repository` |
| The root and the file's folder are apart | `pool_root_overlaps_file` |
| Git is an absolute local path, written canonically, outside the pool root | `git_not_absolute`, `git_unsupported_form`, `git_not_canonical`, `git_inside_pool` |
| Git exists and is a file, with no link, junction or other reparse point from the volume root down to it; on Windows it is on a local volume and is its own final path | `git_missing`, `git_not_file`, `git_link_in_path`, `git_unreadable`, `git_not_local`, `git_alias` |

Layout initialization repeats the Git checks, and no Git runs before them. A
link on Git's path could later be re-pointed at another program, which would
then run with cleanup's authority to delete; setup records the link's final
target instead. A package manager that keeps each version in its own folder
leaves that target behind on upgrade: once the old folder is removed, calls
refuse `git_missing` until setup is run again. Recording fixes which program
runs, not Git's configuration: Git still runs the hooks and filters that the
repository's or the caller's Git configuration names.

The programs never create the root; they create `.cleanup` and its lock beneath
it as before. Replacing the file changes what every later call can reach, so it
is an installation decision, not part of cleaning a checkout. Pending requests
(Windows) live in the root's own queue: after the root changes, drain reads only
the new root's queue.

`scripts/set-pool-root.ps1 -PoolRoot <path> [-Git <path>] [-Replace]` writes the
file. Without `-Git` it takes, on Windows, the Git for Windows installer's
`InstallPath` (`HKLM`, then `HKCU`, `SOFTWARE\GitForWindows`) with
`\cmd\git.exe`, and otherwise the first `git` on `PATH`, skipping relative
entries (`git_not_found` when there is none). It records that Git's final path,
every link followed, after the checks above and three of its own, which run
the candidate: it must print a Git version (`git_not_git`, `git_not_runnable`)
of 2.36 or later (`git_too_old`; 2.36 added `git worktree list --porcelain -z`,
the registration list cleanup reads), and it must lie inside the installation
it reports through `--exec-path` (`git_exec_path_unusable` when that is not a
local absolute path). A shim kept outside that installation, as in a package
manager's shims folder, chooses its Git each time it runs; setup refuses it
(`git_shim`) and names the Git it started, to pass as `-Git`. A wrapper kept
inside the installation's folder is not detected.

Setup writes a harmless spelling of the root in its canonical form: on Windows
forward slashes, trailing or doubled separators, `.` and `..` steps, short
names and a trailing dot or space; on Linux trailing or doubled separators and
`.` steps. A `..` step on
Linux refuses (`pool_root_not_canonical`, or `git_not_canonical` in `-Git`):
the kernel resolves it after any symbolic link before it, so its text can name
another folder. The reader accepts only the canonical form.

Setup runs these checks, through cleanup's own functions, before it creates the
file's folder or writes anything; writes the file whole through a temporary
file and a rename; refuses an existing file (`pool_root_file_exists`) unless
`-Replace` is given; and reads the result back through the same reader. On
Windows it warns when the root is longer than 100 characters: Git for Windows
refuses a worktree path longer than about 215, which leaves little room for
`<project>\<repo>\<task>\worktree`. It prints one JSON line (`outcome`
`written`, `refused` or `error`; `pool_root_file`; `pool_root`; `git`,
`git_version` and `git_source`, the Git recorded, its version and where it was
found; `previous_pool_root`, the root a `-Replace` overwrote as that file wrote
it, null when there was no file or its root could not be read; `message`, which
also names a replaced root; `warnings`) and a stderr summary, and exits 0, 20
or 40.

## Direct invocation

Paths, coordinates and native codes in this reference are Windows'; *Linux* below states what differs there.

Run from a stable directory outside the target after stopping writers (see *Stopping writers* below) and use:

```powershell
& "<this skill's base directory>\scripts\cleanup-worktree.ps1" `
  -WorktreePath "<pool root>\<project>\<repo>\<task>\worktree" `
  -ExpectedHead "<full lowercase object ID>" `
  -GeneratedRoot @("<exact-relative-owner-created-root>")
```

`-GeneratedRoot` accepts zero or more normalized relative roots. Supplying a
root is the caller's attestation that it is owner-created, reproducible scratch;
ignored status is not that authority. The command independently requires pool
containment, an exact non-primary registration, unchanged HEAD, clean ordinary
status, no skip-worktree or assume-unchanged index flags, live ignore coverage,
no tracked path under a submitted root, no unknown ignored or metadata-only
filesystem residual, and safe no-follow topology.

Every Git child additionally supplies explicit command-line
`core.fsmonitor=false` and `core.untrackedCache=false` overrides, on Windows
also `core.longpaths=true`, and controlled `GIT_NO_REPLACE_OBJECTS=1`; only
read-only calls receive `GIT_OPTIONAL_LOCKS=0`. Without `core.longpaths` Git for
Windows cannot remove a path over 260 characters, and its removal stops partway,
after it has already deleted the linked admin directory. Every ordinary directory encountered by the complete
worktree inventory must use case-insensitive Windows semantics. Handle-derived
volume-GUID paths are used only to refuse physical containment/alias violations,
including a current-directory junction into the target; they never become Git,
queue, result, policy, or deletion paths.

Each present submitted root and its existing worktree-to-root components, and
every existing prefix component in a `dangling_generated_root_target` proof,
must resolve no-follow to the same ordinary DOS-drive coordinate the caller
supplied. Short-name and alternate-spelling aliases refuse rather than replacing
caller authority. Present roots must be pairwise disjoint by both volume-GUID
coordinate and filesystem identity.

All public, PowerShell, policy-comparison, Git, queue-JSON, and result paths stay
in validated ordinary local-drive syntax. Only the internal Win32 boundary adds
the `\\?\` extended-length prefix, after validation and for the duration of the
native call; caller-supplied extended, device, and UNC forms remain invalid.

The program completely preflights the joint submitted-root set. A recognized
link target has exactly one of three exhaustive classes:

- `generated_root_target`: an existing target in exactly one submitted root,
  including another root;
- `dangling_generated_root_target`: an absent target of a directory mount-point/
  junction source. The source is strictly beneath exactly one submitted root;
  the target is an ordinary local path strictly beneath the exact worktree and
  exactly one already-submitted **present** root. Target equality with either
  boundary is unsupported. Every existing prefix component from that root is an
  ordinary, non-reparse, case-insensitive, DOS-canonical, physically internal,
  protected-disjoint directory. Only Win32 2/3 below a proved ordinary parent
  establishes the first missing component, and exact target absence is observed
  again last; or
- `tracked_tree_target`: an ordinary same-worktree directory proved as one
  path-identical `040000 tree` at immutable ExpectedHead.

The latter two target paths are classification evidence only. An absent target
never becomes a root, plan entry, traversal source, access probe, deletion
operand, Git argument, or queue target. Inventory v3 binds its present containing
root, interned parent-linked existing-prefix proof, first missing component, and
`target_state: absent`; immediate pre-source-delete recomputation must equal the
original plan. A freshly changed but independently valid topology is not
substituted. Replacement objects are disabled, pathspecs are literal, existing
tracked-target physical equivalence is required, and every class dispatch is
explicit and fail-closed. External, tracked-tree-dangling, symbolic/file-link,
unknown, ambiguous-root, absent-containing-root, protected, chained,
case-sensitive, DOS-alias, and physically mismatched cases refuse.

The no-content plan records every root and deletion entry, including identities,
attributes, kinds, relative names, target class, and bounded link proof, then
streams inventory version 3 canonical JSON directly into deterministic SHA-256.
One single-homed version authority governs plan, hash, queue writer, and strict
parser. Entries share immutable parent links for complete ancestor and dangling-
prefix revalidation instead of copying either chain per source. Explicit ordinal
ordering makes the commitment culture-independent without retaining duplicate
full-plan sorts. It probes no-follow `DELETE` access for every planned name before
deleting the first entry. That complete non-mutating probe is necessary, but it
does not claim that every later `DeleteFileW`/`RemoveDirectoryW` unlink can
succeed; Windows image-section state can admit the handle probe and still deny
the actual unlink. Deletion uses deterministic indexed order: validated link
objects first, then ordinary entries bottom-up. A caller-owned per-target value
increments `AttemptedCount` immediately before each exact native deletion,
`DeletedCount` immediately after and only after native success, and
`GitAttempted` immediately before ordinary Git. Direct and drain then use one shared post-delete gate: complete
rescan plus identity/HEAD validation, every submitted root absent no-follow, and
one final cheap all-roots-absent observation immediately before ordinary non-force
removal by the recorded Git (shown at Git for Windows' default path):

```text
C:\Program Files\Git\cmd\git.exe -c core.longpaths=true -c core.fsmonitor=false -c core.untrackedCache=false --git-dir <fresh-derived-common-git-dir> worktree remove <exact-target>
```

Every Git child runs the recorded Git, clears inherited `GIT_*` routing and
configuration variables, applies the independent semantics above, and never
consults replacement refs. The live HEAD is peeled through `HEAD^{commit}`; the linked admin must be
a distinct directory strictly beneath `<common-git-dir>\worktrees`; and target,
queue runtime, common Git directory, and linked admin must have the required
disjoint topology. Git's removal also deletes the linked admin recursively,
through any junction in it, so the admin's `gitdir` file must name this
checkout's `.git`, absolute or relative to the admin
(`worktree_admin_unbound`), making it the admin Git selects, and nothing in it
may be a junction or other reparse point (`reparse_point_in_worktree_admin`).

It never needs or stores a primary-checkout path. It does not delete the branch
or change history. After successful removal, return to `/sub-git-hygiene` for
the original branch-disposition decision. Both physical-path and registration
absence are required for success; mixed or uncertain results stop for review
without force, prune, or raw worktree deletion.

## Progress and timeout

Cleanup progress is stderr-only and uses this compact form:

```text
cleanup-progress non-authoritative phase=probe elapsed=149s checkpoint=28411/162343
```

`phase` is one of `planning`, `probe`, `delete`, `revalidate`, or `git-remove`;
the numeric checkpoint is optional. The first line appears when cleanup begins,
and later lines appear no more than once every 60 seconds across the invocation.
Progress is diagnostic only; the terminal stdout JSON and exit settlement remain
the sole result authority.

Full-size OpenCode worktrees (roughly 160,000–170,000 entries) have taken 11–15 minutes to clean; a run cut off at 15 minutes was projected to need about 17.
Set `timeout: 1500000` for exact cleanup; increase it when known scale warrants. Progress does not extend the timeout. If terminal JSON and exit settlement are absent, report the run as unresolved.

## Blocked deletion and drain

There are exactly two admissible pending origins:

1. The complete non-mutating delete-access probe returns Win32 `32`
   (`sharing_violation`) or `5` (`access_denied`) before deletion.
2. After that probe succeeds, actual `DeleteExact` returns `32` or `5` on
   deterministic execution index zero with `AttemptedCount == 1` and
   `DeletedCount == 0`. While the same exclusive cleanup lock remains held, the
   command reruns full validation and rebuilds inventory v3. Target, linked-admin,
   and common-Git coordinates and identities; queue coordinate and binding; exact registration and HEAD;
   ordered root specifications and full root states; inventory version, digest,
   entry/root counts; queue binding; and the original/failed/fresh ordinal-zero
   entry must remain exact. The entry's path, relative/root coordinates, depth,
   identity, attributes, kind, directory/reparse shape, and class proof are
   compared and its current-entry proof is rerun immediately before persistence.

The second origin records the captured native result through one pure classifier.
It never repeats `DeleteExact` or requires `ProbeDeleteAccess` to reproduce the
event. A new direct submission may create one request from the freshly equal
plan. Bound direct and drain may update only the same request ID's attempt/block
observation; drain never creates authority. Any successful planned deletion,
later-index failure, revalidation exception, other native code, changed-but-valid
plan, failed equality, or queue-binding discontinuity is review/error without a
residual rebaseline. No catch path queues. A prior partial result can become a
new baseline only through another explicit direct submission with fresh disposal
authority—not through drain, record rewriting, or inference.

Retry therefore requires exact canonical path, all three protected identities,
HEAD, ordered root state, inventory commitment, and unchanged queue binding.
Records remain strict, duplicate-free, case-sensitive UTF-8 JSON no larger than
64 KiB. Queue schema remains version 1, while its inventory commitment is version
3. Records with missing, v1, historical v2, or any future/unknown inventory
version are unsupported; drain moves their original bytes to non-authoritative
review evidence without parsing them into retry authority, migration, translation,
rehashing, or retry.

The production queue is fixed beneath the pool root:

```text
<pool root>\.cleanup\
  pending\
  completed\
  review\
  cleanup.lock
```

Drain one deterministic pass with `cleanup-worktree.ps1 -Drain`. The pool root
comes only from the pool-root file (*Pool root*); there is likewise no override for
queue, lock, Git arguments, or target selection. Tests reach disposable layouts
only by dot-sourcing the script and calling its internal layout seams, or
through a copy whose fixed pool-root file location names a fixture file.

Queue disposition is the containing directory. Same-volume no-overwrite moves
make pending-to-terminal transitions authoritative before optional terminal
augmentation. Program-owned temporary files use non-authoritative `.part`
names; preserved collision/malformed evidence uses `.evidence`, never `.json`.
Drain reconciles direct children across `pending`, `completed`, and `review`:
orphan parts and malformed/noncanonical JSON are atomically renamed to
collision-safe evidence, malformed review JSON leaves canonical authority, and
terminal base records are augmented but never retried. Evidence is never
deleted or overwritten.

## Stopping writers

On Windows the command refuses rather than forcing when a holder blocks deletion, but a handle opened with delete sharing does not block it: it can let the file's name be deleted before its holder closes it. On Linux an open file does not stop deletion, so a live writer can lose its files or recreate them mid-cleanup. Establishing quiescence is the caller's job, and it is a concrete act: end the processes holding things under the exact worktree path — or wait for them, or hand them to their owner.

**Three mechanisms block deletion. No single enumeration sees all of them.**

| Mechanism | What it blocks | How it is found |
|---|---|---|
| A loaded module (image section) mapped from a file under the worktree | That file, and any hardlink alias of it | `find-worktree-holders.ps1` scanning the worktree |
| An open handle without delete sharing | That file | `find-worktree-holders.ps1 -Path <that exact file>` (Restart Manager; a named file only, never a directory) |
| A process whose current directory is inside the worktree | That directory and its ancestors | **Not detected — prevented.** Windows exposes no supported way to read another process's working directory. Keep your own session, and anything you launch, outside the target |

**An empty holder set never establishes quiescence.** It means nothing was found by the mechanisms scanned, which is not the same as nothing holding. Read `inspection.modules` before trusting a clean result: enumeration is bounded by your rights, not by correctness, and a large `inaccessible` count means the scan saw only part of the process table. Re-scan to empty before invoking cleanup — except on a deliberate Windows Wait submission, below, where you submit knowing a holder remains. And treat a refusal after a clean scan as evidence of a mechanism the scan missed; the ladder at the end of this section determines which.

### Identify

Run the read-only reporter from a stable directory outside the target:

```powershell
& "<this skill's base directory>\scripts\find-worktree-holders.ps1" `
  -WorktreePath "<pool root>\<project>\<repo>\<task>\worktree" `
  -WorkspaceRoot "<workspace root>"
```

It reports candidates and the evidence behind each. It ends nothing.
`-WorkspaceRoot` is required: the folder whose other module paths
`module_scope` compares against (below). It scopes the report and authorizes
nothing.

Each candidate carries a stable `process` identity (PID and creation time), its `observations` (each an evidence `kind` and the exact `path` that matched), and a `module_scope`:

- `target_only_within_workspace` — it loads modules under this worktree and under no other path inside the workspace root.
- `also_other_workspace_modules` — it also loads modules under some *other* path inside the workspace root, listed in `modules_outside_target`.
- `no_module_evidence` — found by handle alone.
- `incomplete` — module enumeration for that process did not finish, so no scope claim is made.

### Decide a fate

**`module_scope` establishes why a process is in the report. It does not establish whether ending it is authorized or safe.** Module evidence cannot show that a process is abandoned, belongs to you, holds no handles elsewhere, or is not a service. Confirm disposability with what the report does not carry, then assign each holder a fate:

- **End** — confirmed abandoned. The report carries no parentage or age; query the process tree yourself. A recorded parent PID that no longer exists is reliable evidence, corroborated by age beyond any plausible live task, and your own launch records settle it directly. **The converse does not hold** — Windows reuses PIDs, so a live process at that PID may be unrelated; validate by creation time, since a genuine parent started at or before its child. Never end a candidate whose `rm_applications` carries a service or critical application type, or any non-empty `service_short_name` — one PID can host several critical services. **An empty `rm_applications` array is not evidence that a process is not a service:** it is populated only in `-Path` mode, so a worktree-scan candidate always has an empty array.
- **Wait** — short-lived, or you cannot confirm abandonment. On Windows, submit cleanup anyway: a probe-stage block queues the request (exit 10), and drain retries it once the holder exits. Waiting costs nothing and cannot damage live work. On Linux nothing queues and the holder does not block deletion, so wait before submitting: re-scan until the holder has exited.
- **Hand off** — `also_other_workspace_modules`, a service, another owner's process, or anything you cannot resolve. Stop and report it. On Windows, handing one holder off does not bar submitting: once the others are resolved, a Wait submission may queue behind it. But the worktree is not disposed until that request drains, and your report says so. On Linux, submit only after the handed-off holder has exited.

Ending confirmed orphans is normally sufficient: requiring a user to close a live session is a sign the candidates were not examined.

**Revalidate immediately before acting.** A scan takes seconds, and a PID can be reused in that window. Re-run the reporter and require the identical `pid` + `creation_time` pair before ending anything. The report carries creation time as a FILETIME `{low, high}` pair, not a `DateTime` — compare it against a freshly reported pair, not against `Get-Process .StartTime`.

Then re-scan. If new PIDs appear where old ones stood, something is respawning them — stop and hand off rather than iterating. And if an earlier submission was queued, ending a holder can itself change the tree, since a process may remove temp files or flush a database on exit; the resubmission then no longer matches the bound inventory and cleanup returns `review` / 20. Submit again fresh.

### If cleanup still refuses

A refusal names the blocked entry in its result. Diagnose from that exact path — not from an arbitrary file, and not from the worktree root.

1. **Check the entry's attributes.** A ReadOnly attribute or a denying ACL produces Win32 5 with no writer at all.
2. **Compare file identity with canonical.** Run `fsutil file queryfileid` on the blocked entry and on the same relative path in the canonical checkout. It needs no elevation and works on directories as well as files.
   - **Identical IDs** — the two names share one inode, so a holder on the *canonical* side blocks the worktree name. This is the documented residual in *Operational evidence from an earlier retained worktree*. The holder is typically the user's live session: **stop and hand the case to its owner.** Do not end processes attributed to the canonical checkout.
   - **Different IDs** — this rules out sharing *with canonical only*. It does **not** establish that the file is independent: a default-backend install hardlinks from the package cache, not canonical. Go to step 3.
   - **Canonical has no such path** — expected for generated roots. Inconclusive by this means. Go to step 3.
3. **Query holders of that exact entry.** If the blocked entry is a **file**, re-run the reporter with `-Path <blocked entry>`; this resolves handle holders the worktree scan cannot see, and also finds image-section holders when the entry is a module. If the blocked entry is a **directory**, Restart Manager cannot query it and the reporter refuses with exit 20: the cause is a process whose working directory is inside the target. Check your own session and any shells you launched — and note that a process you launched earlier and never reaped may still hold its working directory here, in which case it is an End candidate, confirmed by the absent-parent and age signals above.
4. If none of the above resolves it, stop for review with the blocked entry, its File IDs, and the holder report. Do not force, prune, or delete outside the programs.

## Result contract

Each executable run writes one compact JSON object to stdout and one bounded,
control-sanitized plain summary to stderr. PowerShell `#requires` and host
parameter-binding failures occur before the program can establish this contract.

| Exit | Meaning |
|---:|---|
| `0` | Direct removal succeeded, or a drain pass has no pending/review/error result |
| `10` | A validated exact request remains pending |
| `20` | Input/state was refused or requires review |
| `30` | The one exclusive lock was unavailable; no target mutation occurred |
| `40` | Internal/tool error; no fallback ran |

`scripts/unlink-root-link.ps1` writes the same one-object stdout and bounded
stderr summary, always with a null `request_id`. It uses exits `0`, `20`, `30`,
and `40` only; it never returns `10`, because it creates no queued request.

Both programs write the JSON and summary straight to the process's standard
handles, bypassing the PowerShell pipeline: they appear in a shell tool call's
output, but assigning or redirecting an in-process `&` call captures neither.
To capture them in files, run the program in a child process with `-Command`
and its usual arguments (`-File` cannot pass a list to `-GeneratedRoot`, and
`-NonInteractive` makes a missing mandatory parameter fail instead of prompting):

```powershell
pwsh -NoProfile -NonInteractive -Command '& "<script path>" <arguments>; exit $LASTEXITCODE' > <stdout-file> 2> <stderr-file>
```

In this form a parameter-binding failure exits `0` just as a success does, but
with no JSON, so a run without JSON is unresolved whatever its exit code.

## Non-authority and stop boundary

The command provides no discovery, age/suffix/stale inference, merge/ref/history
operation, force/prune/unlock, process or service action, ACL/ownership takeover,
reboot deletion, arbitrary enqueue/import, content inspection of generated data,
wildcard purge, reparse-following traversal, package provisioning, or raw
recursive worktree/husk deletion. Stop when disposal authority, quiescence,
identity, scope, or registration is uncertain.

Worktree disposal does not authorize ref disposal.

The separate link-unlink command destroys one named entry and acquires no
authority over its target, over any descendant, or over the worktree.

The full access probe and immediate source/root/prefix/absence revalidation narrow
but do not eliminate the quiescence boundary: a writer can still act after the
last observation and before an exact native deletion. The caller must stop
writers. An observed topology change stops before the affected source deletion;
a recreated root namespace at the final pre-Git gate stops without Git. Crashes
and unclassified failures remain fail-closed. `DeletedCount == 0` is a live-call-
stack observation corroborated by exact post-failure revalidation, not a durable
filesystem transaction journal; a hard crash cannot infer it. The sole post-probe
retry exception is the fully proved first-entry zero-success origin above.

## Root-level link entries

`scripts/unlink-root-link.ps1` destroys one directory entry that is a link, and
nothing else. It exists because ordinary cleanup correctly refuses a submitted
generated root that is itself a link: a generated root grants recursive content
deletion, and if that boundary is a link the content belongs to another checkout.

Run it from a stable directory outside the target, after stopping writers (see *Stopping writers* above):

```powershell
& "<this skill's base directory>\scripts\unlink-root-link.ps1" `
  -WorktreePath "<pool root>\<project>\<repo>\<task>\worktree" `
  -LinkName "<one path component>"
```

`-LinkName` is one path component naming an immediate child of the worktree root.
It cannot contain `/` or `\`, and no nested path is accepted. Supplying it is the
caller's attestation that the exact named entry is owner-created, disposable, and
reconstructible; nothing on disk carries that information, so the command never
infers it from ignore status, shape, or age.

Under the same exclusive lock ordinary cleanup uses, the command proves: the name
is one component; the worktree is inside the configured pool and is an ordinary
non-reparse directory; the entry exists at the exact spelling and DOS coordinate
given; it is a directory, is a reparse point, carries the name-surrogate bit, and
has an accepted reparse tag; it is not ReadOnly; `git ls-files` reports no
tracked path beneath it; and, through cleanup's own checkout gate, the worktree
is the exact top level of one live registration of a linked (not primary)
checkout with a commit at HEAD, physically beneath the pool, whose admin's
`gitdir` file names it (`root_link_worktree_not_registered` otherwise, with the
gate's reason, such as `head_unavailable` for an unborn branch). Unlike cleanup it requires no ExpectedHead, admits a locked
registration, and does not check the caller's current directory. It then
re-observes the entry's type and identity (`root_link_changed` if either moved),
calls `RemoveDirectoryW` on the exact no-follow coordinate, and observes the
entry absent.

The command never resolves, reads, decodes, follows, or records the link's target.
That is a property of the unlink decision and the unlink operation. It is not a
claim that Git is target-blind: `git status --untracked-files=all` traverses a
junction and reports the target's files as worktree paths.

| Outcome | Exit | Meaning |
|---|---:|---|
| `removed` | `0` | The entry was unlinked and proved absent |
| `refused` | `20` | A check failed before the unlink, or the unlink was blocked; nothing was mutated |
| `review` | `20` | The unlink reported success but absence could not be confirmed |
| `busy` | `30` | The exclusive lock was unavailable; nothing was inspected or mutated |
| `error` | `40` | Internal or native error |

The command creates no queue record and acquires no retry authority. A failed
unlink leaves the entry in place and is simply re-run once the cause is fixed;
there is nothing to drain and nothing to resume. Destroying the entry grants no
authority over its target, over any descendant, or over the worktree, and it is
not disposal authority for the worktree itself.

## Linux

The three programs run on Linux through the same validation code as on
Windows; the native layer and the rules below differ. They need x86-64 with
glibc, a kernel whose `statx` reports mount IDs (5.8 or later), a filesystem
whose per-directory case flags can be read, Git 2.36 or later (for
`worktree list --porcelain -z`) and PowerShell 7.4+ (`pwsh`); anything else
refuses or errors rather than proceeding. The Linux path has been tested only
in WSL2 (Ubuntu 24.04.4, kernel 6.18.33.2-microsoft-standard-WSL2, ext4, Git
2.43.0, PowerShell 7.7.0 on .NET 11.0.0), as root and as an ordinary user. Root
is not required.

From `pwsh`, in a stable directory outside the target, after stopping writers:

```powershell
& "<this skill's base directory>/scripts/cleanup-worktree.ps1" `
  -WorktreePath "<pool root>/<project>/<repo>/<task>/worktree" `
  -ExpectedHead "<full lowercase object ID>" `
  -GeneratedRoot @("<exact-relative-owner-created-root>")
```

From a POSIX shell, wrap the same call in `pwsh -NoProfile -NonInteractive
-Command '...; exit $LASTEXITCODE'` as *Result contract* describes.

The pool root comes from the pool-root file under the passwd home (*Pool
root*); the lock `<pool root>/.cleanup/cleanup.lock` is the only runtime file;
Git is the file's recorded Git, as on Windows. A mount on Git's path is not
refused: a caller who can mount there can equally show cleanup a different
pool-root file, naming another Git (the namespace limit below), so the check
would close nothing, and it would refuse NixOS, whose store is a read-only bind
mount of itself. Recording fixes which binary runs, not that binary's contents
or its Git configuration. The root must be on
ext4 (`pool_root_filesystem_unsupported` otherwise, network filesystems
included; a root on drvfs or procfs, whose case flags cannot be read, refuses
earlier as `case_sensitivity_unknown`) and must not itself be a mount point
(`pool_root_mount_root`). Every
mount on the chain from `/` to the root, or to the pool-root file, must present
a whole filesystem: a bind mount of a subdirectory shows a directory from
elsewhere under that path and refuses (`pool_root_mount_in_path`,
`pool_root_file_mount_in_path`), as does a file that is itself a bind mount; a
separately mounted ext4 filesystem such as `/home` is crossed. Every Git call also
sets `core.ignorecase=false`: with it true, from the repository or
`~/.gitconfig`, Git matches the removal path ignoring case and can take a
different checkout. Independently, a registration whose path equals the
target's ignoring case refuses (`ambiguous_registration`). A passwd home that
is not an absolute, canonical UTF-8 path refuses (`linux_home_unavailable`).
The passwd entry and the pool-root file are the ones the process sees: run
inside its own user and mount namespace (`unshare`), which an unprivileged user
can create where the kernel allows it (WSL2 does), cleanup can be shown a
different home or file, and so a different root. That takes a deliberate
command, like calling the internal seams after dot-sourcing the program, and
the program does not detect it.

- **No-follow resolution.** Every native call opens each path component from
  `/` with `O_NOFOLLOW`. A symbolic-link ancestor refuses (`reparse_ancestor`)
  and is never read as absence, so pool, worktree, Git and queue ancestors must
  be real directories. As on Windows, the one following native call in the
  programs is the physical check of a tracked-tree link and of the current
  directory; setup also follows links, to record Git's final path.
- **Names.** Directory listings read exact names from the directory's no-follow
  descriptor (`getdents64`). A name that is not valid UTF-8, or that contains
  `\`, refuses (`unrepresentable_entry_name`) in the worktree, a generated root
  or the admin directory, because the program could not name it exactly; rename
  or remove it first.
- **Links.** A symbolic link is a link entry in the same three target classes.
  The dangling and tracked-tree classes accept a symbolic-link source, since a
  Linux link has no directory bit of its own; a tracked-tree target must still
  be an existing ordinary tracked directory. The target is classified from its
  raw text: one containing `\`, with `..` after a name (components compared
  ordinally), or ending in `/` or `/.` without naming an ordinary directory or
  nothing, refuses (`link_target_spelling_unsupported`), since the kernel would
  resolve it differently from its lexical form. A link is removed with
  `unlinkat` and never traversed.
- **Mounts.** An entry on a different mount from the worktree root, or one that
  is a mount root, refuses (`mount_point_inside_worktree`), as does a worktree
  that is itself a mount root (`worktree_mount_root`). Membership comes from the
  `statx` mount ID and mount-root attribute: a bind mount from the same
  filesystem keeps the source's `st_dev` and inode. Git's removal also deletes
  the linked admin directory (`<common>/worktrees/<id>`) recursively, through a
  mount, so the same rule covers it (`mount_point_in_worktree_admin`), with the
  `gitdir` binding above; an absolute `gitdir` must be exactly the path Git
  writes, so a hand-edited spelling such as `//` or `/./` refuses
  (`worktree_admin_unbound`). Both trees are inventoried before deletion and again
  before Git; planning and each deletion recheck their entries' mounts.
- **Coordinates.** Identity is device, inode and birth time, where the
  filesystem reports one (otherwise zero, which weakens detection of a reused
  inode). The physical
  coordinate is the device plus the path within that filesystem, from
  `/proc/self/mountinfo`, so bind-mount aliases of one directory share it. The
  no-follow coordinate that stands for the DOS coordinate is the descriptor's
  namespace path; Linux has no short names.
- **Case.** Paths compare ordinally. A directory with the case-folding flag
  refuses (`case_insensitive_directory`); one whose flags cannot be read, such
  as drvfs under `/mnt/c`, refuses (`case_sensitivity_unknown`). A filesystem
  that folds case without that flag, such as XFS formatted ASCII
  case-insensitive, is not detected, and the ordinal comparisons do not hold on
  it. A path or generated root containing `\` refuses.
- **Read-only.** An immutable or append-only entry takes the read-only refusal;
  the command never clears the flag. The delete-access probe requires write and
  search permission on the parent, no immutable or append-only flag on the
  parent or the entry, and the sticky-directory owner rule.
- **No pending retry.** Unlink succeeds on open files, so nothing corresponds to
  the Win32 5/32 block. A refusal before any deletion is `refused`/20; a probe
  failure, or a deletion or rescan failure once deletion has begun, is
  `review`/20; an internal fault is `error`/40. None writes a queue record: exit
  `10` never occurs, `-Drain` refuses (20) without initializing the layout,
  and no Linux run
  creates or reads the `pending`, `completed` or `review` directories. Native codes other than absence (2/3) are
  reported as `Linux errno N`.
- **Lock.** `flock(2)` on `cleanup.lock`. It excludes other invocations of
  these programs on the same pool root, including where
  `DOTNET_SYSTEM_IO_DISABLEFILELOCKING` disables .NET's own file locking. It is
  advisory: it does not stop other writers.
- **Quiescence.** A writer can still recreate files after the last observation,
  and a mount made in either tree after the final rescan is outside every
  check, so the window between the last check and Git's exit is not atomic.
  Stopping writers, and making no mount there until cleanup returns, remain the
  caller's act.

`scripts/unlink-root-link.ps1` accepts one root-level symbolic link of an exact
registered linked checkout, whatever the link's target and whether or not the
target exists, and removes it with `unlinkat` without reading or resolving the
target. Through the parent descriptor it unlinks with, it first re-proves that
the name is still the observed link (inode and birth time) on the checkout's
mount (`root_link_changed` otherwise); the name can still change between that
check and the unlink. An ordinary directory or file refuses
(`root_link_not_reparse`); `EPERM`, `EACCES`, `EBUSY` or `EROFS` refuses (20)
with the entry in place. `-LinkName` keeps the Windows filename rules.

`scripts/find-worktree-holders.ps1` reads `/proc/<pid>/fd`, `cwd`, `root`, `exe`
and `maps`. Descriptors are `handle` evidence in every scan, a working or root
directory inside the worktree is `cwd` evidence, and the executable and
file-backed mappings are `module` evidence. `-Path` restricts handle evidence to
that file and omits `cwd`. `inspection.handles.state` is `complete` only when
every live process's descriptor list, each descriptor link and its directory
links were read and no PID changed
process during its scan; otherwise, as for
any caller without root (other users' processes are unreadable), it is
`incomplete`, and an empty holder set says nothing about those processes. A
link whose read fails with "no such file", as a zombie's working directory and
executable do, holds nothing and does not make the scan incomplete.
Evidence is kept only for a process whose start time is unchanged after its
scan. A path ending in ` (deleted)` is matched as written and without that
suffix, and paths of processes in another mount namespace are compared as
reported. `-WorkspaceRoot` is required, as on Windows. An open file never blocks deletion on Linux and a
working directory is detected, so the table in *Stopping writers* describes
Windows.

## Disposable OpenCode dependency provisioning

Adapter Gate A established one scoped prevention rule: a disposable OpenCode
worktree that requires dependencies uses the Bun its build runs on (the version pinned by the build) with:

```powershell
bun install --backend=copyfile --frozen-lockfile
```

This is not a change to Bun's global or default backend, does not repair an
existing hardlinked tree, and supplies no disposal authority. Budget the one-run
warm/shared-cache observation of about 29.4 seconds and 1.924 GiB of dependency-
tree pathwise allocation. Relative to the paired default install, copyfile added
about 1.35 seconds / 4.81%; its identity-deduplicated reachable allocation within
the measured trees increased by 18.47 MiB / 0.947%. The external Bun cache was
excluded, so these figures are not an incremental-volume or controlled-benchmark
claim.

The default install's representative OpenTUI DLL shared the canonical File ID
`0x00000000000000000008000000286CB4`. Copyfile produced independent File ID
`0x000000000000000000020000004B3D07`, and that copy deleted successfully under
the same canonical no-delete-sharing hold that blocked the shared-identity file.

The cleanup command validates Bun-shaped links against the explicit nonoverlapping root
set and, for the observed links into `packages/**`, against the exact immutable-
HEAD tracked-tree proof above. This permits measured generated-to-generated and
generated-to-tracked workspace links without root inference, target traversal,
or deletion authority over tracked source.

## Operational evidence from an earlier retained worktree

On 2026-07-21, the committed v0.15 program first passed 49/49 disposable cases,
independent GPT source re-audit, an empty locked inventory-v3 cutover, and two
culture-independent read-only plans over the exact retained worktree, HEAD, and 41
submitted roots. Those plans reproduced digest
`329127e5c3ee2e470c9486d87d3ce8c8e5a4b8770401190ecfa8ae148a620630`
over 125,631 entries: 5,752 present generated-root links, 706 supported dangling
generated-root links, and 72 tracked-tree links, with no target-operand/proof
violation.

The first public cleanup then completed the entire non-mutating access probe and
successfully deleted a large subset of attested generated entries. A later actual
`DeleteExact` returned Win32 `5`; the command stopped before Git, returned
`review`, and created no queue record. Worktree path/identity, exact registration,
branch, refs, reachable-history representation, canonical product status and
sentinels, and production queue remained unchanged. Generated contents were
partially reduced, so that run cannot be reclassified or retroactively queued.

The explicitly reauthorized fresh residual baseline remains inventory version 3,
25,510 entries, all 41 root paths present, zero reparse sources, and digest
`1b16b88a2f91ea9ba95c97f8410f0d1b184f20c0a418e51b19099941d4c1ad37`.
Its deterministic execution entry zero is
`node_modules/.bun/@parcel+watcher-win32-x64@2.5.1/node_modules/@parcel/watcher-win32-x64/watcher.node`.
The worktree and canonical names share identity
`080CF8800CF86A58:1DBA350000000A000000000000000000`; both no-follow access
probes return zero, while the prior actual unlink returned `5`. This is consistent
with an in-use image-section hardlink but is persisted only as generic
`access_denied`. Disposable holder tests deterministically exercise Win32 `32`;
they do not claim to reproduce this operational `5` witness.

## Retained-tree read-only scale evidence

This dated evidence belongs to the historical inventory-v2 contract. Its digest
is preserved verbatim and is not a current inventory-v3 digest or retry authority.

On 2026-07-21, two independent fresh PowerShell 7 child processes planned the
same retained 37-root OpenCode tree without layout initialization, delete-access
probe, deletion, queue use, or fixture/registration mutation. Explicit `tr-TR`
and `sv-SE` process cultures produced the same inventory version 2 digest:

`ad3fe977abaf808127f839dc498a8e874e9502a6dbaae91b58ef852c90394a45`

Both plans contained 162,345 entries, 8,445 reparse sources, 8,372
`generated_root_target` links, 73 `tracked_tree_target` links, a maximum ordinary
path length of 315, and the same 37-entry root state (evidence SHA-256
`458e4354d7504fe3f2a85b272072183e8795c1f6cb90f2f5565409b5a97e8d01`).

| Explicit culture | Elapsed | Child-reported peak working set | Reduction from v0.11 peak |
|---|---:|---:|---:|
| `tr-TR` | 89.4834565 s | 706,207,744 bytes | 1,111,973,888 bytes / 61.158570% |
| `sv-SE` | 90.5946381 s | 710,762,496 bytes | 1,107,419,136 bytes / 60.908059% |

Against the prior 162.165-second run, elapsed time fell by 72.6815435 seconds
(44.819501%) and 71.5703619 seconds (44.134284%), respectively. These are
attended measurements of one retained tree, not universal performance claims.
They close the repeatable retained-plan and memory-reduction portion of the
operational scale gate.

## Full-size disposable operational scale evidence

This dated evidence likewise belongs only to inventory v2. The v2 plan hash and
its two-class count remain historical facts; v0.15 does not relabel or migrate them.

On 2026-07-21, an attended test used owner-marked GUID root
`<isolated test run root>`
and one detached linked worktree at exact HEAD
`aa7c6dbf459275a34628652efc973ff8b13697d9`. The GUID root, worktree path,
registration, and internal scratch queue are now absent.

The test used project-pinned Bun 1.3.14 at executable SHA-256
`9005d0d585d80425e9b715690de3e614651124c94458ef3d3a302ca1a6d3d813`
and exact argv `install --backend=copyfile --frozen-lockfile`. Installation
completed 4,632 packages in 36.4389999 seconds with an observed Bun parent-
process peak of 239,435,776 bytes. The representative 3,470,728-byte copyfile
OpenTUI DLL had independent raw File ID
`07994B00000003000000000000000000`; the canonical DLL remained
`B46C2800000008000000000000000000`.

A first fresh PowerShell child performed only exact validation, inventory-v2
planning, and the complete delete-access probe over the 37 submitted roots. The
plan digest was
`6e8a05abf9039fd96616fde595adc6a7339c7020f55bc4a00822fe4a1fdf02a7`
for 162,343 entries and 8,445 reparse sources: 8,372
`generated_root_target` and 73 `tracked_tree_target`, with no third class. Plan
construction took 88.2459397 seconds; probing took 274.5725836 seconds; total
was 362.8185384 seconds with 692,322,304-byte child peak. Target and
registration remained intact after this read-only/probe phase.

A second fresh child exercised the actual integrated generic core, not an
equivalent manual worktree cleaner. It returned outcome `removed`, defined and
process exit `0`, no request ID, and no pending/completed/review record. Total
elapsed time was 672.7845409 seconds with 693,993,472-byte child peak. The exact
target and registration were then absent.

Before/after comparison established equality for the canonical product HEAD and
ordinary status, complete worktree-registration porcelain, ref names/tips/types,
reachable-history/object representation, the recorded source-sentinel hashes
and mtimes, and the recorded config status/source hashes. This evidence is
bounded to those compared representations; it does not claim that every Git
administrative file or every arbitrary untracked byte was hashed. After those
checks, the now-registration-free owner root was removed through exact,
owner-bounded no-follow deletion. Production queue, deployed root BAT, retained
dependency fixture, and retained worktree registration remained untouched.

This is one attended operational-scale observation. It closes the disposable
copyfile-backed generic-core scale gate; it grants no authority over the retained worktree,
production deployment, mirror refresh, or optional launcher integration.
