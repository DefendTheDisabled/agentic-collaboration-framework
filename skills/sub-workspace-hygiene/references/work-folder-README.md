# Agent work folder

Agents' working files go here by default: run roots and their outputs and dependencies, notes, data copies, evidence.
Programs' own temporary files, and files deleted in the same command, go in the host's temp root, where it has one, instead.

- Start each top-level folder with owner.json: session, project, purpose, release (an ISO date or a condition); add hold or "credentials": true when they apply. OpenCode's own images\ folder needs none: its per-session folders are named by session.
- Treat this work folder as unbacked; it is not a Git repository. Commit small records you cannot regenerate to the owning project's repository; keep larger irreplaceable data in that project's Artifacts_Data\ folder (acf-system.md, Artifact Directories).
- Nothing is deleted automatically. List the items worth reviewing:
  `python -I "<config directory>/skills/sub-workspace-hygiene/scripts/report-work-folder.py" --root "<agent work folder>"` (or omit `--root` where `OPENCODE_WORK_DIR` is set).
  The report suggests; it never decides. Delete only after confirming the owner's release condition and that nothing still uses the item, under /sub-workspace-hygiene's rules.
