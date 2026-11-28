# Changelog Structure & Templates

## Date Precision
- Full date known: `Mon D, YYYY` (e.g., `Jan 7, 2026`)
- Month/year only: `Mon YYYY` (e.g., `Jan 2026`)

## Version History Table (Summary)

Place this table in the paired `{DocName}_CHANGELOG.md` file:

```markdown
| Version | Date | Summary |
|---------|------|---------|
| 1.3.7 | Jan 7, 2026 | Brief one-line summary |
| 1.3.6 | Jan 5, 2026 | Brief one-line summary |
```

## Detailed Changelog (Per-Version)

Place in the paired `{DocName}_CHANGELOG.md` file, below the summary table:

```markdown
### v1.3.7 Changelog Summary
**From v1.3.6**:
1. **Category**: What changed
   - Specific detail about the change
   - Another specific detail
2. **Category**: What changed
   - Specific detail
```

## Key Principles

**Specificity enables verification**: Each changelog entry should be specific enough that someone can verify the claim by searching the document. "Updated agent config" is unverifiable. "§5.3: Removed `-collaborative` variants, updated Associate-Fresh model to `opus-4-5-thinking`" is verifiable.

**Draft vs. Final**: During Phase 1A, mark changelog as DRAFT. Remove DRAFT notation in Phase 1C after verifying all entries against actual content.

**Recovery quality depends on draft quality**:

| Draft Quality | Recovery Capability |
|---------------|---------------------|
| "Updated agent config" | Vague — must re-derive what to change |
| "Removed `-collaborative` variants from §5.3" | Specific — can verify and complete |
| "§5.3: Remove entries X, Y, Z; §5.4: Update examples A, B" | Excellent — checklist-ready |
