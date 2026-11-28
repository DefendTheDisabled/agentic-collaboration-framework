#requires -Version 7.4

<#
.SYNOPSIS
Destroys one submitted root-level directory link entry without reading or following
the link's target.

.NOTES
This command has no discovery, force, recursion, queue, or
target-resolution surface.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory)]
  [string] $WorktreePath,

  [Parameter(Mandatory)]
  [AllowEmptyString()]
  [string] $LinkName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$rootLinkWasDotSourced = $MyInvocation.InvocationName -eq "."
$rootLinkSubmittedWorktree = $WorktreePath
$rootLinkSubmittedName = $LinkName
$rootLinkCleanupProgram = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "cleanup-worktree.ps1"))
. $rootLinkCleanupProgram

$script:RootLinkMountPointTag = [uint32] 2684354563
$script:RootLinkNameSurrogateBit = [uint32] 536870912

function Throw-RootLinkRefusal {
  param(
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Message
  )

  Throw-CleanupRefusal $ReasonCode ("{0}: {1}" -f @($ReasonCode, $Message))
}

function Assert-RootLinkName {
  param([AllowNull()] [string] $Name)

  $invalid = [string]::IsNullOrWhiteSpace($Name) -or
    $Name.Length -gt 255 -or
    $Name.IndexOf([char] 0) -ge 0 -or
    $Name.IndexOfAny([char[]] '<>:"/\|?*') -ge 0 -or
    $Name -eq "." -or $Name -eq ".." -or
    $Name.EndsWith(" ", [StringComparison]::Ordinal) -or
    $Name.EndsWith(".", [StringComparison]::Ordinal) -or
    [IO.Path]::IsPathRooted($Name)

  if (-not $invalid) {
    foreach ($character in $Name.ToCharArray()) {
      if ([int] $character -lt 32) {
        $invalid = $true
        break
      }
    }
  }
  if (-not $invalid -and $Name -match '^(?i:(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$))') {
    $invalid = $true
  }
  if ($invalid) {
    Throw-RootLinkRefusal "root_link_name_invalid" "LinkName must be one valid Windows filename component no longer than 255 UTF-16 code units."
  }
  if ([string]::Equals($Name, ".git", [StringComparison]::OrdinalIgnoreCase)) {
    Throw-RootLinkRefusal "root_link_name_git_control" "The linked worktree's .git control entry can never be submitted."
  }
}

function Get-RootLinkWorktreePath {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $SubmittedPath
  )

  try {
    $canonical = Get-CanonicalCleanupPath $SubmittedPath -RequireAbsolute
  } catch {
    Throw-RootLinkRefusal "root_link_worktree_outside_pool" "The worktree path is not a canonical strict descendant of the configured pool."
  }
  if (-not (Test-CleanupPathWithin $canonical $Layout.PoolRoot)) {
    Throw-RootLinkRefusal "root_link_worktree_outside_pool" "The worktree path is not a strict descendant of the configured pool."
  }

  try {
    if (-not (Test-CleanupPathExists $canonical)) {
      Throw-RootLinkRefusal "root_link_worktree_not_ordinary" "The worktree root is absent."
    }
    $information = [Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($canonical)
    if (($information.Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -or
        ($information.Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-RootLinkRefusal "root_link_worktree_not_ordinary" "The worktree root is not an ordinary non-reparse directory."
    }
    Assert-CleanupCaseInsensitiveDirectory $canonical
  } catch [Acf.WorktreeCleanup.RefusalException] {
    if ($_.Exception.ReasonCode -eq "root_link_worktree_not_ordinary") { throw }
    Throw-RootLinkRefusal "root_link_worktree_not_ordinary" "The worktree root could not be proved ordinary and $(if ($script:CleanupIsWindows) { 'case-insensitive' } else { 'case-sensitive' })."
  } catch {
    Throw-RootLinkRefusal "root_link_worktree_not_ordinary" "The worktree root could not be proved ordinary and $(if ($script:CleanupIsWindows) { 'case-insensitive' } else { 'case-sensitive' })."
  }
  return $canonical
}

function Get-RootLinkRegisteredCheckout {
  # Cleanup's exact-checkout gate without its removal-only conditions: one live registration
  # of a linked (not primary) top-level checkout, physically beneath the pool, whose admin
  # directory's gitdir file names it (so the index read is this checkout's) and, on Linux,
  # not itself a mount.
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $Worktree
  )

  try {
    return Get-CleanupCheckoutState -Layout $Layout -SubmittedPath $Worktree -ExpectedObjectId $null
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-RootLinkRefusal "root_link_worktree_not_registered" ("The worktree is not an exact registered linked checkout beneath the pool ({0}): {1}" -f @($_.Exception.ReasonCode, $_.Exception.Message))
  }
}

function Get-RootLinkEntryPath {
  param(
    [Parameter(Mandatory)] [string] $Worktree,
    [Parameter(Mandatory)] [string] $Name
  )

  $entry = Get-CanonicalCleanupPath (Join-Path $Worktree $Name) -RequireAbsolute
  if (-not (Test-CleanupPathExists $entry)) {
    Throw-RootLinkRefusal "root_link_absent" "The named root-level entry is absent; this invocation removed nothing."
  }

  try {
    $observed = Get-CanonicalCleanupPath ([Acf.WorktreeCleanup.Native]::GetFinalDosPath($entry)) -RequireAbsolute
  } catch [ComponentModel.Win32Exception] {
    if ($_.Exception.NativeErrorCode -in @(2, 3)) {
      Throw-RootLinkRefusal "root_link_absent" "The named root-level entry became absent before unlink."
    }
    throw
  }
  Assert-RootLinkDosCoordinate $entry $observed
  return $entry
}

function Assert-RootLinkDosCoordinate {
  param(
    [Parameter(Mandatory)] [string] $Submitted,
    [Parameter(Mandatory)] [string] $Observed
  )

  if (-not (Test-CleanupDosCoordinateEqual $Submitted $Observed)) {
    Throw-RootLinkRefusal "root_link_dos_alias" "The named root-level entry does not match its no-follow DOS coordinate."
  }
}

function Assert-RootLinkType {
  param([Parameter(Mandatory)] [psobject] $Information)

  if (-not $script:CleanupIsWindows) {
    # Linux: the entry must itself be a symbolic link (lstat). Whether it points at a
    # directory is a property of its target, which this command never resolves, so a
    # link to a file or a dangling link is unlinked the same way.
    if (($Information.Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -eq 0 -or
        -not $Information.NameSurrogate -or
        [uint32] $Information.Tag -ne [Acf.WorktreeCleanup.Native]::LinuxSymlinkTag) {
      Throw-RootLinkRefusal "root_link_not_reparse" "The named entry is not a symbolic link."
    }
    if (([uint32] $Information.Attributes -band [uint32] [IO.FileAttributes]::ReadOnly) -ne 0) {
      Throw-RootLinkRefusal "root_link_read_only" "The link is immutable or append-only; the command will not clear the flag."
    }
    return
  }
  if (($Information.Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) {
    Throw-RootLinkRefusal "root_link_not_directory" "The named entry is not a directory link."
  }
  if (($Information.Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -eq 0) {
    Throw-RootLinkRefusal "root_link_not_reparse" "The named entry is an ordinary directory, not a link."
  }
  if (-not $Information.NameSurrogate -or
      ([uint32] $Information.Tag -band $script:RootLinkNameSurrogateBit) -eq 0) {
    Throw-RootLinkRefusal "root_link_not_name_surrogate" "The directory reparse point is not a name surrogate."
  }
  if ([uint32] $Information.Tag -ne $script:RootLinkMountPointTag) {
    Throw-RootLinkRefusal "root_link_unsupported_tag" "The directory link's reparse tag is not in the accepted allowlist."
  }
  if (([uint32] $Information.Attributes -band [uint32] [IO.FileAttributes]::ReadOnly) -ne 0) {
    Throw-RootLinkRefusal "root_link_read_only" "The directory link is ReadOnly; the command will not clear the attribute."
  }
}

function Assert-RootLinkUntracked {
  param(
    [Parameter(Mandatory)] [string] $Worktree,
    [Parameter(Mandatory)] [string] $Name
  )

  try {
    $index = Invoke-CleanupGit -Arguments @("--literal-pathspecs", "-C", $Worktree, "ls-files", "-z", "--", $Name) -ReadOnly
  } catch {
    Throw-RootLinkRefusal "root_link_index_unavailable" "The Git index could not classify the named entry."
  }
  if ($index.ExitCode -ne 0) {
    Throw-RootLinkRefusal "root_link_index_unavailable" "The path is not a classifiable Git worktree or its index is unavailable."
  }
  if ($index.Stdout.Length -ne 0) {
    Throw-RootLinkRefusal "root_link_tracked_descendant" "The Git index contains a tracked path at or beneath the named entry."
  }
}

function Test-RootLinkAbsentNoFollow {
  param([Parameter(Mandatory)] [string] $Path)

  try {
    [void] [Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($Path)
    return $false
  } catch [ComponentModel.Win32Exception] {
    if ($_.Exception.NativeErrorCode -in @(2, 3)) { return $true }
    throw
  }
}

function New-RootLinkResult {
  param(
    [Parameter(Mandatory)] [ValidateSet("removed", "refused", "review", "busy", "error")] [string] $Outcome,
    [AllowNull()] [string] $Worktree,
    [Parameter(Mandatory)] [string] $Message,
    [Parameter(Mandatory)] [ValidateSet(0, 20, 30, 40)] [int] $ExitCode
  )

  try {
    return New-CleanupResult $Outcome $Worktree $null $Message $ExitCode $null
  } catch {
    return [pscustomobject]@{
      PSTypeName = "Acf.WorktreeCleanup.Result"
      Outcome = "error"
      WorktreePath = if ([string]::IsNullOrEmpty($Worktree)) { $null } else { $Worktree }
      RequestId = $null
      Message = "The command could not construct its terminal result."
      ExitCode = 40
      Counts = $null
    }
  }
}

function Invoke-RootLinkDeleteAndSettle {
  param(
    [Parameter(Mandatory)] [string] $Worktree,
    [Parameter(Mandatory)] [string] $Entry,
    [AllowNull()] [scriptblock] $DeleteTestHook,
    [AllowNull()] [scriptblock] $AbsenceObservationTestHook,
    [AllowNull()] [psobject] $EntryIdentity,
    [AllowNull()] [psobject] $MountId
  )

  $deleteCode = $null
  $deleteException = $null
  try {
    # A Windows junction is a directory object (RemoveDirectoryW). A Linux symbolic link is a
    # non-directory name, unlinked (without AT_REMOVEDIR) through the parent descriptor that
    # first re-proves it is the observed link on the checkout's mount.
    $deleteCode = if ($null -ne $DeleteTestHook) {
      [int] (& $DeleteTestHook $Entry)
    } elseif ($script:CleanupIsWindows) {
      [Acf.WorktreeCleanup.Native]::DeleteExact($Entry, $true)
    } else {
      [Acf.WorktreeCleanup.Native]::UnlinkObservedSymlink($Entry, [string] $EntryIdentity.FileId, [uint64] $MountId)
    }
  } catch {
    $deleteException = $_.Exception
  }

  $absenceObserved = $false
  $absent = $false
  try {
    $absent = if ($null -eq $AbsenceObservationTestHook) {
      Test-RootLinkAbsentNoFollow $Entry
    } else {
      [bool] (& $AbsenceObservationTestHook $Entry)
    }
    $absenceObserved = $true
  } catch {
    $absenceObserved = $false
  }

  if (-not $absenceObserved) {
    return New-RootLinkResult "review" $Worktree "root_link_absence_unproved: The unlink outcome could not be confirmed by a no-follow absence observation." 20
  }
  if ($absent) {
    if ($null -eq $deleteException -and [int] $deleteCode -eq 0) {
      return New-RootLinkResult "removed" $Worktree "The named root-level link entry was unlinked and proved absent." 0
    }
    return New-RootLinkResult "review" $Worktree "root_link_absence_unproved: The entry is absent despite a non-success native unlink outcome." 20
  }
  if ($null -ne $deleteException) {
    return New-RootLinkResult "error" $Worktree "root_link_unlink_failed: The native unlink call failed before reporting an outcome." 40
  }
  if ([int] $deleteCode -eq 0) {
    return New-RootLinkResult "review" $Worktree "root_link_absence_unproved: The native unlink reported success, but the entry remains observable." 20
  }
  if ($script:CleanupIsWindows -and [int] $deleteCode -in @(5, 32)) {
    return New-RootLinkResult "refused" $Worktree ("root_link_unlink_blocked: The native unlink was blocked by Win32 {0}; the entry remains present." -f [int] $deleteCode) 20
  }
  if (-not $script:CleanupIsWindows -and [int] $deleteCode -eq [Acf.WorktreeCleanup.Native]::LinuxEntryChanged) {
    return New-RootLinkResult "refused" $Worktree "root_link_changed: Before unlink, the name was no longer the observed symbolic link on the checkout's mount; nothing was unlinked." 20
  }
  if (-not $script:CleanupIsWindows -and [int] $deleteCode -in @(
      ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 1),
      ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 13),
      ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 16),
      ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 30))) {
    return New-RootLinkResult "refused" $Worktree ("root_link_unlink_blocked: The native unlink was blocked by {0}; the entry remains present." -f (Format-CleanupNativeCode ([int] $deleteCode))) 20
  }
  $failedCode = if ($script:CleanupIsWindows) { "Win32 {0}" -f [int] $deleteCode } else { Format-CleanupNativeCode ([int] $deleteCode) }
  return New-RootLinkResult "error" $Worktree ("root_link_unlink_failed: The native unlink failed with {0}; the entry remains present." -f $failedCode) 40
}

function Invoke-RootLinkInternal {
  <# Internal test seam. Public invocation exposes only WorktreePath and LinkName. #>
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $WorktreePath,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $LinkName,
    [AllowNull()] [scriptblock] $DeleteTestHook,
    [AllowNull()] [scriptblock] $AbsenceObservationTestHook,
    [AllowNull()] [scriptblock] $LockDisposeTestHook,
    [AllowNull()] [scriptblock] $ResultWriteTestHook
  )

  $result = $null
  $lock = $null
  try {
    Initialize-CleanupLayout $Layout
    $lock = Open-CleanupLock $Layout
    if (-not $lock.Acquired) {
      $result = New-RootLinkResult "busy" $WorktreePath "Another cleanup or root-link invocation holds the exclusive lock." 30
    } else {
      try {
        Assert-RootLinkName $LinkName
        $worktree = Get-RootLinkWorktreePath $Layout $WorktreePath
        $entry = Get-RootLinkEntryPath $worktree $LinkName
        try {
          $information = [Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($entry)
        } catch [ComponentModel.Win32Exception] {
          if ($_.Exception.NativeErrorCode -in @(2, 3)) {
            Throw-RootLinkRefusal "root_link_absent" "The named root-level entry became absent before its type could be proved."
          }
          throw
        }
        Assert-RootLinkType $information
        $entryIdentity = Get-CleanupIdentity $entry
        Assert-RootLinkUntracked $worktree $LinkName
        $checkout = Get-RootLinkRegisteredCheckout $Layout $worktree
        try {
          $current = [Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($entry)
          $currentIdentity = Get-CleanupIdentity $entry
        } catch [ComponentModel.Win32Exception] {
          if ((Get-CleanupNativeErrorCode $_.Exception) -in @(2, 3)) {
            Throw-RootLinkRefusal "root_link_absent" "The named root-level entry became absent while the checkout was proved."
          }
          throw
        }
        Assert-RootLinkType $current
        if (-not (Test-CleanupIdentityEqual $currentIdentity $entryIdentity)) {
          Throw-RootLinkRefusal "root_link_changed" "The named entry changed while the checkout was proved; nothing was unlinked."
        }
        Assert-CleanupMountBoundary $entry $checkout
        $result = Invoke-RootLinkDeleteAndSettle $worktree $entry $DeleteTestHook $AbsenceObservationTestHook $entryIdentity $checkout.MountId
      } catch [Acf.WorktreeCleanup.RefusalException] {
        $result = New-RootLinkResult "refused" $WorktreePath $_.Exception.Message 20
      } catch {
        $result = New-RootLinkResult "error" $WorktreePath ("The root-link command failed before unlink classification completed: " + (Limit-CleanupMessage $_.Exception.Message)) 40
      } finally {
        try {
          if ($null -eq $LockDisposeTestHook) {
            $lock.Stream.Dispose()
          } else {
            [void] (& $LockDisposeTestHook $lock.Stream $result)
          }
        } catch {
          # Lock disposal is process-terminal; the OS releases the handle at exit.
          # It must never discard an established result.
        }
      }
    }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $result = New-RootLinkResult "refused" $WorktreePath $_.Exception.Message 20
  } catch {
    $result = New-RootLinkResult "error" $WorktreePath ("The root-link command failed before unlink classification completed: " + (Limit-CleanupMessage $_.Exception.Message)) 40
  }

  if ($null -eq $result) {
    $result = New-RootLinkResult "error" $WorktreePath "No terminal result was established." 40
  }
  try {
    if ($null -eq $ResultWriteTestHook) {
      Write-CleanupResult $result
    } else {
      [void] (& $ResultWriteTestHook $result)
    }
  } catch {
    # Result output is process-terminal and cannot replace the established exit code.
  }
  return $result
}

if (-not $rootLinkWasDotSourced) {
  try {
    $rootLinkResult = Invoke-RootLinkInternal -Layout (Get-ProductionCleanupLayout) `
      -WorktreePath $rootLinkSubmittedWorktree -LinkName $rootLinkSubmittedName
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $rootLinkResult = New-RootLinkResult "refused" $rootLinkSubmittedWorktree $_.Exception.Message 20
    try { Write-CleanupResult $rootLinkResult } catch { }
  } catch {
    $rootLinkResult = New-RootLinkResult "error" $rootLinkSubmittedWorktree ("The root-link command could not initialize: " + (Limit-CleanupMessage $_.Exception.Message)) 40
    try { Write-CleanupResult $rootLinkResult } catch { }
  }
  exit $rootLinkResult.ExitCode
}
