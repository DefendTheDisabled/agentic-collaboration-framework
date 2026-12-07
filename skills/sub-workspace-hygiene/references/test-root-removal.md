# Removing a plain test root


`scripts/remove-test-root.ps1` removes one plain test root on Windows: a folder created for a run, test venue or fixture and removed as one owned unit. The root has a marker at its own top: the work folder's `owner.json` (`SKILL.md` → *Child/test-run roots*) or, for a worktree envelope whose checkout and registration are gone, its `workspace-manifest.json` (`references/workspace-manifest-v1.md`). It is not itself a Git checkout or Git directory, it holds no other marked folder, and no repository that encloses it tracks anything in it. A registered linked checkout goes through `scripts/cleanup-worktree.ps1` (`references/worktree-cleanup.md`); files inside a store that real sessions use are `SKILL.md` → *Delete test output from a production store*; a loose file is not a root. On Linux the program refuses `platform_unsupported`, survey included: Linux removal is held in this version.

Deletion cannot be undone, and a wrong or truncated path can name a parent folder that holds the intended root and everything beside it. That parent holds the intended root's marker below its own top, and the program refuses any folder with a marker below its top or none at it, so that mistake becomes a refusal. An `owner.json` that records `root` is bound to that folder: copied or moved elsewhere, it refuses.

## What the caller establishes

The program's checks observe the tree when they run; they hold nothing in place. Three things hold only because the caller makes them hold, from the survey until the program returns:

- **Authority** over everything in the root: `SKILL.md` → *Stop rather than delete*. Submitting a root states that this authority is established; the program refuses where its evidence contradicts that statement and grants nothing, so passing every check is not evidence of authority. Taking over a root grants none over what it already held, and writing or editing a marker records facts and grants nothing.
- **Quiescence:** nothing opens, writes or changes anything in the root, or the index of a repository that encloses it. The program ends no process; stopping writers is `references/worktree-cleanup.md` → *Stopping writers* (end, wait or hand off).
- **A stable tree:** nothing renames, moves or replaces with a link the root, its ancestors or any folder in it. The program opens each entry by its full path and declines to follow a link only at that entry, so a folder above it replaced by a junction during the run is read through. At deletion, an entry whose final path differs from the inventoried one stops the removal there: that catches a redirect at the entry being deleted, not every change to the tree.

Before submitting, also:

- promote what keeps value (`references/artifact-retention.md` → *Promote before purge*) and confirm it is committed where you kept it; the program does not check;
- for an OpenCode producing store whose named version is still needed, follow `SKILL.md`'s trigger for snapshot-object recovery; the survey's `repositories` lists the Git directories it found, OpenCode snapshot stores included;
- rule out what outside relies on the tree: an outside checkout using a Git directory inside it, Git alternates pointing in, launchers, README rows or `.gitignore` lines naming its path. The program cannot see inbound references; repair them after removal (`references/artifact-retention.md` → *Applying the decision at closeout*).

## Survey, then remove

From a `pwsh` process whose working directory is outside the root:

```powershell
& "<this skill's base directory>\scripts\remove-test-root.ps1" -Root "<root>" -Survey
& "<this skill's base directory>\scripts\remove-test-root.ps1" -Root "<root>" `
  -ExpectedInventory "<inventory.digest from the survey>" `
  -Authority "<the record that authorizes disposal>" -Kept "<where kept material went, or none>"
```

Spell the root as its full path, as the filesystem spells it. The survey runs every check and changes nothing. Its `inventory.digest` commits the tree's metadata as the survey saw it: the root's path, physical location, filesystem and parent; each entry's relative path, kind, attributes, reparse tag, size, write time, link count and identity, and for a junction its target and the SHA-256 of its reparse data; and the SHA-256 of every marker and Git control file it read. Read `marker`, `top_level`, `links`, `repositories` and `enclosing_repositories` before removing. `top_level`, `links` and `repositories` hold at most 50 items each, with their totals in `top_level_count`, `inventory.links` and `repositories_count`; the lists show what the tree holds, not what to keep. The removal repeats every check and refuses `inventory_changed` unless the tree still matches the digest; after any change, survey again. `-Authority` and `-Kept` are checked only for form and go into the receipt as given.

## Checks and refusals

Each check refuses before anything is deleted; the refusal reason is the result's `reason`. Checks the program shares with `cleanup-worktree.ps1` can refuse with reasons not listed here, such as `physical_path_unavailable` or `dos_coordinate_unavailable`; every refusal stops the same way.

| Check | Refusal reasons |
|---|---|
| Windows, build 17763 (1809) or later; the process has not loaded an older copy of the shared native layer (start a new `pwsh` process) | `platform_unsupported`, `unsupported_platform`, `platform_layer_stale` |
| Removal only: the digest is 64 lowercase hex characters; `-Authority` and `-Kept` are non-blank, at most 4,000 characters | `invalid_parameter` |
| The root is absolute and local, spelled as its own full path (one trailing separator allowed, no `.` or `..` components, no `/`); not a drive root; exists; is a directory | `root_not_canonical`, `invalid_path`, `unsupported_path_form`, `path_not_absolute`, `path_too_long`, `root_filesystem_root`, `root_missing`, `root_not_directory` |
| No link, junction or other reparse point from the volume root down to and including the root, checked before the program resolves the root's coordinates or opens anything in it | `reparse_ancestor` |
| No `Artifacts_Data` or `Artifacts_User` folder above the root | `protected_location` |
| The root is spelled as the filesystem spells it, not through a short name or substituted drive; spellings that differ only by ASCII case count as the same, and any other case difference refuses; a fixed NTFS volume | `root_alias`, `name_equivalence_unproven`, `root_filesystem_unsupported` |
| The caller's working directory is outside the root | `current_directory_inside_target`, `current_directory_alias_inside_target` |
| The installation's pool-root file (`references/worktree-cleanup.md` → *Pool root*), when present, can be read, and the pool it records passes cleanup's checks where it stands (canonical, existing, reached through no link); the root holds neither this program's folder, the worktree pool root it names, nor the Git it records. Without the file there is no pool to keep clear of and no recorded Git; a recorded Git that fails its checks leaves the pool protected and Git unavailable. Either way each check below that needs Git refuses | `setup_unreadable`, `pool_location_unverified`, `root_contains_program`, `root_contains_pool`, `root_contains_git` |
| The root is not a Git checkout or Git directory and is not inside a Git directory | `root_is_repository`, `root_in_git_directory` |
| Every working tree that encloses the root (each folder above it holding `.git`): the recorded Git reports that folder as its top level and lists its whole index, which holds no entry at, below or above the root, a gitlink included, compared ignoring case. Without the recorded Git, or if Git cannot read an index, the root refuses | `tracked_content`, `repository_check_unavailable` |
| Exactly one marker at the top, an ordinary file of at most 64 KiB, read through a handle that does not follow a link at the marker itself | `marker_missing`, `marker_ambiguous`, `marker_malformed` |
| `owner.json`, parsed by `scripts/report-work-folder.py`'s rules (a duplicate key, at the top level or inside `hold`, also refuses), then its stops in this order: `credentials: true`; any `hold`, even one whose `until` has passed; a `root` naming another folder; a `release` date that is today or later. A condition release is the caller's to confirm | `marker_credentials`, `marker_hold`, `marker_root_mismatch`, `name_equivalence_unproven`, `marker_release_not_reached` |
| `workspace-manifest.json`, strict JSON without duplicate keys at its top level or inside `disposition`: schema 1; `hold` null; `status` `closed` or `abandoned`; a `disposition` with `kind`, `reference` and `authority`; `worktree` a direct child of the root and absent; the canonical repository's worktree list, read with the recorded Git, no longer names it | `marker_hold`, `marker_not_closed`, `marker_not_disposed`, `marker_root_mismatch`, `marker_worktree_present`, `envelope_registration_present`, `envelope_registration_unverified` |
| Every entry: readable; no `Artifacts_Data` or `Artifacts_User` folder; names distinct ignoring case; junctions are the only links admitted (symbolic links, volume mount points and other reparse points refuse); each directory, the root included, case-insensitive | `entry_unreadable`, `protected_location`, `unrepresentable_entry_name`, `reparse_unsupported`, `mount_point_inside_root`, `case_sensitive_directory`, `case_sensitivity_unknown`, `inventory_changed` |
| No entry named `owner.json` or `workspace-manifest.json` below the top, of any kind: each marked folder is removed on its own | `nested_marker` |
| Nested Git stays inside the root. Every path a Git control file names (a `.git` file's one-line `gitdir:`, `commondir`, `core.worktree`, each `worktrees/*/gitdir`) is taken exactly as written there and must be fully qualified or plain relative; a relative path is taken against Git's base for that file (the `.git` file's folder; the Git directory for `commondir` and `core.worktree`; the record for its `gitdir`). A path rooted at a drive without being fully qualified (`\x`, `/x`, `C:x`) refuses, as does one with a component other than `.` or `..` that begins or ends with whitespace or ends with a dot. The path must exist and is placed by its final physical location, links followed. A `.git` file names either a Git directory inside the root with HEAD, `objects/`, `refs/` and a `config` file, or a linked checkout's record. A directory with a `commondir` or `gitdir` file, or in a Git directory's `worktrees/`, is a record whatever else it holds: it must sit in the `worktrees/` of the Git directory its `commondir` names, and its `gitdir` must name an ordinary `.git` file that names it back. A Git directory with a record's files anywhere else, an orphan record, refuses. Configuration is read by the recorded Git's own parser; a configuration that includes other files, a record's `config.worktree`, or an enabled `extensions.worktreeConfig` refuses. Self-contained nested repositories are removed | `nested_checkout_external`, `nested_repository_worktrees`, `nested_git_unsupported`, `git_pointer_unresolved`, `repository_check_unavailable` |
| Removal only: the tree matches the survey's digest | `inventory_changed` |
| The in-use check: every entry, the root included, opens once sharing nothing, reading and writing nothing: for read, write and delete access (read and delete for a ReadOnly entry), or, for a junction, which the program never reads into, attribute and delete access only | `entry_in_use`, `entry_access_denied`, `entry_probe_failed` |
| The top marker, read again after the in-use check and again just before the first deletion, is the same file with the same bytes | `inventory_changed` |

The in-use open fails while any other handle has the entry open with read, write, delete or execute access, in any sharing mode; while a process has the directory as its working directory; and while a module is loaded from the file, unless the file is ReadOnly. It does not see handles opened only for attributes or other metadata, a data view a process mapped read-only and whose handle it then closed, or a module loaded from a ReadOnly file. `scripts/find-worktree-holders.ps1 -Path <file>` can name a file's holder.

## Deletion, and where it can stop

The program deletes junctions by their own names first, then files, then directories deepest first, then the top marker, then the root; it writes one line to stderr before the first deletion. Each entry is deleted through its own handle, opened exclusively and without following a link at that entry. On that handle the program confirms the entry's kind, reparse tag and, for a junction, reparse data; its identity; its ReadOnly attribute; for a file, its size and write time; and that its final path is the root's checked physical path plus the entry's inventoried relative path. A ReadOnly entry is deleted with the ignore-ReadOnly flag and its attribute is never cleared, so another hard link to the file keeps it. A directory whose last child's name is still being released gets one attempt and up to ten retries, about a second in all, each through the same checks.

Any mismatch or failure stops deletion at that entry. If nothing was deleted the result is `refused`; otherwise it is `review`, and the rest of the tree stays as it is. Neither carries retry authority, and neither is a reason to fall back to a recursive delete, which checks none of the above: find and resolve the cause, then survey and remove again. A run that is interrupted may leave a partial tree, with its stderr line and possibly no result. An unexpected error once deletion has begun gives `review`, even if no entry was counted as deleted.

## Result contract

One JSON object on stdout and a one-line summary on stderr, captured as `references/worktree-cleanup.md` → *Result contract* describes. `outcome` and exit code:

- `surveyed` (0): every check passed; nothing changed.
- `removed` (0): every planned deletion succeeded, and the root's name is absent from the parent it was checked in, that parent still having its checked identity and physical path.
- `refused` (20): a check refused, or the first deletion stopped; nothing was deleted.
- `review` (20): deletion began and stopped (`failed_entry`, `deleted`), or the root's absence could not be confirmed (`absence_unconfirmed`).
- `error` (40): the program could not complete. A result the program could not write also exits 40, with a stderr line saying the outcome is unknown: survey the root again.

The JSON is the program's own result. An error before the program starts, such as a missing parameter or a platform layer that fails to load, leaves PowerShell's own error and exit code instead.

Other fields: `reason`, `message`, `details` (up to 20 paths), `marker` (what was read; for `owner.json`, only the names of unknown keys), `inventory` (format, digest, counts, bytes), `top_level` and `top_level_count`, `links` (path, kind, target), `repositories` (each Git directory or `.git` file, the Git directory it is or names and, where set, its resolved `core.worktree`) and `repositories_count`, `enclosing_repositories` (each top level and its index entry count), `liveness`, `authority`, `kept`, `deleted`, `failed_entry`, `started_at` and `finished_at` with the machine's offset, `program` (its path and SHA-256, and the shared layer's), `caller_session`, `exit_code`.

## Limits

- The digest commits metadata, not contents: a same-size rewrite that restores its write time matches.
- Markers, Git control files and enclosing indexes are read once per pass; only the top marker is read again before deletion. Changes to the rest during a run are excluded only by the caller's quiescence.
- Names are compared three ways. A name a caller or a record supplies (the submitted root, `owner.json`'s `root`, a manifest's worktree, the top level Git reports) must match the filesystem's spelling exactly or differ only in ASCII case; NTFS and .NET fold some non-ASCII letters differently, so any other case difference refuses. A path a Git control file names is instead resolved to its final physical path, which follows links and filesystem aliases such as short names, and that path is compared ordinally with the root's. Matches that refuse (enclosing index entries, protected and marker names) compare ignoring case as .NET folds it. That NTFS never treats as one name two spellings .NET keeps apart was sampled (21 pairs, none found), not proven for every character.
- On Windows the in-use check of a file or directory needs read and write access, so one this account could delete but cannot open for reading and writing refuses `entry_access_denied`. A junction opens for attribute and delete access only, so an ACL that denies listing, as Windows' and Edge's compatibility junctions do, does not by itself stop its removal by name. Delete access can come from the junction's own ACL or from its parent folder's right to delete children; a junction granted neither refuses `entry_access_denied`. An entry in use in a way the check does not see stops deletion at that entry if Windows then refuses the deletion; a module loaded from a ReadOnly file does so with the file intact.
- Windows symbolic links refuse by their reparse tag; junctions are unlinked by name.
- Tested on Windows 10 22H2 (build 19045), non-elevated, on NTFS. Elevated Windows, other accounts, and network or redirected folders are untested.
