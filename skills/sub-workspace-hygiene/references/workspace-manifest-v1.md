# Workspace Manifest v1


## Envelope

The canonical repository remains at its established project path. The envelope contains only a registered linked checkout and its sidecar metadata; allocating the envelope relocates neither the repository nor its Git history. `/sub-git-hygiene` owns removal effects and safeguards—remove the envelope only after that procedure verifies that the linked checkout and its Git registration are gone, as a plain test root whose marker is this manifest, once the manifest records a `closed` or `abandoned` status and its disposition (`SKILL.md` → *Remove a plain test root*).

A worktree lives inside an envelope so its lifecycle metadata doesn't pollute the checkout's Git status:

```
<worktrees root>\<project>\<repository>\<task-or-session>\
    workspace-manifest.json   # metadata, OUTSIDE the checkout
    worktree\                 # the `git worktree add` target
```

The manifest is **progressive** — not a form to fill out up front. Record only what becomes load-bearing at each boundary:

- **At allocation:** project/repo, canonical/worktree paths, branch (or detached base) plus the full base commit, owner agent + session (or owner note), purpose, verified timestamps with the source's UTC offset, and status.
- **When exercised in a live runtime:** the launcher/profile, project-scope directory, all four XDG roots, database/state paths, ports, and supervising process/owner. *This is the mandatory-when-live part* — it is what makes the runtime binding verified rather than assumed.
- **At pause/closeout:** updated status and a disposition that records confirmed disposal authority plus either the durable output (commit/patch/artifact) or authorized abandonment; use a review-triggered hold object only when disposition remains uncertain.

It records no secrets. Worktree create/remove mechanics live in `/sub-git-hygiene`.

**Manifest schema v1** — write timestamps through `/sub-datetime-protocol`. `runtime`, `hold`, and `disposition` are `null` until their boundary is reached:

```json
{
  "schema_version": 1,
  "project": "sample-project",
  "repository": "sample-repo",
  "canonical_repo": "<projects root>/sample-project/sample-repo",
  "worktree": "<worktrees root>/sample-project/sample-repo/fix-serialize/worktree",
  "branch": "agent/fix-serialize",
  "base_commit": "0123456789abcdef0123456789abcdef01234567",
  "owner_agent": "<agent-name>",
  "owner_session": "<session-id>",
  "owner_note": null,
  "purpose": "reproduce and fix a serialization bug without disturbing the canonical checkout",
  "created_at": "2026-07-17T14:40-06:00",
  "updated_at": "2026-07-17T14:40-06:00",
  "status": "allocated",
  "runtime": null,
  "hold": null,
  "disposition": null
}
```

Field semantics:

- `branch` is the task branch, or the exact string `"DETACHED"` for an intentional detached-HEAD checkout; `base_commit` is the **full** resolved commit SHA either way.
- Exactly one of `owner_session` or `owner_note` is non-null (`owner_note` = a human-readable owner + how to reach them, used when no session id exists). A root with no reachable owner cannot be safely cleaned by anyone else.
- A takeover (`SKILL.md` → *Stop rather than delete*) sets the owner fields (one locator), `status`, and `updated_at` for the current work, and appends to `purpose` the new purpose, the prior owner and session, and the record that transferred the work. An unresolved `hold` stays in force.
- `status` is one of `allocated | live | paused | closing | closed | abandoned`.
- `runtime` stays `null` until the worktree is exercised live; then replace it with this exact object shape (arrays may be empty only when that resource truly is unused):

```json
{
  "launcher": "<agent work folder>/opencode-test-env/test-opencode.bat",
  "profile": "opencode-test-env",
  "project_dir": "<agent work folder>/opencode-test-env/project",
  "xdg": {
    "config": "<agent work folder>/opencode-test-env/config",
    "state": "<agent work folder>/opencode-test-env/state",
    "cache": "<agent work folder>/opencode-test-env/cache",
    "data": "<agent work folder>/opencode-test-env/share"
  },
  "databases": [
    "<agent work folder>/opencode-test-env/share/opencode/opencode.db"
  ],
  "state_paths": [
    "<agent work folder>/opencode-test-env/project/.state"
  ],
  "ports": [5099],
  "process_owner": {
    "mode": "background",
    "supervisor": "<launcher-or-session-id>",
    "pid": null,
    "pid_file": "<agent work folder>/opencode-test-env/server.pid",
    "started_at": "2026-07-17T14:40-06:00"
  }
}
```

- `state_paths` lists mutable application/project state not already fully represented by the four XDG roots or `databases`; it may be empty only when no such state exists.
- `process_owner.mode` is `synchronous` or `background`. For a synchronous run, `pid` and `pid_file` may both be `null` because the invoking session is the supervisor. For a background run, at least one of `pid` or `pid_file` is non-null. `supervisor` and `started_at` are always required.
- `hold` stays `null` unless disposition is genuinely uncertain; then use this exact object shape:

```json
{
  "review_trigger": {
    "type": "timestamp",
    "value": "<verified-local-timestamp-with-UTC-offset>"
  },
  "owner_agent": "<agent-name>",
  "owner_session": "<session-id>",
  "owner_note": null,
  "reason": "<why disposition is unresolved>"
}
```

  `review_trigger.type` is `timestamp` or `event`; for an event, `value` names the event. The same exactly-one-of `owner_session`/`owner_note` invariant applies. Reaching the trigger causes reassessment, never deletion.
- `disposition` stays `null` until closeout; then replace it with this exact object shape (shown with one valid enum value):

```json
{
  "kind": "commit",
  "reference": "<full commit SHA>",
  "authority": "<user/project instruction, cleanup contract, or authority-bearing decision>",
  "rationale": "<one sentence>"
}
```

  `kind` is exactly one of `commit`, `patch`, `artifact`, or `abandoned`; `reference` is the corresponding commit SHA, patch/artifact path, or abandonment record. `authority` identifies the authoritative signal that permits disposal. For `abandoned`, the record must identify the authority-bearing instruction, cleanup contract, or decision that authorized abandonment; workspace ownership, location, age, or absence of a protection marker do not establish disposal authority.
- The manifest holds **no secrets** — reference a secret by name/location, never its value.

**Collision = stop.** If an envelope or manifest already exists at the target path, do **not** overwrite or reuse it — another owner may hold live work there. Resolve its ownership first (`SKILL.md` → *Stop rather than delete* covers a finished owner whose work has passed to yours), then take it over deliberately or allocate a fresh task directory.
