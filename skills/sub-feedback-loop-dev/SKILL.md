---
name: sub-feedback-loop-dev
description: "Isolated test-environment methodology for live development where tests pass but production integration fails. Pair with `/sub-instance-interlink` for cross-instance observation and multi-model diagnosis. Load BEFORE deploying a plugin/app that works in tests but fails live, debugging integration needing runtime observation, or building an observe → diagnose → fix → restart loop."
---

# Feedback Loop Development


Isolated test environment methodology for debugging applications where unit tests pass but production integration fails. Uses instance-interlink for cross-instance observation and multi-model delegation for systematic diagnosis.

Load when: (1) deploying a plugin/application that works in tests but fails in production, (2) debugging integration issues requiring runtime observation, (3) developing features needing a feedback loop between code changes and observable results.

## Core Principle

**Build a feedback loop before debugging.** The loop: observe → diagnose → fix → clean → restart → observe. Without this, debugging is blind trial-and-error.

## Setup: Isolated Test Environment

**Bind code and runtime isolation.** A linked checkout does not isolate XDG state or databases. Record its canonical repo/revision together with the non-production launcher, project scope, XDG/state paths, ports, and supervisor in the workspace manifest; clean only that bound environment. See `/sub-workspace-hygiene` for the manifest and `/sub-instance-interlink` for launch mechanics.

### 1. Create the environment

```
testing/<project>-test-env/
  <project-name>/     # Real project data (NOT synthetic)
  config/opencode/    # Isolated XDG_CONFIG_HOME
  state/              # Isolated XDG_STATE_HOME
  share/              # Isolated XDG_DATA_HOME
  cache/              # Isolated XDG_CACHE_HOME
  test-<project>.bat  # Launcher with XDG overrides
  start-server.ps1    # Background server launcher (writes server.pid)
  reset-db.ps1        # Clean-slate reset with verification
```

**Critical**: Use REAL project data — not synthetic test files. Real data has the distributions, edge cases, and scale that expose integration bugs.

**Before setup**, identify from the codebase: the debug env var name, config file path, launcher entrypoint, and database location. Do not guess or use placeholders.

### 2. Enable debug logging

Enable both mechanisms (config may not activate until after parsing, missing early init messages):
- Environment variable in launcher (e.g., `set APP_DEBUG=verbose`)
- Config file: `"debug": true`

If the application has NO debug logging, **add it** before proceeding. Minimum: log init start/complete, each hook invocation, errors. Without observability, all diagnosis is guesswork.

**Timezone note**: Debug logs typically use UTC timestamps. Account for offset when correlating with observed behavior.

### 3. Launcher modes

Support three modes in the launcher:
- **TUI + API**: Interactive TUI with HTTP server on a port (user observes + agent drives)
- **Server only**: Headless HTTP API (agent autonomous testing)
- **Single message**: One-shot headless execution

### 4. Clean-slate protocol

Between test iterations for bug fixes:
1. Stop the exact isolated server. For an owned scratch home, run `retire-instance` with its exact `--instance` and `--generation` under **Who may stop it** in `/sub-instance-interlink`: `--owner` from your creating receipt for a headless, unhanded-over `agent-task` with no nonreleased client on it; otherwise `--reason` alone after the user's yes (or their declared unavailability), with exact acceptance of every in-use item it reports. For a project-specific launcher that is not Interlink's, use its manifest-bound PID procedure.
2. Delete application state (database, WAL, SHM)
3. Delete debug logs
4. **VERIFY deletion** (confirm files gone — don't assume)
5. Restart server
6. **Verify readiness**: the `serve` receipt, or `oc-interlink-v2 instance-address`, names the expected instance and generation, OR a project-specific known "ready" log line appears
7. Verify clean startup in debug log (fresh init, not cached state)

**When to clean slate vs keep state**: Clean slate for bug fixes (stale corruption masks whether your fix works). Keep existing state for feature verification (e.g., testing search quality against already-embedded data).

**If database is locked**: stop every process positively bound to that isolated environment. Do not kill by port or process name. Verify no exact manifest/lease PID remains. Wait briefly, retry. If still locked, move the isolated state directory aside and restart fresh.

## Diagnosis Workflow

### Phase 1: Observability

Before fixing anything, confirm you can SEE what's happening:
- [ ] Debug log captures init sequence with timestamps
- [ ] Debug log captures runtime behavior (hooks, pipeline stages)
- [ ] Database is queryable for ground-truth state (direct SQL, not app output)
- [ ] Timestamps enable timing analysis between operations

If observability fails, fix that FIRST. Everything else is blind without it.

### Phase 2: Systematic diagnosis

For each issue:
1. **Read the debug log** before making any changes
2. **Query the database** directly for ground truth
3. **Form a hypothesis** based on evidence
4. **Fix surgically** — minimal change targeting the root cause
5. **Clean-slate test** — verify from fresh start

For intermittent failures: run multiple clean-slate iterations. If reproduction is inconsistent, suspect timing/concurrency. Capture timestamps across runs to identify the variable.

### Phase 3: Multi-model analysis for complex issues

For optimization or unclear root cause, task 3 Associates in parallel:

| Lens | Asks |
|------|------|
| Code-level trace | Where exactly is time spent? Trace the execution path. |
| Research + first principles | What does documentation/literature say about this class of issue? |
| Practical verification | Are the claims true? Do proposed fixes actually work? |

Synthesize: unanimous findings → high confidence. Divergent → need resolution. Each model has blind spots; three in parallel catches what any one misses.

### Phase 4: Implementation and audit

1. **Implement**: Task one agent with specific, well-defined changes. Provide exact file paths, the bug with evidence, and constraints.
2. **Audit**: Task a DIFFERENT agent to review the diff independently. Ask about correctness, safety, test coverage.
3. **Principal judges**: Review both, fix audit findings, commit.

The principle is: implement by one model, audit by a different model. Evaluate based on current model capabilities for the task type.

**Escalate to user when**: diagnosis points to hardware/driver issues, fixes require architectural decisions, or root cause is in a third-party dependency.

## Instance Interlink for Testing

Load `/sub-instance-interlink` for the `oc-interlink-v2` command-line tool. Its **Dev/test feedback loops** section and the **Owned scratch homes** section of its `references/instance-lifecycle-v2.md` cover creating a scratch home, a local test model for runs without credentials, and every command; follow them where this outline is shorter.

**User observes while the agent drives tests**:
1. Serve an owned scratch home with a viewer: `serve --home <home> --db <db> --directory <project> --watch`. Tracked viewers are Windows-only; on Linux the operator attaches a native client in their own terminal, as that reference describes. Keep the receipt's service file, instance and generation.
2. Send or task with that generation's `--instance` and `--generation`, and collect each turn by its session and message handles. On `admission: "unknown"`, follow the receipt's `next`; never resend under a new message ID.
3. Read the debug log for diagnostics.
4. The user reports what they see (latency, noise).

**Autonomous agent testing** (headless):
1. `serve --home <home> --db <db> --port auto --json` starts a headless `agent-task` service. Keep its receipt: its `owner` is your no-ask stop authority only while the service stays headless and unhanded-over with no nonreleased client on it. If the test environment deliberately uses a project-specific PID launcher instead, keep that mechanism manifest-bound and do not treat it as an Interlink lease.
2. Trigger the plugin's initialization with `task --headless` (or `--async`) on that generation.
3. Read the debug log and query the database directly.
4. Iterate: collect every turn → `retire-instance` under **Who may stop it** → reset → `serve` a new generation (reuse does not reload changed config or plugins) → verify.

Every stop follows **Who may stop it** in `/sub-instance-interlink`. A reused service returns `owner: null`. Stopping it, a handed-off home, or a service with open viewers, running sessions or unknown states takes the user's yes and `--reason` alone, even as its creator, with exact `--accept`, `--accept-active` or `--accept-incomplete` for each item its in-use report names. If a tasked session goes quiet, follow that skill's **Diagnosing a quiet session** before sending it anything more.
**Cache TTL optimization**: When waiting for background processing (embedding, indexing), check in at intervals just under your API provider's prompt cache TTL. This keeps the conversation cached during waits.

## Coordination Document

For multi-phase work, create a coordination relay file that all delegated agents read:

```markdown
# [Task] — Coordination Document
## Mission
## Test Environment (paths table)
## Success Criteria (phased checkboxes)
## Findings Log (timestamped table)
## Agent Activity (timestamped table)
## Design Notes
```

Place at `Artifacts_Agents/relay-files/`. Update after each phase. All agents read before starting their task.

## Anti-Patterns

| Anti-Pattern | Why It Fails | Instead |
|-------------|-------------|---------|
| Debug iterations in production | User restarts for each attempt | Build isolated test env (a deliberate pre-merge field test is a different instrument; see `/opencode-recovery-and-field-testing` if installed) |
| Test against accumulated state | Corruption masks whether fix works | Clean slate for bug fixes |
| Fix multiple issues at once | Can't tell which fix helped | One issue per cycle |
| Trust "tests pass" as deploy-ready | Unit tests use mocks | Integration test with real data |
| Single-model analysis | Each model has blind spots | Multi-model with different lenses |
| Implement without audit | Models take shortcuts | Implement → independent audit → commit |
| Skip observability | Everything downstream is guessing | Fix debug logging FIRST |

## Verification Tools

Create these project-specific scripts per test environment:

| Script Type | Purpose |
|-------------|---------|
| DB state check | Quick row counts, status distributions |
| Stability suite | Schema, indexes, WAL, constraints, read/write health |
| Reset script | Stop the exact manifest/lease-owned process, delete DB/WAL/SHM/logs, verify deletion |
| Seed script | Insert test data for feature verification |
| Start script | Launch server, write PID, verify readiness |

These are project-specific — create fresh per environment. Database schemas and queries differ per application.

## Platform Notes (Windows)

Shell escaping between bash, PowerShell, and cmd is a constant friction source. Mitigations:
- Write `.ps1` or `.ts` scripts instead of inline PowerShell in bash (avoids `$` variable mangling)
- Use `bun run script.ts` for utilities (cleaner than `bun -e` with escaping)
- Use `cmd.exe /c` prefix for Windows-native commands from bash
- `oc-interlink-v2` exists specifically to avoid curl/Invoke-RestMethod escaping issues
