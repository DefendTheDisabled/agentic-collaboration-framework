# Snapshot-object recovery


The target is a **named file version**, not a file that looks like it. Bound the inquiry to the work that produced that version. OpenCode's snapshot objects can preserve uncommitted content that ordinary Git history cannot find, but they are **evidence, not backups**.

## Stop before touching evidence

- **Ordinary sources first.** If a commit, reflog entry, known checkout, or available user copy has the exact version, use that source. A dirty worktree by itself does not call for snapshot forensics.
- **Privacy and scope.** Establish read authority for the producer, repository, session, message and file, including any object stores you will access. If the selected material may hold secrets or credentials, do not inspect, copy, move, or retain its contents; notify its owner. An authorized read of other protected material does not authorize extracting, retaining, or committing it.
- **Preserve the producing store and its dependencies.** Pause any planned disposal, cleanup, `gc`, `prune`, `repack`, or repair that could alter the store, its source objects, or the records binding it to the version. Do not clean or restore the source worktree. Removing a checkout might destroy the binding without deleting the store; removing a test root that contains the data directory deletes the store itself. Raise the conflict with the disposal owner. No freeze is implied by your own read-only behavior: coordinate any needed quiescence with the runtime owner rather than stopping services or changing configuration on your own. Revalidate the required objects immediately before use.
- **No guessed producer.** Confirm the build that wrote the capture and its environment at that time. The layout, schema, and capture timing below describe acf-opencode on OpenCode v2.2.5. Recheck them for a different producer. An older capture imported into v2 can have snapshot fields in a v2 row; the row does not make it a v2 capture. If you cannot establish equivalence and binding, stop the exact-version recovery path and report the narrower evidence you have.

## What survives in the store

OpenCode writes a Git **tree** from its own index, not a commit or a ref for each capture. A tree ID has no author, parent, or capture timestamp; the session record supplies timing and context. Ordinary Git commands in the source repository do not inspect OpenCode's separate store. A new v2 store initializes its own Git directory and writes `objects/info/alternates` pointing to the source repository's common `objects` directory. An unchanged blob or subtree can live only in that alternate, not in the snapshot directory. Before reading, verify the actual alternates chain, including any further source alternates, against the authorized producer. An existing store can predate this layout. If the required object environment is missing or unclear, stop; don't add or rewrite alternates to make the store readable.

Capture requires a Git Location and enabled snapshots. It starts from the store's index, seeded from the source index when available, and updates paths scoped to the session's active directory. The refresh drops enumerated ignored paths. Its size check skips an untracked candidate when the filesystem reports a file over 2 MiB and the path is also untracked in the source index. An unchanged ignored entry or an entry outside the active directory can still be present from the index. An embedded repository recorded as a gitlink (`160000`) contributes a commit ID, not its files. The tree is not a full or atomic copy of the checkout. A missing path shows only that it is absent from that tree.

The store configuration sets `core.autocrlf=false`, but Git's indexing does not rule out attributes, clean filters or working-tree encodings. Identity with a Git blob establishes **captured bytes**, not necessarily the original working-file bytes. To assert the latter, rule out conversion at capture or establish identity independently against the original bytes.

In this v2 build, a successful capture can request packing immediately and then no more often than every ten minutes per live Location. Packing runs only once the store reaches 2,048 loose objects or 16 eligible local packs. It verifies that its new packs contain the selected object IDs before removing loose copies or old packs. A packing run may sweep temporary pack files and unindexed packs whose modification times are over an hour old; first-use preparation may sweep temporary indexes over an hour old. This is not an age-based prune of captured objects. The store can still be lost through directory disposal, external Git maintenance, or loss of its alternate objects. Do not apply an older build's retention window or infer guaranteed retention from v2 packing.

## Bind the store to the producing step

1. **Identify the milestone.** Find the assistant message for the step that completed it. Record the exact repository-relative path, completion evidence, and independent content discriminators the record actually gives (expected blob ID, byte size, first line, or line count). A caller's task-return wrapper is not the producer. Check the provenance and whether another writer could have changed the path before capture; don't infer ownership or chronology from the tree ID.
2. **Identify the producing data directory and database.** Use the build, launch settings and service that produced the record, not the environment of whichever client is open now. In that same CLI environment, `acf debug paths` lists labeled paths; `acf debug paths data` and `acf debug paths db` each print one path. `acf` is the command acf-opencode's launcher installs, or the one its first-run guide defines; use the host invocation for this installation. `data` already includes the `opencode` component. An ACF release defaults to `opencode-acf.db` and a run from source to `opencode-local.db`. `OPENCODE_DISABLE_CHANNEL_DB` can make the default `opencode.db`; `OPENCODE_DB` takes precedence and can select another file or `:memory:`. These commands report the invoking environment, not a remote or already-running service's environment. They can create directories and write or compact that environment's log; use recorded paths if the producer's environment no longer exists or those writes are not authorized. `:memory:` does not identify an on-disk database to inspect.
3. **Read only the exact records.** Use an authorized history reader that exposes the needed fields or a consistent read-only view of the producer's SQLite database. Treat the database and its `-wal` and `-shm` siblings as one owned unit. If you use SQL, open the existing database with SQLite URI `mode=ro` and set `PRAGMA query_only=ON` before querying. This is not a guarantee against SQLite sidecar activity on a live store. If you cannot assure non-mutation and a consistent read, ask the owner for a consistent read-only backup or export. Do not copy just the database file from a live store, checkpoint it, or use `immutable=1` on a live database.

   Percent-encode literal spaces, `?`, `#`, and `%` in the file URI's path. If the client does not accept SQLite URIs, use its own read-only option, such as `sqlite3 -readonly` on a plain path or `bun:sqlite` with `{ readonly: true }`. In the `sqlite3` shell, open read-only, then bind with `.parameter set :session '<id>'` and `.parameter set :message '<id>'` before enabling `query_only`: the shell's parameter bindings use a temporary table. The query needs `json_extract`, built in by default from SQLite 3.38.0. Earlier builds can provide it via JSON1; a later build can omit JSON at compile time. If it is unavailable, use a compatible read-only client or stop.

   Bind the exact identifiers as parameters, limit returned data to the needed fields, and require one matching assistant record:

   ```sql
   SELECT s.project_id AS current_project_id, s.directory AS current_session_directory,
          p.worktree AS canonical_worktree, m.seq,
          json_extract(m.data, '$.snapshot.end') AS end_tree,
          json_extract(m.data, '$.snapshot.start') AS start_tree,
          json_extract(m.data, '$.snapshot.files') AS changed_files,
          json_extract(m.data, '$.snapshotCoverage.status') AS coverage,
          json_extract(m.data, '$.metadata.acf.importedV1') AS imported_v1,
          m.time_created, s.version AS session_created_by
     FROM session_v2 AS s
     JOIN project AS p ON p.id = s.project_id
     JOIN session_message AS m ON m.session_id = s.id
    WHERE s.id = :session AND m.id = :message AND m.type = 'assistant';
   ```

   For step-based correlation require `coverage` = `covered`, `imported_v1` null, and the exact path as an entry in `changed_files`; otherwise treat the correlation as unconfirmed. `session_v2.version` records the build version at session creation, not proof of the build that ran this step.

4. **Derive the store coordinate.** Use the producing Location (the session's runtime directory and project at capture time), checked against its launch and worktree records. The query reports the session's current project and directory, which can change; `project.worktree` records the canonical checkout, which can differ from a linked worktree. Windows database paths can use forward slashes; the stored spelling is not the hash input. OpenCode discovers the repository from that Location's resolved project directory, looking upward for the nearest `.git` file or directory. Run the Git checks in this reference without inherited repository, index, object-directory, alternate, or configuration overrides. The probe from the directory containing `.git` is:

   ```sh
   git -C "<directory containing .git>" rev-parse --git-dir --git-common-dir --show-toplevel
   ```

   Resolve relative answers against the directory containing `.git`. On Windows, OpenCode maps Git's path to native Windows form and then takes the native real path, resolving case, links, and junctions. The hash input looks like `C:\Users\me\repo`, not `C:/Users/me/repo`. With the absolute Git top-level path (translate any drive alias first), for example:

   ```sh
   bun --no-env-file --no-install -e "process.stdout.write(require('node:fs').realpathSync.native(require('node:path').normalize(process.argv[1])))" "<absolute Git top-level path>"
   ```

   On Linux and macOS also take the filesystem real path on the producing host (for example, use `realpathSync` without `.native` in the command above). The store is `<data>/snapshot/<project-id>/<sha1>`, where `<project-id>` is the producing Location's project ID and `<sha1>` is the lower-case SHA-1 hex of the **exact real-path string** (UTF-8, no trailing newline). Do not rewrite case or separators after resolution. The path hash is distinct from Git's object IDs.

   For a store in this layout, verify that `git config --file "<store>/config" --get core.worktree` names the same producing worktree after path resolution and that `objects/info/alternates` names the source repository's common `objects` directory. Stop if the binding cannot be verified. Never choose a store by recency or because it is the only directory.
5. **Use the post-step tree.** `snapshot.end` is recorded from the capture after the step's work; `snapshot.start` is taken before its local tools run. This v2 runner starts a new capture for the next step, so the next row's `start` does not stand in for a missing `end`. Use the actual producing step, not a later turn. A missing end, an unresolved competing write to the path, or an ambiguous step, worktree, or producer means the correlation is unconfirmed. A later readable tree does not fill that gap.

   If work was lost through `/undo`, a still-staged native file revert can retain the pre-revert baseline tree in `session_v2.revert` at `$.snapshot`; later stages can reuse that baseline. Verify the producing store and the exact affected path in `$.restoreFiles`. Treat the baseline as a candidate: without the step correlation above, require an independently recorded full blob ID for the named version as well as the path, type, mode, and size checks below. Do not invoke `/undo` or `/redo` for discovery: they can change the live checkout and require a separate user decision.

## Verify the object without writing

**The snapshot Git directory can point at the user's live checkout.** A new store's config names that checkout as `core.worktree`, and its `index` is OpenCode's. Against the store, use only the read-only forms in this reference: the two `git config` queries, `cat-file`, `ls-tree`, `ls-files`, bounded `fsck`, and `hash-object` without `-w`. Commands such as `status`, worktree `diff`, `add`, `checkout`, `restore`, `reset`, `read-tree`, `stash`, and `clean` can refresh the store's index or act on the live checkout. Never use `fsck --lost-found` or `hash-object -w` against the store.

Use the verified snapshot Git directory (`<store>`), exact full Git object IDs, and an exact worktree-root-relative Git path. Pass paths as arguments, not shell expressions. The object-read examples disable replacement objects and lazy fetching. Git added `--no-lazy-fetch` in 2.45.0. If the installed Git does not support it, keep `--no-replace-objects` and check the store's effective configuration with `git --git-dir="<store>" config --includes --name-only --get-regexp "^(remote\.|extensions\.partialclone$)"`. Omit only `--no-lazy-fetch` if the query exits 1 with empty stdout and stderr (no matching keys). Use the same environment and configuration for the reads. If any key matches or the configuration cannot be verified, use a Git that supports the flag or stop. Do not fetch.

Confirm the tree ID resolves to a `tree`, then inspect the entry:

```sh
git --no-replace-objects --no-lazy-fetch --git-dir="<store>" cat-file -t "<end-tree>"
git --no-replace-objects --no-lazy-fetch --git-dir="<store>" --literal-pathspecs ls-tree --full-tree -z "<end-tree>" -- "<repo-relative-path>"
git --no-replace-objects --no-lazy-fetch --git-dir="<store>" cat-file -t "<blob-id>"
git --no-replace-objects --no-lazy-fetch --git-dir="<store>" cat-file -s "<blob-id>"
```

The NUL-terminated listing must have one entry for that exact path with mode `100644` or `100755`. The object type must be `blob`; a symlink is also a blob, so type alone is insufficient. Confirm at least one independently recorded content discriminator beyond path and status, and require all available discriminators to agree. A size or line-count match supports a uniquely correlated candidate; it does not independently prove byte identity. If the path, mode, type or discriminators disagree, or more than one candidate still fits, stop exact recovery.

Set explicit authorized output bounds before running any content or enumeration command. Use `cat-file -s` for the blob's byte size before reading it. Run `git --no-replace-objects --no-lazy-fetch --git-dir="<store>" cat-file blob "<blob-id>"` only into a consumer that enforces the byte bound and yields just the needed discriminator or, when authorized, writes the bytes to the destination. Keep raw content out of terminals and logs. For text comparisons, establish the encoding and line-count convention used by the milestone. If no bounded channel is available, stop.

When no message establishes correlation, and only if authorized to inspect the whole object set the command can traverse, `git --no-replace-objects --no-lazy-fetch --git-dir="<store>" -c core.fsmonitor=false fsck --unreachable --no-reflogs --full` can supply candidate tree IDs. Route both output streams through a consumer that enforces the authorized cap. Use tree IDs reported as unreachable or dangling. The scan reaches alternates; the store's index can keep its cached tree reachable, so even the newest capture may be omitted. An empty or truncated listing is not proof of absence. For a bounded read of the current index entry, use `git --no-replace-objects --no-lazy-fetch --git-dir="<store>" -c core.fsmonitor=false --literal-pathspecs ls-files --stage -z -- "<repo-relative-path>"`. That entry is not tied to a particular capture or message. Resolve candidate trees against the exact path, but don't designate a version by frequency, apparent age, size rank, or scan order.

## Classify the result before any write

| Finding | Claim you can make |
|---|---|
| **Exact captured bytes** | A confirmed regular-file entry in a correlated post-step tree or verified pre-revert baseline designates this readable blob. Record the source, path, mode, full blob ID and byte size. If an ordinary commit already carries it, say so. The snapshot alone is not durable. |
| **Reconstructable text or meaning** | A transcript, ordered edits against a verified baseline, or other evidence supports a reconstruction. Say what it supports; do not label it original bytes. |
| **Identity or provenance only** | A hash or metadata survives, but no verified content. The hash can test a later recovery; it cannot recreate bytes. |
| **Not recovered from the verified snapshots** | No verified snapshot object supplied the version. Say whether coverage, correlation or access was missing; do not call it globally unrecoverable. |

Before reporting the version gone, check ordinary sources and the exact producing tool-call records through an authorized, bounded reader. The native session store can retain tool inputs separately from snapshots: Write `content`, Edit `oldString`/`newString`, and the patch tool's `patchText`, at `$.state.input` of each `type = 'tool'` content entry (in `session_part.data`, or inline in `session_message.data.content`). These are requests, not proof of success or final bytes: a write can preserve a byte-order mark and run a formatter. If the relevant record cannot be read safely, say so. Absence in the snapshot store says nothing about the tool record.

## Materialize only in an authorized evidence worktree

**Stop unless explicit task or user authority names the repository, the objects and the permitted worktree, branch and commit scope.** Keep the user's checkout unchanged. Use a dedicated evidence branch at a defensible base from the target repository. The evidence repository must have its own checkout, Git common directory, index, and object storage, separate from the user's checkout, the snapshot store, and its alternates. A worktree linked to the user's repository still shares its object database; use a separate repository, such as a standalone clone with independent objects. Verify the evidence repository uses the store's object format and that Git is bound to its own index and objects. If the base or isolation cannot be verified, stop and ask the owner. Apply `/sub-git-hygiene` for worktree mechanics and `/sub-workspace-hygiene` for placement and retention.

1. Recheck the binding, object type and size. Resolve the exact destination at the recorded path for that milestone. Check for links, nested repositories, path aliases, platform-invalid names, and unrelated work before any write. Stop if the path or mode cannot be represented safely. Do not use `git restore`, `git checkout --`, or a whole-tree restore to place the bytes.
2. Transfer the verified blob directly from `cat-file blob` to a bounded, byte-preserving sink in that worktree. Direct native stdout redirection in POSIX shells and PowerShell 7.4+ preserves bytes, but does not enforce the bound by itself. Windows PowerShell 5.1 re-encodes with `>`; use a binary subprocess reader that passes paths as arguments and copies bounded stdout into a file opened in binary mode, for example with Python's `subprocess.Popen`. Enforce the verified byte count and reject short or over-limit output or a failed command. Keep stderr separate. Hash the written file with `git --no-replace-objects --git-dir="<store>" hash-object --no-filters -- "<absolute-recovered-file>"` (no `-w`). Require the full original blob ID. If it differs, do not stage; try one byte-faithful rewrite, then stop on a second mismatch.
3. If staging is authorized, stage **only** that exact path, with the captured regular-file mode.

   - Where normal staging preserves the bytes, use `git -C "<evidence-worktree>" --literal-pathspecs add -- "<repo-relative-path>"`; use `--chmod=+x` or `--chmod=-x` if needed to set the index mode.
   - Where filters, attributes, or `core.autocrlf` can transform the bytes, stage the exact blob without filters. **Only in the verified separate evidence repository**, run `git -C "<evidence-worktree>" hash-object -w --no-filters -- "<repo-relative-path>"`. If it returns the expected blob ID, run `git -C "<evidence-worktree>" update-index --add --cacheinfo "<mode>,<blob-id>,<repo-relative-path>"`. Filters can still make Git show a worktree difference; the index entry is what the commit records.
   - In either case, verify with `git -C "<evidence-worktree>" --literal-pathspecs ls-files --stage -z -- "<repo-relative-path>"`. Require one stage-zero entry with the exact path, blob ID **and** mode. A pre-stage file hash does not prove index identity. Stop without committing if the entry or staged footprint differs. Never silently downgrade an executable to `100644`.

4. If separately authorized to commit, date the reconstruction now. In the commit body record the milestone and its verified original completion time with its offset, the tree ID, path and mode, blob ID, size and (for text) line count, authority, and the designating session and message via a private evidence locator if needed. Do not expose private identifiers or session contents in shared history. Check the resulting commit's exact tree entry and footprint. An evidence commit records recovered content, not a commit that existed at the original time.

Hand the verified evidence branch and recovery findings to the owner, including unconfirmed or inaccessible versions. A worktree or a list of IDs alone does not make the content durable. Keep threatened-evidence disposal paused until needed versions are durably reachable and the disposal owner releases the hold. Recovery authorizes no merge, tag, push, or publication.
