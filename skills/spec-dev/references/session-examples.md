# Real-World SPEC Development Examples

These examples are from actual ACF SPEC development sessions.

## Example 0: Three-Phase Changelog Strategy

**Situation**: After a session discussing a model's output philosophy changes, agent needs to update SPEC v1.3.7.

**Phase 1 - Draft Changelog (before loading full SPEC)**:

Agent writes from session knowledge:
```markdown
### v1.3.7 Changelog Summary (DRAFT)

**From v1.3.6**:

1. **Model Output Philosophy**: 
   - Multi-turn sequential write is the output management strategy
   - Do NOT instruct agents to be concise for output limits
   - Conciseness serves clarity, not output limit management

2. **Competencies Will Change**: The model is in preview; competencies are observational data

3. **Updated Model Instructions**:
   - assistant-flash.md: Remove "Structure outputs concisely"
   - associate-gemini.md: Remove compression/density instructions
   - principal-gemini.md: Rewrite output management section
```

**Phase 2 - Load, Review, Revise**:

Agent loads full SPEC, discovers additional locations:
- §2.1 has "Ensure expected output is brief" - needs update
- §2.5.1 has "Concise structuring" mitigation - needs removal
- §5.3 has old variant entries (separate issue, but found during review)

**Phase 3 - Finalize Changelog**:

Agent updates draft with discovered items:
```markdown
### v1.3.7 Changelog Summary

**From v1.3.6**:

1. **Model Output Philosophy**: [same as draft]

2. **Competencies Will Change**: [same as draft]

3. **Updated Model Instructions**: [same as draft]

4. **SPEC Content Alignment** (discovered during review):
   - §2.1: Changed "Ensure expected output is brief" to "Plan for multi-turn"
   - §2.5.1: Removed "Concise structuring" mitigation strategy
   - §5.3: Agent config aligned with implementation
```

**Value**: If compaction had occurred during Phase 2, the draft changelog would have enabled recovery with items 1-3 intact.

---

## Example 1: Shallow Changelog Update

**Situation**: SPEC v1.3.7 changelog was updated to document "a model's output philosophy" changes, but the actual SPEC content wasn't fully updated.

**Changelog claimed**:
```markdown
### v1.3.7 Changelog Summary
1. **Model Output Philosophy**: Multi-turn sequential write is the output management strategy
   - Do NOT instruct agents to be concise to manage output limits
```

**What grep revealed**:
```bash
grep -n "concise|brief|exhaustive" SPEC_v1.3.7.md
```
Found at line 431:
```markdown
2. **Concise structuring**: Prioritize key findings over exhaustive detail
```

**Problem**: The changelog said conciseness-for-output-limits was removed, but this mitigation strategy still existed in §2.5.1.

**Resolution**: Removed the "Concise structuring" strategy from the model's output limits section.

---

## Example 2: Missing Implementation Alignment

**Situation**: SPEC v1.3.6 changelog claimed variant files were removed and agent config was simplified.

**Changelog claimed**:
```markdown
### v1.3.6 Changelog Summary
3. **Simplified opencode.json**:
   - Removed `-collaborative` agent entries
   - Removed `principal-partner-assistants` entry
```

**What content review revealed**:
§5.3 Agent Definitions still contained:
```json
"assistant-sonnet-collaborative": { ... },
"assistant-flash-collaborative": { ... },
"principal-partner-assistants": { ... }
```

**Problem**: The changelog documented the intended change, but the SPEC content wasn't updated to match.

**Resolution**: Replaced entire §5.3 agent configuration to match actual implementation in `opencode.json`.

---

## Example 3: Post-Compaction Recovery

**Situation**: Auto-compaction occurred during SPEC update. Upon resumption, continuation prompt mentioned "SPEC v1.3.7 update was INCOMPLETE."

**Recovery process**:
1. Read continuation prompt—noted "a model's output philosophy" work was incomplete
2. Read changelog—documented what changes were SUPPOSED to have been made
3. Grepped SPEC for terms: `concise`, `brief`, `output cap`, `mitigation`
4. Found ~37 matches requiring review
5. Identified specific contradictions between changelog claims and content
6. Fixed each discrepancy

**Key insight**: The changelog served as persistent memory of intended changes, enabling verification even after context loss.

---

## Verification Pattern

After any SPEC update, apply this pattern:

```bash
# 1. List all changes claimed in changelog
#    (manually review paired changelog file)

# 2. For each claimed change, search for related terms
grep -n "relevant-term" SPEC_file.md

# 3. Verify no contradictions exist
#    Compare grep results against changelog claims

# 4. If implementation exists, cross-reference
diff <(grep '"agent-name"' opencode.json) <(grep 'agent-name' SPEC.md)
```

---

## Common Search Patterns

| Change Type | Search For |
|-------------|------------|
| Removed feature | Old feature name, old terminology |
| Renamed concept | Both old and new names |
| Added capability | New term should exist; old docs shouldn't contradict |
| Configuration change | Config keys, example values |
| Agent changes | Agent names in §5.3 and throughout |
