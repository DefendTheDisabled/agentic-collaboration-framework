#requires -Version 7.4

<#
Self-contained worktree cleanup harness. It creates only one GUID-owned
fixture beneath OPENCODE_WORK_DIR\wt-tests, which must name an existing absolute
folder. On Windows keep that path short: Git refuses deep fixture paths ('$GIT_DIR' too big). Failed fixtures are retained. Git fixture cleanup never uses force
or prune. Linux cases need root (bind mounts, chattr) and an ext4 fixture parent.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:ProgramPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\scripts\cleanup-worktree.ps1"))
$script:UnlinkProgramPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\scripts\unlink-root-link.ps1"))
$script:HolderReporterPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\scripts\find-worktree-holders.ps1"))
$script:SetupProgramPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\scripts\set-pool-root.ps1"))
$script:HolderPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "fixtures\hold-file-open.ps1"))
$script:ModuleHolderPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "fixtures\hold-module-loaded.ps1"))
$script:ReferencePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\references\worktree-cleanup.md"))
$script:TestOnWindows = [bool] $IsWindows
$script:TestOnLinux = [bool] $IsLinux
$script:PwshPath = [Environment]::ProcessPath
# The suite's own Git, which builds fixtures and is the installed Git the GitRecord cases record:
# CP019_TEST_GIT when set (the absolute path of a Git that set-pool-root.ps1 accepts, not a shim),
# else Git for Windows' default path or /usr/bin/git. The GitRecord section derives the rest from
# its exec path. This is the test harness, not the programs, which take Git only from the file.
$script:GitPath = if (-not [string]::IsNullOrEmpty($env:CP019_TEST_GIT)) { $env:CP019_TEST_GIT } elseif ($script:TestOnWindows) { "C:\Program Files\Git\cmd\git.exe" } else { "/usr/bin/git" }
$script:FsutilPath = Join-Path ([Environment]::SystemDirectory) "fsutil.exe"
# Keep failed fixtures in the agent work folder rather than falling back to OS temp.
$script:ScratchParent = $env:OPENCODE_WORK_DIR
if ([string]::IsNullOrWhiteSpace($script:ScratchParent) -or -not [IO.Path]::IsPathFullyQualified($script:ScratchParent)) {
  throw 'Set OPENCODE_WORK_DIR to an existing absolute agent work folder.'
}
$script:ScratchBase = Join-Path $script:ScratchParent "wt-tests"
$script:FixtureRoot = Join-Path $script:ScratchBase ([Guid]::NewGuid().ToString("D"))
$script:Passed = 0
$script:Failed = 0
$script:Skipped = 0
# CP019_CASE_FILTER (a case-sensitive regex over case names) runs a subset for mutation and
# development runs; the summary reports the filter and how many cases it left out.
$script:CaseFilter = $env:CP019_CASE_FILTER
$script:Filtered = 0
$script:Failures = [Collections.Generic.List[string]]::new()
$script:Skips = [Collections.Generic.List[string]]::new()
$script:ShortAliasCapability = "not-run"

if (-not [IO.Directory]::Exists($script:ScratchParent)) {
  throw "The configured agent work folder does not exist: $script:ScratchParent"
}
[void] [IO.Directory]::CreateDirectory($script:ScratchBase)
# The work folder's top-level ownership marker, written once; an existing one is left as it is.
$script:ScratchMarker = Join-Path $script:ScratchBase "owner.json"
if (-not [IO.File]::Exists($script:ScratchMarker)) {
  [IO.File]::WriteAllText(
    $script:ScratchMarker,
    ([ordered]@{
      session = $(if ($env:OPENCODE_SESSION_ID) { $env:OPENCODE_SESSION_ID } else { "unknown" })
      project = "acf-hub-tests"
      purpose = "Worktree cleanup harness fixtures; failed ones kept for diagnosis"
      release = "each failed fixture once diagnosed"
    } | ConvertTo-Json),
    [Text.UTF8Encoding]::new($false)
  )
}
[void] [IO.Directory]::CreateDirectory($script:FixtureRoot)
[IO.File]::WriteAllText(
  (Join-Path $script:FixtureRoot ".worktree-cleanup-test-owner.json"),
  ('{"owner":"cleanup-worktree.tests.ps1","id":"' + [IO.Path]::GetFileName($script:FixtureRoot) + '"}'),
  [Text.UTF8Encoding]::new($false)
)

. $script:ProgramPath
. $script:UnlinkProgramPath -WorktreePath "C:\fixture\dot-source-only" -LinkName "dot-source-only"
. $script:SetupProgramPath -PoolRoot "dot-source-only"
# The program runs Git only once layout initialization has set its checked Git. Tests call
# program functions directly, so the session starts as an initialized layout with the test
# Git would leave it; each successful Initialize-CleanupLayout sets it from its own layout.
$script:CleanupGitPath = $script:GitPath

if (-not ("Acf.WorktreeCleanup.Tests.ShortPath" -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace Acf.WorktreeCleanup.Tests
{
    public static class ShortPath
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetShortPathNameW(string longPath, StringBuilder shortPath, uint bufferLength);

        public static string Get(string path)
        {
            StringBuilder buffer = new StringBuilder(512);
            uint length = GetShortPathNameW(path, buffer, (uint)buffer.Capacity);
            if (length == 0)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to probe the filesystem short-name coordinate.");
            if (length >= buffer.Capacity)
            {
                buffer = new StringBuilder((int)length + 1);
                length = GetShortPathNameW(path, buffer, (uint)buffer.Capacity);
                if (length == 0 || length >= buffer.Capacity)
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read the bounded filesystem short-name coordinate.");
            }
            return buffer.ToString();
        }
    }

}
'@
}

$script:OriginalLocation = Get-Location
$script:OriginalCurrentDirectory = [Environment]::CurrentDirectory
Set-Location -LiteralPath $script:ScratchBase
[Environment]::CurrentDirectory = $script:ScratchBase

function Assert-TestTrue {
  param(
    [Parameter(Mandatory)] [bool] $Condition,
    [Parameter(Mandatory)] [string] $Message
  )
  if (-not $Condition) { throw "Assertion failed: $Message" }
}

function Assert-TestEqual {
  param(
    [AllowNull()] $Actual,
    [AllowNull()] $Expected,
    [Parameter(Mandatory)] [string] $Message
  )
  if ($Actual -cne $Expected) {
    throw "Assertion failed: $Message (actual='$Actual', expected='$Expected')"
  }
}

function Assert-TestCleanupStderrContract {
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Stderr,
    [Parameter(Mandatory)] [string] $Message,
    [int] $MinimumProgress = 0
  )

  $lines = @($Stderr -split "\r?\n" | Where-Object { $_.Length -gt 0 })
  $progress = @($lines | Where-Object {
    $_ -match '^cleanup-progress non-authoritative phase=(planning|probe|delete|revalidate|git-remove) elapsed=\d+s(?: checkpoint=\d+/\d+)?$'
  })
  $summaries = @($lines | Where-Object { $_.StartsWith("cleanup-worktree: ", [StringComparison]::Ordinal) })
  Assert-TestTrue ($progress.Count -ge $MinimumProgress) "$Message has at least $MinimumProgress progress line(s)"
  Assert-TestEqual $summaries.Count 1 "$Message has exactly one terminal summary"
  Assert-TestEqual $lines.Count ($progress.Count + $summaries.Count) "$Message contains only progress and the terminal summary"
}

function Get-TestImmutableQueueProjection {
  param([Parameter(Mandatory)] [psobject] $Record)

  $rootState = @($Record.GeneratedRootState | ForEach-Object {
    [ordered]@{
      path = [string] $_.Path
      present = [bool] $_.Present
      volume_serial = if ($null -eq $_.Identity) { $null } else { [string] $_.Identity.VolumeSerial }
      file_id = if ($null -eq $_.Identity) { $null } else { [string] $_.Identity.FileId }
    }
  })
  $value = [ordered]@{
    schema_version = [int] $Record.SchemaVersion
    request_id = [string] $Record.RequestId
    created_at = [string] $Record.CreatedAt
    worktree_path = [string] $Record.WorktreePath
    common_git_dir = [string] $Record.CommonGitDir
    worktree_git_dir = [string] $Record.WorktreeGitDir
    expected_head = [string] $Record.ExpectedHead
    generated_roots = @($Record.GeneratedRoots)
    generated_root_state = $rootState
    inventory_version = [int] $Record.InventoryVersion
    inventory_sha256 = [string] $Record.InventorySha256
    worktree_identity = [ordered]@{ volume_serial = [string] $Record.WorktreeIdentity.VolumeSerial; file_id = [string] $Record.WorktreeIdentity.FileId }
    common_git_dir_identity = [ordered]@{ volume_serial = [string] $Record.CommonGitDirIdentity.VolumeSerial; file_id = [string] $Record.CommonGitDirIdentity.FileId }
    worktree_git_dir_identity = [ordered]@{ volume_serial = [string] $Record.WorktreeGitDirIdentity.VolumeSerial; file_id = [string] $Record.WorktreeGitDirIdentity.FileId }
  }
  return $value | ConvertTo-Json -Compress -Depth 8
}

function Get-TestWindowsOnlyReason {
  param([Parameter(Mandatory)] [string] $Name)

  if ($Name.StartsWith("HolderReporter ", [StringComparison]::Ordinal)) { return "Windows holder fixtures: Restart Manager, loaded DLL modules and Win32 sharing; Linux reporter coverage is L07." }
  if ($Name.StartsWith("RootLink ", [StringComparison]::Ordinal)) { return "Windows junction (mount-point reparse) fixtures; Linux root-link coverage is L08." }
  if ($Name.StartsWith("CleanerSettlement ", [StringComparison]::Ordinal)) { return "Windows fixture: pending queue, Win32 5/32 retry authority or the drain BAT." }
  return "Windows fixture: junctions, Win32 codes, the pending queue, or DOS/short-name and case-folding semantics."
}

function Invoke-CleanupTestCase {
  param(
    [Parameter(Mandatory)] [string] $Name,
    [Parameter(Mandatory)] [scriptblock] $Body,
    [ValidateSet("Windows", "Linux")] [string[]] $Platform = @("Windows"),
    [string] $SkipReason
  )

  if (-not [string]::IsNullOrEmpty($script:CaseFilter) -and $Name -cnotmatch $script:CaseFilter) {
    $script:Filtered++
    return
  }
  $current = if ($script:TestOnWindows) { "Windows" } elseif ($script:TestOnLinux) { "Linux" } else { "other" }
  if ($current -notin $Platform) {
    $reason = if (-not [string]::IsNullOrEmpty($SkipReason)) { $SkipReason } elseif ($Platform -contains "Windows") { Get-TestWindowsOnlyReason $Name } else { "Linux-only case." }
    $script:Skipped++
    $script:Skips.Add("$Name :: $reason")
    [Console]::Out.WriteLine("SKIP $Name :: $reason")
    return
  }

  try {
    & $Body
    $script:Passed++
    [Console]::Out.WriteLine("PASS $Name")
  } catch {
    $script:Failed++
    $detail = "$Name :: $($_.Exception.Message)"
    if ($env:CP019_TRACE) { $detail += " @ " + ((@($_.ScriptStackTrace -split "\r?\n") | Select-Object -First 4) -join " <- ") }
    $script:Failures.Add($detail)
    [Console]::Error.WriteLine("FAIL $detail")
  }
}

function Invoke-TestProcess {
  param(
    [Parameter(Mandatory)] [string] $FileName,
    [Parameter(Mandatory)] [AllowEmptyString()] [string[]] $Arguments,
    [AllowNull()] [string] $WorkingDirectory,
    [switch] $SanitizeGitEnvironment,
    [AllowNull()] [hashtable] $Environment
  )

  $start = [Diagnostics.ProcessStartInfo]::new()
  if ($null -ne $Environment) {
    foreach ($item in $Environment.GetEnumerator()) { $start.Environment[[string] $item.Key] = [string] $item.Value }
  }
  $start.FileName = $FileName
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false, $true)
  $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false, $true)
  if (-not [string]::IsNullOrEmpty($WorkingDirectory)) { $start.WorkingDirectory = $WorkingDirectory }
  foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
  if ($SanitizeGitEnvironment) {
    foreach ($name in @($start.Environment.Keys)) {
      if ([string] $name -match "^(?i:GIT_)") { [void] $start.Environment.Remove([string] $name) }
    }
  }
  $process = [Diagnostics.Process]::new()
  $process.StartInfo = $start
  try {
    if (-not $process.Start()) { throw "Unable to start $FileName" }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    return [pscustomobject]@{
      ExitCode = $process.ExitCode
      Stdout = $stdoutTask.GetAwaiter().GetResult()
      Stderr = $stderrTask.GetAwaiter().GetResult()
    }
  } finally {
    $process.Dispose()
  }
}

function Invoke-TestGit {
  param(
    [Parameter(Mandatory)] [string[]] $Arguments,
    [int[]] $AllowedExitCodes = @(0)
  )

  $result = Invoke-TestProcess $script:GitPath $Arguments $script:ScratchBase -SanitizeGitEnvironment
  if ($result.ExitCode -notin $AllowedExitCodes) {
    throw "Git failed ($($result.ExitCode)): $($result.Stderr.Trim())"
  }
  return $result
}

function New-TestLayout {
  # The pool root exists before any call, as installation leaves it: the programs never create it.
  param([Parameter(Mandatory)] [string] $CaseRoot)

  $pool = Join-Path $CaseRoot "pool"
  [void] [IO.Directory]::CreateDirectory($pool)
  $queue = Join-Path $pool ".cleanup"
  return New-CleanupInternalLayout $pool $queue (Join-Path $queue "cleanup.lock") $script:GitPath
}

function New-TestPoolRootFile {
  # A fixture pool-root file, in a folder beside (never inside) the pool, recording the
  # test Git unless -Git names another.
  param(
    [Parameter(Mandatory)] [string] $Folder,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $PoolRoot,
    [AllowEmptyString()] [string] $Git = $script:GitPath
  )

  [void] [IO.Directory]::CreateDirectory($Folder)
  $file = Join-Path $Folder "pool-root.json"
  $json = '{"schema":2,"pool_root":' + (ConvertTo-Json -InputObject $PoolRoot -Compress) + ',"git":' + (ConvertTo-Json -InputObject $Git -Compress) + '}' + "`n"
  [IO.File]::WriteAllText($file, $json, [Text.UTF8Encoding]::new($false))
  return $file
}

function Get-TestPoolRootReason {
  # The reason code a fixture pool-root file produces through the layout seam, or "none".
  param([Parameter(Mandatory)] [string] $File)

  try {
    [void] (Get-CleanupConfiguredLayout -PoolRootFile $File)
    return "none"
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return $_.Exception.ReasonCode
  }
}

function Get-TestDirectoryTreeSnapshot {
  # Every path beneath a fixture directory, for proving that a refusal created nothing.
  param([Parameter(Mandatory)] [string] $Root)

  return (@([IO.Directory]::EnumerateFileSystemEntries($Root, "*", [IO.SearchOption]::AllDirectories) | Sort-Object -CaseSensitive) -join "|")
}

function New-TestRepository {
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [psobject] $Layout,
    [string[]] $IgnoreLines = @("build/"),
    [switch] $BareCommon,
    [AllowNull()] [string] $WorktreePath,
    [AllowNull()] [string] $RepositoryPath
  )

  [void] [IO.Directory]::CreateDirectory($CaseRoot)
  $branch = "cleanup-" + [Guid]::NewGuid().ToString("N")
  $worktree = if ([string]::IsNullOrEmpty($WorktreePath)) {
    Join-Path $Layout.PoolRoot "project" "repo" $branch "worktree"
  } else {
    [IO.Path]::GetFullPath($WorktreePath)
  }
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($worktree))

  if (-not $BareCommon) {
    $repository = if ([string]::IsNullOrEmpty($RepositoryPath)) { Join-Path $CaseRoot "primary" } else { [IO.Path]::GetFullPath($RepositoryPath) }
    [void] (Invoke-TestGit @("init", "-b", "main", $repository))
    [void] (Invoke-TestGit @("-C", $repository, "config", "user.email", "cp019@example.invalid"))
    [void] (Invoke-TestGit @("-C", $repository, "config", "user.name", "CP019 Test"))
    [IO.File]::WriteAllText((Join-Path $repository "tracked.txt"), "baseline`n", [Text.UTF8Encoding]::new($false))
    if ($IgnoreLines.Count -gt 0) {
      [IO.File]::WriteAllText((Join-Path $repository ".gitignore"), (($IgnoreLines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
    }
    [void] (Invoke-TestGit @("-C", $repository, "add", "--", "."))
    [void] (Invoke-TestGit @("-C", $repository, "commit", "-m", "fixture baseline"))
    [void] (Invoke-TestGit @("-C", $repository, "worktree", "add", "-b", $branch, $worktree))
    $common = Join-Path $repository ".git"
  } else {
    $seed = Join-Path $CaseRoot "seed"
    $common = Join-Path $CaseRoot "common.git"
    [void] (Invoke-TestGit @("init", "-b", "main", $seed))
    [void] (Invoke-TestGit @("-C", $seed, "config", "user.email", "cp019@example.invalid"))
    [void] (Invoke-TestGit @("-C", $seed, "config", "user.name", "CP019 Test"))
    [IO.File]::WriteAllText((Join-Path $seed "tracked.txt"), "baseline`n", [Text.UTF8Encoding]::new($false))
    if ($IgnoreLines.Count -gt 0) {
      [IO.File]::WriteAllText((Join-Path $seed ".gitignore"), (($IgnoreLines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
    }
    [void] (Invoke-TestGit @("-C", $seed, "add", "--", "."))
    [void] (Invoke-TestGit @("-C", $seed, "commit", "-m", "fixture baseline"))
    [void] (Invoke-TestGit @("init", "--bare", $common))
    [void] (Invoke-TestGit @("-C", $seed, "remote", "add", "origin", $common))
    [void] (Invoke-TestGit @("-C", $seed, "push", "origin", "main:main"))
    [void] (Invoke-TestGit @("--git-dir", $common, "worktree", "add", "-b", $branch, $worktree, "main"))
    $repository = $null
  }

  $head = (Invoke-TestGit @("-C", $worktree, "rev-parse", "HEAD")).Stdout.Trim()
  return [pscustomobject]@{
    Repository = $repository
    CommonGitDir = [IO.Path]::GetFullPath($common)
    Worktree = [IO.Path]::GetFullPath($worktree)
    Branch = $branch
    Head = $head
  }
}

function Add-TestTrackedTree {
  param(
    [Parameter(Mandatory)] [psobject] $Fixture,
    [string] $Relative = "packages/sdk/js",
    [string] $Content = "tracked-tree`n"
  )

  if ($null -eq $Fixture.Repository) { throw "Tracked-tree fixtures require an ordinary primary repository." }
  $primaryTarget = Join-Path $Fixture.Repository $Relative
  [void] [IO.Directory]::CreateDirectory($primaryTarget)
  [IO.File]::WriteAllText((Join-Path $primaryTarget "sentinel.txt"), $Content, [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $Fixture.Repository, "add", "--", $Relative.Replace("\", "/")))
  [void] (Invoke-TestGit @("-C", $Fixture.Repository, "commit", "-m", ("tracked tree " + $Relative.Replace("\", "/"))))
  [void] (Invoke-TestGit @("-C", $Fixture.Worktree, "reset", "--hard", "main"))
  $Fixture.Head = (Invoke-TestGit @("-C", $Fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
  return Join-Path $Fixture.Worktree $Relative
}

function New-TestDanglingJunction {
  param(
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [string] $Target
  )

  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Source))
  [void] [IO.Directory]::CreateDirectory($Target)
  [void] (New-Item -ItemType Junction -Path $Source -Target $Target)
  [IO.Directory]::Delete($Target)
  Assert-TestTrue (Test-CleanupPathExists $Source) "dangling junction source remains present no-follow"
  Assert-TestTrue (-not (Test-CleanupPathExists $Target)) "dangling junction target is absent"
  return $Source
}

function Get-TestBytesSha256 {
  param([Parameter(Mandatory)] [byte[]] $Bytes)

  return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function Get-TestTrackedTreeEvidence {
  param([Parameter(Mandatory)] [string] $Path)

  $sentinel = Join-Path $Path "sentinel.txt"
  return [pscustomobject]@{
    Identity = Get-CleanupIdentity $Path
    Attributes = Get-CleanupAttributes $Path
    Mtime = [IO.Directory]::GetLastWriteTimeUtc($Path).Ticks
    Bytes = [Convert]::ToHexString([IO.File]::ReadAllBytes($sentinel))
  }
}

function Assert-TestTrackedTreeEvidenceEqual {
  param(
    [Parameter(Mandatory)] [psobject] $Before,
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Message
  )

  $after = Get-TestTrackedTreeEvidence $Path
  Assert-TestTrue (Test-CleanupIdentityEqual $Before.Identity $after.Identity) "$Message identity"
  Assert-TestEqual $after.Attributes $Before.Attributes "$Message attributes"
  Assert-TestEqual $after.Mtime $Before.Mtime "$Message mtime"
  Assert-TestEqual $after.Bytes $Before.Bytes "$Message bytes"
}

function Get-TestPlanRefusalReason {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )

  try {
    [void] (New-CleanupDeletionPlan $State $Roots)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return $_.Exception.ReasonCode
  }
  throw "Expected deletion-plan construction to refuse, but it succeeded."
}

function Get-TestSubmissionRefusalReason {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $WorktreePath,
    [Parameter(Mandatory)] [string] $ExpectedHead,
    [AllowEmptyCollection()] [string[]] $Roots = @("build")
  )

  Initialize-CleanupLayout $Layout
  try {
    $validated = Get-CleanupValidatedSubmission $Layout $WorktreePath $ExpectedHead $Roots
    [void] (New-CleanupDeletionPlan $validated.State $validated.Roots)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return [string] $_.Exception.ReasonCode
  }
  return "none"
}

function Get-TestResolverRefusalReason {
  param(
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )

  try {
    [void] (Resolve-CleanupReparseTarget $Source $Roots $State)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return $_.Exception.ReasonCode
  }
  throw "Expected reparse-target resolution to refuse, but it succeeded."
}

function Remove-TestWorktreeOrdinary {
  param(
    [Parameter(Mandatory)] [psobject] $Fixture,
    [switch] $Locked
  )

  if (-not [IO.Directory]::Exists($Fixture.Worktree)) { return }
  if ($Locked) {
    [void] (Invoke-TestGit @("--git-dir", $Fixture.CommonGitDir, "worktree", "unlock", $Fixture.Worktree))
  }
  [void] (Invoke-TestGit @("--git-dir", $Fixture.CommonGitDir, "worktree", "remove", $Fixture.Worktree))
  Assert-TestTrue (-not [IO.Directory]::Exists($Fixture.Worktree)) "ordinary fixture cleanup removed the linked checkout"
}

function Remove-TestGeneratedRoot {
  param([Parameter(Mandatory)] [string] $Path)

  if (-not (Test-CleanupPathExists $Path)) { return }
  $attributes = Get-CleanupAttributes $Path
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
    $directory = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0
    $errorCode = [Acf.WorktreeCleanup.Native]::DeleteExact($Path, $directory)
    if ($errorCode -ne 0) { throw "Unable to delete fixture reparse object (Win32 $errorCode)." }
    return
  }
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0) {
    [IO.Directory]::Delete($Path, $true)
  } else {
    [IO.File]::Delete($Path)
  }
}

function Remove-TestOwnedTree {
  param([Parameter(Mandatory)] [string] $Path)

  $separator = [string] [IO.Path]::DirectorySeparatorChar
  $comparison = if ($script:TestOnWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
  $canonical = [IO.Path]::GetFullPath($Path).TrimEnd($separator)
  $base = [IO.Path]::GetFullPath($script:ScratchBase).TrimEnd($separator)
  $fixtureId = [Guid]::Empty
  if (-not $canonical.StartsWith($base + $separator, $comparison) -or
      -not [Guid]::TryParseExact([IO.Path]::GetFileName($canonical), "D", [ref] $fixtureId) -or
      -not [IO.File]::Exists((Join-Path $canonical ".worktree-cleanup-test-owner.json"))) {
    throw "Refusing cleanup of a test root without exact scratch containment, GUID name, and ownership marker."
  }

  $entries = [Collections.Generic.List[object]]::new()
  $stack = [Collections.Generic.Stack[object]]::new()
  $stack.Push([pscustomobject]@{ Path = $canonical; Depth = 0 })
  $rootMount = if ($script:TestOnLinux) { [Acf.WorktreeCleanup.Native]::GetMountInfo($canonical).MountId } else { $null }
  while ($stack.Count -gt 0) {
    $entry = $stack.Pop()
    if ($script:TestOnLinux) {
      $mount = [Acf.WorktreeCleanup.Native]::GetMountInfo($entry.Path)
      if ($mount.MountRoot -or $mount.MountId -ne $rootMount) { throw "Refusing test cleanup across a mount point: $($entry.Path)" }
    }
    $attributes = Get-CleanupAttributes $entry.Path
    $directory = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0
    $reparse = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0
    $entries.Add([pscustomobject]@{ Path = $entry.Path; Depth = $entry.Depth; Directory = $directory; Reparse = $reparse; Attributes = $attributes })
    if ($directory -and -not $reparse) {
      foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($entry.Path)) {
        $childPath = [IO.Path]::GetFullPath($child)
        if (-not $childPath.StartsWith($canonical + $separator, $comparison)) {
          throw "A test-cleanup entry escaped its exact owned root."
        }
        $stack.Push([pscustomobject]@{ Path = $childPath; Depth = $entry.Depth + 1 })
      }
    }
  }

  foreach ($entry in @($entries | Sort-Object -Property @{ Expression = { $_.Depth }; Descending = $true }, Path -Descending)) {
    if (($entry.Attributes -band [IO.FileAttributes]::ReadOnly) -ne 0) {
      [IO.File]::SetAttributes($entry.Path, ([IO.FileAttributes] ([int] $entry.Attributes -band -bnot [int] [IO.FileAttributes]::ReadOnly)))
    }
    $errorCode = [Acf.WorktreeCleanup.Native]::DeleteExact($entry.Path, $entry.Directory)
    if ($errorCode -ne 0 -and $errorCode -notin @(2, 3)) {
      throw "Exact test-fixture cleanup failed at '$($entry.Path)' with Win32 error $errorCode."
    }
  }
}

function Get-TestRepositorySnapshot {
  param([Parameter(Mandatory)] [psobject] $Fixture)

  $trackedPath = if ($null -ne $Fixture.Repository) { Join-Path $Fixture.Repository "tracked.txt" } else { $null }
  $bytes = if ($null -ne $trackedPath) { [Convert]::ToHexString([IO.File]::ReadAllBytes($trackedPath)) } else { $null }
  $mtime = if ($null -ne $trackedPath) { [IO.File]::GetLastWriteTimeUtc($trackedPath).Ticks } else { $null }
  $refs = (Invoke-TestGit @("--git-dir", $Fixture.CommonGitDir, "for-each-ref", "--format=%(refname)%00%(objectname)" )).Stdout
  $history = (Invoke-TestGit @("--git-dir", $Fixture.CommonGitDir, "rev-list", "--all", "--objects")).Stdout
  $registrations = (Invoke-TestGit @("--git-dir", $Fixture.CommonGitDir, "worktree", "list", "--porcelain", "-z")).Stdout
  return [pscustomobject]@{ Bytes = $bytes; Mtime = $mtime; Refs = $refs; History = $history; Registrations = $registrations }
}

function Start-TestHolder {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $ReadyPath
  )

  $start = [Diagnostics.ProcessStartInfo]::new()
  $start.FileName = $script:PwshPath
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardInput = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  foreach ($argument in @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $script:HolderPath, "-Path", $Path, "-ReadyPath", $ReadyPath)) {
    $start.ArgumentList.Add($argument)
  }
  $process = [Diagnostics.Process]::new()
  $process.StartInfo = $start
  if (-not $process.Start()) { throw "Unable to start holder fixture." }
  $deadline = [DateTime]::UtcNow.AddSeconds(10)
  while (-not [IO.File]::Exists($ReadyPath) -and [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 25
  }
  if (-not [IO.File]::Exists($ReadyPath)) {
    $process.StandardInput.WriteLine()
    $process.StandardInput.Close()
    [void] $process.WaitForExit(5000)
    throw "Holder fixture did not signal readiness."
  }
  return $process
}

function Start-TestModuleHolder {
  param(
    [Parameter(Mandatory)] [string[]] $ModulePath,
    [Parameter(Mandatory)] [string] $ReadyPath
  )

  $start = [Diagnostics.ProcessStartInfo]::new()
  $start.FileName = $script:PwshPath
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardInput = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  foreach ($argument in @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $script:ModuleHolderPath, $ReadyPath)) {
    $start.ArgumentList.Add($argument)
  }
  foreach ($module in $ModulePath) { $start.ArgumentList.Add($module) }
  $process = [Diagnostics.Process]::new()
  $process.StartInfo = $start
  if (-not $process.Start()) { throw "Unable to start module-holder fixture." }
  $deadline = [DateTime]::UtcNow.AddSeconds(10)
  while (-not [IO.File]::Exists($ReadyPath) -and -not $process.HasExited -and [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 25
  }
  if (-not [IO.File]::Exists($ReadyPath)) {
    $detail = if ($process.HasExited) { $process.StandardError.ReadToEnd() } else { "readiness timeout" }
    try { $process.StandardInput.WriteLine(); $process.StandardInput.Close() } catch { }
    [void] $process.WaitForExit(5000)
    $process.Dispose()
    throw "Module-holder fixture did not signal readiness: $detail"
  }
  return $process
}

function Stop-TestHolder {
  param([AllowNull()] [Diagnostics.Process] $Process)

  if ($null -eq $Process) { return }
  if (-not $Process.HasExited) {
    $Process.StandardInput.WriteLine()
    $Process.StandardInput.Close()
    if (-not $Process.WaitForExit(10000)) {
      throw "Holder fixture did not exit after cooperative release."
    }
  }
  $Process.Dispose()
}

function New-TestHolderWorkspace {
  param([Parameter(Mandatory)] [string] $CaseRoot)

  $workspace = Join-Path $CaseRoot "workspace [Ω] # O'Brien"
  $worktree = Join-Path $workspace "project [A] # O'Brien\worktree Ω"
  $sibling = $worktree + "-2"
  $other = Join-Path $workspace "other-checkout"
  $outside = Join-Path $CaseRoot "outside-worktree"
  foreach ($directory in @($worktree, $sibling, $other, $outside)) {
    [void] [IO.Directory]::CreateDirectory($directory)
  }

  $heldFile = Join-Path $worktree "held [Ω] # O'Brien.bin"
  $outsideFile = Join-Path $outside "outside.bin"
  [IO.File]::WriteAllText($heldFile, "held", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($outsideFile, "outside", [Text.UTF8Encoding]::new($false))
  $targetModule = Join-Path $worktree "target [Ω] # O'Brien.dll"
  $outsideModule = Join-Path $other "other workspace module.dll"
  $siblingModule = Join-Path $sibling "sibling module.dll"
  [IO.File]::Copy((Join-Path ([Environment]::SystemDirectory) "version.dll"), $targetModule, $true)
  $pwshFolder = [IO.Path]::GetDirectoryName($script:PwshPath)
  [IO.File]::Copy((Join-Path $pwshFolder "System.IO.Compression.Native.dll"), $outsideModule, $true)
  [IO.File]::Copy((Join-Path $pwshFolder "D3DCompiler_47_cor3.dll"), $siblingModule, $true)
  return [pscustomobject]@{
    Workspace = $workspace
    Worktree = $worktree
    Sibling = $sibling
    Other = $other
    Outside = $outside
    HeldFile = $heldFile
    OutsideFile = $outsideFile
    TargetModule = $targetModule
    OutsideModule = $outsideModule
    SiblingModule = $siblingModule
  }
}

function Invoke-TestHolderReporter {
  param(
    [Parameter(Mandatory)] [string] $WorktreePath,
    [Parameter(Mandatory)] [string] $WorkspaceRoot,
    [AllowNull()] [string] $Path,
    [string] $ProgramPath = $script:HolderReporterPath
  )

  $pathSupplied = $PSBoundParameters.ContainsKey("Path")
  $arguments = [Collections.Generic.List[string]]::new()
  foreach ($value in @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $ProgramPath,
      "-WorktreePath", $WorktreePath, "-WorkspaceRoot", $WorkspaceRoot)) {
    $arguments.Add($value)
  }
  if ($pathSupplied) {
    $arguments.Add("-Path")
    $arguments.Add($Path)
  }
  $raw = Invoke-TestProcess $script:PwshPath ([string[]] $arguments) $script:ScratchBase
  $lines = @($raw.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $lines.Count 1 "holder reporter emits one stdout object"
  $json = $lines[0] | ConvertFrom-Json -Depth 12
  $stderrLines = @($raw.Stderr -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $stderrLines.Count 1 "holder reporter emits one stderr summary"
  Assert-TestTrue $stderrLines[0].StartsWith("find-worktree-holders:", [StringComparison]::Ordinal) "holder reporter stderr uses the stable prefix"
  Assert-TestTrue ($stderrLines[0].Length -le 500) "holder reporter stderr is bounded to 500 characters"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($stderrLines[0], '[\x00-\x1F\x7F]')) "holder reporter stderr is control-sanitized"
  if ($json.PSObject.Properties.Name -contains "inspection") {
    Assert-TestEqual ([int] $json.inspection.modules.attempted) ([int] $json.inspection.modules.complete + [int] $json.inspection.modules.inaccessible) "module accounting is exact"
  }
  return [pscustomobject]@{ ExitCode = $raw.ExitCode; Json = $json; Stdout = $raw.Stdout; Stderr = $raw.Stderr }
}

function Get-TestHolderCandidate {
  param(
    [Parameter(Mandatory)] [object] $Report,
    [Parameter(Mandatory)] [int] $ProcessId
  )

  return @($Report.Json.holders | Where-Object { [int] $_.process.pid -eq $ProcessId })
}

function Get-TestHolderCreationTime {
  param([Parameter(Mandatory)] [Diagnostics.Process] $Process)

  $fileTime = [int64] $Process.get_StartTime().ToFileTimeUtc()
  $bytes = [BitConverter]::GetBytes($fileTime)
  return [pscustomobject]@{
    Low = [BitConverter]::ToUInt32($bytes, 0)
    High = [BitConverter]::ToUInt32($bytes, 4)
  }
}

function New-TestHolderReporterMutant {
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [string] $Name,
    [Parameter(Mandatory)] [string] $Needle,
    [Parameter(Mandatory)] [string] $Replacement
  )

  $text = [IO.File]::ReadAllText($script:HolderReporterPath, [Text.UTF8Encoding]::new($false, $true))
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($text, [Text.RegularExpressions.Regex]::Escape($Needle)).Count) 1 "$Name mutant anchor is unique"
  $path = Join-Path $CaseRoot ($Name + ".ps1")
  [IO.File]::WriteAllText($path, $text.Replace($Needle, $Replacement), [Text.UTF8Encoding]::new($false))
  return $path
}

function Invoke-FreshChildDrain {
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [psobject] $Layout
  )

  $runner = Join-Path $CaseRoot "child-drain.ps1"
  $runnerText = @'
#requires -Version 7.4
param([string] $Program, [string] $Pool, [string] $Queue, [string] $Lock, [string] $ExternalCwd, [string] $Git)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
Set-Location -LiteralPath $ExternalCwd
[Environment]::CurrentDirectory = $ExternalCwd
. $Program
$layout = New-CleanupInternalLayout $Pool $Queue $Lock $Git
$result = Invoke-CleanupInternal -Layout $layout -Drain -ProgressWriter $script:CleanupConsoleProgressWriter
Write-CleanupResult $result
exit $result.ExitCode
'@
  [IO.File]::WriteAllText($runner, $runnerText, [Text.UTF8Encoding]::new($false))
  return Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $runner,
    "-Program", $script:ProgramPath, "-Pool", $Layout.PoolRoot, "-Queue", $Layout.QueueRoot,
    "-Lock", $Layout.LockPath, "-ExternalCwd", $script:ScratchBase, "-Git", $script:GitPath
  ) $script:ScratchBase
}

$script:PoolRootLocationNeedle = 'function Get-CleanupPoolRootFileLocation {'

function New-TestPublicProgramCopy {
  # A copy of the program whose fixed pool-root file location names a fixture file. Unless
  # -PoolRootFile names one, a fixture file naming the layout's pool is written beside the copy.
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [psobject] $Layout,
    [AllowNull()] [string] $PoolRootFile
  )
  [void] [IO.Directory]::CreateDirectory($CaseRoot)
  $file = if ([string]::IsNullOrEmpty($PoolRootFile)) {
    New-TestPoolRootFile (Join-Path $CaseRoot "pool-root-config") $Layout.PoolRoot
  } else {
    $PoolRootFile
  }
  $text = [IO.File]::ReadAllText($script:ProgramPath)
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($text, [Text.RegularExpressions.Regex]::Escape($script:PoolRootLocationNeedle)).Count) 1 "public copy finds the one pool-root file location"
  $text = $text.Replace($script:PoolRootLocationNeedle, $script:PoolRootLocationNeedle + "`n  return '" + $file.Replace("'", "''") + "'")
  $path = Join-Path $CaseRoot "cleanup-public-fixture.ps1"
  [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
  return $path
}

function New-TestPublicSetupProgramCopy {
  # The setup script bound to a public cleanup copy whose pool-root file location is $PoolRootFile.
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [string] $PoolRootFile
  )

  $copyRoot = Join-Path $CaseRoot "public-setup"
  [void] [IO.Directory]::CreateDirectory($copyRoot)
  $cleanupCopy = New-TestPublicProgramCopy $copyRoot ([pscustomobject]@{ PoolRoot = $null }) -PoolRootFile $PoolRootFile
  $setupText = [IO.File]::ReadAllText($script:SetupProgramPath)
  $old = '(Join-Path $PSScriptRoot "cleanup-worktree.ps1")'
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($setupText, [Text.RegularExpressions.Regex]::Escape($old)).Count) 1 "public setup copy has one relative cleanup binding"
  $setupText = $setupText.Replace($old, '(Join-Path $PSScriptRoot "' + [IO.Path]::GetFileName($cleanupCopy) + '")')
  $path = Join-Path $copyRoot "set-pool-root-public-fixture.ps1"
  [IO.File]::WriteAllText($path, $setupText, [Text.UTF8Encoding]::new($false))
  return $path
}

function New-TestPublicUnlinkProgramCopy {
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [psobject] $Layout,
    [AllowNull()] [string] $PoolRootFile
  )

  $copyRoot = Join-Path $CaseRoot "public-unlink"
  [void] [IO.Directory]::CreateDirectory($copyRoot)
  $cleanupCopy = New-TestPublicProgramCopy $copyRoot $Layout -PoolRootFile $PoolRootFile
  $cleanupName = [IO.Path]::GetFileName($cleanupCopy)
  $unlinkText = [IO.File]::ReadAllText($script:UnlinkProgramPath)
  $old = '(Join-Path $PSScriptRoot "cleanup-worktree.ps1")'
  $new = '(Join-Path $PSScriptRoot "' + $cleanupName + '")'
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($unlinkText, [Text.RegularExpressions.Regex]::Escape($old)).Count) 1 "public unlink copy has one relative cleanup binding"
  $unlinkText = $unlinkText.Replace($old, $new)
  $path = Join-Path $copyRoot "unlink-root-link-public-fixture.ps1"
  [IO.File]::WriteAllText($path, $unlinkText, [Text.UTF8Encoding]::new($false))
  return $path
}

function Invoke-TestRootLink {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $WorktreePath,
    [Parameter(Mandatory)] [string] $LinkName,
    [AllowNull()] [scriptblock] $DeleteTestHook,
    [AllowNull()] [scriptblock] $AbsenceObservationTestHook,
    [AllowNull()] [scriptblock] $LockDisposeTestHook,
    [AllowNull()] [scriptblock] $ResultWriteTestHook
  )

  $invoke = @{
    Layout = $Layout
    WorktreePath = $WorktreePath
    LinkName = $LinkName
    ResultWriteTestHook = if ($null -eq $ResultWriteTestHook) { { param($result) } } else { $ResultWriteTestHook }
  }
  foreach ($name in @("DeleteTestHook", "AbsenceObservationTestHook", "LockDisposeTestHook")) {
    if ($PSBoundParameters.ContainsKey($name)) { $invoke[$name] = $PSBoundParameters[$name] }
  }
  return Invoke-RootLinkInternal @invoke
}

function Get-TestRootLinkRefusalReason {
  param([Parameter(Mandatory)] [scriptblock] $Body)

  try {
    [void] (& $Body)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return [string] $_.Exception.ReasonCode
  }
  throw "Expected a root-link refusal, but the operation succeeded."
}

function Get-TestRootLinkTargetEvidence {
  param([Parameter(Mandatory)] [string] $Path)

  $files = @([IO.Directory]::GetFiles($Path, "*", [IO.SearchOption]::AllDirectories) | Sort-Object -CaseSensitive | ForEach-Object {
    [ordered]@{
      path = [IO.Path]::GetRelativePath($Path, $_).Replace("\", "/")
      size = [IO.File]::ReadAllBytes($_).Length
      sha256 = Get-TestBytesSha256 ([IO.File]::ReadAllBytes($_))
    }
  })
  return [pscustomobject]@{
    Identity = Get-CleanupIdentity $Path
    TopLevelCount = @([IO.Directory]::EnumerateFileSystemEntries($Path)).Count
    Files = $files | ConvertTo-Json -Compress -Depth 4
  }
}

function Assert-TestRootLinkTargetEvidenceEqual {
  param(
    [Parameter(Mandatory)] [psobject] $Before,
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Message
  )

  $after = Get-TestRootLinkTargetEvidence $Path
  Assert-TestTrue (Test-CleanupIdentityEqual $Before.Identity $after.Identity) "$Message identity"
  Assert-TestEqual $after.TopLevelCount $Before.TopLevelCount "$Message top-level entry count"
  Assert-TestEqual $after.Files $Before.Files "$Message sentinel sizes and hashes"
}

function Assert-TestRemovedAndPreserved {
  param(
    [Parameter(Mandatory)] [psobject] $Fixture,
    [Parameter(Mandatory)] [psobject] $Before,
    [Parameter(Mandatory)] [psobject] $Result
  )

  Assert-TestEqual $Result.Outcome "removed" "direct result outcome"
  Assert-TestEqual $Result.ExitCode 0 "direct result exit"
  Assert-TestTrue (-not [IO.Directory]::Exists($Fixture.Worktree)) "physical worktree path is absent"
  $after = Get-TestRepositorySnapshot $Fixture
  Assert-TestEqual $after.Bytes $Before.Bytes "primary tracked bytes are unchanged"
  Assert-TestEqual $after.Mtime $Before.Mtime "primary tracked mtime is unchanged"
  Assert-TestEqual $after.Refs $Before.Refs "all ref tips are unchanged"
  Assert-TestEqual $after.History $Before.History "reachable history/object listing is unchanged"
  Assert-TestTrue (-not $after.Registrations.Contains($Fixture.Worktree, [StringComparison]::OrdinalIgnoreCase)) "registration is absent"
}

Invoke-CleanupTestCase "HolderReporter V1 exact-file handle candidate is found" {
  $case = Join-Path $script:FixtureRoot "holder-v1"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestHolder $fixture.HeldFile (Join-Path $case "holder.ready")
    $creation = Get-TestHolderCreationTime $holder
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -Path $fixture.HeldFile
    Assert-TestEqual $report.ExitCode 0 "V1 reporter exit"
    $candidate = @(Get-TestHolderCandidate $report $holder.Id)
    Assert-TestEqual $candidate.Count 1 "V1 exact candidate count"
    Assert-TestEqual $candidate[0].module_scope "no_module_evidence" "V1 handle-only module scope"
    Assert-TestEqual @($candidate[0].observations | Where-Object { $_.kind -ceq "handle" -and $_.path -ceq $fixture.HeldFile }).Count 1 "V1 exact handle observation"
    Assert-TestEqual ([uint32] $candidate[0].process.creation_time.low) ([uint32] $creation.Low) "V1 creation-time low"
    Assert-TestEqual ([uint32] $candidate[0].process.creation_time.high) ([uint32] $creation.High) "V1 creation-time high"
    Assert-TestTrue (@($candidate[0].rm_applications).Count -ge 1) "V1 preserves Restart Manager records"
    Assert-TestEqual ([int] @($candidate[0].rm_applications)[0].application_type) 5 "V1 application_type is the native RmConsole integer"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V1b handle limitation remains explicit" {
  $case = Join-Path $script:FixtureRoot "holder-v1b"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestHolder $fixture.HeldFile (Join-Path $case "holder.ready")
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
    Assert-TestEqual $report.ExitCode 0 "V1b reporter exit"
    Assert-TestEqual @(Get-TestHolderCandidate $report $holder.Id).Count 0 "V1b handle-only candidate is absent without -Path"
    Assert-TestEqual $report.Json.inspection.handles.state "not_requested" "V1b handle state"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V2 module candidate is found" {
  $case = Join-Path $script:FixtureRoot "holder-v2"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestModuleHolder @($fixture.TargetModule) (Join-Path $case "holder.ready")
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
    Assert-TestEqual $report.ExitCode 0 "V2 reporter exit"
    $candidate = @(Get-TestHolderCandidate $report $holder.Id)
    Assert-TestEqual $candidate.Count 1 "V2 exact candidate count"
    Assert-TestEqual $candidate[0].module_scope "target_only_within_workspace" "V2 target-only module scope"
    Assert-TestEqual @($candidate[0].observations | Where-Object { $_.kind -ceq "module" -and $_.path -ceq $fixture.TargetModule }).Count 1 "V2 exact module observation"

    $combined = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -Path $fixture.TargetModule
    $combinedCandidate = @(Get-TestHolderCandidate $combined $holder.Id)
    Assert-TestEqual $combinedCandidate.Count 1 "V2 combined candidate count"
    Assert-TestEqual (@($combinedCandidate[0].observations | ForEach-Object kind) -join ",") "handle,module" "V2 observations sort by kind"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V2b workspace-scope control kills the system split mutant" {
  $case = Join-Path $script:FixtureRoot "holder-v2b"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestModuleHolder @($fixture.TargetModule) (Join-Path $case "holder.ready")
    $correct = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
    $correctCandidate = @(Get-TestHolderCandidate $correct $holder.Id)
    Assert-TestEqual $correctCandidate.Count 1 "V2b correct candidate count"
    Assert-TestEqual $correctCandidate[0].module_scope "target_only_within_workspace" "V2b correct scope"
    Assert-TestEqual @($correctCandidate[0].modules_outside_target).Count 0 "V2b correct outside count"

    $needle = '} elseif (Test-HolderPathAtOrBeneath -Candidate $moduleComparisonPath -Boundary $normalizedWorkspaceRoot) {'
    $replacement = '} elseif (-not (Test-HolderPathAtOrBeneath -Candidate $moduleComparisonPath -Boundary (Get-HolderObservedComparisonPath $env:SystemRoot))) {'
    $mutantPath = New-TestHolderReporterMutant $case "system-split-mutant" $needle $replacement
    $mutant = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -ProgramPath $mutantPath
    $mutantCandidate = @(Get-TestHolderCandidate $mutant $holder.Id)
    Assert-TestEqual $mutantCandidate.Count 1 "V2b mutant candidate count"
    Assert-TestEqual $mutantCandidate[0].module_scope "also_other_workspace_modules" "V2b mutant returns the opposite scope"
    Assert-TestTrue (@($mutantCandidate[0].modules_outside_target).Count -gt 0) "V2b mutant captures non-system runtime modules"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V2c cross-workspace module is distinguished" {
  $case = Join-Path $script:FixtureRoot "holder-v2c"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestModuleHolder @($fixture.TargetModule, $fixture.OutsideModule) (Join-Path $case "holder.ready")
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
    $candidate = @(Get-TestHolderCandidate $report $holder.Id)
    Assert-TestEqual $candidate.Count 1 "V2c exact candidate count"
    Assert-TestEqual $candidate[0].module_scope "also_other_workspace_modules" "V2c cross-workspace scope"
    Assert-TestEqual @($candidate[0].modules_outside_target | Where-Object { $_ -ceq $fixture.OutsideModule }).Count 1 "V2c exact outside module"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V3 sibling module is excluded by a path boundary" {
  $case = Join-Path $script:FixtureRoot "holder-v3"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestModuleHolder @($fixture.SiblingModule) (Join-Path $case "holder.ready")
    Assert-TestTrue $fixture.SiblingModule.StartsWith($fixture.Worktree, [StringComparison]::OrdinalIgnoreCase) "V3 naive-prefix control is true"
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
    Assert-TestEqual @(Get-TestHolderCandidate $report $holder.Id).Count 0 "V3 sibling module holder is absent"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V4 directory -Path is refused" {
  $case = Join-Path $script:FixtureRoot "holder-v4"
  $fixture = New-TestHolderWorkspace $case
  $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -Path $fixture.Worktree
  Assert-TestEqual $report.ExitCode 20 "V4 reporter exit"
  Assert-TestEqual $report.Json.result "refused" "V4 result"
  Assert-TestEqual $report.Json.refusal.kind "path_is_directory" "V4 refusal kind"
}

Invoke-CleanupTestCase "HolderReporter V5 empty result makes no quiescence claim" {
  $case = Join-Path $script:FixtureRoot "holder-v5"
  $fixture = New-TestHolderWorkspace $case
  $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
  Assert-TestEqual $report.ExitCode 0 "V5 reporter exit"
  Assert-TestEqual $report.Json.result "scanned" "V5 result"
  Assert-TestEqual @($report.Json.holders).Count 0 "V5 empty holders"
  Assert-TestTrue ($null -ne $report.Json.inspection) "V5 inspection is present"
  Assert-TestTrue (-not $report.Stdout.Contains("quies", [StringComparison]::OrdinalIgnoreCase)) "V5 stdout makes no quiescence claim"
}

Invoke-CleanupTestCase "HolderReporter V6 worktree containment is enforced" {
  $case = Join-Path $script:FixtureRoot "holder-v6"
  $fixture = New-TestHolderWorkspace $case
  $report = Invoke-TestHolderReporter -WorktreePath $fixture.Outside -WorkspaceRoot $fixture.Workspace
  Assert-TestEqual $report.ExitCode 20 "V6 reporter exit"
  Assert-TestEqual $report.Json.result "refused" "V6 result"
  Assert-TestEqual $report.Json.refusal.kind "worktree_not_under_workspace_root" "V6 refusal kind"
}

Invoke-CleanupTestCase "HolderReporter V7 partial enumeration preserves evidence without scope" {
  $case = Join-Path $script:FixtureRoot "holder-v7"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  $savedPid = [Environment]::GetEnvironmentVariable("ACF_V7_PID", [EnvironmentVariableTarget]::Process)
  $savedPath = [Environment]::GetEnvironmentVariable("ACF_V7_PATH", [EnvironmentVariableTarget]::Process)
  try {
    $holder = Start-TestModuleHolder @($fixture.TargetModule) (Join-Path $case "holder.ready")
    $anchor = '        # V7_MUTATION_POINT: a test-only source copy throws here after one yielded module.'
    $replacement = @'
        # V7_MUTATION_POINT: a test-only source copy throws here after one yielded module.
        if ($processId -eq [int]$env:ACF_V7_PID -and
            [string]::Equals($moduleComparisonPath, $env:ACF_V7_PATH, [StringComparison]::OrdinalIgnoreCase)) {
          throw 'V7 forced partial enumeration after target module.'
        }
'@.TrimEnd("`r", "`n")
    $mutantPath = New-TestHolderReporterMutant $case "partial-enumeration-mutant" $anchor $replacement
    [Environment]::SetEnvironmentVariable("ACF_V7_PID", [string] $holder.Id, [EnvironmentVariableTarget]::Process)
    [Environment]::SetEnvironmentVariable("ACF_V7_PATH", [IO.Path]::GetFullPath($fixture.TargetModule), [EnvironmentVariableTarget]::Process)
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -ProgramPath $mutantPath
    $candidate = @(Get-TestHolderCandidate $report $holder.Id)
    Assert-TestEqual $candidate.Count 1 "V7 candidate remains reported"
    Assert-TestEqual $candidate[0].module_scope "incomplete" "V7 incomplete scope"
    Assert-TestEqual @($candidate[0].observations | Where-Object { $_.kind -ceq "module" -and $_.path -ceq $fixture.TargetModule }).Count 1 "V7 target observation remains"
  } finally {
    [Environment]::SetEnvironmentVariable("ACF_V7_PID", $savedPid, [EnvironmentVariableTarget]::Process)
    [Environment]::SetEnvironmentVariable("ACF_V7_PATH", $savedPath, [EnvironmentVariableTarget]::Process)
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V7b trailing separator preserves matching and output" {
  $case = Join-Path $script:FixtureRoot "holder-v7b"
  $fixture = New-TestHolderWorkspace $case
  $holder = $null
  try {
    $holder = Start-TestModuleHolder @($fixture.TargetModule) (Join-Path $case "holder.ready")
    $plain = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace
    $trailedPath = $fixture.Worktree + "\"
    $trailed = Invoke-TestHolderReporter -WorktreePath $trailedPath -WorkspaceRoot $fixture.Workspace
    $plainCandidate = @(Get-TestHolderCandidate $plain $holder.Id)
    $trailedCandidate = @(Get-TestHolderCandidate $trailed $holder.Id)
    Assert-TestEqual $plainCandidate.Count 1 "V7b plain candidate count"
    Assert-TestEqual $trailedCandidate.Count 1 "V7b trailed candidate count"
    Assert-TestEqual $trailed.Json.worktree $trailedPath "V7b preserves submitted worktree"
    Assert-TestEqual $trailedCandidate[0].module_scope $plainCandidate[0].module_scope "V7b scope equivalence"
    Assert-TestEqual ($trailedCandidate[0].observations | ConvertTo-Json -Compress) ($plainCandidate[0].observations | ConvertTo-Json -Compress) "V7b observation equivalence"
  } finally {
    Stop-TestHolder $holder
  }
}

Invoke-CleanupTestCase "HolderReporter V8 Restart Manager failure cannot become empty success" {
  $case = Join-Path $script:FixtureRoot "holder-v8"
  $fixture = New-TestHolderWorkspace $case
  if (-not ("Acf.WorktreeCleanup.Tests.RestartManager" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace Acf.WorktreeCleanup.Tests
{
    public static class RestartManager
    {
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
        public static extern int RmStartSession(out uint sessionHandle, int sessionFlags, string sessionKey);

        [DllImport("rstrtmgr.dll")]
        public static extern int RmEndSession(uint sessionHandle);
    }
}
'@
  }
  $sessions = [Collections.Generic.List[uint32]]::new()
  try {
    for ($index = 0; $index -lt 64; $index++) {
      $session = [uint32] 0
      $rc = [Acf.WorktreeCleanup.Tests.RestartManager]::RmStartSession([ref] $session, 0, [Guid]::NewGuid().ToString("N"))
      if ($rc -ne 0) { break }
      $sessions.Add($session)
    }
    Assert-TestTrue ($sessions.Count -gt 0) "V8 opens at least one Restart Manager session"
    $report = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -Path $fixture.HeldFile
    Assert-TestEqual $report.ExitCode 40 "V8 reporter exit"
    Assert-TestEqual $report.Json.result "error" "V8 result"
    Assert-TestEqual $report.Json.inspection.handles.state "failed" "V8 handle state"
    Assert-TestEqual $report.Json.error.kind "restart_manager_failed" "V8 error kind"
    Assert-TestTrue ($null -ne $report.Json.error.native_code -and [int] $report.Json.error.native_code -ne 0) "V8 carries the native RM result"
    Assert-TestTrue (-not ($report.Json.PSObject.Properties.Name -contains "holders")) "V8 exposes no empty-success holder field"
  } finally {
    foreach ($session in $sessions) {
      Assert-TestEqual ([Acf.WorktreeCleanup.Tests.RestartManager]::RmEndSession($session)) 0 "V8 releases Restart Manager session"
    }
  }
  $recovery = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $fixture.Workspace -Path $fixture.HeldFile
  Assert-TestEqual $recovery.ExitCode 0 "V8 post-release recovery exit"
  Assert-TestEqual $recovery.Json.inspection.handles.state "complete" "V8 post-release handle state"
}

Invoke-CleanupTestCase "HolderReporter V9 unusual Unicode path round-trips exactly" {
  $case = Join-Path $script:FixtureRoot "holder-v9"
  $fixture = New-TestHolderWorkspace $case
  $submitted = $fixture.Worktree + "\"
  $report = Invoke-TestHolderReporter -WorktreePath $submitted -WorkspaceRoot $fixture.Workspace
  Assert-TestEqual $report.ExitCode 0 "V9 reporter exit"
  Assert-TestEqual $report.Json.worktree $submitted "V9 exact worktree round-trip"
  Assert-TestEqual $report.Json.workspace_root $fixture.Workspace "V9 exact workspace-root round-trip"
  Assert-TestTrue (-not $report.Stdout.Contains([char] 0xFFFD)) "V9 stdout has no replacement character"
  Assert-TestTrue (-not $report.Stderr.Contains([char] 0xFFFD)) "V9 stderr has no replacement character"
  foreach ($character in @(" ", "'", "[", "#", "Ω")) {
    Assert-TestTrue $report.Json.worktree.Contains($character, [StringComparison]::Ordinal) "V9 preserves '$character'"
  }
}

Invoke-CleanupTestCase "HolderReporter V10 cleanup queues under holder then removes" {
  $case = Join-Path $script:FixtureRoot "holder-v10"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $heldFile = Join-Path $build "held.bin"
  [IO.File]::WriteAllText($heldFile, "held", [Text.UTF8Encoding]::new($false))
  $holder = $null
  $first = $null
  try {
    $holder = Start-TestHolder $heldFile (Join-Path $case "holder.ready")
    $candidateReport = Invoke-TestHolderReporter -WorktreePath $fixture.Worktree -WorkspaceRoot $case -Path $heldFile
    Assert-TestEqual @(Get-TestHolderCandidate $candidateReport $holder.Id).Count 1 "V10 live holder candidate"
    $first = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $first.Outcome "queued" "V10 first cleanup outcome"
    Assert-TestEqual $first.ExitCode 10 "V10 first cleanup exit"
  } finally {
    Stop-TestHolder $holder
  }
  $second = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  $final = if ($second.Outcome -eq "review" -and $second.ExitCode -eq 20 -and [IO.Directory]::Exists($fixture.Worktree)) {
    Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  } else {
    $second
  }
  Assert-TestEqual $final.Outcome "removed" "V10 final cleanup outcome"
  Assert-TestEqual $final.ExitCode 0 "V10 final cleanup exit"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "V10 physical worktree is absent"
}

Invoke-CleanupTestCase "Gate1 ordinary direct success preserves history and primary bytes" {
  $case = Join-Path $script:FixtureRoot "gate1-ordinary"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  $before = Get-TestRepositorySnapshot $fixture
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $result
}

Invoke-CleanupTestCase "Gate1 bare-common direct success needs no primary checkout" {
  $case = Join-Path $script:FixtureRoot "gate1-bare"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -BareCommon
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  $before = Get-TestRepositorySnapshot $fixture
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $result
}

Invoke-CleanupTestCase "Gate1 clean worktree with zero generated roots succeeds" {
  $case = Join-Path $script:FixtureRoot "gate1-zero-roots"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $before = Get-TestRepositorySnapshot $fixture
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestRemovedAndPreserved $fixture $before $result
}

Invoke-CleanupTestCase "Gate1 internal junction is deleted as a link object without traversal" {
  $case = Join-Path $script:FixtureRoot "gate1-internal-junction"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  $target = Join-Path $build "target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  [void] (New-Item -ItemType Junction -Path (Join-Path $build "internal-link") -Target $target)
  $before = Get-TestRepositorySnapshot $fixture
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $result
}

Invoke-CleanupTestCase "Gate1 Bun-shaped cross-root junction deletes link object before joint roots" {
  $case = Join-Path $script:FixtureRoot "gate1-cross-root"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("links/", "store/")
  $links = Join-Path $fixture.Worktree "links"
  $store = Join-Path $fixture.Worktree "store"
  $target = Join-Path $store "package"
  [void] [IO.Directory]::CreateDirectory($links)
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  [void] (New-Item -ItemType Junction -Path (Join-Path $links "package") -Target $target)
  $before = Get-TestRepositorySnapshot $fixture
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("links", "store")
  Assert-TestRemovedAndPreserved $fixture $before $result
}

Invoke-CleanupTestCase "Gate1 dangling generated-root junctions are inventory-v3 source-only operands" {
  foreach ($mode in @("same-root", "cross-root")) {
    $case = Join-Path $script:FixtureRoot ("gate1-dangling-" + $mode)
    $layout = New-TestLayout $case
    $ignore = if ($mode -eq "same-root") { @("build/") } else { @("links/", "store/") }
    $fixture = New-TestRepository $case $layout -IgnoreLines $ignore
    Initialize-CleanupLayout $layout

    if ($mode -eq "same-root") {
      $sourceRoot = Join-Path $fixture.Worktree "build"
      $targetRoot = $sourceRoot
      $targetPrefix = Join-Path $targetRoot "store"
      [void] [IO.Directory]::CreateDirectory($targetPrefix)
      $sourceA = New-TestDanglingJunction (Join-Path $sourceRoot "links\package-a") (Join-Path $targetPrefix "missing-a")
      $sourceB = New-TestDanglingJunction (Join-Path $sourceRoot "links\package-b") (Join-Path $targetPrefix "missing-b")
      $submitted = @("build")
      $targets = @((Join-Path $targetPrefix "missing-a"), (Join-Path $targetPrefix "missing-b"))
    } else {
      $sourceRoot = Join-Path $fixture.Worktree "links"
      $targetRoot = Join-Path $fixture.Worktree "store"
      $targetPrefix = Join-Path $targetRoot "packages"
      [void] [IO.Directory]::CreateDirectory($sourceRoot)
      [void] [IO.Directory]::CreateDirectory($targetPrefix)
      $sourceA = New-TestDanglingJunction (Join-Path $sourceRoot "package") (Join-Path $targetPrefix "missing")
      $sourceB = $null
      $submitted = @("links", "store")
      $targets = @((Join-Path $targetPrefix "missing"))
    }

    $validated = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head $submitted
    $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
    Assert-TestEqual $plan.InventoryVersion 3 "$mode plan uses inventory v3"
    $dangling = @($plan.Entries | Where-Object ReparseTargetClass -CEQ "dangling_generated_root_target")
    Assert-TestEqual $dangling.Count $(if ($mode -eq "same-root") { 2 } else { 1 }) "$mode classifies the expected dangling junction sources"
    foreach ($entry in $dangling) {
      Assert-TestEqual $entry.ReparseKind "mount_point" "$mode accepts only the observed junction kind"
      Assert-TestEqual $entry.ReparseDanglingProof.TargetState "absent" "$mode commits explicit absent target state"
      Assert-TestTrue $entry.ReparseDanglingProof.ContainingRoot.Present "$mode containing root is present"
      Assert-TestTrue ($null -eq $entry.ReparseTargetIdentity) "$mode absent target has no invented identity"
      Assert-TestTrue ($null -eq $entry.ReparseTargetPhysical) "$mode absent target has no invented physical coordinate"
    }
    if ($mode -eq "same-root") {
      Assert-TestTrue ([object]::ReferenceEquals($dangling[0].ReparseDanglingProof.DeepestExistingPrefix, $dangling[1].ReparseDanglingProof.DeepestExistingPrefix)) "same-root links intern their shared immutable prefix proof"
    }
    $proofCopy = [Acf.WorktreeCleanup.DanglingTargetProof]::new()
    $proofCopy.TargetState = $dangling[0].ReparseDanglingProof.TargetState
    $proofCopy.ContainingRoot = $dangling[0].ReparseDanglingProof.ContainingRoot
    $proofCopy.DeepestExistingPrefix = $dangling[0].ReparseDanglingProof.DeepestExistingPrefix
    $proofCopy.FirstMissingPath = $dangling[0].ReparseDanglingProof.FirstMissingPath
    $proofCopy.FirstMissingRelative = $dangling[0].ReparseDanglingProof.FirstMissingRelative.ToUpperInvariant()
    $proofCopy.FirstMissingComponent = $dangling[0].ReparseDanglingProof.FirstMissingComponent
    Assert-TestTrue (-not (Test-CleanupDanglingTargetProofExact $dangling[0].ReparseDanglingProof $proofCopy)) "$mode immediate proof equality rejects a case-only serialized-proof change"
    $originalTarget = $dangling[0].ReparseTarget
    $canonicalEntries = [Acf.WorktreeCleanup.DeletePlanEntry[]] @($plan.Entries)
    [Array]::Sort($canonicalEntries, [Acf.WorktreeCleanup.DeletePlanInventoryComparer]::new())
    $controlDigest = Get-CleanupInventorySha256 $plan.RootState $canonicalEntries
    Assert-TestEqual $controlDigest $plan.InventorySha256 "$mode canonical-order control reproduces the committed inventory-v3 digest"
    $caseChangedDigest = $null
    try {
      $dangling[0].ReparseTarget = $originalTarget.ToUpperInvariant()
      $caseChangedDigest = Get-CleanupInventorySha256 $plan.RootState $canonicalEntries
    } finally {
      $dangling[0].ReparseTarget = $originalTarget
    }
    Assert-TestTrue ($caseChangedDigest -cne $controlDigest) "$mode inventory v3 rejects the same case-only target change from canonical order"
    foreach ($target in $targets) {
      Assert-TestTrue (-not (@($plan.Entries | ForEach-Object Path) -ccontains $target)) "$mode absent target is not a plan entry"
      Assert-TestTrue (-not (@($plan.Roots | ForEach-Object Path) -ccontains $target)) "$mode absent target is not inferred as a root"
    }
    $probe = Invoke-CleanupDeleteAccessProbe $validated.State $plan
    Assert-TestEqual $probe.Status "success" "$mode source-only plan passes the complete access probe"
    Assert-TestTrue (Test-CleanupPathExists $sourceA) "$mode probe preserves first source"
    if ($null -ne $sourceB) { Assert-TestTrue (Test-CleanupPathExists $sourceB) "$mode probe preserves second source" }

    $before = Get-TestRepositorySnapshot $fixture
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot $submitted
    Assert-TestRemovedAndPreserved $fixture $before $result
  }
}

Invoke-CleanupTestCase "Gate1 Bun-shaped tracked-tree junction deletes only its submitted source" {
  $case = Join-Path $script:FixtureRoot "gate1-tracked-tree-link"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("node_modules/", "cache/")
  $target = Add-TestTrackedTree $fixture
  $sourceParent = Join-Path $fixture.Worktree "node_modules\@opencode-ai"
  [void] [IO.Directory]::CreateDirectory($sourceParent)
  $source = Join-Path $sourceParent "sdk"
  [void] (New-Item -ItemType Junction -Path $source -Target $target)
  Initialize-CleanupLayout $layout

  $beforeRepository = Get-TestRepositorySnapshot $fixture
  $beforeTarget = Get-TestTrackedTreeEvidence $target
  $validated = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("node_modules", "cache")
  $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
  $reordered = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("cache", "node_modules")
  $reorderedPlan = New-CleanupDeletionPlan $reordered.State $reordered.Roots
  Assert-TestEqual $reorderedPlan.InventorySha256 $plan.InventorySha256 "submitted-root enumeration order cannot change the commitment"
  $links = @($plan.Entries | Where-Object Reparse)
  Assert-TestEqual $links.Count 1 "one tracked-tree source link is planned"
  Assert-TestEqual $links[0].ReparseTargetClass "tracked_tree_target" "tracked-tree class is explicit"
  Assert-TestEqual $links[0].ReparseExpectedHeadMode "040000" "tracked-tree Git mode is committed"
  Assert-TestEqual $links[0].ReparseExpectedHeadType "tree" "tracked-tree Git type is committed"
  Assert-TestEqual $links[0].ReparseExpectedHeadPath "packages/sdk/js" "tracked-tree Git path is exact"
  Assert-TestTrue ($links[0].ReparseExpectedHeadTreeOid -match "^[0-9a-f]{40,128}$") "tracked-tree object ID is exact"
  Assert-TestTrue (-not (@($plan.Entries | ForEach-Object Path) -ccontains $target)) "tracked target is not a deletion-plan operand"
  Assert-TestTrue (-not (@($plan.Roots | ForEach-Object Path) -ccontains $target)) "tracked target is not a generated root"

  $probe = Invoke-CleanupDeleteAccessProbe $validated.State $plan
  Assert-TestEqual $probe.Status "success" "tracked-tree source plan passes complete delete-access probe"
  Assert-TestTrackedTreeEvidenceEqual $beforeTarget $target "probe preserves tracked target"
  $progress = [pscustomobject]@{ AttemptedCount = 0; DeletedCount = 0; GitAttempted = $false }
  $deletion = Invoke-CleanupDeletionPlan $validated.State $plan $progress
  Assert-TestEqual $deletion.Status "success" "tracked-tree source plan deletes generated operands"
  Assert-TestTrue (-not (Test-CleanupPathExists $source)) "only the source link disappears before Git"
  Assert-TestTrackedTreeEvidenceEqual $beforeTarget $target "source deletion preserves tracked target"

  $rescanned = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("node_modules", "cache")
  $removal = Invoke-CleanupGitRemoval $rescanned.State
  Assert-TestTrue $removal.Success "ordinary non-force Git removes the now-clean linked worktree"
  $result = New-CleanupResult "removed" $fixture.Worktree $null "fixture" 0 $null
  Assert-TestRemovedAndPreserved $fixture $beforeRepository $result
}

Invoke-CleanupTestCase "Gate1 inventory ordering is ordinal across cultures and non-ASCII names" {
  $case = Join-Path $script:FixtureRoot "gate1-ordinal-inventory"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("zeta/", "Äroot/")
  $zeta = Join-Path $fixture.Worktree "zeta"
  $umlaut = Join-Path $fixture.Worktree "Äroot"
  [void] [IO.Directory]::CreateDirectory($zeta)
  [void] [IO.Directory]::CreateDirectory($umlaut)
  [IO.File]::WriteAllText((Join-Path $zeta "é.bin"), "accent", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $umlaut "I.bin"), "upper", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $umlaut "ı.bin"), "dotless", [Text.UTF8Encoding]::new($false))
  Initialize-CleanupLayout $layout
  $validated = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("zeta", "Äroot")
  $priorCulture = [Globalization.CultureInfo]::CurrentCulture
  $priorUiCulture = [Globalization.CultureInfo]::CurrentUICulture
  try {
    [Globalization.CultureInfo]::CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo("tr-TR")
    [Globalization.CultureInfo]::CurrentUICulture = [Globalization.CultureInfo]::GetCultureInfo("tr-TR")
    $turkish = New-CleanupDeletionPlan $validated.State $validated.Roots
    [Globalization.CultureInfo]::CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo("sv-SE")
    [Globalization.CultureInfo]::CurrentUICulture = [Globalization.CultureInfo]::GetCultureInfo("sv-SE")
    $swedish = New-CleanupDeletionPlan $validated.State $validated.Roots
  } finally {
    [Globalization.CultureInfo]::CurrentCulture = $priorCulture
    [Globalization.CultureInfo]::CurrentUICulture = $priorUiCulture
  }
  Assert-TestEqual $turkish.InventoryVersion 3 "Turkish-culture plan uses ordinal inventory v3"
  Assert-TestEqual $swedish.InventoryVersion 3 "Swedish-culture plan uses ordinal inventory v3"
  Assert-TestEqual $swedish.InventorySha256 $turkish.InventorySha256 "inventory digest is culture-independent"
  Assert-TestEqual (@($swedish.RootState | ForEach-Object Path) -join "|") (@($turkish.RootState | ForEach-Object Path) -join "|") "root state uses stable ordinal ordering"
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("Äroot", "zeta")
  Assert-TestEqual $result.Outcome "removed" "non-ASCII ordinal fixture removes successfully"
}

Invoke-CleanupTestCase "Gate1 ordinary generated path beyond MAX_PATH preflights and removes exactly" {
  $case = Join-Path $script:FixtureRoot "gate1-long-path"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  $cursor = $build
  foreach ($index in 0..7) {
    $cursor = Join-Path $cursor (("segment-{0:D2}-" -f $index) + ("x" * 32))
  }
  [void] [IO.Directory]::CreateDirectory($cursor)
  $longFile = Join-Path $cursor (("artifact-") + ("y" * 64) + ".bin")
  [IO.File]::WriteAllText($longFile, "long-path-generated", [Text.UTF8Encoding]::new($false))
  Assert-TestTrue ($longFile.Length -gt 512) "synthetic generated file is well beyond MAX_PATH"
  $attributes = [Acf.WorktreeCleanup.Native]::GetAttributes($longFile)
  Assert-TestTrue (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) "ordinary long file reaches the fixed no-follow native boundary"

  $extendedRejected = $false
  try {
    [void] [Acf.WorktreeCleanup.Native]::GetAttributes("\\?\" + $longFile)
  } catch {
    $extendedRejected = $_.Exception -is [ArgumentException] -or $_.Exception.InnerException -is [ArgumentException]
  }
  Assert-TestTrue $extendedRejected "native boundary rejects caller-supplied extended syntax"

  $before = Get-TestRepositorySnapshot $fixture
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $result
}

function Get-TestLongRelative {
  # A relative directory, in segments of at most 40 characters, whose absolute path beneath
  # $Base is exactly $Length characters.
  param(
    [Parameter(Mandatory)] [string] $Base,
    [Parameter(Mandatory)] [int] $Length
  )

  $need = $Length - $Base.Length - 1
  if ($need -lt 1) { throw "The base path $Base leaves no room for a $Length-character path." }
  $parts = [Collections.Generic.List[string]]::new()
  while ($need -gt 0) {
    $take = [Math]::Min(40, $need)
    if ($need - $take -eq 1) { $take -= 2 }
    $parts.Add("d" * $take)
    $need -= $take + 1
  }
  return $parts -join "\"
}

function New-TestLongTrackedFixture {
  # The shape of the field failure (ISC profiles-multicaller 1687): a linked checkout with one
  # tracked file of $FileLength absolute characters in a directory of $DirectoryLength, and
  # later siblings (z_files\, top.txt) that a removal stopping at the long file leaves behind.
  # The index is refreshed with long paths and left non-racy, like a checkout that has sat.
  param(
    [Parameter(Mandatory)] [string] $CaseRoot,
    [Parameter(Mandatory)] [int] $DirectoryLength,
    [Parameter(Mandatory)] [int] $FileLength
  )

  $layout = New-TestLayout $CaseRoot
  $fixture = New-TestRepository $CaseRoot $layout
  $relativeDirectory = Get-TestLongRelative $fixture.Worktree $DirectoryLength
  $relative = Join-Path $relativeDirectory (("f" * ($FileLength - $DirectoryLength - 5)) + ".txt")
  [void] [IO.Directory]::CreateDirectory((Join-Path $fixture.Repository $relativeDirectory))
  [IO.File]::WriteAllText((Join-Path $fixture.Repository $relative), "long tracked path`n", [Text.UTF8Encoding]::new($false))
  [void] [IO.Directory]::CreateDirectory((Join-Path $fixture.Repository "z_files"))
  foreach ($index in 1..10) {
    [IO.File]::WriteAllText((Join-Path $fixture.Repository "z_files\f$index.txt"), "$index`n", [Text.UTF8Encoding]::new($false))
  }
  [IO.File]::WriteAllText((Join-Path $fixture.Repository "top.txt"), "top`n", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-c", "core.longpaths=true", "-C", $fixture.Repository, "add", "--", "."))
  [void] (Invoke-TestGit @("-c", "core.longpaths=true", "-C", $fixture.Repository, "commit", "-m", "long tracked path"))
  [void] (Invoke-TestGit @("-c", "core.longpaths=true", "-C", $fixture.Worktree, "reset", "--hard", "main"))
  Start-Sleep -Milliseconds 1100
  [void] (Invoke-TestGit @("-c", "core.longpaths=true", "-C", $fixture.Worktree, "status", "--porcelain"))
  Start-Sleep -Milliseconds 1100
  $fixture.Head = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
  $adminText = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $admin = Get-CanonicalCleanupPath $adminText -RequireAbsolute
  $longDirectory = Join-Path $fixture.Worktree $relativeDirectory
  $longFile = Join-Path $fixture.Worktree $relative
  Assert-TestEqual $longDirectory.Length $DirectoryLength "fixture directory length"
  Assert-TestEqual $longFile.Length $FileLength "fixture file length"
  Assert-TestTrue ([IO.File]::Exists($longFile)) "fixture long file is checked out"
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  return [pscustomobject]@{
    Layout = $layout
    Fixture = $fixture
    Admin = $admin
    LongDirectory = $longDirectory
    LongFile = $longFile
    Generated = (Join-Path $build "generated.bin")
  }
}

$script:LongPathSkipReason = "Windows fixture: Git for Windows' 260-character path limit (core.longpaths) and junctions beyond it; Linux Git has no such limit."

Invoke-CleanupTestCase "Gate1 long path: a tracked file over 260 characters in a shorter directory is removed whole" -SkipReason $script:LongPathSkipReason {
  $long = New-TestLongTrackedFixture (Join-Path $script:FixtureRoot "gate1-longpath-file") 240 278
  $plain = Invoke-TestGit @("-C", $long.Fixture.Worktree, "status", "--porcelain")
  Assert-TestEqual $plain.Stdout "" "instrument: Git without core.longpaths reports this shape clean"
  $before = Get-TestRepositorySnapshot $long.Fixture
  $result = Invoke-CleanupInternal -Layout $long.Layout -WorktreePath $long.Fixture.Worktree -ExpectedHead $long.Fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $long.Fixture $before $result
  Assert-TestTrue (-not [IO.Directory]::Exists($long.Admin)) "the linked admin directory is gone"
}

Invoke-CleanupTestCase "Gate1 long path: a tracked file in a directory over 260 characters is removed whole" -SkipReason $script:LongPathSkipReason {
  $long = New-TestLongTrackedFixture (Join-Path $script:FixtureRoot "gate1-longpath-directory") 270 300
  $plain = Invoke-TestGit @("-C", $long.Fixture.Worktree, "status", "--porcelain")
  Assert-TestTrue ($plain.Stdout.StartsWith(" D ", [StringComparison]::Ordinal)) "instrument: Git without core.longpaths cannot open the directory and reports the file deleted"
  Assert-TestTrue ($plain.Stderr.Contains("Filename too long")) "instrument: Git without core.longpaths names the length failure"
  $before = Get-TestRepositorySnapshot $long.Fixture
  $result = Invoke-CleanupInternal -Layout $long.Layout -WorktreePath $long.Fixture.Worktree -ExpectedHead $long.Fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $long.Fixture $before $result
  Assert-TestTrue (-not [IO.Directory]::Exists($long.Admin)) "the linked admin directory is gone"
}

Invoke-CleanupTestCase "Gate1 long path: a modified or untracked long file refuses and deletes nothing" -SkipReason $script:LongPathSkipReason {
  foreach ($row in @(
    @{ Name = "modified"; Directory = 240; File = 278; Change = "modify" },
    @{ Name = "modified-deep"; Directory = 270; File = 300; Change = "modify" },
    @{ Name = "untracked"; Directory = 240; File = 278; Change = "untracked" }
  )) {
    $long = New-TestLongTrackedFixture (Join-Path $script:FixtureRoot ("gate1-longpath-" + $row.Name)) $row.Directory $row.File
    if ($row.Change -eq "modify") {
      [IO.File]::WriteAllText($long.LongFile, "long tracked path, modified`n", [Text.UTF8Encoding]::new($false))
    } else {
      $untracked = Join-Path $long.LongDirectory (("u" * ($row.File - $row.Directory - 5)) + ".txt")
      [IO.File]::WriteAllText($untracked, "untracked`n", [Text.UTF8Encoding]::new($false))
    }
    Assert-TestEqual (Get-TestSubmissionRefusalReason $long.Layout $long.Fixture.Worktree $long.Fixture.Head) "worktree_dirty" "$($row.Name) long file makes the checkout dirty"
    $entries = Get-TestDirectoryTreeSnapshot $long.Fixture.Worktree
    $before = Get-TestRepositorySnapshot $long.Fixture
    $result = Invoke-CleanupInternal -Layout $long.Layout -WorktreePath $long.Fixture.Worktree -ExpectedHead $long.Fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $result.Outcome "refused" "$($row.Name) long file refuses"
    Assert-TestEqual (Get-TestDirectoryTreeSnapshot $long.Fixture.Worktree) $entries "$($row.Name) refusal deleted no entry"
    Assert-TestTrue ([IO.File]::Exists($long.Generated)) "$($row.Name) refusal kept the generated root"
    Assert-TestTrue ([IO.Directory]::Exists($long.Admin)) "$($row.Name) refusal kept the linked admin directory"
    Assert-TestEqual (Get-TestRepositorySnapshot $long.Fixture).Registrations $before.Registrations "$($row.Name) refusal kept the registration"
  }
}

Invoke-CleanupTestCase "Gate1 long path: junctions over 260 characters are observed no-follow; escaping and stray ones refuse untouched, a tracked-tree one is unlinked" -SkipReason $script:LongPathSkipReason {
  $case = Join-Path $script:FixtureRoot "gate1-longpath-junctions"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $lpTracked = Add-TestTrackedTree $fixture
  $lpOutside = Join-Path $case "outside"
  [void] [IO.Directory]::CreateDirectory((Join-Path $lpOutside "inner"))
  [IO.File]::WriteAllText((Join-Path $lpOutside "sentinel.txt"), "keep me", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $lpOutside "inner\second.txt"), "keep me too", [Text.UTF8Encoding]::new($false))
  $lpOutsideBefore = Get-TestRootLinkTargetEvidence $lpOutside
  $build = Join-Path $fixture.Worktree "build"
  $deep = Join-Path $build (Get-TestLongRelative $build 270)
  [void] [IO.Directory]::CreateDirectory($deep)
  $generated = Join-Path $deep "generated.bin"
  [IO.File]::WriteAllText($generated, "generated", [Text.UTF8Encoding]::new($false))

  # A generated-root junction whose target escapes the checkout refuses.
  $escape = Join-Path $deep "escape"
  [void] (New-Item -ItemType Junction -Path $escape -Target $lpOutside)
  Assert-TestTrue ($escape.Length -gt 260) "the escaping junction lies beyond 260 characters"
  Assert-TestTrue (((Get-CleanupAttributes $escape) -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) "instrument: the native no-follow boundary observes the junction itself"
  $escaped = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $escaped.Outcome "refused" "an escaping long-path junction refuses"
  Assert-TestTrue (Test-CleanupPathExists $escape) "the escaping junction remains"
  Assert-TestTrue ([IO.File]::Exists($generated)) "the escape refusal deleted no generated entry"
  Assert-TestRootLinkTargetEvidenceEqual $lpOutsideBefore $lpOutside "the escaping junction's target"
  Remove-TestGeneratedRoot $escape

  # A junction outside every root, in an untracked directory beneath a tracked one, refuses.
  $strayParent = Join-Path $lpTracked (Get-TestLongRelative $lpTracked 270)
  [void] [IO.Directory]::CreateDirectory($strayParent)
  $stray = Join-Path $strayParent "stray"
  [void] (New-Item -ItemType Junction -Path $stray -Target $lpOutside)
  $strayed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $strayed.Outcome "refused" "a stray long-path junction refuses"
  Assert-TestTrue (Test-CleanupPathExists $stray) "the stray junction remains"
  Assert-TestTrue ([IO.File]::Exists($generated)) "the stray refusal deleted no generated entry"
  Assert-TestRootLinkTargetEvidenceEqual $lpOutsideBefore $lpOutside "the stray junction's target"
  Remove-TestGeneratedRoot $stray
  Remove-TestGeneratedRoot (Join-Path $lpTracked ((Get-TestLongRelative $lpTracked 270).Split("\")[0]))

  # A generated-root junction to a tracked tree is unlinked without following it.
  $lpLink = Join-Path $deep "sdk-link"
  [void] (New-Item -ItemType Junction -Path $lpLink -Target $lpTracked)
  $lpTrackedBefore = Get-TestTrackedTreeEvidence $lpTracked
  $before = Get-TestRepositorySnapshot $fixture
  $lpObserved = [pscustomobject]@{ Done = $false }
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build") -BeforeGitTestHook {
    param($State, $Roots)
    Assert-TestTrue (-not (Test-CleanupPathExists $lpLink)) "the tracked-tree junction is gone before Git"
    Assert-TestTrackedTreeEvidenceEqual $lpTrackedBefore $lpTracked "the tracked tree before Git"
    $lpObserved.Done = $true
  }
  Assert-TestTrue $lpObserved.Done "the before-Git observation ran"
  Assert-TestRemovedAndPreserved $fixture $before $result
  Assert-TestRootLinkTargetEvidenceEqual $lpOutsideBefore $lpOutside "the outside directory after removal"
}

Invoke-CleanupTestCase "Gate1 pinned Git ignores poisoned repository and config routing environment" {
  $case = Join-Path $script:FixtureRoot "gate1-git-environment"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  $before = Get-TestRepositorySnapshot $fixture

  $poison = [ordered]@{
    GIT_DIR = (Join-Path $case "poison.git")
    GIT_WORK_TREE = (Join-Path $case "poison-worktree")
    GIT_COMMON_DIR = (Join-Path $case "poison-common.git")
    GIT_INDEX_FILE = (Join-Path $case "poison.index")
    GIT_OBJECT_DIRECTORY = (Join-Path $case "poison-objects")
    GIT_ALTERNATE_OBJECT_DIRECTORIES = (Join-Path $case "poison-alternates")
    GIT_NAMESPACE = "poison"
    GIT_PREFIX = "poison/"
    GIT_CEILING_DIRECTORIES = $case
    GIT_DISCOVERY_ACROSS_FILESYSTEM = "1"
    GIT_CONFIG_COUNT = "1"
    GIT_CONFIG_PARAMETERS = "'core.bare=true'"
    GIT_CONFIG_GLOBAL = (Join-Path $case "poison-global.config")
    GIT_CONFIG_SYSTEM = (Join-Path $case "poison-system.config")
    GIT_CONFIG_NOSYSTEM = "1"
    GIT_CONFIG_KEY_0 = "core.bare"
    GIT_CONFIG_VALUE_0 = "true"
    GIT_OPTIONAL_LOCKS = "1"
  }
  $saved = @{}
  foreach ($name in $poison.Keys) {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name, [EnvironmentVariableTarget]::Process)
    [Environment]::SetEnvironmentVariable($name, $poison[$name], [EnvironmentVariableTarget]::Process)
  }
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  } finally {
    foreach ($name in $poison.Keys) {
      [Environment]::SetEnvironmentVariable($name, $saved[$name], [EnvironmentVariableTarget]::Process)
    }
  }
  Assert-TestRemovedAndPreserved $fixture $before $result
}

Invoke-CleanupTestCase "Gate1 read-only Git validation disables FSMonitor and untracked-cache acceleration" {
  $case = Join-Path $script:FixtureRoot "gate1-fsmonitor"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $sentinel = Join-Path $case "fsmonitor-invoked.txt"
  $hook = Join-Path $case "fsmonitor.cmd"
  [IO.File]::WriteAllText($hook, ("@echo off`r`necho invoked>>`"" + $sentinel + "`"`r`necho/`r`n"), [Text.ASCIIEncoding]::new())
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "config", "core.fsmonitor", $hook))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "config", "core.untrackedCache", "true"))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "update-index", "--fsmonitor-valid", "--", "tracked.txt"))
  if ([IO.File]::Exists($sentinel)) { [IO.File]::Delete($sentinel) }
  [IO.File]::AppendAllText((Join-Path $fixture.Worktree "tracked.txt"), "modified`n")
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $result.Outcome "refused" "independent status detects modified fsmonitor-valid path"
  Assert-TestTrue (-not [IO.File]::Exists($sentinel)) "cleanup never executes configured FSMonitor hook"
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "restore", "--", "tracked.txt"))
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  if ([IO.File]::Exists($sentinel)) { [IO.File]::Delete($sentinel) }
  $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $removed.Outcome "removed" "clean configured-FSMonitor worktree removes successfully"
  Assert-TestTrue (-not [IO.File]::Exists($sentinel)) "neither validation nor ordinary mutating removal executes configured FSMonitor"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "FSMonitor-configured clean target is physically absent"
}

Invoke-CleanupTestCase "Gate1 replacement refs cannot mask staged index state" {
  $case = Join-Path $script:FixtureRoot "gate1-replacement-ref"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $tracked = Join-Path $fixture.Worktree "tracked.txt"
  [IO.File]::WriteAllText($tracked, "replacement-masked`n", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "add", "--", "tracked.txt"))
  $tree = (Invoke-TestGit @("-C", $fixture.Worktree, "write-tree")).Stdout.Trim()
  $replacement = (Invoke-TestGit @("-C", $fixture.Worktree, "commit-tree", $tree, "-p", $fixture.Head, "-m", "replacement mask")).Stdout.Trim()
  [void] (Invoke-TestGit @("--git-dir", $fixture.CommonGitDir, "replace", $fixture.Head, $replacement))
  try {
    $masked = (Invoke-TestGit @("-C", $fixture.Worktree, "status", "--porcelain=v1", "--untracked-files=all")).Stdout
    Assert-TestEqual $masked "" "control Git status is actually masked by the replacement commit"
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $result.Outcome "refused" "controlled no-replacement semantics detect the staged index"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "replacement-masked target remains untouched"
    Assert-TestTrue ([IO.File]::Exists($tracked)) "replacement-masked tracked file remains untouched"
  } finally {
    [void] (Invoke-TestGit @("--git-dir", $fixture.CommonGitDir, "replace", "-d", $fixture.Head) @(0, 1))
    [void] (Invoke-TestGit @("-C", $fixture.Worktree, "restore", "--staged", "--worktree", "--", "tracked.txt"))
  }
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate2 lock queues once, duplicate converges, fresh child drains" {
  $case = Join-Path $script:FixtureRoot "gate2-drain"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/", "cache/")
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  $ready = Join-Path $case "holder.ready"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $first = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $first.Outcome "queued" "first blocked call queues"
    Assert-TestEqual $first.ExitCode 10 "first blocked exit"
    Assert-TestTrue (-not $holder.HasExited) "holder remains alive"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "worktree remains registered physically before Git"
    $pendingBefore = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pendingBefore.Count 1 "one pending request exists"

    $second = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $second.Outcome "queued" "duplicate call remains queued"
    Assert-TestEqual $second.RequestId $first.RequestId "duplicate call reuses request ID"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 1 "duplicate call creates no second request"
    $pendingRecord = Read-CleanupQueueFile $pendingBefore[0] "pending"
    Assert-TestEqual $pendingRecord.AttemptCount 2 "duplicate direct call atomically increments one request"

    $conflict = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build", "cache")
    Assert-TestEqual $conflict.Outcome "refused" "conflicting immutable root set refuses"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 1 "conflicting submission creates no second request"

    $blockedDrain = Invoke-CleanupInternal -Layout $layout -Drain
    Assert-TestEqual $blockedDrain.Outcome "drain_complete" "blocked drain completes one bounded pass"
    Assert-TestEqual $blockedDrain.ExitCode 10 "blocked drain reports pending severity"
    Assert-TestEqual $blockedDrain.Counts.pending 1 "blocked drain keeps one pending request"
  } finally {
    Stop-TestHolder $holder
  }

  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 0 "fresh child drain exit"
  $stdoutLines = @($child.Stdout -split "\r?\n" | Where-Object { $_.Length -gt 0 })
  Assert-TestEqual $stdoutLines.Count 1 "fresh child emits one stdout object"
  Assert-TestCleanupStderrContract $child.Stderr "fresh child drain" 1
  $json = $stdoutLines[0] | ConvertFrom-Json
  Assert-TestEqual $json.outcome "drain_complete" "fresh child drain output"
  Assert-TestEqual $json.completed 1 "fresh child completed count"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "fresh child removed physical target"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "pending is empty"
  $completedFiles = @([IO.Directory]::GetFiles($layout.CompletedRoot, "*.json"))
  Assert-TestEqual $completedFiles.Count 1 "one completed record exists"
  $completedRecord = Read-CleanupQueueFile $completedFiles[0] "completed"
  Assert-TestEqual $completedRecord.Terminal.Outcome "completed" "completed record has strict terminal augmentation"
  Assert-TestEqual $completedRecord.Terminal.Physical "absent" "completed record observes physical absence"
  Assert-TestEqual $completedRecord.Terminal.Registration "absent" "completed record observes registration absence"
  Assert-TestEqual $completedRecord.Terminal.GitExit 0 "completed record preserves Git exit"
}

Invoke-CleanupTestCase "Gate2 fresh drain reviews one-entry crash residue without Git removal" {
  $case = Join-Path $script:FixtureRoot "gate2-crash-residue"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  $remaining = Join-Path $build "remaining.bin"
  [IO.File]::WriteAllText($held, "held-crash-candidate", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($remaining, "remaining-crash-evidence", [Text.UTF8Encoding]::new($false))
  $remainingBytes = [Convert]::ToHexString([IO.File]::ReadAllBytes($remaining))
  $remainingMtime = [IO.File]::GetLastWriteTimeUtc($remaining).Ticks
  $before = Get-TestRepositorySnapshot $fixture
  $ready = Join-Path $case "holder.ready"
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "crash-residue fixture creates valid timing-only retry authority"
    Assert-TestEqual $queued.ExitCode 10 "crash-residue queue result is pending severity"
    $pending = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pending.Count 1 "crash-residue fixture has exactly one pending v3 record"
    $pendingRecord = Read-CleanupQueueFile $pending[0] "pending"
    Assert-TestEqual $pendingRecord.InventoryVersion 3 "crash-residue request binds inventory v3"
    Assert-TestEqual $pendingRecord.RequestId $queued.RequestId "crash-residue request ID is exact"
  } finally {
    Stop-TestHolder $holder
  }

  $validated = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("build")
  $queuedPlan = New-CleanupDeletionPlan $validated.State $validated.Roots
  Assert-TestEqual $queuedPlan.InventorySha256 $pendingRecord.InventorySha256 "pending record binds the exact pre-crash plan"
  $plannedHeld = @($queuedPlan.Entries | Where-Object { $_.Path -ceq $held })
  Assert-TestEqual $plannedHeld.Count 1 "the simulated crash removes exactly one planned ordinary entry"
  Assert-TestTrue (-not $plannedHeld[0].Reparse) "the removed crash-residue entry is ordinary rather than target evidence"

  Remove-TestGeneratedRoot $held
  Assert-TestTrue (-not [IO.File]::Exists($held)) "one exact planned ordinary entry is absent before restart"
  Assert-TestTrue ([IO.File]::Exists($remaining)) "remaining generated evidence exists before restart"

  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 20 "fresh drain classifies partial crash residue as review"
  $stdoutLines = @($child.Stdout -split "\r?\n" | Where-Object { $_.Length -gt 0 })
  Assert-TestEqual $stdoutLines.Count 1 "crash-residue drain emits one stdout object"
  $json = $stdoutLines[0] | ConvertFrom-Json
  Assert-TestEqual $json.outcome "drain_complete" "crash-residue fresh child completes one bounded pass"
  Assert-TestEqual $json.review 1 "crash-residue fresh child reviews one request"
  Assert-TestEqual $json.pending 0 "crash-residue fresh child leaves no retry authority"
  Assert-TestEqual $json.completed 0 "crash-residue fresh child performs no removal completion"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "partial crash record leaves pending"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.CompletedRoot, "*.json")).Count 0 "partial crash record never reaches completed"
  $reviewFiles = @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json"))
  Assert-TestEqual $reviewFiles.Count 1 "partial crash record moves to exactly one review record"
  $reviewRecord = Read-CleanupQueueFile $reviewFiles[0] "review"
  Assert-TestEqual $reviewRecord.RequestId $queued.RequestId "review preserves the original request identity"
  Assert-TestEqual $reviewRecord.Terminal.Outcome "review" "review record has strict terminal disposition"
  Assert-TestEqual $reviewRecord.Terminal.Physical "present" "review records that the worktree remained physical"
  Assert-TestEqual $reviewRecord.Terminal.Registration "present" "review records that registration remained present"

  Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "fresh crash-residue drain leaves the worktree present"
  Assert-TestTrue ([IO.File]::Exists($remaining)) "fresh crash-residue drain leaves remaining generated evidence present"
  Assert-TestEqual ([Convert]::ToHexString([IO.File]::ReadAllBytes($remaining))) $remainingBytes "remaining generated evidence bytes are unchanged"
  Assert-TestEqual ([IO.File]::GetLastWriteTimeUtc($remaining).Ticks) $remainingMtime "remaining generated evidence mtime is unchanged"
  $after = Get-TestRepositorySnapshot $fixture
  Assert-TestEqual $after.Bytes $before.Bytes "crash-residue drain preserves primary tracked bytes"
  Assert-TestEqual $after.Mtime $before.Mtime "crash-residue drain preserves primary tracked mtime"
  Assert-TestEqual $after.Refs $before.Refs "crash-residue drain preserves every ref"
  Assert-TestEqual $after.History $before.History "crash-residue drain preserves reachable history"
  Assert-TestEqual $after.Registrations $before.Registrations "crash-residue drain invokes no Git worktree removal"

  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate2 cross-root link remains non-dangling while pre-mutation access block is pending" {
  $case = Join-Path $script:FixtureRoot "gate2-cross-root-block"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("links/", "store/")
  $links = Join-Path $fixture.Worktree "links"
  $store = Join-Path $fixture.Worktree "store"
  [void] [IO.Directory]::CreateDirectory($links)
  [void] [IO.Directory]::CreateDirectory($store)
  $held = Join-Path $store "held.bin"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $link = Join-Path $links "store"
  [void] (New-Item -ItemType Junction -Path $link -Target $store)
  $ready = Join-Path $case "holder.ready"
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("links", "store")
    Assert-TestEqual $queued.Outcome "queued" "cross-root block queues"
    Assert-TestTrue (Test-CleanupPathExists $link) "link object remains before any generated deletion"
    Assert-TestTrue ([IO.File]::Exists($held)) "held target remains before any generated deletion"
    Assert-TestTrue ([IO.Directory]::Exists($store)) "target root remains non-dangling"
  } finally {
    Stop-TestHolder $holder
  }
  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 0 "unchanged cross-root request drains after release"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "fresh drain removes exact cross-root fixture"
}

Invoke-CleanupTestCase "Gate2 dangling inventory-v3 queue drains unchanged and reviews exact proof drift" {
  $case = Join-Path $script:FixtureRoot "gate2-dangling-drain"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("links/", "store/")
  $links = Join-Path $fixture.Worktree "links"
  $store = Join-Path $fixture.Worktree "store"
  $prefix = Join-Path $store "packages"
  [void] [IO.Directory]::CreateDirectory($links)
  [void] [IO.Directory]::CreateDirectory($prefix)
  $source = New-TestDanglingJunction (Join-Path $links "package") (Join-Path $prefix "missing")
  $held = Join-Path $links "held.bin"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $ready = Join-Path $case "holder.ready"
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("links", "store")
    Assert-TestEqual $queued.Outcome "queued" "dangling source plan queues before mutation"
    $pending = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pending.Count 1 "one dangling inventory request exists"
    $record = Read-CleanupQueueFile $pending[0] "pending"
    Assert-TestEqual $record.InventoryVersion 3 "pending request binds only inventory v3"
    Assert-TestTrue (Test-CleanupPathExists $source) "queueing preserves dangling source"
  } finally {
    Stop-TestHolder $holder
  }
  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 0 "unchanged dangling request drains in a fresh process"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "unchanged dangling fixture is removed"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.CompletedRoot, "*.json")).Count 1 "dangling request reaches completed"

  foreach ($mode in @("target-appearance", "source-retarget", "containing-root-replacement", "prefix-replacement")) {
    $driftCase = Join-Path $script:FixtureRoot ("gate2-dangling-drift-" + $mode)
    $driftLayout = New-TestLayout $driftCase
    $driftFixture = New-TestRepository $driftCase $driftLayout -IgnoreLines @("links/", "store/")
    $driftLinks = Join-Path $driftFixture.Worktree "links"
    $driftStore = Join-Path $driftFixture.Worktree "store"
    $driftPrefix = Join-Path $driftStore "packages"
    $driftTarget = Join-Path $driftPrefix "missing"
    [void] [IO.Directory]::CreateDirectory($driftLinks)
    [void] [IO.Directory]::CreateDirectory($driftPrefix)
    $driftSource = New-TestDanglingJunction (Join-Path $driftLinks "package") $driftTarget
    $driftHeld = Join-Path $driftLinks "held.bin"
    [IO.File]::WriteAllText($driftHeld, "held", [Text.UTF8Encoding]::new($false))
    $driftReady = Join-Path $driftCase "holder.ready"
    $driftHolder = $null
    try {
      $driftHolder = Start-TestHolder $driftHeld $driftReady
      $driftQueued = Invoke-CleanupInternal -Layout $driftLayout -WorktreePath $driftFixture.Worktree -ExpectedHead $driftFixture.Head -GeneratedRoot @("links", "store")
      Assert-TestEqual $driftQueued.Outcome "queued" "$mode fixture queues its original proof"
    } finally {
      Stop-TestHolder $driftHolder
    }

    switch ($mode) {
      "target-appearance" { [void] [IO.Directory]::CreateDirectory($driftTarget) }
      "source-retarget" {
        Remove-TestGeneratedRoot $driftSource
        $driftSource = New-TestDanglingJunction $driftSource (Join-Path $driftPrefix "other-missing")
      }
      "containing-root-replacement" {
        Remove-TestGeneratedRoot $driftStore
        [void] [IO.Directory]::CreateDirectory($driftPrefix)
      }
      "prefix-replacement" {
        [IO.Directory]::Delete($driftPrefix)
        [void] [IO.Directory]::CreateDirectory($driftPrefix)
      }
    }

    $review = Invoke-CleanupInternal -Layout $driftLayout -WorktreePath $driftFixture.Worktree -ExpectedHead $driftFixture.Head -GeneratedRoot @("links", "store")
    Assert-TestEqual $review.Outcome "review" "$mode moves the original v3 authority to review"
    Assert-TestEqual $review.RequestId $driftQueued.RequestId "$mode preserves the bound request ID"
    Assert-TestTrue (Test-CleanupPathExists $driftSource) "$mode leaves the observed source link untouched"
    Assert-TestTrue ([IO.File]::Exists($driftHeld)) "$mode leaves ordinary generated bytes untouched"
    Assert-TestEqual @([IO.Directory]::GetFiles($driftLayout.PendingRoot, "*.json")).Count 0 "$mode leaves no retry authority"
    Assert-TestEqual @([IO.Directory]::GetFiles($driftLayout.ReviewRoot, "*.json")).Count 1 "$mode preserves one review record"
    Remove-TestGeneratedRoot $driftSource
    Remove-TestGeneratedRoot $driftLinks
    Remove-TestGeneratedRoot $driftStore
    Remove-TestWorktreeOrdinary $driftFixture
  }
}

Invoke-CleanupTestCase "Gate2 queued inventory drift reviews additions replacements and root recreation untouched" {
  foreach ($mode in @("addition", "replacement", "root-recreation")) {
    $case = Join-Path $script:FixtureRoot ("gate2-inventory-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout
    $build = Join-Path $fixture.Worktree "build"
    [void] [IO.Directory]::CreateDirectory($build)
    $held = Join-Path $build "held.bin"
    $stable = Join-Path $build "stable.bin"
    [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($stable, "stable", [Text.UTF8Encoding]::new($false))
    $ready = Join-Path $case "holder.ready"
    $holder = $null
    try {
      $holder = Start-TestHolder $held $ready
      $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
      Assert-TestEqual $queued.Outcome "queued" "$mode fixture queues"
    } finally {
      Stop-TestHolder $holder
    }
    switch ($mode) {
      "addition" { [IO.File]::WriteAllText((Join-Path $build "added.bin"), "added", [Text.UTF8Encoding]::new($false)) }
      "replacement" { [IO.File]::Delete($stable); [IO.File]::WriteAllText($stable, "replacement", [Text.UTF8Encoding]::new($false)) }
      "root-recreation" {
        Remove-TestGeneratedRoot $build
        [void] [IO.Directory]::CreateDirectory($build)
        [IO.File]::WriteAllText((Join-Path $build "recreated.bin"), "recreated", [Text.UTF8Encoding]::new($false))
      }
    }
    $review = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $review.Outcome "review" "$mode inventory drift moves pending to review"
    Assert-TestTrue ([IO.Directory]::Exists($build)) "$mode changed root remains untouched"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "$mode leaves no pending retry"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 1 "$mode has one terminal review record"
    Remove-TestGeneratedRoot $build
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate2 tracked-tree identity target class retarget and HEAD drift review untouched" {
  foreach ($mode in @("target-identity", "source-retarget", "target-class", "expected-head")) {
    $case = Join-Path $script:FixtureRoot ("gate2-tracked-drift-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout -IgnoreLines @("node_modules/")
    $target = Add-TestTrackedTree $fixture "packages/sdk/js" "sdk-one`n"
    $secondTarget = Add-TestTrackedTree $fixture "packages/plugin" "plugin-two`n"
    $root = Join-Path $fixture.Worktree "node_modules"
    [void] [IO.Directory]::CreateDirectory($root)
    $source = Join-Path $root "workspace"
    [void] (New-Item -ItemType Junction -Path $source -Target $target)
    $held = Join-Path $root "held.bin"
    [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
    $ready = Join-Path $case "holder.ready"
    $holder = $null
    try {
      $holder = Start-TestHolder $held $ready
      $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("node_modules")
      Assert-TestEqual $queued.Outcome "queued" "$mode tracked-tree fixture queues"
    } finally {
      Stop-TestHolder $holder
    }

    switch ($mode) {
      "target-identity" {
        $targetBytes = [IO.File]::ReadAllBytes((Join-Path $target "sentinel.txt"))
        [IO.Directory]::Delete($target, $true)
        [void] [IO.Directory]::CreateDirectory($target)
        [IO.File]::WriteAllBytes((Join-Path $target "sentinel.txt"), $targetBytes)
        [void] (Invoke-TestGit @("-C", $fixture.Worktree, "update-index", "--refresh"))
      }
      "source-retarget" {
        Remove-TestGeneratedRoot $source
        [void] (New-Item -ItemType Junction -Path $source -Target $secondTarget)
      }
      "target-class" {
        Remove-TestGeneratedRoot $source
        $generatedTarget = Join-Path $root "generated-target"
        [void] [IO.Directory]::CreateDirectory($generatedTarget)
        [IO.File]::WriteAllText((Join-Path $generatedTarget "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
        [void] (New-Item -ItemType Junction -Path $source -Target $generatedTarget)
      }
      "expected-head" {
        [IO.File]::WriteAllText((Join-Path $fixture.Repository "head-change.txt"), "head-change`n", [Text.UTF8Encoding]::new($false))
        [void] (Invoke-TestGit @("-C", $fixture.Repository, "add", "head-change.txt"))
        [void] (Invoke-TestGit @("-C", $fixture.Repository, "commit", "-m", "change expected head"))
        [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard", "main"))
      }
    }

    if ($mode -eq "expected-head") {
      $review = Invoke-CleanupInternal -Layout $layout -Drain
      Assert-TestEqual $review.ExitCode 20 "$mode drain reports review"
      Assert-TestEqual $review.Counts.review 1 "$mode drain reviews one request"
    } else {
      $review = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("node_modules")
      Assert-TestEqual $review.Outcome "review" "$mode direct retry reviews commitment drift"
      Assert-TestEqual $review.RequestId $queued.RequestId "$mode preserves the bound request ID"
    }
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "$mode leaves the worktree untouched"
    Assert-TestTrue ([IO.File]::Exists($held)) "$mode leaves generated ordinary bytes untouched"
    Assert-TestTrue (Test-CleanupPathExists $source) "$mode leaves the source link untouched"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "$mode leaves no retry authority"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 1 "$mode creates one terminal review record"
    Remove-TestGeneratedRoot $source
    Remove-TestGeneratedRoot $root
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate2 bound direct first-entry execution block preserves same pending request" {
  $case = Join-Path $script:FixtureRoot "gate2-post-probe-block"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $ready1 = Join-Path $case "holder-first.ready"
  $firstHolder = $null
  try {
    $firstHolder = Start-TestHolder $held $ready1
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "initial preprobe block queues"
    $pendingBefore = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pendingBefore.Count 1 "initial preprobe block creates one pending record"
    $recordBefore = Read-CleanupQueueFile $pendingBefore[0] "pending"
  } finally {
    Stop-TestHolder $firstHolder
  }

  $box = [pscustomobject]@{ Process = $null }
  $ready2 = Join-Path $case "holder-post-probe.ready"
  $hook = { param($state, $plan) $box.Process = Start-TestHolder $held $ready2 }.GetNewClosure()
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build") -BeforeDeleteTestHook $hook
    Assert-TestEqual $result.Outcome "queued" "first-entry zero-success execution block remains timing-only pending"
    Assert-TestEqual $result.RequestId $queued.RequestId "bound direct preserves the same request ID"
    Assert-TestTrue ([IO.File]::Exists($held)) "execution-time blocked entry remains"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 1 "same pending retry authority remains"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 0 "bound request does not move to review"
    $recordAfter = Read-CleanupQueueFile $pendingBefore[0] "pending"
    Assert-TestEqual $recordAfter.RequestId $recordBefore.RequestId "pending request identity is immutable"
    Assert-TestEqual $recordAfter.InventorySha256 $recordBefore.InventorySha256 "pending inventory commitment is immutable"
    Assert-TestEqual $recordAfter.ExpectedHead $recordBefore.ExpectedHead "pending expected HEAD is immutable"
    Assert-TestEqual (Get-TestImmutableQueueProjection $recordAfter) (Get-TestImmutableQueueProjection $recordBefore) "bound direct changes no immutable queue field"
    Assert-TestEqual $recordAfter.AttemptCount 2 "bound execution block increments only the attempt observation"
  } finally {
    Stop-TestHolder $box.Process
  }
  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 0 "released bound request drains successfully"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "released bound request removes the exact worktree"
}

Invoke-CleanupTestCase "Gate2 fresh direct first-entry execution block creates one exact pending request" {
  $case = Join-Path $script:FixtureRoot "gate2-first-entry-new"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $box = [pscustomobject]@{ Process = $null }
  $ready = Join-Path $case "holder.ready"
  $hook = { param($state, $plan) $box.Process = Start-TestHolder $held $ready }.GetNewClosure()
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build") -BeforeDeleteTestHook $hook
    Assert-TestEqual $result.Outcome "queued" "fresh first-entry execution block queues"
    Assert-TestEqual $result.ExitCode 10 "fresh first-entry execution block has pending severity"
    $pending = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pending.Count 1 "fresh execution block creates exactly one request"
    $record = Read-CleanupQueueFile $pending[0] "pending"
    Assert-TestEqual $record.RequestId $result.RequestId "fresh execution block result and record IDs agree"
    Assert-TestEqual $record.AttemptCount 1 "fresh execution block records one attempt"
    Assert-TestEqual $record.LastBlockClass "sharing_violation" "deterministic holder witnesses Win32 sharing violation only"
    Assert-TestEqual $record.InventoryVersion 3 "fresh execution block retains inventory v3"
    Assert-TestTrue ([IO.File]::Exists($held)) "blocked first entry remains present"
  } finally {
    Stop-TestHolder $box.Process
  }
  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 0 "released fresh execution block drains"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "released fresh execution block removes exact worktree"
}

Invoke-CleanupTestCase "Gate2 drain first-entry execution block preserves same ID then completes" {
  $case = Join-Path $script:FixtureRoot "gate2-first-entry-drain"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $initialReady = Join-Path $case "initial.ready"
  $initialHolder = $null
  try {
    $initialHolder = Start-TestHolder $held $initialReady
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "drain fixture begins with ordinary preprobe pending authority"
    $pendingBefore = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pendingBefore.Count 1 "drain fixture begins with one exact pending record"
    $recordBefore = Read-CleanupQueueFile $pendingBefore[0] "pending"
  } finally {
    Stop-TestHolder $initialHolder
  }

  $box = [pscustomobject]@{ Process = $null }
  $ready = Join-Path $case "drain-holder.ready"
  $hook = { param($state, $plan) $box.Process = Start-TestHolder $held $ready }.GetNewClosure()
  try {
    $blocked = Invoke-CleanupInternal -Layout $layout -Drain -BeforeDeleteTestHook $hook
    Assert-TestEqual $blocked.ExitCode 10 "drain first-entry block remains pending"
    Assert-TestEqual $blocked.Counts.pending 1 "drain reports one pending request"
    Assert-TestEqual $blocked.Counts.review 0 "drain creates no review for exact first-entry block"
    $pending = @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))
    Assert-TestEqual $pending.Count 1 "drain preserves exactly one pending file"
    $record = Read-CleanupQueueFile $pending[0] "pending"
    Assert-TestEqual $record.RequestId $queued.RequestId "drain preserves the same immutable request ID"
    Assert-TestEqual (Get-TestImmutableQueueProjection $record) (Get-TestImmutableQueueProjection $recordBefore) "drain changes no immutable queue field"
    Assert-TestEqual $record.AttemptCount 2 "drain increments only the attempt observation"
  } finally {
    Stop-TestHolder $box.Process
  }

  $completed = Invoke-CleanupInternal -Layout $layout -Drain
  Assert-TestEqual $completed.ExitCode 0 "later released drain completes"
  Assert-TestEqual $completed.Counts.completed 1 "later released drain completes same request"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.CompletedRoot, "*.json")).Count 1 "same request reaches completed"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "later drain removes exact worktree"
}

Invoke-CleanupTestCase "Gate2 later execution block after one success creates no new retry authority" {
  $case = Join-Path $script:FixtureRoot "gate2-later-block-new"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "a-held.bin"
  $first = Join-Path $build "z-first.bin"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($first, "first", [Text.UTF8Encoding]::new($false))
  $box = [pscustomobject]@{ Process = $null }
  $ready = Join-Path $case "holder.ready"
  $hook = { param($state, $plan) $box.Process = Start-TestHolder $held $ready }.GetNewClosure()
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build") -BeforeDeleteTestHook $hook
    Assert-TestEqual $result.Outcome "review" "later execution block remains partial review"
    Assert-TestTrue (-not [IO.File]::Exists($first)) "deterministic entry zero succeeded before later block"
    Assert-TestTrue ([IO.File]::Exists($held)) "later blocked entry remains"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "partial deletion creates no pending request"
  } finally {
    Stop-TestHolder $box.Process
  }
  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate2 bound direct and drain later blocks review without residual rebaseline" {
  foreach ($mode in @("direct", "drain")) {
    $case = Join-Path $script:FixtureRoot ("gate2-later-block-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
    $build = Join-Path $fixture.Worktree "build"
    [void] [IO.Directory]::CreateDirectory($build)
    $held = Join-Path $build "a-held.bin"
    $first = Join-Path $build "z-first.bin"
    [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($first, "first", [Text.UTF8Encoding]::new($false))
    $initialReady = Join-Path $case "initial.ready"
    $initialHolder = $null
    try {
      $initialHolder = Start-TestHolder $held $initialReady
      $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
      Assert-TestEqual $queued.Outcome "queued" "$mode fixture creates exact initial request"
      $original = Read-CleanupQueueFile @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json"))[0] "pending"
    } finally {
      Stop-TestHolder $initialHolder
    }

    $box = [pscustomobject]@{ Process = $null }
    $ready = Join-Path $case "later.ready"
    $hook = { param($state, $plan) $box.Process = Start-TestHolder $held $ready }.GetNewClosure()
    try {
      if ($mode -eq "direct") {
        $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build") -BeforeDeleteTestHook $hook
        Assert-TestEqual $result.Outcome "review" "$mode later block reviews"
      } else {
        $result = Invoke-CleanupInternal -Layout $layout -Drain -BeforeDeleteTestHook $hook
        Assert-TestEqual $result.ExitCode 20 "$mode later block reports review"
        Assert-TestEqual $result.Counts.review 1 "$mode reviews exactly one request"
      }
      Assert-TestTrue (-not [IO.File]::Exists($first)) "$mode proves one successful planned deletion"
      Assert-TestTrue ([IO.File]::Exists($held)) "$mode leaves later blocked entry"
      Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "$mode leaves no pending retry authority"
      $review = @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json"))
      Assert-TestEqual $review.Count 1 "$mode preserves exactly one review record"
      $reviewRecord = Read-CleanupQueueFile $review[0] "review"
      Assert-TestEqual $reviewRecord.RequestId $original.RequestId "$mode preserves original request ID"
      Assert-TestEqual $reviewRecord.InventorySha256 $original.InventorySha256 "$mode never rebaselines the smaller residual plan"
    } finally {
      Stop-TestHolder $box.Process
    }
    Remove-TestGeneratedRoot $build
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate2 structured deletion result and caller progress distinguish first and later blocks" {
  $firstCase = Join-Path $script:FixtureRoot "gate2-structured-first"
  $firstLayout = New-TestLayout $firstCase
  $firstFixture = New-TestRepository $firstCase $firstLayout -IgnoreLines @("build/")
  $firstBuild = Join-Path $firstFixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($firstBuild)
  $firstHeld = Join-Path $firstBuild "held.bin"
  [IO.File]::WriteAllText($firstHeld, "held", [Text.UTF8Encoding]::new($false))
  Initialize-CleanupLayout $firstLayout
  $firstValidated = Get-CleanupValidatedSubmission $firstLayout $firstFixture.Worktree $firstFixture.Head @("build")
  $firstPlan = New-CleanupDeletionPlan $firstValidated.State $firstValidated.Roots
  Assert-TestEqual $firstPlan.Entries[0].Path $firstHeld "single-file holder is execution index zero"
  Assert-TestEqual (Invoke-CleanupDeleteAccessProbe $firstValidated.State $firstPlan).Status "success" "first-block fixture probe succeeds before holder"
  $firstReady = Join-Path $firstCase "holder.ready"
  $firstHolder = $null
  try {
    $firstHolder = Start-TestHolder $firstHeld $firstReady
    $firstProgress = [pscustomobject]@{ AttemptedCount = 0; DeletedCount = 0; GitAttempted = $false }
    $firstResult = Invoke-CleanupDeletionPlan $firstValidated.State $firstPlan $firstProgress
    Assert-TestEqual $firstResult.Status "first_entry_blocked" "native ordinal-zero 32 is structurally eligible"
    Assert-TestEqual $firstResult.Origin "delete_exact" "first block records direct native origin"
    Assert-TestEqual $firstResult.Index 0 "first block records index zero"
    Assert-TestEqual $firstResult.FailedEntry.Path $firstHeld "first block records exact failed entry"
    Assert-TestEqual $firstResult.NativeCode 32 "holder produces native Win32 32"
    Assert-TestEqual $firstResult.BlockClass "sharing_violation" "Win32 32 maps through the pure classifier"
    Assert-TestEqual $firstResult.AttemptedCount 1 "structured first block records one attempt"
    Assert-TestEqual $firstResult.DeletedCount 0 "structured first block records zero successes"
    Assert-TestEqual $firstProgress.AttemptedCount 1 "caller-owned first-block attempt count remains visible"
    Assert-TestEqual $firstProgress.DeletedCount 0 "caller-owned first-block success count remains visible"
    Assert-TestTrue (-not $firstProgress.GitAttempted) "deletion helper never marks Git attempted"
  } finally {
    Stop-TestHolder $firstHolder
  }
  Remove-TestGeneratedRoot $firstBuild
  Remove-TestWorktreeOrdinary $firstFixture

  $laterCase = Join-Path $script:FixtureRoot "gate2-structured-later"
  $laterLayout = New-TestLayout $laterCase
  $laterFixture = New-TestRepository $laterCase $laterLayout -IgnoreLines @("build/")
  $laterBuild = Join-Path $laterFixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($laterBuild)
  $laterHeld = Join-Path $laterBuild "a-held.bin"
  $laterFirst = Join-Path $laterBuild "z-first.bin"
  [IO.File]::WriteAllText($laterHeld, "held", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($laterFirst, "first", [Text.UTF8Encoding]::new($false))
  Initialize-CleanupLayout $laterLayout
  $laterValidated = Get-CleanupValidatedSubmission $laterLayout $laterFixture.Worktree $laterFixture.Head @("build")
  $laterPlan = New-CleanupDeletionPlan $laterValidated.State $laterValidated.Roots
  Assert-TestEqual $laterPlan.Entries[0].Path $laterFirst "descending ordinal execution makes the successful file first"
  Assert-TestEqual $laterPlan.Entries[1].Path $laterHeld "held file is deterministic later index"
  Assert-TestEqual (Invoke-CleanupDeleteAccessProbe $laterValidated.State $laterPlan).Status "success" "later-block fixture probe succeeds before holder"
  $laterReady = Join-Path $laterCase "holder.ready"
  $laterHolder = $null
  try {
    $laterHolder = Start-TestHolder $laterHeld $laterReady
    $laterProgress = [pscustomobject]@{ AttemptedCount = 0; DeletedCount = 0; GitAttempted = $false }
    $laterResult = Invoke-CleanupDeletionPlan $laterValidated.State $laterPlan $laterProgress
    Assert-TestEqual $laterResult.Status "review" "later native block is never retry eligible"
    Assert-TestEqual $laterResult.Origin "delete_exact" "later block still records direct native origin"
    Assert-TestEqual $laterResult.Index 1 "later block records exact index"
    Assert-TestEqual $laterResult.FailedEntry.Path $laterHeld "later block records exact failed entry"
    Assert-TestEqual $laterResult.NativeCode 32 "later holder produces native Win32 32"
    Assert-TestEqual $laterResult.BlockClass "sharing_violation" "later code is classified without becoming eligible"
    Assert-TestEqual $laterResult.AttemptedCount 2 "later block records both attempts"
    Assert-TestEqual $laterResult.DeletedCount 1 "later block records the prior successful deletion"
    Assert-TestEqual $laterProgress.AttemptedCount 2 "caller-owned later-block attempt count remains visible"
    Assert-TestEqual $laterProgress.DeletedCount 1 "caller-owned later-block success count remains visible"
    Assert-TestTrue (-not [IO.File]::Exists($laterFirst)) "first planned entry actually succeeded"
    Assert-TestTrue ([IO.File]::Exists($laterHeld)) "later blocked entry remains"
  } finally {
    Stop-TestHolder $laterHolder
  }
  Remove-TestGeneratedRoot $laterBuild
  Remove-TestWorktreeOrdinary $laterFixture
}

Invoke-CleanupTestCase "Gate3 confirmation rejects malformed eligibility fields and non-admissible native codes" {
  $case = Join-Path $script:FixtureRoot "gate3-confirmation-fields"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $entry = Join-Path $build "entry.bin"
  [IO.File]::WriteAllText($entry, "entry", [Text.UTF8Encoding]::new($false))
  Initialize-CleanupLayout $layout
  $validated = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("build")
  $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
  $binding = Get-CleanupQueueBinding $layout $validated.State $validated.Roots $plan
  Assert-TestEqual $plan.Entries[0].Path $entry "confirmation-field fixture has one exact file at ordinal zero"

  foreach ($valid in @(
    [pscustomobject]@{ Code = 32; Class = "sharing_violation" },
    [pscustomobject]@{ Code = 5; Class = "access_denied" }
  )) {
    $failure = [pscustomobject]@{
      Status = "first_entry_blocked"; Origin = "delete_exact"; Index = [int] 0; FailedEntry = $plan.Entries[0]
      NativeCode = [int] $valid.Code; BlockClass = $valid.Class; AttemptedCount = [int] 1; DeletedCount = [int] 0
    }
    $confirmed = Confirm-CleanupFirstEntryExecutionBlock $layout $validated.State $validated.Roots $plan $binding $failure $null
    Assert-TestEqual $confirmed.BlockClass $valid.Class "synthetic native $($valid.Code) passes only its exact classifier mapping"
  }

  foreach ($mode in @(
    "missing-origin", "status", "origin", "index-value", "index-null", "index-string",
    "attempted-value", "attempted-null", "attempted-string", "deleted-value", "deleted-null", "deleted-string",
    "code-303", "code-33", "code-null", "code-string", "class-mismatch", "failed-entry"
  )) {
    $failure = [pscustomobject]@{
      Status = "first_entry_blocked"; Origin = "delete_exact"; Index = [int] 0; FailedEntry = $plan.Entries[0]
      NativeCode = [int] 32; BlockClass = "sharing_violation"; AttemptedCount = [int] 1; DeletedCount = [int] 0
    }
    switch ($mode) {
      "missing-origin" { $failure.PSObject.Properties.Remove("Origin") }
      "status" { $failure.Status = "review" }
      "origin" { $failure.Origin = "revalidation_exception" }
      "index-value" { $failure.Index = [int] 1 }
      "index-null" { $failure.Index = $null }
      "index-string" { $failure.Index = "0" }
      "attempted-value" { $failure.AttemptedCount = [int] 2 }
      "attempted-null" { $failure.AttemptedCount = $null }
      "attempted-string" { $failure.AttemptedCount = "1" }
      "deleted-value" { $failure.DeletedCount = [int] 1 }
      "deleted-null" { $failure.DeletedCount = $null }
      "deleted-string" { $failure.DeletedCount = "0" }
      "code-303" { $failure.NativeCode = [int] 303; $failure.BlockClass = $null }
      "code-33" { $failure.NativeCode = [int] 33; $failure.BlockClass = $null }
      "code-null" { $failure.NativeCode = $null }
      "code-string" { $failure.NativeCode = "32" }
      "class-mismatch" { $failure.BlockClass = "access_denied" }
      "failed-entry" { $failure.FailedEntry = $plan.Entries[1] }
    }
    $reason = $null
    try {
      [void] (Confirm-CleanupFirstEntryExecutionBlock $layout $validated.State $validated.Roots $plan $binding $failure $null)
    } catch [Acf.WorktreeCleanup.RefusalException] {
      $reason = $_.Exception.ReasonCode
    }
    Assert-TestEqual $reason "execution_block_ineligible" "$mode cannot enter execution-block confirmation"
  }
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "field/code confirmation tests persist no request"
  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 first-entry confirmation rejects state root plan proof and queue drift" {
  foreach ($mode in @("addition", "entry-removal", "entry-replacement", "ancestor-replacement", "root-replacement", "head", "status", "protected-coordinate", "protected-identity", "queue-binding")) {
    $case = Join-Path $script:FixtureRoot ("gate3-execution-confirm-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout -IgnoreLines @("cache/", "zbuild/")
    $cache = Join-Path $fixture.Worktree "cache"
    $ancestor = Join-Path $cache "ancestor"
    $zbuild = Join-Path $fixture.Worktree "zbuild"
    $heldParent = Join-Path $zbuild "deep\deeper"
    [void] [IO.Directory]::CreateDirectory($ancestor)
    [void] [IO.Directory]::CreateDirectory($heldParent)
    $stable = Join-Path $ancestor "stable.bin"
    $held = Join-Path $heldParent "z-held.bin"
    [IO.File]::WriteAllText($stable, "stable", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
    Initialize-CleanupLayout $layout
    $prevalidated = Get-CleanupValidatedSubmission $layout $fixture.Worktree $fixture.Head @("cache", "zbuild")
    $preplan = New-CleanupDeletionPlan $prevalidated.State $prevalidated.Roots
    Assert-TestEqual $preplan.Entries[0].Path $held "$mode fixture puts the held file at deterministic execution index zero"
    $box = [pscustomobject]@{
      Process = $null
      ValidatedFunction = $null
      IdentityFunction = $null
      BindingFunction = $null
      RevalidationCount = 0
      ObservedAttempted = $null
      ObservedDeleted = $null
    }
    $ready = Join-Path $case "holder.ready"
    $deleteHook = { param($state, $plan) $box.Process = Start-TestHolder $held $ready }.GetNewClosure()
    $dirty = Join-Path $fixture.Worktree "ordinary-drift.txt"
    $revalidationHook = {
      param($state, $roots, $plan, $binding, $deletion)
      $box.RevalidationCount++
      $box.ObservedAttempted = $deletion.AttemptedCount
      $box.ObservedDeleted = $deletion.DeletedCount
      switch ($mode) {
        "addition" { [IO.File]::WriteAllText((Join-Path $ancestor "added.bin"), "added", [Text.UTF8Encoding]::new($false)) }
        "entry-removal" { [IO.File]::Delete($stable) }
        "entry-replacement" {
          [IO.File]::Move($stable, (Join-Path $ancestor "stable-old.bin"))
          [IO.File]::WriteAllText($stable, "replacement", [Text.UTF8Encoding]::new($false))
        }
        "ancestor-replacement" {
          [IO.Directory]::Move($ancestor, (Join-Path $case "old-ancestor"))
          [void] [IO.Directory]::CreateDirectory($ancestor)
          [IO.File]::WriteAllText($stable, "stable", [Text.UTF8Encoding]::new($false))
        }
        "root-replacement" {
          [IO.Directory]::Move($cache, (Join-Path $case "old-cache"))
          [void] [IO.Directory]::CreateDirectory($ancestor)
          [IO.File]::WriteAllText($stable, "stable", [Text.UTF8Encoding]::new($false))
        }
        "head" {
          [IO.File]::WriteAllText((Join-Path $fixture.Repository "head-drift.txt"), "head-drift`n", [Text.UTF8Encoding]::new($false))
          [void] (Invoke-TestGit @("-C", $fixture.Repository, "add", "--", "head-drift.txt"))
          [void] (Invoke-TestGit @("-C", $fixture.Repository, "commit", "-m", "execution confirmation head drift"))
          [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard", "main"))
        }
        "status" { [IO.File]::WriteAllText($dirty, "dirty", [Text.UTF8Encoding]::new($false)) }
        "protected-coordinate" {
          $box.ValidatedFunction = ${function:Get-CleanupValidatedSubmission}
          $original = $box.ValidatedFunction
          $replacement = {
            param($innerLayout, $innerPath, $innerHead, $innerRoots)
            $value = & $original $innerLayout $innerPath $innerHead $innerRoots
            $value.State.PhysicalCommonGitDir = $value.State.PhysicalCommonGitDir + "\changed"
            return $value
          }.GetNewClosure()
          Set-Item -LiteralPath Function:\Get-CleanupValidatedSubmission -Value $replacement
        }
        "protected-identity" {
          $box.IdentityFunction = ${function:Get-CleanupIdentity}
          $original = $box.IdentityFunction
          $protectedPath = $state.CommonGitDir
          $replacement = {
            param($path)
            $value = & $original $path
            if ([string]::Equals([string] $path, $protectedPath, [StringComparison]::OrdinalIgnoreCase)) {
              return [pscustomobject]@{ VolumeSerial = [string] $value.VolumeSerial; FileId = "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF" }
            }
            return $value
          }.GetNewClosure()
          Set-Item -LiteralPath Function:\Get-CleanupIdentity -Value $replacement
        }
        "queue-binding" {
          $box.BindingFunction = ${function:Get-CleanupQueueBinding}
          $replacement = {
            param($innerLayout, $innerState, $innerRoots, $innerPlan)
            return [pscustomobject]@{ Kind = "pending"; Path = (Join-Path $innerLayout.PendingRoot "synthetic.json"); Record = [pscustomobject]@{ RequestId = [Guid]::NewGuid().ToString("D") } }
          }
          Set-Item -LiteralPath Function:\Get-CleanupQueueBinding -Value $replacement
        }
      }
    }.GetNewClosure()

    try {
      $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("cache", "zbuild") -BeforeDeleteTestHook $deleteHook -BeforeExecutionBlockRevalidationTestHook $revalidationHook
      Assert-TestEqual $result.Outcome "review" "$mode confirmation drift reviews"
      Assert-TestEqual $box.RevalidationCount 1 "$mode reaches first-entry execution-block confirmation exactly once"
      Assert-TestEqual $box.ObservedAttempted 1 "$mode confirmation observes exactly one attempted deletion"
      Assert-TestEqual $box.ObservedDeleted 0 "$mode confirmation observes zero successful deletions"
      Assert-TestTrue ([IO.File]::Exists($held)) "$mode leaves the failed ordinal-zero entry"
      Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "$mode creates no pending authority"
    } finally {
      if ($null -ne $box.ValidatedFunction) { Set-Item -LiteralPath Function:\Get-CleanupValidatedSubmission -Value $box.ValidatedFunction }
      if ($null -ne $box.IdentityFunction) { Set-Item -LiteralPath Function:\Get-CleanupIdentity -Value $box.IdentityFunction }
      if ($null -ne $box.BindingFunction) { Set-Item -LiteralPath Function:\Get-CleanupQueueBinding -Value $box.BindingFunction }
      Stop-TestHolder $box.Process
    }
    if ([IO.File]::Exists($dirty)) { [IO.File]::Delete($dirty) }
    Remove-TestGeneratedRoot $cache
    Remove-TestGeneratedRoot $zbuild
    Remove-TestWorktreeOrdinary $fixture
  }

  $proofCase = Join-Path $script:FixtureRoot "gate3-execution-confirm-reparse-proof"
  $proofLayout = New-TestLayout $proofCase
  $proofFixture = New-TestRepository $proofCase $proofLayout -IgnoreLines @("links/", "store/")
  Initialize-CleanupLayout $proofLayout
  $links = Join-Path $proofFixture.Worktree "links"
  $store = Join-Path $proofFixture.Worktree "store"
  $prefix = Join-Path $store "packages"
  [void] [IO.Directory]::CreateDirectory($links)
  [void] [IO.Directory]::CreateDirectory($prefix)
  $sourceBox = [pscustomobject]@{ Path = (New-TestDanglingJunction (Join-Path $links "package") (Join-Path $prefix "missing")) }
  $validated = Get-CleanupValidatedSubmission $proofLayout $proofFixture.Worktree $proofFixture.Head @("links", "store")
  $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
  Assert-TestTrue ($plan.Entries[0].Reparse) "reparse-proof fixture has a deterministic reparse ordinal zero"
  $binding = Get-CleanupQueueBinding $proofLayout $validated.State $validated.Roots $plan
  $failure = [pscustomobject]@{
    Status = "first_entry_blocked"; Origin = "delete_exact"; Index = 0; FailedEntry = $plan.Entries[0]
    NativeCode = 32; BlockClass = "sharing_violation"; AttemptedCount = 1; DeletedCount = 0
  }
  $proofHook = {
    param($state, $roots, $originalPlan, $originalBinding, $deletion)
    Remove-TestGeneratedRoot $sourceBox.Path
    $sourceBox.Path = New-TestDanglingJunction $sourceBox.Path (Join-Path $prefix "other-missing")
  }.GetNewClosure()
  $reason = $null
  try {
    [void] (Confirm-CleanupFirstEntryExecutionBlock $proofLayout $validated.State $validated.Roots $plan $binding $failure $proofHook)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $reason = $_.Exception.ReasonCode
  }
  Assert-TestTrue ($null -ne $reason) "reparse-proof drift is rejected by fresh confirmation"
  Assert-TestEqual @([IO.Directory]::GetFiles($proofLayout.PendingRoot, "*.json")).Count 0 "reparse-proof drift creates no pending authority"
  Remove-TestGeneratedRoot $sourceBox.Path
  Remove-TestGeneratedRoot $links
  Remove-TestGeneratedRoot $store
  Remove-TestWorktreeOrdinary $proofFixture
}

Invoke-CleanupTestCase "Gate3 dangling proof drift after access probe stops before source deletion" {
  foreach ($mode in @("target-appearance", "source-retarget", "containing-root-replacement", "prefix-replacement")) {
    $case = Join-Path $script:FixtureRoot ("gate3-dangling-post-probe-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout -IgnoreLines @("links/", "store/")
    $links = Join-Path $fixture.Worktree "links"
    $store = Join-Path $fixture.Worktree "store"
    $prefix = Join-Path $store "packages"
    $target = Join-Path $prefix "missing"
    [void] [IO.Directory]::CreateDirectory($links)
    [void] [IO.Directory]::CreateDirectory($prefix)
    $sourceBox = [pscustomobject]@{ Path = (New-TestDanglingJunction (Join-Path $links "package") $target) }
    $hook = {
      param($state, $plan)
      switch ($mode) {
        "target-appearance" { [void] [IO.Directory]::CreateDirectory($target) }
        "source-retarget" {
          Remove-TestGeneratedRoot $sourceBox.Path
          $sourceBox.Path = New-TestDanglingJunction $sourceBox.Path (Join-Path $prefix "other-missing")
        }
        "containing-root-replacement" {
          Remove-TestGeneratedRoot $store
          [void] [IO.Directory]::CreateDirectory($prefix)
        }
        "prefix-replacement" {
          [IO.Directory]::Delete($prefix)
          [void] [IO.Directory]::CreateDirectory($prefix)
        }
      }
    }.GetNewClosure()

    $before = Get-TestRepositorySnapshot $fixture
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("links", "store") -BeforeDeleteTestHook $hook
    Assert-TestEqual $result.Outcome "review" "$mode is observed as post-probe uncertainty"
    Assert-TestTrue (Test-CleanupPathExists $sourceBox.Path) "$mode leaves the source junction present"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "$mode leaves the worktree physically present"
    $after = Get-TestRepositorySnapshot $fixture
    Assert-TestEqual $after.Registrations $before.Registrations "$mode never invokes Git removal"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "$mode creates no retry authority"
    Remove-TestGeneratedRoot $sourceBox.Path
    Remove-TestGeneratedRoot $links
    Remove-TestGeneratedRoot $store
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate2 changed state moves pending request to review untouched" {
  $case = Join-Path $script:FixtureRoot "gate2-review"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  $ready = Join-Path $case "holder.ready"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "state-change fixture queued"
  } finally {
    Stop-TestHolder $holder
  }
  $dirty = Join-Path $fixture.Worktree "ordinary-untracked.txt"
  [IO.File]::WriteAllText($dirty, "changed", [Text.UTF8Encoding]::new($false))
  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 20 "changed-state drain exits review"
  Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "changed target remains"
  Assert-TestTrue ([IO.File]::Exists($dirty)) "ordinary untracked evidence remains"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 1 "request moved to review"
  [IO.File]::Delete($dirty)
  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate2 bound direct retry reviews a changed no-follow topology before deletion" {
  $case = Join-Path $script:FixtureRoot "gate2-direct-review"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  $ready = Join-Path $case "holder.ready"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "direct-review fixture queued"
  } finally {
    Stop-TestHolder $holder
  }

  $external = Join-Path $case "external-target"
  [void] [IO.Directory]::CreateDirectory($external)
  $sentinel = Join-Path $external "sentinel.txt"
  [IO.File]::WriteAllText($sentinel, "outside", [Text.UTF8Encoding]::new($false))
  $junction = Join-Path $build "escape"
  [void] (New-Item -ItemType Junction -Path $junction -Target $external)
  $retry = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $retry.Outcome "review" "bound retry moves changed topology to review"
  Assert-TestEqual $retry.RequestId $queued.RequestId "bound retry preserves request ID"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "bound request leaves pending"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 1 "bound request enters review"
  Assert-TestTrue ([IO.File]::Exists($held)) "complete preflight prevented partial deletion"
  Assert-TestEqual ([IO.File]::ReadAllText($sentinel)) "outside" "escaping target remains untouched"
  Remove-TestGeneratedRoot $junction
  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate2 reused path with changed admin identity moves pending request to review" {
  $case = Join-Path $script:FixtureRoot "gate2-identity-review"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $held = Join-Path $build "held.bin"
  $ready = Join-Path $case "holder.ready"
  [IO.File]::WriteAllText($held, "held", [Text.UTF8Encoding]::new($false))
  $holder = $null
  try {
    $holder = Start-TestHolder $held $ready
    $queued = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "identity-review fixture queued"
  } finally {
    Stop-TestHolder $holder
  }

  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
  $blockerPath = Join-Path $layout.PoolRoot "identity-blocker\worktree"
  $blockerBranch = "identity-blocker-" + [Guid]::NewGuid().ToString("N")
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($blockerPath))
  [void] (Invoke-TestGit @("--git-dir", $fixture.CommonGitDir, "worktree", "add", "-b", $blockerBranch, $blockerPath, $fixture.Head))
  $replacementBranch = "identity-replacement-" + [Guid]::NewGuid().ToString("N")
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($fixture.Worktree))
  [void] (Invoke-TestGit @("--git-dir", $fixture.CommonGitDir, "worktree", "add", "-b", $replacementBranch, $fixture.Worktree, $fixture.Head))

  $child = Invoke-FreshChildDrain $case $layout
  Assert-TestEqual $child.ExitCode 20 "reused identity drain exits review"
  Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "replacement worktree remains untouched"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "identity-changed request leaves pending"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 1 "identity-changed request enters review"
  [void] (Invoke-TestGit @("--git-dir", $fixture.CommonGitDir, "worktree", "remove", $fixture.Worktree))
  [void] (Invoke-TestGit @("--git-dir", $fixture.CommonGitDir, "worktree", "remove", $blockerPath))
}

Invoke-CleanupTestCase "Gate3 outside-pool and primary targets refuse" {
  $case = Join-Path $script:FixtureRoot "gate3-boundary"
  $layout = New-TestLayout $case
  $outsideLayout = New-CleanupInternalLayout (Join-Path $case "other-pool") (Join-Path $case "other-pool\.cleanup") (Join-Path $case "other-pool\.cleanup\cleanup.lock") $script:GitPath
  $fixture = New-TestRepository $case $outsideLayout
  $outside = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $outside.Outcome "refused" "outside-pool target refuses"
  Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "outside target untouched"
  Remove-TestWorktreeOrdinary $fixture

  $primary = Join-Path $layout.PoolRoot "primary"
  [void] (Invoke-TestGit @("init", "-b", "main", $primary))
  [void] (Invoke-TestGit @("-C", $primary, "config", "user.email", "cp019@example.invalid"))
  [void] (Invoke-TestGit @("-C", $primary, "config", "user.name", "CP019 Test"))
  [IO.File]::WriteAllText((Join-Path $primary "tracked.txt"), "primary", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $primary, "add", "tracked.txt"))
  [void] (Invoke-TestGit @("-C", $primary, "commit", "-m", "primary"))
  $head = (Invoke-TestGit @("-C", $primary, "rev-parse", "HEAD")).Stdout.Trim()
  $primaryResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $primary -ExpectedHead $head
  Assert-TestEqual $primaryResult.Outcome "refused" "primary target refuses"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $primary "tracked.txt"))) "primary bytes untouched"
}

Invoke-CleanupTestCase "Gate3 target and queue runtime must be disjoint before layout mutation" {
  foreach ($kind in @("equal", "beneath", "encloses")) {
    $case = Join-Path $script:FixtureRoot ("gate3-target-queue-" + $kind)
    $pool = Join-Path $case "pool"
    switch ($kind) {
      "equal" {
        $target = Join-Path $pool "target"
        $queue = $target
      }
      "beneath" {
        $queue = Join-Path $pool "runtime"
        $target = Join-Path $queue "child\worktree"
      }
      "encloses" {
        $target = Join-Path $pool "target"
        $queue = Join-Path $target ".cleanup"
      }
    }
    $layout = New-CleanupInternalLayout $pool $queue (Join-Path $queue "cleanup.lock") $script:GitPath
    $fixture = New-TestRepository $case $layout -WorktreePath $target
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $result.Outcome "refused" "$kind target/queue overlap refuses"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $fixture.Worktree "tracked.txt"))) "$kind target remains byte-present"
    Assert-TestTrue (-not [IO.Directory]::Exists($layout.PendingRoot)) "$kind refusal occurs before queue layout creation"
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate3 common and admin directories cannot overlap queue runtime" {
  $case = Join-Path $script:FixtureRoot "gate3-protected-queue-overlap"
  $pool = Join-Path $case "pool"
  $baseQueue = Join-Path $pool "base-runtime"
  $baseLayout = New-CleanupInternalLayout $pool $baseQueue (Join-Path $baseQueue "cleanup.lock") $script:GitPath
  $fixture = New-TestRepository $case $baseLayout -RepositoryPath (Join-Path $pool "primary")

  $commonQueue = Join-Path $fixture.CommonGitDir "cp019-queue"
  $commonLayout = New-CleanupInternalLayout $pool $commonQueue (Join-Path $commonQueue "cleanup.lock") $script:GitPath
  $commonResult = Invoke-CleanupInternal -Layout $commonLayout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $commonResult.Outcome "refused" "common Git directory overlapping queue refuses"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $fixture.Worktree "tracked.txt"))) "common-overlap target remains untouched"
  Remove-TestGeneratedRoot $commonQueue

  $admin = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $adminQueue = Join-Path $admin "cp019-queue"
  $adminLayout = New-CleanupInternalLayout $pool $adminQueue (Join-Path $adminQueue "cleanup.lock") $script:GitPath
  $adminResult = Invoke-CleanupInternal -Layout $adminLayout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $adminResult.Outcome "refused" "linked admin directory overlapping queue refuses"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $fixture.Worktree "tracked.txt"))) "admin-overlap target remains untouched"
  Remove-TestGeneratedRoot $adminQueue
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 linked admin outside common worktrees directory refuses" {
  $case = Join-Path $script:FixtureRoot "gate3-admin-location"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $control = Join-Path $fixture.Worktree ".git"
  $controlText = [IO.File]::ReadAllText($control)
  $controlAttributes = [IO.File]::GetAttributes($control)
  $admin = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $rogue = Join-Path $layout.PoolRoot "rogue-admin"
  [void] [IO.Directory]::CreateDirectory($rogue)
  foreach ($directory in [IO.Directory]::EnumerateDirectories($admin, "*", [IO.SearchOption]::AllDirectories)) {
    $relative = [IO.Path]::GetRelativePath($admin, $directory)
    [void] [IO.Directory]::CreateDirectory((Join-Path $rogue $relative))
  }
  foreach ($file in [IO.Directory]::EnumerateFiles($admin, "*", [IO.SearchOption]::AllDirectories)) {
    $relative = [IO.Path]::GetRelativePath($admin, $file)
    [IO.File]::Copy($file, (Join-Path $rogue $relative))
  }
  [IO.File]::WriteAllText((Join-Path $rogue "commondir"), ($fixture.CommonGitDir.Replace("\", "/") + "`n"), [Text.UTF8Encoding]::new($false))
  [IO.File]::SetAttributes($control, [IO.FileAttributes]::Normal)
  [IO.File]::WriteAllText($control, ("gitdir: " + $rogue.Replace("\", "/") + "`n"), [Text.UTF8Encoding]::new($false))
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $result.Outcome "refused" "admin outside common worktrees refuses"
    Assert-TestTrue $result.Message.Contains("strict descendant") "refusal is the linked-admin location invariant"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $fixture.Worktree "tracked.txt"))) "rogue-admin target remains untouched"
  } finally {
    if ([IO.Directory]::Exists($fixture.Worktree)) {
      [IO.File]::WriteAllText($control, $controlText, [Text.UTF8Encoding]::new($false))
      [IO.File]::SetAttributes($control, $controlAttributes)
    }
    if ([IO.Directory]::Exists($rogue)) { [IO.Directory]::Delete($rogue, $true) }
  }
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 linked admin directory: a junction in it refuses before any deletion, its gitdir must name this checkout, and ordinary admin content removes" {
  $case = Join-Path $script:FixtureRoot "gate3-admin-tree"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  $adminText = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $admin = Get-CanonicalCleanupPath $adminText -RequireAbsolute
  $outside = Join-Path $case "outside"
  [void] [IO.Directory]::CreateDirectory((Join-Path $outside "inner"))
  [IO.File]::WriteAllText((Join-Path $outside "sentinel.txt"), "keep me", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $outside "inner\second.txt"), "keep me too", [Text.UTF8Encoding]::new($false))
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $extra = Join-Path $admin "hl-extra"
  [void] [IO.Directory]::CreateDirectory($extra)
  [IO.File]::WriteAllText((Join-Path $extra "note.txt"), "admin metadata", [Text.UTF8Encoding]::new($false))
  Assert-TestEqual (Get-TestSubmissionRefusalReason $layout $fixture.Worktree $fixture.Head) "none" "an extra ordinary directory in the admin directory is admitted"

  # Git's recursive removal of the admin directory deletes through a junction in it.
  $junction = Join-Path $extra "outside-junction"
  [void] (New-Item -ItemType Junction -Path $junction -Target $outside)
  try {
    Assert-TestEqual (Get-TestSubmissionRefusalReason $layout $fixture.Worktree $fixture.Head) "reparse_point_in_worktree_admin" "a junction nested in the admin directory refuses"
    $refused = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $refused.Outcome "refused" "cleanup with an admin junction refuses"
    Assert-TestTrue $refused.Message.Contains("hl-extra") "the refusal names the junction's place"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $build "generated.bin"))) "no generated entry was deleted"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "the checkout remains"
    Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the junction's target after the refusal"
  } finally {
    $code = [Acf.WorktreeCleanup.Native]::DeleteExact($junction, $true)
    if ($code -ne 0) { throw "Unable to remove the admin junction fixture (Win32 $code)." }
  }

  # The admin directory inspected must be the one Git selects: its gitdir names this checkout.
  $peer = Join-Path $layout.PoolRoot "project\repo\peer-admin\worktree"
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($peer))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "worktree", "add", "-b", "peer-admin", $peer))
  $peerAdmin = (Invoke-TestGit @("-C", $peer, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $control = Join-Path $fixture.Worktree ".git"
  $controlText = [IO.File]::ReadAllText($control)
  $controlAttributes = [IO.File]::GetAttributes($control)
  [IO.File]::SetAttributes($control, [IO.FileAttributes]::Normal)
  [IO.File]::WriteAllText($control, ("gitdir: " + $peerAdmin.Replace("\", "/") + "`n"), [Text.UTF8Encoding]::new($false))
  try {
    Assert-TestEqual (Get-TestSubmissionRefusalReason $layout $fixture.Worktree $fixture.Head) "worktree_admin_unbound" "a checkout whose .git names a peer's admin directory refuses"
    $unbound = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $unbound.Outcome "refused" "cleanup of an unbound admin directory refuses"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $build "generated.bin"))) "the unbound refusal deleted nothing"
  } finally {
    [IO.File]::WriteAllText($control, $controlText, [Text.UTF8Encoding]::new($false))
    [IO.File]::SetAttributes($control, $controlAttributes)
  }

  # Git 2.48+ --relative-paths writes the gitdir path relative to the admin directory; it binds.
  $relative = Join-Path $layout.PoolRoot "project\repo\relative-admin\worktree"
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($relative))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "worktree", "add", "--relative-paths", "-b", "relative-admin", $relative))
  $relativeAdminText = (Invoke-TestGit @("-C", $relative, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $relativeAdmin = Get-CanonicalCleanupPath $relativeAdminText -RequireAbsolute
  Assert-TestTrue ([IO.File]::ReadAllText((Join-Path $relativeAdmin "gitdir")).StartsWith("../", [StringComparison]::Ordinal)) "instrument: Git wrote a relative gitdir path"
  $relativeResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $relative -ExpectedHead $fixture.Head
  Assert-TestEqual $relativeResult.Outcome "removed" "a relative-path linked checkout is removed"
  Assert-TestTrue (-not [IO.Directory]::Exists($relative) -and -not [IO.Directory]::Exists($relativeAdmin)) "the relative-path checkout and its admin directory are gone"

  $before = Get-TestRepositorySnapshot $fixture
  $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $removed
  Assert-TestTrue (-not [IO.Directory]::Exists($admin)) "Git removed the admin directory with its extra ordinary content"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the former junction target after removal"
  $registrations = Get-CleanupRegistrationSnapshot $fixture.CommonGitDir
  $remaining = @(foreach ($registration in $registrations) { Get-CanonicalCleanupPath $registration.Path -RequireAbsolute })
  Assert-TestTrue ($remaining -contains $peer) "the peer stays registered"
  Assert-TestTrue (-not ($remaining -contains $fixture.Worktree) -and -not ($remaining -contains $relative)) "the removed checkouts are no longer registered"
  Remove-TestWorktreeOrdinary ([pscustomobject]@{ Worktree = $peer; CommonGitDir = $fixture.CommonGitDir })
}

Invoke-CleanupTestCase "Gate3 long path: a junction over 260 characters in the linked admin directory refuses before any deletion; ordinary content there is removed" -SkipReason $script:LongPathSkipReason {
  # With core.longpaths Git's removal reaches this depth of the admin directory, and through a
  # junction there it deletes the target's files; without it, Git stopped at the length.
  $case = Join-Path $script:FixtureRoot "gate3-admin-longpath"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  $adminText = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $admin = Get-CanonicalCleanupPath $adminText -RequireAbsolute
  $outside = Join-Path $case "outside"
  [void] [IO.Directory]::CreateDirectory((Join-Path $outside "inner"))
  [IO.File]::WriteAllText((Join-Path $outside "sentinel.txt"), "keep me", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $outside "inner\second.txt"), "keep me too", [Text.UTF8Encoding]::new($false))
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $deep = Join-Path $admin (Get-TestLongRelative $admin 270)
  [void] [IO.Directory]::CreateDirectory($deep)
  [IO.File]::WriteAllText((Join-Path $deep "note.txt"), "admin metadata", [Text.UTF8Encoding]::new($false))
  $junction = Join-Path $deep "outside-junction"
  [void] (New-Item -ItemType Junction -Path $junction -Target $outside)
  Assert-TestTrue ($junction.Length -gt 260) "the admin junction lies beyond 260 characters"
  try {
    Assert-TestEqual (Get-TestSubmissionRefusalReason $layout $fixture.Worktree $fixture.Head) "reparse_point_in_worktree_admin" "a long-path junction in the admin directory refuses"
    $refused = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $refused.Outcome "refused" "cleanup with a long-path admin junction refuses"
    Assert-TestTrue $refused.Message.Contains("outside-junction") "the refusal names the junction"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $build "generated.bin"))) "no generated entry was deleted"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "the checkout remains"
    Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the admin junction's target after the refusal"
  } finally {
    $code = [Acf.WorktreeCleanup.Native]::DeleteExact($junction, $true)
    if ($code -ne 0) { throw "Unable to remove the admin junction fixture (Win32 $code)." }
  }

  $before = Get-TestRepositorySnapshot $fixture
  $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $removed
  Assert-TestTrue (-not [IO.Directory]::Exists($admin)) "Git removed the admin directory with its long-path content"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the former junction target after removal"
}

Invoke-CleanupTestCase "Gate3 current-directory and changed-HEAD refusals" {
  $case = Join-Path $script:FixtureRoot "gate3-cwd-head"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $priorLocation = Get-Location
  $priorCurrent = [Environment]::CurrentDirectory
  try {
    Set-Location -LiteralPath $fixture.Worktree
    [Environment]::CurrentDirectory = $fixture.Worktree
    $cwdResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $cwdResult.Outcome "refused" "in-target cwd refuses"
  } finally {
    Set-Location -LiteralPath $priorLocation.ProviderPath
    [Environment]::CurrentDirectory = $priorCurrent
  }
  $wrong = ("0" * $fixture.Head.Length)
  $headResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $wrong
  Assert-TestEqual $headResult.Outcome "refused" "changed expected HEAD refuses"
  Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "refusal target untouched"
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 junction-alias current directory resolves physically inside target" {
  $case = Join-Path $script:FixtureRoot "gate3-cwd-alias"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $alias = Join-Path $case "worktree-alias"
  [void] (New-Item -ItemType Junction -Path $alias -Target $fixture.Worktree)
  $priorLocation = Get-Location
  $priorCurrent = [Environment]::CurrentDirectory
  try {
    Set-Location -LiteralPath $alias
    [Environment]::CurrentDirectory = $alias
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $result.Outcome "refused" "physical cwd alias into target refuses"
    Assert-TestTrue $result.Message.Contains("alias") "physical-alias refusal is explicit"
  } finally {
    Set-Location -LiteralPath $priorLocation.ProviderPath
    [Environment]::CurrentDirectory = $priorCurrent
  }
  Remove-TestGeneratedRoot $alias
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 case-sensitive generated directory is an explicit refusal" {
  $case = Join-Path $script:FixtureRoot "gate3-case-sensitive"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $enable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $build, "enable") $script:ScratchBase
  if ($enable.ExitCode -ne 0) { throw "Required case-sensitive fixture could not be enabled: $($enable.Stderr)$($enable.Stdout)" }
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $result.Outcome "refused" "case-sensitive generated directory refuses"
    Assert-TestTrue ([IO.Directory]::Exists($build)) "case-sensitive fixture remains untouched"
  } finally {
    $disable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $build, "disable") $script:ScratchBase
    if ($disable.ExitCode -ne 0) { throw "Case-sensitive fixture could not be disabled safely." }
  }
  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 whole-worktree inventory refuses case-sensitive tracked directories with zero or other roots" {
  foreach ($mode in @("zero-roots", "root-elsewhere")) {
    $case = Join-Path $script:FixtureRoot ("gate3-case-whole-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout
    [void] (Invoke-TestGit @("-C", $fixture.Worktree, "config", "core.ignorecase", "false"))
    $caseDirectory = Join-Path $fixture.Worktree "CaseSensitiveTracked"
    [void] [IO.Directory]::CreateDirectory($caseDirectory)
    $enable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $caseDirectory, "enable") $script:ScratchBase
    if ($enable.ExitCode -ne 0) { throw "Required whole-worktree case-sensitive fixture could not be enabled: $($enable.Stderr)$($enable.Stdout)" }
    [IO.File]::WriteAllText((Join-Path $caseDirectory "name.txt"), "lower", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $caseDirectory "Name.txt"), "upper", [Text.UTF8Encoding]::new($false))
    [void] (Invoke-TestGit @("-C", $fixture.Worktree, "add", "--", "CaseSensitiveTracked/name.txt", "CaseSensitiveTracked/Name.txt"))
    [void] (Invoke-TestGit @("-C", $fixture.Worktree, "commit", "-m", "case-distinct tracked fixture"))
    $fixture.Head = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
    $trackedNames = @(ConvertFrom-CleanupNulList (Invoke-TestGit @("-C", $fixture.Worktree, "ls-files", "-z", "--", "CaseSensitiveTracked")).Stdout)
    Assert-TestEqual $trackedNames.Count 2 "$mode fixture contains two case-distinct tracked names"
    $beforeIdentity = Get-CleanupIdentity $caseDirectory
    $roots = @()
    if ($mode -eq "root-elsewhere") {
      $build = Join-Path $fixture.Worktree "build"
      [void] [IO.Directory]::CreateDirectory($build)
      [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
      $roots = @("build")
    }
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot $roots
    Assert-TestEqual $result.Outcome "refused" "$mode case-sensitive tracked directory refuses"
    Assert-TestTrue ($result.Message.Contains("case-sensitive")) "$mode refusal is the whole-worktree case contract"
    Assert-TestTrue (Test-CleanupIdentityEqual $beforeIdentity (Get-CleanupIdentity $caseDirectory)) "$mode case-sensitive directory remains identity-exact"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $caseDirectory "name.txt"))) "$mode lowercase tracked name remains"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $caseDirectory "Name.txt"))) "$mode uppercase tracked name remains"
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate3 DOS short-name capability and root-alias refusal boundary" {
  $case = Join-Path $script:FixtureRoot "gate3-dos-alias"
  [void] [IO.Directory]::CreateDirectory($case)
  $probe = Join-Path $case "LongAliasCapabilityDirectoryForCp019"
  [void] [IO.Directory]::CreateDirectory($probe)
  $shortProbe = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($probe)
  $hasShortAlias = -not [string]::Equals(
    (Get-CanonicalCleanupPath $probe -RequireAbsolute),
    (Get-CanonicalCleanupPath $shortProbe -RequireAbsolute),
    [StringComparison]::OrdinalIgnoreCase
  )

  Assert-TestTrue (Test-CleanupDosCoordinateEqual "C:\fixture\LongGeneratedDirectory" "c:\fixture\LongGeneratedDirectory") "pure DOS-coordinate predicate accepts ordinary case folding"
  Assert-TestTrue (-not (Test-CleanupDosCoordinateEqual "C:\fixture\LONGGE~1" "C:\fixture\LongGeneratedDirectory")) "pure DOS-coordinate predicate rejects alternate short spelling"
  $identity = [Acf.WorktreeCleanup.NativeIdentity]::new()
  $identity.VolumeSerial = "0000000000000001"
  $identity.FileId = "00000000000000000000000000000001"
  Assert-TestTrue (Test-CleanupRootCoordinateConflict "\\?\Volume{00000000-0000-0000-0000-000000000001}\root" $identity "\\?\Volume{00000000-0000-0000-0000-000000000001}\root" $identity) "pure physical/identity predicate refuses duplicate root coordinates"

  if ($hasShortAlias) {
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout -IgnoreLines @("/*/")
    $longName = "LongTrackedDirectoryAliasedByDosName"
    $primaryDirectory = Join-Path $fixture.Repository $longName
    [void] [IO.Directory]::CreateDirectory($primaryDirectory)
    [IO.File]::WriteAllText((Join-Path $primaryDirectory "tracked.bin"), "tracked", [Text.UTF8Encoding]::new($false))
    [void] (Invoke-TestGit @("-C", $fixture.Repository, "add", "-f", "--", ($longName + "/tracked.bin")))
    [void] (Invoke-TestGit @("-C", $fixture.Repository, "commit", "-m", "tracked short-alias target"))
    [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard", "main"))
    $fixture.Head = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
    $longDirectory = Join-Path $fixture.Worktree $longName
    $shortDirectory = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($longDirectory)
    $shortLeaf = [IO.Path]::GetFileName($shortDirectory)
    Assert-TestTrue (-not [string]::Equals($shortLeaf, $longName, [StringComparison]::OrdinalIgnoreCase)) "volume exposes a real short leaf for the integration fixture"
    $before = Get-CleanupIdentity $longDirectory

    $aliased = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @($shortLeaf)
    Assert-TestEqual $aliased.Outcome "refused" "short root alias to broadly ignored tracked content refuses"
    Assert-TestTrue $aliased.Message.Contains("DOS/8.3") "short-root integration refusal is the DOS-coordinate gate"
    Assert-TestTrue (Test-CleanupIdentityEqual $before (Get-CleanupIdentity $longDirectory)) "short-root refusal preserves tracked-directory identity"

    $duplicate = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @($longName, $shortLeaf)
    Assert-TestEqual $duplicate.Outcome "refused" "long plus short duplicate roots refuse"
    Assert-TestTrue (Test-CleanupIdentityEqual $before (Get-CleanupIdentity $longDirectory)) "duplicate-root refusal preserves identity"
    $script:ShortAliasCapability = "available: real short-root and long+short duplicate integrations refused"
    Remove-TestWorktreeOrdinary $fixture
  } else {
    $script:ShortAliasCapability = "unavailable: GetShortPathNameW returned the ordinary coordinate; pure coordinate/identity refusals passed"
    Assert-TestEqual (Get-CanonicalCleanupPath $shortProbe -RequireAbsolute) (Get-CanonicalCleanupPath $probe -RequireAbsolute) "real capability probe explicitly confirms no exposed 8.3 alias"
  }
}

Invoke-CleanupTestCase "Gate3 modified, staged, and ordinary-untracked content refuse" {
  foreach ($kind in @("modified", "staged", "untracked")) {
    $case = Join-Path $script:FixtureRoot ("gate3-dirt-" + $kind)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout
    switch ($kind) {
      "modified" { [IO.File]::AppendAllText((Join-Path $fixture.Worktree "tracked.txt"), "modified`n") }
      "staged" {
        [IO.File]::WriteAllText((Join-Path $fixture.Worktree "staged.txt"), "staged", [Text.UTF8Encoding]::new($false))
        [void] (Invoke-TestGit @("-C", $fixture.Worktree, "add", "staged.txt"))
      }
      "untracked" { [IO.File]::WriteAllText((Join-Path $fixture.Worktree "untracked.txt"), "untracked", [Text.UTF8Encoding]::new($false)) }
    }
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $result.Outcome "refused" "$kind content refuses"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "$kind target untouched"
    switch ($kind) {
      "modified" { [void] (Invoke-TestGit @("-C", $fixture.Worktree, "restore", "--", "tracked.txt")) }
      "staged" {
        [void] (Invoke-TestGit @("-C", $fixture.Worktree, "restore", "--staged", "--", "staged.txt"))
        [IO.File]::Delete((Join-Path $fixture.Worktree "staged.txt"))
      }
      "untracked" { [IO.File]::Delete((Join-Path $fixture.Worktree "untracked.txt")) }
    }
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate3 conflicted content refuses" {
  $case = Join-Path $script:FixtureRoot "gate3-conflict"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  [IO.File]::WriteAllText((Join-Path $fixture.Repository "tracked.txt"), "main`n", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "add", "tracked.txt"))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "commit", "-m", "main change"))
  [IO.File]::WriteAllText((Join-Path $fixture.Worktree "tracked.txt"), "linked`n", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "add", "tracked.txt"))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "commit", "-m", "linked change"))
  $fixture.Head = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "merge", "main" ) @(0, 1))
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $result.Outcome "refused" "conflicted index refuses"
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "merge", "--abort"))
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 skip-worktree and assume-unchanged tracked state refuse" {
  $case = Join-Path $script:FixtureRoot "gate3-hidden-index-state"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "update-index", "--skip-worktree", "tracked.txt"))
  $skip = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $skip.Outcome "refused" "skip-worktree state refuses"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $fixture.Worktree "tracked.txt"))) "skip-worktree target remains untouched"
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "update-index", "--no-skip-worktree", "tracked.txt"))

  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "update-index", "--assume-unchanged", "tracked.txt"))
  $assume = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $assume.Outcome "refused" "assume-unchanged state refuses"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $fixture.Worktree "tracked.txt"))) "assume-unchanged target remains untouched"
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "update-index", "--no-assume-unchanged", "tracked.txt"))
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 unknown empty directory is found by no-follow metadata inventory" {
  $case = Join-Path $script:FixtureRoot "gate3-empty-residual"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $empty = Join-Path $fixture.Worktree "unknown-empty"
  [void] [IO.Directory]::CreateDirectory($empty)
  $identity = Get-CleanupIdentity $empty
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $result.Outcome "refused" "unknown empty directory refuses"
  Assert-TestTrue ([IO.Directory]::Exists($empty)) "unknown empty directory remains"
  Assert-TestTrue (Test-CleanupIdentityEqual $identity (Get-CleanupIdentity $empty)) "unknown empty directory identity is unchanged"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "empty residual creates no retry record"
  [IO.Directory]::Delete($empty)
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 read-only generated entry refuses before deleting any root" {
  $case = Join-Path $script:FixtureRoot "gate3-read-only-preflight"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build-a/", "build-b/")
  $rootA = Join-Path $fixture.Worktree "build-a"
  $rootB = Join-Path $fixture.Worktree "build-b"
  [void] [IO.Directory]::CreateDirectory($rootA)
  [void] [IO.Directory]::CreateDirectory($rootB)
  $fileA = Join-Path $rootA "deletable.bin"
  $fileB = Join-Path $rootB "read-only.bin"
  [IO.File]::WriteAllText($fileA, "a", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($fileB, "b", [Text.UTF8Encoding]::new($false))
  [IO.File]::SetAttributes($fileB, [IO.FileAttributes]::ReadOnly)
  try {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build-a", "build-b")
    Assert-TestEqual $result.Outcome "refused" "read-only preflight refuses"
    Assert-TestTrue ([IO.File]::Exists($fileA)) "earlier sortable root remains undeleted"
    Assert-TestTrue ([IO.File]::Exists($fileB)) "read-only entry remains undeleted"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "read-only refusal is not retry authority"
  } finally {
    if ([IO.File]::Exists($fileB)) { [IO.File]::SetAttributes($fileB, [IO.FileAttributes]::Normal) }
  }
  Remove-TestGeneratedRoot $rootA
  Remove-TestGeneratedRoot $rootB
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 unknown ignored and tracked-under-root content refuse" {
  $case = Join-Path $script:FixtureRoot "gate3-residual"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("build/", "other/")
  [void] [IO.Directory]::CreateDirectory((Join-Path $fixture.Worktree "build"))
  [void] [IO.Directory]::CreateDirectory((Join-Path $fixture.Worktree "other"))
  [IO.File]::WriteAllText((Join-Path $fixture.Worktree "other\unknown.bin"), "unknown", [Text.UTF8Encoding]::new($false))
  $unknown = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $unknown.Outcome "refused" "unknown ignored residual refuses"
  Remove-TestGeneratedRoot (Join-Path $fixture.Worktree "other")
  Remove-TestGeneratedRoot (Join-Path $fixture.Worktree "build")
  Remove-TestWorktreeOrdinary $fixture

  $case2 = Join-Path $script:FixtureRoot "gate3-tracked-root"
  $layout2 = New-TestLayout $case2
  $fixture2 = New-TestRepository $case2 $layout2
  [void] [IO.Directory]::CreateDirectory((Join-Path $fixture2.Repository "build"))
  [IO.File]::WriteAllText((Join-Path $fixture2.Repository "build\tracked.bin"), "tracked", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $fixture2.Repository, "add", "-f", "build/tracked.bin"))
  [void] (Invoke-TestGit @("-C", $fixture2.Repository, "commit", "-m", "tracked under ignored root"))
  [void] (Invoke-TestGit @("-C", $fixture2.Worktree, "reset", "--hard", "main"))
  $fixture2.Head = (Invoke-TestGit @("-C", $fixture2.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
  $tracked = Invoke-CleanupInternal -Layout $layout2 -WorktreePath $fixture2.Worktree -ExpectedHead $fixture2.Head -GeneratedRoot @("build")
  Assert-TestEqual $tracked.Outcome "refused" "tracked path under root refuses"
  Remove-TestWorktreeOrdinary $fixture2
}

# Git reads the tracked files through such a junction, so status stays clean and Git's removal
# would delete them at the target, outside the checkout. Only the inventory's check stops it.
foreach ($trackedJunctionRow in @("short", "long")) {
  $trackedJunctionPlace = if ($trackedJunctionRow -eq "short") { "at a short path" } else { "beyond 260 characters" }
  Invoke-CleanupTestCase "Gate3 a junction in place of a tracked directory $trackedJunctionPlace refuses tracked_ancestor_reparse; the real directory is removed" {
    $row = $trackedJunctionRow
    if ($row -eq "short") {
      $case = Join-Path $script:FixtureRoot "gate3-tracked-junction-short"
      $layout = New-TestLayout $case
      $fixture = New-TestRepository $case $layout
      $directory = Add-TestTrackedTree $fixture
      $generated = Join-Path $fixture.Worktree "build\generated.bin"
      [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($generated))
      [IO.File]::WriteAllText($generated, "generated", [Text.UTF8Encoding]::new($false))
    } else {
      $case = Join-Path $script:FixtureRoot "gate3-tracked-junction-long"
      $long = New-TestLongTrackedFixture $case 270 300
      $layout = $long.Layout
      $fixture = $long.Fixture
      $directory = $long.LongDirectory
      $generated = $long.Generated
      Assert-TestTrue ($directory.Length -gt 260) "long row: the replaced tracked directory lies beyond 260 characters"
    }

    # The tracked directory moves outside the checkout with its checked-out bytes, and a junction takes its place.
    $outside = Join-Path $case "outside-tracked"
    [IO.Directory]::Move($directory, $outside)
    [void] (New-Item -ItemType Junction -Path $directory -Target $outside)
    $outsideBefore = Get-TestRootLinkTargetEvidence $outside
    Assert-TestTrue (((Get-CleanupAttributes $directory) -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) "$row instrument: the tracked directory's place holds a junction"
    $status = Invoke-TestGit @("-c", "core.longpaths=true", "-C", $fixture.Worktree, "status", "--porcelain", "--untracked-files=all")
    Assert-TestEqual $status.Stdout "" "$row instrument: Git with core.longpaths reads the tracked files through the junction and reports the checkout clean"

    $before = Get-TestRepositorySnapshot $fixture
    $refused = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $refused.Outcome "refused" "$row junction in place of a tracked directory refuses"
    Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "$row the junction's target after the refusal"
    Assert-TestTrue (Test-CleanupPathExists $directory) "$row the junction remains"
    Assert-TestTrue ([IO.File]::Exists($generated)) "$row the refusal deleted no generated entry"
    Assert-TestEqual (Get-TestRepositorySnapshot $fixture).Registrations $before.Registrations "$row the registration remains"
    Assert-TestEqual (Get-TestSubmissionRefusalReason $layout $fixture.Worktree $fixture.Head) "tracked_ancestor_reparse" "$row refusal reason"

    # The confusable: the same checkout with the real tracked directory back in place is removed.
    $code = [Acf.WorktreeCleanup.Native]::DeleteExact($directory, $true)
    if ($code -ne 0) { throw "Unable to remove the tracked-directory junction fixture (Win32 $code)." }
    [IO.Directory]::Move($outside, $directory)
    Assert-TestEqual (Get-TestSubmissionRefusalReason $layout $fixture.Worktree $fixture.Head) "none" "$row the real tracked directory is admitted"
    $before = Get-TestRepositorySnapshot $fixture
    $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
    Assert-TestRemovedAndPreserved $fixture $before $removed
  }
}

Invoke-CleanupTestCase "Gate3 nested repository and escaping junction refuse before deletion" {
  $case = Join-Path $script:FixtureRoot "gate3-topology"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  $nested = Join-Path $build "nested"
  [void] [IO.Directory]::CreateDirectory($nested)
  [void] (Invoke-TestGit @("init", $nested))
  $nestedResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $nestedResult.Outcome "refused" "nested repository refuses"
  Assert-TestTrue ([IO.Directory]::Exists((Join-Path $nested ".git"))) "nested repository remains untouched"
  Remove-TestGeneratedRoot $build

  [void] [IO.Directory]::CreateDirectory($build)
  $external = Join-Path $case "external-target"
  [void] [IO.Directory]::CreateDirectory($external)
  $sentinel = Join-Path $external "sentinel.txt"
  [IO.File]::WriteAllText($sentinel, "outside", [Text.UTF8Encoding]::new($false))
  $junction = Join-Path $build "escape"
  [void] (New-Item -ItemType Junction -Path $junction -Target $external)
  $reparseResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $reparseResult.Outcome "refused" "external reparse target refuses"
  Assert-TestEqual ([IO.File]::ReadAllText($sentinel)) "outside" "external target is untouched"
  Remove-TestGeneratedRoot $junction
  Remove-TestGeneratedRoot $build
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 joint-root links refuse outside union and preflight all roots atomically" {
  $case = Join-Path $script:FixtureRoot "gate3-link-union"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("links/")
  $links = Join-Path $fixture.Worktree "links"
  [void] [IO.Directory]::CreateDirectory($links)
  $outsideUnion = Join-Path $fixture.Worktree "untracked-target"
  [void] [IO.Directory]::CreateDirectory($outsideUnion)
  [IO.File]::WriteAllText((Join-Path $outsideUnion "sentinel.txt"), "untracked", [Text.UTF8Encoding]::new($false))
  $unionLink = Join-Path $links "outside-union"
  [void] (New-Item -ItemType Junction -Path $unionLink -Target $outsideUnion)
  $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("links")
  Assert-TestEqual $result.Outcome "refused" "untracked inside-worktree target outside submitted union refuses"
  Assert-TestTrue (Test-CleanupPathExists $unionLink) "outside-union link remains untouched"
  Remove-TestGeneratedRoot $unionLink
  Remove-TestGeneratedRoot $links
  Remove-TestGeneratedRoot $outsideUnion
  Remove-TestWorktreeOrdinary $fixture

  $case2 = Join-Path $script:FixtureRoot "gate3-link-all-or-nothing"
  $layout2 = New-TestLayout $case2
  $fixture2 = New-TestRepository $case2 $layout2 -IgnoreLines @("links/", "bad/")
  $links2 = Join-Path $fixture2.Worktree "links"
  $safeTarget = Join-Path $links2 "target"
  $bad = Join-Path $fixture2.Worktree "bad"
  $external = Join-Path $case2 "external"
  [void] [IO.Directory]::CreateDirectory($safeTarget)
  [void] [IO.Directory]::CreateDirectory($bad)
  [void] [IO.Directory]::CreateDirectory($external)
  $safeLink = Join-Path $links2 "safe-link"
  $badLink = Join-Path $bad "escape"
  [void] (New-Item -ItemType Junction -Path $safeLink -Target $safeTarget)
  [void] (New-Item -ItemType Junction -Path $badLink -Target $external)
  $atomic = Invoke-CleanupInternal -Layout $layout2 -WorktreePath $fixture2.Worktree -ExpectedHead $fixture2.Head -GeneratedRoot @("links", "bad")
  Assert-TestEqual $atomic.Outcome "refused" "unsafe second root refuses complete plan"
  Assert-TestTrue (Test-CleanupPathExists $safeLink) "valid first-root link remains after all-root refusal"
  Assert-TestTrue (Test-CleanupPathExists $badLink) "unsafe second-root link remains after all-root refusal"
  Remove-TestGeneratedRoot $safeLink
  Remove-TestGeneratedRoot $badLink
  Remove-TestGeneratedRoot $links2
  Remove-TestGeneratedRoot $bad
  Remove-TestWorktreeOrdinary $fixture2
}

Invoke-CleanupTestCase "Gate3 dangling junction refusal matrix is strict and non-mutating" {
  $expected = [ordered]@{
    "root-equality" = "dangling_target_root_equal"
    "absent-containing-root" = "dangling_containing_root_absent"
    "outside-root-union" = "dangling_target_outside_roots"
    "protected-component" = "dangling_target_protected"
    "external-target" = "reparse_target_escape"
    "ordinary-file-prefix" = "dangling_prefix_not_directory"
    "reparse-prefix" = "dangling_prefix_reparse"
    "inaccessible-prefix" = "dangling_prefix_inaccessible"
    "case-sensitive-prefix" = "case_sensitive_directory"
    "ambiguous-root" = "reparse_target_ambiguous_root"
    "tracked-tree-dangling" = "dangling_target_outside_roots"
    "tracked-tree-missing-parent" = "dangling_target_outside_roots"
    "tracked-tree-inaccessible-parent" = "tracked_tree_target_inaccessible"
  }

  foreach ($mode in $expected.Keys) {
    $case = Join-Path $script:FixtureRoot ("gate3-dangling-refusal-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout -IgnoreLines @("links/", "store/", "scratch/")
    Initialize-CleanupLayout $layout
    $links = Join-Path $fixture.Worktree "links"
    $store = Join-Path $fixture.Worktree "store"
    $scratch = Join-Path $fixture.Worktree "scratch"
    [void] [IO.Directory]::CreateDirectory($links)
    [void] [IO.Directory]::CreateDirectory($store)
    $source = Join-Path $links "source"
    $caseSensitivePrefix = $null
    $extraReparse = $null
    $externalPrefixTarget = $null
    $inaccessiblePrefix = $null
    $inaccessibleAttributesPath = $null
    $trackedDangling = $null

    switch ($mode) {
      "root-equality" {
        [void] (New-Item -ItemType Junction -Path $source -Target $store)
        [IO.Directory]::Delete($store)
      }
      "absent-containing-root" {
        [void] (New-TestDanglingJunction $source (Join-Path $store "missing"))
        [IO.Directory]::Delete($store)
      }
      "outside-root-union" {
        [void] [IO.Directory]::CreateDirectory($scratch)
        [void] (New-TestDanglingJunction $source (Join-Path $scratch "missing"))
      }
      "protected-component" {
        [void] (New-TestDanglingJunction $source (Join-Path $store ".git\missing"))
      }
      "external-target" {
        $external = Join-Path $case "external"
        [void] (New-TestDanglingJunction $source (Join-Path $external "missing"))
      }
      "ordinary-file-prefix" {
        $prefix = Join-Path $store "prefix"
        [void] (New-TestDanglingJunction $source (Join-Path $prefix "missing"))
        [IO.Directory]::Delete($prefix)
        [IO.File]::WriteAllText($prefix, "ordinary-file", [Text.UTF8Encoding]::new($false))
      }
      "reparse-prefix" {
        $prefix = Join-Path $store "prefix"
        [void] (New-TestDanglingJunction $source (Join-Path $prefix "missing"))
        [IO.Directory]::Delete($prefix)
        $externalPrefixTarget = Join-Path $case "external-prefix-target"
        [void] [IO.Directory]::CreateDirectory((Join-Path $externalPrefixTarget "missing"))
        [void] (New-Item -ItemType Junction -Path $prefix -Target $externalPrefixTarget)
        $extraReparse = $prefix
      }
      "inaccessible-prefix" {
        $prefix = Join-Path $store "prefix"
        [void] (New-TestDanglingJunction $source (Join-Path $prefix "missing"))
        $inaccessiblePrefix = $prefix
      }
      "case-sensitive-prefix" {
        $prefix = Join-Path $store "prefix"
        [void] (New-TestDanglingJunction $source (Join-Path $prefix "missing"))
        $enable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $prefix, "enable") $script:ScratchBase
        if ($enable.ExitCode -ne 0) { throw "Required dangling-prefix case-sensitive fixture could not be enabled: $($enable.Stderr)$($enable.Stdout)" }
        $caseSensitivePrefix = $prefix
      }
      "ambiguous-root" {
        $prefix = Join-Path $store "prefix"
        [void] (New-TestDanglingJunction $source (Join-Path $prefix "missing"))
      }
      "tracked-tree-dangling" {
        $trackedDangling = Add-TestTrackedTree $fixture "tracked\dangling-tree"
        [void] (New-Item -ItemType Junction -Path $source -Target $trackedDangling)
        [IO.Directory]::Delete($trackedDangling, $true)
      }
      "tracked-tree-missing-parent" {
        $missingParent = Join-Path $scratch "missing-parent"
        [void] (New-TestDanglingJunction $source (Join-Path $missingParent "target"))
        [IO.Directory]::Delete($missingParent)
      }
      "tracked-tree-inaccessible-parent" {
        $inaccessibleAttributesPath = Join-Path $scratch "inaccessible-parent"
        [void] (New-TestDanglingJunction $source (Join-Path $inaccessibleAttributesPath "target"))
      }
    }

    $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
    $roots = ConvertTo-CleanupGeneratedRoots $state.Target @("links", "store")
    if ($mode -eq "ambiguous-root") {
      $duplicate = [Acf.WorktreeCleanup.GeneratedRootSpec]::new()
      $duplicate.Relative = "store-duplicate"
      $duplicate.Path = $store
      $roots = @($roots) + @($duplicate)
    }
    $originalExists = $null
    $originalAttributes = $null
    if ($null -ne $inaccessiblePrefix) {
      $originalExists = ${function:Test-CleanupPathExists}
      $blockedPrefix = $inaccessiblePrefix
      $replacement = {
        param([Parameter(Mandatory)] [string] $Path)
        if ([string]::Equals($Path, $blockedPrefix, [StringComparison]::OrdinalIgnoreCase)) {
          throw [ComponentModel.Win32Exception]::new(5, "Synthetic no-follow access denial for the exact existing prefix.")
        }
        return & $originalExists $Path
      }.GetNewClosure()
      Set-Item -LiteralPath Function:\Test-CleanupPathExists -Value $replacement
    }
    if ($null -ne $inaccessibleAttributesPath) {
      $originalAttributes = ${function:Get-CleanupAttributes}
      $blockedAttributesPath = $inaccessibleAttributesPath
      $replacementAttributes = {
        param([Parameter(Mandatory)] [string] $Path)
        if ([string]::Equals($Path, $blockedAttributesPath, [StringComparison]::OrdinalIgnoreCase)) {
          throw [ComponentModel.Win32Exception]::new(5, "Synthetic no-follow access denial for the exact tracked-target parent.")
        }
        return & $originalAttributes $Path
      }.GetNewClosure()
      Set-Item -LiteralPath Function:\Get-CleanupAttributes -Value $replacementAttributes
    }
    try {
      try {
        $reason = Get-TestResolverRefusalReason $source $state $roots
      } catch {
        throw "$mode :: $($_.Exception.Message)"
      }
    } finally {
      if ($null -ne $originalExists) { Set-Item -LiteralPath Function:\Test-CleanupPathExists -Value $originalExists }
      if ($null -ne $originalAttributes) { Set-Item -LiteralPath Function:\Get-CleanupAttributes -Value $originalAttributes }
    }
    Assert-TestEqual $reason $expected[$mode] "$mode refuses through the exact dangling boundary"
    Assert-TestTrue (Test-CleanupPathExists $source) "$mode leaves the source object present"

    if ($null -ne $caseSensitivePrefix) {
      $disable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $caseSensitivePrefix, "disable") $script:ScratchBase
      if ($disable.ExitCode -ne 0) { throw "Dangling-prefix case-sensitive fixture could not be disabled safely." }
    }
    Remove-TestGeneratedRoot $source
    if ($null -ne $extraReparse -and (Test-CleanupPathExists $extraReparse)) { Remove-TestGeneratedRoot $extraReparse }
    if ($null -ne $externalPrefixTarget) { Remove-TestGeneratedRoot $externalPrefixTarget }
    if ($null -ne $trackedDangling) { [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard", "HEAD")) }
    Remove-TestGeneratedRoot $links
    Remove-TestGeneratedRoot $store
    Remove-TestGeneratedRoot $scratch
    Remove-TestWorktreeOrdinary $fixture
  }

  $nonlocalReason = $null
  try {
    [void] (Get-CanonicalCleanupPath "\\localhost\cp019-missing\target" -RequireAbsolute)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $nonlocalReason = $_.Exception.ReasonCode
  }
  Assert-TestEqual $nonlocalReason "unsupported_path_form" "nonlocal coordinates cannot enter dangling-target normalization"

  Assert-CleanupDanglingSourceSupported ([uint32] [IO.FileAttributes]::Directory) "mount_point"
  Assert-TestTrue $true "directory mount-point is the one supported dangling-source form"

  foreach ($sourceCase in @(
    [pscustomobject]@{ Name = "directory-symbolic-link"; Attributes = [uint32] [IO.FileAttributes]::Directory; Kind = "symbolic_link" },
    [pscustomobject]@{ Name = "file-symbolic-link"; Attributes = [uint32] 0; Kind = "symbolic_link" },
    [pscustomobject]@{ Name = "file-mount-point"; Attributes = [uint32] 0; Kind = "mount_point" },
    [pscustomobject]@{ Name = "unknown-directory-reparse"; Attributes = [uint32] [IO.FileAttributes]::Directory; Kind = "unknown" }
  )) {
    $sourceReason = $null
    try {
      Assert-CleanupDanglingSourceSupported $sourceCase.Attributes $sourceCase.Kind
    } catch [Acf.WorktreeCleanup.RefusalException] {
      $sourceReason = $_.Exception.ReasonCode
    }
    Assert-TestEqual $sourceReason "dangling_source_unsupported" "$($sourceCase.Name) cannot enter dangling generated-root classification"
  }

  $dosCase = Join-Path $script:FixtureRoot "gate3-dangling-refusal-dos-alias"
  $dosLayout = New-TestLayout $dosCase
  $dosFixture = New-TestRepository $dosCase $dosLayout -IgnoreLines @("links/", "store/")
  Initialize-CleanupLayout $dosLayout
  $dosLinks = Join-Path $dosFixture.Worktree "links"
  $dosStore = Join-Path $dosFixture.Worktree "store"
  $longPrefix = Join-Path $dosStore "LongDanglingPrefixForCp019"
  [void] [IO.Directory]::CreateDirectory($dosLinks)
  [void] [IO.Directory]::CreateDirectory($longPrefix)
  $shortPrefix = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($longPrefix)
  $shortLeaf = [IO.Path]::GetFileName($shortPrefix)
  if (-not [string]::Equals($shortLeaf, [IO.Path]::GetFileName($longPrefix), [StringComparison]::OrdinalIgnoreCase)) {
    $longTarget = Join-Path $longPrefix "missing"
    [void] [IO.Directory]::CreateDirectory($longTarget)
    $dosSource = Join-Path $dosLinks "source"
    $submittedAliasTarget = [IO.Path]::Combine($dosStore, $shortLeaf, "missing")
    [void] (New-Item -ItemType Junction -Path $dosSource -Target $submittedAliasTarget)
    [IO.Directory]::Delete($longTarget)
    $observedAliasTarget = [Acf.WorktreeCleanup.Native]::GetReparseData($dosSource).Target
    if ($observedAliasTarget.StartsWith("\??\", [StringComparison]::Ordinal)) { $observedAliasTarget = $observedAliasTarget.Substring(4) }
    if ([string]::Equals($observedAliasTarget, $submittedAliasTarget, [StringComparison]::OrdinalIgnoreCase)) {
      $dosState = Get-CleanupGitState $dosLayout $dosFixture.Worktree $dosFixture.Head
      $dosRoots = ConvertTo-CleanupGeneratedRoots $dosState.Target @("links", "store")
      Assert-TestEqual (Get-TestResolverRefusalReason $dosSource $dosState $dosRoots) "dangling_prefix_dos_alias" "preserved alternate DOS prefix spelling refuses"
    } else {
      Assert-TestEqual $observedAliasTarget $longTarget "PowerShell canonicalized the junction target before the program observed it"
      Assert-TestTrue (-not (Test-CleanupDosCoordinateEqual "C:\fixture\LONGDA~1\missing" "C:\fixture\LongDanglingPrefix\missing")) "pure DOS predicate refuses an unexpanded alternate dangling-prefix coordinate"
    }
    Assert-TestTrue (Test-CleanupPathExists $dosSource) "DOS-alias refusal leaves the source present"
    Remove-TestGeneratedRoot $dosSource
  } else {
    Assert-TestTrue (-not (Test-CleanupDosCoordinateEqual "C:\fixture\LONGDA~1" "C:\fixture\LongDanglingPrefix")) "pure DOS predicate refuses alternate dangling-prefix spelling when 8.3 is unavailable"
  }
  Remove-TestGeneratedRoot $dosLinks
  Remove-TestGeneratedRoot $dosStore
  Remove-TestWorktreeOrdinary $dosFixture
}

Invoke-CleanupTestCase "Gate3 tracked-tree target refusal matrix is fail-closed and non-mutating" {
  foreach ($kind in @("untracked", "mere-ancestor", "worktree-root", "git-control", "chained", "case-sensitive", "file")) {
    $case = Join-Path $script:FixtureRoot ("gate3-tracked-target-" + $kind)
    $layout = New-TestLayout $case
    $ignore = if ($kind -eq "untracked") { @("node_modules/", "scratch/") } else { @("node_modules/") }
    $fixture = New-TestRepository $case $layout -IgnoreLines $ignore
    Initialize-CleanupLayout $layout
    $sourceParent = Join-Path $fixture.Worktree "node_modules\workspace"
    [void] [IO.Directory]::CreateDirectory($sourceParent)
    $source = Join-Path $sourceParent "target"
    $caseSensitiveTarget = $null
    $extra = $null

    switch ($kind) {
      "untracked" {
        $target = Join-Path $fixture.Worktree "scratch\target"
        [void] [IO.Directory]::CreateDirectory($target)
        [IO.File]::WriteAllText((Join-Path $target "ignored.txt"), "ignored", [Text.UTF8Encoding]::new($false))
        [void] (New-Item -ItemType Junction -Path $source -Target $target)
        $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("node_modules")
        Assert-TestEqual $result.Outcome "refused" "ignored-only target refuses"
        Assert-TestTrue (Test-CleanupPathExists $source) "ignored-only source link remains"
        Assert-TestTrue ([IO.File]::Exists((Join-Path $target "ignored.txt"))) "ignored-only target remains"
        $extra = $target
      }
      "mere-ancestor" {
        [void] (Add-TestTrackedTree $fixture "packages/sdk" "tracked ancestor`n")
        $target = Join-Path $fixture.Worktree "packages\sdk\js"
        [void] [IO.Directory]::CreateDirectory($target)
        [void] (New-Item -ItemType Junction -Path $source -Target $target)
        $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
        $roots = ConvertTo-CleanupGeneratedRoots $state.Target @("node_modules")
        Assert-TestEqual (Get-TestPlanRefusalReason $state $roots) "tracked_tree_not_exact" "mere tracked ancestor is not an exact tree target"
        $extra = $target
      }
      "worktree-root" {
        [void] (New-Item -ItemType Junction -Path $source -Target $fixture.Worktree)
        $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
        $roots = ConvertTo-CleanupGeneratedRoots $state.Target @("node_modules")
        Assert-TestEqual (Get-TestPlanRefusalReason $state $roots) "tracked_tree_target_control" "worktree-root target refuses"
      }
      "git-control" {
        $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
        [void] (New-Item -ItemType Junction -Path $source -Target $state.GitDir)
        $roots = ConvertTo-CleanupGeneratedRoots $state.Target @("node_modules")
        Assert-TestEqual (Get-TestPlanRefusalReason $state $roots) "reparse_target_escape" "Git-control target refuses before proof"
      }
      "chained" {
        $target = Add-TestTrackedTree $fixture
        $intermediate = Join-Path $fixture.Worktree "packages\sdk\chain"
        [void] (New-Item -ItemType Junction -Path $intermediate -Target $target)
        [void] (New-Item -ItemType Junction -Path $source -Target $intermediate)
        $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
        $roots = ConvertTo-CleanupGeneratedRoots $state.Target @("node_modules")
        Assert-TestEqual (Get-TestPlanRefusalReason $state $roots) "reparse_ancestor" "chained target refuses through the ordinary-chain invariant"
        $extra = $intermediate
      }
      "case-sensitive" {
        $target = Add-TestTrackedTree $fixture
        $enable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $target, "enable") $script:ScratchBase
        if ($enable.ExitCode -ne 0) { throw "Required tracked-target case-sensitive fixture could not be enabled: $($enable.Stderr)$($enable.Stdout)" }
        $caseSensitiveTarget = $target
        [void] (New-Item -ItemType Junction -Path $source -Target $target)
        $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
        $roots = ConvertTo-CleanupGeneratedRoots $state.Target @("node_modules")
        Assert-TestEqual (Get-TestPlanRefusalReason $state $roots) "case_sensitive_directory" "case-sensitive tracked target refuses"
      }
      "file" {
        $target = Join-Path $fixture.Worktree "tracked.txt"
        $state = Get-CleanupGitState $layout $fixture.Worktree $fixture.Head
        $reason = $null
        try {
          [void] (Get-CleanupExpectedTreeProof $state $target)
        } catch [Acf.WorktreeCleanup.RefusalException] {
          $reason = $_.Exception.ReasonCode
        }
        Assert-TestEqual $reason "tracked_tree_not_exact" "tracked file target cannot satisfy the exact 040000 tree proof"
      }
    }

    if ($null -ne $caseSensitiveTarget) {
      $disable = Invoke-TestProcess $script:FsutilPath @("file", "SetCaseSensitiveInfo", $caseSensitiveTarget, "disable") $script:ScratchBase
      if ($disable.ExitCode -ne 0) { throw "Tracked-target case-sensitive fixture could not be disabled safely." }
    }
    if (Test-CleanupPathExists $source) { Remove-TestGeneratedRoot $source }
    if (Test-CleanupPathExists (Join-Path $fixture.Worktree "node_modules")) { Remove-TestGeneratedRoot (Join-Path $fixture.Worktree "node_modules") }
    if ($null -ne $extra -and (Test-CleanupPathExists $extra)) { Remove-TestGeneratedRoot $extra }
    Remove-TestWorktreeOrdinary $fixture
  }
}

Invoke-CleanupTestCase "Gate3 gitlink, locked registration, and missing admin refuse" {
  $case = Join-Path $script:FixtureRoot "gate3-git"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "update-index", "--add", "--cacheinfo", "160000,$($fixture.Head),vendor"))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "commit", "-m", "fixture gitlink"))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard", "main"))
  $fixture.Head = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
  $gitlink = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
  Assert-TestEqual $gitlink.Outcome "refused" "gitlink refuses"
  Remove-TestWorktreeOrdinary $fixture

  $case2 = Join-Path $script:FixtureRoot "gate3-locked"
  $layout2 = New-TestLayout $case2
  $fixture2 = New-TestRepository $case2 $layout2
  [void] (Invoke-TestGit @("--git-dir", $fixture2.CommonGitDir, "worktree", "lock", "--reason", "fixture", $fixture2.Worktree))
  $locked = Invoke-CleanupInternal -Layout $layout2 -WorktreePath $fixture2.Worktree -ExpectedHead $fixture2.Head
  Assert-TestEqual $locked.Outcome "refused" "locked registration refuses"
  Remove-TestWorktreeOrdinary $fixture2 -Locked

  $case3 = Join-Path $script:FixtureRoot "gate3-missing-admin"
  $layout3 = New-TestLayout $case3
  $fixture3 = New-TestRepository $case3 $layout3
  $admin = (Invoke-TestGit @("-C", $fixture3.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $backup = $admin + ".fixture-backup"
  [IO.Directory]::Move($admin, $backup)
  try {
    $missing = Invoke-CleanupInternal -Layout $layout3 -WorktreePath $fixture3.Worktree -ExpectedHead $fixture3.Head
    Assert-TestEqual $missing.Outcome "refused" "missing linked admin refuses"
    Assert-TestTrue ([IO.Directory]::Exists($fixture3.Worktree)) "missing-admin target untouched"
  } finally {
    [IO.Directory]::Move($backup, $admin)
  }
  Remove-TestWorktreeOrdinary $fixture3
}

Invoke-CleanupTestCase "Gate3 malformed roots and lock contention refuse without mutation" {
  $case = Join-Path $script:FixtureRoot "gate3-input-lock"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  foreach ($root in @("..\escape", "C:\absolute", "build\", "build\.", "build:stream", "build\NUL.txt", "build\*.bin", "build[set]", "build]tail")) {
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @($root)
    Assert-TestEqual $result.Outcome "refused" "malformed root '$root' refuses"
  }
  $overlap = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build", "build/sub")
  Assert-TestEqual $overlap.Outcome "refused" "overlapping generated roots refuse"
  $tooMany = @(0..128 | ForEach-Object { "generated-{0:D3}" -f $_ })
  $tooManyResult = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot $tooMany
  Assert-TestEqual $tooManyResult.Outcome "refused" "more than 128 generated roots refuse before deletion"
  [void] (Invoke-CleanupInternal -Layout $layout -Drain)
  $heldLock = [IO.FileStream]::new($layout.LockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
  try {
    $busy = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head
    Assert-TestEqual $busy.Outcome "busy" "lock contention returns busy"
    Assert-TestEqual $busy.ExitCode 30 "lock contention exit"
  } finally {
    $heldLock.Dispose()
  }
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "Gate3 malformed filename blocks direct mutation until drain preserves review evidence" {
  $case = Join-Path $script:FixtureRoot "gate3-direct-queue-block"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  $generated = Join-Path $build "generated.bin"
  [IO.File]::WriteAllText($generated, "generated", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-CleanupInternal -Layout $layout -Drain)
  $malformed = Join-Path $layout.PendingRoot "not-a-guid.json"
  [IO.File]::WriteAllText($malformed, "{}", [Text.UTF8Encoding]::new($false))
  $before = Get-TestRepositorySnapshot $fixture

  $blocked = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $blocked.Outcome "refused" "malformed direct queue state refuses"
  Assert-TestTrue ([IO.File]::Exists($generated)) "generated file remains before drain"
  Assert-TestTrue ([IO.File]::Exists($malformed)) "malformed bytes remain pending before drain"

  $drain = Invoke-CleanupInternal -Layout $layout -Drain
  Assert-TestEqual $drain.ExitCode 20 "malformed filename drains to review severity"
  Assert-TestEqual $drain.Counts.review 1 "one malformed direct child reviewed"
  Assert-TestTrue (-not [IO.File]::Exists($malformed)) "malformed source left pending"
  Assert-TestTrue (@([IO.Directory]::EnumerateFileSystemEntries($layout.ReviewRoot) | Where-Object {
    [IO.Path]::GetFileName($_).StartsWith("evidence-", [StringComparison]::Ordinal) -and
      [IO.Path]::GetFileName($_).EndsWith(".evidence", [StringComparison]::OrdinalIgnoreCase)
  }).Count -eq 1) "review contains one non-authoritative evidence record"

  $completedMalformed = Join-Path $layout.CompletedRoot "not-a-guid.json"
  [IO.File]::WriteAllText($completedMalformed, "{}", [Text.UTF8Encoding]::new($false))
  $completedBlocked = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $completedBlocked.Outcome "refused" "malformed completed child blocks direct mutation"
  Assert-TestTrue ([IO.File]::Exists($generated)) "completed malformed state leaves generated bytes"

  $reviewMalformed = Join-Path $layout.ReviewRoot "manual-review.json"
  [IO.File]::WriteAllText($reviewMalformed, "{}", [Text.UTF8Encoding]::new($false))
  $reviewBlocked = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $reviewBlocked.Outcome "refused" "non-evidence malformed review child blocks direct mutation"
  Assert-TestTrue ([IO.File]::Exists($generated)) "review malformed state leaves generated bytes"

  $reconcile = Invoke-CleanupInternal -Layout $layout -Drain
  Assert-TestEqual $reconcile.ExitCode 20 "terminal/review malformed JSON reconciles to evidence"
  Assert-TestTrue (-not [IO.File]::Exists($completedMalformed)) "completed malformed authority was renamed"
  Assert-TestTrue (-not [IO.File]::Exists($reviewMalformed)) "review malformed authority was renamed"

  $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $fixture $before $removed
}

Invoke-CleanupTestCase "Gate3 malformed, unknown, oversized, filename-mismatch, and duplicate queue evidence reviews" {
  $case = Join-Path $script:FixtureRoot "gate3-queue"
  $layout = New-TestLayout $case
  $empty = Invoke-CleanupInternal -Layout $layout -Drain
  Assert-TestEqual $empty.ExitCode 0 "queue fixture initialized"

  $identity = [pscustomobject]@{ VolumeSerial = "0000000000000001"; FileId = "00000000000000000000000000000001" }
  $syntheticTarget = Join-Path $layout.PoolRoot "synthetic\worktree"
  $syntheticState = [pscustomobject]@{
    Target = [IO.Path]::GetFullPath($syntheticTarget)
    CommonGitDir = [IO.Path]::GetFullPath((Join-Path $case "synthetic-common.git"))
    GitDir = [IO.Path]::GetFullPath((Join-Path $case "synthetic-admin"))
    Head = ("a" * 40)
    WorktreeIdentity = $identity
    CommonGitDirIdentity = $identity
    WorktreeGitDirIdentity = $identity
  }
  $syntheticRoots = ConvertTo-CleanupGeneratedRoots $syntheticState.Target @("build")
  $syntheticPlan = [pscustomobject]@{
    Roots = $syntheticRoots
    RootState = @([pscustomobject]@{ Path = "build"; Present = $false; Identity = $null })
    Entries = @()
    InventorySha256 = ("a" * 64)
  }
  $valid = New-CleanupQueueRecord $syntheticState $syntheticRoots $syntheticPlan "build" "sharing_violation"
  $validBytes = ConvertTo-CleanupQueueBytes $valid
  $validText = [Text.Encoding]::UTF8.GetString($validBytes)
  Assert-TestEqual $valid.InventoryVersion 3 "new queue records bind only ordinal inventory v3"
  Assert-TestTrue $validText.Contains('"inventory_version":3') "strict queue writer emits inventory version 3"
  $versionEvidenceHashes = [Collections.Generic.List[string]]::new()

  $missingInventoryId = [Guid]::NewGuid().ToString("D")
  $missingInventoryPath = Join-Path $layout.PendingRoot ($missingInventoryId + ".json")
  $missingInventoryText = $validText.Replace($valid.RequestId, $missingInventoryId).Replace('"inventory_version":3,', '')
  $missingInventoryBytes = [Text.Encoding]::UTF8.GetBytes($missingInventoryText)
  [IO.File]::WriteAllBytes($missingInventoryPath, $missingInventoryBytes)
  $versionEvidenceHashes.Add((Get-TestBytesSha256 $missingInventoryBytes))

  $legacyInventoryId = [Guid]::NewGuid().ToString("D")
  $legacyInventoryPath = Join-Path $layout.PendingRoot ($legacyInventoryId + ".json")
  $legacyInventoryText = $validText.Replace($valid.RequestId, $legacyInventoryId).Replace('"inventory_version":3', '"inventory_version":1')
  $legacyInventoryBytes = [Text.Encoding]::UTF8.GetBytes($legacyInventoryText)
  [IO.File]::WriteAllBytes($legacyInventoryPath, $legacyInventoryBytes)
  $versionEvidenceHashes.Add((Get-TestBytesSha256 $legacyInventoryBytes))

  $inventoryV2Id = [Guid]::NewGuid().ToString("D")
  $inventoryV2Path = Join-Path $layout.PendingRoot ($inventoryV2Id + ".json")
  $inventoryV2Text = $validText.Replace($valid.RequestId, $inventoryV2Id).Replace('"inventory_version":3', '"inventory_version":2')
  $inventoryV2Bytes = [Text.Encoding]::UTF8.GetBytes($inventoryV2Text)
  [IO.File]::WriteAllBytes($inventoryV2Path, $inventoryV2Bytes)
  $versionEvidenceHashes.Add((Get-TestBytesSha256 $inventoryV2Bytes))

  $unknownInventoryId = [Guid]::NewGuid().ToString("D")
  $unknownInventoryPath = Join-Path $layout.PendingRoot ($unknownInventoryId + ".json")
  $unknownInventoryText = $validText.Replace($valid.RequestId, $unknownInventoryId).Replace('"inventory_version":3', '"inventory_version":4')
  $unknownInventoryBytes = [Text.Encoding]::UTF8.GetBytes($unknownInventoryText)
  [IO.File]::WriteAllBytes($unknownInventoryPath, $unknownInventoryBytes)
  $versionEvidenceHashes.Add((Get-TestBytesSha256 $unknownInventoryBytes))

  $unknownId = [Guid]::NewGuid().ToString("D")
  $unknownText = $validText.Replace($valid.RequestId, $unknownId).TrimEnd("}") + ',"unknown":1}'
  [IO.File]::WriteAllText((Join-Path $layout.PendingRoot ($unknownId + ".json")), $unknownText, [Text.UTF8Encoding]::new($false))

  $duplicateId = [Guid]::NewGuid().ToString("D")
  $duplicateText = $validText.Replace($valid.RequestId, $duplicateId).Replace('{"schema_version":1', '{"schema_version":1,"schema_version":1')
  [IO.File]::WriteAllText((Join-Path $layout.PendingRoot ($duplicateId + ".json")), $duplicateText, [Text.UTF8Encoding]::new($false))

  $oversizedId = [Guid]::NewGuid().ToString("D")
  [IO.File]::WriteAllBytes((Join-Path $layout.PendingRoot ($oversizedId + ".json")), [byte[]]::new(65537))

  $mismatchId = [Guid]::NewGuid().ToString("D")
  [IO.File]::WriteAllBytes((Join-Path $layout.PendingRoot ($mismatchId + ".json")), $validBytes)

  $badName = Join-Path $layout.PendingRoot "not-a-guid.json"
  [IO.File]::WriteAllText($badName, "{}", [Text.UTF8Encoding]::new($false))

  $invalidUtf8Id = [Guid]::NewGuid().ToString("D")
  [IO.File]::WriteAllBytes((Join-Path $layout.PendingRoot ($invalidUtf8Id + ".json")), [byte[]] @(0xC3, 0x28))

  $bomId = [Guid]::NewGuid().ToString("D")
  $bomPayload = [byte[]] @(0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes("{}")
  [IO.File]::WriteAllBytes((Join-Path $layout.PendingRoot ($bomId + ".json")), $bomPayload)

  $directoryRecord = Join-Path $layout.PendingRoot (([Guid]::NewGuid().ToString("D")) + ".json")
  [void] [IO.Directory]::CreateDirectory($directoryRecord)
  [IO.File]::WriteAllText((Join-Path $directoryRecord "preserved.txt"), "directory evidence", [Text.UTF8Encoding]::new($false))

  $external = Join-Path $case "queue-reparse-target"
  [void] [IO.Directory]::CreateDirectory($external)
  $externalSentinel = Join-Path $external "sentinel.txt"
  [IO.File]::WriteAllText($externalSentinel, "outside", [Text.UTF8Encoding]::new($false))
  $reparseRecord = Join-Path $layout.PendingRoot (([Guid]::NewGuid().ToString("D")) + ".json")
  [void] (New-Item -ItemType Junction -Path $reparseRecord -Target $external)

  $duplicateRecord = Copy-CleanupQueueRecord $valid
  $duplicateRecord.RequestId = [Guid]::NewGuid().ToString("D")
  $duplicateBytes = ConvertTo-CleanupQueueBytes $duplicateRecord
  [IO.File]::WriteAllBytes((Join-Path $layout.PendingRoot ($duplicateRecord.RequestId + ".json")), $duplicateBytes)
  $baseTerminalPath = Join-Path $layout.CompletedRoot ($duplicateRecord.RequestId + ".json")
  [IO.File]::WriteAllBytes($baseTerminalPath, $duplicateBytes)
  $baseTerminalRecord = Read-CleanupQueueFile $baseTerminalPath "completed"
  Assert-TestTrue ($null -eq $baseTerminalRecord.Terminal) "terminal directory accepts crash-window base schema without retry authority"

  [IO.File]::WriteAllBytes((Join-Path $layout.PendingRoot ("queue-" + [Guid]::NewGuid().ToString("D") + ".part")), $validBytes)
  [IO.File]::WriteAllBytes((Join-Path $layout.CompletedRoot ("queue-" + [Guid]::NewGuid().ToString("D") + ".part")), [byte[]] @(0x7B, 0x22))

  $drain = Invoke-CleanupInternal -Layout $layout -Drain
  Assert-TestEqual $drain.ExitCode 20 "malformed queue drain is review severity"
  Assert-TestEqual $drain.Counts.review 16 "missing, v1, v2, v4, malformed, collision, and orphan parts reviewed"
  Assert-TestEqual $drain.Counts.completed 1 "terminal base record was atomically augmented"
  Assert-TestTrue (-not [IO.File]::Exists($missingInventoryPath)) "missing inventory version left canonical retry authority"
  Assert-TestTrue (-not [IO.File]::Exists($legacyInventoryPath)) "undeployed inventory v1 reconciled out of retry authority"
  Assert-TestTrue (-not [IO.File]::Exists($inventoryV2Path)) "historical inventory v2 reconciled out of retry authority"
  Assert-TestTrue (-not [IO.File]::Exists($unknownInventoryPath)) "unknown inventory version reconciled out of retry authority"
  Assert-TestEqual @(Get-CleanupDirectJsonChildren $layout.PendingRoot).Count 0 "malformed pending direct children emptied"
  $reviewEntries = @([IO.Directory]::EnumerateFileSystemEntries($layout.ReviewRoot) | Where-Object {
    [IO.Path]::GetFileName($_).StartsWith("evidence-", [StringComparison]::Ordinal) -and
      [IO.Path]::GetFileName($_).EndsWith(".evidence", [StringComparison]::OrdinalIgnoreCase)
  })
  Assert-TestTrue ($reviewEntries.Count -ge 14) "byte-preserved evidence objects include missing, v1, v2, and v4 inventory versions"
  $reviewFileHashes = @($reviewEntries | Where-Object {
    $attributes = Get-CleanupAttributes $_
    ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0
  } | ForEach-Object { Get-TestBytesSha256 ([IO.File]::ReadAllBytes($_)) })
  foreach ($expectedHash in $versionEvidenceHashes) {
    Assert-TestTrue ($reviewFileHashes -ccontains $expectedHash) "unsupported inventory record bytes survive review relocation exactly"
  }
  $recoveredTerminal = Read-CleanupQueueFile $baseTerminalPath "completed"
  Assert-TestEqual $recoveredTerminal.Terminal.ReasonCode "recovered_terminal_base" "terminal crash base converges to strict terminal schema"
  $ordinaryDirectoryEvidence = @($reviewEntries | Where-Object {
    $attributes = Get-CleanupAttributes $_
    ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0 -and
      ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -eq 0
  })
  Assert-TestTrue ($ordinaryDirectoryEvidence.Count -ge 1) "directory-shaped JSON is preserved as review evidence"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $ordinaryDirectoryEvidence[0] "preserved.txt"))) "directory-shaped evidence contents remain byte-present"
  $reparseEvidence = @($reviewEntries | Where-Object {
    ((Get-CleanupAttributes $_) -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0
  })
  Assert-TestTrue ($reparseEvidence.Count -ge 1) "reparse-shaped JSON is preserved as a review link object"
  Assert-TestEqual ([IO.File]::ReadAllText($externalSentinel)) "outside" "queue reparse target remains untouched"
}

Invoke-CleanupTestCase "Gate3 final pre-Git root-namespace closure is shared and crash-fail-closed" {
  foreach ($mode in @("direct-root-recreated", "direct-dangling-target-recreated", "direct-hook-crash")) {
    $case = Join-Path $script:FixtureRoot ("gate3-before-git-" + $mode)
    $layout = New-TestLayout $case
    if ($mode -eq "direct-dangling-target-recreated") {
      $fixture = New-TestRepository $case $layout -IgnoreLines @("links/", "store/")
      $links = Join-Path $fixture.Worktree "links"
      $store = Join-Path $fixture.Worktree "store"
      $target = Join-Path $store "packages\missing"
      [void] [IO.Directory]::CreateDirectory($links)
      [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
      [void] (New-TestDanglingJunction (Join-Path $links "package") $target)
      $submitted = @("links", "store")
      $hook = { param($state, $roots) [void] [IO.Directory]::CreateDirectory($target) }.GetNewClosure()
    } else {
      $fixture = New-TestRepository $case $layout -IgnoreLines @("build/")
      $build = Join-Path $fixture.Worktree "build"
      [void] [IO.Directory]::CreateDirectory($build)
      [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
      $submitted = @("build")
      if ($mode -eq "direct-root-recreated") {
        $hook = { param($state, $roots) [void] [IO.Directory]::CreateDirectory($build) }.GetNewClosure()
      } else {
        $hook = { param($state, $roots) throw "synthetic-before-git-crash" }
      }
    }

    $before = Get-TestRepositorySnapshot $fixture
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot $submitted -BeforeGitTestHook $hook
    $expectedOutcome = if ($mode -eq "direct-hook-crash") { "error" } else { "review" }
    Assert-TestEqual $result.Outcome $expectedOutcome "$mode fails closed after physical deletion and before Git"
    Assert-TestTrue ([IO.Directory]::Exists($fixture.Worktree)) "$mode preserves the exact worktree"
    $after = Get-TestRepositorySnapshot $fixture
    Assert-TestEqual $after.Registrations $before.Registrations "$mode performs no Git removal"
    Assert-TestEqual $after.Refs $before.Refs "$mode preserves refs"
    Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "$mode creates no retry authority"
    if ($mode -eq "direct-root-recreated") {
      Assert-TestTrue ([IO.Directory]::Exists($build)) "direct root recreation remains present as review evidence"
      Remove-TestGeneratedRoot $build
    } elseif ($mode -eq "direct-dangling-target-recreated") {
      Assert-TestTrue ([IO.Directory]::Exists($target)) "exact dangling target recreation remains present as review evidence"
      Remove-TestGeneratedRoot $links
      Remove-TestGeneratedRoot $store
    } else {
      Assert-TestTrue (-not [IO.Directory]::Exists($build)) "crash does not invent a post-delete generated root"
    }
    Remove-TestWorktreeOrdinary $fixture
  }

  $drainCase = Join-Path $script:FixtureRoot "gate3-before-git-drain-root-recreated"
  $drainLayout = New-TestLayout $drainCase
  $drainFixture = New-TestRepository $drainCase $drainLayout -IgnoreLines @("build/")
  $drainBuild = Join-Path $drainFixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($drainBuild)
  $drainHeld = Join-Path $drainBuild "held.bin"
  [IO.File]::WriteAllText($drainHeld, "held", [Text.UTF8Encoding]::new($false))
  $drainReady = Join-Path $drainCase "holder.ready"
  $drainHolder = $null
  try {
    $drainHolder = Start-TestHolder $drainHeld $drainReady
    $queued = Invoke-CleanupInternal -Layout $drainLayout -WorktreePath $drainFixture.Worktree -ExpectedHead $drainFixture.Head -GeneratedRoot @("build")
    Assert-TestEqual $queued.Outcome "queued" "drain pre-Git fixture first creates one timing-only request"
  } finally {
    Stop-TestHolder $drainHolder
  }
  $beforeDrain = Get-TestRepositorySnapshot $drainFixture
  $drainHook = { param($state, $roots) [void] [IO.Directory]::CreateDirectory($drainBuild) }.GetNewClosure()
  $drain = Invoke-CleanupInternal -Layout $drainLayout -Drain -BeforeGitTestHook $drainHook
  Assert-TestEqual $drain.ExitCode 20 "drain root recreation is review severity"
  Assert-TestEqual $drain.Counts.review 1 "drain records one post-delete uncertainty"
  Assert-TestTrue ([IO.Directory]::Exists($drainBuild)) "drain root recreation remains present"
  Assert-TestEqual @([IO.Directory]::GetFiles($drainLayout.PendingRoot, "*.json")).Count 0 "drain leaves no retry authority"
  Assert-TestEqual @([IO.Directory]::GetFiles($drainLayout.ReviewRoot, "*.json")).Count 1 "drain preserves one terminal review record"
  $afterDrain = Get-TestRepositorySnapshot $drainFixture
  Assert-TestEqual $afterDrain.Registrations $beforeDrain.Registrations "drain performs no Git removal after root recreation"
  Remove-TestGeneratedRoot $drainBuild
  Remove-TestWorktreeOrdinary $drainFixture
}

Invoke-CleanupTestCase "Gate3 pure delete-block classifier admits only Win32 5 and 32" {
  Assert-TestEqual (Get-CleanupDeleteBlockClass 32) "sharing_violation" "Win32 32 is the sharing block class"
  Assert-TestEqual (Get-CleanupDeleteBlockClass 5) "access_denied" "Win32 5 is the generic access block class"
  foreach ($code in @(0, 2, 3, 33, 80, 145, 303, 995)) {
    Assert-TestEqual (Get-CleanupDeleteBlockClass $code) $null "Win32 $code cannot create execution-block retry authority"
  }
}

Invoke-CleanupTestCase "Gate3 progress uses five bounded phases and one operation-wide cadence" -Platform @("Windows", "Linux") {
  $clockState = [pscustomobject]@{ Seconds = [double] 0 }
  $lines = [Collections.Generic.List[string]]::new()
  $clock = { return [double] $clockState.Seconds }.GetNewClosure()
  $writer = { param([string] $line) [void] $lines.Add($line) }.GetNewClosure()
  try {
    Start-CleanupProgress -Clock $clock -Writer $writer
    $clockState.Seconds = 59
    Write-CleanupProgress -Phase "probe" -Checkpoint 1 -CheckpointTotal 10
    $clockState.Seconds = 60
    Write-CleanupProgress -Phase "probe" -Checkpoint 2 -CheckpointTotal 10
    $clockState.Seconds = 61
    Write-CleanupProgress -Phase "delete"
    $clockState.Seconds = 119
    Write-CleanupProgress
    $clockState.Seconds = 120
    Write-CleanupProgress
    $clockState.Seconds = 180
    Write-CleanupProgress -Phase "revalidate"
    $clockState.Seconds = 240
    Write-CleanupProgress -Phase "git-remove"
  } finally {
    Stop-CleanupProgress
  }

  $expected = @(
    "cleanup-progress non-authoritative phase=planning elapsed=0s",
    "cleanup-progress non-authoritative phase=probe elapsed=60s checkpoint=2/10",
    "cleanup-progress non-authoritative phase=delete elapsed=120s",
    "cleanup-progress non-authoritative phase=revalidate elapsed=180s",
    "cleanup-progress non-authoritative phase=git-remove elapsed=240s"
  )
  Assert-TestEqual $lines.Count $expected.Count "one first line and no more than one later line per 60 seconds"
  for ($index = 0; $index -lt $expected.Count; $index++) {
    Assert-TestEqual $lines[$index] $expected[$index] "progress line $index is exact"
    Assert-TestTrue ($lines[$index] -match '^cleanup-progress non-authoritative phase=(planning|probe|delete|revalidate|git-remove) elapsed=\d+s(?: checkpoint=\d+/\d+)?$') "progress line $index contains only approved fields"
  }
}

Invoke-CleanupTestCase "Gate3 throwing progress writer is behaviorally inert" -Platform @("Windows", "Linux") {
  $projections = @{}
  foreach ($mode in @("no-op", "throwing")) {
    $case = Join-Path $script:FixtureRoot ("gate3-progress-writer-" + $mode)
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout
    $build = Join-Path $fixture.Worktree "build"
    $nested = Join-Path $build "nested"
    [void] [IO.Directory]::CreateDirectory($nested)
    [IO.File]::WriteAllText((Join-Path $build "a.bin"), "a", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $nested "b.bin"), "b", [Text.UTF8Encoding]::new($false))

    $writerAttempts = [Collections.Generic.List[string]]::new()
    $writer = if ($mode -eq "throwing") {
      { param([string] $line) [void] $writerAttempts.Add($line); throw "progress writer unavailable" }.GetNewClosure()
    } else {
      { param([string] $line) [void] $writerAttempts.Add($line) }.GetNewClosure()
    }
    $deletionOrder = [Collections.Generic.List[string]]::new()
    $gitDecisions = [Collections.Generic.List[string]]::new()
    $beforeDelete = {
      param($state, $plan)
      foreach ($entry in $plan.Entries) { [void] $deletionOrder.Add([string] $entry.EntryRelative) }
    }.GetNewClosure()
    $beforeGit = { param($state, $roots) [void] $gitDecisions.Add("remove") }.GetNewClosure()
    $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("build") `
      -BeforeDeleteTestHook $beforeDelete -BeforeGitTestHook $beforeGit -ProgressClock { return [double] 0 } -ProgressWriter $writer
    $after = Get-TestRepositorySnapshot $fixture
    # A Linux layout has no queue directories; an absent one holds no record.
    $countRecords = { param($directory) if ([IO.Directory]::Exists($directory)) { @([IO.Directory]::GetFiles($directory, "*.json")).Count } else { 0 } }
    $queueDisposition = "pending={0};completed={1};review={2}" -f @(
      (& $countRecords $layout.PendingRoot),
      (& $countRecords $layout.CompletedRoot),
      (& $countRecords $layout.ReviewRoot)
    )
    $projections[$mode] = [pscustomobject]@{
      Outcome = $result.Outcome
      ExitCode = $result.ExitCode
      QueueDisposition = $queueDisposition
      DeletionOrder = $deletionOrder -join "|"
      GitDecisionCount = $gitDecisions.Count
      PhysicalAbsent = -not [IO.Directory]::Exists($fixture.Worktree)
      RegistrationAbsent = -not $after.Registrations.Contains($fixture.Worktree, [StringComparison]::OrdinalIgnoreCase)
      WriterAttempts = $writerAttempts.Count
    }
  }

  foreach ($name in @("Outcome", "ExitCode", "QueueDisposition", "DeletionOrder", "GitDecisionCount", "PhysicalAbsent", "RegistrationAbsent")) {
    Assert-TestEqual $projections["throwing"].$name $projections["no-op"].$name "throwing writer preserves $name"
  }
  Assert-TestEqual $projections["no-op"].Outcome "removed" "no-op writer control removes the exact target"
  Assert-TestEqual $projections["no-op"].ExitCode 0 "no-op writer control exits zero"
  Assert-TestEqual $projections["no-op"].GitDecisionCount 1 "no-op writer control reaches one ordinary Git decision"
  Assert-TestTrue $projections["no-op"].PhysicalAbsent "no-op writer control removes the physical target"
  Assert-TestTrue $projections["no-op"].RegistrationAbsent "no-op writer control removes the registration"
  Assert-TestEqual $projections["throwing"].WriterAttempts 1 "throwing writer is disabled after its first contained failure"
}

Invoke-CleanupTestCase "Gate3 output contract and public direct CLI" {
  $case = Join-Path $script:FixtureRoot "gate3-output"
  [void] [IO.Directory]::CreateDirectory($case)
  $runner = Join-Path $case "output-runner.ps1"
  $text = @'
#requires -Version 7.4
param([string] $Program)
. $Program
$result = New-CleanupResult "refused" "C:\fixture\worktree" $null "bounded`e[31m summary $([char]0x202E)$([char]0x200B)" 20 $null
Write-CleanupResult $result
exit $result.ExitCode
'@
  [IO.File]::WriteAllText($runner, $text, [Text.UTF8Encoding]::new($false))
  $output = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $runner, "-Program", $script:ProgramPath) $script:ScratchBase
  Assert-TestEqual $output.ExitCode 20 "output runner mapped exit"
  $stdoutLines = @($output.Stdout -split "\r?\n" | Where-Object { $_.Length -gt 0 })
  Assert-TestEqual $stdoutLines.Count 1 "one compact stdout object"
  Assert-TestCleanupStderrContract $output.Stderr "terminal-output-only runner"
  $json = $stdoutLines[0] | ConvertFrom-Json
  Assert-TestEqual $json.outcome "refused" "output JSON outcome"
  Assert-TestEqual $json.worktree_path "C:\fixture\worktree" "output JSON path"
  $expectedJson = '{"outcome":"refused","worktree_path":"C:\\fixture\\worktree","request_id":null,"message":"bounded?[31m summary ??"}'
  $expectedSummary = 'cleanup-worktree: refused: bounded?[31m summary ??'
  Assert-TestEqual $output.Stdout ($expectedJson + [Environment]::NewLine) "terminal JSON bytes and newline remain exact"
  Assert-TestEqual $output.Stderr ($expectedSummary + [Environment]::NewLine) "terminal summary bytes and newline remain exact"
  Assert-TestTrue (-not $output.Stderr.Contains([char]0x1B)) "stderr strips escape controls"
  Assert-TestTrue (-not $output.Stderr.Contains([char]0x202E)) "stderr strips bidi controls"
  Assert-TestTrue (-not $output.Stderr.Contains([char]0x200B)) "stderr strips zero-width controls"

  $publicCase = Join-Path $script:FixtureRoot "gate3-public-direct"
  $publicLayout = New-TestLayout $publicCase
  $publicFixture = New-TestRepository $publicCase $publicLayout
  $publicBuild = Join-Path $publicFixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($publicBuild)
  [IO.File]::WriteAllText((Join-Path $publicBuild "generated.bin"), "generated", [Text.UTF8Encoding]::new($false))
  $publicProgram = New-TestPublicProgramCopy $publicCase $publicLayout
  $public = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $publicProgram,
    "-WorktreePath", $publicFixture.Worktree, "-ExpectedHead", $publicFixture.Head, "-GeneratedRoot", "build"
  ) $script:ScratchBase
  Assert-TestEqual $public.ExitCode 0 "actual public direct CLI happy path exits zero"
  $publicOut = @($public.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $publicOut.Count 1 "public direct emits one stdout object"
  Assert-TestCleanupStderrContract $public.Stderr "public direct" 1
  Assert-TestEqual (($publicOut[0] | ConvertFrom-Json).outcome) "removed" "public direct CLI removes exact fixture"
}

Invoke-CleanupTestCase "Gate3 static executable boundary and public surface" -Platform @("Windows", "Linux") {
  $programText = [IO.File]::ReadAllText($script:ProgramPath)
  $unlinkProgramText = [IO.File]::ReadAllText($script:UnlinkProgramPath)
  $referenceText = [IO.File]::ReadAllText($script:ReferencePath)
  foreach ($pattern in @(
    "(?i)worktree\s+unlock", "(?i)worktree\s+prune", "(?i)--force", "MOVEFILE_DELAY_UNTIL_REBOOT",
    "PendingFileRenameOperations", "(?i)Restart\s*Manager", "(?i)Stop-Process", "(?i)taskkill",
    "(?i)takeown", "(?i)icacls", "(?i)Start-Process", "(?i)shutdown", "(?i)worktree\s+(move|repair)",
    '(?i)"(checkout|reset|commit|merge|rebase|update-ref|symbolic-ref)"',
    "(?i)\b(bun|npm|pnpm|yarn|winget|choco)\s+(install|add|remove|update)\b",
    "(?i)Remove-Item\s+[^\r\n]*-Recurse", '(?i)Directory\]::Delete\([^\r\n]*,\s*\$true',
    'CreateFileW\(\s*path\s*,', 'GetFileAttributesW\(path\)', 'RemoveDirectoryW\(path\)',
    'DeleteFileW\(path\)', 'MoveFileExW\(source\s*,\s*destination'
  )) {
    Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, $pattern)) "program excludes prohibited pattern $pattern"
    Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($unlinkProgramText, $pattern)) "sibling excludes prohibited pattern $pattern"
    Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch([IO.File]::ReadAllText($script:SetupProgramPath), $pattern)) "setup script excludes prohibited pattern $pattern"
  }
  Assert-TestTrue ($programText.Contains('"--git-dir", $State.CommonGitDir, "worktree", "remove", $State.Target')) "ordinary argv-safe removal form is fixed"
  $locationFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupPoolRootFileLocation \{.*?(?=\nfunction )').Value
  Assert-TestTrue ($locationFunction.Contains('return Join-Path (Get-CleanupWindowsLocalAppData) "ACF\worktree-cleanup\pool-root.json"')) "the Windows pool-root file location is fixed beneath the local application-data folder"
  $localAppDataFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupWindowsLocalAppData \{.*?(?=\nfunction )').Value
  Assert-TestTrue ($localAppDataFunction.Contains('[Security.Principal.WindowsIdentity]::GetCurrent().User.Value')) "the Windows profile is found by the token's SID"
  Assert-TestTrue ($localAppDataFunction.Contains('SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid')) "the profile path comes from the registry's profile list"
  Assert-TestTrue ($localAppDataFunction.Contains('"Local AppData", $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames')) "the local application-data value is read unexpanded"
  Assert-TestTrue (-not $programText.Contains('GetFolderPath')) "no known-folder call, which expands the process environment, locates anything"
  Assert-TestTrue ($locationFunction.Contains('$script:CleanupLinuxHome.TrimEnd("/") + "/.config/acf/worktree-cleanup/pool-root.json"')) "the Linux pool-root file location is fixed beneath the passwd home"
  Assert-TestTrue ($programText.Contains('$script:CleanupLinuxHome = [Acf.WorktreeCleanup.Native]::GetEffectiveUserHome()')) "the Linux home comes from the passwd database"
  Assert-TestTrue (-not $programText.Contains('_agent-worktrees')) "no compiled pool layout remains: the pool root comes only from the pool-root file"
  Assert-TestTrue (-not $programText.Contains('CreateDirectory($Layout.PoolRoot')) "the program never creates the pool root"
  foreach ($environmentReader in @('$env:', 'GetEnvironmentVariable', 'ExpandEnvironmentVariables', 'ExpandEnvironmentStrings', 'LOCALAPPDATA', 'XDG_CONFIG_HOME', 'SpecialFolder')) {
    Assert-TestTrue (-not $programText.Contains($environmentReader)) "the layout reads no environment variable ($environmentReader)"
  }
  # Git comes only from the installation file: the program and the root-link command name no
  # Git location, look none up on PATH or in the environment, and set the Git they run only from
  # the checked layout; set-pool-root.ps1, which looks Git up, never sets it.
  foreach ($gitSource in @('Program Files', 'git.exe', '/usr/bin', '/usr/lib/git-core', 'Get-Command', 'where.exe', '"PATH"', "'PATH'", 'EnvironmentVariable', '$env:')) {
    Assert-TestTrue (-not $programText.Contains($gitSource)) "the program names no Git location and looks none up ($gitSource)"
    Assert-TestTrue (-not $unlinkProgramText.Contains($gitSource)) "the root-link command names no Git location and looks none up ($gitSource)"
  }
  Assert-TestTrue ($programText.Contains('-FileName $script:CleanupGitPath')) "every program Git call runs the layout's checked Git"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, '(?i)-FileName\s+["'']git["'']')) "program never resolves Git through PATH"
  foreach ($scriptPath in @($script:ProgramPath, $script:UnlinkProgramPath, $script:HolderReporterPath, $script:SetupProgramPath)) {
    $assignAst = [Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref] $null, [ref] $null)
    $gitAssignments = @($assignAst.FindAll({
      param($node)
      $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:CleanupGitPath'
    }, $true))
    if ($scriptPath -eq $script:ProgramPath) {
      Assert-TestEqual $gitAssignments.Count 2 "the program sets its Git in two places only"
      Assert-TestEqual $gitAssignments[0].Right.Extent.Text '$null' "Git starts unset: there is no compiled default"
      $assignmentOwner = $gitAssignments[1].Parent
      while ($null -ne $assignmentOwner -and $assignmentOwner -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $assignmentOwner = $assignmentOwner.Parent }
      Assert-TestEqual $assignmentOwner.Name "Initialize-CleanupLayout" "the one Git assignment is layout initialization"
      Assert-TestEqual $gitAssignments[1].Right.Extent.Text 'Assert-CleanupGitExecutable -Path $Layout.GitPath -PoolRoot $Layout.PoolRoot' "and it sets the layout's Git after its checks"
    } else {
      Assert-TestEqual $gitAssignments.Count 0 "$([IO.Path]::GetFileName($scriptPath)) never sets the Git the program runs"
    }
    $followingCalls = @($assignAst.FindAll({
      param($node)
      $node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Member.Extent.Text -eq "GetFinalPathFollowingLinks"
    }, $true))
    if ($scriptPath -eq $script:SetupProgramPath) {
      Assert-TestTrue ($followingCalls.Count -ge 1) "setup resolves a Git candidate to its final path"
    } else {
      Assert-TestEqual $followingCalls.Count 0 "$([IO.Path]::GetFileName($scriptPath)) never resolves a path by following links"
    }
  }
  Assert-TestTrue ($programText.Contains('$name -match "^(?i:GIT_)"')) "Git child environment clears every inherited GIT_* variable"
  Assert-TestTrue ($programText.Contains('$start.Environment["GIT_OPTIONAL_LOCKS"] = "0"')) "read-only Git calls set optional locks only after sanitization"
  Assert-TestTrue ($programText.Contains('$start.Environment["GIT_NO_REPLACE_OBJECTS"] = "1"')) "every Git child disables replacement objects after sanitization"
  Assert-TestTrue ($programText.Contains('$effective = @("-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false") + $Arguments')) "every Git call disables both acceleration mechanisms by argv"
  $gitFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Invoke-CleanupGit \{.*?(?=\nfunction )').Value
  Assert-TestTrue ([Text.RegularExpressions.Regex]::IsMatch($gitFunction, '\n  if \(\$script:CleanupIsWindows\) \{(\s*#[^\n]*)*\s*\$effective = @\("-c", "core\.longpaths=true"\) \+ \$effective\r?\n  \}')) "every Windows Git call sets core.longpaths=true by argv, read-only calls included"
  # Every Git call goes through Invoke-CleanupGit: the one process start is in Invoke-CleanupProcess,
  # whose only program caller is Invoke-CleanupGit; the sibling and holder scripts start no process;
  # setup runs a Git candidate through it once, from Invoke-PoolRootGitProbe.
  foreach ($scriptPath in @($script:ProgramPath, $script:UnlinkProgramPath, $script:HolderReporterPath, $script:SetupProgramPath)) {
    $scriptName = [IO.Path]::GetFileName($scriptPath)
    $scriptAst = [Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref] $null, [ref] $null)
    $processCalls = @($scriptAst.FindAll({
      param($node)
      $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq "Invoke-CleanupProcess"
    }, $true))
    $scriptText = [IO.File]::ReadAllText($scriptPath)
    if ($scriptPath -eq $script:ProgramPath) {
      Assert-TestEqual $processCalls.Count 1 "$scriptName calls Invoke-CleanupProcess once"
      $owner = $processCalls[0].Parent
      while ($null -ne $owner -and $owner -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $owner = $owner.Parent }
      Assert-TestEqual $owner.Name "Invoke-CleanupGit" "$scriptName calls Invoke-CleanupProcess only from Invoke-CleanupGit"
      Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($scriptText, 'ProcessStartInfo').Count) 1 "$scriptName builds one process start, in Invoke-CleanupProcess"
    } elseif ($scriptPath -eq $script:SetupProgramPath) {
      Assert-TestEqual $processCalls.Count 1 "$scriptName runs a Git candidate in one place"
      $owner = $processCalls[0].Parent
      while ($null -ne $owner -and $owner -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $owner = $owner.Parent }
      Assert-TestEqual $owner.Name "Invoke-PoolRootGitProbe" "$scriptName runs a candidate only from its probe"
      Assert-TestTrue ($processCalls[0].Extent.Text.Contains('-FileName $Candidate -Arguments $Arguments -GitEnvironment')) "the probe clears Git's environment as program Git calls do"
      Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($scriptText, 'ProcessStartInfo|Process\]::Start\(|Start-Process').Count) 0 "$scriptName starts no process of its own"
    } else {
      Assert-TestEqual $processCalls.Count 0 "$scriptName calls no Invoke-CleanupProcess"
      Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($scriptText, 'ProcessStartInfo|Process\]::Start\(|Start-Process').Count) 0 "$scriptName starts no process"
    }
  }
  Assert-TestTrue ($referenceText.Contains('git.exe -c core.longpaths=true -c core.fsmonitor=false -c core.untrackedCache=false --git-dir')) "reference Git-removal specimen carries core.longpaths on Windows"
  Assert-TestTrue ($programText.Contains('"--literal-pathspecs", "-C", $State.Target')) "tracked-tree proof fixes literal pathspec semantics by argv"
  Assert-TestTrue ($programText.Contains('"ls-tree", "--full-tree", "-z", $State.Head')) "tracked-tree proof is full-tree and NUL-safe at immutable ExpectedHead"
  Assert-TestTrue ($programText.Contains('"HEAD^{commit}"')) "live HEAD is peeled to a commit"
  Assert-TestTrue ($programText.Contains('Join-Path $common "worktrees"')) "linked admin root is derived from the common Git directory"
  Assert-TestTrue ($programText.Contains('"ls-files", "-v", "-z"')) "hidden tracked flags are scanned"
  Assert-TestTrue ($programText.Contains('unknown_filesystem_residual')) "whole-target metadata inventory rejects unknown names"
  Assert-TestTrue ($programText.Contains('generated_entry_read_only')) "read-only generated entries refuse during preflight"
  Assert-TestTrue (-not $programText.Contains('@(32, 33)')) "Win32 33 is not retry authority"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, '\$writer\.WriteNumber\("schema_version", 1\)').Count) 1 "queue schema 1 writer remains single-homed"
  Assert-TestTrue ($programText.Contains('(Get-CleanupJsonInt32 $root "schema_version") -ne 1')) "strict parser continues to accept only queue schema 1"
  Assert-TestTrue (-not $programText.Contains('$mutationStarted')) "blanket mutation-start inference is retired"
  Assert-TestTrue ($programText.Contains('[IO.Directory]::EnumerateFileSystemEntries($entry.Root')) "drain reconciles every disposition directory"
  Assert-TestTrue ($programText.Contains('"[", "]"')) "generated-root patterns reject square brackets"
  Assert-TestTrue (-not $programText.Contains("GetEnvironmentVariable")) "no environment layout surface"
  Assert-TestTrue ($programText.Contains('private static string ToExtendedLocalPath(string path)')) "native long-path conversion is private and single-homed"
  Assert-TestTrue ($programText.Contains('string extended = @"\\?\" + path;')) "native conversion adds the extended prefix internally"
  Assert-TestTrue ([Text.RegularExpressions.Regex]::IsMatch($programText, 'CreateFileW\(\s*ToExtendedLocalPath\(path\),')) "CreateFileW receives only an internally converted path"
  Assert-TestTrue (-not $programText.Contains('GetFileAttributesW')) "attribute existence proof no longer follows dangling symbolic-link targets"
  Assert-TestTrue ($programText.Contains('GetFileBasicInformationByHandleEx(handle, FILE_BASIC_INFO_CLASS')) "attributes are read from one no-follow reparse-object handle"
  Assert-TestTrue ($programText.Contains('string nativePath = ToExtendedLocalPath(path);')) "exact file and directory deletion share the internal conversion"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, 'string nativeSource = ToExtendedLocalPath\(source\);').Count) 2 "both MoveFileExW wrappers convert their source"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, 'string nativeDestination = ToExtendedLocalPath\(destination\);').Count) 2 "both MoveFileExW wrappers convert their destination"
  Assert-TestTrue ($programText.Contains('FILE_CASE_SENSITIVE_INFO_CLASS')) "native case-sensitivity query is present"
  Assert-TestTrue ($programText.Contains('GetFinalPathNameByHandleW')) "physical final-path observation is present"
  Assert-TestTrue ($programText.Contains('GetFinalDosPath')) "no-follow normalized DOS-coordinate observation is present"
  Assert-TestTrue ($programText.Contains('generated_root_dos_alias')) "alternate root spellings have an explicit refusal"
  Assert-TestTrue ($programText.Contains('generated_root_physical_overlap')) "physical or identity-duplicate roots have an explicit refusal"
  Assert-TestTrue ($programText.Contains('ProbeDeleteAccess')) "complete DELETE-access probe is present"
  Assert-TestTrue ($programText.Contains('Get-CleanupInventorySha256')) "deterministic inventory commitment is present"
  Assert-TestTrue ($programText.Contains('[Security.Cryptography.CryptoStream]::new(')) "canonical inventory JSON streams directly into SHA-256"
  $inventoryFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupInventorySha256\s*\{.*?(?=\r?\nfunction New-CleanupDeletionPlan)').Value
  Assert-TestTrue (-not $inventoryFunction.Contains('$stream.ToArray()')) "inventory hashing does not materialize a second canonical byte array"
  Assert-TestTrue (-not $programText.Contains('Ancestors =')) "plan entries no longer copy ancestor arrays"
  Assert-TestTrue (-not $programText.Contains('ReparseDanglingPrefix =')) "dangling proof does not copy per-link prefix arrays"
  Assert-TestTrue ($programText.Contains('DanglingPrefixProofNode Parent')) "dangling proof is represented by interned parent-linked nodes"
  Assert-TestTrue ($programText.Contains('DeletePlanInventoryComparer')) "inventory ordering is explicit ordinal code"
  Assert-TestTrue ($programText.Contains('DeletePlanExecutionComparer')) "execution ordering is explicit ordinal code"
  $executionComparer = [Text.RegularExpressions.Regex]::Match($programText, '(?s)public sealed class DeletePlanExecutionComparer.*?(?=\r?\n\s*\[StructLayout)').Value
  Assert-TestTrue ($executionComparer.Contains('if (left.Reparse != right.Reparse)')) "execution still orders reparse sources first"
  Assert-TestTrue ($executionComparer.Contains('int depth = right.Depth.CompareTo(left.Depth);')) "execution still orders deeper entries first"
  Assert-TestTrue ($executionComparer.Contains('StringComparer.Ordinal.Compare(right.Path, left.Path)')) "execution still uses descending ordinal path tie-break"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($referenceText, 'ad3fe977abaf808127f839dc498a8e874e9502a6dbaae91b58ef852c90394a45').Count) 1 "reference records exactly one accepted retained-tree inventory-v2 digest"
  Assert-TestTrue ($referenceText.Contains('inventory version 2')) "reference binds the accepted digest to inventory version 2"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($referenceText, '6e8a05abf9039fd96616fde595adc6a7339c7020f55bc4a00822fe4a1fdf02a7').Count) 1 "reference records exactly one full-size disposable plan digest"
  Assert-TestTrue ($referenceText.Contains('outcome `removed`, defined and')) "reference records the integrated generic-core removal result"
  Assert-TestTrue ($referenceText.Contains('-c core.fsmonitor=false -c core.untrackedCache=false --git-dir')) "reference Git-removal specimen visibly carries independent config overrides"
  Assert-TestTrue (-not $referenceText.Contains('copyfile-backed cleanup remains pending')) "reference no longer reports the passed scale gate as pending"
  $timeoutInstruction = 'Set `timeout: 1500000` for exact cleanup; increase it when known scale warrants. Progress does not extend the timeout. If terminal JSON and exit settlement are absent, report the run as unresolved.'
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($referenceText, [Text.RegularExpressions.Regex]::Escape($timeoutInstruction)).Count) 1 "reference single-homes the exact timeout and unresolved-run instruction"
  Assert-TestTrue ($referenceText.Contains('cleanup-progress non-authoritative phase=probe elapsed=149s checkpoint=28411/162343')) "reference carries the compact progress-line form"
  foreach ($phase in @("planning", "probe", "delete", "revalidate", "git-remove")) {
    Assert-TestTrue ($referenceText.Contains('`' + $phase + '`')) "reference names the bounded $phase phase"
  }
  Assert-TestTrue ($programText.Contains('generated_root_state')) "queue schema stores generated-root state"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, '\$script:CleanupInventoryVersion\s*=\s*3').Count) 1 "inventory version 3 is single-homed"
  Assert-TestTrue ($inventoryFunction.Contains('$writer.WriteNumber("inventory_version", $script:CleanupInventoryVersion)')) "canonical hash bytes use the single inventory-v3 authority"
  Assert-TestTrue ($programText.Contains('if ($inventoryVersion -ne $script:CleanupInventoryVersion)')) "strict parser accepts only the current inventory authority"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, 'InventoryVersion = \$script:CleanupInventoryVersion').Count) 2 "plan and new queue record bind inventory v3 through one authority"
  Assert-TestTrue (-not $programText.Contains('InventoryVersion = 1')) "no writer or copied record creates undeployed inventory v1"
  Assert-TestTrue (-not $programText.Contains('InventoryVersion = 2')) "no writer or copied record recreates historical inventory v2"
  Assert-TestTrue (-not $programText.Contains('$inventoryVersion -ne 1')) "no compatibility parser accepts undeployed inventory v1"
  Assert-TestTrue (-not $programText.Contains('$inventoryVersion -ne 2')) "no compatibility parser accepts historical inventory v2"
  Assert-TestTrue ($programText.Contains('generated_root_target')) "generated-root target classification remains explicit"
  Assert-TestTrue ($programText.Contains('dangling_generated_root_target')) "narrow absent generated-root target classification is explicit"
  Assert-TestTrue ($programText.Contains('tracked_tree_target')) "tracked-tree evidence-only target classification is explicit"
  $resolverFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Resolve-CleanupReparseTarget\s*\{.*?(?=\r?\nfunction Get-CleanupInventorySha256)').Value
  $componentObservationIndex = $resolverFunction.IndexOf('Get-CleanupDanglingTargetProof', [StringComparison]::Ordinal)
  $wholeTargetObservationIndex = $resolverFunction.IndexOf('Test-CleanupPathExists $resolved', [StringComparison]::Ordinal)
  Assert-TestTrue ($componentObservationIndex -ge 0 -and $wholeTargetObservationIndex -gt $componentObservationIndex) "resolver validates generated-root target components before any safe final whole-target observation"
  $danglingProofFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupDanglingTargetProof\s*\{.*?(?=\r?\nfunction Test-CleanupDanglingTargetProofExact)').Value
  Assert-TestTrue (-not $danglingProofFunction.Contains('Test-CleanupPathExists $Target')) "dangling final absence is re-established component-wise rather than by opening the whole target"
  Assert-TestTrue ($programText.Contains('[string]::Equals($current.Target, $Entry.ReparseTarget, [StringComparison]::Ordinal)')) "immediate target equality matches byte-exact inventory-v3 equality"
  foreach ($class in @('"generated_root_target" {', '"dangling_generated_root_target" {', '"tracked_tree_target" {')) {
    Assert-TestTrue ($inventoryFunction.Contains($class)) "inventory serializer exhaustively dispatches $class"
  }
  Assert-TestTrue ($inventoryFunction.Contains('default {')) "inventory serializer refuses unknown target classes"
  Assert-TestTrue ($programText.Contains('[Acf.WorktreeCleanup.Native]::ProbeDeleteAccess($entry.Path)')) "delete-access probe receives only source plan entry paths"
  Assert-TestTrue ($programText.Contains('[Acf.WorktreeCleanup.Native]::DeleteExact($entry.Path, $entry.Directory)')) "exact deletion receives only source plan entry paths"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, 'ProbeDeleteAccess\([^\r\n]*(Reparse(Target|Dangling|Containing)|DeepestExisting|FirstMissing)')) "all target and dangling-proof fields are excluded from delete-access operands"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, 'DeleteExact\([^\r\n]*(Reparse(Target|Dangling|Containing)|DeepestExisting|FirstMissing)')) "all target and dangling-proof fields are excluded from deletion operands"
  $confirmationFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Confirm-CleanupFirstEntryExecutionBlock\s*\{.*?(?=\r?\nfunction Assert-CleanupGeneratedRootsAbsentNoFollow)').Value
  Assert-TestTrue ($confirmationFunction.Length -gt 0) "first-entry execution-block confirmation is single-homed"
  Assert-TestTrue (-not $confirmationFunction.Contains('DeleteExact')) "confirmation never repeats destructive deletion"
  Assert-TestTrue (-not $confirmationFunction.Contains('ProbeDeleteAccess')) "confirmation never requires the access probe to reproduce the event"
  Assert-TestTrue ($confirmationFunction.Contains('Test-CleanupPlanEntryCurrent $validated.State $plan $plan.Entries[0]')) "confirmation immediately rechecks the fresh ordinal-zero entry before persistence"
  $deletionFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Invoke-CleanupDeletionPlan\s*\{.*?(?=\r?\nfunction Test-CleanupTimestamp)').Value
  Assert-TestTrue ($deletionFunction.Contains('$Progress.AttemptedCount++')) "attempt progress increments immediately before exact deletion"
  Assert-TestTrue ($deletionFunction.Contains('$Progress.DeletedCount++')) "successful deletion progress is caller-visible"
  Assert-TestTrue ($deletionFunction.Contains('$index -eq 0 -and $Progress.AttemptedCount -eq 1 -and $Progress.DeletedCount -eq 0')) "eligibility requires ordinal zero, one attempt, and zero successes"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, '\$progress\.GitAttempted\s*=\s*\$true').Count) 2 "direct and drain mark Git attempted immediately before their ordinary Git call"
  $drainFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Invoke-CleanupDrainRecord\s*\{.*?(?=\r?\nfunction Invoke-CleanupDrainLocked)').Value
  Assert-TestTrue (-not $drainFunction.Contains('New-CleanupQueueRecord')) "drain cannot create new retry authority"
  Assert-TestTrue ($drainFunction.Contains('Update-CleanupQueueRecordBlock')) "drain can only refresh the same exact block observation"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($programText, 'Get-CleanupPostDeleteValidatedState').Count) 3 "one shared helper serves direct and drain post-delete validation"
  Assert-TestTrue ($programText.Contains('Assert-CleanupGeneratedRootsAbsentNoFollow $rescanned.Roots')) "shared helper proves roots absent after the full rescan"
  $postDeleteFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupPostDeleteValidatedState\s*\{.*?(?=\r?\nfunction Assert-CleanupStateMatchesRecord)').Value
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($postDeleteFunction, 'Assert-CleanupGeneratedRootsAbsentNoFollow \$rescanned\.Roots').Count) 2 "shared helper repeats the cheap root-absence proof immediately before Git handoff"
  Assert-TestTrue ($programText.Contains('queue-{0}.part')) "program-owned queue temps use non-authoritative part extension"
  Assert-TestTrue ($programText.Contains('.evidence')) "review evidence uses non-authoritative extension"

  $tokens = $null
  $errors = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile($script:ProgramPath, [ref] $tokens, [ref] $errors)
  Assert-TestEqual $errors.Count 0 "program parses"
  $definedCleanupFunctions = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($functionAst in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true))) {
    [void] $definedCleanupFunctions.Add($functionAst.Name)
  }
  $invokedCleanupFunctions = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($commandAst in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true))) {
    $name = $commandAst.GetCommandName()
    if ($null -ne $name -and $name -match '^[A-Za-z]+-Cleanup') { [void] $invokedCleanupFunctions.Add($name) }
  }
  $undefinedCleanupFunctions = @($invokedCleanupFunctions | Where-Object { -not $definedCleanupFunctions.Contains($_) } | Sort-Object)
  Assert-TestEqual $undefinedCleanupFunctions.Count 0 ("every invoked internal cleanup command has a definition: " + ($undefinedCleanupFunctions -join ","))
  $retryWriterNames = @("New-CleanupQueueRecord", "Write-CleanupNewPending", "Update-CleanupQueueRecordBlock", "Update-CleanupPending")
  foreach ($catchAst in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CatchClauseAst] }, $true))) {
    foreach ($forbidden in $retryWriterNames) {
      Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($catchAst.Extent.Text, ('(?i)\b' + [Text.RegularExpressions.Regex]::Escape($forbidden) + '\b'))) "catch blocks cannot create or refresh pending retry authority through $forbidden"
    }
  }
  $unlinkTokens = $null
  $unlinkErrors = $null
  $unlinkAst = [Management.Automation.Language.Parser]::ParseFile($script:UnlinkProgramPath, [ref] $unlinkTokens, [ref] $unlinkErrors)
  Assert-TestEqual $unlinkErrors.Count 0 "sibling parses in the shared static audit"
  foreach ($catchAst in @($unlinkAst.FindAll({ param($node) $node -is [Management.Automation.Language.CatchClauseAst] }, $true))) {
    foreach ($forbidden in $retryWriterNames) {
      Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($catchAst.Extent.Text, ('(?i)\b' + [Text.RegularExpressions.Regex]::Escape($forbidden) + '\b'))) "sibling catch blocks cannot create or refresh pending retry authority through $forbidden"
    }
  }
  $publicNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath } | Sort-Object)
  Assert-TestEqual ($publicNames -join ",") "Drain,ExpectedHead,GeneratedRoot,WorktreePath" "public CLI has only approved parameters"
  $unlinkPublicNames = @($unlinkAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath } | Sort-Object)
  Assert-TestEqual ($unlinkPublicNames -join ",") "LinkName,WorktreePath" "the root-link CLI has only approved parameters"

  # The pool root is read once, at layout time, and only through the fixed location.
  $readCalls = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq "Read-CleanupPoolRootFile" }, $true))
  Assert-TestEqual $readCalls.Count 1 "the pool-root file has one reader call"
  $configuredFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupConfiguredLayout \{.*?(?=\nfunction )').Value
  Assert-TestTrue ($configuredFunction.Contains('Read-CleanupPoolRootFile $PoolRootFile')) "the one reader call is the configured layout"
  $configuredCalls = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq "Get-CleanupConfiguredLayout" }, $true))
  Assert-TestEqual $configuredCalls.Count 1 "the program builds a configured layout in one place"
  $productionFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-ProductionCleanupLayout \{.*?(?=\nfunction )').Value
  Assert-TestTrue ($productionFunction.Contains('Get-CleanupConfiguredLayout -PoolRootFile (Get-CleanupPoolRootFileLocation)')) "production reads the file at the fixed location"
  foreach ($lockedFunctionName in @("Invoke-CleanupInternal", "Invoke-CleanupDirectLocked", "Invoke-CleanupDrainLocked")) {
    $lockedFunction = [Text.RegularExpressions.Regex]::Match($programText, ('(?s)function ' + $lockedFunctionName + ' \{.*?(?=\nfunction |\nif \(\$MyInvocation)')).Value
    Assert-TestTrue ($lockedFunction.Length -gt 0) "$lockedFunctionName is found"
    foreach ($reader in @("Read-CleanupPoolRootFile", "Get-CleanupConfiguredLayout", "Get-ProductionCleanupLayout", "Get-CleanupPoolRootFileLocation")) {
      Assert-TestTrue (-not $lockedFunction.Contains($reader)) "$lockedFunctionName does not read the pool-root file again ($reader)"
    }
  }

  # set-pool-root.ps1 shares cleanup's checks rather than holding a second copy.
  $setupTokens = $null
  $setupErrors = $null
  $setupAst = [Management.Automation.Language.Parser]::ParseFile($script:SetupProgramPath, [ref] $setupTokens, [ref] $setupErrors)
  Assert-TestEqual $setupErrors.Count 0 "setup script parses"
  $setupPublicNames = @($setupAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath } | Sort-Object)
  Assert-TestEqual ($setupPublicNames -join ",") "Git,PoolRoot,Replace" "the setup CLI has only approved parameters"
  $setupDefined = @($setupAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
  Assert-TestEqual (@($setupDefined | Where-Object { $_ -match 'Cleanup' }).Count) 0 "the setup script defines no cleanup check of its own"
  $setupInvoked = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($commandAst in @($setupAst.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true))) {
    $name = $commandAst.GetCommandName()
    if ($null -ne $name) { [void] $setupInvoked.Add($name) }
  }
  foreach ($shared in @("Assert-CleanupPoolRoot", "Assert-CleanupPoolRootFilePlacement", "Get-CleanupConfiguredLayout", "Get-CleanupPoolRootFileLocation", "Assert-CleanupGitExecutable", "ConvertTo-CleanupGitForm")) {
    Assert-TestTrue ($setupInvoked.Contains($shared)) "the setup script runs cleanup's own $shared"
    Assert-TestTrue ($definedCleanupFunctions.Contains($shared)) "$shared is defined in cleanup-worktree.ps1"
  }
  $setupUndefined = @($setupInvoked | Where-Object { $_ -match '^[A-Za-z]+-Cleanup' -and -not $definedCleanupFunctions.Contains($_) })
  Assert-TestEqual $setupUndefined.Count 0 ("every cleanup command the setup script invokes is defined: " + ($setupUndefined -join ","))
  Assert-TestTrue ([IO.File]::ReadAllText($script:SetupProgramPath).Contains('(Join-Path $PSScriptRoot "cleanup-worktree.ps1")')) "the setup script loads the cleanup program beside it"
  $nativeMutationCalls = @($ast.FindAll({
    param($node)
    $node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and
      $node.Member.Value -in @("ProbeDeleteAccess", "DeleteExact")
  }, $true))
  Assert-TestTrue ($nativeMutationCalls.Count -ge 3) "AST finds the bounded native probe/delete call sites"
  foreach ($call in $nativeMutationCalls) {
    Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($call.Extent.Text, '(?i)Reparse(Target|Dangling|Containing)|DeepestExisting|FirstMissing|ExpectedHead(Tree|Mode|Type|Path)')) "AST mutation operands exclude all target and dangling-proof fields"
  }
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, '(?im)GeneratedRoot[^\r\n=]*=[^\r\n]*Reparse(Target|Dangling)')) "target proof cannot become generated-root authority"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, '(?is)Invoke-CleanupGitRemoval[^}]*(?:Reparse(Target|Dangling|Containing)|DeepestExisting|FirstMissing)')) "target proof cannot reach ordinary Git-removal argv"

  # The private BAT wrapper is not part of this distribution.
}

# Root-link and result-settlement test traceability:
# rows 1-11 map in order to the next eleven declared RootLink cases. Row 12's
# prohibited-pattern and catch-block extensions live additively in the existing
# Gate3 static case; the twelfth RootLink case proves dual-file command closure.
# Rows 13-14 map to the two CleanerSettlement cases; rows 15 and 17 map to
# RootLink sibling lock-disposal settlement; rows 16-18 map to RootLink sibling
# writer and upstream settlement guards. The public-layout totality assertion in
# the final case additionally verifies §4.3's exit-from-established-result rule.

Invoke-CleanupTestCase "RootLink junction happy path preserves target then ordinary cleanup succeeds" {
  $case = Join-Path $script:FixtureRoot "root-link-happy"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines @("node_modules/")
  $target = Join-Path $case "disposable-target"
  [void] [IO.Directory]::CreateDirectory((Join-Path $target "nested"))
  [IO.File]::WriteAllText((Join-Path $target "alpha.txt"), "alpha`n", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $target "nested\bravo.bin"), "bravo`n", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target
  $repositoryBefore = Get-TestRepositorySnapshot $fixture
  $link = Join-Path $fixture.Worktree "node_modules"
  [void] (New-Item -ItemType Junction -Path $link -Target $target)
  $linkIdentity = Get-CleanupIdentity $link
  $linkInfo = [Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($link)
  Assert-TestTrue $linkInfo.NameSurrogate "real junction carries the name-surrogate bit"
  Assert-TestEqual ([uint32] $linkInfo.Tag) ([uint32] 2684354563) "real junction carries the accepted mount-point tag"

  $refusal = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @("node_modules")
  Assert-TestEqual $refusal.Outcome "refused" "ordinary cleanup refuses the root-level junction"
  Assert-TestTrue $refusal.Message.Contains("node_modules") "cleanup refusal names the offending link"
  Assert-TestTrue $refusal.Message.Contains("scripts/unlink-root-link.ps1") "cleanup refusal names the sibling recovery command"
  Assert-TestTrue (Test-CleanupIdentityEqual $linkIdentity (Get-CleanupIdentity $link)) "cleanup refusal preserves junction identity"

  $publicUnlink = New-TestPublicUnlinkProgramCopy $case $layout
  $unlink = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $publicUnlink,
    "-WorktreePath", $fixture.Worktree, "-LinkName", "node_modules"
  ) $script:ScratchBase
  Assert-TestEqual $unlink.ExitCode 0 "public sibling exits zero"
  $unlinkLines = @($unlink.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $unlinkLines.Count 1 "public sibling emits one compact result"
  Assert-TestCleanupStderrContract $unlink.Stderr "public root-link unlink"
  $unlinkResult = $unlinkLines[0] | ConvertFrom-Json
  Assert-TestEqual $unlinkResult.outcome "removed" "public sibling reports removed"
  Assert-TestTrue ($null -eq $unlinkResult.request_id) "public sibling request ID is null"
  Assert-TestTrue (-not (Test-CleanupPathExists $link)) "junction entry is absent after sibling success"
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "public sibling preserves disposable target"

  $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $fixture.Worktree -ExpectedHead $fixture.Head -GeneratedRoot @()
  Assert-TestRemovedAndPreserved $fixture $repositoryBefore $removed
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "ordinary cleanup after unlink preserves target"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.PendingRoot, "*.json")).Count 0 "happy path creates no pending record"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.CompletedRoot, "*.json")).Count 0 "happy path creates no completed record"
  Assert-TestEqual @([IO.Directory]::GetFiles($layout.ReviewRoot, "*.json")).Count 0 "happy path creates no review record"
}

Invoke-CleanupTestCase "RootLink name classifier is exhaustive and filesystem-free" {
  $invalidNames = @(
    "", "   ", ("a" + [char] 0 + "b"), "a\b", "a/b", "C:\escape", "C:relative",
    "\\server\share", "\\.\C:\device", "\\?\C:\extended", "file:stream", "wild*card",
    "wild?card", "bad<name", 'bad"name', "bad|name", ("a" + [char] 1 + "b"), ".", "..",
    "CON", "con.txt", "PRN", "AUX.log", "NUL", 'CONIN$', 'CONOUT$.txt', "COM1", "COM9.txt",
    "COM¹", "COM².txt", "COM³", "LPT1", "LPT9.log", "LPT¹", "LPT².txt", "LPT³",
    "trailing.", "trailing ", ("a" * 256)
  )
  foreach ($name in $invalidNames) {
    $reason = Get-TestRootLinkRefusalReason { Assert-RootLinkName $name }.GetNewClosure()
    Assert-TestEqual $reason "root_link_name_invalid" "invalid name is rejected lexically: $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($name)))"
  }
  foreach ($name in @(".git", ".GIT", ".Git")) {
    $reason = Get-TestRootLinkRefusalReason { Assert-RootLinkName $name }.GetNewClosure()
    Assert-TestEqual $reason "root_link_name_git_control" ".git control name is explicitly classified"
  }
  Assert-RootLinkName ("a" * 255)
  $classifierText = (Get-Command Assert-RootLinkName).ScriptBlock.ToString()
  foreach ($forbidden in @("Invoke-CleanupGit", "Test-CleanupPathExists", "Get-CleanupAttributes", "[IO.File]", "[IO.Directory]", "Acf.WorktreeCleanup.Native")) {
    Assert-TestTrue (-not $classifierText.Contains($forbidden, [StringComparison]::Ordinal)) "lexical classifier contains no filesystem or Git reach: $forbidden"
  }

  $case = Join-Path $script:FixtureRoot "root-link-empty-public"
  $layout = New-TestLayout $case
  $publicUnlink = New-TestPublicUnlinkProgramCopy $case $layout
  $empty = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $publicUnlink,
    "-WorktreePath", "C:\outside-and-unobserved", "-LinkName", ""
  ) $script:ScratchBase
  Assert-TestEqual $empty.ExitCode 20 "public CLI admits empty LinkName only to return the lexical refusal"
  $emptyResult = $empty.Stdout.Trim() | ConvertFrom-Json
  Assert-TestEqual $emptyResult.outcome "refused" "public empty LinkName settles as refused"
  Assert-TestTrue $emptyResult.message.Contains("root_link_name_invalid") "public empty LinkName carries the required reason"
}

Invoke-CleanupTestCase "RootLink containment rejects outside reparse and non-directory roots before entry reach" {
  $case = Join-Path $script:FixtureRoot "root-link-containment"
  $layout = New-TestLayout $case
  $outside = Join-Path $case "outside-worktree"
  $outsideEntry = Join-Path $outside "node_modules"
  [void] [IO.Directory]::CreateDirectory($outsideEntry)
  $outsideResult = Invoke-TestRootLink $layout $outside "node_modules"
  Assert-TestTrue $outsideResult.Message.Contains("root_link_worktree_outside_pool") "outside root has the dedicated refusal"
  Assert-TestTrue ([IO.Directory]::Exists($outsideEntry)) "outside-root refusal does not reach its entry"

  $reparseTarget = Join-Path $case "reparse-worktree-target"
  $reparseEntry = Join-Path $reparseTarget "node_modules"
  [void] [IO.Directory]::CreateDirectory($reparseEntry)
  $reparseRoot = Join-Path $layout.PoolRoot "project\repo\reparse\worktree"
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($reparseRoot))
  [void] (New-Item -ItemType Junction -Path $reparseRoot -Target $reparseTarget)
  $reparseResult = Invoke-TestRootLink $layout $reparseRoot "node_modules"
  Assert-TestTrue $reparseResult.Message.Contains("root_link_worktree_not_ordinary") "reparse worktree root has the dedicated refusal"
  Assert-TestTrue ([IO.Directory]::Exists($reparseEntry)) "reparse-root refusal does not reach its child"

  $fileRoot = Join-Path $layout.PoolRoot "project\repo\file\worktree"
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($fileRoot))
  [IO.File]::WriteAllText($fileRoot, "not a directory", [Text.UTF8Encoding]::new($false))
  $fileResult = Invoke-TestRootLink $layout $fileRoot "node_modules"
  Assert-TestTrue $fileResult.Message.Contains("root_link_worktree_not_ordinary") "file worktree root has the dedicated refusal"
  Remove-TestGeneratedRoot $reparseRoot
}

Invoke-CleanupTestCase "RootLink type gate preserves ordinary file linked-file readonly and absent entries" {
  $case = Join-Path $script:FixtureRoot "root-link-types"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout

  $ordinary = Join-Path $fixture.Worktree "empty-directory"
  [void] [IO.Directory]::CreateDirectory($ordinary)
  $ordinaryResult = Invoke-TestRootLink $layout $fixture.Worktree "empty-directory"
  Assert-TestTrue $ordinaryResult.Message.Contains("root_link_not_reparse") "empty ordinary directory is refused as non-reparse"
  Assert-TestTrue ([IO.Directory]::Exists($ordinary)) "empty ordinary directory survives"

  $file = Join-Path $fixture.Worktree "ordinary-file"
  [IO.File]::WriteAllText($file, "ordinary", [Text.UTF8Encoding]::new($false))
  $fileResult = Invoke-TestRootLink $layout $fixture.Worktree "ordinary-file"
  Assert-TestTrue $fileResult.Message.Contains("root_link_not_directory") "ordinary file is refused"
  Assert-TestTrue ([IO.File]::Exists($file)) "ordinary file survives"

  $hardTarget = Join-Path $case "hardlink-target.bin"
  [IO.File]::WriteAllText($hardTarget, "hardlink", [Text.UTF8Encoding]::new($false))
  $hardLink = Join-Path $fixture.Worktree "file-link"
  [void] (New-Item -ItemType HardLink -Path $hardLink -Target $hardTarget)
  $hardResult = Invoke-TestRootLink $layout $fixture.Worktree "file-link"
  Assert-TestTrue $hardResult.Message.Contains("root_link_not_directory") "file link is refused"
  Assert-TestTrue ([IO.File]::Exists($hardLink)) "file link survives"

  $directoryReparse = [uint32] ([Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY -bor [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT)
  $nonSurrogate = [pscustomobject]@{ Attributes = $directoryReparse; Tag = [uint32] 1; NameSurrogate = $false }
  $nonSurrogateReason = Get-TestRootLinkRefusalReason { Assert-RootLinkType $nonSurrogate }.GetNewClosure()
  Assert-TestEqual $nonSurrogateReason "root_link_not_name_surrogate" "non-surrogate directory reparse is independently refused"

  $unsupported = [pscustomobject]@{ Attributes = $directoryReparse; Tag = [uint32] 2684354572; NameSurrogate = $true }
  $unsupportedReason = Get-TestRootLinkRefusalReason { Assert-RootLinkType $unsupported }.GetNewClosure()
  Assert-TestEqual $unsupportedReason "root_link_unsupported_tag" "unaccepted surrogate tag is independently refused"

  $readOnlyTarget = Join-Path $case "readonly-target"
  [void] [IO.Directory]::CreateDirectory($readOnlyTarget)
  [IO.File]::WriteAllText((Join-Path $readOnlyTarget "sentinel.txt"), "readonly", [Text.UTF8Encoding]::new($false))
  $readOnlyLink = Join-Path $fixture.Worktree "readonly-link"
  [void] (New-Item -ItemType Junction -Path $readOnlyLink -Target $readOnlyTarget)
  $linkAttributesBefore = [uint32] ([Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($readOnlyLink).Attributes)
  $targetAttributesBefore = [uint32] ([Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($readOnlyTarget).Attributes)
  try {
    [IO.File]::SetAttributes($readOnlyLink, [IO.FileAttributes] ($linkAttributesBefore -bor [uint32] [IO.FileAttributes]::ReadOnly))
    $readOnlyAttributes = [uint32] ([Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($readOnlyLink).Attributes)
    Assert-TestTrue (($readOnlyAttributes -band [uint32] [IO.FileAttributes]::ReadOnly) -ne 0) "fixture establishes ReadOnly on the no-follow junction entry"
    $readOnlyResult = Invoke-TestRootLink $layout $fixture.Worktree "readonly-link"
    Assert-TestTrue $readOnlyResult.Message.Contains("root_link_read_only") "on-disk ReadOnly mount point is refused"
    Assert-TestTrue (Test-CleanupPathExists $readOnlyLink) "ReadOnly junction survives"
    $readOnlyAfter = [uint32] ([Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($readOnlyLink).Attributes)
    Assert-TestEqual $readOnlyAfter $readOnlyAttributes "ReadOnly refusal leaves the on-disk attribute unchanged"
    Assert-TestEqual ([uint32] ([Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($readOnlyTarget).Attributes)) $targetAttributesBefore "ReadOnly fixture and refusal do not change target attributes"
  } finally {
    if (Test-CleanupPathExists $readOnlyLink) {
      [IO.File]::SetAttributes($readOnlyLink, [IO.FileAttributes] $linkAttributesBefore)
      Remove-TestGeneratedRoot $readOnlyLink
    }
    [IO.File]::SetAttributes($readOnlyTarget, [IO.FileAttributes] $targetAttributesBefore)
  }

  $absentResult = Invoke-TestRootLink $layout $fixture.Worktree "absent-entry"
  Assert-TestTrue $absentResult.Message.Contains("root_link_absent") "absent entry is refused and never treated as prior success"

  foreach ($path in @($ordinary, $file, $hardLink)) { Remove-TestGeneratedRoot $path }
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "RootLink directory symlink is a surrogate but remains outside the allowlist" {
  $case = Join-Path $script:FixtureRoot "root-link-symlink"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $target = Join-Path $case "symlink-target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "sentinel.txt"), "symlink-target", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target
  $source = Join-Path $fixture.Worktree "directory-symlink"
  $realSymlink = $false
  try {
    [void] (New-Item -ItemType SymbolicLink -Path $source -Target $target -ErrorAction Stop)
    $realSymlink = $true
  } catch {
    $realSymlink = $false
  }

  if ($realSymlink) {
    $information = [Acf.WorktreeCleanup.Native]::GetNoFollowAttributeTag($source)
    Assert-TestTrue $information.NameSurrogate "real directory symlink carries the name-surrogate bit"
    $result = Invoke-TestRootLink $layout $fixture.Worktree "directory-symlink"
    Assert-TestTrue $result.Message.Contains("root_link_unsupported_tag") "real directory symlink reaches the allowlist refusal"
    Assert-TestTrue (Test-CleanupPathExists $source) "unsupported directory symlink survives"
    Remove-TestGeneratedRoot $source
  } else {
    $information = [pscustomobject]@{
      Attributes = [uint32] ([Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY -bor [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT)
      Tag = [uint32] 2684354572
      NameSurrogate = $true
    }
    $reason = Get-TestRootLinkRefusalReason { Assert-RootLinkType $information }.GetNewClosure()
    Assert-TestEqual $reason "root_link_unsupported_tag" "metadata seam proves symlink surrogate and allowlist gates are independent"
  }
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "directory-symlink refusal preserves target"
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "RootLink DOS alias is refused before native unlink" {
  $case = Join-Path $script:FixtureRoot "root-link-dos-alias"
  [void] [IO.Directory]::CreateDirectory($case)
  $probe = Join-Path $case "LongRootLinkAliasCapabilityDirectory"
  [void] [IO.Directory]::CreateDirectory($probe)
  $shortProbe = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($probe)
  $hasShortAlias = -not [string]::Equals(
    (Get-CanonicalCleanupPath $probe -RequireAbsolute),
    (Get-CanonicalCleanupPath $shortProbe -RequireAbsolute),
    [StringComparison]::OrdinalIgnoreCase
  )
  if ($hasShortAlias) {
    $layout = New-TestLayout $case
    $fixture = New-TestRepository $case $layout
    $target = Join-Path $case "alias-target"
    [void] [IO.Directory]::CreateDirectory($target)
    $longName = "LongRootLevelJunctionNameForAlias"
    $source = Join-Path $fixture.Worktree $longName
    [void] (New-Item -ItemType Junction -Path $source -Target $target)
    $shortSource = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($source)
    $shortLeaf = [IO.Path]::GetFileName($shortSource)
    Assert-TestTrue (-not [string]::Equals($shortLeaf, $longName, [StringComparison]::OrdinalIgnoreCase)) "real junction exposes a short leaf"
    $before = Get-CleanupIdentity $source
    $result = Invoke-TestRootLink $layout $fixture.Worktree $shortLeaf
    Assert-TestTrue $result.Message.Contains("root_link_dos_alias") "real 8.3 alias reaches DOS-coordinate refusal"
    Assert-TestTrue (Test-CleanupIdentityEqual $before (Get-CleanupIdentity $source)) "DOS alias refusal precedes native unlink"
    Remove-TestGeneratedRoot $source
    Remove-TestWorktreeOrdinary $fixture
  } else {
    $reason = Get-TestRootLinkRefusalReason {
      Assert-RootLinkDosCoordinate "C:\fixture\LONGRO~1" "C:\fixture\LongRootLevelJunctionNameForAlias"
    }
    Assert-TestEqual $reason "root_link_dos_alias" "pure coordinate seam proves alternate spelling refusal when 8.3 aliases are unavailable"
    Assert-TestEqual (Get-CanonicalCleanupPath $shortProbe -RequireAbsolute) (Get-CanonicalCleanupPath $probe -RequireAbsolute) "capability probe explicitly establishes the fallback condition"
  }
}

Invoke-CleanupTestCase "RootLink tracked descendant and unavailable index both preserve source and target" {
  $case = Join-Path $script:FixtureRoot "root-link-index"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $primaryTracked = Join-Path $fixture.Repository "node_modules\tracked.txt"
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($primaryTracked))
  [IO.File]::WriteAllText($primaryTracked, "tracked-through-link`n", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "add", "--", "node_modules/tracked.txt"))
  [void] (Invoke-TestGit @("-C", $fixture.Repository, "commit", "-m", "tracked root-link descendant"))
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard", "main"))
  $fixture.Head = (Invoke-TestGit @("-C", $fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim()
  $trackedDirectory = Join-Path $fixture.Worktree "node_modules"
  [IO.Directory]::Delete($trackedDirectory, $true)
  $target = Join-Path $case "tracked-target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "tracked.txt"), "tracked-through-link`n", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target
  [void] (New-Item -ItemType Junction -Path $trackedDirectory -Target $target)
  $sourceBefore = Get-CleanupIdentity $trackedDirectory
  $tracked = Invoke-TestRootLink $layout $fixture.Worktree "node_modules"
  Assert-TestTrue $tracked.Message.Contains("root_link_tracked_descendant") "tracked descendant is classified before unlink"
  Assert-TestTrue (Test-CleanupIdentityEqual $sourceBefore (Get-CleanupIdentity $trackedDirectory)) "tracked-descendant refusal preserves link identity"
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "tracked-descendant refusal preserves target"
  Remove-TestGeneratedRoot $trackedDirectory
  [void] (Invoke-TestGit @("-C", $fixture.Worktree, "reset", "--hard"))
  Remove-TestWorktreeOrdinary $fixture

  $nonrepo = Join-Path $layout.PoolRoot "project\repo\nonrepo\worktree"
  [void] [IO.Directory]::CreateDirectory($nonrepo)
  $nonrepoTarget = Join-Path $case "nonrepo-target"
  [void] [IO.Directory]::CreateDirectory($nonrepoTarget)
  $nonrepoLink = Join-Path $nonrepo "node_modules"
  [void] (New-Item -ItemType Junction -Path $nonrepoLink -Target $nonrepoTarget)
  $nonrepoBefore = Get-CleanupIdentity $nonrepoLink
  $unavailable = Invoke-TestRootLink $layout $nonrepo "node_modules"
  Assert-TestTrue $unavailable.Message.Contains("root_link_index_unavailable") "non-repository root has the index-unavailable refusal"
  Assert-TestTrue (Test-CleanupIdentityEqual $nonrepoBefore (Get-CleanupIdentity $nonrepoLink)) "index-unavailable refusal preserves source"
  Remove-TestGeneratedRoot $nonrepoLink
  [IO.Directory]::Delete($nonrepo, $true)
}

Invoke-CleanupTestCase "RootLink native failure mapping leaves link and target intact" {
  $case = Join-Path $script:FixtureRoot "root-link-native-faults"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $target = Join-Path $case "fault-target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "sentinel.txt"), "native-fault", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target
  $source = Join-Path $fixture.Worktree "node_modules"
  [void] (New-Item -ItemType Junction -Path $source -Target $target)
  $sourceBefore = Get-CleanupIdentity $source

  foreach ($code in @(5, 32)) {
    $hook = { param($path) return $code }.GetNewClosure()
    $result = Invoke-TestRootLink $layout $fixture.Worktree "node_modules" -DeleteTestHook $hook
    Assert-TestEqual $result.Outcome "refused" "Win32 $code is a no-mutation refusal"
    Assert-TestEqual $result.ExitCode 20 "Win32 $code maps to exit 20"
    Assert-TestTrue $result.Message.Contains("root_link_unlink_blocked") "Win32 $code uses blocked reason"
    Assert-TestTrue (Test-CleanupIdentityEqual $sourceBefore (Get-CleanupIdentity $source)) "Win32 $code preserves link identity"
  }
  $other = Invoke-TestRootLink $layout $fixture.Worktree "node_modules" -DeleteTestHook { param($path) return 145 }
  Assert-TestEqual $other.Outcome "error" "another native code is an error"
  Assert-TestEqual $other.ExitCode 40 "another native code maps to exit 40"
  Assert-TestTrue $other.Message.Contains("root_link_unlink_failed") "another native code uses failure reason"
  $thrown = Invoke-TestRootLink $layout $fixture.Worktree "node_modules" -DeleteTestHook { param($path) throw "synthetic native throw" }
  Assert-TestEqual $thrown.Outcome "error" "native throw is an error"
  Assert-TestEqual $thrown.ExitCode 40 "native throw maps to exit 40"
  Assert-TestTrue (Test-CleanupIdentityEqual $sourceBefore (Get-CleanupIdentity $source)) "all native fault seams preserve link identity"
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "all native fault seams preserve target"
  Remove-TestGeneratedRoot $source
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "RootLink successful unlink with unproved absence settles review" {
  $case = Join-Path $script:FixtureRoot "root-link-absence-unproved"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $target = Join-Path $case "absence-target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "sentinel.txt"), "absence", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target
  $source = Join-Path $fixture.Worktree "node_modules"
  [void] (New-Item -ItemType Junction -Path $source -Target $target)
  $result = Invoke-TestRootLink $layout $fixture.Worktree "node_modules" -AbsenceObservationTestHook { param($path) throw "synthetic absence failure" }
  Assert-TestEqual $result.Outcome "review" "successful unlink without an absence proof is review"
  Assert-TestEqual $result.ExitCode 20 "absence-unproved review exits 20"
  Assert-TestTrue $result.Message.Contains("root_link_absence_unproved") "absence-unproved result names its reason"
  Assert-TestTrue (-not (Test-CleanupPathExists $source)) "native unlink succeeded before the observation seam failed"
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "absence-observation failure preserves target"
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "RootLink shared lock returns busy before lexical worktree or entry proofs" {
  $case = Join-Path $script:FixtureRoot "root-link-lock"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $target = Join-Path $case "lock-target"
  [void] [IO.Directory]::CreateDirectory($target)
  $source = Join-Path $fixture.Worktree "node_modules"
  [void] (New-Item -ItemType Junction -Path $source -Target $target)
  $sourceBefore = Get-CleanupIdentity $source
  Initialize-CleanupLayout $layout
  $held = [IO.FileStream]::new($layout.LockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
  try {
    $invalidInputs = Invoke-TestRootLink $layout "C:\outside-and-absent" "a\b"
    Assert-TestEqual $invalidInputs.Outcome "busy" "held shared lock wins before invalid name or outside worktree proof"
    Assert-TestEqual $invalidInputs.ExitCode 30 "busy invalid-input probe exits 30"
    Assert-TestTrue ($null -eq $invalidInputs.RequestId) "busy invalid-input probe has null request ID"

    $validInputs = Invoke-TestRootLink $layout $fixture.Worktree "node_modules"
    Assert-TestEqual $validInputs.Outcome "busy" "held shared lock blocks a valid source"
    Assert-TestEqual $validInputs.ExitCode 30 "busy valid-source probe exits 30"
    Assert-TestTrue ($null -eq $validInputs.RequestId) "busy valid-source probe has null request ID"
    Assert-TestTrue (Test-CleanupIdentityEqual $sourceBefore (Get-CleanupIdentity $source)) "busy result preserves source identity"
  } finally {
    $held.Dispose()
  }
  $unlinkText = [IO.File]::ReadAllText($script:UnlinkProgramPath)
  Assert-TestTrue $unlinkText.Contains('$lock = Open-CleanupLock $Layout') "sibling acquires the cleaner's exact layout lock"
  Assert-TestTrue (-not $unlinkText.Contains("root-link.lock", [StringComparison]::OrdinalIgnoreCase)) "sibling defines no second lock file"
  Remove-TestGeneratedRoot $source
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "RootLink AST proves target non-observation and exact public parameters" -Platform @("Windows", "Linux") {
  $tokens = $null
  $errors = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile($script:UnlinkProgramPath, [ref] $tokens, [ref] $errors)
  Assert-TestEqual $errors.Count 0 "sibling parses"
  $publicNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath } | Sort-Object)
  Assert-TestEqual ($publicNames -join ",") "LinkName,WorktreePath" "sibling public CLI has exactly two parameters"

  $forbiddenCalls = @(
    "GetReparseData", "Resolve-CleanupReparseTarget", "OpenFollowingReparse",
    "GetFinalPhysicalPathFollowingReparse", "Get-CleanupPhysicalPath", "GetFinalPathFollowingLinks"
  )
  foreach ($command in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true))) {
    $name = $command.GetCommandName()
    if ($null -ne $name) {
      Assert-TestTrue ($name -notin $forbiddenCalls) "sibling command AST excludes target-reading call $name"
    }
    Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($command.Extent.Text, '(?i)Get-CleanupPhysicalPath\s+.*-FollowReparse')) "sibling contains no following physical-path call"
  }
  foreach ($member in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.MemberExpressionAst] -or $node -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true))) {
    $memberName = if ($null -eq $member.Member) { "" } else { [string] $member.Member.Value }
    Assert-TestTrue ($memberName -notin $forbiddenCalls) "sibling member AST excludes target-reading member $memberName"
    Assert-TestTrue ($memberName -notmatch '^(?i:Target|RelativeTarget|SubstituteName|PrintName|TargetClass|ReparseTarget)$') "sibling has no target-bearing field named $memberName"
  }
  $unlinkText = [IO.File]::ReadAllText($script:UnlinkProgramPath)
  Assert-TestTrue (-not $unlinkText.Contains("FSCTL_GET_REPARSE_POINT", [StringComparison]::Ordinal)) "sibling owns no reparse-data control code"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($unlinkText, '(?i)\b(ReparseTarget|RelativeTarget|SubstituteName|PrintName|TargetClass)\b')) "sibling owns no target-bearing data field"
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($unlinkText, '(?i)New-CleanupQueueRecord|Write-CleanupNewPending|Update-CleanupQueueRecordBlock|Update-CleanupPending')) "sibling owns no queue or retry call"
}

Invoke-CleanupTestCase "RootLink shared static audit also proves dual-file command closure" -Platform @("Windows", "Linux") {
  $asts = [Collections.Generic.List[object]]::new()
  foreach ($path in @($script:ProgramPath, $script:UnlinkProgramPath)) {
    $tokens = $null
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref] $tokens, [ref] $errors)
    Assert-TestEqual $errors.Count 0 "dual-file static audit parses $path"
    $asts.Add($ast)
  }
  $defined = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($ast in $asts) {
    foreach ($functionAst in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true))) {
      [void] $defined.Add($functionAst.Name)
    }
  }
  $invoked = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($ast in $asts) {
    foreach ($commandAst in @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true))) {
      $name = $commandAst.GetCommandName()
      if ($null -ne $name -and $name -match '^[A-Za-z]+-(?:Cleanup|RootLink)') { [void] $invoked.Add($name) }
    }
  }
  $undefined = @($invoked | Where-Object { -not $defined.Contains($_) } | Sort-Object)
  Assert-TestEqual $undefined.Count 0 ("every invoked cleanup/root-link command has a definition: " + ($undefined -join ","))
}

Invoke-CleanupTestCase "CleanerSettlement lock disposal throw preserves removed and queued outcomes" {
  $case = Join-Path $script:FixtureRoot "cleaner-dispose-settlement"
  [void] [IO.Directory]::CreateDirectory($case)
  $faultProgram = Join-Path $case "cleanup-dispose-fault.ps1"
  $faultText = [IO.File]::ReadAllText($script:ProgramPath)
  $disposeNeedle = '$lock.Stream.Dispose()'
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($faultText, [Text.RegularExpressions.Regex]::Escape($disposeNeedle)).Count) 1 "cleaner has one terminal lock-disposal call"
  $faultText = $faultText.Replace($disposeNeedle, 'throw "synthetic lock-disposal failure"')
  [IO.File]::WriteAllText($faultProgram, $faultText, [Text.UTF8Encoding]::new($false))
  $runner = Join-Path $case "invoke-cleaner-dispose-fault.ps1"
  $runnerText = @'
#requires -Version 7.4
param([string] $Program, [string] $Pool, [string] $Queue, [string] $Lock, [string] $Worktree, [string] $Head, [string] $Root, [string] $Git)
$ErrorActionPreference = "Stop"
. $Program
$layout = New-CleanupInternalLayout $Pool $Queue $Lock $Git
$result = Invoke-CleanupInternal -Layout $layout -WorktreePath $Worktree -ExpectedHead $Head -GeneratedRoot @($Root)
[Console]::Out.WriteLine(($result | ConvertTo-Json -Compress -Depth 5))
exit $result.ExitCode
'@
  [IO.File]::WriteAllText($runner, $runnerText, [Text.UTF8Encoding]::new($false))

  $removedCase = Join-Path $case "removed"
  $removedLayout = New-TestLayout $removedCase
  $removedFixture = New-TestRepository $removedCase $removedLayout
  $removedBuild = Join-Path $removedFixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($removedBuild)
  [IO.File]::WriteAllText((Join-Path $removedBuild "generated.bin"), "removed", [Text.UTF8Encoding]::new($false))
  $removed = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $runner,
    "-Program", $faultProgram, "-Pool", $removedLayout.PoolRoot, "-Queue", $removedLayout.QueueRoot,
    "-Lock", $removedLayout.LockPath, "-Worktree", $removedFixture.Worktree, "-Head", $removedFixture.Head, "-Root", "build", "-Git", $script:GitPath
  ) $script:ScratchBase
  Assert-TestEqual $removed.ExitCode 0 "cleaner disposal throw does not downgrade removed exit"
  $removedResult = $removed.Stdout.Trim() | ConvertFrom-Json
  Assert-TestEqual $removedResult.Outcome "removed" "cleaner disposal throw preserves removed outcome"
  Assert-TestTrue ($null -eq $removedResult.RequestId) "cleaner disposal throw preserves removed null request ID"

  $queuedCase = Join-Path $case "queued"
  $queuedLayout = New-TestLayout $queuedCase
  $queuedFixture = New-TestRepository $queuedCase $queuedLayout
  $queuedBuild = Join-Path $queuedFixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($queuedBuild)
  $heldPath = Join-Path $queuedBuild "held.bin"
  [IO.File]::WriteAllText($heldPath, "queued", [Text.UTF8Encoding]::new($false))
  $ready = Join-Path $queuedCase "holder.ready"
  $holder = $null
  try {
    $holder = Start-TestHolder $heldPath $ready
    $queued = Invoke-TestProcess $script:PwshPath @(
      "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $runner,
      "-Program", $faultProgram, "-Pool", $queuedLayout.PoolRoot, "-Queue", $queuedLayout.QueueRoot,
      "-Lock", $queuedLayout.LockPath, "-Worktree", $queuedFixture.Worktree, "-Head", $queuedFixture.Head, "-Root", "build", "-Git", $script:GitPath
    ) $script:ScratchBase
    Assert-TestEqual $queued.ExitCode 10 "cleaner disposal throw does not downgrade queued exit"
    $queuedResult = $queued.Stdout.Trim() | ConvertFrom-Json
    Assert-TestEqual $queuedResult.Outcome "queued" "cleaner disposal throw preserves queued outcome"
    $requestId = [Guid]::Empty
    Assert-TestTrue ([Guid]::TryParseExact([string] $queuedResult.RequestId, "D", [ref] $requestId)) "cleaner disposal throw preserves queued request ID"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $queuedLayout.PendingRoot ($queuedResult.RequestId + ".json")))) "queued request remains durably pending"
  } finally {
    Stop-TestHolder $holder
  }
  $drain = Invoke-CleanupInternal -Layout $queuedLayout -Drain
  Assert-TestEqual $drain.ExitCode 0 "production drain settles disposal-fault queued fixture"
  Assert-TestTrue (-not [IO.Directory]::Exists($queuedFixture.Worktree)) "drain removes queued fixture"
}

Invoke-CleanupTestCase "CleanerSettlement result-write throw preserves established process exit" {
  $case = Join-Path $script:FixtureRoot "cleaner-writer-settlement"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory($build)
  [IO.File]::WriteAllText((Join-Path $build "generated.bin"), "writer", [Text.UTF8Encoding]::new($false))
  $before = Get-TestRepositorySnapshot $fixture
  $publicProgram = New-TestPublicProgramCopy $case $layout
  $text = [IO.File]::ReadAllText($publicProgram)
  $writerNeedle = 'try { Write-CleanupResult $result } catch { }'
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($text, [Text.RegularExpressions.Regex]::Escape($writerNeedle)).Count) 1 "cleaner public copy has one guarded result writer"
  $text = $text.Replace($writerNeedle, 'try { throw "synthetic result-write failure" } catch { }')
  [IO.File]::WriteAllText($publicProgram, $text, [Text.UTF8Encoding]::new($false))
  $process = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $publicProgram,
    "-WorktreePath", $fixture.Worktree, "-ExpectedHead", $fixture.Head, "-GeneratedRoot", "build"
  ) $script:ScratchBase
  Assert-TestEqual $process.ExitCode 0 "guarded cleaner writer failure preserves removed exit"
  Assert-TestEqual $process.Stdout "" "injected writer failure emits no invented stdout settlement"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "writer failure occurs after physical and Git removal"
  $after = Get-TestRepositorySnapshot $fixture
  Assert-TestEqual $after.Refs $before.Refs "writer failure preserves refs"
  Assert-TestEqual $after.History $before.History "writer failure preserves history"
  Assert-TestTrue (-not $after.Registrations.Contains($fixture.Worktree, [StringComparison]::OrdinalIgnoreCase)) "writer failure preserves removed registration state"
}

Invoke-CleanupTestCase "RootLink sibling lock-disposal settlement preserves established success" {
  $case = Join-Path $script:FixtureRoot "root-link-dispose-settlement"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $target = Join-Path $case "dispose-target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "sentinel.txt"), "dispose", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target
  $source = Join-Path $fixture.Worktree "node_modules"
  [void] (New-Item -ItemType Junction -Path $source -Target $target)
  $observed = [pscustomobject]@{ Assigned = $false; Outcome = $null; ExitCode = -1 }
  $disposeHook = {
    param($stream, $established)
    $observed.Assigned = $null -ne $established
    $observed.Outcome = [string] $established.Outcome
    $observed.ExitCode = [int] $established.ExitCode
    $stream.Dispose()
    throw "synthetic sibling disposal failure"
  }.GetNewClosure()
  $result = Invoke-TestRootLink $layout $fixture.Worktree "node_modules" -LockDisposeTestHook $disposeHook
  Assert-TestTrue $observed.Assigned "result is assigned before sibling lock disposal"
  Assert-TestEqual $observed.Outcome "removed" "disposal seam observes the established removed outcome"
  Assert-TestEqual $observed.ExitCode 0 "disposal seam observes the established zero exit"
  Assert-TestEqual $result.Outcome "removed" "sibling disposal throw cannot replace outcome"
  Assert-TestEqual $result.ExitCode 0 "sibling disposal throw cannot replace exit"
  Assert-TestTrue $result.Message.Contains("unlinked and proved absent") "sibling disposal throw preserves established message"
  $reopened = Open-CleanupLock $layout
  Assert-TestTrue $reopened.Acquired "test seam disposed the shared lock before throwing"
  $reopened.Stream.Dispose()
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "sibling disposal failure preserves target"
  Remove-TestWorktreeOrdinary $fixture
}

Invoke-CleanupTestCase "RootLink sibling writer and upstream settlement guards keep enumerated exits" {
  $case = Join-Path $script:FixtureRoot "root-link-terminal-guards"
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout
  $target = Join-Path $case "terminal-target"
  [void] [IO.Directory]::CreateDirectory($target)
  [IO.File]::WriteAllText((Join-Path $target "sentinel.txt"), "terminal", [Text.UTF8Encoding]::new($false))
  $targetBefore = Get-TestRootLinkTargetEvidence $target

  $writerSource = Join-Path $fixture.Worktree "writer-link"
  [void] (New-Item -ItemType Junction -Path $writerSource -Target $target)
  $writerRunner = Join-Path $case "invoke-unlink-writer-fault.ps1"
  $writerRunnerText = @'
#requires -Version 7.4
param([string] $Program, [string] $Pool, [string] $Queue, [string] $Lock, [string] $Worktree, [string] $Name, [string] $Git)
$ErrorActionPreference = "Stop"
. $Program -WorktreePath "C:\fixture\dot-source-only" -LinkName "dot-source-only"
$layout = New-CleanupInternalLayout $Pool $Queue $Lock $Git
$result = Invoke-RootLinkInternal -Layout $layout -WorktreePath $Worktree -LinkName $Name -ResultWriteTestHook { param($established) throw "synthetic sibling writer failure" }
[Console]::Out.WriteLine(($result | ConvertTo-Json -Compress -Depth 4))
exit $result.ExitCode
'@
  [IO.File]::WriteAllText($writerRunner, $writerRunnerText, [Text.UTF8Encoding]::new($false))
  $writerProcess = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $writerRunner,
    "-Program", $script:UnlinkProgramPath, "-Pool", $layout.PoolRoot, "-Queue", $layout.QueueRoot,
    "-Lock", $layout.LockPath, "-Worktree", $fixture.Worktree, "-Name", "writer-link", "-Git", $script:GitPath
  ) $script:ScratchBase
  Assert-TestEqual $writerProcess.ExitCode 0 "sibling writer throw preserves established process exit"
  $writerResult = $writerProcess.Stdout.Trim() | ConvertFrom-Json
  Assert-TestEqual $writerResult.Outcome "removed" "sibling writer throw preserves established outcome"
  Assert-TestTrue (-not (Test-CleanupPathExists $writerSource)) "writer seam runs after successful unlink"

  $absenceSource = Join-Path $fixture.Worktree "absence-link"
  [void] (New-Item -ItemType Junction -Path $absenceSource -Target $target)
  $absenceResult = Invoke-TestRootLink $layout $fixture.Worktree "absence-link" -AbsenceObservationTestHook { param($path) throw "synthetic no-follow observation failure" }
  Assert-TestEqual $absenceResult.Outcome "review" "absence-observation throw is contained as review"
  Assert-TestEqual $absenceResult.ExitCode 20 "absence-observation throw remains in the exit enumeration"
  Assert-TestTrue $absenceResult.Message.Contains("root_link_absence_unproved") "absence-observation throw keeps the required reason"
  Assert-TestTrue (-not (Test-CleanupPathExists $absenceSource)) "absence-observation seam runs after native success"

  $constructionSource = Join-Path $fixture.Worktree "construction-link"
  [void] (New-Item -ItemType Junction -Path $constructionSource -Target $target)
  $constructionProgram = New-TestPublicUnlinkProgramCopy $case $layout
  $constructionText = [IO.File]::ReadAllText($constructionProgram)
  $constructionNeedle = 'return New-CleanupResult $Outcome $Worktree $null $Message $ExitCode $null'
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($constructionText, [Text.RegularExpressions.Regex]::Escape($constructionNeedle)).Count) 1 "sibling copy has one result-construction call"
  $constructionText = $constructionText.Replace($constructionNeedle, 'throw "synthetic result-construction failure"')
  [IO.File]::WriteAllText($constructionProgram, $constructionText, [Text.UTF8Encoding]::new($false))
  $constructionProcess = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $constructionProgram,
    "-WorktreePath", $fixture.Worktree, "-LinkName", "construction-link"
  ) $script:ScratchBase
  Assert-TestEqual $constructionProcess.ExitCode 40 "result-construction throw settles to enumerated error exit"
  $constructionLines = @($constructionProcess.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $constructionLines.Count 1 "result-construction fallback emits one terminal result"
  $constructionResult = $constructionLines[0] | ConvertFrom-Json
  Assert-TestEqual $constructionResult.outcome "error" "result-construction throw settles to error"
  Assert-TestTrue $constructionResult.message.Contains("could not construct its terminal result") "result-construction fallback accurately names the failure"
  Assert-TestTrue (-not (Test-CleanupPathExists $constructionSource)) "result construction is downstream of successful unlink"

  # A layout the public entry must refuse: the copy's pool-root file names a relative root.
  $totalityRoot = Join-Path $case "public-totality"
  $badLayoutFile = New-TestPoolRootFile (Join-Path $totalityRoot "bad-config") "relative-pool"
  $totalityProgram = New-TestPublicUnlinkProgramCopy $totalityRoot $layout -PoolRootFile $badLayoutFile
  $totality = Invoke-TestProcess $script:PwshPath @(
    "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $totalityProgram,
    "-WorktreePath", $fixture.Worktree, "-LinkName", "absent-totality-probe"
  ) $script:ScratchBase
  Assert-TestEqual $totality.ExitCode 20 "public layout refusal exits through an established result"
  $totalityLines = @($totality.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $totalityLines.Count 1 "public layout refusal emits one result and never terminates unhandled"
  Assert-TestEqual (($totalityLines[0] | ConvertFrom-Json).outcome) "refused" "public layout refusal retains refusal semantics"
  Assert-TestTrue ([string] ($totalityLines[0] | ConvertFrom-Json).message).StartsWith("pool_root_not_absolute: ", [StringComparison]::Ordinal) "the layout refusal is the pool-root check"

  $unlinkText = [IO.File]::ReadAllText($script:UnlinkProgramPath)
  $assignmentIndex = $unlinkText.IndexOf('$result = Invoke-RootLinkDeleteAndSettle', [StringComparison]::Ordinal)
  $disposeIndex = $unlinkText.IndexOf('$lock.Stream.Dispose()', [StringComparison]::Ordinal)
  $writeIndex = $unlinkText.IndexOf('Write-CleanupResult $result', [StringComparison]::Ordinal)
  Assert-TestTrue ($assignmentIndex -ge 0 -and $disposeIndex -gt $assignmentIndex -and $writeIndex -gt $disposeIndex) "result assignment precedes sibling disposal and writer calls"
  $disposeGuard = [Text.RegularExpressions.Regex]::Match($unlinkText, '(?s)try\s*\{\s*if \(\$null -eq \$LockDisposeTestHook\).*?\}\s*catch\s*\{.*?\}').Value
  $writerGuard = [Text.RegularExpressions.Regex]::Match($unlinkText, '(?s)try\s*\{\s*if \(\$null -eq \$ResultWriteTestHook\).*?\}\s*catch\s*\{.*?\}').Value
  Assert-TestTrue ($disposeGuard.Length -gt 0 -and -not $disposeGuard.Contains("New-RootLinkResult")) "lock-disposal guard cannot fall back to another outcome"
  Assert-TestTrue ($writerGuard.Length -gt 0 -and -not $writerGuard.Contains("New-RootLinkResult")) "result-write guard cannot fall back to another outcome"
  Assert-TestRootLinkTargetEvidenceEqual $targetBefore $target "all sibling terminal failure seams preserve target"
  Remove-TestWorktreeOrdinary $fixture
}

# ---------------------------------------------------------------------------
# Linux cases L00-L12. Run as root on ext4 (bind mounts, chattr). Each safety
# assertion pairs a positive case with a confusable negative case that requires
# the opposite result.
# ---------------------------------------------------------------------------

$script:LinuxCasefoldCapability = "not-run"
$script:LinuxDrvfsProbe = "not-run"

function Invoke-TestLinuxTool {
  param(
    [Parameter(Mandatory)] [string] $FileName,
    [Parameter(Mandatory)] [string[]] $Arguments,
    [int[]] $AllowedExitCodes = @(0)
  )

  $result = Invoke-TestProcess $FileName $Arguments $script:ScratchBase
  if ($result.ExitCode -notin $AllowedExitCodes) {
    throw "$FileName failed ($($result.ExitCode)): $($result.Stderr.Trim())"
  }
  return $result
}

function Assert-TestLinuxRoot {
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/id" @("-u")).Stdout.Trim() "0" "Linux case runs as root (bind mounts and chattr)"
}

function New-TestLinuxCase {
  param(
    [Parameter(Mandatory)] [string] $Name,
    [string[]] $IgnoreLines = @("build/", "node_modules/")
  )

  $case = Join-Path $script:FixtureRoot $Name
  $layout = New-TestLayout $case
  $fixture = New-TestRepository $case $layout -IgnoreLines $IgnoreLines
  $build = Join-Path $fixture.Worktree "build"
  [void] [IO.Directory]::CreateDirectory((Join-Path $build "sub/deep"))
  [IO.File]::WriteAllText((Join-Path $build "sub/deep/f.txt"), "generated", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $build "a.txt"), "a", [Text.UTF8Encoding]::new($false))
  return [pscustomobject]@{ Case = $case; Layout = $layout; Fixture = $fixture; Build = $build }
}

function New-TestLinuxSentinelDirectory {
  param([Parameter(Mandatory)] [string] $Path)

  [void] [IO.Directory]::CreateDirectory((Join-Path $Path "inner"))
  [IO.File]::WriteAllText((Join-Path $Path "sentinel.txt"), "keep me", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $Path "inner/second.txt"), "keep me too", [Text.UTF8Encoding]::new($false))
  return $Path
}

function Invoke-TestLinuxCleanup {
  param(
    [Parameter(Mandatory)] [psobject] $Case,
    [string[]] $Roots = @("build"),
    [AllowNull()] [scriptblock] $BeforeDelete,
    [AllowNull()] [scriptblock] $BeforeGit,
    [AllowNull()] [string] $WorktreePath
  )

  $invoke = @{
    Layout = $Case.Layout
    WorktreePath = if ([string]::IsNullOrEmpty($WorktreePath)) { $Case.Fixture.Worktree } else { $WorktreePath }
    ExpectedHead = $Case.Fixture.Head
    GeneratedRoot = $Roots
  }
  if ($null -ne $BeforeDelete) { $invoke.BeforeDeleteTestHook = $BeforeDelete }
  if ($null -ne $BeforeGit) { $invoke.BeforeGitTestHook = $BeforeGit }
  return Invoke-CleanupInternal @invoke
}

function Get-TestLinuxRefusalReason {
  param(
    [Parameter(Mandatory)] [psobject] $Case,
    [string[]] $Roots = @("build")
  )

  Initialize-CleanupLayout $Case.Layout
  try {
    $validated = Get-CleanupValidatedSubmission $Case.Layout $Case.Fixture.Worktree $Case.Fixture.Head $Roots
    [void] (New-CleanupDeletionPlan $validated.State $validated.Roots)
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return [string] $_.Exception.ReasonCode
  }
  return "none"
}

function Get-TestQueueCounts {
  param([Parameter(Mandatory)] [psobject] $Layout)

  $values = foreach ($directory in @($Layout.PendingRoot, $Layout.CompletedRoot, $Layout.ReviewRoot)) {
    if ([IO.Directory]::Exists($directory)) { @([IO.Directory]::EnumerateFileSystemEntries($directory)).Count } else { 0 }
  }
  return "pending={0};completed={1};review={2}" -f @($values)
}

function Get-TestSingleJsonLine {
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Stdout,
    [Parameter(Mandatory)] [string] $Message
  )

  $lines = @($Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $lines.Count 1 "$Message writes exactly one stdout object"
  return $lines[0] | ConvertFrom-Json
}

function Invoke-TestLinuxMount {
  param([Parameter(Mandatory)] [string] $Source, [Parameter(Mandatory)] [string] $Target)
  [void] (Invoke-TestLinuxTool "/usr/bin/mount" @("--bind", $Source, $Target))
}

function Invoke-TestLinuxUnmount {
  param([Parameter(Mandatory)] [string] $Target)
  [void] (Invoke-TestLinuxTool "/usr/bin/umount" @($Target))
}

function Remove-TestLinuxLink {
  param([Parameter(Mandatory)] [string] $Path)

  $code = [Acf.WorktreeCleanup.Native]::DeleteExact($Path, $false)
  if ($code -ne 0) { throw "Unable to remove fixture link '$Path' ($(Format-CleanupNativeCode $code))." }
}

function Start-TestLinuxSleeper {
  param(
    [Parameter(Mandatory)] [string] $Executable,
    [Parameter(Mandatory)] [string] $WorkingDirectory
  )

  $start = [Diagnostics.ProcessStartInfo]::new()
  $start.FileName = $Executable
  $start.ArgumentList.Add("300")
  $start.WorkingDirectory = $WorkingDirectory
  $start.UseShellExecute = $false
  $process = [Diagnostics.Process]::Start($start)
  Start-Sleep -Milliseconds 300
  if ($process.HasExited) { throw "Sleeper fixture exited early: $Executable" }
  return $process
}

function Stop-TestLinuxSleeper {
  param([AllowNull()] [Diagnostics.Process] $Process)

  if ($null -eq $Process) { return }
  if (-not $Process.HasExited) { $Process.Kill(); [void] $Process.WaitForExit(10000) }
  $Process.Dispose()
}

Invoke-CleanupTestCase "L00 Linux native layer static boundary" -Platform @("Windows", "Linux") {
  $programText = [IO.File]::ReadAllText($script:ProgramPath)
  $unlinkText = [IO.File]::ReadAllText($script:UnlinkProgramPath)
  $linuxSource = [Text.RegularExpressions.Regex]::Match($programText, '(?s)\$cleanupLinuxSource = @''.*?\r?\n''@').Value
  Assert-TestTrue ($linuxSource.Length -gt 0) "the Linux native source is single-homed in the program"
  Assert-TestTrue ($linuxSource.Contains('openat(fd, parts[index], O_PATH | O_NOFOLLOW | O_CLOEXEC, 0)')) "every Linux ancestor opens with O_NOFOLLOW"
  Assert-TestTrue ($linuxSource.Contains('if (type == S_IFLNK) throw Fail(ELOOP, false')) "a symbolic-link ancestor is an error, never absence"
  Assert-TestTrue ($linuxSource.Contains('unlinkat(parent, name, directory ? AT_REMOVEDIR : 0)')) "Linux deletion is one unlinkat on a no-follow parent"
  Assert-TestTrue ($linuxSource.Contains('flock(fd, LOCK_EX | LOCK_NB)')) "the Linux lock is flock(2)"
  Assert-TestTrue ($linuxSource.Contains('getpwuid_r(user,')) "the Linux pool home comes from the passwd database"
  Assert-TestTrue ($linuxSource.Contains('return LinuxErrorBase + errno;')) "non-absence errno values are offset away from Win32 codes"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($linuxSource, 'openat\(AT_FDCWD, path, O_PATH \| O_CLOEXEC, 0\)').Count) 1 "exactly one Linux call resolves a path with link following"
  Assert-TestTrue ($linuxSource.Contains('private static int OpenFollowing(string path)')) "that one following open is a private helper"
  Assert-TestEqual ([Text.RegularExpressions.Regex]::Matches($linuxSource, 'int fd = OpenFollowing\(path\);').Count) 2 "used by exactly two accessors"
  Assert-TestTrue ($linuxSource.Contains('public static string GetFinalPhysicalPathFollowingReparse(string path)')) "the physical-path accessor"
  Assert-TestTrue ($linuxSource.Contains('public static string GetFinalPathFollowingLinks(string path)')) "and set-pool-root's final-path resolution of Git"
  foreach ($forbidden in @('FileShare', 'GetEnvironmentVariable', '"HOME"', 'readlink(', 'realpath', 'AT_SYMLINK_FOLLOW')) {
    Assert-TestTrue (-not $linuxSource.Contains($forbidden)) "Linux native source excludes $forbidden"
  }
  Assert-TestTrue (-not [Text.RegularExpressions.Regex]::IsMatch($programText, '\$env:')) "the program reads no environment variable"
  $blockClass = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupDeleteBlockClass\s*\{.*?\r?\n\}').Value
  Assert-TestTrue ($blockClass.IndexOf('if (-not $script:CleanupIsWindows) { return $null }', [StringComparison]::Ordinal) -ge 0 -and
    $blockClass.IndexOf('if (-not $script:CleanupIsWindows) { return $null }', [StringComparison]::Ordinal) -lt $blockClass.IndexOf('$ErrorCode -eq 32', [StringComparison]::Ordinal)) "the Linux no-block return precedes every Win32 block class"
  foreach ($writer in @("function New-CleanupQueueRecord", "function Update-CleanupQueueRecordBlock")) {
    $body = [Text.RegularExpressions.Regex]::Match($programText, '(?s)' + [Text.RegularExpressions.Regex]::Escape($writer) + '\s*\{.*?\r?\n\}').Value
    Assert-TestTrue ($body.Contains('if (-not $script:CleanupIsWindows) {')) "$writer refuses on Linux before constructing retry authority"
  }
  Assert-TestTrue ($programText.Contains('if ($Drain -and -not $script:CleanupIsWindows) {')) "drain refuses on Linux before layout initialization"
  Assert-TestTrue ($unlinkText.Contains('[Acf.WorktreeCleanup.Native]::DeleteExact($Entry, $true)')) "Windows root-link unlink is the junction directory removal"
  Assert-TestTrue ($unlinkText.Contains('[Acf.WorktreeCleanup.Native]::UnlinkObservedSymlink($Entry,')) "Linux root-link unlink is the observed-link unlink"
  Assert-TestTrue ($linuxSource.Contains('return unlinkat(parent, name, 0) == 0 ? 0 : MapError(LastError(), true);')) "the observed-link unlink is a non-directory unlinkat on the parent it re-checked"
  Assert-TestTrue ($unlinkText.Contains('$checkout = Get-RootLinkRegisteredCheckout $Layout $worktree')) "root-link unlink passes cleanup's exact registered-checkout gate"
  # M2: Linux walks read exact names from the directory descriptor, never .NET enumeration.
  Assert-TestTrue ($linuxSource.Contains('getdents64(fd, buffer, (UIntPtr)buffer.Length)')) "Linux directory names come from getdents64 on a no-follow descriptor"
  $entriesFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Get-CleanupDirectoryEntries\s*\{.*?\r?\n\}').Value
  Assert-TestTrue ($entriesFunction.Contains('[Acf.WorktreeCleanup.Native]::ListDirectory($Directory)')) "the shared walk lister uses the native Linux lister"
  foreach ($walk in @("function Assert-CleanupFilesystemResiduals", "function New-CleanupDeletionPlan", "function Assert-CleanupAdminTree")) {
    $body = [Text.RegularExpressions.Regex]::Match($programText, '(?s)' + [Text.RegularExpressions.Regex]::Escape($walk) + '\s*\{.*?\r?\n\}').Value
    Assert-TestTrue ($body.Contains('Get-CleanupDirectoryEntries') -and -not $body.Contains('EnumerateFileSystemEntries')) "$walk lists through the lossless lister"
  }
  # M4: the passwd buffer is unmanaged memory that outlives the read of pw_dir.
  Assert-TestTrue ($linuxSource.Contains('IntPtr buffer = Marshal.AllocHGlobal(size);')) "the passwd buffer is an unmanaged allocation"
  Assert-TestTrue (-not $linuxSource.Contains('ref LinuxPasswd')) "no marshaled passwd copy points into a movable managed buffer"
  # M5: the Linux direct path neither creates nor reads queue records.
  $directFunction = [Text.RegularExpressions.Regex]::Match($programText, '(?s)function Invoke-CleanupDirectLocked\s*\{.*?\r?\n\}').Value
  Assert-TestTrue ($directFunction.Contains('$binding = if ($script:CleanupIsWindows) {')) "the Linux direct path binds no queue record"
  Assert-TestTrue ($programText.Contains('$runtimeDirectories = if ($script:CleanupIsWindows) {')) "the Linux layout is the lock directory alone"
  # M1: both trees Git removes are validated.
  Assert-TestTrue ($programText.Contains("  Assert-CleanupAdminTree `$state`n") -or $programText.Contains("  Assert-CleanupAdminTree `$state`r`n")) "validated submission includes the linked admin tree"
}

Invoke-CleanupTestCase "L01 Linux direct cleanup removes generated roots and preserves history" -Platform Linux {
  $c = New-TestLinuxCase "l01"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $result = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $result
  Assert-TestEqual (Get-TestQueueCounts $c.Layout) "pending=0;completed=0;review=0" "Linux success writes no queue record"
  Assert-TestTrue ([IO.File]::Exists($c.Layout.LockPath)) "the Linux layout holds the lock file"
  foreach ($directory in @($c.Layout.PendingRoot, $c.Layout.CompletedRoot, $c.Layout.ReviewRoot)) {
    Assert-TestTrue (-not [IO.Directory]::Exists($directory)) "the Linux layout creates no queue directory: $directory"
  }

  $zeroCase = Join-Path $script:FixtureRoot "l01-zero"
  $zeroLayout = New-TestLayout $zeroCase
  $zero = New-TestRepository $zeroCase $zeroLayout
  $zeroBefore = Get-TestRepositorySnapshot $zero
  $zeroResult = Invoke-CleanupInternal -Layout $zeroLayout -WorktreePath $zero.Worktree -ExpectedHead $zero.Head -GeneratedRoot @()
  Assert-TestRemovedAndPreserved $zero $zeroBefore $zeroResult
}

Invoke-CleanupTestCase "L02 Linux symlink escape refuses without mutation; a lexical .. link inside the root is removed" -Platform Linux {
  $c = New-TestLinuxCase "l02"
  $outside = New-TestLinuxSentinelDirectory (Join-Path $c.Case "outside")
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $sub = Join-Path $c.Build "sub"
  $subBefore = Get-TestRootLinkTargetEvidence $sub
  $escape = Join-Path $c.Build "escape"
  [void] [IO.File]::CreateSymbolicLink($escape, $outside)

  $result = Invoke-TestLinuxCleanup $c
  Assert-TestEqual $result.Outcome "refused" "absolute escaping link refuses"
  Assert-TestEqual $result.ExitCode 20 "absolute escaping link exits 20"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "reparse_target_escape" "absolute escaping link has the escape reason"
  Assert-TestTrue (Test-CleanupPathExists $escape) "the escaping link itself is untouched"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "escape target"
  Assert-TestRootLinkTargetEvidenceEqual $subBefore $sub "generated content after escape refusal"
  Assert-TestEqual (Get-TestQueueCounts $c.Layout) "pending=0;completed=0;review=0" "escape refusal writes no queue record"
  Remove-TestLinuxLink $escape

  $sibling = New-TestLinuxSentinelDirectory ($c.Fixture.Worktree + "-2")
  $siblingBefore = Get-TestRootLinkTargetEvidence $sibling
  $prefixEscape = Join-Path $c.Build "prefix-escape"
  [void] [IO.File]::CreateSymbolicLink($prefixEscape, ("../../" + [IO.Path]::GetFileName($sibling)))
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "reparse_target_escape" "a relative link to the worktree's string-prefix sibling refuses as an escape"
  Remove-TestLinuxLink $prefixEscape

  $inside = Join-Path $c.Build "sub/deep/back-to-sub"
  [void] [IO.File]::CreateSymbolicLink($inside, "../../../build/sub")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "a lexical .. link that stays inside its root is accepted"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "outside sentinel after the accepted cleanup"
  Assert-TestRootLinkTargetEvidenceEqual $siblingBefore $sibling "prefix sibling after the accepted cleanup"
}

Invoke-CleanupTestCase "L03 Linux symlink entries are unlinked without deleting through them" -Platform Linux {
  $c = New-TestLinuxCase "l03"
  $tracked = Add-TestTrackedTree $c.Fixture "packages/pkg"
  $modules = Join-Path $c.Fixture.Worktree "node_modules"
  [void] [IO.Directory]::CreateDirectory($modules)
  $workspaceLink = Join-Path $modules "pkg"
  [void] [IO.File]::CreateSymbolicLink($workspaceLink, "../packages/pkg")
  [void] [IO.File]::CreateSymbolicLink((Join-Path $c.Build "to-sub"), "sub")
  [void] [IO.File]::CreateSymbolicLink((Join-Path $c.Build "to-file"), "a.txt")
  $trackedBefore = Get-TestRootLinkTargetEvidence $tracked

  $observed = [pscustomobject]@{ LinkAbsent = $null; TargetEqual = $null; Classes = $null }
  $beforeDelete = {
    param($state, $plan)
    $observed.Classes = (@($plan.Entries | Where-Object Reparse | ForEach-Object { [string] $_.ReparseTargetClass }) | Sort-Object) -join ","
  }.GetNewClosure()
  $beforeGit = {
    param($state, $roots)
    $observed.LinkAbsent = -not (Test-CleanupPathExists $workspaceLink)
    try {
      Assert-TestRootLinkTargetEvidenceEqual $trackedBefore $tracked "tracked target after link deletion"
      $observed.TargetEqual = $true
    } catch {
      $observed.TargetEqual = $false
    }
  }.GetNewClosure()
  $result = Invoke-TestLinuxCleanup $c @("build", "node_modules") -BeforeDelete $beforeDelete -BeforeGit $beforeGit
  Assert-TestEqual $result.Outcome "removed" "worktree with internal links is removed"
  Assert-TestEqual $observed.Classes "generated_root_target,generated_root_target,tracked_tree_target" "links are classified before deletion"
  Assert-TestTrue $observed.LinkAbsent "the workspace link entry is gone before Git"
  Assert-TestTrue $observed.TargetEqual "the tracked target's identity, entries and sentinel hashes are unchanged before Git"

  $control = New-TestLinuxSentinelDirectory (Join-Path $c.Case "control-target")
  $controlBefore = Get-TestRootLinkTargetEvidence $control
  $controlLink = Join-Path $c.Case "control-link"
  [void] [IO.File]::CreateSymbolicLink($controlLink, $control)
  [IO.File]::Delete((Join-Path $controlLink "sentinel.txt"))
  $detected = $false
  try { Assert-TestRootLinkTargetEvidenceEqual $controlBefore $control "control" } catch { $detected = $true }
  Assert-TestTrue $detected "the same evidence check detects a deletion made through a link"
}

Invoke-CleanupTestCase "L04 Linux mount points inside the worktree refuse although st_dev matches" -Platform Linux {
  Assert-TestLinuxRoot
  $c = New-TestLinuxCase "l04"
  $tracked = Add-TestTrackedTree $c.Fixture "packages/pkg"
  $outside = New-TestLinuxSentinelDirectory (Join-Path $c.Case "outside")
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $mountPoint = Join-Path $c.Build "mnt"
  [void] [IO.Directory]::CreateDirectory($mountPoint)
  $sub = Join-Path $c.Build "sub"
  $subBefore = Get-TestRootLinkTargetEvidence $sub

  [void] (Invoke-TestLinuxTool "/usr/bin/mount" @("--bind", $outside, $mountPoint))
  try {
    $mountIdentity = Get-CleanupIdentity $mountPoint
    Assert-TestEqual $mountIdentity.VolumeSerial (Get-CleanupIdentity $c.Fixture.Worktree).VolumeSerial "the bind mount keeps the worktree's st_dev, so a device comparison cannot see it"
    Assert-TestEqual $mountIdentity.FileId (Get-CleanupIdentity $outside).FileId "the mount point shows the source directory's own inode"
    $result = Invoke-TestLinuxCleanup $c
    Assert-TestEqual $result.Outcome "refused" "bind mount inside a generated root refuses"
    Assert-TestEqual $result.ExitCode 20 "bind mount refusal exits 20"
    Assert-TestTrue $result.Message.Contains("build/mnt") "refusal names the mount point"
    Assert-TestEqual (Get-TestLinuxRefusalReason $c) "mount_point_inside_worktree" "bind mount has the mount reason"
    Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $mountPoint "mounted content seen through the mount"
  } finally {
    [void] (Invoke-TestLinuxTool "/usr/bin/umount" @($mountPoint))
  }
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "bind source after refusal"
  Assert-TestRootLinkTargetEvidenceEqual $subBefore $sub "generated content after mount refusal"

  $trackedIdentity = Get-CleanupIdentity $tracked
  [void] (Invoke-TestLinuxTool "/usr/bin/mount" @("--bind", $tracked, $tracked))
  try {
    Assert-TestTrue (Test-CleanupIdentityEqual (Get-CleanupIdentity $tracked) $trackedIdentity) "a self-bind keeps device and inode identity"
    Assert-TestEqual (Get-TestLinuxRefusalReason $c) "mount_point_inside_worktree" "a self-bind on a tracked directory refuses through the whole-worktree inventory"
  } finally {
    [void] (Invoke-TestLinuxTool "/usr/bin/umount" @($tracked))
  }

  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "the same tree without mounts is accepted"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "bind source after the unmounted cleanup"
}

Invoke-CleanupTestCase "L05 Linux removes a tree with a file held open; deletion errors review with no pending record" -Platform Linux {
  Assert-TestLinuxRoot
  $held = New-TestLinuxCase "l05-held"
  $heldFile = Join-Path $held.Build "sub/deep/f.txt"
  $holder = Start-TestHolder $heldFile (Join-Path $held.Case "ready")
  try {
    $before = Get-TestRepositorySnapshot $held.Fixture
    $result = Invoke-TestLinuxCleanup $held
    Assert-TestRemovedAndPreserved $held.Fixture $before $result
    Assert-TestTrue (-not $holder.HasExited) "the holder still has its descriptor open after the tree is removed"
    Assert-TestEqual (Get-TestQueueCounts $held.Layout) "pending=0;completed=0;review=0" "held-open removal writes no queue record"
  } finally {
    Stop-TestHolder $holder
  }

  $immutable = New-TestLinuxCase "l05-immutable"
  $immutableFile = Join-Path $immutable.Build "sub/deep/f.txt"
  [void] (Invoke-TestLinuxTool "/usr/bin/chattr" @("+i", $immutableFile))
  try {
    $result = Invoke-TestLinuxCleanup $immutable
    Assert-TestEqual $result.Outcome "refused" "an immutable entry refuses during preflight"
    Assert-TestEqual (Get-TestLinuxRefusalReason $immutable) "generated_entry_read_only" "an immutable entry uses the read-only reason"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $immutable.Build "a.txt"))) "no generated entry was deleted"
    Assert-TestEqual ([Acf.WorktreeCleanup.Native]::ProbeDeleteAccess($immutableFile)) ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 1) "the probe reports EPERM offset away from Win32 5"
  } finally {
    [void] (Invoke-TestLinuxTool "/usr/bin/chattr" @("-i", $immutableFile))
  }

  $first = New-TestLinuxCase "l05-first-entry"
  $empty = Join-Path $first.Build "z1/z2/z3/empty"
  [void] [IO.Directory]::CreateDirectory($empty)
  $seen = [pscustomobject]@{ FirstPath = $null }
  $writer = {
    param($state, $plan)
    $seen.FirstPath = [string] $plan.Entries[0].Path
    [IO.File]::WriteAllText((Join-Path $plan.Entries[0].Path "late.txt"), "recreated", [Text.UTF8Encoding]::new($false))
  }.GetNewClosure()
  $result = Invoke-TestLinuxCleanup $first -BeforeDelete $writer
  Assert-TestEqual $seen.FirstPath $empty "the failing entry is execution index zero"
  Assert-TestEqual $result.Outcome "review" "a first-entry zero-success deletion error reviews on Linux"
  Assert-TestEqual $result.ExitCode 20 "the first-entry error exits 20, never 10"
  Assert-TestEqual $result.RequestId $null "no request ID exists"
  Assert-TestTrue $result.Message.Contains("Linux errno 39") "the review names the Linux errno"
  Assert-TestEqual (Get-TestQueueCounts $first.Layout) "pending=0;completed=0;review=0" "no pending, completed or review record is written"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $first.Build "sub/deep/f.txt"))) "no later entry was deleted"
  Remove-Item -LiteralPath (Join-Path $empty "late.txt")
  $before = Get-TestRepositorySnapshot $first.Fixture
  $retry = Invoke-TestLinuxCleanup $first
  Assert-TestRemovedAndPreserved $first.Fixture $before $retry

  foreach ($code in @(5, 32, ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 5), ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 32), ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 1))) {
    Assert-TestEqual (Get-CleanupDeleteBlockClass $code) $null "Linux admits no block class for code $code"
  }
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::DeleteExact((Join-Path $first.Case "absent-entry"), $false)) 2 "a missing final component is the Win32-shaped absence code"
}

Invoke-CleanupTestCase "L06 Linux flock lock excludes a second process, including one that disables .NET file locking" -Platform Linux {
  $c = New-TestLinuxCase "l06"
  Initialize-CleanupLayout $c.Layout
  $holderScript = Join-Path $c.Case "hold-lock.ps1"
  [IO.File]::WriteAllText($holderScript, @'
param([string] $Program, [string] $Pool, [string] $Queue, [string] $Lock, [string] $Ready, [string] $Git)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
. $Program
$layout = New-CleanupInternalLayout $Pool $Queue $Lock $Git
$held = Open-CleanupLock $layout
if (-not $held.Acquired) { exit 3 }
[IO.File]::WriteAllText($Ready, "ready")
[void] [Console]::In.ReadLine()
$held.Stream.Dispose()
'@, [Text.UTF8Encoding]::new($false))
  $contenderScript = Join-Path $c.Case "contend.ps1"
  [IO.File]::WriteAllText($contenderScript, @'
param([string] $Program, [string] $Pool, [string] $Queue, [string] $Lock, [string] $Worktree, [string] $Head, [string] $Git)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
. $Program
$layout = New-CleanupInternalLayout $Pool $Queue $Lock $Git
$result = Invoke-CleanupInternal -Layout $layout -WorktreePath $Worktree -ExpectedHead $Head -GeneratedRoot @("build")
[Console]::Out.WriteLine($result.ExitCode)
'@, [Text.UTF8Encoding]::new($false))
  $ready = Join-Path $c.Case "lock-ready"
  $start = [Diagnostics.ProcessStartInfo]::new()
  $start.FileName = $script:PwshPath
  foreach ($argument in @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $holderScript, $script:ProgramPath, $c.Layout.PoolRoot, $c.Layout.QueueRoot, $c.Layout.LockPath, $ready, $script:GitPath)) { $start.ArgumentList.Add($argument) }
  $start.UseShellExecute = $false
  $start.RedirectStandardInput = $true
  $holder = [Diagnostics.Process]::Start($start)
  try {
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    while (-not [IO.File]::Exists($ready) -and -not $holder.HasExited -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }
    Assert-TestTrue ([IO.File]::Exists($ready)) "the lock holder acquired the lock in its own process"
    Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/flock" @("-n", $c.Layout.LockPath, "/usr/bin/true") -AllowedExitCodes @(0, 1)).ExitCode 1 "flock(1), an independent instrument, sees the lock held"
    $busy = Invoke-TestLinuxCleanup $c
    Assert-TestEqual $busy.Outcome "busy" "an in-process contender is busy"
    Assert-TestEqual $busy.ExitCode 30 "busy exits 30"
    $contenderArguments = @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $contenderScript, $script:ProgramPath, $c.Layout.PoolRoot, $c.Layout.QueueRoot, $c.Layout.LockPath, $c.Fixture.Worktree, $c.Fixture.Head, $script:GitPath)
    $disabled = Invoke-TestProcess $script:PwshPath $contenderArguments $script:ScratchBase -Environment @{ DOTNET_SYSTEM_IO_DISABLEFILELOCKING = "1" }
    Assert-TestEqual $disabled.Stdout.Trim() "30" "a contender that disables .NET file locking is still busy"
    $rootLink = Invoke-TestRootLink $c.Layout $c.Fixture.Worktree "absent-link"
    Assert-TestEqual $rootLink.ExitCode 30 "the root-link sibling shares the busy lock"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $c.Build "a.txt"))) "busy contenders mutated nothing"

    $control = Join-Path $c.Case "dotnet-control.lock"
    $controlScript = Join-Path $c.Case "dotnet-control.ps1"
    [IO.File]::WriteAllText($controlScript, 'try { $s = [IO.FileStream]::new($args[0], "OpenOrCreate", "ReadWrite", "None"); "ACQUIRED"; $s.Dispose() } catch { "BLOCKED" }', [Text.UTF8Encoding]::new($false))
    $controlStream = [IO.FileStream]::new($control, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
      $plain = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $controlScript, $control) $script:ScratchBase
      $bypass = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $controlScript, $control) $script:ScratchBase -Environment @{ DOTNET_SYSTEM_IO_DISABLEFILELOCKING = "1" }
      Assert-TestEqual $plain.Stdout.Trim() "BLOCKED" "control: .NET FileShare.None excludes an ordinary second process"
      Assert-TestEqual $bypass.Stdout.Trim() "ACQUIRED" "control: the same variable makes .NET FileShare.None admit a second process"
    } finally {
      $controlStream.Dispose()
    }
  } finally {
    if (-not $holder.HasExited) { $holder.StandardInput.WriteLine(); $holder.StandardInput.Close(); [void] $holder.WaitForExit(10000) }
    $holder.Dispose()
  }
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/flock" @("-n", $c.Layout.LockPath, "/usr/bin/true") -AllowedExitCodes @(0, 1)).ExitCode 0 "the lock is free once its holder exits"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L07 Linux holder report finds descriptor, cwd and executable holders and excludes a prefix sibling" -Platform Linux {
  $workspace = Join-Path $script:FixtureRoot "l07-workspace"
  $worktree = Join-Path $workspace "project/worktree"
  $sibling = $worktree + "-2"
  foreach ($directory in @((Join-Path $worktree "cwd-here"), (Join-Path $worktree "bin"), $sibling)) { [void] [IO.Directory]::CreateDirectory($directory) }
  $heldFile = Join-Path $worktree "held [x] # O'Brien.bin"
  $siblingFile = Join-Path $sibling "held.bin"
  [IO.File]::WriteAllText($heldFile, "held", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($siblingFile, "sibling", [Text.UTF8Encoding]::new($false))
  $copiedSleep = Join-Path $worktree "bin/sleep-copy"
  [IO.File]::Copy("/usr/bin/sleep", $copiedSleep)
  [void] (Invoke-TestLinuxTool "/usr/bin/chmod" @("0755", $copiedSleep))

  $fileHolder = Start-TestHolder $heldFile (Join-Path $workspace "ready-1")
  $siblingHolder = Start-TestHolder $siblingFile (Join-Path $workspace "ready-2")
  $cwdHolder = Start-TestLinuxSleeper "/usr/bin/sleep" (Join-Path $worktree "cwd-here")
  $exeHolder = Start-TestLinuxSleeper $copiedSleep $workspace
  try {
    $report = Invoke-TestHolderReporter -WorktreePath $worktree -WorkspaceRoot $workspace
    Assert-TestEqual $report.ExitCode 0 "Linux scan exits 0"
    Assert-TestEqual $report.Json.result "scanned" "Linux scan result"
    Assert-TestEqual $report.Json.inspection.handles.state "complete" "Linux descriptor scan is part of every worktree scan"
    $file = @(Get-TestHolderCandidate $report $fileHolder.Id)
    Assert-TestEqual $file.Count 1 "the descriptor holder is reported"
    Assert-TestTrue (@($file[0].observations | Where-Object { $_.kind -eq "handle" -and $_.path -ceq $heldFile }).Count -eq 1) "the descriptor observation names the exact held file"
    Assert-TestEqual @(Get-TestHolderCandidate $report $siblingHolder.Id).Count 0 "a holder in the string-prefix sibling is not reported"
    $cwd = @(Get-TestHolderCandidate $report $cwdHolder.Id)
    Assert-TestEqual $cwd.Count 1 "the working-directory holder is reported"
    Assert-TestTrue (@($cwd[0].observations | Where-Object { $_.kind -eq "cwd" }).Count -eq 1) "the cwd observation is explicit"
    $exe = @(Get-TestHolderCandidate $report $exeHolder.Id)
    Assert-TestEqual $exe.Count 1 "the executable-map holder is reported"
    Assert-TestTrue (@($exe[0].observations | Where-Object { $_.kind -eq "module" -and $_.path -ceq $copiedSleep }).Count -ge 1) "the module observation names the mapped executable"
    Assert-TestEqual $exe[0].module_scope "target_only_within_workspace" "module scope is computed from complete maps"

    $exact = Invoke-TestHolderReporter -WorktreePath $worktree -WorkspaceRoot $workspace -Path $heldFile
    Assert-TestEqual $exact.ExitCode 0 "Linux -Path scan exits 0"
    Assert-TestEqual @(Get-TestHolderCandidate $exact $fileHolder.Id).Count 1 "-Path reports the exact-file holder"
    Assert-TestEqual @(Get-TestHolderCandidate $exact $cwdHolder.Id).Count 0 "-Path excludes holders of other worktree paths"
  } finally {
    Stop-TestHolder $fileHolder
    Stop-TestHolder $siblingHolder
    Stop-TestLinuxSleeper $cwdHolder
    Stop-TestLinuxSleeper $exeHolder
  }
  $after = Invoke-TestHolderReporter -WorktreePath $worktree -WorkspaceRoot $workspace
  Assert-TestEqual @($after.Json.holders).Count 0 "after release the scan reports no holder"
}

Invoke-CleanupTestCase "L08 Linux root-link unlink removes one symbolic link without resolving it and refuses non-links" -Platform Linux {
  $c = New-TestLinuxCase "l08"
  $worktree = $c.Fixture.Worktree
  $outside = New-TestLinuxSentinelDirectory (Join-Path $c.Case "outside")
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  [void] [IO.File]::CreateSymbolicLink((Join-Path $worktree "dir-link"), $outside)
  [void] [IO.File]::CreateSymbolicLink((Join-Path $worktree "file-link"), (Join-Path $outside "sentinel.txt"))
  [void] [IO.File]::CreateSymbolicLink((Join-Path $worktree "dangling-link"), (Join-Path $c.Case "never-created"))
  foreach ($name in @("dir-link", "file-link", "dangling-link")) {
    $result = Invoke-TestRootLink $c.Layout $worktree $name
    Assert-TestEqual $result.Outcome "removed" "$name is unlinked"
    Assert-TestEqual $result.ExitCode 0 "$name exits 0"
    Assert-TestTrue (-not (Test-CleanupPathExists (Join-Path $worktree $name))) "$name is absent no-follow"
    Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "target after unlinking $name"
  }
  Assert-TestTrue (-not (Test-Path -LiteralPath (Join-Path $c.Case "never-created"))) "the dangling target was never created or resolved"

  $plainDirectory = Join-Path $worktree "plain-dir"
  [void] [IO.Directory]::CreateDirectory($plainDirectory)
  [IO.File]::WriteAllText((Join-Path $plainDirectory "keep.txt"), "keep", [Text.UTF8Encoding]::new($false))
  $plainFile = Join-Path $worktree "plain-file"
  [IO.File]::WriteAllText($plainFile, "keep", [Text.UTF8Encoding]::new($false))
  foreach ($name in @("plain-dir", "plain-file")) {
    $result = Invoke-TestRootLink $c.Layout $worktree $name
    Assert-TestEqual $result.Outcome "refused" "$name is refused"
    Assert-TestTrue $result.Message.Contains("root_link_not_reparse") "$name refusal names a non-link"
  }
  Assert-TestTrue ([IO.File]::Exists((Join-Path $plainDirectory "keep.txt")) -and [IO.File]::Exists($plainFile)) "non-link entries are untouched"
  [IO.Directory]::Delete($plainDirectory, $true)
  [IO.File]::Delete($plainFile)

  [void] [IO.File]::CreateSymbolicLink((Join-Path $c.Fixture.Repository "tracked-link"), "tracked.txt")
  [void] (Invoke-TestGit @("-C", $c.Fixture.Repository, "add", "--", "tracked-link"))
  [void] (Invoke-TestGit @("-C", $c.Fixture.Repository, "commit", "-m", "tracked link"))
  [void] (Invoke-TestGit @("-C", $worktree, "reset", "--hard", "main"))
  $result = Invoke-TestRootLink $c.Layout $worktree "tracked-link"
  Assert-TestEqual $result.Outcome "refused" "a tracked link is refused"
  Assert-TestTrue $result.Message.Contains("root_link_tracked_descendant") "tracked refusal names the index"
  Assert-TestTrue (Test-CleanupPathExists (Join-Path $worktree "tracked-link")) "the tracked link is untouched"
}

Invoke-CleanupTestCase "L09 Linux path, alias, layout and drain boundaries" -Platform Linux {
  $c = New-TestLinuxCase "l09"
  $drainLayout = New-TestLayout (Join-Path $c.Case "drain-only")
  $drain = Invoke-CleanupInternal -Layout $drainLayout -Drain
  Assert-TestEqual $drain.Outcome "refused" "drain refuses on Linux"
  Assert-TestEqual $drain.ExitCode 20 "drain refusal exits 20"
  Assert-TestTrue (-not [IO.Directory]::Exists($drainLayout.QueueRoot)) "drain refusal initializes no layout"

  $windowsForm = Invoke-CleanupInternal -Layout $c.Layout -WorktreePath "C:\worktrees\x\worktree" -ExpectedHead $c.Fixture.Head -GeneratedRoot @("build")
  Assert-TestEqual $windowsForm.Outcome "refused" "a Windows path form refuses on Linux"
  $backslashRoot = Invoke-TestLinuxCleanup $c @("build\sub")
  Assert-TestEqual $backslashRoot.Outcome "refused" "a backslash generated root refuses on Linux"
  Assert-TestTrue $backslashRoot.Message.Contains("backslash") "backslash refusal is explicit"
  $outsideCase = Join-Path $c.Case "outside-pool"
  $outsideFixture = New-TestRepository $outsideCase $c.Layout -WorktreePath (Join-Path $outsideCase "worktree")
  $outsidePool = Invoke-CleanupInternal -Layout $c.Layout -WorktreePath $outsideFixture.Worktree -ExpectedHead $outsideFixture.Head -GeneratedRoot @()
  Assert-TestEqual $outsidePool.Outcome "refused" "a worktree outside the pool refuses"
  Assert-TestTrue $outsidePool.Message.Contains("pool") "outside-pool refusal names the pool"

  $alias = Join-Path $c.Layout.PoolRoot "alias"
  [void] [IO.File]::CreateSymbolicLink($alias, (Join-Path $c.Layout.PoolRoot "project"))
  $aliasPath = Join-Path $alias ([IO.Path]::GetRelativePath((Join-Path $c.Layout.PoolRoot "project"), $c.Fixture.Worktree))
  Assert-TestTrue ([IO.Directory]::Exists($aliasPath)) "the alias path reaches the worktree through a symbolic-link ancestor"
  $aliased = Invoke-TestLinuxCleanup $c -WorktreePath $aliasPath
  Assert-TestEqual $aliased.Outcome "refused" "a worktree submitted through a symbolic-link ancestor refuses"
  Assert-TestTrue $aliased.Message.Contains("symbolic-link ancestor") "the alias refusal names the link ancestor"
  $code = $null
  try { [void] ([Acf.WorktreeCleanup.Native]::GetAttributes($aliasPath)) } catch { $code = Get-CleanupNativeErrorCode $_.Exception }
  Assert-TestEqual $code ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 40) "natively, a symbolic-link ancestor is ELOOP, never absence"
  $reason = $null
  try { [void] (Test-CleanupPathExists $aliasPath) } catch [Acf.WorktreeCleanup.RefusalException] { $reason = $_.Exception.ReasonCode }
  Assert-TestEqual $reason "reparse_ancestor" "an existence probe through a link ancestor refuses rather than reporting absence"
  Assert-TestTrue (Test-CleanupPathExists $c.Fixture.Worktree) "the real path exists no-follow"
  Remove-TestLinuxLink $alias

  $cwdAlias = Join-Path $c.Case "cwd-alias"
  [void] [IO.File]::CreateSymbolicLink($cwdAlias, $c.Build)
  Push-Location -LiteralPath $cwdAlias
  [Environment]::CurrentDirectory = $script:ScratchBase
  try {
    $cwdResult = Invoke-TestLinuxCleanup $c
  } finally {
    Pop-Location
    [Environment]::CurrentDirectory = $script:ScratchBase
  }
  Assert-TestEqual $cwdResult.Outcome "refused" "a current location reached through a link into the target refuses"
  Assert-TestTrue $cwdResult.Message.Contains("current-directory alias") "the refusal is the physical cwd-alias check"

  $passwdHome = ((Invoke-TestLinuxTool "/usr/bin/getent" @("passwd", (Invoke-TestLinuxTool "/usr/bin/id" @("-u")).Stdout.Trim())).Stdout.Trim() -split ":")[5]
  $probe = Join-Path $c.Case "layout-probe.ps1"
  [IO.File]::WriteAllText($probe, '. $args[0]; [Console]::Out.WriteLine((Get-CleanupPoolRootFileLocation))', [Text.UTF8Encoding]::new($false))
  $layoutLine = (Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $probe, $script:ProgramPath) $script:ScratchBase -Environment @{ HOME = (Join-Path $c.Case "not-home"); XDG_CONFIG_HOME = (Join-Path $c.Case "not-xdg") }).Stdout.Trim()
  Assert-TestEqual $layoutLine ($passwdHome.TrimEnd("/") + "/.config/acf/worktree-cleanup/pool-root.json") "the fixed Linux pool-root file location follows the passwd home, not HOME or XDG_CONFIG_HOME"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L10 Linux case semantics: unreadable case flags refuse; casefold directories refuse where supported" -Platform Linux {
  $ext4 = Join-Path $script:FixtureRoot "l10-ext4"
  [void] [IO.Directory]::CreateDirectory($ext4)
  Assert-TestTrue ([Acf.WorktreeCleanup.Native]::IsCaseSensitiveDirectory($ext4)) "an ordinary ext4 directory is case-sensitive"
  Assert-CleanupCaseInsensitiveDirectory $ext4
  # A drvfs directory inside this run's own Windows scratch root, when the harness is told one.
  $drvfs = [string] $env:CP019_DRVFS_PROBE
  if (-not [string]::IsNullOrEmpty($drvfs) -and [IO.Directory]::Exists($drvfs)) {
    $reason = $null
    try { Assert-CleanupCaseInsensitiveDirectory $drvfs } catch [Acf.WorktreeCleanup.RefusalException] { $reason = $_.Exception.ReasonCode }
    Assert-TestEqual $reason "case_sensitivity_unknown" "a drvfs directory without readable case flags refuses as unknown"
    $script:LinuxDrvfsProbe = "ran: $drvfs"
  } else {
    $script:LinuxDrvfsProbe = "not-run: set CP019_DRVFS_PROBE to a drvfs directory"
  }
  if ([IO.File]::Exists("/sys/fs/ext4/features/casefold")) {
    $script:LinuxCasefoldCapability = "available: casefold loop-image case not implemented in this harness"
  } else {
    $script:LinuxCasefoldCapability = "unavailable: this kernel's ext4 lacks the casefold feature (no CONFIG_UNICODE); the casefold refusal is untested"
  }
}

Invoke-CleanupTestCase "L11 Linux dangling symlink inside a root is a source-only operand; outside roots it refuses" -Platform Linux {
  $c = New-TestLinuxCase "l11"
  $outsideRoots = Join-Path $c.Build "dangling-outside"
  [void] [IO.File]::CreateSymbolicLink($outsideRoots, "../untracked-dir/missing")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "dangling_target_outside_roots" "an absent target outside every submitted root refuses"
  Remove-TestLinuxLink $outsideRoots

  $insideRoot = Join-Path $c.Build "sub/dangling-inside"
  [void] [IO.File]::CreateSymbolicLink($insideRoot, "../missing/child")
  Initialize-CleanupLayout $c.Layout
  $validated = Get-CleanupValidatedSubmission $c.Layout $c.Fixture.Worktree $c.Fixture.Head @("build")
  $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
  $entry = @($plan.Entries | Where-Object { $_.Path -ceq $insideRoot })
  Assert-TestEqual $entry.Count 1 "the dangling link is one plan entry"
  Assert-TestEqual $entry[0].ReparseTargetClass "dangling_generated_root_target" "the dangling link is classified as a source-only generated-root operand"
  Assert-TestEqual $entry[0].ReparseDanglingProof.FirstMissingComponent "missing" "the proof names the first missing component"
  Assert-TestEqual $plan.Entries[0].Path $insideRoot "link sources are deleted first"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L12 Linux public CLIs settle one JSON result and an enumerated exit" -Platform Linux {
  $c = New-TestLinuxCase "l12" -IgnoreLines @("build/", "node_modules")
  $publicUnlink = New-TestPublicUnlinkProgramCopy $c.Case $c.Layout
  $publicCleanup = Join-Path (Split-Path -Parent $publicUnlink) "cleanup-public-fixture.ps1"
  $outside = New-TestLinuxSentinelDirectory (Join-Path $c.Case "outside")
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  [void] [IO.File]::CreateSymbolicLink((Join-Path $c.Fixture.Worktree "node_modules"), $outside)

  $refused = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
    ('& "{0}" -WorktreePath "{1}" -ExpectedHead "{2}" -GeneratedRoot @("build", "node_modules"); exit $LASTEXITCODE' -f $publicCleanup, $c.Fixture.Worktree, $c.Fixture.Head)) $script:ScratchBase
  Assert-TestEqual $refused.ExitCode 20 "a root-level link submitted as a generated root refuses through the public CLI"
  $refusedLines = @($refused.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $refusedLines.Count 1 "public refusal writes one stdout object"
  $refusedJson = $refusedLines[0] | ConvertFrom-Json
  Assert-TestEqual $refusedJson.outcome "refused" "public refusal outcome"
  Assert-TestTrue $refusedJson.message.Contains("unlink-root-link.ps1") "the link refusal points to the root-link command"
  Assert-TestCleanupStderrContract $refused.Stderr "public Linux refusal stderr"

  $unlink = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $publicUnlink,
    "-WorktreePath", $c.Fixture.Worktree, "-LinkName", "node_modules") $script:ScratchBase
  Assert-TestEqual $unlink.ExitCode 0 "the public root-link CLI unlinks the root-level link"
  Assert-TestEqual (Get-TestSingleJsonLine $unlink.Stdout "public unlink").outcome "removed" "public unlink outcome"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the unlinked link's target"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
    ('& "{0}" -WorktreePath "{1}" -ExpectedHead "{2}" -GeneratedRoot @("build"); exit $LASTEXITCODE' -f $publicCleanup, $c.Fixture.Worktree, $c.Fixture.Head)) $script:ScratchBase
  Assert-TestEqual $removed.ExitCode 0 "public cleanup exits 0"
  $removedJson = Get-TestSingleJsonLine $removed.Stdout "public cleanup"
  Assert-TestEqual $removedJson.outcome "removed" "public cleanup outcome"
  Assert-TestEqual $removedJson.request_id $null "public Linux cleanup has no request ID"
  Assert-TestCleanupStderrContract $removed.Stderr "public Linux removal stderr" -MinimumProgress 1
  Assert-TestTrue (-not [IO.Directory]::Exists($c.Fixture.Worktree)) "public cleanup removed the worktree"
  $after = Get-TestRepositorySnapshot $c.Fixture
  Assert-TestEqual $after.Refs $before.Refs "public cleanup leaves refs unchanged"

  $drain = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $publicCleanup, "-Drain") $script:ScratchBase
  Assert-TestEqual $drain.ExitCode 20 "public Linux drain exits 20"
  Assert-TestEqual (Get-TestSingleJsonLine $drain.Stdout "public drain").outcome "refused" "public Linux drain refuses"
  Assert-TestEqual (Get-TestQueueCounts $c.Layout) "pending=0;completed=0;review=0" "no public Linux run wrote a queue record"
}

Invoke-CleanupTestCase "L13 Linux mounts at the checkout root, at planning and before each deletion refuse; an unrelated mount does not" -Platform Linux {
  Assert-TestLinuxRoot
  $c = New-TestLinuxCase "l13"
  $worktree = $c.Fixture.Worktree
  $sub = Join-Path $c.Build "sub"
  $deepFile = Join-Path $c.Build "sub/deep/f.txt"

  # The checkout root itself, self-bound, keeps its identity and refuses at admission.
  $rootIdentity = Get-CleanupIdentity $worktree
  Invoke-TestLinuxMount $worktree $worktree
  try {
    Assert-TestTrue (Test-CleanupIdentityEqual (Get-CleanupIdentity $worktree) $rootIdentity) "a self-bound checkout root keeps its identity"
    Assert-TestEqual (Get-TestLinuxRefusalReason $c) "worktree_mount_root" "a self-bound checkout root refuses at admission"
  } finally {
    Invoke-TestLinuxUnmount $worktree
  }
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "the same checkout root unmounted is admitted"

  # A mount that appears after the whole-checkout inventory refuses in planning.
  Initialize-CleanupLayout $c.Layout
  $validated = Get-CleanupValidatedSubmission $c.Layout $worktree $c.Fixture.Head @("build")
  $planReason = "none"
  Invoke-TestLinuxMount $sub $sub
  try {
    try { [void] (New-CleanupDeletionPlan $validated.State $validated.Roots) } catch [Acf.WorktreeCleanup.RefusalException] { $planReason = $_.Exception.ReasonCode }
  } finally {
    Invoke-TestLinuxUnmount $sub
  }
  Assert-TestEqual $planReason "mount_point_inside_worktree" "a mount added after the inventory refuses in planning"
  $unmountedPlan = New-CleanupDeletionPlan $validated.State $validated.Roots
  Assert-TestTrue ($unmountedPlan.Entries.Count -gt 0) "the same validated state without the mount plans normally"

  # A mount added after the access probe refuses before any entry beneath it is deleted.
  $mounted = [pscustomobject]@{ Done = $false }
  $bindSub = {
    param($state, $plan)
    Invoke-TestLinuxMount $sub $sub
    $mounted.Done = $true
  }.GetNewClosure()
  try {
    $drift = Invoke-TestLinuxCleanup $c -BeforeDelete $bindSub
  } finally {
    if ($mounted.Done) { Invoke-TestLinuxUnmount $sub }
  }
  Assert-TestEqual $drift.Outcome "review" "a mount added before deletion stops execution for review"
  Assert-TestTrue $drift.Message.Contains("mount point") "the review names the mount"
  Assert-TestTrue ([IO.File]::Exists($deepFile)) "no entry beneath the new mount was deleted"
  Assert-TestTrue ([IO.Directory]::Exists($worktree)) "Git removal was not attempted"

  # Negative: an unrelated mount outside the checkout in the same window does not stop removal.
  $unrelatedSource = New-TestLinuxSentinelDirectory (Join-Path $c.Case "unrelated-source")
  $unrelatedTarget = Join-Path $c.Case "unrelated-target"
  [void] [IO.Directory]::CreateDirectory($unrelatedTarget)
  $unrelated = [pscustomobject]@{ Done = $false }
  $bindUnrelated = {
    param($state, $plan)
    Invoke-TestLinuxMount $unrelatedSource $unrelatedTarget
    $unrelated.Done = $true
  }.GetNewClosure()
  $before = Get-TestRepositorySnapshot $c.Fixture
  try {
    $removed = Invoke-TestLinuxCleanup $c -BeforeDelete $bindUnrelated
  } finally {
    if ($unrelated.Done) { Invoke-TestLinuxUnmount $unrelatedTarget }
  }
  Assert-TestTrue $unrelated.Done "the unrelated mount was made during the deletion window"
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L14 Linux linked admin directory: Git's second recursive operand is bound to the worktree and refuses mounts" -Platform Linux {
  Assert-TestLinuxRoot
  $c = New-TestLinuxCase "l14"
  $admin = (Invoke-TestGit @("-C", $c.Fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  Assert-TestTrue ($admin.StartsWith($c.Fixture.CommonGitDir + "/worktrees/", [StringComparison]::Ordinal)) "the linked admin directory lies under the common Git directory"
  $outside = New-TestLinuxSentinelDirectory (Join-Path $c.Case "outside")
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $extra = Join-Path $admin "hl-extra"
  [void] [IO.Directory]::CreateDirectory($extra)
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "an unmounted extra directory in the admin directory is Git metadata and is admitted"

  Invoke-TestLinuxMount $admin $admin
  try {
    Assert-TestEqual (Get-TestLinuxRefusalReason $c) "mount_point_in_worktree_admin" "a self-bound admin directory refuses"
  } finally {
    Invoke-TestLinuxUnmount $admin
  }

  Invoke-TestLinuxMount $outside $extra
  try {
    Assert-TestEqual (Get-TestLinuxRefusalReason $c) "mount_point_in_worktree_admin" "an outside directory mounted inside the admin directory refuses"
    $result = Invoke-TestLinuxCleanup $c
    Assert-TestEqual $result.Outcome "refused" "cleanup refuses before deleting anything"
    Assert-TestTrue ([IO.File]::Exists((Join-Path $c.Build "a.txt"))) "no generated entry was deleted"
    Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $extra "mounted content seen through the admin mount"
  } finally {
    Invoke-TestLinuxUnmount $extra
  }
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the outside directory after the refusal"

  # Git selects the admin directory whose gitdir file names the worktree's .git.
  Initialize-CleanupLayout $c.Layout
  $validated = Get-CleanupValidatedSubmission $c.Layout $c.Fixture.Worktree $c.Fixture.Head @("build")
  $other = $validated.State.PSObject.Copy()
  $other.Target = $c.Fixture.Worktree + "-other"
  $unbound = "none"
  try { Assert-CleanupAdminBinding $other } catch [Acf.WorktreeCleanup.RefusalException] { $unbound = $_.Exception.ReasonCode }
  Assert-TestEqual $unbound "worktree_admin_unbound" "an admin directory whose gitdir file names another worktree refuses"
  Assert-CleanupAdminBinding $validated.State
  Assert-CleanupAdminTree $validated.State

  # Git 2.48+ may write the path relative to the admin directory (worktree.useRelativePaths).
  $gitdirFile = Join-Path $admin "gitdir"
  $absoluteBytes = [IO.File]::ReadAllBytes($gitdirFile)
  $relativeSpelling = [IO.Path]::GetRelativePath($admin, (Join-Path $c.Fixture.Worktree ".git"))
  Assert-TestTrue $relativeSpelling.StartsWith("../", [StringComparison]::Ordinal) "the relative spelling begins with '..'"
  $bindingCases = [ordered]@{
    ($relativeSpelling + "`n") = "none"
    ("./" + $relativeSpelling + "`n") = "none"
    (($relativeSpelling -replace '^((?:\.\./)+)', '$1hl-name/../') + "`n") = "worktree_admin_unbound"
    ("../" + $relativeSpelling + "`n") = "worktree_admin_unbound"
    ($c.Fixture.Worktree + "/.git`r`n") = "worktree_admin_unbound"
    # R1: an absolute gitdir is compared exactly, as Git writes it; hand-edited spellings refuse.
    ($c.Fixture.Worktree + "/.git`n") = "none"
    ($c.Fixture.Worktree + "/.git") = "none"
    ($c.Fixture.Worktree.Replace("/worktree", "//worktree") + "/.git`n") = "worktree_admin_unbound"
    ($c.Fixture.Worktree + "/./.git`n") = "worktree_admin_unbound"
    ($c.Fixture.Worktree + "/.git/`n") = "worktree_admin_unbound"
    ($c.Fixture.Worktree.Replace("/worktree", "/sub/../worktree") + "/.git`n") = "worktree_admin_unbound"
  }
  try {
    foreach ($item in $bindingCases.GetEnumerator()) {
      [IO.File]::WriteAllText($gitdirFile, [string] $item.Key, [Text.UTF8Encoding]::new($false))
      $code = "none"
      try { Assert-CleanupAdminBinding $validated.State } catch [Acf.WorktreeCleanup.RefusalException] { $code = $_.Exception.ReasonCode }
      Assert-TestEqual $code $item.Value "gitdir binding for '$($item.Key.TrimEnd())'"
    }
  } finally {
    [IO.File]::WriteAllBytes($gitdirFile, $absoluteBytes)
  }

  # A mount added after the generated roots are deleted stops before Git.
  $mounted = [pscustomobject]@{ Done = $false }
  $bindExtra = {
    param($state, $plan)
    Invoke-TestLinuxMount $outside $extra
    $mounted.Done = $true
  }.GetNewClosure()
  try {
    $drift = Invoke-TestLinuxCleanup $c -BeforeDelete $bindExtra
  } finally {
    if ($mounted.Done) { Invoke-TestLinuxUnmount $extra }
  }
  Assert-TestEqual $drift.Outcome "review" "a mount added in the admin directory after deletion reviews"
  Assert-TestTrue $drift.Message.Contains("linked admin directory") "the review names the admin mount"
  Assert-TestTrue (-not [IO.Directory]::Exists($c.Build)) "the generated roots were deleted before the rescan"
  Assert-TestTrue ([IO.Directory]::Exists($c.Fixture.Worktree)) "Git removal was not attempted"
  $listing = (Invoke-TestGit @("-C", $c.Fixture.Repository, "worktree", "list", "--porcelain")).Stdout
  Assert-TestTrue $listing.Contains("worktree " + $c.Fixture.Worktree) "the registration remains"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the outside directory after the drift review"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
  Assert-TestTrue (-not [IO.Directory]::Exists($admin)) "Git removed the unmounted admin directory"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the outside directory after removal"
}

Invoke-CleanupTestCase "L15 Linux names without an exact spelling refuse in the checkout, a generated root and the admin directory" -Platform Linux {
  $c = New-TestLinuxCase "l15"
  $admin = (Invoke-TestGit @("-C", $c.Fixture.Worktree, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $replacementName = "odd-" + [char] 0xFFFD + "-name"
  [void] (Add-TestTrackedTree $c.Fixture $replacementName)
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "a tracked name holding U+FFFD as valid UTF-8 is admitted"
  $makeRaw = 'mkdir -- "$1/odd-$(printf ''\377'')-name"'
  $removeRaw = 'rmdir -- "$1/odd-$(printf ''\377'')-name"'

  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", $makeRaw, "bash", $c.Fixture.Worktree))
  $decoded = @([IO.Directory]::EnumerateFileSystemEntries($c.Fixture.Worktree) | Where-Object { [IO.Path]::GetFileName($_) -ceq $replacementName })
  Assert-TestEqual $decoded.Count 2 "instrument: .NET enumeration decodes the raw-byte name and the tracked name to one string"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "unrepresentable_entry_name" "an empty directory whose name is not UTF-8 refuses beside the tracked name it collapses into"
  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", $removeRaw, "bash", $c.Fixture.Worktree))
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "without the raw-byte name the checkout is admitted again"

  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", $makeRaw, "bash", $c.Build))
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "unrepresentable_entry_name" "a non-UTF-8 name inside a generated root refuses"
  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", $removeRaw, "bash", $c.Build))

  # bash, not Join-Path: PowerShell path joining on Linux turns "\" into "/".
  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", 'mkdir -- "$1/back\slash"', "bash", $c.Build))
  Assert-TestEqual @([IO.Directory]::GetDirectories($c.Build) | Where-Object { [IO.Path]::GetFileName($_) -ceq 'back\slash' }).Count 1 "instrument: one entry's name holds a backslash"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "unrepresentable_entry_name" "a name holding a backslash inside a generated root refuses"
  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", 'rmdir -- "$1/back\slash"', "bash", $c.Build))

  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", $makeRaw, "bash", $admin))
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "unrepresentable_entry_name" "a non-UTF-8 name inside the admin directory refuses"
  [void] (Invoke-TestLinuxTool "/bin/bash" @("-c", $removeRaw, "bash", $admin))
  [void] [IO.Directory]::CreateDirectory((Join-Path $admin "valid-extra"))
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "a valid extra name inside the admin directory is admitted"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L16 Linux direct cleanup reads no queue record, even a malformed one a reader would refuse" -Platform Linux {
  $c = New-TestLinuxCase "l16"
  Initialize-CleanupLayout $c.Layout
  $records = foreach ($directory in @($c.Layout.PendingRoot, $c.Layout.CompletedRoot, $c.Layout.ReviewRoot)) {
    [void] [IO.Directory]::CreateDirectory($directory)
    $path = Join-Path $directory ([Guid]::NewGuid().ToString("D") + ".json")
    [IO.File]::WriteAllText($path, "{}", [Text.UTF8Encoding]::new($false))
    [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    $path
  }
  $evidence = @($records | ForEach-Object { "{0}|{1}|{2}" -f $_, (Get-TestBytesSha256 ([IO.File]::ReadAllBytes($_))), [IO.File]::GetLastWriteTimeUtc($_).Ticks })
  $countsBefore = Get-TestQueueCounts $c.Layout

  $validated = Get-CleanupValidatedSubmission $c.Layout $c.Fixture.Worktree $c.Fixture.Head @("build")
  $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
  $readerReason = "none"
  try { [void] (Get-CleanupQueueBinding $c.Layout $validated.State $validated.Roots $plan) } catch [Acf.WorktreeCleanup.RefusalException] { $readerReason = $_.Exception.ReasonCode }
  Assert-TestEqual $readerReason "queue_record_malformed" "instrument: the queue reader refuses these records"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
  Assert-TestEqual (Get-TestQueueCounts $c.Layout) $countsBefore "Linux direct cleanup created no queue file"
  $after = @($records | ForEach-Object { "{0}|{1}|{2}" -f $_, (Get-TestBytesSha256 ([IO.File]::ReadAllBytes($_))), [IO.File]::GetLastWriteTimeUtc($_).Ticks })
  Assert-TestEqual ($after -join ";") ($evidence -join ";") "the records' bytes and modification times are unchanged"
}

Invoke-CleanupTestCase "L17 Linux root-link unlink reaches only an exact registered linked checkout and re-proves the observed link" -Platform Linux {
  Assert-TestLinuxRoot
  $c = New-TestLinuxCase "l17"
  $outside = New-TestLinuxSentinelDirectory (Join-Path $c.Case "outside")
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $calls = [Collections.Generic.List[string]]::new()
  $spy = {
    param($path)
    $calls.Add([string] $path)
    return ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 1)
  }.GetNewClosure()

  $link = Join-Path $c.Fixture.Worktree "node_modules"
  [void] [IO.File]::CreateSymbolicLink($link, $outside)
  $registered = Invoke-TestRootLink $c.Layout $c.Fixture.Worktree "node_modules" -DeleteTestHook $spy
  Assert-TestEqual $calls.Count 1 "a registered linked checkout reaches the unlink call"
  Assert-TestTrue $registered.Message.Contains("root_link_unlink_blocked") "the spy's EPERM settles as a blocked refusal"
  Remove-TestLinuxLink $link

  $standalone = Join-Path $c.Layout.PoolRoot "project/standalone/worktree"
  [void] (Invoke-TestGit @("clone", "--quiet", $c.Fixture.Repository, $standalone))
  [void] [IO.File]::CreateSymbolicLink((Join-Path $standalone "node_modules"), $outside)
  $result = Invoke-TestRootLink $c.Layout $standalone "node_modules" -DeleteTestHook $spy
  Assert-TestEqual $calls.Count 1 "a standalone clone in the pool never reaches the unlink call"
  Assert-TestTrue ($result.Message.Contains("root_link_worktree_not_registered") -and $result.Message.Contains("primary_worktree")) "the standalone clone refuses as not a linked checkout"

  $nested = Join-Path $c.Fixture.Worktree "nested"
  [void] [IO.Directory]::CreateDirectory($nested)
  [void] [IO.File]::CreateSymbolicLink((Join-Path $nested "node_modules"), $outside)
  $result = Invoke-TestRootLink $c.Layout $nested "node_modules" -DeleteTestHook $spy
  Assert-TestEqual $calls.Count 1 "a directory inside the checkout never reaches the unlink call"
  Assert-TestTrue $result.Message.Contains("target_not_worktree_root") "a nested directory refuses as not the checkout's top level"
  Remove-TestLinuxLink (Join-Path $nested "node_modules")
  [IO.Directory]::Delete($nested)

  $alias = Join-Path $c.Layout.PoolRoot "project/alias/worktree"
  [void] [IO.Directory]::CreateDirectory($alias)
  [void] [IO.File]::CreateSymbolicLink($link, $outside)
  Invoke-TestLinuxMount $c.Fixture.Worktree $alias
  try {
    Assert-TestTrue (Test-CleanupPathExists (Join-Path $alias "node_modules")) "the link is visible through the mount alias"
    $result = Invoke-TestRootLink $c.Layout $alias "node_modules" -DeleteTestHook $spy
    Assert-TestEqual $calls.Count 1 "a bind-mount alias of the checkout never reaches the unlink call"
    Assert-TestTrue $result.Message.Contains("worktree_mount_root") "the alias refuses as a mount"
  } finally {
    Invoke-TestLinuxUnmount $alias
  }
  Remove-TestLinuxLink $link

  # The checkout's .git names a peer's admin directory at the same HEAD: the tracked-path
  # answer would come from the peer's index, so the shared gate's gitdir binding refuses.
  $peer = Join-Path $c.Layout.PoolRoot "project/peer-l17/worktree"
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($peer))
  [void] (Invoke-TestGit @("-C", $c.Fixture.Repository, "worktree", "add", "-b", "peer-l17", $peer))
  $peerAdmin = (Invoke-TestGit @("-C", $peer, "rev-parse", "--path-format=absolute", "--git-dir")).Stdout.Trim()
  $dotGit = Join-Path $c.Fixture.Worktree ".git"
  $dotGitBytes = [IO.File]::ReadAllBytes($dotGit)
  [void] [IO.File]::CreateSymbolicLink($link, $outside)
  [IO.File]::WriteAllText($dotGit, "gitdir: $peerAdmin`n", [Text.UTF8Encoding]::new($false))
  try {
    Assert-TestEqual (Invoke-TestGit @("-C", $c.Fixture.Worktree, "rev-parse", "HEAD")).Stdout.Trim() $c.Fixture.Head "instrument: the rebound checkout still shows its own HEAD"
    $result = Invoke-TestRootLink $c.Layout $c.Fixture.Worktree "node_modules" -DeleteTestHook $spy
    Assert-TestEqual $calls.Count 1 "a checkout whose .git names a peer's admin directory never reaches the unlink call"
    Assert-TestTrue ($result.Message.Contains("root_link_worktree_not_registered") -and $result.Message.Contains("worktree_admin_unbound")) "the unbound checkout refuses through the gitdir binding: $($result.Message)"
  } finally {
    [IO.File]::WriteAllBytes($dotGit, $dotGitBytes)
  }
  [void] (Invoke-TestRootLink $c.Layout $c.Fixture.Worktree "node_modules" -DeleteTestHook $spy)
  Assert-TestEqual $calls.Count 2 "the restored checkout reaches the unlink call again"
  Remove-TestLinuxLink $link

  $probe = Join-Path $c.Fixture.Worktree "probe-link"
  [void] [IO.File]::CreateSymbolicLink($probe, $outside)
  $identity = Get-CleanupIdentity $probe
  $mountId = [uint64] [Acf.WorktreeCleanup.Native]::GetMountInfo($c.Fixture.Worktree).MountId
  $changed = [Acf.WorktreeCleanup.Native]::LinuxEntryChanged
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::UnlinkObservedSymlink($probe, ("0" * 40), $mountId)) $changed "another identity is not unlinked"
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::UnlinkObservedSymlink($probe, $identity.FileId, $mountId + 1)) $changed "another mount is not unlinked"
  Assert-TestTrue (Test-CleanupPathExists $probe) "the link survives both mismatches"
  Remove-TestLinuxLink $probe
  [IO.File]::WriteAllText($probe, "substituted", [Text.UTF8Encoding]::new($false))
  $fileIdentity = Get-CleanupIdentity $probe
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::UnlinkObservedSymlink($probe, $fileIdentity.FileId, $mountId)) $changed "a substituted ordinary file is not unlinked"
  Assert-TestTrue ([IO.File]::Exists($probe)) "the substituted file survives"
  [IO.File]::Delete($probe)
  [void] [IO.File]::CreateSymbolicLink($probe, $outside)
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::UnlinkObservedSymlink($probe, (Get-CleanupIdentity $probe).FileId, $mountId)) 0 "the observed link on its mount is unlinked"
  Assert-TestTrue (-not (Test-CleanupPathExists $probe)) "the observed link is absent"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the outside target after every root-link case"
}

Invoke-CleanupTestCase "L18 Linux passwd home: unmanaged buffer, matching UID and strict canonical bytes" -Platform Linux {
  foreach ($uid in @(0, 65534)) {
    $expected = ((Invoke-TestLinuxTool "/usr/bin/getent" @("passwd", [string] $uid)).Stdout.Trim() -split ":")[5]
    Assert-TestEqual ([Acf.WorktreeCleanup.Native]::GetUserHome([uint32] $uid)) $expected "uid $uid resolves to its passwd home"
  }
  $absent = [uint32] 3999999999
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/getent" @("passwd", [string] $absent) -AllowedExitCodes @(0, 2)).ExitCode 2 "instrument: the probe UID has no passwd entry"
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::GetUserHome($absent)) $null "a UID without a passwd entry has no home"
  $first = [Acf.WorktreeCleanup.Native]::GetUserHome([uint32] 0)
  for ($index = 0; $index -lt 100; $index++) {
    [GC]::Collect()
    Assert-TestEqual ([Acf.WorktreeCleanup.Native]::GetUserHome([uint32] 0)) $first "the home is stable across collections ($index)"
  }
  foreach ($good in @("/root", "/home/a b", "/", "/srv/home/")) {
    Assert-TestEqual ([Acf.WorktreeCleanup.Native]::ValidateHomeBytes([Text.Encoding]::UTF8.GetBytes($good))) $good "a canonical absolute home is accepted: $good"
  }
  foreach ($bad in @("", "root", "/a/../b", "/a/./b", "/a//b", "/a\b")) {
    Assert-TestEqual ([Acf.WorktreeCleanup.Native]::ValidateHomeBytes([Text.Encoding]::UTF8.GetBytes($bad))) $null "an unusable home is refused: '$bad'"
  }
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::ValidateHomeBytes([byte[]] @(0x2F, 0xFF))) $null "a home that is not UTF-8 is refused"
}

Invoke-CleanupTestCase "L19 Linux link targets are classified from their raw spelling; tracked and dangling classes have confusable refusals" -Platform Linux {
  $c = New-TestLinuxCase "l19"
  [void] (Add-TestTrackedTree $c.Fixture "packages/pkg")

  $backslash = Join-Path $c.Build "back-link"
  [void] [IO.File]::CreateSymbolicLink($backslash, "sub\deep")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "link_target_spelling_unsupported" "a target holding a backslash refuses"
  Remove-TestLinuxLink $backslash
  [void] [IO.File]::CreateSymbolicLink($backslash, "sub/deep")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "the same target spelled with a slash is admitted"
  Remove-TestLinuxLink $backslash

  $hop = Join-Path $c.Build "hop"
  [void] [IO.File]::CreateSymbolicLink($hop, "sub/deep")
  $via = Join-Path $c.Build "via"
  [void] [IO.File]::CreateSymbolicLink($via, "hop/../a.txt")
  # test(1) -e follows the link in the kernel (.NET File.Exists falls back to lstat for a broken link).
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/test" @("-e", (Join-Path $c.Build "a.txt")) -AllowedExitCodes @(0, 1)).ExitCode 0 "instrument: the lexical target exists"
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/test" @("-e", $via) -AllowedExitCodes @(0, 1)).ExitCode 1 "instrument: the kernel's target of the same link does not"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "link_target_spelling_unsupported" "'..' after a name refuses"
  Remove-TestLinuxLink $via
  [void] [IO.File]::CreateSymbolicLink($via, "../build/a.txt")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "leading '..' components are admitted"
  Remove-TestLinuxLink $via

  $modules = Join-Path $c.Fixture.Worktree "node_modules"
  [void] [IO.Directory]::CreateDirectory($modules)
  $fileLink = Join-Path $modules "pkg-file"
  [void] [IO.File]::CreateSymbolicLink($fileLink, "../packages/pkg/sentinel.txt")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c @("build", "node_modules")) "tracked_tree_target_not_ordinary" "a link to a tracked file refuses"
  Remove-TestLinuxLink $fileLink
  [void] [IO.File]::CreateSymbolicLink((Join-Path $modules "pkg"), "../packages/pkg")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c @("build", "node_modules")) "none" "a link to a tracked directory is admitted"

  $hop2 = Join-Path $c.Build "hop2"
  [void] [IO.File]::CreateSymbolicLink($hop2, "sub")
  $dangling = Join-Path $c.Build "sub/dangling"
  [void] [IO.File]::CreateSymbolicLink($dangling, "../hop2/missing")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c @("build", "node_modules")) "dangling_prefix_not_directory" "an absent target under a link prefix refuses (a Linux link is not a directory no-follow)"
  Remove-TestLinuxLink $dangling
  [void] [IO.File]::CreateSymbolicLink($dangling, "../missing/child")
  Assert-TestEqual (Get-TestLinuxRefusalReason $c @("build", "node_modules")) "none" "an absent target under an ordinary prefix is admitted"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c @("build", "node_modules")
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L20 Linux ordinary user: packaged copies refuse a bad layout, wrong pool, dirt, hidden index, denial and immutability, then remove" -Platform Linux {
  Assert-TestLinuxRoot
  $uid = "65534"
  $case = Join-Path $script:FixtureRoot "l20-user"
  $userHome = Join-Path $case "home"
  [void] [IO.Directory]::CreateDirectory($userHome)
  $traverse = Invoke-TestProcess "/usr/bin/setpriv" @("--reuid=$uid", "--regid=$uid", "--clear-groups", "--", "/usr/bin/test", "-x", $case) $script:ScratchBase
  Assert-TestEqual $traverse.ExitCode 0 "the fixture parent is traversable by uid $uid (run the suite under a world-traversable root such as /var/tmp)"
  $layout = New-TestLayout $case
  $publicUnlink = New-TestPublicUnlinkProgramCopy $case $layout
  $publicCleanup = Join-Path (Split-Path -Parent $publicUnlink) "cleanup-public-fixture.ps1"
  $child = Join-Path $case "user-child.ps1"
  [IO.File]::WriteAllText($child, @'
param([string] $Phase, [string] $Case, [string] $Pool, [string] $Cleanup, [string] $Unlink, [string] $Holder, [string] $Git)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$pwsh = [Environment]::ProcessPath
$mapPath = Join-Path $Case "map.json"
function Invoke-ChildGit {
  param([string[]] $Arguments)
  $output = & $Git @Arguments 2>&1
  if ($LASTEXITCODE -ne 0) { throw ("git " + ($Arguments -join " ") + " failed: " + (($output | ForEach-Object { [string] $_ }) -join " ")) }
  return (($output | ForEach-Object { [string] $_ }) -join "`n")
}
function Invoke-ChildProgram {
  param([string] $Name, [string[]] $Arguments)
  $start = [Diagnostics.ProcessStartInfo]::new($pwsh)
  foreach ($argument in (@("-NoLogo", "-NoProfile", "-NonInteractive", "-File") + $Arguments)) { $start.ArgumentList.Add($argument) }
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $start.UseShellExecute = $false
  $start.WorkingDirectory = $Case
  $process = [Diagnostics.Process]::Start($start)
  $stdout = $process.StandardOutput.ReadToEndAsync()
  $stderr = $process.StandardError.ReadToEndAsync()
  $process.WaitForExit()
  $lines = @($stdout.GetAwaiter().GetResult() -split "\r?\n" | Where-Object Length -gt 0)
  $json = if ($lines.Count -eq 1) { $lines[0] | ConvertFrom-Json } else { $null }
  [Console]::Out.WriteLine(([ordered]@{ case = $Name; exit = $process.ExitCode; lines = $lines.Count; json = $json; stderr = $stderr.GetAwaiter().GetResult() } | ConvertTo-Json -Compress -Depth 8))
}
if ($Phase -eq "setup") {
  $repo = Join-Path $Case "primary"
  [void] (Invoke-ChildGit @("init", "-q", "-b", "main", $repo))
  [void] (Invoke-ChildGit @("-C", $repo, "config", "user.email", "cp019@example.invalid"))
  [void] (Invoke-ChildGit @("-C", $repo, "config", "user.name", "CP019 Test"))
  [IO.File]::WriteAllText((Join-Path $repo "tracked.txt"), "baseline`n")
  [IO.File]::WriteAllText((Join-Path $repo ".gitignore"), "build/`n")
  [void] (Invoke-ChildGit @("-C", $repo, "add", "--", "."))
  [void] (Invoke-ChildGit @("-C", $repo, "commit", "-q", "-m", "baseline"))
  $map = [ordered]@{}
  foreach ($name in @("layout", "outside", "dirty", "hidden", "denied", "immutable", "success")) {
    $worktree = if ($name -eq "outside") { Join-Path $Case "outside-pool/worktree" } else { Join-Path $Pool "project/$name/worktree" }
    [void] (Invoke-ChildGit @("-C", $repo, "worktree", "add", "-q", "-b", $name, $worktree))
    [void] [IO.Directory]::CreateDirectory((Join-Path $worktree "build/sub/deep"))
    [IO.File]::WriteAllText((Join-Path $worktree "build/sub/deep/f.txt"), "generated")
    [IO.File]::WriteAllText((Join-Path $worktree "build/a.txt"), "a")
    $map[$name] = [ordered]@{ path = $worktree; head = (Invoke-ChildGit @("-C", $worktree, "rev-parse", "HEAD")).Trim() }
  }
  [IO.File]::WriteAllText($mapPath, ($map | ConvertTo-Json -Compress -Depth 4))
  exit 0
}
$map = [IO.File]::ReadAllText($mapPath) | ConvertFrom-Json
function Invoke-ChildCleanup {
  param([string] $Name)
  $entry = $map.$Name
  Invoke-ChildProgram $Name @($Cleanup, "-WorktreePath", $entry.path, "-ExpectedHead", $entry.head, "-GeneratedRoot", "build")
}
$queue = Join-Path $Pool ".cleanup"
[IO.File]::WriteAllText($queue, "not the lock directory")
Invoke-ChildCleanup "layout"
[IO.File]::Delete($queue)
Invoke-ChildCleanup "outside"
[IO.File]::AppendAllText((Join-Path $map.dirty.path "tracked.txt"), "dirt`n")
Invoke-ChildCleanup "dirty"
[void] (Invoke-ChildGit @("-C", $map.hidden.path, "update-index", "--skip-worktree", "tracked.txt"))
Invoke-ChildCleanup "hidden"
$deniedDirectory = Join-Path $map.denied.path "build/sub/deep"
& /usr/bin/chmod 0555 $deniedDirectory
Invoke-ChildCleanup "denied"
& /usr/bin/chmod 0755 $deniedDirectory
Invoke-ChildCleanup "immutable"
Invoke-ChildCleanup "success"
$link = Join-Path $map.denied.path "rootlink"
[void] [IO.File]::CreateSymbolicLink($link, $Case)
Invoke-ChildProgram "unlink" @($Unlink, "-WorktreePath", $map.denied.path, "-LinkName", "rootlink")
Invoke-ChildProgram "holder" @($Holder, "-WorktreePath", $map.denied.path, "-WorkspaceRoot", $Case)
exit 0
'@, [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestLinuxTool "/usr/bin/chown" @("-R", "${uid}:${uid}", $case))
  $runChild = {
    param([string] $Phase)
    return Invoke-TestProcess "/usr/bin/setpriv" @(
      "--reuid=$uid", "--regid=$uid", "--clear-groups", "--",
      $script:PwshPath, "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $child,
      "-Phase", $Phase, "-Case", $case, "-Pool", $layout.PoolRoot, "-Cleanup", $publicCleanup,
      "-Unlink", $publicUnlink, "-Holder", $script:HolderReporterPath, "-Git", $script:GitPath
    ) $case -Environment @{ HOME = $userHome }
  }

  $setup = & $runChild "setup"
  Assert-TestEqual $setup.ExitCode 0 "the ordinary user builds its own repository and checkouts: $($setup.Stderr.Trim())"
  $map = [IO.File]::ReadAllText((Join-Path $case "map.json")) | ConvertFrom-Json
  $immutableFile = Join-Path $map.immutable.path "build/a.txt"
  [void] (Invoke-TestLinuxTool "/usr/bin/chattr" @("+i", $immutableFile))
  try {
    $run = & $runChild "run"
  } finally {
    [void] (Invoke-TestLinuxTool "/usr/bin/chattr" @("-i", $immutableFile))
  }
  Assert-TestEqual $run.ExitCode 0 "the ordinary-user run completes: $($run.Stderr.Trim())"
  $results = @{}
  foreach ($line in @($run.Stdout -split "\r?\n" | Where-Object Length -gt 0)) {
    $item = $line | ConvertFrom-Json
    $results[[string] $item.case] = $item
  }
  foreach ($name in @("layout", "outside", "dirty", "hidden", "denied", "immutable", "success", "unlink", "holder")) {
    Assert-TestTrue $results.ContainsKey($name) "the ordinary-user run reported $name"
    Assert-TestEqual ([int] $results[$name].lines) 1 "$name writes exactly one stdout object"
  }
  $expected = [ordered]@{
    layout = @("refused", 20, "ordinary directory")
    outside = @("refused", 20, "pool")
    dirty = @("refused", 20, "modified")
    hidden = @("refused", 20, "skip-worktree")
    denied = @("review", 20, "Linux errno 13")
    immutable = @("refused", 20, "read-only")
    success = @("removed", 0, "removed")
    unlink = @("removed", 0, "unlinked")
  }
  foreach ($item in $expected.GetEnumerator()) {
    $observed = $results[$item.Key]
    Assert-TestEqual ([string] $observed.json.outcome) $item.Value[0] "ordinary user: $($item.Key) outcome"
    Assert-TestEqual ([int] $observed.exit) $item.Value[1] "ordinary user: $($item.Key) exit"
    Assert-TestTrue ([string] $observed.json.message).Contains($item.Value[2]) "ordinary user: $($item.Key) message names '$($item.Value[2])': $($observed.json.message)"
  }
  Assert-TestTrue ([IO.File]::Exists((Join-Path $map.denied.path "build/sub/deep/f.txt"))) "the denied probe deleted nothing"
  Assert-TestTrue ([IO.File]::Exists($immutableFile) -and [IO.File]::Exists((Join-Path $map.immutable.path "build/sub/deep/f.txt"))) "the immutable refusal deleted nothing"
  Assert-TestTrue (-not [IO.Directory]::Exists($map.success.path)) "the ordinary user's clean checkout is removed"
  Assert-TestTrue ([IO.File]::Exists($layout.LockPath)) "the ordinary user's layout holds the lock"
  foreach ($directory in @($layout.PendingRoot, $layout.CompletedRoot, $layout.ReviewRoot)) {
    Assert-TestTrue (-not [IO.Directory]::Exists($directory)) "no queue directory exists: $directory"
  }
  Assert-TestTrue (-not (Test-CleanupPathExists (Join-Path $map.denied.path "rootlink"))) "the ordinary user's root link is unlinked"
  Assert-TestEqual ([string] $results["holder"].json.result) "scanned" "the ordinary user's holder scan completes"
  Assert-TestEqual ([string] $results["holder"].json.inspection.handles.state) "incomplete" "without root, other users' descriptors are unreadable, so the descriptor scan is reported incomplete"
}

function Get-TestLockedRegistrationPaths {
  param([Parameter(Mandatory)] [string] $CommonGitDir)

  $text = (Invoke-TestGit @("-c", "core.ignorecase=false", "--git-dir", $CommonGitDir, "worktree", "list", "--porcelain", "-z")).Stdout
  # ConvertFrom-CleanupWorktreeList returns its array as one pipeline object; enumerate it.
  $records = ConvertFrom-CleanupWorktreeList $text
  return @(foreach ($record in $records) { if ($record.Locked) { [string] $record.Path } })
}

function Get-TestGitWorktreeSelection {
  # The worktree Git selects for $Path: lock it, read which registration is locked, then
  # unlock exactly that one. -ThroughProgram runs the lock through the program's own Git call.
  param(
    [Parameter(Mandatory)] [string] $CommonGitDir,
    [Parameter(Mandatory)] [string] $Path,
    [switch] $ThroughProgram
  )

  Assert-TestEqual @(Get-TestLockedRegistrationPaths $CommonGitDir).Count 0 "no registration is locked before the selection probe"
  $arguments = @("--git-dir", $CommonGitDir, "worktree", "lock", "--reason", "hl-selection-probe", $Path)
  $lock = if ($ThroughProgram) { Invoke-CleanupGit -Arguments $arguments } else { Invoke-TestGit $arguments }
  Assert-TestEqual $lock.ExitCode 0 "the selection probe locks a registration: $($lock.Stderr)"
  $locked = @(Get-TestLockedRegistrationPaths $CommonGitDir)
  Assert-TestEqual $locked.Count 1 "the selection probe locked exactly one registration"
  [void] (Invoke-TestGit @("-c", "core.ignorecase=false", "--git-dir", $CommonGitDir, "worktree", "unlock", $locked[0]))
  return $locked[0]
}

Invoke-CleanupTestCase "L21 Linux core.ignoreCase cannot make Git remove a case twin: Git calls pin it false and a twin registration refuses" -Platform Linux {
  $originalHome = $env:HOME
  foreach ($scope in @("repository", "global")) {
    try {
      $c = New-TestLinuxCase "l21-$scope"
      $control = New-TestLinuxCase "l21-$scope-control"
      # Checkouts are added before the setting is on: Git itself refuses to add a case twin then.
      $branchDirectory = [IO.Path]::GetDirectoryName($c.Fixture.Worktree)
      $twin = Join-Path ([IO.Path]::GetDirectoryName($branchDirectory)) ("C" + [IO.Path]::GetFileName($branchDirectory).Substring(1)) "worktree"
      Assert-TestTrue (-not [string]::Equals($twin, $c.Fixture.Worktree, [StringComparison]::Ordinal) -and [string]::Equals($twin, $c.Fixture.Worktree, [StringComparison]::OrdinalIgnoreCase)) "the twin path differs from the fixture only in case"
      [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($twin))
      [void] (Invoke-TestGit @("-C", $c.Fixture.Repository, "worktree", "add", "-b", "twin-$scope", $twin))
      [void] [IO.Directory]::CreateDirectory((Join-Path $twin "build"))
      [IO.File]::WriteAllText((Join-Path $twin "build/keep.txt"), "twin generated", [Text.UTF8Encoding]::new($false))
      $twinHead = (Invoke-TestGit @("-C", $twin, "rev-parse", "HEAD")).Stdout.Trim()
      Assert-TestEqual $twinHead $c.Fixture.Head "the twins share one HEAD, so ExpectedHead cannot tell them apart"
      $controlDirectory = [IO.Path]::GetDirectoryName($control.Fixture.Worktree)
      $peer = Join-Path ([IO.Path]::GetDirectoryName($controlDirectory)) ("C" + [IO.Path]::GetFileName($controlDirectory).Substring(1) + "-peer") "worktree"
      [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($peer))
      [void] (Invoke-TestGit @("-C", $control.Fixture.Repository, "worktree", "add", "-b", "peer-$scope", $peer))
      [void] [IO.Directory]::CreateDirectory((Join-Path $peer "build"))
      [IO.File]::WriteAllText((Join-Path $peer "build/keep.txt"), "peer generated", [Text.UTF8Encoding]::new($false))

      if ($scope -eq "repository") {
        foreach ($fixture in @($c.Fixture, $control.Fixture)) {
          [void] (Invoke-TestGit @("-C", $fixture.Repository, "config", "core.ignorecase", "true"))
        }
      } else {
        $userHome = Join-Path $c.Case "home"
        [void] [IO.Directory]::CreateDirectory($userHome)
        [IO.File]::WriteAllText((Join-Path $userHome ".gitconfig"), "[core]`n`tignorecase = true`n", [Text.UTF8Encoding]::new($false))
        $env:HOME = $userHome
        Assert-TestEqual (Invoke-TestGit @("-C", $c.Fixture.Repository, "config", "--show-scope", "--get", "core.ignorecase")).Stdout.Trim() "global`ttrue" "instrument: only the global setting turns case folding on"
      }

      # Git takes the first case-equal registration in directory order; submit the one that is not first.
      $first = Get-TestGitWorktreeSelection $c.Fixture.CommonGitDir $c.Fixture.Worktree
      $submitted = if ([string]::Equals($first, $c.Fixture.Worktree, [StringComparison]::Ordinal)) { $twin } else { $c.Fixture.Worktree }
      $other = if ([string]::Equals($submitted, $twin, [StringComparison]::Ordinal)) { $c.Fixture.Worktree } else { $twin }
      Assert-TestEqual (Get-TestGitWorktreeSelection $c.Fixture.CommonGitDir $submitted) $other "instrument ($scope): without the pin, Git selects the twin for the submitted path"
      Assert-TestEqual (Get-TestGitWorktreeSelection $c.Fixture.CommonGitDir $submitted -ThroughProgram) $submitted "the program's Git calls select the submitted path itself ($scope)"

      Initialize-CleanupLayout $c.Layout
      $reason = "none"
      try {
        [void] (Get-CleanupValidatedSubmission $c.Layout $submitted $c.Fixture.Head @("build"))
      } catch [Acf.WorktreeCleanup.RefusalException] {
        $reason = [string] $_.Exception.ReasonCode
      }
      Assert-TestEqual $reason "ambiguous_registration" "a registration equal to the target ignoring case refuses ($scope)"
      $result = Invoke-TestLinuxCleanup $c -WorktreePath $submitted
      Assert-TestEqual $result.Outcome "refused" "cleanup of a twinned checkout refuses ($scope)"
      $listing = (Invoke-TestGit @("-c", "core.ignorecase=false", "--git-dir", $c.Fixture.CommonGitDir, "worktree", "list", "--porcelain")).Stdout
      foreach ($path in @($submitted, $other)) {
        Assert-TestTrue ([IO.Directory]::Exists($path)) "both twins remain ($scope): $path"
        Assert-TestTrue $listing.Contains("worktree $path`n") "both registrations remain ($scope): $path"
      }
      Assert-TestTrue ([IO.File]::Exists((Join-Path $twin "build/keep.txt"))) "the twin's ignored file remains ($scope)"
      Assert-TestTrue ([IO.File]::Exists((Join-Path $c.Build "sub/deep/f.txt"))) "the fixture's generated content remains ($scope)"

      # Control: the same setting and a peer that differs in case and more, so it is not case-equal.
      Assert-TestEqual (Get-TestGitWorktreeSelection $control.Fixture.CommonGitDir $control.Fixture.Worktree) $control.Fixture.Worktree "instrument ($scope): with no twin, unpinned Git selects the control itself"
      $before = Get-TestRepositorySnapshot $control.Fixture
      $removed = Invoke-TestLinuxCleanup $control
      Assert-TestRemovedAndPreserved $control.Fixture $before $removed
      $peerListing = (Invoke-TestGit @("--git-dir", $control.Fixture.CommonGitDir, "worktree", "list", "--porcelain")).Stdout
      Assert-TestTrue ($peerListing.Contains("worktree $peer`n") -and [IO.File]::Exists((Join-Path $peer "build/keep.txt"))) "the non-twin peer, its ignored file and its registration remain ($scope)"
    } finally {
      $env:HOME = $originalHome
    }
  }
}

Invoke-CleanupTestCase "L22 Linux link spelling compares components ordinally, and a trailing separator needs a directory" -Platform Linux {
  foreach ($spelling in @("$([char] 0x200B)/../a.txt", "$([char] 0x00AD)/../a.txt")) {
    $code = "none"
    try { Assert-CleanupLinuxLinkTargetSpelling $spelling } catch [Acf.WorktreeCleanup.RefusalException] { $code = $_.Exception.ReasonCode }
    Assert-TestEqual $code "link_target_spelling_unsupported" "'..' after a name made only of ignorable characters refuses"
  }
  foreach ($spelling in @("../a.txt", "./a.txt", "a.txt", "sub//deep/")) {
    Assert-CleanupLinuxLinkTargetSpelling $spelling
  }

  $c = New-TestLinuxCase "l22"
  $zero = Join-Path $c.Build "zero-width"
  [void] [IO.File]::CreateSymbolicLink($zero, "$([char] 0x200B)/../a.txt")
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/test" @("-e", $zero) -AllowedExitCodes @(0, 1)).ExitCode 1 "instrument: the kernel cannot resolve a link through an absent zero-width name"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "link_target_spelling_unsupported" "the zero-width spelling refuses in a real plan"
  Remove-TestLinuxLink $zero

  foreach ($spelling in @("a.txt/", "a.txt/.", "a.txt//")) {
    $fileSlash = Join-Path $c.Build "file-slash"
    [void] [IO.File]::CreateSymbolicLink($fileSlash, $spelling)
    Assert-TestEqual ([IO.FileInfo]::new($fileSlash).LinkTarget) $spelling "instrument: the link keeps its raw spelling '$spelling'"
    Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/test" @("-e", $fileSlash) -AllowedExitCodes @(0, 1)).ExitCode 1 "instrument: the kernel cannot resolve '$spelling'"
    Assert-TestEqual (Get-TestLinuxRefusalReason $c) "link_target_spelling_unsupported" "'$spelling' after a regular file refuses"
    Remove-TestLinuxLink $fileSlash
  }
  $dirSlash = Join-Path $c.Build "dir-slash"
  [void] [IO.File]::CreateSymbolicLink($dirSlash, "sub/")
  $missingSlash = Join-Path $c.Build "missing-slash"
  [void] [IO.File]::CreateSymbolicLink($missingSlash, "missing/")
  Assert-TestEqual (Invoke-TestLinuxTool "/usr/bin/test" @("-d", $dirSlash) -AllowedExitCodes @(0, 1)).ExitCode 0 "instrument: the kernel resolves 'sub/' to the directory"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "none" "a trailing separator after a directory, or an absent name, is admitted"

  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "L23 Linux holder links: a denied readlink is unreadable (counted incomplete), a vanished one is gone" -Platform Linux {
  Assert-TestLinuxRoot
  $ast = [Management.Automation.Language.Parser]::ParseFile($script:HolderReporterPath, [ref] $null, [ref] $null)
  $definition = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq "Get-HolderLinuxLinkTarget" }, $true)
  Assert-TestTrue ($null -ne $definition) "the reporter defines Get-HolderLinuxLinkTarget"
  $case = Join-Path $script:FixtureRoot "l23"
  [void] [IO.Directory]::CreateDirectory($case)
  $child = Join-Path $case "links-child.ps1"
  [IO.File]::WriteAllText($child, ($definition.Extent.Text + "`n" + @'
$own = Get-HolderLinuxLinkTarget '/proc/self/cwd'
[Console]::Out.WriteLine(([ordered]@{
  cwd_of_pid_1 = (Get-HolderLinuxLinkTarget '/proc/1/cwd').State
  fd_of_pid_1 = (Get-HolderLinuxLinkTarget '/proc/1/fd/0').State
  own_state = $own.State
  own_target = $own.Target
  gone = (Get-HolderLinuxLinkTarget '/proc/2147483647/cwd').State
} | ConvertTo-Json -Compress))
'@), [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestLinuxTool "/usr/bin/chown" @("-R", "65534:65534", $case))
  $run = Invoke-TestProcess "/usr/bin/setpriv" @("--reuid=65534", "--regid=65534", "--clear-groups", "--", $script:PwshPath, "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $child) $case
  Assert-TestEqual $run.ExitCode 0 "the ordinary-user link probe runs: $($run.Stderr.Trim())"
  $observed = Get-TestSingleJsonLine $run.Stdout "the ordinary-user link probe"
  Assert-TestEqual ([string] $observed.cwd_of_pid_1) "unreadable" "another user's cwd link exists but cannot be read"
  Assert-TestEqual ([string] $observed.fd_of_pid_1) "unreadable" "another user's descriptor link cannot be read"
  Assert-TestEqual ([string] $observed.own_state) "read" "the user's own cwd link is read"
  Assert-TestEqual ([string] $observed.own_target) $case "the user's own cwd link names its directory"
  Assert-TestEqual ([string] $observed.gone) "gone" "a link of an absent process is gone, not unreadable"

  # Root can read the same link, so 'unreadable' above is a permission result, not a path property.
  . ([scriptblock]::Create($definition.Extent.Text))
  Assert-TestEqual (Get-HolderLinuxLinkTarget "/proc/1/cwd").State "read" "root reads the cwd link of process 1"
}

# --- The installation's pool-root file (both platforms unless marked) ---

function New-TestPoolRootCase {
  # An existing pool, a fixture pool-root file in a folder beside it, and unless -NoFixture
  # one linked checkout in the pool with an ignored build/ root.
  param(
    [Parameter(Mandatory)] [string] $Name,
    [switch] $NoFixture
  )

  $case = Join-Path $script:FixtureRoot $Name
  $layout = New-TestLayout $case
  $file = New-TestPoolRootFile (Join-Path $case "config") $layout.PoolRoot
  $fixture = $null
  if (-not $NoFixture) {
    $fixture = New-TestRepository $case $layout
    [void] [IO.Directory]::CreateDirectory((Join-Path $fixture.Worktree "build" "sub"))
    [IO.File]::WriteAllText((Join-Path $fixture.Worktree "build" "sub" "a.txt"), "generated", [Text.UTF8Encoding]::new($false))
  }
  return [pscustomobject]@{ Case = $case; Layout = $layout; File = $file; Fixture = $fixture }
}

function Get-TestPoolRootReasonFor {
  # Writes one pool_root value into a fresh fixture file and returns the layout seam's reason.
  param(
    [Parameter(Mandatory)] [string] $Folder,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $PoolRoot
  )

  return Get-TestPoolRootReason (New-TestPoolRootFile $Folder $PoolRoot)
}

function Invoke-TestPublicCleanup {
  param(
    [Parameter(Mandatory)] [string] $Program,
    [Parameter(Mandatory)] [psobject] $Fixture
  )

  return Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
    ('& "{0}" -WorktreePath "{1}" -ExpectedHead "{2}" -GeneratedRoot @("build"); exit $LASTEXITCODE' -f $Program, $Fixture.Worktree, $Fixture.Head)) $script:ScratchBase
}

Invoke-CleanupTestCase "PoolRoot 01 an absent pool-root file refuses pool_root_unconfigured, exit 20, naming the file and creating nothing" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr01"
  $absent = Join-Path $c.Case "absent-config" "pool-root.json"
  $cleanup = New-TestPublicProgramCopy (Join-Path $c.Case "absent-copy") $c.Layout -PoolRootFile $absent
  $unlink = New-TestPublicUnlinkProgramCopy (Join-Path $c.Case "absent-unlink") $c.Layout -PoolRootFile $absent
  $before = Get-TestDirectoryTreeSnapshot $c.Case

  $runs = [ordered]@{
    cleanup = Invoke-TestPublicCleanup $cleanup $c.Fixture
    unlink = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $unlink, "-WorktreePath", $c.Fixture.Worktree, "-LinkName", "node_modules") $script:ScratchBase
  }
  if ($script:TestOnWindows) {
    $runs["drain"] = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $cleanup, "-Drain") $script:ScratchBase
  }
  foreach ($run in $runs.GetEnumerator()) {
    Assert-TestEqual $run.Value.ExitCode 20 "$($run.Key) exits 20 without a pool-root file"
    $json = Get-TestSingleJsonLine $run.Value.Stdout "$($run.Key) without a pool-root file"
    Assert-TestEqual ([string] $json.outcome) "refused" "$($run.Key) refuses without a pool-root file"
    Assert-TestTrue ([string] $json.message).StartsWith("pool_root_unconfigured: ", [StringComparison]::Ordinal) "$($run.Key) names the reason: $($json.message)"
    Assert-TestTrue ([string] $json.message).Contains($absent) "$($run.Key) names the expected file"
  }
  Assert-TestEqual (Get-TestDirectoryTreeSnapshot $c.Case) $before "no refusal created a file or directory"
  Assert-TestTrue (-not [IO.Directory]::Exists($c.Layout.QueueRoot)) "no queue or lock was created"
  Assert-TestTrue ([IO.Directory]::Exists((Join-Path $c.Fixture.Worktree "build"))) "the checkout is untouched"
  Assert-TestEqual (Get-TestPoolRootReason $absent) "pool_root_unconfigured" "the seam gives the same reason"

  # Confusable: the same copy once the file exists removes the checkout.
  [void] (New-TestPoolRootFile ([IO.Path]::GetDirectoryName($absent)) $c.Layout.PoolRoot)
  $removed = Invoke-TestPublicCleanup $cleanup $c.Fixture
  Assert-TestEqual $removed.ExitCode 0 "with the file present the same copy removes: $($removed.Stdout.Trim())"
  Assert-TestEqual (Get-TestSingleJsonLine $removed.Stdout "configured cleanup").outcome "removed" "configured cleanup outcome"
  Assert-TestTrue (-not [IO.Directory]::Exists($c.Fixture.Worktree)) "the checkout is removed"
}

Invoke-CleanupTestCase "PoolRoot 02 file contents: strict JSON, exact members, schema 2, at most 4 KB, UTF-8 without a byte-order mark" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr02" -NoFixture
  $root = ConvertTo-Json -InputObject $c.Layout.PoolRoot -Compress
  $git = ConvertTo-Json -InputObject $script:GitPath -Compress
  $utf8 = [Text.UTF8Encoding]::new($false)
  $cases = [ordered]@{
    "valid compact" = @(('{"schema":2,"pool_root":' + $root + ',"git":' + $git + '}'), "none")
    "valid reordered, pretty and trailing newline" = @(("{`n  `"git`": " + $git + ",`n  `"pool_root`": " + $root + ",`n  `"schema`": 2`n}`n"), "none")
    "missing brace" = @(('{"schema":2,"pool_root":' + $root + ',"git":' + $git), "pool_root_file_malformed")
    "trailing comma" = @(('{"schema":2,"pool_root":' + $root + ',"git":' + $git + ',}'), "pool_root_file_malformed")
    "comment" = @(('// root' + "`n" + '{"schema":2,"pool_root":' + $root + ',"git":' + $git + '}'), "pool_root_file_malformed")
    "two values" = @(('{"schema":2,"pool_root":' + $root + ',"git":' + $git + '}{}'), "pool_root_file_malformed")
    "array" = @(('[{"schema":2,"pool_root":' + $root + ',"git":' + $git + '}]'), "pool_root_file_malformed")
    "empty" = @("", "pool_root_file_malformed")
    "extra member" = @(('{"schema":2,"pool_root":' + $root + ',"git":' + $git + ',"other":1}'), "pool_root_file_members")
    "duplicate member" = @(('{"schema":2,"pool_root":' + $root + ',"git":' + $git + ',"git":' + $git + '}'), "pool_root_file_members")
    "missing git" = @(('{"schema":2,"pool_root":' + $root + '}'), "pool_root_file_members")
    "missing pool_root" = @(('{"schema":2,"git":' + $git + '}'), "pool_root_file_members")
    "case-variant member" = @(('{"Schema":2,"pool_root":' + $root + ',"git":' + $git + '}'), "pool_root_file_members")
    "pool_root not a string" = @(('{"schema":2,"pool_root":5,"git":' + $git + '}'), "pool_root_file_members")
    "git not a string" = @(('{"schema":2,"pool_root":' + $root + ',"git":null}'), "pool_root_file_members")
    "schema 1, the format before Git was recorded" = @(('{"schema":1,"pool_root":' + $root + '}'), "pool_root_file_outdated")
    "schema 1 with a git member" = @(('{"schema":1,"pool_root":' + $root + ',"git":' + $git + '}'), "pool_root_file_outdated")
    "schema 3" = @(('{"schema":3,"pool_root":' + $root + ',"git":' + $git + '}'), "pool_root_file_schema")
    "schema as a string" = @(('{"schema":"2","pool_root":' + $root + ',"git":' + $git + '}'), "pool_root_file_schema")
    "schema 2.0" = @(('{"schema":2.0,"pool_root":' + $root + ',"git":' + $git + '}'), "pool_root_file_schema")
  }
  foreach ($item in $cases.GetEnumerator()) {
    [IO.File]::WriteAllText($c.File, [string] $item.Value[0], $utf8)
    Assert-TestEqual (Get-TestPoolRootReason $c.File) $item.Value[1] "pool-root file contents: $($item.Key)"
  }
  # A schema-1 file names the command that records Git, with its own root.
  [IO.File]::WriteAllText($c.File, ('{"schema":1,"pool_root":' + $root + '}'), $utf8)
  $outdated = $null
  try { [void] (Get-CleanupConfiguredLayout -PoolRootFile $c.File) } catch [Acf.WorktreeCleanup.RefusalException] { $outdated = $_.Exception.Message }
  Assert-TestTrue ($null -ne $outdated -and $outdated.StartsWith("pool_root_file_outdated: ", [StringComparison]::Ordinal)) "schema 1 refuses as outdated: $outdated"
  Assert-TestTrue ($outdated.Contains(('scripts/set-pool-root.ps1 -PoolRoot "{0}" -Replace' -f $c.Layout.PoolRoot))) "the refusal names the setup command with the file's own root: $outdated"

  $compact = $utf8.GetBytes('{"schema":2,"pool_root":' + $root + ',"git":' + $git + '}')
  $atLimit = [byte[]]::new(4096)
  [Array]::Copy($compact, $atLimit, $compact.Length)
  for ($index = $compact.Length; $index -lt 4096; $index++) { $atLimit[$index] = 32 }
  [IO.File]::WriteAllBytes($c.File, $atLimit)
  Assert-TestEqual (Get-TestPoolRootReason $c.File) "none" "a file of exactly 4096 bytes is accepted"
  [IO.File]::WriteAllBytes($c.File, [byte[]] ($atLimit + [byte] 32))
  Assert-TestEqual (Get-TestPoolRootReason $c.File) "pool_root_file_too_large" "a file of 4097 bytes refuses"

  [IO.File]::WriteAllBytes($c.File, [byte[]] (@([byte] 0xEF, [byte] 0xBB, [byte] 0xBF) + $compact))
  Assert-TestEqual (Get-TestPoolRootReason $c.File) "pool_root_file_malformed" "a byte-order mark refuses"
  $bad = $utf8.GetBytes('{"schema":2,"git":' + $git + ',"pool_root":"' + $c.Layout.PoolRoot.Replace("\", "\\"))
  [IO.File]::WriteAllBytes($c.File, [byte[]] ($bad + [byte] 0xFF + $utf8.GetBytes('"}')))
  Assert-TestEqual (Get-TestPoolRootReason $c.File) "pool_root_file_not_utf8" "an invalid UTF-8 byte refuses"

  # Confusable: raw non-ASCII UTF-8 in a valid path is accepted.
  $accented = Join-Path $c.Case ("p" + [char] 0x00E9 + "-pool")
  [void] [IO.Directory]::CreateDirectory($accented)
  [IO.File]::WriteAllBytes($c.File, $utf8.GetBytes('{"schema":2,"git":' + $git + ',"pool_root":"' + $accented.Replace("\", "\\") + '"}'))
  Assert-TestEqual (Get-TestPoolRootReason $c.File) "none" "a raw UTF-8 path is accepted"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $c.File).PoolRoot $accented "the accepted root is the decoded path"
}

Invoke-CleanupTestCase "PoolRoot 03 file placement: no link in its path, not a link itself, outside every repository, apart from the root" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr03" -NoFixture
  $pool = $c.Layout.PoolRoot
  Assert-TestEqual (Get-TestPoolRootReason $c.File) "none" "the ordinary placement is accepted"

  # The file is a link (a directory junction on Windows, where a file link needs elevation).
  $linkFolder = Join-Path $c.Case "cfg-link"
  [void] [IO.Directory]::CreateDirectory($linkFolder)
  $linkFile = Join-Path $linkFolder "pool-root.json"
  if ($script:TestOnWindows) {
    [void] (New-Item -ItemType Junction -Path $linkFile -Target (Join-Path $c.Case "config"))
  } else {
    [void] [IO.File]::CreateSymbolicLink($linkFile, $c.File)
  }
  Assert-TestEqual (Get-TestPoolRootReason $linkFile) "pool_root_file_not_ordinary" "a link standing as the file refuses"

  # A link in the file's path; the real folder behind it is accepted directly.
  $realFolder = Join-Path $c.Case "cfg-real"
  $real = New-TestPoolRootFile $realFolder $pool
  $aliasFolder = Join-Path $c.Case "cfg-alias"
  if ($script:TestOnWindows) {
    [void] (New-Item -ItemType Junction -Path $aliasFolder -Target $realFolder)
  } else {
    [void] [IO.File]::CreateSymbolicLink($aliasFolder, $realFolder)
  }
  Assert-TestEqual (Get-TestPoolRootReason (Join-Path $aliasFolder "pool-root.json")) "pool_root_file_link_in_path" "a link in the file's path refuses"
  Assert-TestEqual (Get-TestPoolRootReason $real) "none" "the real folder is accepted"

  # Inside a working tree, beneath a gitfile, inside a Git directory, inside a bare repository.
  $wtHost = Join-Path $c.Case "wt-host"
  [void] (Invoke-TestGit @("init", "-q", $wtHost))
  $gitfileHost = Join-Path $c.Case "gitfile-host"
  [void] [IO.Directory]::CreateDirectory($gitfileHost)
  [IO.File]::WriteAllText((Join-Path $gitfileHost ".git"), "gitdir: elsewhere`n", [Text.UTF8Encoding]::new($false))
  $bare = Join-Path $c.Case "bare.git"
  [void] (Invoke-TestGit @("init", "-q", "--bare", $bare))
  foreach ($folder in @((Join-Path $wtHost "cfg"), (Join-Path $gitfileHost "deep" "cfg"), (Join-Path $wtHost ".git" "cfg"), (Join-Path $bare "cfg"))) {
    Assert-TestEqual (Get-TestPoolRootReasonFor $folder $pool) "pool_root_file_in_repository" "a file folder inside a repository refuses: $folder"
  }
  # Confusable: a repository beside the folder, a .github folder and a lone HEAD above it are not repositories.
  $notHost = Join-Path $c.Case "not-host"
  [void] [IO.Directory]::CreateDirectory((Join-Path $notHost ".github"))
  [IO.File]::WriteAllText((Join-Path $notHost "HEAD"), "ref: refs/heads/main`n", [Text.UTF8Encoding]::new($false))
  [void] (Invoke-TestGit @("init", "-q", (Join-Path $notHost "sibling-repo")))
  Assert-TestEqual (Get-TestPoolRootReasonFor (Join-Path $notHost "cfg") $pool) "none" "a folder beside a repository and below look-alike names is accepted"

  # Apart from the root: the file inside the root, the root inside the file's folder; a name-prefix neighbour is apart.
  Assert-TestEqual (Get-TestPoolRootReasonFor (Join-Path $pool "cfg") $pool) "pool_root_overlaps_file" "a file inside the root refuses"
  $outer = Join-Path $c.Case "outer"
  $inner = Join-Path $outer "pool"
  [void] [IO.Directory]::CreateDirectory($inner)
  Assert-TestEqual (Get-TestPoolRootReasonFor $outer $inner) "pool_root_overlaps_file" "a root inside the file's folder refuses"
  Assert-TestEqual (Get-TestPoolRootReasonFor ($pool + "-config") $pool) "none" "a folder whose name extends the root's is apart"
}

Invoke-CleanupTestCase "PoolRoot 04 the root: absolute, canonical, an existing directory, no link in its path, outside every repository" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr04" -NoFixture
  $pool = $c.Layout.PoolRoot
  $folder = Join-Path $c.Case "config"
  $sep = $script:CleanupSeparator
  $expected = [ordered]@{}
  $expected["canonical"] = @($pool, "none")
  $expected["relative"] = @(("relative" + $sep + "pool"), "pool_root_not_absolute")
  $expected["trailing separator"] = @(($pool + $sep), "pool_root_not_canonical")
  $expected["dot-dot step"] = @(($pool + $sep + ".." + $sep + [IO.Path]::GetFileName($pool)), "pool_root_not_canonical")
  $expected["dot step"] = @(($c.Case + $sep + "." + $sep + "pool"), "pool_root_not_canonical")
  $expected["missing"] = @(($pool + "-missing"), "pool_root_missing")
  $expected["empty"] = @("", "pool_root_unsupported_form")
  if ($script:TestOnWindows) {
    $expected["drive-relative"] = @(($pool.Substring(0, 2) + "pool"), "pool_root_not_absolute")
    $expected["rooted without a drive"] = @(("\" + $pool.Substring(3)), "pool_root_not_absolute")
    $expected["UNC"] = @("\\server\share\pool", "pool_root_unsupported_form")
    $expected["extended"] = @(("\\?\" + $pool), "pool_root_unsupported_form")
    $expected["device"] = @(("\\.\" + $pool), "pool_root_unsupported_form")
    $expected["drive root"] = @($pool.Substring(0, 3), "pool_root_filesystem_root")
    $expected["forward slashes"] = @($pool.Replace("\", "/"), "pool_root_not_canonical")
  } else {
    $expected["filesystem root"] = @("/", "pool_root_filesystem_root")
    $expected["doubled separator"] = @($pool.Replace("/pool", "//pool"), "pool_root_not_canonical")
    $expected["backslash"] = @(($pool + "\x"), "pool_root_unsupported_form")
  }
  foreach ($item in $expected.GetEnumerator()) {
    Assert-TestEqual (Get-TestPoolRootReasonFor $folder ([string] $item.Value[0])) $item.Value[1] "pool root: $($item.Key)"
  }
  Assert-TestTrue (-not [IO.Directory]::Exists($pool + "-missing")) "a missing root is not created"

  $plainFile = Join-Path $c.Case "plain-file"
  [IO.File]::WriteAllText($plainFile, "x", [Text.UTF8Encoding]::new($false))
  Assert-TestEqual (Get-TestPoolRootReasonFor $folder $plainFile) "pool_root_not_directory" "a file is not a pool root"

  # A link as the root, and a link above it; the real path is accepted.
  $linkedRoot = Join-Path $c.Case "linked-root"
  $linkedParent = Join-Path $c.Case "linked-parent"
  if ($script:TestOnWindows) {
    [void] (New-Item -ItemType Junction -Path $linkedRoot -Target $pool)
    [void] (New-Item -ItemType Junction -Path $linkedParent -Target $c.Case)
  } else {
    [void] [IO.File]::CreateSymbolicLink($linkedRoot, $pool)
    [void] [IO.File]::CreateSymbolicLink($linkedParent, $c.Case)
  }
  Assert-TestEqual (Get-TestPoolRootReasonFor $folder $linkedRoot) "pool_root_link_in_path" "a link as the root refuses"
  Assert-TestEqual (Get-TestPoolRootReasonFor $folder (Join-Path $linkedParent "pool")) "pool_root_link_in_path" "a link above the root refuses"

  # Inside a working tree (.git directory above), beneath a gitfile, inside a Git directory, inside a bare repository.
  $wtHost = Join-Path $c.Case "wt-host"
  [void] (Invoke-TestGit @("init", "-q", $wtHost))
  $gitfileHost = Join-Path $c.Case "gitfile-host"
  [IO.Directory]::CreateDirectory($gitfileHost) | Out-Null
  [IO.File]::WriteAllText((Join-Path $gitfileHost ".git"), "gitdir: elsewhere`n", [Text.UTF8Encoding]::new($false))
  $bare = Join-Path $c.Case "bare.git"
  [void] (Invoke-TestGit @("init", "-q", "--bare", $bare))
  foreach ($candidate in @((Join-Path $wtHost "pool"), (Join-Path $gitfileHost "pool"), (Join-Path $wtHost ".git" "pool"), (Join-Path $bare "pool"), $wtHost)) {
    [void] [IO.Directory]::CreateDirectory($candidate)
    Assert-TestEqual (Get-TestPoolRootReasonFor $folder $candidate) "pool_root_in_repository" "a root inside a repository refuses: $candidate"
  }
  $lookAlike = Join-Path $c.Case "look-alike"
  [void] [IO.Directory]::CreateDirectory((Join-Path $lookAlike "objects"))
  [void] [IO.Directory]::CreateDirectory((Join-Path $lookAlike "git"))
  [IO.File]::WriteAllText((Join-Path $lookAlike "HEAD"), "ref: refs/heads/main`n", [Text.UTF8Encoding]::new($false))
  [void] [IO.Directory]::CreateDirectory((Join-Path $lookAlike "pool"))
  Assert-TestEqual (Get-TestPoolRootReasonFor $folder (Join-Path $lookAlike "pool")) "none" "HEAD and objects without refs, and a folder named git, are not a repository"

  if ($script:TestOnWindows) {
    $long = Join-Path $c.Case "long-named-pool-directory"
    [void] [IO.Directory]::CreateDirectory($long)
    $short = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($long)
    if (-not [string]::Equals($short, $long, [StringComparison]::OrdinalIgnoreCase)) {
      # Path normalization expands 8.3 components, so the short spelling is not canonical.
      Assert-TestEqual (Get-TestPoolRootReasonFor $folder $short) "pool_root_not_canonical" "a short-name spelling of the root refuses"
      Assert-TestEqual (Get-TestPoolRootReasonFor $folder $long) "none" "the long spelling is accepted"
    } else {
      [Console]::Out.WriteLine("NOTE PoolRoot 04: short names are unavailable on this volume; the alias refusal was not exercised.")
    }
  }
}

Invoke-CleanupTestCase "PoolRoot 05 the file's location ignores USERPROFILE, LOCALAPPDATA, APPDATA, HOME and XDG_CONFIG_HOME" -Platform @("Windows", "Linux") {
  $case = Join-Path $script:FixtureRoot "pr05"
  $fake = Join-Path $case "fake-profile"
  [void] [IO.Directory]::CreateDirectory($fake)
  $probe = Join-Path $case "location-probe.ps1"
  # Line 3 is the trap the program avoids: .NET's folder API follows the faked environment.
  [IO.File]::WriteAllText($probe, '. $args[0]; [Console]::Out.WriteLine((Get-CleanupPoolRootFileLocation)); [Console]::Out.WriteLine([string] [Environment]::GetEnvironmentVariable($args[1])); [Console]::Out.WriteLine([Environment]::GetFolderPath($(if ($IsWindows) { "LocalApplicationData" } else { "UserProfile" })))', [Text.UTF8Encoding]::new($false))
  if ($script:TestOnWindows) {
    $environment = @{ USERPROFILE = $fake; LOCALAPPDATA = (Join-Path $fake "AppData\Local"); APPDATA = (Join-Path $fake "AppData\Roaming") }
    $variable = "LOCALAPPDATA"
    $expected = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) "ACF\worktree-cleanup\pool-root.json"
    $decoy = Join-Path $environment.LOCALAPPDATA "ACF\worktree-cleanup\pool-root.json"
  } else {
    $passwdHome = ((Invoke-TestLinuxTool "/usr/bin/getent" @("passwd", (Invoke-TestLinuxTool "/usr/bin/id" @("-u")).Stdout.Trim())).Stdout.Trim() -split ":")[5]
    $environment = @{ HOME = $fake; XDG_CONFIG_HOME = (Join-Path $fake ".config") }
    $variable = "HOME"
    $expected = $passwdHome.TrimEnd("/") + "/.config/acf/worktree-cleanup/pool-root.json"
    $decoy = Join-Path $fake ".config/acf/worktree-cleanup/pool-root.json"
  }
  # A decoy file the environment would point at; the program must not reach it.
  [void] (New-TestPoolRootFile ([IO.Path]::GetDirectoryName($decoy)) $case)
  $run = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $probe, $script:ProgramPath, $variable) $script:ScratchBase -Environment $environment
  $lines = @($run.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual $lines.Count 3 "the location probe prints three lines: $($run.Stderr.Trim())"
  Assert-TestEqual $lines[1] $environment[$variable] "the instrument: the child sees the faked $variable"
  $trap = if ($script:TestOnWindows) { $environment.LOCALAPPDATA } else { $fake }
  Assert-TestEqual $lines[2] $trap "the instrument: .NET's folder API follows the faked environment, so a program using it would have been misled"
  Assert-TestTrue (-not [string]::Equals($expected, $decoy, $script:CleanupComparison)) "the decoy differs from the real location"
  Assert-TestEqual $lines[0] $expected "the program's location is the real fixed one, not the environment's"
}

Invoke-CleanupTestCase "PoolRoot 06 the configured root bounds the call: a former fixed default refuses, the configured root's checkout removes" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr06"
  $layout = Get-CleanupConfiguredLayout -PoolRootFile $c.File
  Assert-TestEqual $layout.PoolRoot $c.Layout.PoolRoot "the layout's pool is the configured root"
  Assert-TestEqual $layout.QueueRoot (Join-Path $c.Layout.PoolRoot ".cleanup") "the queue sits beneath the root"
  Assert-TestEqual $layout.LockPath (Join-Path $c.Layout.PoolRoot ".cleanup" "cleanup.lock") "the lock sits beneath the queue"
  $former = if ($script:TestOnWindows) {
    "C:\worktrees-former\project\repo\task\worktree"
  } else {
    $passwdHome = ((Invoke-TestLinuxTool "/usr/bin/getent" @("passwd", (Invoke-TestLinuxTool "/usr/bin/id" @("-u")).Stdout.Trim())).Stdout.Trim() -split ":")[5]
    $passwdHome.TrimEnd("/") + "/worktrees-former/project/repo/task/worktree"
  }
  # The lexical pool bound refuses before the submitted path is touched.
  Assert-TestEqual (Get-TestSubmissionRefusalReason -Layout $layout -WorktreePath $former -ExpectedHead $c.Fixture.Head) "path_outside_pool" "a checkout outside the configured root refuses"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-CleanupInternal -Layout $layout -WorktreePath $c.Fixture.Worktree -ExpectedHead $c.Fixture.Head -GeneratedRoot @("build")
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

Invoke-CleanupTestCase "PoolRoot 07 the file is read once per call, before the lock: a change applies to the next call only" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr07"
  $two = Join-Path $c.Case "two"
  $layoutTwo = New-TestLayout $two
  $fixtureTwo = New-TestRepository $two $layoutTwo
  $fixtureOne = New-TestRepository $c.Case $c.Layout -RepositoryPath (Join-Path $c.Case "primary-b")
  $cleanup = New-TestPublicProgramCopy (Join-Path $c.Case "copy") $c.Layout -PoolRootFile $c.File

  # Within a call: rewriting the file after the lock changes nothing for that call.
  $layout = Get-CleanupConfiguredLayout -PoolRootFile $c.File
  $rewrite = { param($state, $plan) [void] (New-TestPoolRootFile ([IO.Path]::GetDirectoryName($c.File)) $layoutTwo.PoolRoot) }
  $within = Invoke-CleanupInternal -Layout $layout -WorktreePath $c.Fixture.Worktree -ExpectedHead $c.Fixture.Head -GeneratedRoot @("build") -BeforeDeleteTestHook $rewrite
  Assert-TestEqual $within.Outcome "removed" "the call that started under the first root finishes under it: $($within.Message)"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $c.File).PoolRoot $layoutTwo.PoolRoot "the file now names the second root"

  # Between calls, through the public program: the next call uses the new root.
  $old = Invoke-TestPublicCleanup $cleanup $fixtureOne
  Assert-TestEqual $old.ExitCode 20 "a checkout under the former root now refuses"
  Assert-TestTrue ([string] (Get-TestSingleJsonLine $old.Stdout "former-root cleanup").message).Contains("configured pool") "the refusal is the pool bound"
  Assert-TestTrue ([IO.Directory]::Exists($fixtureOne.Worktree)) "the former root's checkout is untouched"
  $new = Invoke-TestPublicCleanup $cleanup $fixtureTwo
  Assert-TestEqual $new.ExitCode 0 "a checkout under the new root removes: $($new.Stdout.Trim())"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixtureTwo.Worktree)) "the new root's checkout is removed"
}

Invoke-CleanupTestCase "PoolRoot 08 the program never creates the pool root; it creates only the queue and lock beneath an existing one" -Platform @("Windows", "Linux") {
  $case = Join-Path $script:FixtureRoot "pr08"
  $missing = Join-Path $case "never-created"
  [void] [IO.Directory]::CreateDirectory($case)
  $file = New-TestPoolRootFile (Join-Path $case "config") $missing
  Assert-TestEqual (Get-TestPoolRootReason $file) "pool_root_missing" "a configured root that does not exist refuses"
  $cleanup = New-TestPublicProgramCopy (Join-Path $case "copy") ([pscustomobject]@{ PoolRoot = $null }) -PoolRootFile $file
  $run = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
    ('& "{0}" -WorktreePath "{1}" -ExpectedHead "{2}"; exit $LASTEXITCODE' -f $cleanup, (Join-Path $missing "p" "r" "t" "worktree"), ("a" * 40))) $script:ScratchBase
  Assert-TestEqual $run.ExitCode 20 "the public program refuses a missing root"
  Assert-TestTrue ([string] (Get-TestSingleJsonLine $run.Stdout "missing-root cleanup").message).StartsWith("pool_root_missing: ", [StringComparison]::Ordinal) "the refusal names the missing root"
  Assert-TestTrue (-not [IO.Directory]::Exists($missing)) "the public program did not create the root"

  $queue = Join-Path $missing ".cleanup"
  $internal = New-CleanupInternalLayout $missing $queue (Join-Path $queue "cleanup.lock") $script:GitPath
  $reason = $null
  try { Initialize-CleanupLayout $internal } catch [Acf.WorktreeCleanup.RefusalException] { $reason = $_.Exception.ReasonCode }
  Assert-TestEqual $reason "pool_root_missing" "layout initialization refuses a missing root"
  Assert-TestTrue (-not [IO.Directory]::Exists($missing)) "layout initialization did not create the root"

  # Confusable: once the root exists, initialization creates the queue and the lock path beneath it.
  [void] [IO.Directory]::CreateDirectory($missing)
  Initialize-CleanupLayout $internal
  Assert-TestTrue ([IO.Directory]::Exists($queue)) "the queue is created beneath an existing root"
  Assert-TestEqual (Get-TestPoolRootReason $file) "none" "the existing root is accepted"
}

Invoke-CleanupTestCase "PoolRoot 09 set-pool-root.ps1 applies the same checks, writes atomically and overwrites only with -Replace" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "pr09" -NoFixture
  $second = Join-Path $c.Case "second-pool"
  [void] [IO.Directory]::CreateDirectory($second)
  $file = Join-Path $c.Case "setup-config" "nested" "pool-root.json"
  $folder = [IO.Path]::GetDirectoryName($file)

  $refused = Invoke-PoolRootSetupInternal -PoolRoot ("relative" + $script:CleanupSeparator + "pool") -File $file -Git $script:GitPath
  Assert-TestEqual $refused.Outcome "refused" "a relative root is refused"
  Assert-TestTrue $refused.Message.StartsWith("pool_root_not_absolute: ", [StringComparison]::Ordinal) "with the reader's reason: $($refused.Message)"
  Assert-TestTrue (-not [IO.Directory]::Exists((Join-Path $c.Case "setup-config"))) "a refused root creates no folder"

  $written = Invoke-PoolRootSetupInternal -PoolRoot $c.Layout.PoolRoot -File $file -Git $script:GitPath
  Assert-TestEqual $written.Outcome "written" "a valid root is written: $($written.Message)"
  Assert-TestEqual $written.ExitCode 0 "written exits 0"
  $expectedBytes = [Text.UTF8Encoding]::new($false).GetBytes('{"schema":2,"pool_root":' + (ConvertTo-Json -InputObject $c.Layout.PoolRoot -Compress) + ',"git":' + (ConvertTo-Json -InputObject $script:GitPath -Compress) + '}' + "`n")
  Assert-TestEqual (Get-TestBytesSha256 ([IO.File]::ReadAllBytes($file))) (Get-TestBytesSha256 $expectedBytes) "the file is the compact schema-2 object and a newline, without a byte-order mark"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $file).PoolRoot $c.Layout.PoolRoot "the reader accepts what the setup wrote"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $file).GitPath $script:GitPath "the layout's Git is the recorded one"
  Assert-TestEqual (@([IO.Directory]::EnumerateFileSystemEntries($folder)) -join "|") $file "no temporary file remains"
  Assert-TestEqual $written.Warnings.Count 0 "a short root draws no warning"
  Assert-TestTrue ($null -eq $written.PreviousRoot) "a first write reports no previous root"

  $again = Invoke-PoolRootSetupInternal -PoolRoot $second -File $file -Git $script:GitPath
  Assert-TestEqual $again.Outcome "refused" "an existing file is not overwritten without -Replace"
  Assert-TestTrue $again.Message.StartsWith("pool_root_file_exists: ", [StringComparison]::Ordinal) "the refusal names the existing file"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $file).PoolRoot $c.Layout.PoolRoot "the existing file is unchanged"
  $replaced = Invoke-PoolRootSetupInternal -PoolRoot $second -File $file -Replace -Git $script:GitPath
  Assert-TestEqual $replaced.Outcome "written" "-Replace overwrites: $($replaced.Message)"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $file).PoolRoot $second "the file now names the second root"
  Assert-TestEqual $replaced.PreviousRoot $c.Layout.PoolRoot "-Replace reports the root it replaced"
  Assert-TestTrue $replaced.Message.EndsWith(" It replaced $($c.Layout.PoolRoot).", [StringComparison]::Ordinal) "and its message names it: $($replaced.Message)"
  # A previous file whose root no longer passes the reader's checks is still reported as written there.
  [IO.Directory]::Delete($second)
  $afterGone = Invoke-PoolRootSetupInternal -PoolRoot $c.Layout.PoolRoot -File $file -Replace -Git $script:GitPath
  Assert-TestEqual $afterGone.Outcome "written" "-Replace overwrites a file whose root is gone: $($afterGone.Message)"
  Assert-TestEqual $afterGone.PreviousRoot $second "the gone root is still reported as the one replaced"
  [IO.File]::WriteAllText($file, "not json", [Text.UTF8Encoding]::new($false))
  $afterJunk = Invoke-PoolRootSetupInternal -PoolRoot $c.Layout.PoolRoot -File $file -Replace -Git $script:GitPath
  Assert-TestEqual $afterJunk.Outcome "written" "-Replace overwrites an unreadable file: $($afterJunk.Message)"
  Assert-TestTrue ($null -eq $afterJunk.PreviousRoot) "an unreadable previous file reports no previous root"
  Assert-TestTrue $afterJunk.Message.EndsWith(" It replaced a file whose root could not be read.", [StringComparison]::Ordinal) "and says so: $($afterJunk.Message)"

  # A file that appears between the check and the move is never overwritten.
  $raceFile = Join-Path $c.Case "race-config" "pool-root.json"
  $appear = { param($temporary) [IO.File]::WriteAllText($raceFile, "occupied", [Text.UTF8Encoding]::new($false)) }
  $raced = Invoke-PoolRootSetupInternal -PoolRoot $c.Layout.PoolRoot -File $raceFile -BeforeMoveTestHook $appear -Git $script:GitPath
  Assert-TestEqual $raced.Outcome "refused" "a destination that appears during the write is not overwritten"
  Assert-TestEqual ([IO.File]::ReadAllText($raceFile)) "occupied" "the appearing file is kept"
  Assert-TestEqual (@([IO.Directory]::EnumerateFileSystemEntries([IO.Path]::GetDirectoryName($raceFile))) -join "|") $raceFile "the temporary file is removed"

  # The setup refuses a placement the reader would refuse, before writing anything.
  $wtHost = Join-Path $c.Case "wt-host"
  [void] (Invoke-TestGit @("init", "-q", $wtHost))
  $inRepo = Invoke-PoolRootSetupInternal -PoolRoot $c.Layout.PoolRoot -File (Join-Path $wtHost "cfg" "pool-root.json") -Git $script:GitPath
  Assert-TestTrue $inRepo.Message.StartsWith("pool_root_file_in_repository: ", [StringComparison]::Ordinal) "a file folder inside a repository is refused: $($inRepo.Message)"
  Assert-TestTrue (-not [IO.Directory]::Exists((Join-Path $wtHost "cfg"))) "nothing is created inside the repository"

  # Windows: a long root writes with a warning about Git's path limit.
  if ($script:TestOnWindows) {
    $longRoot = $c.Case
    while ($longRoot.Length -le 100) { $longRoot = Join-Path $longRoot "long-segment" }
    [void] [IO.Directory]::CreateDirectory($longRoot)
    $longFile = Join-Path $c.Case "long-config" "pool-root.json"
    $long = Invoke-PoolRootSetupInternal -PoolRoot $longRoot -File $longFile -Git $script:GitPath
    Assert-TestEqual $long.Outcome "written" "a long root is still written: $($long.Message)"
    Assert-TestEqual $long.Warnings.Count 1 "a root over 100 characters draws one warning"
    Assert-TestTrue $long.Warnings[0].Contains("215") "the warning explains Git's limit"
  }

  # The public CLI: one JSON line, enumerated exits.
  $publicFile = Join-Path $c.Case "public-config" "pool-root.json"
  $setup = New-TestPublicSetupProgramCopy $c.Case $publicFile
  $first = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $setup, "-PoolRoot", $c.Layout.PoolRoot, "-Git", $script:GitPath) $script:ScratchBase
  Assert-TestEqual $first.ExitCode 0 "the public setup writes: $($first.Stdout.Trim()) $($first.Stderr.Trim())"
  $firstJson = Get-TestSingleJsonLine $first.Stdout "public setup"
  Assert-TestEqual ([string] $firstJson.outcome) "written" "public setup outcome"
  Assert-TestEqual ([string] $firstJson.pool_root_file) $publicFile "public setup names the file"
  Assert-TestEqual ([string] $firstJson.pool_root) $c.Layout.PoolRoot "public setup names the root"
  Assert-TestEqual ([string] $firstJson.git) $script:GitPath "public setup prints the Git it recorded"
  Assert-TestEqual ([string] $firstJson.git_source) "-Git" "public setup names where the Git came from"
  Assert-TestEqual ("git version " + [string] $firstJson.git_version) ((Invoke-TestGit @("--version")).Stdout.Trim()) "public setup prints the Git version Git reports"
  Assert-TestTrue ($first.Stderr.TrimEnd().EndsWith("set-pool-root: written: " + [string] $firstJson.message, [StringComparison]::Ordinal)) "public setup ends stderr with its summary"
  $secondRun = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $setup, "-PoolRoot", $c.Layout.PoolRoot, "-Git", $script:GitPath) $script:ScratchBase
  Assert-TestEqual $secondRun.ExitCode 20 "a second public setup without -Replace refuses"
  Assert-TestEqual ([string] (Get-TestSingleJsonLine $secondRun.Stdout "second public setup").outcome) "refused" "second public setup outcome"
  $third = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $setup, "-PoolRoot", $c.Layout.PoolRoot, "-Replace", "-Git", $script:GitPath) $script:ScratchBase
  Assert-TestEqual $third.ExitCode 0 "public setup with -Replace writes"
  Assert-TestTrue ($null -eq $firstJson.previous_pool_root) "a first public setup reports previous_pool_root as null"
  Assert-TestEqual ([string] (Get-TestSingleJsonLine $third.Stdout "third public setup").previous_pool_root) $c.Layout.PoolRoot "public -Replace reports previous_pool_root"
}

# --- The recorded Git (both platforms unless marked) ---

# The test Git's layout, read from its own exec path as setup reads it: the installation folder
# (two levels above the exec path, three on Windows), a second real Git in it at a different path,
# and the Git a shim refusal names (cmd\git.exe or bin\git.exe; bin/git).
$script:GitExecText = (Invoke-TestGit @("--exec-path")).Stdout.Trim()
$script:GitExecPath = Get-CanonicalCleanupPath $script:GitExecText -RequireAbsolute
$script:GitInstallation = $script:GitExecPath
foreach ($gitLevel in 1..$(if ($script:TestOnWindows) { 3 } else { 2 })) { $script:GitInstallation = [IO.Path]::GetDirectoryName($script:GitInstallation) }
$script:GitInstallation = Get-CanonicalCleanupPath ([string] [Acf.WorktreeCleanup.Native]::GetFinalPathFollowingLinks($script:GitInstallation)) -RequireAbsolute
$script:GitFileName = [IO.Path]::GetFileName($script:GitPath)
$script:AlternateGitPath = @(
  (Join-Path $script:GitExecPath $script:GitFileName),
  (Join-Path $script:GitInstallation "cmd" $script:GitFileName),
  (Join-Path $script:GitInstallation "bin" $script:GitFileName)
) | Where-Object { [IO.File]::Exists($_) -and -not [string]::Equals($_, $script:GitPath, $script:CleanupComparison) } | Select-Object -First 1
$script:GitNamedByShimRefusal = @($(if ($script:TestOnWindows) { @("cmd\git.exe", "bin\git.exe") } else { @("bin/git") }) |
  ForEach-Object { Join-Path $script:GitInstallation $_ } | Where-Object { [IO.File]::Exists($_) }) | Select-Object -First 1
$script:FakeGitBuild = $null

function Remove-TestDirectoryLink {
  # Unlinks a fixture's directory link itself, never following it, so a failed case's retained
  # fixture holds no link into a real installation.
  param([Parameter(Mandatory)] [string] $Path)

  if (-not (Test-CleanupPathExists $Path)) { return }
  Assert-TestEqual ([Acf.WorktreeCleanup.Native]::DeleteExact($Path, [bool] $script:TestOnWindows)) 0 "the fixture link is unlinked: $Path"
}

function New-TestFakeGit {
  # A program named git that answers --version and --exec-path from version.txt and
  # exec-path.txt beside it, fails anything else, and appends each run's arguments to
  # invoked.txt beside it. Windows: a console program compiled once with the .NET Framework
  # compiler that ships with Windows; Linux: a shell script.
  param(
    [Parameter(Mandatory)] [string] $Directory,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Version,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $ExecPath
  )

  [void] [IO.Directory]::CreateDirectory($Directory)
  $utf8 = [Text.UTF8Encoding]::new($false)
  if ($script:TestOnWindows) {
    if ($null -eq $script:FakeGitBuild) {
      $build = Join-Path $script:FixtureRoot "fake-git-build"
      [void] [IO.Directory]::CreateDirectory($build)
      $source = Join-Path $build "fake-git.cs"
      [IO.File]::WriteAllText($source, @'
using System;
using System.IO;
class FakeGit
{
    static int Main(string[] args)
    {
        string dir = Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location);
        File.AppendAllText(Path.Combine(dir, "invoked.txt"), string.Join(" ", args) + "\n");
        foreach (string arg in args)
        {
            if (arg == "--version") { Console.Out.Write(File.ReadAllText(Path.Combine(dir, "version.txt"))); return 0; }
            if (arg == "--exec-path") { Console.Out.Write(File.ReadAllText(Path.Combine(dir, "exec-path.txt"))); return 0; }
        }
        Console.Error.WriteLine("fake git: unsupported command");
        return 1;
    }
}
'@, $utf8)
      $csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
      Assert-TestTrue ([IO.File]::Exists($csc)) "the .NET Framework compiler that ships with Windows is present"
      $exe = Join-Path $build "fake-git.exe"
      $compiled = Invoke-TestProcess $csc @("/nologo", "/target:exe", "/out:$exe", $source) $build
      Assert-TestEqual $compiled.ExitCode 0 "the fake Git compiles: $($compiled.Stdout.Trim())"
      $script:FakeGitBuild = $exe
    }
    $path = Join-Path $Directory "git.exe"
    [IO.File]::Copy($script:FakeGitBuild, $path, $true)
  } else {
    $path = Join-Path $Directory "git"
    $script = "#!/bin/sh`nd=`$(dirname `"`$0`")`nprintf '%s\n' `"`$*`" >> `"`$d/invoked.txt`"`nfor a in `"`$@`"; do`n  case `"`$a`" in`n    --version) cat `"`$d/version.txt`"; exit 0;;`n    --exec-path) cat `"`$d/exec-path.txt`"; exit 0;;`n  esac`ndone`necho 'fake git: unsupported command' >&2`nexit 1`n"
    [IO.File]::WriteAllText($path, $script, $utf8)
    [IO.File]::SetUnixFileMode($path, [IO.UnixFileMode] 493)
  }
  [IO.File]::WriteAllText((Join-Path $Directory "version.txt"), $Version + "`n", $utf8)
  [IO.File]::WriteAllText((Join-Path $Directory "exec-path.txt"), $ExecPath + "`n", $utf8)
  return $path
}

function New-TestDirectoryLink {
  # A directory junction (Windows, where a symbolic link needs elevation) or symbolic link.
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Target
  )
  if ($script:TestOnWindows) {
    [void] (New-Item -ItemType Junction -Path $Path -Target $Target)
  } else {
    [void] [IO.Directory]::CreateSymbolicLink($Path, $Target)
  }
}

function Invoke-TestGitSetup {
  # One set-pool-root call into a fresh fixture file; returns the result, the file and the
  # reason code (or "written").
  param(
    [Parameter(Mandatory)] [string] $Case,
    [Parameter(Mandatory)] [string] $Label,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $PoolRoot,
    [AllowNull()] [AllowEmptyString()] [string] $Git,
    [AllowNull()] [object[]] $RegistryCandidates = @(),
    [AllowNull()] [string] $PathValue = ""
  )

  $file = Join-Path $Case ("cfg-" + $Label) "pool-root.json"
  $result = Invoke-PoolRootSetupInternal -PoolRoot $PoolRoot -File $file -Git $Git -RegistryCandidates $RegistryCandidates -PathValue $PathValue
  $reason = if ($result.Outcome -eq "written") { "written" } else { ([string] $result.Message -split ": ", 2)[0] }
  return [pscustomobject]@{ Result = $result; File = $file; Reason = $reason }
}

Invoke-CleanupTestCase "GitRecord 01 the recorded Git is checked on every call: absolute, canonical, present, a file, no link in its path, outside the pool" -Platform @("Windows", "Linux") {
  Assert-TestTrue ($null -ne $script:AlternateGitPath) "a second real Git exists in the test Git's installation ($script:GitInstallation)"
  $c = New-TestPoolRootCase "gr01" -NoFixture
  $pool = $c.Layout.PoolRoot
  $folder = Join-Path $c.Case "config"
  $sep = $script:CleanupSeparator
  $inPool = Join-Path $pool "tools"
  [void] [IO.Directory]::CreateDirectory($inPool)
  $inPoolGit = Join-Path $inPool $script:GitFileName
  [IO.File]::WriteAllText($inPoolGit, "not run", [Text.UTF8Encoding]::new($false))
  # The reader only reads Git's path, so the links here reach a fixture installation, never a real one.
  $fakeInstall = Join-Path $c.Case "fake-install"
  [void] [IO.Directory]::CreateDirectory((Join-Path $fakeInstall "cmd"))
  $fakeInstallGit = Join-Path $fakeInstall "cmd" $script:GitFileName
  [IO.File]::WriteAllText($fakeInstallGit, "not run", [Text.UTF8Encoding]::new($false))
  Assert-TestEqual (Get-TestPoolRootReason (New-TestPoolRootFile $folder $pool -Git $fakeInstallGit)) "none" "instrument: the fixture installation's file passes the path checks"
  $linkFile = Join-Path $c.Case "link-file"
  $aliasFolder = Join-Path $c.Case "git-alias"
  if ($script:TestOnWindows) {
    # A junction standing as the file (a file symbolic link needs elevation).
    [void] [IO.Directory]::CreateDirectory($linkFile)
    New-TestDirectoryLink (Join-Path $linkFile "git.exe") $c.Case
    $linkAsFile = Join-Path $linkFile "git.exe"
  } else {
    [void] [IO.File]::CreateSymbolicLink($linkFile, $fakeInstallGit)
    $linkAsFile = $linkFile
  }
  New-TestDirectoryLink $aliasFolder $fakeInstall
  $linkInPath = Join-Path $aliasFolder "cmd" $script:GitFileName
  $lastSeparator = $script:GitPath.LastIndexOf($sep)
  $rows = [ordered]@{}
  $rows["the test Git"] = @($script:GitPath, "none")
  $rows["another real Git at a different path"] = @($script:AlternateGitPath, "none")
  $rows["empty"] = @("", "git_unsupported_form")
  $rows["relative"] = @(("bin" + $sep + "git"), "git_not_absolute")
  $rows["missing"] = @((Join-Path $c.Case "no-such-git"), "git_missing")
  $rows["a directory"] = @($c.Case, "git_not_file")
  $rows["inside the pool root"] = @($inPoolGit, "git_inside_pool")
  $rows["a link standing as the file"] = @($linkAsFile, "git_link_in_path")
  $rows["a link in the path"] = @($linkInPath, "git_link_in_path")
  if ($script:TestOnWindows) {
    $rows["forward slashes"] = @($script:GitPath.Replace("\", "/"), "git_not_canonical")
    $rows["UNC"] = @("\\server\share\git.exe", "git_unsupported_form")
    $rows["drive-relative"] = @("C:git.exe", "git_not_absolute")
    $short = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($script:GitPath)
    if (-not [string]::Equals($short, $script:GitPath, [StringComparison]::OrdinalIgnoreCase)) {
      $rows["a short-name spelling"] = @($short, "git_not_canonical")
      [Console]::Out.WriteLine("NOTE GitRecord 01: short-name Git row exercised ($short).")
    } else {
      [Console]::Out.WriteLine("NOTE GitRecord 01: the test Git has no short name; the short-name row was not exercised.")
    }
  } else {
    $rows["a doubled separator"] = @(($script:GitPath.Substring(0, $lastSeparator) + "/" + $script:GitPath.Substring($lastSeparator)), "git_not_canonical")
    $rows["a trailing separator"] = @(($script:GitPath + "/"), "git_not_canonical")
    $rows["a backslash"] = @(($script:GitPath + "\x"), "git_unsupported_form")
  }
  foreach ($row in $rows.GetEnumerator()) {
    $file = New-TestPoolRootFile $folder $pool -Git ([string] $row.Value[0])
    Assert-TestEqual (Get-TestPoolRootReason $file) $row.Value[1] "recorded Git: $($row.Key)"
  }

  # The refusal for a missing Git gives the complete setup command, with this file's root.
  $missingMessage = $null
  try { [void] (Get-CleanupConfiguredLayout -PoolRootFile (New-TestPoolRootFile $folder $pool -Git (Join-Path $c.Case "no-such-git"))) } catch [Acf.WorktreeCleanup.RefusalException] { $missingMessage = $_.Exception.Message }
  Assert-TestTrue ([string] $missingMessage).Contains(('Run scripts/set-pool-root.ps1 -PoolRoot "{0}" -Replace' -f $pool)) "git_missing names the complete command: $missingMessage"

  # Windows: the local-volume and own-final-path checks. A substituted drive would change the user's
  # logon session, so the two observations are replaced in this session, then restored.
  if ($script:TestOnWindows) {
    $file = New-TestPoolRootFile $folder $pool -Git $script:GitPath
    $observeDos = ${function:Get-CleanupDosPath}
    $observePhysical = ${function:Get-CleanupPhysicalPath}
    try {
      # Each replacement differs from the real observation for the Git path alone; the pool root
      # is still observed for real.
      ${function:script:Get-CleanupDosPath} = {
        param([string] $Path)
        if ([string]::Equals($Path, $script:GitPath, [StringComparison]::OrdinalIgnoreCase)) { return "C:\elsewhere\cmd\git.exe" }
        return & $observeDos $Path
      }
      Assert-TestEqual (Get-TestPoolRootReason $file) "git_alias" "a Git whose own final path differs from its spelling refuses"
      ${function:script:Get-CleanupDosPath} = $observeDos
      ${function:script:Get-CleanupPhysicalPath} = {
        param([string] $Path, [switch] $FollowReparse)
        if ([string]::Equals($Path, $script:GitPath, [StringComparison]::OrdinalIgnoreCase)) { Throw-CleanupRefusal "physical_path_unavailable" "fixture: not on a local volume" }
        return & $observePhysical $Path -FollowReparse:$FollowReparse
      }
      Assert-TestEqual (Get-TestPoolRootReason $file) "git_not_local" "a Git that is not on a local volume refuses"
    } finally {
      ${function:script:Get-CleanupDosPath} = $observeDos
      ${function:script:Get-CleanupPhysicalPath} = $observePhysical
    }
    Assert-TestEqual (Get-TestPoolRootReason $file) "none" "with the real observations the same file is accepted"
  }

  # Layout initialization repeats the checks on the layout it is handed.
  $queue = Join-Path $pool ".cleanup"
  $missingLayout = New-CleanupInternalLayout $pool $queue (Join-Path $queue "cleanup.lock") (Join-Path $c.Case "no-such-git")
  $initReason = $null
  try { Initialize-CleanupLayout $missingLayout } catch [Acf.WorktreeCleanup.RefusalException] { $initReason = $_.Exception.ReasonCode }
  Assert-TestEqual $initReason "git_missing" "layout initialization refuses a missing Git"
  $alternateLayout = New-CleanupInternalLayout $pool $queue (Join-Path $queue "cleanup.lock") $script:AlternateGitPath
  try {
    Initialize-CleanupLayout $alternateLayout
    Assert-TestEqual $script:CleanupGitPath $script:AlternateGitPath "layout initialization sets the layout's Git"
  } finally {
    $script:CleanupGitPath = $script:GitPath
  }
}

Invoke-CleanupTestCase "GitRecord 02 the program runs only the recorded Git: another real Git removes; a fake git first on PATH and Git variables are never used; no Git before initialization" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "gr02"
  # Valid but different: the file records another real Git, and the public program removes with it.
  $alternateFile = New-TestPoolRootFile (Join-Path $c.Case "cfg-alt") $c.Layout.PoolRoot -Git $script:AlternateGitPath
  $alternateCopy = New-TestPublicProgramCopy (Join-Path $c.Case "alt") $c.Layout -PoolRootFile $alternateFile
  $alternate = Invoke-TestPublicCleanup $alternateCopy $c.Fixture
  Assert-TestEqual $alternate.ExitCode 0 "a checkout removes with the other recorded Git: $($alternate.Stdout.Trim())"
  Assert-TestTrue (-not [IO.Directory]::Exists($c.Fixture.Worktree)) "the checkout is removed"

  # Environment independence.
  $fixture = New-TestRepository $c.Case $c.Layout -RepositoryPath (Join-Path $c.Case "primary-b")
  [void] [IO.Directory]::CreateDirectory((Join-Path $fixture.Worktree "build"))
  [IO.File]::WriteAllText((Join-Path $fixture.Worktree "build" "a.txt"), "generated", [Text.UTF8Encoding]::new($false))
  $fakeDir = Join-Path $c.Case "fake-bin"
  [void] (New-TestFakeGit $fakeDir "git version 9.9.9 fake" $fakeDir)
  $marker = Join-Path $fakeDir "invoked.txt"
  $decoy = Join-Path $c.Case "decoy"
  [void] [IO.Directory]::CreateDirectory($decoy)
  $environment = @{
    PATH = $fakeDir + [IO.Path]::PathSeparator + [Environment]::GetEnvironmentVariable("PATH")
    GIT_EXEC_PATH = $fakeDir
    GIT_DIR = $decoy
    GIT_WORK_TREE = $decoy
    GIT_CONFIG_GLOBAL = (Join-Path $decoy "gitconfig")
  }
  $copy = New-TestPublicProgramCopy (Join-Path $c.Case "env") $c.Layout
  $run = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
    ('& "{0}" -WorktreePath "{1}" -ExpectedHead "{2}" -GeneratedRoot @("build"); exit $LASTEXITCODE' -f $copy, $fixture.Worktree, $fixture.Head)) $script:ScratchBase -Environment $environment
  Assert-TestEqual $run.ExitCode 0 "the checkout removes with a fake git first on PATH and Git variables set: $($run.Stdout.Trim()) $($run.Stderr.Trim())"
  Assert-TestTrue (-not [IO.Directory]::Exists($fixture.Worktree)) "the checkout is removed"
  Assert-TestTrue (-not [IO.File]::Exists($marker)) "the fake git never ran"
  # The instrument: in that same environment a PATH lookup of git reaches the fake.
  $lookup = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-Command", "git --version") $script:ScratchBase -Environment $environment
  Assert-TestTrue ($lookup.Stdout.Contains("git version 9.9.9 fake")) "a PATH lookup of git in this environment runs the fake: $($lookup.Stdout.Trim())"
  Assert-TestTrue ([IO.File]::Exists($marker)) "and the fake records that it ran"

  # No compiled default: a freshly loaded program runs no Git until a layout is initialized.
  $probe = Join-Path $c.Case "unset-probe.ps1"
  [IO.File]::WriteAllText($probe, @'
param([string] $Program, [string] $Pool, [string] $Git)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
. $Program
try { [void] (Invoke-CleanupGit @("--version")); [Console]::Out.WriteLine("ran") } catch [Acf.WorktreeCleanup.RefusalException] { [Console]::Out.WriteLine($_.Exception.ReasonCode) }
$queue = Join-Path $Pool ".cleanup"
Initialize-CleanupLayout (New-CleanupInternalLayout $Pool $queue (Join-Path $queue "cleanup.lock") $Git)
[Console]::Out.WriteLine((Invoke-CleanupGit @("--version")).ExitCode)
'@, [Text.UTF8Encoding]::new($false))
  $unset = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $probe, $script:ProgramPath, $c.Layout.PoolRoot, $script:GitPath) $script:ScratchBase
  $lines = @($unset.Stdout -split "\r?\n" | Where-Object Length -gt 0)
  Assert-TestEqual ($lines -join ",") "git_unconfigured,0" "no Git runs before initialization, and the layout's Git runs after it: $($unset.Stderr.Trim())"
}

Invoke-CleanupTestCase "GitRecord 03 set-pool-root.ps1 resolves links, checks the Git it records, needs 2.36 and refuses a shim naming the Git it starts" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "gr03" -NoFixture
  $pool = $c.Layout.PoolRoot
  $case = $c.Case
  $name = [IO.Path]::GetFileName($script:GitPath)

  $direct = Invoke-TestGitSetup $case "alt" $pool $script:AlternateGitPath
  Assert-TestEqual $direct.Reason "written" "another real Git is recorded: $($direct.Result.Message)"
  Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $direct.File).GitPath $script:AlternateGitPath "as given"
  Assert-TestEqual $direct.Result.GitSource "-Git" "from -Git"

  # A link in the given path is resolved and its final target recorded. Setup runs the Git it
  # resolves, so the link reaches the real one; on Windows it is a junction into the test Git's
  # folder, unlinked on every exit so a retained fixture holds no link into a real installation.
  $alias = Join-Path $case "git-alias"
  try {
    if ($script:TestOnWindows) {
      New-TestDirectoryLink $alias ([IO.Path]::GetDirectoryName($script:GitPath))
    } else {
      $bin = Join-Path $case "brew-bin"
      [void] [IO.Directory]::CreateDirectory($bin)
      [void] [IO.File]::CreateSymbolicLink((Join-Path $bin $name), $script:GitPath)
      New-TestDirectoryLink $alias $bin
    }
    $viaLink = Join-Path $alias $name
    $linked = Invoke-TestGitSetup $case "link" $pool $viaLink
    Assert-TestEqual $linked.Reason "written" "a Git reached through links is recorded: $($linked.Result.Message)"
    Assert-TestEqual (Get-CleanupConfiguredLayout -PoolRootFile $linked.File).GitPath $script:GitPath "as its final target"
    Assert-TestEqual $linked.Result.Git $script:GitPath "and the result prints that target"
  } finally {
    Remove-TestDirectoryLink $alias
  }

  $inPool = Join-Path $pool "tools"
  [void] [IO.Directory]::CreateDirectory($inPool)
  [IO.File]::WriteAllText((Join-Path $inPool $name), "not run", [Text.UTF8Encoding]::new($false))
  $realInstall = $script:GitExecText
  $versionLine = (Invoke-TestGit @("--version")).Stdout.Trim()
  $notGit = New-TestFakeGit (Join-Path $case "not-git") "hello" ""
  $old = New-TestFakeGit (Join-Path $case "old" "inst" "bin") "git version 2.35.1" ""
  $shim = New-TestFakeGit (Join-Path $case "shims") $versionLine $realInstall
  $posixExec = if ($script:TestOnWindows) { "/usr/lib/git-core" } else { "lib/git-core" }
  $foreign = New-TestFakeGit (Join-Path $case "foreign") $versionLine $posixExec
  # Git 2.36 inside its own installation: <inst>/bin/git with exec path <inst>/libexec/git-core
  # (Windows: <inst>\cmd\git.exe with <inst>\mingw64\libexec\git-core).
  $minimumInstall = Join-Path $case "min236" "inst"
  $minimumExec = if ($script:TestOnWindows) { Join-Path $minimumInstall "mingw64\libexec\git-core" } else { Join-Path $minimumInstall "libexec/git-core" }
  [void] [IO.Directory]::CreateDirectory($minimumExec)
  $minimum = New-TestFakeGit (Join-Path $minimumInstall $(if ($script:TestOnWindows) { "cmd" } else { "bin" })) "git version 2.36.0" $minimumExec

  $rows = [ordered]@{}
  $rows["relative"] = @(("bin" + $script:CleanupSeparator + "git"), "git_not_absolute")
  $rows["missing"] = @((Join-Path $case "no-such-git"), "git_missing")
  $rows["a directory"] = @($case, "git_not_file")
  $rows["inside the pool root"] = @((Join-Path $inPool $name), "git_inside_pool")
  $rows["a program that is not Git"] = @($notGit, "git_not_git")
  $rows["Git 2.35"] = @($old, "git_too_old")
  $rows["Git 2.36 inside its installation"] = @($minimum, "written")
  $rows["a shim outside the installation it starts"] = @($shim, "git_shim")
  $rows["a Git whose exec path is not a local absolute path"] = @($foreign, "git_exec_path_unusable")
  $index = 0
  foreach ($row in $rows.GetEnumerator()) {
    $index++
    $outcome = Invoke-TestGitSetup $case ("r" + $index) $pool ([string] $row.Value[0])
    Assert-TestEqual $outcome.Reason $row.Value[1] "setup Git: $($row.Key): $($outcome.Result.Message)"
    if ($row.Value[1] -ne "written") {
      Assert-TestTrue (-not [IO.Directory]::Exists([IO.Path]::GetDirectoryName($outcome.File))) "a refused Git writes nothing: $($row.Key)"
    }
    if ($row.Key -eq "Git 2.35") {
      Assert-TestTrue ($outcome.Result.Message.Contains("2.36") -and $outcome.Result.Message.Contains("worktree list --porcelain -z")) "the version refusal gives the minimum and its reason"
    }
    if ($row.Key -eq "a shim outside the installation it starts") {
      $named = $script:GitNamedByShimRefusal
      Assert-TestTrue ($null -ne $named) "the test Git's installation holds the Git a shim refusal names"
      Assert-TestTrue ($outcome.Result.Message.EndsWith("Pass the Git itself as -Git: $named", [StringComparison]::Ordinal)) "the shim refusal names the Git to pass"
      $passed = Invoke-TestGitSetup $case "named" $pool $named
      Assert-TestEqual $passed.Reason "written" "passing the named Git records it"
    }
  }
  if ($script:TestOnLinux) {
    # A real shim: a script that execs Git, kept outside Git's installation.
    $realShimDir = Join-Path $case "real-shims"
    [void] [IO.Directory]::CreateDirectory($realShimDir)
    $realShim = Join-Path $realShimDir "git"
    [IO.File]::WriteAllText($realShim, "#!/bin/sh`nexec '$($script:GitPath)' `"`$@`"`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::SetUnixFileMode($realShim, [IO.UnixFileMode] 493)
    $shimmed = Invoke-TestGitSetup $case "realshim" $pool $realShim
    Assert-TestEqual $shimmed.Reason "git_shim" "a shell shim that execs Git refuses: $($shimmed.Result.Message)"
    Assert-TestTrue ($shimmed.Result.Message.EndsWith("Pass the Git itself as -Git: $($script:GitNamedByShimRefusal)", [StringComparison]::Ordinal)) "naming the Git it starts"
  }
}

Invoke-CleanupTestCase "GitRecord 04 set-pool-root.ps1 finds Git: -Git, else the Git for Windows registry entry, else the first git on PATH; relative PATH entries are skipped" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "gr04" -NoFixture
  $pool = $c.Layout.PoolRoot
  $case = $c.Case
  $realDir = [IO.Path]::GetDirectoryName($script:GitPath)
  $emptyDir = Join-Path $case "empty-bin"
  [void] [IO.Directory]::CreateDirectory($emptyDir)
  $fakeDir = Join-Path $case "fake-bin"
  [void] (New-TestFakeGit $fakeDir "not git" "")
  # A folder holding a git, named relative to the current directory (the suite runs in ScratchBase).
  $relativeName = Join-Path ([IO.Path]::GetFileName($script:FixtureRoot)) "gr04" "relbin"
  [void] (New-TestFakeGit (Join-Path $script:ScratchBase $relativeName) "not git" "")
  Assert-TestEqual ([IO.Path]::GetFullPath($relativeName)) (Join-Path $script:ScratchBase $relativeName) "the relative PATH entry names a folder holding a git from the current directory"
  $join = { param([string[]] $Folders) $Folders -join [IO.Path]::PathSeparator }

  $explicit = Invoke-TestGitSetup $case "explicit" $pool $script:GitPath -PathValue (& $join @($fakeDir))
  Assert-TestEqual $explicit.Reason "written" "-Git is used: $($explicit.Result.Message)"
  Assert-TestEqual $explicit.Result.Git $script:GitPath "-Git wins over PATH"

  $ordered = Invoke-TestGitSetup $case "path" $pool $null -PathValue (& $join @($relativeName, "", $emptyDir, $realDir, $fakeDir))
  Assert-TestEqual $ordered.Reason "written" "the first git on PATH is used: $($ordered.Result.Message)"
  Assert-TestEqual $ordered.Result.Git $script:GitPath "after a relative entry, an empty entry and a folder without git"
  Assert-TestEqual $ordered.Result.GitSource "PATH" "from PATH"

  $first = Invoke-TestGitSetup $case "first" $pool $null -PathValue (& $join @($fakeDir, $realDir))
  Assert-TestEqual $first.Reason "git_not_git" "the first git on PATH is the one checked, not a later one: $($first.Result.Message)"
  Assert-TestTrue ($first.Result.Message.StartsWith("git_not_git: " + (Join-Path $fakeDir ([IO.Path]::GetFileName($script:GitPath))), [StringComparison]::Ordinal)) "the refusal names it"

  $none = Invoke-TestGitSetup $case "none" $pool $null -PathValue (& $join @($emptyDir, $relativeName))
  Assert-TestEqual $none.Reason "git_not_found" "no Git anywhere refuses"

  $registry = @(
    [pscustomobject]@{ Source = "registry fixture A"; Path = (Join-Path $case "missing-install" ([IO.Path]::GetFileName($script:GitPath))) },
    [pscustomobject]@{ Source = "registry fixture B"; Path = $script:GitPath }
  )
  $fromRegistry = Invoke-TestGitSetup $case "registry" $pool $null -RegistryCandidates $registry -PathValue (& $join @($fakeDir))
  Assert-TestEqual $fromRegistry.Reason "written" "a registry entry is used before PATH: $($fromRegistry.Result.Message)"
  Assert-TestEqual $fromRegistry.Result.GitSource "registry fixture B" "the first registry entry whose git exists"
  Assert-TestEqual $fromRegistry.Result.Warnings.Count 1 "a registry entry naming a missing git draws a warning"

  if ($script:TestOnWindows) {
    $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64).OpenSubKey("SOFTWARE\GitForWindows")
    if ($null -ne $machine) {
      $install = [string] $machine.GetValue("InstallPath")
      $machine.Dispose()
      $expected = $install.TrimEnd("\") + "\cmd\git.exe"
      $candidates = @(Get-PoolRootRegistryGitCandidates)
      Assert-TestTrue ($candidates.Count -ge 1) "the installed Git for Windows registry entry is read"
      Assert-TestEqual ([string] $candidates[0].Path) $expected "its InstallPath names cmd\git.exe"
      $discovered = Invoke-TestGitSetup $case "real-registry" $pool $null -RegistryCandidates $null -PathValue $emptyDir
      Assert-TestEqual $discovered.Reason "written" "setup with no -Git records the installed Git for Windows: $($discovered.Result.Message)"
      Assert-TestEqual $discovered.Result.Git $expected "from the registry"
    } else {
      [Console]::Out.WriteLine("NOTE GitRecord 04: no machine-wide Git for Windows registry entry; the real registry read was not exercised.")
    }
  }
}

Invoke-CleanupTestCase "GitRecord 05 set-pool-root.ps1 writes harmless spellings of a root canonically; the reader refuses the same spelling hand-written" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "gr05" -NoFixture
  $pool = $c.Layout.PoolRoot
  $case = $c.Case
  $rows = [ordered]@{}
  if ($script:TestOnWindows) {
    $rows["forward slashes and a trailing separator"] = $pool.Replace("\", "/") + "/"
    $rows["a doubled separator inside"] = $pool.Substring(0, $pool.Length - 5) + "\\pool"
    $rows["a '.' step"] = $case + "\.\pool"
    $rows["a '..' step, which Windows resolves by its text"] = $pool + "\..\pool"
    $long = Join-Path $case "long-named-pool-directory"
    [void] [IO.Directory]::CreateDirectory($long)
    $short = [Acf.WorktreeCleanup.Tests.ShortPath]::Get($long)
  } else {
    $rows["a trailing separator"] = $pool + "/"
    $rows["a doubled separator inside"] = $pool.Substring(0, $pool.Length - 5) + "//pool"
    $rows["a '.' step"] = $case + "/./pool"
  }
  $index = 0
  foreach ($row in $rows.GetEnumerator()) {
    $index++
    $outcome = Invoke-TestGitSetup $case ("s" + $index) $row.Value $script:GitPath
    Assert-TestEqual $outcome.Reason "written" "setup accepts $($row.Key): $($outcome.Result.Message)"
    Assert-TestEqual $outcome.Result.Root $pool "and records the canonical root"
    $handFolder = Join-Path $case ("hand-" + $index)
    Assert-TestEqual (Get-TestPoolRootReasonFor $handFolder $row.Value) "pool_root_not_canonical" "the reader refuses $($row.Key) written by hand"
  }
  if ($script:TestOnWindows -and -not [string]::Equals($short, $long, [StringComparison]::OrdinalIgnoreCase)) {
    $shortOutcome = Invoke-TestGitSetup $case "short" $short $script:GitPath
    Assert-TestEqual $shortOutcome.Reason "written" "setup accepts a short-name spelling, expanded through the filesystem: $($shortOutcome.Result.Message)"
    Assert-TestEqual $shortOutcome.Result.Root $long "and records the long name"
    Assert-TestEqual (Get-TestPoolRootReasonFor (Join-Path $case "hand-short") $short) "pool_root_not_canonical" "the reader refuses the short name written by hand"
    [Console]::Out.WriteLine("NOTE GitRecord 05: short-name root row exercised ($short).")
  } elseif ($script:TestOnWindows) {
    [Console]::Out.WriteLine("NOTE GitRecord 05: short names are unavailable on this volume; the short-name root row was not exercised.")
  }
  if ($script:TestOnLinux) {
    $dotDot = $pool + "/../pool"
    $refused = Invoke-TestGitSetup $case "dotdot" $dotDot $script:GitPath
    Assert-TestEqual $refused.Reason "pool_root_not_canonical" "on Linux setup refuses a '..' step, which the kernel resolves after links"
    Assert-TestTrue ($refused.Result.Message.Contains("'..'")) "and says why: $($refused.Result.Message)"
    $gitDotDot = Invoke-TestGitSetup $case "gitdotdot" $pool "/usr/bin/../bin/git"
    Assert-TestEqual $gitDotDot.Reason "git_not_canonical" "and a '..' step in -Git"
  }
  # The Git path takes the same harmless spellings.
  $lastSeparator = $script:GitPath.LastIndexOf($script:CleanupSeparator)
  $gitSpelled = if ($script:TestOnWindows) { $script:GitPath.Replace("\", "/") } else { $script:GitPath.Substring(0, $lastSeparator) + "/" + $script:GitPath.Substring($lastSeparator) }
  $spelledGit = Invoke-TestGitSetup $case "gitspell" $pool $gitSpelled
  Assert-TestEqual $spelledGit.Reason "written" "setup accepts a harmless spelling of -Git: $($spelledGit.Result.Message)"
  Assert-TestEqual $spelledGit.Result.Git $script:GitPath "and records it canonically"
}

Invoke-CleanupTestCase "GitRecord 06 without -Git and without a PATH text, setup searches the process PATH; with no git on it, it refuses" -Platform @("Windows", "Linux") {
  $c = New-TestPoolRootCase "gr06" -NoFixture
  $pool = $c.Layout.PoolRoot
  $realDir = [IO.Path]::GetDirectoryName($script:GitPath)
  $emptyDir = Join-Path $c.Case "empty-bin"
  [void] [IO.Directory]::CreateDirectory($emptyDir)
  $join = { param([string[]] $Folders) $Folders -join [IO.Path]::PathSeparator }
  $foundFile = Join-Path $c.Case "cfg-found" "pool-root.json"
  $noneFile = Join-Path $c.Case "cfg-none" "pool-root.json"

  # The internal call as the public script makes it, with -Git and -PathValue unbound; the
  # registry step is emptied so that PATH is the source on Windows too.
  $savedPath = [Environment]::GetEnvironmentVariable("PATH")
  try {
    [Environment]::SetEnvironmentVariable("PATH", (& $join @($emptyDir, $realDir)))
    $found = Invoke-PoolRootSetupInternal -PoolRoot $pool -File $foundFile -RegistryCandidates @()
    [Environment]::SetEnvironmentVariable("PATH", $emptyDir)
    $none = Invoke-PoolRootSetupInternal -PoolRoot $pool -File $noneFile -RegistryCandidates @()
  } finally {
    [Environment]::SetEnvironmentVariable("PATH", $savedPath)
  }
  Assert-TestEqual $found.Outcome "written" "with git on the process PATH, setup finds it: $($found.Message)"
  Assert-TestEqual $found.Git $script:GitPath "the git on PATH"
  Assert-TestEqual $found.GitSource "PATH" "from PATH"
  Assert-TestEqual $none.Outcome "refused" "with no git on the process PATH, setup refuses"
  Assert-TestTrue ([string] $none.Message).StartsWith("git_not_found: ", [StringComparison]::Ordinal) "as git_not_found: $($none.Message)"
  Assert-TestTrue (-not [IO.Directory]::Exists([IO.Path]::GetDirectoryName($noneFile))) "and writes nothing"

  # Linux: the public script itself, without -Git, in a child whose PATH is set.
  if ($script:TestOnLinux) {
    $publicFile = Join-Path $c.Case "cfg-public" "pool-root.json"
    $setup = New-TestPublicSetupProgramCopy $c.Case $publicFile
    $publicNone = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $setup, "-PoolRoot", $pool) $script:ScratchBase -Environment @{ PATH = $emptyDir }
    Assert-TestEqual $publicNone.ExitCode 20 "the public script with no git on PATH refuses"
    Assert-TestTrue ([string] (Get-TestSingleJsonLine $publicNone.Stdout "public setup, nothing on PATH").message).StartsWith("git_not_found: ", [StringComparison]::Ordinal) "as git_not_found"
    $publicFound = Invoke-TestProcess $script:PwshPath @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $setup, "-PoolRoot", $pool) $script:ScratchBase -Environment @{ PATH = (& $join @($emptyDir, $realDir)) }
    Assert-TestEqual $publicFound.ExitCode 0 "the public script finds git on PATH: $($publicFound.Stdout.Trim()) $($publicFound.Stderr.Trim())"
    $publicJson = Get-TestSingleJsonLine $publicFound.Stdout "public setup from PATH"
    Assert-TestEqual ([string] $publicJson.git) $script:GitPath "and records it"
    Assert-TestEqual ([string] $publicJson.git_source) "PATH" "from PATH"
  }
}

Invoke-CleanupTestCase "L24 Linux pool root and file: whole-filesystem mounts are crossed, bind mounts and mount roots refuse, the root must be ext4" -Platform Linux {
  Assert-TestLinuxRoot
  $case = Join-Path $script:FixtureRoot "l24"
  [void] [IO.Directory]::CreateDirectory($case)
  $config = Join-Path $case "config"
  $image = Join-Path $case "fs.ext4"
  $loop = Join-Path $case "loop"
  $tmpfs = Join-Path $case "tmpfs"
  $bindSource = Join-Path $case "bind-source"
  $bindTarget = Join-Path $case "bind-target"
  foreach ($directory in @($loop, $tmpfs, (Join-Path $bindSource "inner" "pool"), $bindTarget)) { [void] [IO.Directory]::CreateDirectory($directory) }
  [void] (Invoke-TestLinuxTool "/usr/bin/truncate" @("-s", "8M", $image))
  [void] (Invoke-TestLinuxTool "/usr/sbin/mkfs.ext4" @("-q", "-F", $image))
  $mounted = [Collections.Generic.List[string]]::new()
  try {
    [void] (Invoke-TestLinuxTool "/usr/bin/mount" @("-o", "loop", $image, $loop)); $mounted.Add($loop)
    [void] (Invoke-TestLinuxTool "/usr/bin/mount" @("-t", "tmpfs", "-o", "size=4m", "tmpfs", $tmpfs)); $mounted.Add($tmpfs)
    Invoke-TestLinuxMount (Join-Path $bindSource "inner") $bindTarget; $mounted.Add($bindTarget)
    foreach ($directory in @((Join-Path $loop "pool"), (Join-Path $tmpfs "pool"))) { [void] [IO.Directory]::CreateDirectory($directory) }

    $expected = [ordered]@{
      "a directory on a whole ext4 filesystem mounted below the case" = @((Join-Path $loop "pool"), "none")
      "the ext4 mount point itself" = @($loop, "pool_root_mount_root")
      "a directory on tmpfs" = @((Join-Path $tmpfs "pool"), "pool_root_filesystem_unsupported")
      "the tmpfs mount point" = @($tmpfs, "pool_root_mount_root")
      "a directory reached through a bind mount of a subdirectory" = @((Join-Path $bindTarget "pool"), "pool_root_mount_in_path")
      "the bind mount point" = @($bindTarget, "pool_root_mount_root")
      "the same directory at its real path" = @((Join-Path $bindSource "inner" "pool"), "none")
    }
    foreach ($item in $expected.GetEnumerator()) {
      Assert-TestEqual (Get-TestPoolRootReasonFor $config ([string] $item.Value[0])) $item.Value[1] "Linux pool root: $($item.Key)"
    }

    $pool = Join-Path $bindSource "inner" "pool"
    Assert-TestEqual (Get-TestPoolRootReasonFor (Join-Path $bindTarget "cfg") $pool) "pool_root_file_mount_in_path" "a file reached through a bind mount refuses"
    Assert-TestEqual (Get-TestPoolRootReasonFor (Join-Path $loop "cfg") $pool) "none" "a file on a whole mounted filesystem is accepted"
    $boundFile = New-TestPoolRootFile (Join-Path $case "bound-file") $pool
    $sourceFile = New-TestPoolRootFile (Join-Path $case "bound-source") $pool
    Invoke-TestLinuxMount $sourceFile $boundFile; $mounted.Add($boundFile)
    Assert-TestEqual (Get-TestPoolRootReason $boundFile) "pool_root_file_mount_in_path" "a file that is itself a bind mount refuses"
    Assert-TestEqual (Get-TestPoolRootReason $sourceFile) "none" "the bind source file is accepted"
  } finally {
    for ($index = $mounted.Count - 1; $index -ge 0; $index--) { Invoke-TestLinuxUnmount $mounted[$index] }
  }
}

Invoke-CleanupTestCase "L25 Linux holder report: a zombie process leaves the descriptor scan complete" -Platform Linux {
  Assert-TestLinuxRoot
  $ast = [Management.Automation.Language.Parser]::ParseFile($script:HolderReporterPath, [ref] $null, [ref] $null)
  $definition = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq "Get-HolderLinuxLinkTarget" }, $true)
  . ([scriptblock]::Create($definition.Extent.Text))
  $workspace = Join-Path $script:FixtureRoot "l25"
  $worktree = Join-Path $workspace "worktree"
  [void] [IO.Directory]::CreateDirectory($worktree)
  # The parent execs into sleep, which never reaps its exited child.
  $start = [Diagnostics.ProcessStartInfo]::new("/usr/bin/bash")
  foreach ($argument in @("-c", "/usr/bin/sleep 0.2 & exec /usr/bin/sleep 30")) { $start.ArgumentList.Add($argument) }
  $start.UseShellExecute = $false
  $parent = [Diagnostics.Process]::Start($start)
  try {
    $zombie = $null
    for ($attempt = 0; $attempt -lt 50 -and $null -eq $zombie; $attempt++) {
      Start-Sleep -Milliseconds 100
      foreach ($entry in [IO.Directory]::EnumerateDirectories("/proc")) {
        $name = [IO.Path]::GetFileName($entry)
        if ($name -notmatch '^\d+$') { continue }
        try { $stat = [IO.File]::ReadAllText("$entry/stat") } catch { continue }
        $fields = $stat.Substring($stat.LastIndexOf(")") + 2).Split(" ")
        if ($fields[0] -ceq "Z" -and $fields[1] -eq [string] $parent.Id) { $zombie = $name }
      }
    }
    Assert-TestTrue ($null -ne $zombie) "the instrument: a zombie child of the fixture exists"
    foreach ($kind in @("cwd", "root", "exe")) {
      Assert-TestEqual (Get-HolderLinuxLinkTarget "/proc/$zombie/$kind").State "gone" "a zombie's $kind link is gone, not unreadable"
    }
    $report = Invoke-TestHolderReporter -WorktreePath $worktree -WorkspaceRoot $workspace
    Assert-TestEqual ([string] $report.Json.inspection.handles.state) "complete" "a root scan with a zombie present stays complete"
    $stat = [IO.File]::ReadAllText("/proc/$zombie/stat")
    Assert-TestEqual ($stat.Substring($stat.LastIndexOf(")") + 2).Split(" ")[0]) "Z" "the zombie was still present after the scan"
  } finally {
    try { $parent.Kill() } catch { }
    $parent.WaitForExit()
    $parent.Dispose()
  }
}

Invoke-CleanupTestCase "L26 Linux symbolic link in place of a tracked directory: status refuses it first, the inventory refuses tracked_ancestor_reparse, the real directory is removed" -Platform Linux {
  $c = New-TestLinuxCase "l26-tracked-link"
  $directory = Add-TestTrackedTree $c.Fixture
  $outside = Join-Path $c.Case "outside-tracked"
  [IO.Directory]::Move($directory, $outside)
  [void] [IO.Directory]::CreateSymbolicLink($directory, $outside)
  $outsideBefore = Get-TestRootLinkTargetEvidence $outside
  $status = Invoke-TestGit @("-C", $c.Fixture.Worktree, "status", "--porcelain", "--untracked-files=all")
  Assert-TestTrue ($status.Stdout.StartsWith(" D ", [StringComparison]::Ordinal)) "instrument: Git does not read tracked files through a leading symbolic link and reports them deleted"
  $refused = Invoke-TestLinuxCleanup $c
  Assert-TestEqual $refused.Outcome "refused" "a symbolic link in place of a tracked directory refuses"
  Assert-TestEqual (Get-TestLinuxRefusalReason $c) "worktree_dirty" "status refuses it first"
  Assert-TestRootLinkTargetEvidenceEqual $outsideBefore $outside "the link's target after the refusal"
  Assert-TestTrue (Test-CleanupPathExists $directory) "the link remains"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $c.Build "a.txt"))) "the refusal deleted no generated entry"

  # The inventory refuses the same shape on its own, as on Windows, where status reads through a junction.
  $inventoryReason = {
    Initialize-CleanupLayout $c.Layout
    $state = Get-CleanupGitState $c.Layout $c.Fixture.Worktree $c.Fixture.Head
    $roots = @(ConvertTo-CleanupGeneratedRoots $state.Target @("build"))
    $tracked = @(ConvertFrom-CleanupNulList (Invoke-TestGit @("-C", $c.Fixture.Worktree, "ls-files", "-z")).Stdout)
    try {
      Assert-CleanupFilesystemResiduals $state $roots $tracked
    } catch [Acf.WorktreeCleanup.RefusalException] {
      return [string] $_.Exception.ReasonCode
    }
    return "none"
  }
  Assert-TestEqual (& $inventoryReason) "tracked_ancestor_reparse" "the inventory refuses a link in place of a tracked directory"

  # The confusable: the real tracked directory back in place is admitted and removed.
  Remove-TestLinuxLink $directory
  [IO.Directory]::Move($outside, $directory)
  Assert-TestEqual (& $inventoryReason) "none" "the inventory admits the real tracked directory"
  $before = Get-TestRepositorySnapshot $c.Fixture
  $removed = Invoke-TestLinuxCleanup $c
  Assert-TestRemovedAndPreserved $c.Fixture $before $removed
}

try {
  Set-Location -LiteralPath $script:OriginalLocation.ProviderPath
  [Environment]::CurrentDirectory = $script:OriginalCurrentDirectory
} catch {
  $script:Failed++
  $script:Failures.Add("restore-current-directory :: $($_.Exception.Message)")
}

if ($script:Failed -eq 0) {
  try {
    Remove-TestOwnedTree $script:FixtureRoot
  } catch {
    $script:Failed++
    $script:Failures.Add("success-fixture-cleanup :: $($_.Exception.Message)")
  }
}

$summary = [ordered]@{
  outcome = if ($script:Failed -eq 0) { "passed" } else { "failed" }
  passed = $script:Passed
  failed = $script:Failed
  skipped = $script:Skipped
  case_filter = if ([string]::IsNullOrEmpty($script:CaseFilter)) { $null } else { $script:CaseFilter }
  filtered = $script:Filtered
  retained_fixture_root = if ($script:Failed -eq 0) { $null } else { $script:FixtureRoot }
  short_alias_capability = $script:ShortAliasCapability
  linux_casefold_capability = $script:LinuxCasefoldCapability
  linux_drvfs_probe = $script:LinuxDrvfsProbe
  failures = @($script:Failures)
  skips = @($script:Skips)
}
[Console]::Out.WriteLine(($summary | ConvertTo-Json -Compress -Depth 4))
if ($script:Failed -gt 0) { exit 1 }
exit 0
