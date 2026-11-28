<#
.SYNOPSIS
    Regenerates the line-range index in ../SKILL.md from standards-reference.md.

.DESCRIPTION
    OWNERSHIP BOUNDARY -- this script owns NUMBERS ONLY: the range cells and the
    "Extent:" line inside the structure-index markers in ../SKILL.md. It never
    authors, deletes, reorders, or rewords rows; row keys and descriptions are
    hand-maintained, model-facing text. It NEVER writes standards-reference.md,
    which is a read-only input.

    It fails closed. On any structural drift -- a heading added, removed, or
    retitled; a row whose key no longer matches; rows out of document order --
    it refuses, writes nothing, and lists the specifics. Repairing structure is
    a maintaining agent's editorial act; the script then fills in the numbers.

    See the "<!-- structure-index:begin ... -->" marker in ../SKILL.md, which
    carries the editing rule at the point of edit.

.PARAMETER Check
    Verify only; write nothing. Compares NUMBERS ONLY and ignores the
    regenerated date, so a no-op run on a later day does not report stale.

.PARAMETER ReferencePath
    Override for standards-reference.md. Defaults to the sibling file.

.PARAMETER SkillPath
    Override for SKILL.md. Defaults to ../SKILL.md.

.NOTES
    Exit codes:
      0 = fresh, or updated successfully
      1 = -Check found stale ranges or line count
      2 = structural mismatch (refused; nothing written)
      3 = unexpected IO/parse failure

    Stdout is ASCII-only: this project has a recorded incident of console
    capture silently corrupting non-ASCII. Row keys are themselves non-ASCII,
    so a refusal names a row by number and escapes the key as \uXXXX, which is
    fully recoverable. A refusal the maintainer cannot read is one they cannot
    act on.
#>
[CmdletBinding()]
param(
    [switch] $Check,
    [string] $ReferencePath,
    [string] $SkillPath
)

$ErrorActionPreference = 'Stop'

# Non-ASCII characters are built from code points so this script's own source
# stays pure ASCII and cannot be damaged by a console round-trip or re-encode.
$EN_DASH  = [char]0x2013   # range separator: 9-38 uses U+2013
$MID_DOT  = [char]0x00B7   # extent separator

function ConvertTo-AsciiSafe {
    param([string] $Text)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        if ([int]$ch -lt 128) { [void]$sb.Append($ch) }
        else { [void]$sb.AppendFormat('\u{0:X4}', [int]$ch) }
    }
    return $sb.ToString()
}

function Write-Line {
    param([string] $Text)
    Write-Host (ConvertTo-AsciiSafe -Text $Text)
}

function Stop-WithRefusal {
    param([int] $Code, [string[]] $Problems)
    Write-Line "REFUSED (exit ${Code}) -- nothing written."
    foreach ($p in $Problems) { Write-Line "  - $p" }
    exit $Code
}

# ---------------------------------------------------------------- paths ----
if ([string]::IsNullOrWhiteSpace($ReferencePath)) {
    $ReferencePath = Join-Path $PSScriptRoot 'standards-reference.md'
}
if ([string]::IsNullOrWhiteSpace($SkillPath)) {
    $SkillPath = Join-Path $PSScriptRoot '..' | Join-Path -ChildPath 'SKILL.md'
}

try {
    $refLines   = [System.IO.File]::ReadAllLines($ReferencePath)
    $skillText  = [System.IO.File]::ReadAllText($SkillPath)
    $skillLines = [System.IO.File]::ReadAllLines($SkillPath)
    $refBytes   = [System.IO.File]::ReadAllBytes($ReferencePath)
    $skillBytes = [System.IO.File]::ReadAllBytes($SkillPath)
}
catch {
    Stop-WithRefusal -Code 3 -Problems @("unreadable input: $($_.Exception.Message)")
}

# Preserve the skill file's own conventions exactly: line endings are per-file
# in this tree, and mirror parity is audited by SHA-256, so a silently added or
# dropped final byte costs an audit cycle.
$skillEol = if ($skillText.Contains("`r`n")) { "`r`n" } else { "`n" }
$skillHadFinalNewline = ($skillBytes.Length -gt 0 -and $skillBytes[$skillBytes.Length - 1] -eq 0x0A)

# ------------------------------------------------- parse the reference ----
# Eligible headings: '#' and '##' lines outside fenced code blocks, excluding
# the document title -- defined as the FIRST such heading, not as "line 1", so
# that any future insertion above the title cannot permanently refuse the run.
$allHeadings = @()
$inFence = $false
for ($i = 0; $i -lt $refLines.Count; $i++) {
    $line = $refLines[$i]
    if ($line -match '^\s*```') { $inFence = -not $inFence; continue }
    if ($inFence) { continue }
    $m = [regex]::Match($line, '^(#{1,2})[ \t]+(.*)$')
    if ($m.Success) {
        $allHeadings += [pscustomobject]@{
            Level = $m.Groups[1].Value.Length
            Line  = $i + 1
            Text  = $m.Groups[2].Value.TrimEnd()
            Start = 0
            End   = 0
        }
    }
}

if ($allHeadings.Count -lt 2) {
    Stop-WithRefusal -Code 2 -Problems @('reference contains no eligible headings below the title')
}

$eligible = @($allHeadings[1..($allHeadings.Count - 1)])
$refEof = $refLines.Count

# Ranges are LEVEL-AWARE. A '#' part runs to the line before the NEXT '#'
# heading, so parts span their child sections (ranges overlap by design). A
# '##' section runs to the line before the next heading of EITHER level.
# '###'+ never terminate a section.
#
# A flat "next eligible heading" rule instead yields part rows that stop at
# their intro stub. That failure is silent: the bijection still holds and
# -Check returns 0, because the script is then consistent with its own error.
# Only an independently-derived expectation catches it.
foreach ($h in $eligible) {
    $h.Start = $h.Line
    $end = $refEof
    foreach ($other in $allHeadings) {
        if ($other.Line -le $h.Line) { continue }
        if ($h.Level -eq 1) {
            if ($other.Level -eq 1) { $end = $other.Line - 1; break }
        }
        else {
            $end = $other.Line - 1; break
        }
    }
    $h.End = $end
}

# ----------------------------------------------------- parse the skill ----
$beginIdx = -1; $endIdx = -1; $beginCount = 0; $endCount = 0
for ($i = 0; $i -lt $skillLines.Count; $i++) {
    $t = $skillLines[$i]
    if ($t -notmatch '<!--') { continue }
    # Match the marker TOKEN inside the comment; trailing payload text (the
    # editing rule) is free-form and byte-preserved. Requiring a bare marker
    # would refuse the shipped table permanently.
    if ($t -match 'structure-index:begin') { $beginCount++; if ($beginIdx -lt 0) { $beginIdx = $i } }
    if ($t -match 'structure-index:end')   { $endCount++;   if ($endIdx   -lt 0) { $endIdx   = $i } }
}

$problems = @()
if ($beginCount -ne 1) { $problems += "expected exactly 1 'structure-index:begin' marker, found $beginCount" }
if ($endCount   -ne 1) { $problems += "expected exactly 1 'structure-index:end' marker, found $endCount" }
if ($problems.Count -eq 0 -and $beginIdx -ge $endIdx) { $problems += 'begin marker does not precede end marker' }
if ($problems.Count -gt 0) { Stop-WithRefusal -Code 2 -Problems $problems }

# Between the markers: index rows are lines shaped '| **KEY** ... | RANGE |'.
# The '| Section | Lines |' header and the '|---|---|' separator are NOT rows;
# they are byte-preserved and ignored. Reading them as malformed rows would
# make the script refuse its own shipped table.
$rowIndices = @()
$extentIndex = -1
for ($i = $beginIdx + 1; $i -lt $endIdx; $i++) {
    $t = $skillLines[$i]
    if ($t -match '^\s*\|\s*\*\*') { $rowIndices += $i }
    elseif ($t -match '^\s*Extent:') {
        if ($extentIndex -ge 0) { $problems += 'multiple "Extent:" lines between the markers' }
        $extentIndex = $i
    }
}
if ($rowIndices.Count -eq 0) { $problems += 'no index rows found between the markers' }
if ($extentIndex -lt 0)      { $problems += 'no "Extent:" line found between the markers' }
if ($problems.Count -gt 0) { Stop-WithRefusal -Code 2 -Problems $problems }

# Parse each row into key + current range cell. c1 is greedy so a '|' inside a
# descriptor cannot be mistaken for the column boundary.
$rows = @()
for ($n = 0; $n -lt $rowIndices.Count; $n++) {
    $idx = $rowIndices[$n]
    $t = $skillLines[$idx]
    $m = [regex]::Match($t, '^(?<c1>\s*\|.*)\|(?<c2>[^|]*)\|\s*$')
    if (-not $m.Success) {
        $problems += "row $($n + 1) (line $($idx + 1)) is malformed: expected '| **Key** ... | range |'"
        continue
    }
    $km = [regex]::Match($m.Groups['c1'].Value, '\*\*(?<k>[^*]+)\*\*')
    if (-not $km.Success) {
        $problems += "row $($n + 1) (line $($idx + 1)) has no bold key"
        continue
    }
    $rows += [pscustomobject]@{
        Number  = $n + 1
        Index   = $idx
        Key     = $km.Groups['k'].Value.Trim()
        Col1    = $m.Groups['c1'].Value
        OldCell = $m.Groups['c2'].Value
        Match   = $null
    }
}
if ($problems.Count -gt 0) { Stop-WithRefusal -Code 2 -Problems $problems }

# ------------------------------------------------- bijection and order ----
# Key K matches heading H iff H equals K, or H starts with K + " " (ordinal,
# case-sensitive), where H is the heading text after stripping the '#' marks
# and the whitespace that follows them.
foreach ($r in $rows) {
    $hits = @($eligible | Where-Object {
        $_.Text -ceq $r.Key -or $_.Text.StartsWith($r.Key + ' ', [System.StringComparison]::Ordinal)
    })
    if ($hits.Count -eq 0) {
        $problems += "row $($r.Number) key '$($r.Key)' matches no heading"
    }
    elseif ($hits.Count -gt 1) {
        $problems += "row $($r.Number) key '$($r.Key)' matches $($hits.Count) headings (ambiguous)"
    }
    else {
        $r.Match = $hits[0]
    }
}

foreach ($h in $eligible) {
    $covering = @($rows | Where-Object { $null -ne $_.Match -and $_.Match.Line -eq $h.Line })
    if ($covering.Count -eq 0) {
        $problems += "heading at reference line $($h.Line) ('$($h.Text)') is not covered by any row"
    }
    elseif ($covering.Count -gt 1) {
        $problems += "heading at reference line $($h.Line) is claimed by $($covering.Count) rows"
    }
}

if ($problems.Count -eq 0) {
    $prev = 0
    foreach ($r in $rows) {
        if ($r.Match.Line -le $prev) {
            $problems += "row $($r.Number) ('$($r.Key)') is out of document order"
        }
        $prev = $r.Match.Line
    }
}

if ($problems.Count -gt 0) { Stop-WithRefusal -Code 2 -Problems $problems }

# ------------------------------------------------------- compute state ----
$kb = [math]::Ceiling($refBytes.Length / 1024)
$newExtentNumbers = "$refEof lines $MID_DOT ~$kb KB"

$rangeChanged = $false
foreach ($r in $rows) {
    $newCell = " $($r.Match.Start)$EN_DASH$($r.Match.End) "
    $r | Add-Member -NotePropertyName NewCell -NotePropertyValue $newCell
    if ($r.OldCell -cne $newCell) { $rangeChanged = $true }
}

$oldExtent = $skillLines[$extentIndex]
$extentNumbersChanged = -not $oldExtent.Contains($newExtentNumbers)

$numbersChanged = $rangeChanged -or $extentNumbersChanged

# ------------------------------------------------------------- -Check -----
if ($Check) {
    if ($numbersChanged) {
        Write-Line 'STALE -- ranges or line count differ from the reference.'
        foreach ($r in $rows) {
            if ($r.OldCell -cne $r.NewCell) {
                Write-Line "  row $($r.Number): '$($r.OldCell.Trim())' -> '$($r.NewCell.Trim())'"
            }
        }
        if ($extentNumbersChanged) { Write-Line "  extent -> $newExtentNumbers" }
        exit 1
    }
    Write-Line "FRESH -- $($rows.Count) rows, $newExtentNumbers."
    exit 0
}

# ------------------------------------------------------- update mode ------
if (-not $numbersChanged) {
    Write-Line "No change -- $($rows.Count) rows already current ($newExtentNumbers)."
    exit 0
}

# The date is rewritten ONLY when a number also changes. Otherwise a no-op run
# on any later day would rewrite the file, churn the mirror, and defeat the
# idempotence control -- which would then pass only on the same day.
$stamp = (Get-Date).ToString('yyyy-MM-dd')
$newExtentLine = "Extent: $newExtentNumbers $MID_DOT ranges regenerated $stamp."

$out = New-Object 'System.Collections.Generic.List[string]'
for ($i = 0; $i -lt $skillLines.Count; $i++) { $out.Add($skillLines[$i]) }

foreach ($r in $rows) {
    $out[$r.Index] = "$($r.Col1)|$($r.NewCell)|"
}
$out[$extentIndex] = $newExtentLine

$newText = ($out -join $skillEol)
if ($skillHadFinalNewline) { $newText += $skillEol }

try {
    $tmp = "$SkillPath.tmp"
    [System.IO.File]::WriteAllText($tmp, $newText, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $SkillPath -Force
}
catch {
    Stop-WithRefusal -Code 3 -Problems @("write failed: $($_.Exception.Message)")
}

Write-Line "Updated -- $($rows.Count) rows, $newExtentNumbers, regenerated $stamp."
exit 0
