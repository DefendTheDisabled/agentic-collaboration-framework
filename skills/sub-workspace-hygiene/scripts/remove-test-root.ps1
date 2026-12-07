#requires -Version 7.4

<#
.SYNOPSIS
Surveys, then removes, one plain test root: a directory created for a run, test venue or
fixture, marked at its own top, removed as one owned unit.

.NOTES
The program grants nothing. Submitting a root states that disposal authority over all of it
is established (SKILL.md, Stop rather than delete); each refusal is evidence that contradicts
that statement or a condition the program cannot verify. It discovers no targets, ends no
process, clears no attribute and accepts no per-call or environment override; the Git it runs
and the pool root it keeps clear of are read from the installation's pool-root file. The
shared native layer is cleanup-worktree.ps1's. Windows only: on Linux it refuses.
#>

[CmdletBinding(DefaultParameterSetName = "Survey")]
param(
  [Parameter(Mandatory, ParameterSetName = "Survey")]
  [Parameter(Mandatory, ParameterSetName = "Remove")]
  [AllowEmptyString()]
  [string] $Root,

  [Parameter(Mandatory, ParameterSetName = "Survey")]
  [switch] $Survey,

  [Parameter(Mandatory, ParameterSetName = "Remove")]
  [AllowEmptyString()]
  [string] $ExpectedInventory,

  [Parameter(Mandatory, ParameterSetName = "Remove")]
  [AllowEmptyString()]
  [string] $Authority,

  [Parameter(Mandatory, ParameterSetName = "Remove")]
  [AllowEmptyString()]
  [string] $Kept
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Dot-sourcing cleanup-worktree.ps1 declares its parameters in this scope, so the submitted
# values are kept first.
$rtrWasDotSourced = $MyInvocation.InvocationName -eq "."
$rtrSubmittedMode = $PSCmdlet.ParameterSetName
$rtrSubmittedRoot = $Root
$rtrSubmittedInventory = $ExpectedInventory
$rtrSubmittedAuthority = $Authority
$rtrSubmittedKept = $Kept
$script:RtrProgramPath = [IO.Path]::GetFullPath($PSCommandPath)
$script:RtrProgramDirectory = [IO.Path]::GetFullPath($PSScriptRoot)
$script:RtrCleanupProgram = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "cleanup-worktree.ps1"))
. $script:RtrCleanupProgram

$script:RtrInventoryFormat = "remove-test-root-inventory-2"
$script:RtrMarkerName = "owner.json"
$script:RtrManifestName = "workspace-manifest.json"
$script:RtrMarkerLimit = 65536
$script:RtrControlLimit = 4096
$script:RtrConfigLimit = 65536
$script:RtrTextLimit = 4000
$script:RtrListLimit = 50
$script:RtrProtectedNames = @("Artifacts_Data", "Artifacts_User")
$script:RtrMountPointTag = [uint32] 2684354563
$script:RtrDirNotEmpty = 145
$script:RtrRefusalDetails = $null
$script:RtrDeletionStarted = $false
$script:RtrDateShape = [regex]::new('\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z')

# ---------------------------------------------------------------------------- results

function Get-RtrTimestamp {
  # The machine's own offset, as the clock reports it.
  return [DateTimeOffset]::Now.ToString("yyyy-MM-ddTHH:mm:sszzz", [Globalization.CultureInfo]::InvariantCulture)
}

function Throw-RtrRefusal {
  param(
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Message,
    [AllowNull()] [object[]] $Details
  )

  $script:RtrRefusalDetails = if ($null -eq $Details) { $null } else { @($Details | Select-Object -First 20) }
  Throw-CleanupRefusal $ReasonCode $Message
}

function Write-RtrJsonValue {
  param(
    [Parameter(Mandatory)] [Text.Json.Utf8JsonWriter] $Writer,
    [AllowNull()] [object] $Value
  )

  if ($null -eq $Value) { $Writer.WriteNullValue(); return }
  if ($Value -is [string]) { $Writer.WriteStringValue([string] $Value); return }
  if ($Value -is [bool]) { $Writer.WriteBooleanValue([bool] $Value); return }
  if ($Value -is [int] -or $Value -is [long] -or $Value -is [uint32] -or $Value -is [uint64]) { $Writer.WriteNumberValue([long] $Value); return }
  if ($Value -is [Collections.IDictionary]) {
    $Writer.WriteStartObject()
    foreach ($key in $Value.Keys) {
      $Writer.WritePropertyName([string] $key)
      Write-RtrJsonValue $Writer $Value[$key]
    }
    $Writer.WriteEndObject()
    return
  }
  if ($Value -is [Collections.IEnumerable]) {
    $Writer.WriteStartArray()
    foreach ($item in $Value) { Write-RtrJsonValue $Writer $item }
    $Writer.WriteEndArray()
    return
  }
  $Writer.WriteStringValue([string] $Value)
}

function ConvertTo-RtrJson {
  param([Parameter(Mandatory)] [Collections.IDictionary] $Value)

  $stream = [IO.MemoryStream]::new()
  try {
    $options = [Text.Json.JsonWriterOptions]::new()
    $options.Indented = $false
    $writer = [Text.Json.Utf8JsonWriter]::new($stream, $options)
    try {
      Write-RtrJsonValue $writer $Value
      $writer.Flush()
    } finally {
      $writer.Dispose()
    }
    return $script:CleanupUtf8.GetString($stream.ToArray())
  } finally {
    $stream.Dispose()
  }
}

function Write-RtrResult {
  # One JSON object on stdout and one bounded summary line on stderr, written to the process
  # handles directly (as cleanup-worktree.ps1 does), bypassing the PowerShell pipeline.
  param([Parameter(Mandatory)] [Collections.IDictionary] $Result)

  [Console]::Out.WriteLine((ConvertTo-RtrJson $Result))
  [Console]::Out.Flush()
  [Console]::Error.WriteLine(("remove-test-root: {0}: {1}" -f @($Result["outcome"], (Limit-CleanupMessage ([string] $Result["message"])))))
  [Console]::Error.Flush()
}

function Get-RtrFileSha256 {
  param([Parameter(Mandatory)] [string] $Path)
  try {
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))).ToLowerInvariant()
  } catch {
    return $null
  }
}

function New-RtrResult {
  param(
    [Parameter(Mandatory)] [ValidateSet("surveyed", "removed", "refused", "review", "error")] [string] $Outcome,
    [AllowNull()] [string] $Root,
    [Parameter(Mandatory)] [string] $Message,
    [AllowNull()] [string] $Reason,
    [AllowNull()] [object[]] $Details,
    [AllowNull()] [Collections.IDictionary] $Extra,
    [Parameter(Mandatory)] [string] $StartedAt
  )

  $exit = switch ($Outcome) { "surveyed" { 0 } "removed" { 0 } "refused" { 20 } "review" { 20 } default { 40 } }
  $result = [ordered]@{
    outcome = $Outcome
    root = if ([string]::IsNullOrEmpty($Root)) { $null } else { $Root }
    reason = if ([string]::IsNullOrEmpty($Reason)) { $null } else { $Reason }
    message = Limit-CleanupMessage $Message
    details = if ($null -eq $Details) { $null } else { [object[]] @($Details) }
  }
  if ($null -ne $Extra) {
    foreach ($key in $Extra.Keys) { $result[$key] = $Extra[$key] }
  }
  $result["started_at"] = $StartedAt
  $result["finished_at"] = Get-RtrTimestamp
  $result["program"] = [ordered]@{
    path = $script:RtrProgramPath
    sha256 = Get-RtrFileSha256 $script:RtrProgramPath
    platform_layer_sha256 = Get-RtrFileSha256 $script:RtrCleanupProgram
  }
  $result["caller_session"] = if ([string]::IsNullOrEmpty($env:OPENCODE_SESSION_ID)) { $null } else { $env:OPENCODE_SESSION_ID }
  $result["exit_code"] = $exit
  return $result
}

# ---------------------------------------------------------------------------- paths

function Test-RtrNameIs {
  param([AllowNull()] [string] $Name, [Parameter(Mandatory)] [string] $Expected)
  return [string]::Equals($Name, $Expected, $script:CleanupComparison)
}

function Test-RtrProtectedName {
  param([AllowNull()] [string] $Name)
  foreach ($protected in $script:RtrProtectedNames) {
    if (Test-RtrNameIs $Name $protected) { return $true }
  }
  return $false
}

function Get-RtrRelative {
  # The '/'-joined path of Path below Root; "" for the root itself; $null when Path is not
  # within it. Lexical only.
  param([Parameter(Mandatory)] [string] $Root, [Parameter(Mandatory)] [string] $Path)

  if ([string]::Equals($Root, $Path, $script:CleanupComparison)) { return "" }
  if (-not (Test-CleanupPathWithin $Path $Root)) { return $null }
  return $Path.Substring($Root.TrimEnd($script:CleanupSeparator).Length + 1).Replace("\", "/")
}

function Get-RtrMetadata {
  # One no-follow observation; a vanished entry means the tree changed under the survey.
  param([Parameter(Mandatory)] [string] $Path)

  try {
    return [Acf.WorktreeCleanup.Native]::GetEntryMetadata($Path)
  } catch {
    $code = Get-CleanupNativeErrorCode $_.Exception
    if ($code -in @(2, 3)) {
      Throw-RtrRefusal "inventory_changed" "An entry disappeared while the tree was examined: $Path"
    }
    Throw-RtrRefusal "entry_unreadable" ("An entry's metadata could not be read without following it: $Path. " + (Limit-CleanupMessage $_.Exception.Message))
  }
}

function Test-RtrEntryPresent {
  # No-follow presence.
  param([Parameter(Mandatory)] [string] $Path)
  return Test-CleanupPathExists $Path
}

function Test-RtrAscii {
  param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Text)
  foreach ($character in $Text.ToCharArray()) { if ([int] $character -gt 127) { return $false } }
  return $true
}

function Compare-RtrName {
  # How a name that a caller or a record supplies compares with the filesystem's spelling, where
  # a match admits something. "equal": ordinally equal, or both ASCII and equal ignoring case
  # (NTFS folds ASCII case as .NET does). "unproven": equal only under .NET's case folding with
  # a character outside ASCII involved; NTFS's own case table keeps some such pairs distinct
  # (U+023F and U+2C7E). "different": otherwise. Where a match instead refuses, the program
  # compares ignoring case (CleanupComparison), which over-matches NTFS: no sampled pair that
  # NTFS treats as one name differs under .NET's folding.
  param([AllowNull()] [string] $Given, [AllowNull()] [string] $Observed)
  if ($null -eq $Given -or $null -eq $Observed) { return "different" }
  if ([string]::Equals($Given, $Observed, [StringComparison]::Ordinal)) { return "equal" }
  if (-not [string]::Equals($Given, $Observed, [StringComparison]::OrdinalIgnoreCase)) { return "different" }
  if ((Test-RtrAscii $Given) -and (Test-RtrAscii $Observed)) { return "equal" }
  return "unproven"
}

function Assert-RtrPlatformLayer {
  # The Windows natives this program calls. A PowerShell process keeps the first native layer it
  # compiled, so one that loaded an older cleanup-worktree.ps1 lacks them; it refuses up front
  # rather than fail partway. Type is a seam for tests.
  param([AllowNull()] [type] $Type)
  if ($null -eq $Type) { $Type = [Acf.WorktreeCleanup.Native] }
  $needed = [ordered]@{ GetEntryMetadata = 1; ProbeExclusiveAccess = 2; ProbeJunctionExclusiveAccess = 1; ReadControlFile = 5; GetReparseRaw = 1; DeleteObservedExclusive = 11 }
  $methods = @($Type.GetMethods([Reflection.BindingFlags] "Public, Static"))
  foreach ($name in $needed.Keys) {
    $found = @($methods | Where-Object { $_.Name -ceq $name -and $_.GetParameters().Count -eq $needed[$name] })
    if ($found.Count -ne 1) {
      Throw-RtrRefusal "platform_layer_stale" "This PowerShell process holds an older cleanup-worktree.ps1 native layer (no $name with $($needed[$name]) parameters); start a new pwsh process and run the program again."
    }
  }
}

# ---------------------------------------------------------------------------- root

function Get-RtrRootState {
  param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Submitted)

  # A fully qualified submitted spelling must already be the full path: normalization would drop
  # "." and ".." components and change separators before the chain check could see them. One
  # trailing separator is allowed. A relative path is refused as such below.
  if (-not [string]::IsNullOrEmpty($Submitted) -and [IO.Path]::IsPathFullyQualified($Submitted)) {
    try {
      $full = [IO.Path]::GetFullPath($Submitted)
    } catch {
      Throw-RtrRefusal "root_not_canonical" "The root is not a full path in canonical form: $Submitted"
    }
    $given = $Submitted
    if ($given.Length -gt 3 -and $given.EndsWith("\")) { $given = $given.Substring(0, $given.Length - 1) }
    if ($full.Length -gt 3 -and $full.EndsWith("\")) { $full = $full.Substring(0, $full.Length - 1) }
    if (-not [string]::Equals($full, $given, [StringComparison]::Ordinal)) {
      Throw-RtrRefusal "root_not_canonical" "The root is not spelled as its full path ($full); submit that exact spelling."
    }
  }
  $root = Get-CanonicalCleanupPath $Submitted -RequireAbsolute
  if ([string]::Equals($root, [IO.Path]::GetPathRoot($root), $script:CleanupComparison)) {
    Throw-RtrRefusal "root_filesystem_root" "The root is a drive or filesystem root: $root"
  }
  if (-not (Test-RtrEntryPresent $root)) {
    Throw-RtrRefusal "root_missing" "The root does not exist: $root"
  }
  # No link, junction or other reparse point from the volume or filesystem root down to and
  # including the root, before anything resolves the root's coordinates or opens a file in it.
  Assert-CleanupPathChainNoReparse ([IO.Path]::GetPathRoot($root)) $root
  $meta = Get-RtrMetadata $root
  if ($meta.Kind -ne "directory") {
    Throw-RtrRefusal "root_not_directory" "The root is not a directory: $root"
  }
  foreach ($component in $root.Split($script:CleanupSeparator, [StringSplitOptions]::RemoveEmptyEntries)) {
    if (Test-RtrProtectedName $component) {
      Throw-RtrRefusal "protected_location" "The root is inside a protected folder ($component): $root"
    }
  }

  # ReadOnly entries are deleted with FileDispositionInfoEx's ignore-ReadOnly flag, which
  # Windows 10 1809 (build 17763) introduced; on an older build the program refuses up front.
  $build = [Environment]::OSVersion.Version.Build
  if ($build -lt 17763) {
    Throw-RtrRefusal "platform_unsupported" "This program needs Windows 10 1809 (build 17763) or later; this is build $build."
  }
  # The submitted spelling must be the filesystem's own (no short name, substituted drive or
  # other alias); from here on the root is spelled as the filesystem spells it.
  $observed = Get-CleanupDosPath $root
  switch (Compare-RtrName $root $observed) {
    "equal" { $root = $observed }
    "unproven" { Throw-RtrRefusal "name_equivalence_unproven" "The root's spelling matches the filesystem's ($observed) only by a case folding NTFS may not share; submit the filesystem's spelling." }
    default { Throw-RtrRefusal "root_alias" "The root is spelled through a short name, substituted drive or other alias; it is $observed." }
  }
  $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($root))
  $filesystem = [string] $drive.DriveFormat
  if ($drive.DriveType -ne [IO.DriveType]::Fixed -or -not [string]::Equals($filesystem, "NTFS", [StringComparison]::Ordinal)) {
    Throw-RtrRefusal "root_filesystem_unsupported" "The root is on a $($drive.DriveType) $filesystem volume; this program supports fixed NTFS volumes only: $root"
  }

  $physical = Get-CleanupPhysicalPath $root
  Assert-CleanupCurrentDirectoryOutside $root $physical
  $parent = [IO.Path]::GetDirectoryName($root)
  $parentMeta = Get-RtrMetadata $parent
  # The parent's physical path from the same routine the absence check observes it with, so a
  # root directly under a volume root compares alike.
  $parentPhysical = Get-CleanupPhysicalPath $parent
  return [pscustomobject]@{
    Path = $root
    Physical = $physical
    Meta = $meta
    MountId = [uint64] $meta.MountId
    Parent = $parent
    ParentMeta = $parentMeta
    ParentPhysical = $parentPhysical
    Filesystem = $filesystem
  }
}

function Get-RtrLayout {
  # The installation's pool-root file names the worktree pool root this program keeps clear of
  # and the Git it runs. No file: no pool to keep clear of and no Git, so roots outside every
  # repository proceed while roots inside one, nested Git directories and envelopes refuse. A
  # file that cannot be read, or a recorded pool that fails cleanup's checks, refuses
  # everything: where the pool is cannot be established. A recorded Git that fails its checks
  # leaves the pool known and protected, and Git unavailable.
  param([AllowNull()] [string] $PoolRootFile)

  $script:CleanupGitPath = $null
  $file = if ([string]::IsNullOrEmpty($PoolRootFile)) { Get-CleanupPoolRootFileLocation } else { $PoolRootFile }
  try {
    $recorded = Read-CleanupPoolRootFile $file
  } catch [Acf.WorktreeCleanup.RefusalException] {
    if ($_.Exception.ReasonCode -eq "pool_root_unconfigured") {
      return [pscustomobject]@{ Available = $false; PoolRoot = $null; RecordedGit = $null; GitPath = $null; Reason = "no pool-root file is installed" }
    }
    Throw-RtrRefusal "setup_unreadable" ("The installation's pool-root file cannot be read, so the worktree pool this program keeps clear of is unknown: " + $_.Exception.Message)
  }
  # The recorded pool must pass every check cleanup applies to it (canonical, existing, reached
  # through no link); only then does a lexical comparison show where it is. Otherwise whether the
  # root contains it cannot be established, and the removal refuses.
  try {
    $pool = Assert-CleanupPoolRoot -PoolRoot $recorded.PoolRoot -File $file
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-RtrRefusal "pool_location_unverified" ("The worktree pool root the installation records cannot be verified where it stands, so whether this root contains it is unknown: " + $_.Exception.Message)
  }
  $recordedGit = $null
  try { $recordedGit = Get-CanonicalCleanupPath $recorded.Git -RequireAbsolute } catch [Acf.WorktreeCleanup.RefusalException] { }
  try {
    $script:CleanupGitPath = Assert-CleanupGitExecutable -Path $recorded.Git -PoolRoot $pool
    return [pscustomobject]@{ Available = $true; PoolRoot = $pool; RecordedGit = $recordedGit; GitPath = $script:CleanupGitPath; Reason = $null }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return [pscustomobject]@{ Available = $false; PoolRoot = $pool; RecordedGit = $recordedGit; GitPath = $null; Reason = [string] $_.Exception.Message }
  }
}

function Assert-RtrRootClearOfInstallation {
  param([Parameter(Mandatory)] [psobject] $RootState, [Parameter(Mandatory)] [psobject] $Layout)

  # The program's folder is compared lexically and by its physical (volume-GUID) location, so a
  # link elsewhere that leads into the root is seen too. Ignoring case over-matches NTFS, which
  # can only refuse more.
  $programPhysical = $null
  try { $programPhysical = Get-CleanupPhysicalPath $script:RtrProgramDirectory -FollowReparse } catch [Acf.WorktreeCleanup.RefusalException] { }
  $insidePhysical = $null -ne $programPhysical -and (
    [string]::Equals($programPhysical, $RootState.Physical, [StringComparison]::OrdinalIgnoreCase) -or
    $programPhysical.StartsWith($RootState.Physical + "\", [StringComparison]::OrdinalIgnoreCase))
  if ((Test-CleanupPathWithin $script:RtrProgramDirectory $RootState.Path -AllowEqual) -or $insidePhysical) {
    Throw-RtrRefusal "root_contains_program" "The root contains this program's own folder: $($script:RtrProgramDirectory)"
  }
  if ($null -ne $Layout.PoolRoot -and (Test-CleanupPathWithin $Layout.PoolRoot $RootState.Path -AllowEqual)) {
    Throw-RtrRefusal "root_contains_pool" "The root contains the worktree pool root: $($Layout.PoolRoot)"
  }
  if ($null -ne $Layout.RecordedGit -and (Test-CleanupPathWithin $Layout.RecordedGit $RootState.Path)) {
    Throw-RtrRefusal "root_contains_git" "The root contains the installation's recorded Git: $($Layout.RecordedGit)"
  }
}

# ---------------------------------------------------------------------------- repository context

function Get-RtrRepositoryContext {
  # The root is not a repository and not inside a Git directory, and no enclosing working tree
  # (every ancestor holding .git, not only the nearest) records anything at, below or above it
  # in its index (a gitlink above it included). Each index is listed in full and compared
  # ignoring case, which over-matches NTFS. Changes to an index after this check are the
  # caller's to prevent, with the rest of the tree's quiescence.
  param([Parameter(Mandatory)] [psobject] $RootState, [Parameter(Mandatory)] [psobject] $Layout)

  $root = $RootState.Path
  if ((Test-RtrEntryPresent (Join-Path $root ".git")) -or (Test-CleanupGitDirectoryShape $root)) {
    Throw-RtrRefusal "root_is_repository" "The root is itself a Git checkout or Git directory: $root. Linked checkouts go through cleanup-worktree.ps1."
  }
  $chain = Get-CleanupPathChain $root
  foreach ($item in $chain) {
    if (Test-RtrNameIs ([IO.Path]::GetFileName($item)) ".git") {
      Throw-RtrRefusal "root_in_git_directory" "The root is inside a Git directory: $item"
    }
  }
  $enclosing = [Collections.Generic.List[string]]::new()
  for ($index = $chain.Count - 2; $index -ge 0; $index--) {
    $item = $chain[$index]
    if (Test-CleanupGitDirectoryShape $item) {
      Throw-RtrRefusal "root_in_git_directory" "The root is inside a Git directory: $item holds HEAD, objects and refs."
    }
    if (Test-RtrEntryPresent (Join-Path $item ".git")) { $enclosing.Add($item) }
  }
  $repositories = [Collections.Generic.List[object]]::new()
  foreach ($top in $enclosing) {
    if (-not $Layout.Available) {
      Throw-RtrRefusal "repository_check_unavailable" ("The root is inside the working tree at $top, and the installation's recorded Git is unavailable to check what it tracks: " + $Layout.Reason)
    }
    $reported = Invoke-CleanupGit -Arguments @("-C", $top, "rev-parse", "--show-toplevel") -ReadOnly
    if ($reported.ExitCode -ne 0) {
      Throw-RtrRefusal "repository_check_unavailable" ("Git could not read the working tree at ${top}: " + (Limit-CleanupMessage $reported.Stderr))
    }
    try {
      $reportedPath = Get-CanonicalCleanupPath ($reported.Stdout.TrimEnd("`r", "`n")) -RequireAbsolute
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-RtrRefusal "repository_check_unavailable" "Git reported a top level this program cannot read for the working tree at $top."
    }
    if ((Compare-RtrName $reportedPath $top) -ne "equal") {
      Throw-RtrRefusal "repository_check_unavailable" "Git reports the working tree's top level as $reportedPath, but the .git it was asked about is at $top."
    }
    $listing = Invoke-CleanupGit -Arguments @("-C", $top, "ls-files", "-z", "--cached", "--stage") -ReadOnly
    if ($listing.ExitCode -ne 0) {
      Throw-RtrRefusal "repository_check_unavailable" ("Git could not list the index at ${top}: " + (Limit-CleanupMessage $listing.Stderr))
    }
    $relative = Get-RtrRelative $top $root
    $tracked = [Collections.Generic.List[string]]::new()
    $count = 0
    foreach ($record in $listing.Stdout.Split([char] 0)) {
      if ($record.Length -eq 0) { continue }
      $tab = $record.IndexOf("`t")
      if ($tab -lt 0) {
        Throw-RtrRefusal "repository_check_unavailable" "Git returned an index record this program cannot read."
      }
      $count++
      $path = $record.Substring($tab + 1)
      $at = [string]::Equals($path, $relative, $script:CleanupComparison)
      $below = $path.StartsWith($relative + "/", $script:CleanupComparison)
      $above = $relative.StartsWith($path + "/", $script:CleanupComparison)
      if ($at -or $below -or $above) { $tracked.Add($record.Substring(0, $tab).Split(" ")[0] + " " + $path) }
    }
    if ($tracked.Count -gt 0) {
      Throw-RtrRefusal "tracked_content" "The repository at $top tracks $($tracked.Count) index entr$(if ($tracked.Count -eq 1) { 'y' } else { 'ies' }) at, below or above the root (mode and path listed)." $tracked.ToArray()
    }
    $repositories.Add([ordered]@{ top = $top; index_entries = $count })
  }
  return [pscustomobject]@{ Enclosing = [object[]] $repositories.ToArray() }
}

# ---------------------------------------------------------------------------- control files

function Read-RtrControlBytes {
  # Bytes of an inventoried ordinary file, read through a no-follow handle whose kind, identity
  # and mount are checked first. Anything else refuses with ReasonCode.
  param(
    [Parameter(Mandatory)] [psobject] $Entry,
    [Parameter(Mandatory)] [int] $Limit,
    [Parameter(Mandatory)] [string] $ReasonCode
  )

  if ($Entry.Kind -ne "file") {
    Throw-RtrRefusal $ReasonCode "A control file is a link, directory or special file and is not read: $($Entry.Path)" @($Entry.Rel)
  }
  try {
    $bytes = [Acf.WorktreeCleanup.Native]::ReadControlFile($Entry.Path, $Limit, $Entry.Meta.VolumeSerial, $Entry.Meta.FileId, [uint64] $Entry.Meta.MountId)
  } catch {
    Throw-RtrRefusal $ReasonCode ("A control file could not be read as the ordinary file the inventory observed: $($Entry.Path). " + (Limit-CleanupMessage $_.Exception.Message)) @($Entry.Rel)
  }
  if ($bytes.Length -gt $Limit) {
    Throw-RtrRefusal $ReasonCode "A control file is larger than $Limit bytes: $($Entry.Path)" @($Entry.Rel)
  }
  return ,$bytes
}

function Add-RtrControlHash {
  param([Parameter(Mandatory)] [psobject] $State, [Parameter(Mandatory)] [psobject] $Entry, [Parameter(Mandatory)] [AllowEmptyCollection()] [byte[]] $Bytes)
  $State.ControlHashes[$Entry.Rel] = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function ConvertFrom-RtrJsonControl {
  # Strict JSON object: UTF-8 (a leading byte-order mark tolerated, as the work-folder report
  # does), no comments or trailing commas, every member name once. Returns its members.
  param([Parameter(Mandatory)] [AllowEmptyCollection()] [byte[]] $Bytes, [Parameter(Mandatory)] [string] $What)

  $offset = 0
  if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { $offset = 3 }
  try {
    $text = $script:CleanupUtf8.GetString($Bytes, $offset, $Bytes.Length - $offset)
  } catch {
    Throw-RtrRefusal "marker_malformed" "$What is not valid UTF-8."
  }
  $options = [Text.Json.JsonDocumentOptions]::new()
  $options.AllowTrailingCommas = $false
  $options.CommentHandling = [Text.Json.JsonCommentHandling]::Disallow
  $options.MaxDepth = 32
  try {
    $document = [Text.Json.JsonDocument]::Parse($text, $options)
  } catch {
    Throw-RtrRefusal "marker_malformed" ("$What is not strict JSON: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  try {
    if ($document.RootElement.ValueKind -ne [Text.Json.JsonValueKind]::Object) {
      Throw-RtrRefusal "marker_malformed" "$What is not a JSON object."
    }
    $members = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($property in $document.RootElement.EnumerateObject()) {
      if ($members.ContainsKey($property.Name)) {
        Throw-RtrRefusal "marker_malformed" "$What names the member '$(Limit-CleanupMessage $property.Name)' more than once."
      }
      $members[$property.Name] = $property.Value.Clone()
    }
    return $members
  } finally {
    $document.Dispose()
  }
}

function ConvertTo-RtrMembers {
  # A nested JSON object's members, every name once (as for the top level).
  param([Parameter(Mandatory)] $Element, [Parameter(Mandatory)] [string] $What)
  $members = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
  foreach ($property in $Element.EnumerateObject()) {
    if ($members.ContainsKey($property.Name)) {
      Throw-RtrRefusal "marker_malformed" "$What names the member '$(Limit-CleanupMessage $property.Name)' more than once."
    }
    $members[$property.Name] = $property.Value
  }
  return $members
}

function Get-RtrJsonString {
  # The member's string when it is a string with non-blank text, else $null.
  param([Parameter(Mandatory)] $Members, [Parameter(Mandatory)] [string] $Name)
  if (-not $Members.ContainsKey($Name)) { return $null }
  $value = $Members[$Name]
  if ($value.ValueKind -ne [Text.Json.JsonValueKind]::String) { return $null }
  $text = $value.GetString()
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  return $text
}

function ConvertFrom-RtrDateText {
  # A YYYY-MM-DD real calendar date, or $null.
  param([Parameter(Mandatory)] [string] $Text)
  $date = [DateTime]::MinValue
  if ([DateTime]::TryParseExact($Text, "yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref] $date)) {
    return $date.Date
  }
  return $null
}

function Test-RtrOwnerMarker {
  # The work-folder marker, read with the work-folder report's rules (report-work-folder.py):
  # strings for session, project, purpose and release; credentials a boolean; hold a non-empty
  # string or an object with a reason and an optional date "until"; a date-shaped release a
  # real date. Then the stops: credentials, any hold, a root that names another folder, and a
  # release date not yet passed (passed is strictly before today). Unknown keys are ignored and
  # only their names are reported.
  param([Parameter(Mandatory)] [AllowEmptyCollection()] [byte[]] $Bytes, [Parameter(Mandatory)] [string] $Root)

  $members = ConvertFrom-RtrJsonControl $Bytes "owner.json"
  $missing = @(foreach ($name in @("session", "project", "purpose", "release")) { if ($null -eq (Get-RtrJsonString $members $name)) { $name } })
  if ($missing.Count -gt 0) {
    Throw-RtrRefusal "marker_malformed" ("owner.json lacks a non-empty string for: " + ($missing -join ", "))
  }
  $credentials = $false
  if ($members.ContainsKey("credentials")) {
    $kind = $members["credentials"].ValueKind
    if ($kind -ne [Text.Json.JsonValueKind]::True -and $kind -ne [Text.Json.JsonValueKind]::False) {
      Throw-RtrRefusal "marker_malformed" "owner.json credentials is not a boolean."
    }
    $credentials = $kind -eq [Text.Json.JsonValueKind]::True
  }
  $release = Get-RtrJsonString $members "release"
  $releaseDate = $null
  if ($script:RtrDateShape.IsMatch($release)) {
    $releaseDate = ConvertFrom-RtrDateText $release
    if ($null -eq $releaseDate) {
      Throw-RtrRefusal "marker_malformed" "owner.json release looks like a date but is not a real date."
    }
  }
  $hold = $null
  if ($members.ContainsKey("hold")) {
    $value = $members["hold"]
    if ($value.ValueKind -eq [Text.Json.JsonValueKind]::String -and -not [string]::IsNullOrWhiteSpace($value.GetString())) {
      $hold = [ordered]@{ reason = $value.GetString(); until = $null }
    } elseif ($value.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
      $holdMembers = ConvertTo-RtrMembers $value "owner.json hold"
      $reason = Get-RtrJsonString $holdMembers "reason"
      if ($null -eq $reason) {
        Throw-RtrRefusal "marker_malformed" "owner.json hold.reason is missing or not a non-empty string."
      }
      $until = $null
      if ($holdMembers.ContainsKey("until")) {
        $untilValue = $holdMembers["until"]
        if ($untilValue.ValueKind -eq [Text.Json.JsonValueKind]::String -and $script:RtrDateShape.IsMatch($untilValue.GetString())) {
          $until = ConvertFrom-RtrDateText $untilValue.GetString()
        }
        if ($null -eq $until) {
          Throw-RtrRefusal "marker_malformed" "owner.json hold.until is not an ISO date (YYYY-MM-DD)."
        }
      }
      $hold = [ordered]@{ reason = $reason; until = if ($null -eq $until) { $null } else { $until.ToString("yyyy-MM-dd") } }
    } else {
      Throw-RtrRefusal "marker_malformed" "owner.json hold is not an object or a non-empty string."
    }
  }
  $recordedRoot = $null
  if ($members.ContainsKey("root")) {
    $text = Get-RtrJsonString $members "root"
    if ($null -eq $text) {
      Throw-RtrRefusal "marker_malformed" "owner.json root is not a non-empty string."
    }
    try {
      $recordedRoot = Get-CanonicalCleanupPath $text -RequireAbsolute
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-RtrRefusal "marker_malformed" "owner.json root is not an absolute local path."
    }
  }

  if ($credentials) {
    Throw-RtrRefusal "marker_credentials" "owner.json says this root may hold credentials. Stop and notify its owner or the user; do not inspect, copy or move it."
  }
  if ($null -ne $hold) {
    $until = if ($null -eq $hold.until) { "" } else { " until $($hold.until)" }
    Throw-RtrRefusal "marker_hold" ("owner.json holds this root$until" + ": " + (Limit-CleanupMessage $hold.reason))
  }
  if ($null -ne $recordedRoot) {
    switch (Compare-RtrName $recordedRoot $Root) {
      "equal" { }
      "unproven" { Throw-RtrRefusal "name_equivalence_unproven" "owner.json records its root as $recordedRoot, which matches this folder ($Root) only by a case folding NTFS may not share." }
      default { Throw-RtrRefusal "marker_root_mismatch" "owner.json records its root as $recordedRoot, not this folder; it was copied or moved here." }
    }
  }
  if ($null -ne $releaseDate -and $releaseDate -ge [DateTime]::Now.Date) {
    Throw-RtrRefusal "marker_release_not_reached" "owner.json releases this root on $release, which has not passed."
  }

  $known = @("session", "project", "purpose", "release", "hold", "credentials", "root")
  $others = @($members.Keys | Where-Object { $_ -cnotin $known } | Sort-Object -CaseSensitive)
  return [ordered]@{
    file = $script:RtrMarkerName
    session = Get-RtrJsonString $members "session"
    project = Get-RtrJsonString $members "project"
    purpose = Get-RtrJsonString $members "purpose"
    release = $release
    root = $recordedRoot
    other_keys = [object[]] $others
  }
}

function Test-RtrManifestMarker {
  # A closed worktree envelope (workspace-manifest.json, schema 1): its worktree is this root's
  # direct child and absent, its registration is gone from the canonical repository (read with
  # the recorded Git), it records a disposition and no hold.
  param(
    [Parameter(Mandatory)] [AllowEmptyCollection()] [byte[]] $Bytes,
    [Parameter(Mandatory)] [string] $Root,
    [Parameter(Mandatory)] [psobject] $Layout
  )

  $members = ConvertFrom-RtrJsonControl $Bytes "workspace-manifest.json"
  if (-not $members.ContainsKey("schema_version") -or $members["schema_version"].ValueKind -ne [Text.Json.JsonValueKind]::Number -or
      -not [string]::Equals($members["schema_version"].GetRawText(), "1", [StringComparison]::Ordinal)) {
    Throw-RtrRefusal "marker_malformed" "workspace-manifest.json schema_version is not 1."
  }
  $paths = @{}
  foreach ($name in @("worktree", "canonical_repo")) {
    $text = Get-RtrJsonString $members $name
    if ($null -eq $text) {
      Throw-RtrRefusal "marker_malformed" "workspace-manifest.json lacks a non-empty string for $name."
    }
    try {
      $paths[$name] = Get-CanonicalCleanupPath $text -RequireAbsolute
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-RtrRefusal "marker_malformed" "workspace-manifest.json $name is not an absolute local path."
    }
  }
  if (-not $members.ContainsKey("hold")) {
    Throw-RtrRefusal "marker_malformed" "workspace-manifest.json has no hold member."
  }
  if ($members["hold"].ValueKind -ne [Text.Json.JsonValueKind]::Null) {
    Throw-RtrRefusal "marker_hold" "workspace-manifest.json records a hold on this envelope."
  }
  $status = Get-RtrJsonString $members "status"
  if ($status -cnotin @("closed", "abandoned")) {
    Throw-RtrRefusal "marker_not_closed" "workspace-manifest.json status is $(if ($null -eq $status) { 'missing' } else { $status }), not closed or abandoned."
  }
  if (-not $members.ContainsKey("disposition") -or $members["disposition"].ValueKind -eq [Text.Json.JsonValueKind]::Null) {
    Throw-RtrRefusal "marker_not_disposed" "workspace-manifest.json records no disposition for this envelope."
  }
  $disposition = $members["disposition"]
  if ($disposition.ValueKind -ne [Text.Json.JsonValueKind]::Object) {
    Throw-RtrRefusal "marker_malformed" "workspace-manifest.json disposition is not an object."
  }
  $dispositionMembers = ConvertTo-RtrMembers $disposition "workspace-manifest.json disposition"
  $dispositionKind = Get-RtrJsonString $dispositionMembers "kind"
  if ($dispositionKind -cnotin @("commit", "patch", "artifact", "abandoned") -or
      $null -eq (Get-RtrJsonString $dispositionMembers "reference") -or
      $null -eq (Get-RtrJsonString $dispositionMembers "authority")) {
    Throw-RtrRefusal "marker_malformed" "workspace-manifest.json disposition needs kind (commit, patch, artifact or abandoned), reference and authority."
  }

  $worktree = $paths["worktree"]
  $canonical = $paths["canonical_repo"]
  if ((Compare-RtrName ([IO.Path]::GetDirectoryName($worktree)) $Root) -ne "equal") {
    Throw-RtrRefusal "marker_root_mismatch" "workspace-manifest.json names the worktree $worktree, which is not a direct child of this folder; it was copied or moved here."
  }
  if (Test-CleanupPathWithin $canonical $Root -AllowEqual) {
    Throw-RtrRefusal "marker_malformed" "workspace-manifest.json names a canonical repository inside the envelope."
  }
  try {
    $present = Test-RtrEntryPresent $worktree
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $present = $true
  }
  if ($present) {
    Throw-RtrRefusal "marker_worktree_present" "The envelope's worktree still exists: $worktree. Remove it through cleanup-worktree.ps1 first."
  }
  if (-not $Layout.Available) {
    Throw-RtrRefusal "envelope_registration_unverified" ("The worktree's Git registration cannot be checked without the installation's recorded Git: " + $Layout.Reason)
  }
  $list = Invoke-CleanupGit -Arguments @("-C", $canonical, "worktree", "list", "--porcelain", "-z") -ReadOnly
  if ($list.ExitCode -ne 0) {
    Throw-RtrRefusal "envelope_registration_unverified" ("Git could not list the worktrees of ${canonical}: " + (Limit-CleanupMessage $list.Stderr))
  }
  try {
    $records = ConvertFrom-CleanupWorktreeList $list.Stdout
    foreach ($record in $records) {
      $registered = Get-CanonicalCleanupPath $record.Path -RequireAbsolute
      if ([string]::Equals($registered, $worktree, $script:CleanupComparison)) {
        Throw-RtrRefusal "envelope_registration_present" "The canonical repository still registers the worktree $worktree. Finish its removal through /sub-git-hygiene first."
      }
    }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    if ($_.Exception.ReasonCode -eq "envelope_registration_present") { throw }
    Throw-RtrRefusal "envelope_registration_unverified" ("The worktree list of $canonical could not be read: " + $_.Exception.Message)
  }
  return [ordered]@{
    file = $script:RtrManifestName
    worktree = $worktree
    canonical_repo = $canonical
    disposition_kind = $dispositionKind
  }
}

function Get-RtrTopMarker {
  # The marker at the root's own top: owner.json, or a closed envelope's
  # workspace-manifest.json; exactly one. A wrong or truncated path names a parent folder,
  # which has none, so its absence refuses. Returns the marker entry and its summary.
  param([Parameter(Mandatory)] [psobject] $RootState, [Parameter(Mandatory)] [psobject] $Layout, [Parameter(Mandatory)] [psobject] $State)

  $found = [Collections.Generic.List[object]]::new()
  foreach ($name in @($script:RtrMarkerName, $script:RtrManifestName)) {
    $path = Join-Path $RootState.Path $name
    if (-not (Test-RtrEntryPresent $path)) { continue }
    $found.Add((New-RtrEntry -Path $path -Rel $name -Depth 1 -Meta (Get-RtrMetadata $path) -RootState $RootState))
  }
  if ($found.Count -eq 0) {
    Throw-RtrRefusal "marker_missing" "The root has no owner.json (or closed envelope's workspace-manifest.json) at its top. A wrong or truncated path names a parent folder, which has none; a legacy root needs its owner's marker before removal."
  }
  if ($found.Count -gt 1) {
    Throw-RtrRefusal "marker_ambiguous" "The root has both owner.json and workspace-manifest.json at its top; which one describes it is ambiguous."
  }
  $entry = $found[0]
  $bytes = Read-RtrControlBytes $entry $script:RtrMarkerLimit "marker_malformed"
  Add-RtrControlHash $State $entry $bytes
  $summary = if (Test-RtrNameIs $entry.Name $script:RtrMarkerName) {
    Test-RtrOwnerMarker $bytes $RootState.Path
  } else {
    Test-RtrManifestMarker $bytes $RootState.Path $Layout
  }
  return [pscustomobject]@{ Entry = $entry; Summary = $summary }
}

# ---------------------------------------------------------------------------- inventory

function Get-RtrReparseData {
  # The link's own reparse data or link text, never its target. A separate function so a test
  # can present a reparse kind this machine cannot create without elevation.
  param([Parameter(Mandatory)] [string] $Path)
  return [Acf.WorktreeCleanup.Native]::GetReparseData($Path)
}

function New-RtrEntry {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Rel,
    [Parameter(Mandatory)] [int] $Depth,
    [Parameter(Mandatory)] [psobject] $Meta,
    [Parameter(Mandatory)] [psobject] $RootState
  )

  $name = if ($Depth -eq 0) { "" } else { [IO.Path]::GetFileName($Path) }
  if ($Depth -gt 0 -and (Test-RtrProtectedName $name)) {
    Throw-RtrRefusal "protected_location" "A protected folder name is inside the root: $Path" @($Rel)
  }
  # ReadOnly (Git marks its object files so) is deleted by name without clearing it.
  $readOnly = ($Meta.Attributes -band 1) -ne 0

  $kind = $Meta.Kind
  $linkKind = $null
  $linkTarget = $null
  $reparseRaw = $null
  if ($kind -eq "reparse") {
    if ([uint32] $Meta.Tag -ne $script:RtrMountPointTag) {
      Throw-RtrRefusal "reparse_unsupported" ("A reparse point other than a junction is inside the root (tag 0x{0:X8}); this program admits junctions only: $Path" -f [uint32] $Meta.Tag) @($Rel)
    }
    try {
      $reparseRaw = [Acf.WorktreeCleanup.Native]::GetReparseRaw($Path)
      $data = Get-RtrReparseData $Path
    } catch {
      Throw-RtrRefusal "entry_unreadable" ("A junction's own data could not be read: $Path. " + (Limit-CleanupMessage $_.Exception.Message)) @($Rel)
    }
    if ([string]::IsNullOrEmpty($data.Target) -or $data.Target.StartsWith("\??\Volume{", [StringComparison]::OrdinalIgnoreCase)) {
      Throw-RtrRefusal "mount_point_inside_root" "A volume mount point is inside the root: $Path" @($Rel)
    }
    $kind = "link"
    $linkKind = "junction"
    $linkTarget = [string] $data.Target
  }

  return [pscustomobject]@{
    Path = $Path
    Rel = $Rel
    Name = $name
    Depth = $Depth
    Kind = $kind
    Meta = $Meta
    LinkKind = $linkKind
    LinkTarget = $linkTarget
    ReparseRaw = $reparseRaw
    ReadOnly = $readOnly
    Children = $null
  }
}

function Get-RtrInventory {
  # Every entry, no-follow, depth first from the root. Links are recorded and never entered.
  param([Parameter(Mandatory)] [psobject] $RootState)

  $entries = [Collections.Generic.List[object]]::new()
  # ByRel (ignoring case) finds names that collide; ByRelOrdinal locates an entry by the exact
  # relative path its physical location gives (Resolve-RtrGitEndpoint).
  $byRel = [Collections.Generic.Dictionary[string, object]]::new($script:CleanupComparer)
  $byRelOrdinal = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
  $rootEntry = New-RtrEntry -Path $RootState.Path -Rel "" -Depth 0 -Meta (Get-RtrMetadata $RootState.Path) -RootState $RootState
  if ($rootEntry.Meta.FileId -cne $RootState.Meta.FileId) {
    Throw-RtrRefusal "inventory_changed" "The root was replaced while it was examined."
  }
  $entries.Add($rootEntry)
  $byRel[""] = $rootEntry
  $byRelOrdinal[""] = $rootEntry
  $stack = [Collections.Generic.Stack[object]]::new()
  $stack.Push($rootEntry)
  while ($stack.Count -gt 0) {
    $directory = $stack.Pop()
    Assert-CleanupCaseInsensitiveDirectory $directory.Path
    try {
      $children = Get-CleanupDirectoryEntries $directory.Path
    } catch [Acf.WorktreeCleanup.RefusalException] {
      throw
    } catch {
      $code = Get-CleanupNativeErrorCode $_.Exception
      if ($code -in @(2, 3) -or $_.Exception -is [IO.DirectoryNotFoundException]) {
        Throw-RtrRefusal "inventory_changed" "A directory disappeared while the tree was examined: $($directory.Path)"
      }
      Throw-RtrRefusal "entry_unreadable" ("A directory could not be listed: $($directory.Path). " + (Limit-CleanupMessage $_.Exception.Message)) @($directory.Rel)
    }
    $names = [Collections.Generic.Dictionary[string, object]]::new($script:CleanupComparer)
    foreach ($childPath in $children) {
      $rel = if ($directory.Depth -eq 0) { [IO.Path]::GetFileName($childPath) } else { $directory.Rel + "/" + [IO.Path]::GetFileName($childPath) }
      $entry = New-RtrEntry -Path $childPath -Rel $rel -Depth ($directory.Depth + 1) -Meta (Get-RtrMetadata $childPath) -RootState $RootState
      if ($byRel.ContainsKey($rel)) {
        Throw-RtrRefusal "unrepresentable_entry_name" "Two entries share one name under this platform's comparison: $rel" @($rel)
      }
      $entries.Add($entry)
      $byRel[$rel] = $entry
      $byRelOrdinal[$rel] = $entry
      $names[$entry.Name] = $entry
      if ($entry.Kind -eq "directory") { $stack.Push($entry) }
    }
    $directory.Children = $names
  }
  return [pscustomobject]@{ Entries = $entries; ByRel = $byRel; ByRelOrdinal = $byRelOrdinal }
}

function Get-RtrChild {
  param([Parameter(Mandatory)] [psobject] $Directory, [Parameter(Mandatory)] [string] $Name)
  if ($null -eq $Directory.Children -or -not $Directory.Children.ContainsKey($Name)) { return $null }
  return $Directory.Children[$Name]
}

function Test-RtrGitShaped {
  # HEAD a file, objects and refs directories: a Git directory, as cleanup's shape test.
  param([Parameter(Mandatory)] [psobject] $Directory)
  $head = Get-RtrChild $Directory "HEAD"
  $objects = Get-RtrChild $Directory "objects"
  $refs = Get-RtrChild $Directory "refs"
  return ($null -ne $head -and $head.Kind -eq "file" -and $null -ne $objects -and $objects.Kind -eq "directory" -and
    $null -ne $refs -and $refs.Kind -eq "directory")
}

# ---------------------------------------------------------------------------- nested markers and Git

function Assert-RtrNoNestedMarker {
  # Every marked folder is its own disposal boundary: an entry of any kind named as a marker
  # below the top refuses, so a container goes only after each marked child has been removed on
  # its own.
  param([Parameter(Mandatory)] [psobject] $Inventory)

  $found = [Collections.Generic.List[string]]::new()
  foreach ($entry in $Inventory.Entries) {
    if ($entry.Depth -lt 2) { continue }
    if ((Test-RtrNameIs $entry.Name $script:RtrMarkerName) -or (Test-RtrNameIs $entry.Name $script:RtrManifestName)) {
      $found.Add($entry.Rel)
    }
  }
  if ($found.Count -gt 0) {
    Throw-RtrRefusal "nested_marker" "$($found.Count) marker$(if ($found.Count -eq 1) { '' } else { 's' }) below the top mark separately owned folders; remove each of them on its own first (paths listed)." $found.ToArray()
  }
}

function Resolve-RtrGitEndpoint {
  # Where a path that a Git control file names physically is. The text is resolved against Base
  # when relative (Git's base for that file), the endpoint must exist, and its final physical
  # path, links along the way followed, decides: inside when it is the root's verified physical
  # path or below it, compared ordinally, and then the inventoried entry at that physical
  # relative path, looked up ordinally. Returns State "inside" (with Entry), "outside" or
  # "unresolved" (missing, unreadable, or inside but not inventoried).
  param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Text, [Parameter(Mandatory)] [string] $Base, [Parameter(Mandatory)] [psobject] $RootState, [Parameter(Mandatory)] [psobject] $Inventory)

  $unresolved = [pscustomobject]@{ State = "unresolved"; Entry = $null }
  # The exact path Git names: callers strip only their source's record delimiters (a gitfile's
  # "gitdir: " and line ending, a commondir or gitdir file's line ending, Git's own output
  # newline). A component that begins or ends with whitespace, or ends with a dot, could be part
  # of a name that Windows path normalization would change before the open, so it refuses.
  if ($Text.Length -eq 0) { return $unresolved }
  $value = $Text.Replace("/", "\")
  foreach ($component in $value.Split("\")) {
    if ($component -ceq "." -or $component -ceq "..") { continue }
    if ($component.Length -gt 0 -and ([char]::IsWhiteSpace($component[0]) -or [char]::IsWhiteSpace($component[$component.Length - 1]) -or $component.EndsWith("."))) {
      return [pscustomobject]@{ State = "whitespace"; Entry = $null }
    }
  }
  # Only a fully qualified path or a plain relative one: a path rooted at the current drive
  # ("\x", "/x") or relative to a drive's current folder ("C:x") means something else to Git
  # than a join with Base would, so it refuses before any join.
  if ([IO.Path]::IsPathRooted($value) -and -not [IO.Path]::IsPathFullyQualified($value)) {
    return [pscustomobject]@{ State = "rooted"; Entry = $null }
  }
  try {
    $full = [IO.Path]::GetFullPath($(if ([IO.Path]::IsPathFullyQualified($value)) { $value } else { Join-Path $Base $value }))
    if ($full.Length -gt 3) { $full = $full.TrimEnd("\") }
    $physical = Get-CleanupPhysicalPath $full -FollowReparse
  } catch {
    return $unresolved
  }
  $rootPhysical = $RootState.Physical
  $rel = $null
  if ([string]::Equals($physical, $rootPhysical, [StringComparison]::Ordinal)) {
    $rel = ""
  } elseif ($physical.StartsWith($rootPhysical + "\", [StringComparison]::Ordinal)) {
    $rel = $physical.Substring($rootPhysical.Length + 1).Replace("\", "/")
  } else {
    return [pscustomobject]@{ State = "outside"; Entry = $null }
  }
  if (-not $Inventory.ByRelOrdinal.ContainsKey($rel)) { return $unresolved }
  return [pscustomobject]@{ State = "inside"; Entry = $Inventory.ByRelOrdinal[$rel] }
}

function Get-RtrGitEndpointInside {
  # The entry a Git control file's path names, which must exist physically inside the root.
  # A missing or unresolvable endpoint refuses git_pointer_unresolved; one outside refuses with
  # the caller's reason.
  param(
    [Parameter(Mandatory)] [psobject] $Resolved,
    [Parameter(Mandatory)] [psobject] $Control,
    [Parameter(Mandatory)] [string] $OutsideReason,
    [Parameter(Mandatory)] [string] $OutsideMessage
  )
  if ($Resolved.State -eq "unresolved") {
    Throw-RtrRefusal "git_pointer_unresolved" "A path a Git control file names does not exist, or its physical location cannot be established: $($Control.Path)" @($Control.Rel)
  }
  if ($Resolved.State -eq "rooted") {
    Throw-RtrRefusal "git_pointer_unresolved" "A path a Git control file names is rooted at a drive without being fully qualified (\x, /x or C:x); this program resolves only fully qualified and plain relative paths: $($Control.Path)" @($Control.Rel)
  }
  if ($Resolved.State -eq "whitespace") {
    Throw-RtrRefusal "git_pointer_unresolved" "A path a Git control file names has a component that begins or ends with whitespace or ends with a dot, which could be part of a name Windows would change; this program does not resolve it: $($Control.Path)" @($Control.Rel)
  }
  if ($Resolved.State -ne "inside") {
    Throw-RtrRefusal $OutsideReason $OutsideMessage @($Control.Rel)
  }
  return $Resolved.Entry
}

function Get-RtrControlText {
  param([Parameter(Mandatory)] [psobject] $State, [Parameter(Mandatory)] [psobject] $Entry, [Parameter(Mandatory)] [int] $Limit)
  $bytes = Read-RtrControlBytes $Entry $Limit "nested_git_unsupported"
  Add-RtrControlHash $State $Entry $bytes
  try {
    return $script:CleanupUtf8.GetString($bytes)
  } catch {
    Throw-RtrRefusal "nested_git_unsupported" "A Git control file is not valid UTF-8: $($Entry.Path)" @($Entry.Rel)
  }
}

function Get-RtrGitConfigValue {
  # One key from a Git configuration file inside the root, read by Git's own parser with its
  # includes disabled, from this program's folder so no repository inside the root is entered.
  # A file that holds an include or includeIf entry, or that Git cannot parse, refuses. Returns
  # the value, or $null when the key is absent.
  param([Parameter(Mandatory)] [psobject] $Config, [Parameter(Mandatory)] [string] $Key, [Parameter(Mandatory)] [psobject] $Layout, [string] $Type)

  if (-not $Layout.Available) {
    Throw-RtrRefusal "repository_check_unavailable" ("A Git directory inside the root has configuration that only the installation's recorded Git can read, and it is unavailable: " + $Layout.Reason) @($Config.Rel)
  }
  $includes = Invoke-CleanupGit -Arguments @("-C", $script:RtrProgramDirectory, "config", "--file", $Config.Path, "--no-includes", "--name-only", "--get-regexp", "^include") -ReadOnly
  if ($includes.ExitCode -eq 0) {
    Throw-RtrRefusal "nested_git_unsupported" "A Git configuration file inside the root includes other files, which this program does not follow: $($Config.Path)" @($Config.Rel)
  }
  if ($includes.ExitCode -ne 1) {
    Throw-RtrRefusal "nested_git_unsupported" ("Git could not parse a configuration file inside the root: $($Config.Path). " + (Limit-CleanupMessage $includes.Stderr)) @($Config.Rel)
  }
  $typeArguments = if ([string]::IsNullOrEmpty($Type)) { @() } else { @("--type=$Type") }
  $value = Invoke-CleanupGit -Arguments (@("-C", $script:RtrProgramDirectory, "config", "--file", $Config.Path, "--no-includes") + $typeArguments + @("--get", $Key)) -ReadOnly
  if ($value.ExitCode -eq 1) { return $null }
  if ($value.ExitCode -ne 0) {
    Throw-RtrRefusal "nested_git_unsupported" ("Git could not read $Key from a configuration file inside the root: $($Config.Path). " + (Limit-CleanupMessage $value.Stderr)) @($Config.Rel)
  }
  return $value.Stdout.TrimEnd("`r", "`n")
}

function Test-RtrLinkedRecordShape {
  # A directory is a linked checkout's record when its own control files say so (a commondir or
  # gitdir file) or when it sits in the worktrees folder of a Git directory.
  param([Parameter(Mandatory)] [psobject] $Directory, [Parameter(Mandatory)] [psobject] $Inventory)
  if ($null -ne (Get-RtrChild $Directory "commondir") -or $null -ne (Get-RtrChild $Directory "gitdir")) { return $true }
  return (Test-RtrInWorktreesFolder $Directory $Inventory)
}

function Test-RtrInWorktreesFolder {
  # True when the directory sits directly in the worktrees folder of a Git directory.
  param([Parameter(Mandatory)] [psobject] $Directory, [Parameter(Mandatory)] [psobject] $Inventory)
  $slash = $Directory.Rel.LastIndexOf("/")
  if ($slash -lt 0) { return $false }
  $parentRel = $Directory.Rel.Substring(0, $slash)
  if (-not $Inventory.ByRelOrdinal.ContainsKey($parentRel) -or -not (Test-RtrNameIs $Inventory.ByRelOrdinal[$parentRel].Name "worktrees")) { return $false }
  $grandSlash = $parentRel.LastIndexOf("/")
  $grandRel = if ($grandSlash -lt 0) { "" } else { $parentRel.Substring(0, $grandSlash) }
  return ($Inventory.ByRelOrdinal.ContainsKey($grandRel) -and (Test-RtrGitShaped $Inventory.ByRelOrdinal[$grandRel]))
}

function Assert-RtrLinkedRecord {
  # The proof for a linked checkout's record: ordinary commondir and gitdir files and no
  # config.worktree; its commondir names a Git directory inside the root and the record sits at
  # exactly <that directory>/worktrees/<name>; its gitdir names an ordinary .git file inside the
  # root that names this record back. NamingGitfile, when the record was reached through a .git
  # file, must be that file. Positions are physical relative paths, compared ordinally.
  param(
    [Parameter(Mandatory)] [psobject] $Record,
    [AllowNull()] [psobject] $NamingGitfile,
    [Parameter(Mandatory)] [psobject] $Inventory,
    [Parameter(Mandatory)] [psobject] $RootState,
    [Parameter(Mandatory)] [psobject] $State
  )

  $commondir = Get-RtrChild $Record "commondir"
  $backpointer = Get-RtrChild $Record "gitdir"
  if ($null -eq $commondir -or $commondir.Kind -ne "file" -or $null -eq $backpointer -or $backpointer.Kind -ne "file") {
    Throw-RtrRefusal "nested_git_unsupported" "A linked checkout's record lacks an ordinary commondir or gitdir file: $($Record.Path)" @($Record.Rel)
  }
  if ($null -ne (Get-RtrChild $Record "config.worktree")) {
    Throw-RtrRefusal "nested_git_unsupported" "A linked-worktree record has its own configuration (config.worktree), which this program does not read: $($Record.Path)" @($Record.Rel)
  }
  $common = Get-RtrGitEndpointInside (Resolve-RtrGitEndpoint ((Get-RtrControlText $State $commondir $script:RtrControlLimit).TrimEnd("`r", "`n")) $Record.Path $RootState $Inventory) $commondir "nested_checkout_external" "A linked checkout's record inside the root belongs to a repository outside it: $($Record.Path)"
  $expected = $(if ($common.Rel.Length -eq 0) { "" } else { $common.Rel + "/" }) + "worktrees/" + $Record.Name
  if ($common.Kind -ne "directory" -or -not (Test-RtrGitShaped $common) -or -not [string]::Equals($Record.Rel, $expected, [StringComparison]::Ordinal)) {
    Throw-RtrRefusal "nested_git_unsupported" "A linked checkout's record is not in the worktrees folder of the Git directory its commondir names: $($Record.Path)" @($Record.Rel)
  }
  $named = Get-RtrGitEndpointInside (Resolve-RtrGitEndpoint ((Get-RtrControlText $State $backpointer $script:RtrControlLimit).TrimEnd("`r", "`n")) $Record.Path $RootState $Inventory) $backpointer "nested_repository_worktrees" "A repository inside the root registers a linked checkout outside it; deleting the repository would orphan that checkout: $($Record.Path)"
  if ($null -ne $NamingGitfile) {
    if (-not [object]::ReferenceEquals($named, $NamingGitfile)) {
      Throw-RtrRefusal "nested_git_unsupported" "A linked checkout's record names another .git file than the one that names it: $($Record.Path)" @($Record.Rel)
    }
    return
  }
  # Reached by enumerating worktrees: the .git file it names must name it back.
  if ($named.Kind -ne "file" -or -not (Test-RtrNameIs $named.Name ".git")) {
    Throw-RtrRefusal "nested_git_unsupported" "A linked checkout's record names something other than a checkout's .git file: $($Record.Path)" @($Record.Rel)
  }
  $pointer = [regex]::Match((Get-RtrControlText $State $named $script:RtrControlLimit), '\Agitdir: ([^\r\n]+)\r?\n?\z')
  if (-not $pointer.Success) {
    Throw-RtrRefusal "nested_git_unsupported" "A .git file is not a one-line gitdir pointer: $($named.Path)" @($named.Rel)
  }
  $back = Get-RtrGitEndpointInside (Resolve-RtrGitEndpoint $pointer.Groups[1].Value ([IO.Path]::GetDirectoryName($named.Path)) $RootState $Inventory) $named "nested_checkout_external" "A checkout inside the root keeps its Git directory outside it: $($named.Path)"
  if (-not [object]::ReferenceEquals($back, $Record)) {
    Throw-RtrRefusal "nested_git_unsupported" "A linked checkout's record names a .git file that does not name it back: $($Record.Path)" @($Record.Rel)
  }
}

function Assert-RtrNestedGit {
  # Nested repositories are allowed when their layout is one this program can prove stays inside
  # the root, every path a Git control file names located by where it physically is
  # (Resolve-RtrGitEndpoint). A .git file names either a Git directory inside the root (HEAD,
  # objects, refs and a config file) or a linked checkout's record that sits at
  # <its common Git directory>/worktrees/<name> and whose gitdir names that same .git file. In
  # every Git directory, commondir, core.worktree and each worktrees/*/gitdir name existing
  # places inside the root; configuration is read by Git with includes refused; per-worktree
  # configuration (a record's config.worktree, extensions.worktreeConfig) refuses. Anything else
  # refuses. Inbound references from outside (an outside checkout using a Git directory in here,
  # alternates pointing in) leave no trace here and stay the caller's to rule out. Returns the
  # repositories found.
  param(
    [Parameter(Mandatory)] [psobject] $Inventory,
    [Parameter(Mandatory)] [psobject] $RootState,
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $Layout
  )

  $repositories = [Collections.Generic.List[object]]::new()
  $gitDirectories = [Collections.Generic.List[object]]::new()
  foreach ($entry in $Inventory.Entries) {
    if ($entry.Depth -eq 0) { continue }
    if (Test-RtrNameIs $entry.Name ".git") {
      if ($entry.Kind -eq "file") {
        $text = Get-RtrControlText $State $entry $script:RtrControlLimit
        $match = [regex]::Match($text, '\Agitdir: ([^\r\n]+)\r?\n?\z')
        if (-not $match.Success) {
          Throw-RtrRefusal "nested_git_unsupported" "A .git file is not a one-line gitdir pointer: $($entry.Path)" @($entry.Rel)
        }
        $base = [IO.Path]::GetDirectoryName($entry.Path)
        $target = Get-RtrGitEndpointInside (Resolve-RtrGitEndpoint $match.Groups[1].Value $base $RootState $Inventory) $entry "nested_checkout_external" "A checkout inside the root keeps its Git directory outside it; deleting it would leave that registration behind: $($entry.Path)"
        $layoutKind = $null
        if ($target.Kind -eq "directory") {
          if (Test-RtrLinkedRecordShape $target $Inventory) {
            # Whatever else it holds, a directory that looks like a linked checkout's record is
            # admitted only with the record's proof, and its gitdir must name this .git file.
            Assert-RtrLinkedRecord $target $entry $Inventory $RootState $State
            $layoutKind = "linked_checkout_record"
          } else {
            # A Git directory in its own right (a separate Git directory, a submodule's
            # .git/modules/<name>): HEAD, objects and refs, and a config file, which the loop
            # below reads through Git (no includes; core.worktree and commondir inside the root).
            $targetConfig = Get-RtrChild $target "config"
            if ((Test-RtrGitShaped $target) -and $null -ne $targetConfig -and $targetConfig.Kind -eq "file") {
              $layoutKind = "git_directory"
            }
          }
        }
        if ($null -eq $layoutKind) {
          Throw-RtrRefusal "nested_git_unsupported" "A .git file names something that is neither a Git directory nor a linked checkout's record in its own repository's worktrees: $($entry.Path)" @($entry.Rel)
        }
        $repositories.Add([ordered]@{ path = $entry.Rel; kind = "gitfile"; git_directory = $target.Rel })
      } elseif ($entry.Kind -ne "directory") {
        Throw-RtrRefusal "nested_git_unsupported" "A .git entry is a link or special file: $($entry.Path)" @($entry.Rel)
      }
    }
    if ($entry.Kind -eq "directory" -and ((Test-RtrNameIs $entry.Name ".git") -or (Test-RtrGitShaped $entry))) {
      $gitDirectories.Add($entry)
    }
  }

  foreach ($gitDirectory in $gitDirectories) {
    # A Git directory holding a linked record's files (gitdir or commondir) is admitted only in a
    # Git directory's worktrees folder, where the worktrees loop gives it the record's proof (a
    # record proved through the .git file that names it sits there too); any other is refused.
    if (($null -ne (Get-RtrChild $gitDirectory "gitdir") -or $null -ne (Get-RtrChild $gitDirectory "commondir")) -and
        -not (Test-RtrInWorktreesFolder $gitDirectory $Inventory)) {
      Throw-RtrRefusal "nested_git_unsupported" "A Git directory inside the root holds a linked checkout's record files (gitdir or commondir), but no checkout inside the root names it and it is not in a repository's worktrees folder: $($gitDirectory.Path)" @($gitDirectory.Rel)
    }
    $commondir = Get-RtrChild $gitDirectory "commondir"
    if ($null -ne $commondir) {
      $commonText = (Get-RtrControlText $State $commondir $script:RtrControlLimit).TrimEnd("`r", "`n")
      $commonEntry = Get-RtrGitEndpointInside (Resolve-RtrGitEndpoint $commonText $gitDirectory.Path $RootState $Inventory) $commondir "nested_checkout_external" "A Git directory inside the root shares a repository outside it: $($gitDirectory.Path)"
      if ($commonEntry.Kind -ne "directory") {
        Throw-RtrRefusal "nested_git_unsupported" "A Git directory's commondir names something other than a directory: $($gitDirectory.Path)" @($commondir.Rel)
      }
    }
    $worktreeRel = $null
    foreach ($configName in @("config", "config.worktree")) {
      $config = Get-RtrChild $gitDirectory $configName
      if ($null -eq $config) { continue }
      # Its bytes, read no-follow as an ordinary file of at most 64 KiB, join the digest.
      $configBytes = Read-RtrControlBytes $config $script:RtrConfigLimit "nested_git_unsupported"
      Add-RtrControlHash $State $config $configBytes
      if ($configName -ceq "config" -and (Get-RtrGitConfigValue $config "extensions.worktreeConfig" $Layout -Type "bool") -ceq "true") {
        Throw-RtrRefusal "nested_git_unsupported" "A Git directory inside the root uses per-worktree configuration (extensions.worktreeConfig), which this program does not read: $($gitDirectory.Path)" @($gitDirectory.Rel)
      }
      $value = Get-RtrGitConfigValue $config "core.worktree" $Layout
      if ($null -eq $value) { continue }
      # Relative to the Git directory, as Git resolves it.
      $worktree = Get-RtrGitEndpointInside (Resolve-RtrGitEndpoint $value $gitDirectory.Path $RootState $Inventory) $config "nested_checkout_external" "A Git directory inside the root names a working tree outside it (core.worktree): $($gitDirectory.Path)"
      $worktreeRel = $worktree.Rel
    }
    $worktrees = Get-RtrChild $gitDirectory "worktrees"
    if ($null -ne $worktrees) {
      if ($worktrees.Kind -ne "directory") {
        Throw-RtrRefusal "nested_git_unsupported" "A Git directory's worktrees entry is not a directory: $($worktrees.Path)" @($worktrees.Rel)
      }
      foreach ($admin in $worktrees.Children.Values) {
        if ($admin.Kind -ne "directory") {
          Throw-RtrRefusal "nested_git_unsupported" "A Git directory's worktrees entry holds something other than a record directory: $($admin.Path)" @($admin.Rel)
        }
        # Every record here gets the full proof, the reciprocal binding included: its gitdir
        # names an ordinary .git file inside the root that names this record back.
        Assert-RtrLinkedRecord $admin $null $Inventory $RootState $State
      }
    }
    $repositories.Add([ordered]@{ path = $gitDirectory.Rel; kind = "git_directory"; git_directory = $gitDirectory.Rel; worktree = $worktreeRel })
  }
  return ,$repositories.ToArray()
}

# ---------------------------------------------------------------------------- digest

function Format-RtrField {
  # Length-prefixed, so no name or link text can be read as two fields.
  param([AllowNull()] $Value)
  if ($null -eq $Value) { return "-" }
  $Value = [string] $Value
  return "$($Value.Length):$Value"
}

function Get-RtrInventoryDigest {
  # A metadata commitment, not a content hash: the format, platform, root path, physical
  # coordinate, identity and parent identity, then per entry (ordinal by path) its kind,
  # attributes, reparse tag, size, write time, link count, identity, mount and link text, then
  # the SHA-256 of every control file whose bytes drove a decision. A same-size rewrite that
  # restores the write time is outside this claim.
  param([Parameter(Mandatory)] [psobject] $RootState, [Parameter(Mandatory)] [psobject] $Inventory, [Parameter(Mandatory)] [psobject] $State)

  $lines = [Collections.Generic.List[string]]::new()
  $lines.Add($script:RtrInventoryFormat)
  $lines.Add("platform " + $(if ($script:CleanupIsWindows) { "windows" } else { "linux" }))
  $lines.Add("root " + (Format-RtrField $RootState.Path))
  $lines.Add("physical " + (Format-RtrField $RootState.Physical))
  $lines.Add("filesystem " + (Format-RtrField $RootState.Filesystem))
  $lines.Add("parent " + $RootState.ParentMeta.VolumeSerial + ":" + $RootState.ParentMeta.FileId)
  $sorted = [Collections.Generic.List[object]]::new($Inventory.Entries)
  $sorted.Sort([Comparison[object]] { param($left, $right) [string]::CompareOrdinal($left.Rel, $right.Rel) })
  foreach ($entry in $sorted) {
    $meta = $entry.Meta
    $reparseHash = if ($null -eq $entry.ReparseRaw) { $null } else { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]] $entry.ReparseRaw)).ToLowerInvariant() }
    $lines.Add(("E {0} {1} {2:X8} {3:X8} {4} {5} {6} {7}:{8} {9} {10} {11} {12}" -f @(
      (Format-RtrField $entry.Rel), $entry.Kind, [uint32] $meta.Attributes, [uint32] $meta.Tag, [long] $meta.Size,
      [long] $meta.WriteTime, [uint32] $meta.LinkCount, $meta.VolumeSerial, $meta.FileId, [uint64] $meta.MountId,
      (Format-RtrField $entry.LinkKind), (Format-RtrField $entry.LinkTarget), (Format-RtrField $reparseHash))))
  }
  foreach ($rel in @($State.ControlHashes.Keys | Sort-Object -CaseSensitive)) {
    $lines.Add("C " + (Format-RtrField $rel) + " " + $State.ControlHashes[$rel])
  }
  $bytes = $script:CleanupUtf8.GetBytes(($lines -join "`n"))
  return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

# ---------------------------------------------------------------------------- liveness

function Assert-RtrWindowsSweep {
  # One exclusive open per entry, the root included, sharing nothing, reading and writing
  # nothing: read, write and delete access, or for a junction, which the program never reads
  # into, attribute and delete access only.
  param([Parameter(Mandatory)] [psobject] $Inventory)

  $inUse = [Collections.Generic.List[string]]::new()
  $denied = [Collections.Generic.List[string]]::new()
  foreach ($entry in $Inventory.Entries) {
    $code = if ($entry.Kind -eq "link") {
      [Acf.WorktreeCleanup.Native]::ProbeJunctionExclusiveAccess($entry.Path)
    } else {
      [Acf.WorktreeCleanup.Native]::ProbeExclusiveAccess($entry.Path, [bool] $entry.ReadOnly)
    }
    if ($code -eq 0) { continue }
    if ($code -eq 32) { $inUse.Add($entry.Rel); continue }
    if ($code -eq 5) { $denied.Add($entry.Rel); continue }
    if ($code -in @(2, 3)) {
      Throw-RtrRefusal "inventory_changed" "An entry disappeared during the in-use check: $($entry.Path)" @($entry.Rel)
    }
    Throw-RtrRefusal "entry_probe_failed" ("The in-use check failed on an entry ({0}): {1}" -f @((Format-CleanupNativeCode $code), $entry.Path)) @($entry.Rel)
  }
  if ($inUse.Count -gt 0) {
    Throw-RtrRefusal "entry_in_use" "$($inUse.Count) entr$(if ($inUse.Count -eq 1) { 'y is' } else { 'ies are' }) in use: a process holds a file open, has a directory as its working directory, or has a module loaded (first paths listed). find-worktree-holders.ps1 -Path <file> can name a file's holder; stopping writers is the caller's." $inUse.ToArray()
  }
  if ($denied.Count -gt 0) {
    Throw-RtrRefusal "entry_access_denied" "$($denied.Count) entr$(if ($denied.Count -eq 1) { 'y' } else { 'ies' }) cannot be opened exclusively by this account, for read, write and delete access, or attribute and delete access for a junction (first paths listed)." $denied.ToArray()
  }
  return [ordered]@{ method = "exclusive_open"; entries = $Inventory.Entries.Count; complete = $true }
}

function Assert-RtrTopMarkerUnchanged {
  # The top marker read again through its own no-follow handle: same file, same bytes as the
  # inventory read. Run after the in-use check and immediately before the first deletion, so an
  # owner's hold or a changed disposition written after the survey stops the removal before any
  # entry goes.
  param([Parameter(Mandatory)] [psobject] $Top, [Parameter(Mandatory)] [psobject] $State)

  $entry = $Top.Entry
  try {
    $bytes = [Acf.WorktreeCleanup.Native]::ReadControlFile($entry.Path, $script:RtrMarkerLimit, $entry.Meta.VolumeSerial, $entry.Meta.FileId, [uint64] $entry.Meta.MountId)
  } catch {
    Throw-RtrRefusal "inventory_changed" ("The top marker could not be read again as the file the survey read: " + (Limit-CleanupMessage $_.Exception.Message)) @($entry.Rel)
  }
  $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
  if (-not [string]::Equals($hash, $State.ControlHashes[$entry.Rel], [StringComparison]::Ordinal)) {
    Throw-RtrRefusal "inventory_changed" "The top marker changed after it was read; read it again (a hold or new disposition may have been added) and survey again." @($entry.Rel)
  }
}

# ---------------------------------------------------------------------------- deletion

function Get-RtrDeletionOrder {
  # Links first (by their own names), then files and other entries, then directories deepest
  # first; the top marker last before the root, so an interrupted run leaves it in place.
  param([Parameter(Mandatory)] [psobject] $Inventory)

  $links = [Collections.Generic.List[object]]::new()
  $files = [Collections.Generic.List[object]]::new()
  $directories = [Collections.Generic.List[object]]::new()
  $markers = [Collections.Generic.List[object]]::new()
  $root = $null
  foreach ($entry in $Inventory.Entries) {
    if ($entry.Depth -eq 0) { $root = $entry; continue }
    if ($entry.Kind -eq "link") { $links.Add($entry); continue }
    if ($entry.Kind -eq "directory") { $directories.Add($entry); continue }
    if ($entry.Depth -eq 1 -and ((Test-RtrNameIs $entry.Name $script:RtrMarkerName) -or (Test-RtrNameIs $entry.Name $script:RtrManifestName))) {
      $markers.Add($entry)
      continue
    }
    $files.Add($entry)
  }
  $byRel = [Comparison[object]] { param($left, $right) [string]::CompareOrdinal($left.Rel, $right.Rel) }
  $links.Sort($byRel)
  $files.Sort($byRel)
  $markers.Sort($byRel)
  $directories.Sort([Comparison[object]] {
    param($left, $right)
    $depth = $right.Depth.CompareTo($left.Depth)
    if ($depth -ne 0) { return $depth }
    return [string]::CompareOrdinal($left.Rel, $right.Rel)
  })
  $order = [Collections.Generic.List[object]]::new()
  $order.AddRange($links)
  $order.AddRange($files)
  $order.AddRange($directories)
  $order.AddRange($markers)
  $order.Add($root)
  return ,$order.ToArray()
}

function Invoke-RtrDeleteEntry {
  # One inventoried entry, through its own exclusive handle (Native.DeleteObservedExclusive):
  # the kind, reparse tag and reparse data, identity, ReadOnly bit and (for a file) size and
  # write time must be as inventoried, and its final path must be the root's verified physical
  # path plus the inventoried relative path. That expected path is built from those two, never
  # by resolving the current path again.
  param([Parameter(Mandatory)] [psobject] $Entry, [Parameter(Mandatory)] [psobject] $RootState)

  $meta = $Entry.Meta
  $isFile = $Entry.Kind -eq "file"
  $physical = if ($Entry.Rel.Length -eq 0) { $RootState.Physical } else { $RootState.Physical + "\" + $Entry.Rel.Replace("/", "\") }
  $attempt = 0
  while ($true) {
    $code = [Acf.WorktreeCleanup.Native]::DeleteObservedExclusive($Entry.Path, $meta.VolumeSerial, $meta.FileId, $physical, [bool] $Entry.ReadOnly, $isFile, [long] $meta.Size, [long] $meta.WriteTime, [string] $meta.Kind, [uint32] $meta.Tag, [byte[]] $Entry.ReparseRaw)
    # A directory whose last child's name is still being released: up to ten short retries of
    # this one directory, each through the same checks. Nothing is queued or retried later.
    if ($code -ne $script:RtrDirNotEmpty -or $Entry.Kind -ne "directory" -or $attempt -ge 10) { return $code }
    $attempt++
    Start-Sleep -Milliseconds 100
  }
}

function Get-RtrDeleteReason {
  param([Parameter(Mandatory)] [int] $Code)
  if ($Code -eq [Acf.WorktreeCleanup.Native]::ObservedEntryChanged -or $Code -in @(2, 3)) { return "inventory_changed" }
  if ($Code -eq 32) { return "entry_in_use" }
  if ($Code -eq 5) { return "entry_access_denied" }
  return "delete_failed"
}

function Get-RtrParentObservation {
  # The root's parent as it is now: its identity and its final physical path, both read without
  # following it. A separate function so tests can present a changed or unreadable parent.
  param([Parameter(Mandatory)] [psobject] $RootState)
  $meta = [Acf.WorktreeCleanup.Native]::GetEntryMetadata($RootState.Parent)
  return [pscustomobject]@{ VolumeSerial = $meta.VolumeSerial; FileId = $meta.FileId; Physical = (Get-CleanupPhysicalPath $RootState.Parent) }
}

function Test-RtrRootAbsentAtParent {
  # True only when the root's name is absent from the parent it was checked in: the parent's
  # identity and final path are the checked ones before and after the absence lookup. Anything
  # unprovable is false, which the caller reports as review.
  param([Parameter(Mandatory)] [psobject] $RootState)

  $expectedPhysical = $RootState.ParentPhysical
  try {
    $before = Get-RtrParentObservation $RootState
    $gone = -not (Test-RtrEntryPresent $RootState.Path)
    $after = Get-RtrParentObservation $RootState
  } catch {
    return $false
  }
  foreach ($observation in @($before, $after)) {
    if (-not [string]::Equals($observation.VolumeSerial, $RootState.ParentMeta.VolumeSerial, [StringComparison]::Ordinal) -or
        -not [string]::Equals($observation.FileId, $RootState.ParentMeta.FileId, [StringComparison]::Ordinal) -or
        -not [string]::Equals($observation.Physical, $expectedPhysical, [StringComparison]::Ordinal)) {
      return $false
    }
  }
  return $gone
}

# ---------------------------------------------------------------------------- the command

function Invoke-RtrInternal {
  <# Internal seam: production passes no PoolRootFile (the installation's fixed location) and
     no hooks. Tests pass a fixture pool-root file, and hooks that run once before deletion
     (BeforeDeleteHook) and before each deletion (EachDeleteHook, given the index and entry). #>
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Root,
    [Parameter(Mandatory)] [ValidateSet("Survey", "Remove")] [string] $Mode,
    [AllowNull()] [string] $ExpectedInventory,
    [AllowNull()] [string] $Authority,
    [AllowNull()] [string] $Kept,
    [AllowNull()] [string] $PoolRootFile,
    [AllowNull()] [scriptblock] $BeforeDeleteHook,
    [AllowNull()] [scriptblock] $EachDeleteHook
  )

  $startedAt = Get-RtrTimestamp
  $script:RtrRefusalDetails = $null
  $script:RtrDeletionStarted = $false
  $rootText = $Root
  $deleted = [ordered]@{ entries = 0; files = 0; directories = 0; links = 0; bytes = 0 }
  $extra = [ordered]@{}
  try {
    Assert-CleanupSupportedPlatform
    if (-not $script:CleanupIsWindows) {
      Throw-RtrRefusal "platform_unsupported" "Linux removal is held in v1: this program runs on Windows only."
    }
    Assert-RtrPlatformLayer
    if ($Mode -eq "Remove") {
      if ([string]::IsNullOrEmpty($ExpectedInventory) -or $ExpectedInventory -cnotmatch '\A[0-9a-f]{64}\z') {
        Throw-RtrRefusal "invalid_parameter" "-ExpectedInventory must be the 64-character lowercase digest a survey of this root returned."
      }
      foreach ($pair in @(@("-Authority", $Authority), @("-Kept", $Kept))) {
        if ([string]::IsNullOrWhiteSpace($pair[1]) -or $pair[1].Length -gt $script:RtrTextLimit) {
          Throw-RtrRefusal "invalid_parameter" "$($pair[0]) must be non-blank text of at most $($script:RtrTextLimit) characters."
        }
      }
      $extra["authority"] = $Authority
      $extra["kept"] = $Kept
    }

    $rootState = Get-RtrRootState $Root
    $rootText = $rootState.Path
    $layout = Get-RtrLayout $PoolRootFile
    Assert-RtrRootClearOfInstallation $rootState $layout
    $repository = Get-RtrRepositoryContext $rootState $layout

    # The top marker, read before anything else in the tree: a credentials marker stops here.
    $state = [pscustomobject]@{ ControlHashes = [Collections.Generic.Dictionary[string, string]]::new($script:CleanupComparer) }
    $top = Get-RtrTopMarker $rootState $layout $state
    $extra["marker"] = if ($null -eq $top) { $null } else { $top.Summary }

    $inventory = Get-RtrInventory $rootState
    if ($null -ne $top) {
      $observedMarker = if ($inventory.ByRel.ContainsKey($top.Entry.Rel)) { $inventory.ByRel[$top.Entry.Rel] } else { $null }
      if ($null -eq $observedMarker -or $observedMarker.Meta.FileId -cne $top.Entry.Meta.FileId -or
          [long] $observedMarker.Meta.WriteTime -ne [long] $top.Entry.Meta.WriteTime) {
        Throw-RtrRefusal "inventory_changed" "The top marker changed while the tree was examined."
      }
    }
    Assert-RtrNoNestedMarker $inventory
    $repositories = Assert-RtrNestedGit $inventory $rootState $state $layout
    $digest = Get-RtrInventoryDigest $rootState $inventory $state

    $counts = [ordered]@{ entries = $inventory.Entries.Count; files = 0; directories = 0; links = 0; other = 0; bytes = 0 }
    foreach ($entry in $inventory.Entries) {
      switch ($entry.Kind) {
        "file" { $counts.files++; $counts.bytes += [long] $entry.Meta.Size }
        "directory" { $counts.directories++ }
        "link" { $counts.links++ }
        default { $counts.other++ }
      }
    }
    $topLevel = @($inventory.Entries | Where-Object { $_.Depth -eq 1 } | ForEach-Object { $_.Rel } | Sort-Object -CaseSensitive)
    $linkList = @($inventory.Entries | Where-Object { $_.Kind -eq "link" } | Sort-Object Rel -CaseSensitive | Select-Object -First $script:RtrListLimit |
      ForEach-Object { [ordered]@{ path = $_.Rel; kind = $_.LinkKind; target = $_.LinkTarget } })
    $extra["inventory"] = [ordered]@{
      format = $script:RtrInventoryFormat
      digest = $digest
      entries = $counts.entries
      files = $counts.files
      directories = $counts.directories
      links = $counts.links
      other = $counts.other
      bytes = $counts.bytes
    }
    $extra["top_level"] = [object[]] @($topLevel | Select-Object -First $script:RtrListLimit)
    $extra["top_level_count"] = $topLevel.Count
    $extra["links"] = [object[]] $linkList
    $extra["repositories"] = [object[]] @($repositories | Select-Object -First $script:RtrListLimit)
    $extra["repositories_count"] = @($repositories).Count
    $extra["enclosing_repositories"] = $repository.Enclosing

    if ($Mode -eq "Remove" -and -not [string]::Equals($digest, $ExpectedInventory, [StringComparison]::Ordinal)) {
      Throw-RtrRefusal "inventory_changed" "The tree no longer matches the survey whose digest was given (now $digest). Survey again and review what changed before removing."
    }

    $extra["liveness"] = Assert-RtrWindowsSweep $inventory
    if ($null -ne $top) { Assert-RtrTopMarkerUnchanged $top $state }

    if ($Mode -eq "Survey") {
      return New-RtrResult -Outcome "surveyed" -Root $rootText -Message "Survey complete; nothing was changed. No check refused. This establishes neither disposal authority nor that the root stays unused; removal takes -ExpectedInventory with this digest, -Authority naming the record that authorizes disposal, and -Kept." -Extra $extra -StartedAt $startedAt
    }

    $order = Get-RtrDeletionOrder $inventory
    if ($null -ne $BeforeDeleteHook) { & $BeforeDeleteHook }
    if ($null -ne $top) { Assert-RtrTopMarkerUnchanged $top $state }
    [Console]::Error.WriteLine("remove-test-root: deleting $($order.Count) entries under $($rootState.Path) (inventory $digest); an interrupted run leaves a partial tree for review.")
    [Console]::Error.Flush()
    for ($index = 0; $index -lt $order.Count; $index++) {
      $entry = $order[$index]
      if ($null -ne $EachDeleteHook) { & $EachDeleteHook $index $entry }
      $script:RtrDeletionStarted = $true
      $code = Invoke-RtrDeleteEntry $entry $rootState
      if ($code -ne 0) {
        $reason = Get-RtrDeleteReason $code
        $extra["deleted"] = $deleted
        $extra["failed_entry"] = $entry.Rel
        $detail = "{0} at {1}" -f @((Format-CleanupNativeCode $code), $entry.Path)
        if ($code -eq [Acf.WorktreeCleanup.Native]::ObservedEntryChanged) { $detail = "the entry no longer matches the survey at $($entry.Path)" }
        if ($deleted.entries -eq 0) {
          return New-RtrResult -Outcome "refused" -Root $rootText -Reason $reason -Message "Nothing was deleted: the first deletion stopped ($detail)." -Details @($entry.Rel) -Extra $extra -StartedAt $startedAt
        }
        return New-RtrResult -Outcome "review" -Root $rootText -Reason $reason -Message "Deletion stopped after $($deleted.entries) of $($order.Count) entries ($detail). The rest of the tree remains; it carries no retry authority. Resolve the cause, then survey and remove again." -Details @($entry.Rel) -Extra $extra -StartedAt $startedAt
      }
      $deleted.entries++
      switch ($entry.Kind) {
        "file" { $deleted.files++; $deleted.bytes += [long] $entry.Meta.Size }
        "directory" { $deleted.directories++ }
        "link" { $deleted.links++ }
        default { $deleted.files++ }
      }
    }
    $extra["deleted"] = $deleted

    if (-not (Test-RtrRootAbsentAtParent $rootState)) {
      return New-RtrResult -Outcome "review" -Root $rootText -Reason "absence_unconfirmed" -Message "Every planned deletion reported success, but the root's absence from its original parent could not be confirmed." -Extra $extra -StartedAt $startedAt
    }
    return New-RtrResult -Outcome "removed" -Root $rootText -Message "Removed $($deleted.entries) entries ($($deleted.bytes) bytes in $($deleted.files) files); junctions were removed by name." -Extra $extra -StartedAt $startedAt
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $outcome = if ($script:RtrDeletionStarted) { "review" } else { "refused" }
    return New-RtrResult -Outcome $outcome -Root $rootText -Reason $_.Exception.ReasonCode -Message $_.Exception.Message -Details $script:RtrRefusalDetails -Extra $(if ($Mode -eq "Remove") { [ordered]@{ deleted = $deleted } } else { $null }) -StartedAt $startedAt
  } catch {
    $outcome = if ($script:RtrDeletionStarted) { "review" } else { "error" }
    return New-RtrResult -Outcome $outcome -Root $rootText -Reason $(if ($script:RtrDeletionStarted) { "delete_failed" } else { "internal_error" }) -Message ("The program could not complete: " + (Limit-CleanupMessage $_.Exception.Message)) -Extra $(if ($Mode -eq "Remove") { [ordered]@{ deleted = $deleted } } else { $null }) -StartedAt $startedAt
  }
}

function Invoke-RtrReport {
  # Writes the result and returns the exit code. A result that could not be written exits 40
  # whatever the outcome, so a missing receipt is never read as success.
  param([Parameter(Mandatory)] [Collections.IDictionary] $Result)
  try {
    Write-RtrResult $Result
  } catch {
    try { [Console]::Error.WriteLine("remove-test-root: the result could not be written; the outcome is unknown: survey the root again.") } catch { }
    return 40
  }
  return [int] $Result["exit_code"]
}

if (-not $rtrWasDotSourced) {
  $rtrResult = $null
  try {
    $rtrResult = Invoke-RtrInternal -Root $rtrSubmittedRoot -Mode $rtrSubmittedMode -ExpectedInventory $rtrSubmittedInventory -Authority $rtrSubmittedAuthority -Kept $rtrSubmittedKept
  } catch {
    $rtrResult = [ordered]@{ outcome = "error"; root = $rtrSubmittedRoot; reason = "internal_error"; message = (Limit-CleanupMessage $_.Exception.Message); exit_code = 40 }
  }
  exit (Invoke-RtrReport $rtrResult)
}
