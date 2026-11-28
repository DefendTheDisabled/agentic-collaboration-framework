# Pre-Drafting Templates & Format Examples

## Requirements Document Format

Map each required change to specific SPEC sections:

```markdown
| Change ID | Description | SPEC Sections Affected | Source | Priority |
|-----------|-------------|----------------------|--------|----------|
| D1 | Update Associate-Fresh model ID | §2.4, §5.3, §6.4 | Deployed config | Critical |
| D2 | Add ACF-Explorer agent | §2.6, §5.3, §5.4, §6.5 | User decision (Jan 27) | High |
| D3 | Rewrite Reasoning Protocol | §1.5, Appendix | Planning doc + user feedback | High |
```

**Priority definitions**: Critical = SPEC currently gives agents wrong information. Important = useful operational guidance missing. Minor = accuracy/completeness updates.

**Tips**:
- Change IDs enable referencing in audit results ("D1 ✅ Well-integrated")
- "SPEC Sections Affected" must be exhaustive — propagation failures start here
- Priority helps sequence drafting when context is limited

## Conflict Register Format

```markdown
| Conflict | Source A Says | Source B Says | Resolution |
|----------|-------------|---------------|------------|
| §6.2 recovery method | D4: `git checkout HEAD~1` | Phase 18 decision: use `git show` + `mcp_edit` | Apply Phase 18 decision (safety-critical) |
| §2.4 Fresh model | Config: `opus-4-5-thinking` | Report: `sonnet-4-5-thinking` | Config is ground truth — use `opus-4-5-thinking` |
```

**Tips**:
- Pre-resolving conflicts prevents the drafting agent from making ad-hoc decisions
- Include the reasoning — drafting agent needs to understand WHY

## Confirmed Decisions List Format

```markdown
| Decision | Rationale | Source | Date |
|----------|-----------|--------|------|
| Associates: "directed collaborators" | Technically accurate; directed not peers | User feedback | Jan 28 |
| PDF: all models native | Tested Jan 2026 | User + testing | Jan 28 |
| Inhibit Your Response (FRP §15): not a concern | "Think before you act is foundational" | User directive | Jan 28 |
```

**Tips**:
- These decisions are NOT open for re-debate during drafting
- The drafting agent may disagree — but must implement as directed
- Include rationale so the drafting agent understands intent

## Reverse-Mapping Template (SPEC-centric view)

For medium/large multi-source updates, a reverse mapping helps the drafter see what each SPEC section needs:

```markdown
| SPEC Section | Source Inputs | Key Changes | Notes |
|-------------|--------------|-------------|-------|
| §1.5 | Planning doc, user feedback | Rewrite Reasoning Protocol | User-revised version is authoritative |
| §2.4 | Deployed config | Update Fresh model ID | Config is ground truth |
| §5.3 | Deployed config, D1-D7 | Full refresh of agent definitions | Most compaction-vulnerable section |
```

## Divergence Report Format

For config-vs-SPEC sync operations:

```markdown
| Config File | SPEC Section | Discrepancy | Severity |
|------------|-------------|-------------|----------|
| opencode.json | §5.3 | Model ID mismatch: config has X, SPEC has Y | Critical |
| associate-fresh.md | §6.4 | Missing webfetch permission | Important |
```

## Scope Boundary Template

```markdown
### In Scope
- [List specific changes to make]

### Explicitly Out of Scope
- [List items that will NOT be changed, even if tempting]
- [Rationale for exclusion if non-obvious]

### Scope Expansion Rule
New discoveries during drafting → log for next version, don't expand current scope.
Log format: "DISCOVERED: [description] — deferred to v[next]"
```
