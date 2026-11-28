---
name: sub-datetime-protocol
description: "DateTime sourcing and formatting protocol. Load when writing document headers, state file timestamps, or provenance attribution. Ensures timestamps are taken verbatim from verifiable sources, carrying the machine's own UTC offset."
---

# DateTime Protocol

Load when writing document headers, state file timestamps, provenance attribution, or any formal timestamped entry.

## Core Rule

All timestamps are local time carrying **the machine's own UTC offset, taken verbatim from the source**. Never type an offset from memory — the clock supplies it. Use precise measurements.

## Sourcing Methods

| Situation | Source | Method |
|-----------|--------|--------|
| Current time | System clock | `powershell -Command "Get-Date -Format 'yyyy-MM-ddTHH:mmzzz'"` or `date '+%Y-%m-%dT%H:%M%:z'` (GNU date) |
| Past event (commit, edit) | Git history | `git log --format='%ci' -1 [commit-hash]` |
| File modification | Filesystem | `powershell -Command "(Get-Item file).LastWriteTime.ToString('yyyy-MM-ddTHH:mmzzz')"` |
| Session start | Environment | `Today's date` from env block (date only; query clock for time) |

When the exact time cannot be determined from a verifiable source, use date-only format (`YYYY-MM-DD`).

## Timezone Verification

Record the machine's offset as its clock emits it; its live offset varies by DST and is correct as emitted. Never hand-convert or "correct" an offset: **a timestamp's offset is data from the source, not a constant from this protocol.**

## Format Reference

| Data Available | Format | Example |
|---------------|--------|---------|
| Full datetime | `YYYY-MM-DDTHH:MM±hh:mm` | `2026-08-22T14:30-05:00` |
| Date only | `YYYY-MM-DD` | `2026-01-05` |
| Month and year only | `Mon YYYY` | `Jan 2026` |

Use `YYYY-MM-DDTHH:MM±hh:mm` for structured entries (tables, logs, headers). Use `Mon D, YYYY` for prose contexts (phase narratives, inline references).

## Precision Standards

- Use precise measurements from system data: exact times from `git log`, `Get-Date`, file metadata.
- Git commit timestamps are the authoritative record for when commits occurred.
- Multiple events commonly occur on the same day in rapid development — time precision disambiguates them.
