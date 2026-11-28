#requires -Version 7.4

<#
Read-only holder reporter for the worktree cleanup command.
This reporter is read-only. It reports holder candidates and never ends,
suspends, or signals a process.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory)] [string] $WorktreePath,
  [string] $Path,
  [Parameter(Mandatory)] [string] $WorkspaceRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:HolderUtf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $script:HolderUtf8
$OutputEncoding = $script:HolderUtf8
$script:HolderOnLinux = [bool] $IsLinux
$script:HolderComparison = if ($script:HolderOnLinux) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
$script:HolderSeparator = if ($script:HolderOnLinux) { '/' } else { '\' }
$script:HolderMessageLimit = 500

function Get-BoundedHolderText {
  param([AllowNull()] [string] $Text)

  $value = if ($null -eq $Text) { '' } else { $Text }
  $value = [Text.RegularExpressions.Regex]::Replace($value, '[\x00-\x1F\x7F]+', ' ')
  if ($value.Length -gt $script:HolderMessageLimit) {
    $value = $value.Substring(0, $script:HolderMessageLimit)
  }
  return $value
}

function Write-HolderUtf8Line {
  param(
    [Parameter(Mandatory)] [ValidateSet('stdout', 'stderr')] [string] $Stream,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Text
  )

  $bytes = $script:HolderUtf8.GetBytes($Text + "`n")
  $target = if ($Stream -eq 'stdout') {
    [Console]::OpenStandardOutput()
  } else {
    [Console]::OpenStandardError()
  }
  $target.Write($bytes, 0, $bytes.Length)
  $target.Flush()
}

function Complete-HolderInvocation {
  param(
    [Parameter(Mandatory)] [int] $ExitCode,
    [Parameter(Mandatory)] [object] $Result,
    [Parameter(Mandatory)] [string] $Summary
  )

  $json = $Result | ConvertTo-Json -Depth 9 -Compress
  Write-HolderUtf8Line -Stream stdout -Text $json
  Write-HolderUtf8Line -Stream stderr -Text (Get-BoundedHolderText $Summary)
  exit $ExitCode
}

function Stop-HolderRefusal {
  param(
    [Parameter(Mandatory)]
    [ValidateSet(
      'host_not_x64',
      'path_not_absolute',
      'path_not_found',
      'path_not_directory',
      'path_is_directory',
      'path_not_under_worktree',
      'worktree_not_under_workspace_root',
      'path_form_unsupported'
    )]
    [string] $Kind,
    [Parameter(Mandatory)] [string] $Message
  )

  $bounded = Get-BoundedHolderText $Message
  $result = [ordered]@{
    result = 'refused'
    refusal = [ordered]@{
      kind = $Kind
      message = $bounded
    }
  }
  Complete-HolderInvocation -ExitCode 20 -Result $result -Summary "find-worktree-holders: refused: ${Kind}: $bounded"
}

function New-HolderInspection {
  param(
    [Parameter(Mandatory)] [int] $ModulesAttempted,
    [Parameter(Mandatory)] [int] $ModulesComplete,
    [Parameter(Mandatory)] [int] $ModulesInaccessible,
    [Parameter(Mandatory)] [ValidateSet('not_requested', 'complete', 'incomplete', 'failed')] [string] $HandlesState,
    [AllowNull()] [object] $HandlesScope
  )

  return [ordered]@{
    modules = [ordered]@{
      attempted = $ModulesAttempted
      complete = $ModulesComplete
      inaccessible = $ModulesInaccessible
    }
    handles = [ordered]@{
      state = $HandlesState
      scope = $HandlesScope
    }
  }
}

function New-HolderErrorResult {
  param(
    [Parameter(Mandatory)]
    [ValidateSet('restart_manager_failed', 'initialization_failed', 'internal_error')]
    [string] $Kind,
    [Parameter(Mandatory)] [string] $Message,
    [AllowNull()] [object] $NativeCode,
    [Parameter(Mandatory)] [object] $Inspection
  )

  return [ordered]@{
    result = 'error'
    inspection = $Inspection
    error = [ordered]@{
      kind = $Kind
      message = Get-BoundedHolderText $Message
      native_code = if ($null -eq $NativeCode) { $null } else { [int]$NativeCode }
    }
  }
}

function Resolve-HolderSubmittedPath {
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Value,
    [Parameter(Mandatory)] [string] $ParameterName
  )

  if ([string]::IsNullOrWhiteSpace($Value) -or $Value.IndexOf([char]0) -ge 0) {
    Stop-HolderRefusal -Kind 'path_form_unsupported' -Message "$ParameterName must not be empty and must not contain NUL."
  }

  if ($script:HolderOnLinux) {
    if (-not $Value.StartsWith('/', [StringComparison]::Ordinal)) {
      Stop-HolderRefusal -Kind 'path_not_absolute' -Message "$ParameterName must be an absolute Linux path."
    }
    $linuxFull = [IO.Path]::GetFullPath($Value)
    if ($linuxFull.Length -gt 1) { $linuxFull = $linuxFull.TrimEnd('/') }
    return $linuxFull
  }

  $candidate = $Value.Replace('/', '\')
  if ($candidate.StartsWith('\\', [StringComparison]::Ordinal) -or
      $candidate.StartsWith('\\?\', [StringComparison]::Ordinal) -or
      $candidate.StartsWith('\\.\', [StringComparison]::Ordinal) -or
      $candidate.StartsWith('\??\', [StringComparison]::Ordinal)) {
    Stop-HolderRefusal -Kind 'path_form_unsupported' -Message "$ParameterName must use ordinary local DOS-drive syntax; UNC, device, and extended-length forms are refused."
  }
  if (-not [IO.Path]::IsPathFullyQualified($candidate)) {
    Stop-HolderRefusal -Kind 'path_not_absolute' -Message "$ParameterName must be absolute."
  }

  try {
    $full = [IO.Path]::GetFullPath($candidate)
  } catch {
    Stop-HolderRefusal -Kind 'path_form_unsupported' -Message "$ParameterName is not a valid ordinary local path."
  }
  if ($full -notmatch '^[A-Za-z]:\\') {
    Stop-HolderRefusal -Kind 'path_form_unsupported' -Message "$ParameterName must use ordinary local DOS-drive syntax."
  }
  if ($full.Length -gt 3 -and ($full.EndsWith('\') -or $full.EndsWith('/'))) {
    $full = $full.Substring(0, $full.Length - 1)
  }
  return $full
}

function Get-HolderObservedComparisonPath {
  param([Parameter(Mandatory)] [string] $Value)

  if ($script:HolderOnLinux) {
    $linuxFull = [IO.Path]::GetFullPath($Value)
    if ($linuxFull.Length -gt 1) { $linuxFull = $linuxFull.TrimEnd('/') }
    return $linuxFull
  }
  $full = [IO.Path]::GetFullPath($Value.Replace('/', '\'))
  if ($full.Length -gt 3 -and ($full.EndsWith('\') -or $full.EndsWith('/'))) {
    $full = $full.Substring(0, $full.Length - 1)
  }
  return $full
}

function Test-HolderPathAtOrBeneath {
  param(
    [Parameter(Mandatory)] [string] $Candidate,
    [Parameter(Mandatory)] [string] $Boundary
  )

  if ([string]::Equals($Candidate, $Boundary, $script:HolderComparison)) {
    return $true
  }
  $prefix = if ($Boundary.EndsWith($script:HolderSeparator)) { $Boundary } else { $Boundary + $script:HolderSeparator }
  return $Candidate.StartsWith($prefix, $script:HolderComparison)
}

function ConvertTo-HolderCreationTime {
  param([Parameter(Mandatory)] [DateTime] $StartTime)

  $fileTime = [int64]$StartTime.ToFileTimeUtc()
  $bytes = [BitConverter]::GetBytes($fileTime)
  return [ordered]@{
    low = [BitConverter]::ToUInt32($bytes, 0)
    high = [BitConverter]::ToUInt32($bytes, 4)
  }
}

function Get-HolderIdentityKey {
  param(
    [Parameter(Mandatory)] [int] $ProcessId,
    [Parameter(Mandatory)] [uint32] $Low,
    [Parameter(Mandatory)] [uint32] $High
  )

  return '{0}:{1:X8}:{2:X8}' -f @($ProcessId, $High, $Low)
}

function New-HolderPathMap {
  $comparer = if ($script:HolderOnLinux) { [StringComparer]::Ordinal } else { [StringComparer]::OrdinalIgnoreCase }
  return [Collections.Generic.Dictionary[string, string]]::new($comparer)
}

function Add-HolderPath {
  param(
    [Parameter(Mandatory)] [Collections.Generic.Dictionary[string, string]] $Map,
    [Parameter(Mandatory)] [string] $ComparisonPath,
    [Parameter(Mandatory)] [string] $OutputPath
  )

  if (-not $Map.ContainsKey($ComparisonPath)) {
    $Map.Add($ComparisonPath, $OutputPath)
  }
}

function Get-HolderSortedPaths {
  param([Parameter(Mandatory)] [AllowEmptyCollection()] [Collections.Generic.Dictionary[string, string]] $Map)

  $values = [string[]]@($Map.Values)
  [Array]::Sort($values, [StringComparer]::Ordinal)
  return ,$values
}

function New-HolderProcessRecord {
  param(
    [Parameter(Mandatory)] [int] $ProcessId,
    [Parameter(Mandatory)] [uint32] $CreationLow,
    [Parameter(Mandatory)] [uint32] $CreationHigh,
    [AllowNull()] [string] $Name,
    [bool] $ModuleAttempted = $false
  )

  return [ordered]@{
    pid = $ProcessId
    name = $Name
    creation_low = $CreationLow
    creation_high = $CreationHigh
    module_attempted = $ModuleAttempted
    module_complete = $false
    module_target_paths = New-HolderPathMap
    modules_outside_target = New-HolderPathMap
    handle_paths = New-HolderPathMap
    cwd_paths = New-HolderPathMap
    rm_applications = [Collections.Generic.List[object]]::new()
  }
}

function Get-HolderLinuxLinkTarget {
  # readlink(2) of one /proc magic link. State is 'read' (Target holds it), 'gone' or
  # 'unreadable'. .NET returns a null target rather than throwing when readlink fails, so a
  # null target is classified by the error a second read raises: ENOENT is 'gone' (the
  # descriptor closed, the process exited, or a zombie has no files, cwd or executable left);
  # any other error, such as a denied read, is 'unreadable'.
  param([Parameter(Mandatory)] [string] $LinkPath)

  try {
    $target = [IO.FileInfo]::new($LinkPath).LinkTarget
  } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
    return [pscustomobject]@{ State = 'gone'; Target = $null }
  } catch {
    return [pscustomobject]@{ State = 'unreadable'; Target = $null }
  }
  if ($null -ne $target) {
    return [pscustomobject]@{ State = 'read'; Target = [string]$target }
  }
  try {
    [void][IO.File]::ResolveLinkTarget($LinkPath, $false)
  } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
    return [pscustomobject]@{ State = 'gone'; Target = $null }
  } catch {
  }
  return [pscustomobject]@{ State = 'unreadable'; Target = $null }
}

function Test-HolderLinuxPathMatch {
  # A kernel path that ends in " (deleted)" may name an unlinked file or a file whose name
  # really ends that way, so both readings are compared.
  param(
    [Parameter(Mandatory)] [string] $Observed,
    [Parameter(Mandatory)] [scriptblock] $Predicate
  )

  if (& $Predicate $Observed) { return $true }
  if ($Observed.EndsWith(' (deleted)', [StringComparison]::Ordinal)) {
    return [bool] (& $Predicate $Observed.Substring(0, $Observed.Length - 10))
  }
  return $false
}

function Get-HolderLinuxProcessState {
  # 'same' when the PID still has the start time recorded, 'exited' when it is gone, and
  # 'replaced' when the PID now names another process.
  param(
    [Parameter(Mandatory)] [int] $ProcessId,
    [Parameter(Mandatory)] [object] $Record
  )

  try {
    $process = [Diagnostics.Process]::GetProcessById($ProcessId)
    try {
      $creation = ConvertTo-HolderCreationTime -StartTime $process.get_StartTime()
    } finally {
      $process.Dispose()
    }
  } catch {
    if (-not [IO.Directory]::Exists("/proc/$ProcessId")) { return 'exited' }
    return 'replaced'
  }
  if ([uint32]$creation.low -eq [uint32]$Record.creation_low -and [uint32]$creation.high -eq [uint32]$Record.creation_high) {
    return 'same'
  }
  return 'replaced'
}

function Invoke-HolderLinuxScan {
  # Read-only /proc scan. Descriptors (fd) are 'handle' evidence; cwd and root are 'cwd'
  # evidence; the executable and file-backed mappings (maps) are 'module' evidence.
  # handles.state is 'incomplete' when any live process's descriptors could not be read
  # (normally other users' processes, without root) or a PID changed process mid-scan.
  $handleIncomplete = 0
  foreach ($procEntry in [IO.Directory]::EnumerateDirectories('/proc')) {
    $procName = [IO.Path]::GetFileName($procEntry)
    if ($procName -notmatch '^\d+$') { continue }
    $script:moduleAttempted++
    $record = $null
    try {
      $processId = [int]$procName
      $process = [Diagnostics.Process]::GetProcessById($processId)
      try {
        $processName = [string]$process.get_ProcessName()
        $creationTime = ConvertTo-HolderCreationTime -StartTime $process.get_StartTime()
      } finally {
        $process.Dispose()
      }
      $record = New-HolderProcessRecord `
        -ProcessId $processId `
        -CreationLow ([uint32]$creationTime.low) `
        -CreationHigh ([uint32]$creationTime.high) `
        -Name $processName `
        -ModuleAttempted $true
      $identityKey = Get-HolderIdentityKey -ProcessId $processId -Low $record.creation_low -High $record.creation_high
      $script:processRecords[$identityKey] = $record

      $handlePredicate = if ($script:pathRequested) {
        { param($candidate) [string]::Equals($candidate, $script:normalizedPath, [StringComparison]::Ordinal) }
      } else {
        { param($candidate) Test-HolderPathAtOrBeneath -Candidate $candidate -Boundary $script:normalizedWorktree }
      }
      try {
        foreach ($descriptor in [IO.Directory]::EnumerateFileSystemEntries("/proc/$processId/fd")) {
          $link = Get-HolderLinuxLinkTarget $descriptor
          if ($link.State -ceq 'unreadable') {
            $handleIncomplete++
            continue
          }
          $target = $link.Target
          if ([string]::IsNullOrEmpty($target) -or -not $target.StartsWith('/', [StringComparison]::Ordinal)) { continue }
          if (Test-HolderLinuxPathMatch -Observed $target -Predicate $handlePredicate) {
            Add-HolderPath -Map $record.handle_paths -ComparisonPath $target -OutputPath $target
          }
        }
      } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
        # The process exited during the scan; it holds nothing now.
      } catch {
        $handleIncomplete++
      }
      if (-not $script:pathRequested) {
        foreach ($kind in @('cwd', 'root')) {
          $link = Get-HolderLinuxLinkTarget "/proc/$processId/$kind"
          if ($link.State -ceq 'unreadable') {
            $handleIncomplete++
            continue
          }
          $target = $link.Target
          if (-not [string]::IsNullOrEmpty($target) -and $target.StartsWith('/', [StringComparison]::Ordinal) -and
              (Test-HolderPathAtOrBeneath -Candidate $target -Boundary $script:normalizedWorktree)) {
            Add-HolderPath -Map $record.cwd_paths -ComparisonPath $target -OutputPath $target
          }
        }
      }

      $outsideModules = New-HolderPathMap
      $modulePaths = [Collections.Generic.List[string]]::new()
      $executableLink = Get-HolderLinuxLinkTarget "/proc/$processId/exe"
      if ($executableLink.State -ceq 'unreadable') {
        # Module evidence for this process is then incomplete (counted as inaccessible).
        throw "The executable link of process $processId could not be read."
      }
      $executable = $executableLink.Target
      if (-not [string]::IsNullOrEmpty($executable)) { $modulePaths.Add($executable) }
      foreach ($line in [IO.File]::ReadAllLines("/proc/$processId/maps")) {
        $match = [Text.RegularExpressions.Regex]::Match($line, '^\S+\s+\S+\s+\S+\s+\S+\s+\d+\s+(/.*)$')
        if ($match.Success) { $modulePaths.Add($match.Groups[1].Value) }
      }
      foreach ($moduleOutputPath in $modulePaths) {
        if (-not $moduleOutputPath.StartsWith('/', [StringComparison]::Ordinal)) { continue }
        $moduleComparisonPath = if ($moduleOutputPath.EndsWith(' (deleted)', [StringComparison]::Ordinal)) { $moduleOutputPath.Substring(0, $moduleOutputPath.Length - 10) } else { $moduleOutputPath }
        if (Test-HolderPathAtOrBeneath -Candidate $moduleComparisonPath -Boundary $script:normalizedWorktree) {
          Add-HolderPath -Map $record.module_target_paths -ComparisonPath $moduleComparisonPath -OutputPath $moduleOutputPath
        } elseif (Test-HolderPathAtOrBeneath -Candidate $moduleComparisonPath -Boundary $script:normalizedWorkspaceRoot) {
          Add-HolderPath -Map $outsideModules -ComparisonPath $moduleComparisonPath -OutputPath $moduleOutputPath
        }
      }
      $record.modules_outside_target = $outsideModules
      $record.module_complete = $true
      $script:moduleComplete++
    } catch {
      if ($null -ne $record) {
        $record.modules_outside_target = New-HolderPathMap
      }
      $script:moduleInaccessible++
    }
    if ($null -ne $record) {
      # Evidence is attributed only to the process whose start time was recorded.
      $processState = Get-HolderLinuxProcessState -ProcessId $record.pid -Record $record
      if ($processState -ne 'same') {
        [void] $script:processRecords.Remove((Get-HolderIdentityKey -ProcessId $record.pid -Low $record.creation_low -High $record.creation_high))
        if ($processState -eq 'replaced') { $handleIncomplete++ }
      }
    }
  }
  $script:handleState = if ($handleIncomplete -gt 0) { 'incomplete' } else { 'complete' }
  $script:handleScope = if ($script:pathRequested) { $script:Path } else { $script:WorktreePath }
}

$pathRequested = $PSBoundParameters.ContainsKey('Path')
$normalizedWorktree = $null
$normalizedWorkspaceRoot = $null
$normalizedPath = $null
$processRecords = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
$moduleAttempted = 0
$moduleComplete = 0
$moduleInaccessible = 0
$handleState = if ($pathRequested) { 'failed' } else { 'not_requested' }
$handleScope = if ($pathRequested) { $Path } else { $null }

if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
  Stop-HolderRefusal -Kind 'host_not_x64' -Message 'An x64 PowerShell host is required on x64 Windows.'
}

try {
  if (-not ('Acf.WorktreeHolders.NativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace Acf.WorktreeHolders {
  [StructLayout(LayoutKind.Sequential)]
  public struct FILETIME_U32 {
    public uint Low;
    public uint High;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct RM_UNIQUE_PROCESS {
    public int ProcessId;
    public FILETIME_U32 ProcessStartTime;
  }

  public enum RM_APP_TYPE {
    RmUnknownApp = 0,
    RmMainWindow = 1,
    RmOtherWindow = 2,
    RmService = 3,
    RmExplorer = 4,
    RmConsole = 5,
    RmCritical = 1000
  }

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct RM_PROCESS_INFO {
    public RM_UNIQUE_PROCESS Process;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
    public string AppName;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
    public string ServiceShortName;

    public RM_APP_TYPE ApplicationType;
    public uint AppStatus;
    public uint TSSessionId;

    [MarshalAs(UnmanagedType.Bool)]
    public bool Restartable;
  }

  public static class NativeMethods {
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    public static extern int RmStartSession(
      out uint sessionHandle,
      int sessionFlags,
      string sessionKey);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    public static extern int RmRegisterResources(
      uint sessionHandle,
      uint fileCount,
      string[] fileNames,
      uint applicationCount,
      RM_UNIQUE_PROCESS[] applications,
      uint serviceCount,
      string[] serviceNames);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    public static extern int RmGetList(
      uint sessionHandle,
      out uint processInfoNeeded,
      ref uint processInfoCount,
      [In, Out] RM_PROCESS_INFO[] affectedApplications,
      ref uint rebootReasons);

    [DllImport("rstrtmgr.dll")]
    public static extern int RmEndSession(uint sessionHandle);
  }
}
'@
  }
} catch {
  $message = Get-BoundedHolderText $_.Exception.Message
  $inspection = New-HolderInspection `
    -ModulesAttempted $moduleAttempted `
    -ModulesComplete $moduleComplete `
    -ModulesInaccessible $moduleInaccessible `
    -HandlesState $handleState `
    -HandlesScope $handleScope
  $result = New-HolderErrorResult `
    -Kind 'initialization_failed' `
    -Message $message `
    -NativeCode $null `
    -Inspection $inspection
  Complete-HolderInvocation -ExitCode 40 -Result $result -Summary "find-worktree-holders: error: initialization_failed: $message"
}

function New-HolderRestartManagerException {
  param(
    [Parameter(Mandatory)] [string] $Operation,
    [Parameter(Mandatory)] [int] $ResultCode
  )

  $exception = [InvalidOperationException]::new("$Operation returned $ResultCode.")
  $exception.Data['holder_error_kind'] = 'restart_manager_failed'
  $exception.Data['rm_operation'] = $Operation
  $exception.Data['rm_result'] = $ResultCode
  return $exception
}

function Get-HolderRestartManagerApplications {
  param([Parameter(Mandatory)] [string] $ExactPath)

  $ERROR_MORE_DATA = 234
  $session = [uint32]0
  $sessionStarted = $false
  $rc = [Acf.WorktreeHolders.NativeMethods]::RmStartSession(
    [ref]$session,
    0,
    [Guid]::NewGuid().ToString('N'))
  if ($rc -ne 0) {
    throw (New-HolderRestartManagerException -Operation 'RmStartSession' -ResultCode $rc)
  }
  $sessionStarted = $true

  try {
    $rc = [Acf.WorktreeHolders.NativeMethods]::RmRegisterResources(
      $session,
      1,
      [string[]]@($ExactPath),
      0,
      $null,
      0,
      $null)
    if ($rc -ne 0) {
      throw (New-HolderRestartManagerException -Operation 'RmRegisterResources' -ResultCode $rc)
    }

    $needed = [uint32]0
    $count = [uint32]0
    $rebootReasons = [uint32]0
    $rc = [Acf.WorktreeHolders.NativeMethods]::RmGetList(
      $session,
      [ref]$needed,
      [ref]$count,
      $null,
      [ref]$rebootReasons)
    if ($rc -eq 0) {
      return @()
    }
    if ($rc -ne $ERROR_MORE_DATA) {
      throw (New-HolderRestartManagerException -Operation 'RmGetList' -ResultCode $rc)
    }

    for ($attempt = 0; $attempt -lt 8; $attempt++) {
      $count = $needed
      $applications = [Acf.WorktreeHolders.RM_PROCESS_INFO[]]::new([int]$count)
      $rc = [Acf.WorktreeHolders.NativeMethods]::RmGetList(
        $session,
        [ref]$needed,
        [ref]$count,
        $applications,
        [ref]$rebootReasons)
      if ($rc -eq 0) {
        if ($count -eq 0) {
          return @()
        }
        return @($applications[0..([int]$count - 1)])
      }
      if ($rc -ne $ERROR_MORE_DATA) {
        throw (New-HolderRestartManagerException -Operation 'RmGetList' -ResultCode $rc)
      }
    }
    throw (New-HolderRestartManagerException -Operation 'RmGetList' -ResultCode $ERROR_MORE_DATA)
  } finally {
    if ($sessionStarted) {
      $endResult = [Acf.WorktreeHolders.NativeMethods]::RmEndSession($session)
      if ($endResult -ne 0) {
        throw (New-HolderRestartManagerException -Operation 'RmEndSession' -ResultCode $endResult)
      }
    }
  }
}

try {
  $normalizedWorktree = Resolve-HolderSubmittedPath -Value $WorktreePath -ParameterName '-WorktreePath'
  $normalizedWorkspaceRoot = Resolve-HolderSubmittedPath -Value $WorkspaceRoot -ParameterName '-WorkspaceRoot'

  if (-not [IO.Directory]::Exists($normalizedWorktree)) {
    $kind = if ([IO.File]::Exists($normalizedWorktree)) { 'path_not_directory' } else { 'path_not_found' }
    Stop-HolderRefusal -Kind $kind -Message '-WorktreePath must name an existing directory.'
  }
  if (-not [IO.Directory]::Exists($normalizedWorkspaceRoot)) {
    $kind = if ([IO.File]::Exists($normalizedWorkspaceRoot)) { 'path_not_directory' } else { 'path_not_found' }
    Stop-HolderRefusal -Kind $kind -Message '-WorkspaceRoot must name an existing directory.'
  }
  if (-not (Test-HolderPathAtOrBeneath -Candidate $normalizedWorktree -Boundary $normalizedWorkspaceRoot)) {
    Stop-HolderRefusal -Kind 'worktree_not_under_workspace_root' -Message '-WorktreePath must be at or beneath -WorkspaceRoot.'
  }

  if ($pathRequested) {
    $normalizedPath = Resolve-HolderSubmittedPath -Value $Path -ParameterName '-Path'
    if ([IO.Directory]::Exists($normalizedPath)) {
      Stop-HolderRefusal -Kind 'path_is_directory' -Message '-Path must name a file; Restart Manager does not accept a directory.'
    }
    if (-not [IO.File]::Exists($normalizedPath)) {
      Stop-HolderRefusal -Kind 'path_not_found' -Message '-Path must name an existing file.'
    }
    if (-not (Test-HolderPathAtOrBeneath -Candidate $normalizedPath -Boundary $normalizedWorktree)) {
      Stop-HolderRefusal -Kind 'path_not_under_worktree' -Message '-Path must be at or beneath -WorktreePath.'
    }
  }

  if ($script:HolderOnLinux) {
    Invoke-HolderLinuxScan
  } else {
  $processes = [Diagnostics.Process]::GetProcesses()
  foreach ($process in $processes) {
    $moduleAttempted++
    $record = $null
    try {
      $processId = [int]$process.Id
      # PowerShell's adapted Process properties can return $null on access
      # failure. Direct .NET getters preserve the throw/inaccessible contract.
      $processName = [string]$process.get_ProcessName()
      $creationTime = ConvertTo-HolderCreationTime -StartTime $process.get_StartTime()
      $record = New-HolderProcessRecord `
        -ProcessId $processId `
        -CreationLow ([uint32]$creationTime.low) `
        -CreationHigh ([uint32]$creationTime.high) `
        -Name $processName `
        -ModuleAttempted $true
      $identityKey = Get-HolderIdentityKey -ProcessId $processId -Low $record.creation_low -High $record.creation_high
      $processRecords[$identityKey] = $record

      $outsideModules = New-HolderPathMap
      foreach ($module in $process.get_Modules()) {
        if ($null -eq $module -or [string]::IsNullOrWhiteSpace($module.FileName)) {
          continue
        }
        $moduleOutputPath = [string]$module.FileName
        $moduleComparisonPath = Get-HolderObservedComparisonPath $moduleOutputPath
        if (Test-HolderPathAtOrBeneath -Candidate $moduleComparisonPath -Boundary $normalizedWorktree) {
          Add-HolderPath -Map $record.module_target_paths -ComparisonPath $moduleComparisonPath -OutputPath $moduleOutputPath
        } elseif (Test-HolderPathAtOrBeneath -Candidate $moduleComparisonPath -Boundary $normalizedWorkspaceRoot) {
          Add-HolderPath -Map $outsideModules -ComparisonPath $moduleComparisonPath -OutputPath $moduleOutputPath
        }
        # V7_MUTATION_POINT: a test-only source copy throws here after one yielded module.
      }

      $record.modules_outside_target = $outsideModules
      $record.module_complete = $true
      $moduleComplete++
    } catch {
      # Target observations already yielded are retained so the candidate is
      # visible, but the partial list is excluded from scope computation.
      if ($null -ne $record) {
        $record.modules_outside_target = New-HolderPathMap
      }
      $moduleInaccessible++
    } finally {
      $process.Dispose()
    }
  }

  if ($pathRequested) {
    $affectedApplications = @(Get-HolderRestartManagerApplications -ExactPath $normalizedPath)
    foreach ($application in $affectedApplications) {
      $processId = [int]$application.Process.ProcessId
      $creationLow = [uint32]$application.Process.ProcessStartTime.Low
      $creationHigh = [uint32]$application.Process.ProcessStartTime.High
      $identityKey = Get-HolderIdentityKey -ProcessId $processId -Low $creationLow -High $creationHigh

      if (-not $processRecords.ContainsKey($identityKey)) {
        $fallbackName = $null
        try {
          $liveProcess = [Diagnostics.Process]::GetProcessById($processId)
          try {
            $liveCreation = ConvertTo-HolderCreationTime -StartTime $liveProcess.get_StartTime()
            if ([uint32]$liveCreation.low -eq $creationLow -and [uint32]$liveCreation.high -eq $creationHigh) {
              $fallbackName = [string]$liveProcess.get_ProcessName()
            }
          } finally {
            $liveProcess.Dispose()
          }
        } catch {
          # Restart Manager's record still supplies the stable identity.
        }
        if ([string]::IsNullOrWhiteSpace($fallbackName)) {
          if (-not [string]::IsNullOrWhiteSpace($application.AppName)) {
            $fallbackName = [string]$application.AppName
          } elseif (-not [string]::IsNullOrWhiteSpace($application.ServiceShortName)) {
            $fallbackName = [string]$application.ServiceShortName
          }
        }
        $processRecords[$identityKey] = New-HolderProcessRecord `
          -ProcessId $processId `
          -CreationLow $creationLow `
          -CreationHigh $creationHigh `
          -Name $fallbackName
      }

      $record = $processRecords[$identityKey]
      Add-HolderPath -Map $record.handle_paths -ComparisonPath $normalizedPath -OutputPath $Path
      $record.rm_applications.Add([ordered]@{
        app_name = [string]$application.AppName
        service_short_name = [string]$application.ServiceShortName
        application_type = [int]$application.ApplicationType
        session_id = [uint32]$application.TSSessionId
        restartable = [bool]$application.Restartable
      })
    }
    $handleState = 'complete'
  }
  }

  $holderResults = [Collections.Generic.List[object]]::new()
  foreach ($record in $processRecords.Values) {
    $hasModuleEvidence = $record.module_target_paths.Count -gt 0
    $hasHandleEvidence = $record.handle_paths.Count -gt 0
    $hasCwdEvidence = $record.cwd_paths.Count -gt 0
    if (-not ($hasModuleEvidence -or $hasHandleEvidence -or $hasCwdEvidence)) {
      continue
    }

    $observations = [Collections.Generic.List[object]]::new()
    foreach ($handlePath in (Get-HolderSortedPaths -Map $record.handle_paths)) {
      $observations.Add([ordered]@{ kind = 'handle'; path = $handlePath })
    }
    foreach ($cwdPath in (Get-HolderSortedPaths -Map $record.cwd_paths)) {
      $observations.Add([ordered]@{ kind = 'cwd'; path = $cwdPath })
    }
    foreach ($modulePath in (Get-HolderSortedPaths -Map $record.module_target_paths)) {
      $observations.Add([ordered]@{ kind = 'module'; path = $modulePath })
    }

    $moduleScope = if (-not $record.module_complete) {
      'incomplete'
    } elseif ($hasModuleEvidence -and $record.modules_outside_target.Count -gt 0) {
      'also_other_workspace_modules'
    } elseif ($hasModuleEvidence) {
      'target_only_within_workspace'
    } else {
      'no_module_evidence'
    }

    $holderResults.Add([ordered]@{
      process = [ordered]@{
        pid = [int]$record.pid
        name = $record.name
        creation_time = [ordered]@{
          low = [uint32]$record.creation_low
          high = [uint32]$record.creation_high
        }
      }
      observations = [object[]]@($observations)
      module_scope = $moduleScope
      modules_outside_target = [string[]](Get-HolderSortedPaths -Map $record.modules_outside_target)
      rm_applications = [object[]]@($record.rm_applications)
    })
  }

  $orderedHolders = [object[]]@(
    $holderResults | Sort-Object `
      @{ Expression = { [int]$_.process.pid } }, `
      @{ Expression = { [uint32]$_.process.creation_time.high } }, `
      @{ Expression = { [uint32]$_.process.creation_time.low } }
  )
  $inspection = New-HolderInspection `
    -ModulesAttempted $moduleAttempted `
    -ModulesComplete $moduleComplete `
    -ModulesInaccessible $moduleInaccessible `
    -HandlesState $handleState `
    -HandlesScope $handleScope
  $result = [ordered]@{
    result = 'scanned'
    worktree = $WorktreePath
    workspace_root = $WorkspaceRoot
    inspection = $inspection
    holders = $orderedHolders
  }
  $summary = 'find-worktree-holders: scanned: holders={0} modules={1}/{2} inaccessible={3} handles={4}' -f @(
    $orderedHolders.Count,
    $moduleComplete,
    $moduleAttempted,
    $moduleInaccessible,
    $handleState)
  Complete-HolderInvocation -ExitCode 0 -Result $result -Summary $summary
} catch {
  $kind = if ($_.Exception.Data.Contains('holder_error_kind')) {
    [string]$_.Exception.Data['holder_error_kind']
  } else {
    'internal_error'
  }
  $message = Get-BoundedHolderText $_.Exception.Message
  $nativeCode = if ($_.Exception.Data.Contains('rm_result')) {
    [int]$_.Exception.Data['rm_result']
  } else {
    $null
  }
  $inspection = New-HolderInspection `
    -ModulesAttempted $moduleAttempted `
    -ModulesComplete $moduleComplete `
    -ModulesInaccessible $moduleInaccessible `
    -HandlesState $handleState `
    -HandlesScope $handleScope
  $result = New-HolderErrorResult `
    -Kind $kind `
    -Message $message `
    -NativeCode $nativeCode `
    -Inspection $inspection
  Complete-HolderInvocation -ExitCode 40 -Result $result -Summary "find-worktree-holders: error: ${kind}: $message"
}
