#requires -Version 7.4

<#
Self-contained suite for scripts/remove-test-root.ps1. Linux removal is held in v1: on Linux
only the case asserting the up-front refusal runs; every other case skips with that reason. It
creates one GUID-owned fixture beneath <agent work folder>\remove-test-root-tests
(OPENCODE_WORK_DIR, else the OS temp folder's opencode folder), runs the program through its
internal seam with a fixture pool-root file, and removes the fixture only when every case
passed; failed fixtures are kept. Each safety refusal is paired with a confusable control that
must remove, and outside material is compared by identity and bytes, before the outcome where
a sentinel's loss is the point. RTR_CASE_FILTER (a case-sensitive regex over case names) runs a
subset, for mutation runs. The program is never run on a real root.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:SuiteProgram = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\scripts\remove-test-root.ps1"))
$script:SuiteShareDeleteHolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "fixtures\hold-file-share-delete.ps1"))
$script:SuiteNoDeleteShareHolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "fixtures\hold-file-open.ps1"))
$script:SuiteModuleHolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "fixtures\hold-module-loaded.ps1"))
$script:SuiteMappedHolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "fixtures\hold-file-mapped.ps1"))
$script:SuiteOnWindows = [bool] $IsWindows
$script:SuiteOnLinux = [bool] $IsLinux
$script:SuitePwsh = [Environment]::ProcessPath
$script:SuiteGit = if (-not [string]::IsNullOrEmpty($env:RTR_TEST_GIT)) { $env:RTR_TEST_GIT } elseif ($script:SuiteOnWindows) { "C:\Program Files\Git\cmd\git.exe" } else { "/usr/bin/git" }
$script:SuiteScratchParent = if ($env:OPENCODE_WORK_DIR) { $env:OPENCODE_WORK_DIR } elseif ($script:SuiteOnWindows) { Join-Path ([IO.Path]::GetTempPath()) "opencode" } else { "/tmp" }
$script:SuiteScratchBase = [IO.Path]::GetFullPath((Join-Path $script:SuiteScratchParent "remove-test-root-tests"))
$script:SuiteFixtureRoot = Join-Path $script:SuiteScratchBase ([Guid]::NewGuid().ToString("D"))
$script:SuiteCaseFilter = $env:RTR_CASE_FILTER
$script:SuitePassed = 0
$script:SuiteFailed = 0
$script:SuiteSkipped = 0
$script:SuiteFiltered = 0
$script:SuiteCaseIndex = 0
$script:SuiteFailures = [Collections.Generic.List[string]]::new()
$script:SuiteSkips = [Collections.Generic.List[string]]::new()

$script:SuiteMarker = '{"session":"suite","project":"agentic-design","purpose":"remove-test-root suite fixture","release":"when the case ends"}'
$script:SuiteZeroDigest = "0" * 64

if (-not [IO.Directory]::Exists($script:SuiteScratchParent)) {
  throw "The scratch parent (agent work folder or OpenCode temp folder) does not exist: $script:SuiteScratchParent"
}
[void] [IO.Directory]::CreateDirectory($script:SuiteScratchBase)
$baseMarker = Join-Path $script:SuiteScratchBase "owner.json"
if (-not [IO.File]::Exists($baseMarker)) {
  [IO.File]::WriteAllText($baseMarker, ([ordered]@{
    session = $(if ($env:OPENCODE_SESSION_ID) { $env:OPENCODE_SESSION_ID } else { "unknown" })
    project = "agentic-design"
    purpose = "remove-test-root suite fixtures; failed ones kept for diagnosis"
    release = "each failed fixture once diagnosed"
  } | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
}
[void] [IO.Directory]::CreateDirectory($script:SuiteFixtureRoot)
[IO.File]::WriteAllText((Join-Path $script:SuiteFixtureRoot ".rtr-test-owner.json"),
  ('{"owner":"remove-test-root.tests.ps1","id":"' + [IO.Path]::GetFileName($script:SuiteFixtureRoot) + '"}'), [Text.UTF8Encoding]::new($false))
$script:SuiteOriginalLocation = Get-Location
Set-Location -LiteralPath $script:SuiteScratchBase
[Environment]::CurrentDirectory = $script:SuiteScratchBase

. $script:SuiteProgram -Root "dot-source-only" -Survey

# A fixture installation: pool root and pool-root file (schema 2) naming the suite's Git.
$script:SuitePoolDir = Join-Path $script:SuiteFixtureRoot "pool"
$script:SuiteConfigDir = Join-Path $script:SuiteFixtureRoot "config"
[void] [IO.Directory]::CreateDirectory($script:SuitePoolDir)
[void] [IO.Directory]::CreateDirectory($script:SuiteConfigDir)
$script:SuitePoolFile = Join-Path $script:SuiteConfigDir "pool-root.json"
$script:SuiteNoPoolFile = Join-Path $script:SuiteConfigDir "absent-pool-root.json"
[IO.File]::WriteAllText($script:SuitePoolFile, ([ordered]@{ schema = 2; pool_root = $script:SuitePoolDir; git = $script:SuiteGit } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))

if ($script:SuiteOnWindows -and -not ("RtrSuite.Tag" -as [type])) {
  Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
namespace RtrSuite {
  public static class Tag {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFileW(string n, uint a, uint s, IntPtr sa, uint d, uint f, IntPtr t);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, uint inSize, IntPtr outBuf, uint outSize, out uint ret, IntPtr ov);
    // Sets a third-party (non-Microsoft) reparse tag with a GUID buffer; no privilege needed.
    public static int Set(string path, uint tag) {
      var h = CreateFileW(@"\\?\" + path, 0x40000000, 0, IntPtr.Zero, 3, 0x02000000 | 0x00200000, IntPtr.Zero);
      if (h.IsInvalid) return Marshal.GetLastWin32Error();
      using (h) {
        byte[] buf = new byte[28];
        BitConverter.GetBytes(tag).CopyTo(buf, 0);
        BitConverter.GetBytes((ushort)4).CopyTo(buf, 4);
        Guid.NewGuid().ToByteArray().CopyTo(buf, 8);
        uint ret;
        return DeviceIoControl(h, 0x000900A4, buf, (uint)buf.Length, IntPtr.Zero, 0, out ret, IntPtr.Zero) ? 0 : Marshal.GetLastWin32Error();
      }
    }
  }
  public static class Acl {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFileW(string n, uint a, uint s, IntPtr sa, uint d, uint f, IntPtr t);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern uint GetSecurityInfo(SafeFileHandle h, int type, uint info, IntPtr owner, IntPtr group, out IntPtr dacl, IntPtr sacl, out IntPtr sd);
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool ConvertSecurityDescriptorToStringSecurityDescriptorW(IntPtr sd, uint rev, uint info, out IntPtr s, out uint len);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
    // The object's own DACL as SDDL, read through a READ_CONTROL handle: the link itself unless follow.
    public static string Dacl(string path, bool follow) {
      var h = CreateFileW(@"\\?\" + path, 0x00020000, 7, IntPtr.Zero, 3, follow ? 0x02000000u : 0x02200000u, IntPtr.Zero);
      if (h.IsInvalid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
      using (h) {
        IntPtr dacl, sd;
        uint r = GetSecurityInfo(h, 1, 4, IntPtr.Zero, IntPtr.Zero, out dacl, IntPtr.Zero, out sd);
        if (r != 0) throw new System.ComponentModel.Win32Exception((int)r);
        IntPtr s; uint len;
        try { if (!ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, 1, 4, out s, out len)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); }
        finally { LocalFree(sd); }
        string text = Marshal.PtrToStringUni(s); LocalFree(s); return text;
      }
    }
  }
}
'@
}

function Invoke-TestIcacls {
  # icacls, started hidden; /L in Arguments acts on a link itself rather than its target.
  param([Parameter(Mandatory)] [string[]] $Arguments)
  $run = Invoke-CleanupProcess -FileName (Join-Path $env:SystemRoot "System32\icacls.exe") -Arguments $Arguments
  if ($run.ExitCode -ne 0) { throw "icacls $($Arguments -join ' ') failed: $($run.Stdout) $($run.Stderr)" }
}

function Get-TestEveryoneDenyMask {
  # The access mask Everyone (S-1-1-0) is denied in the object's own DACL; -Link reads a link
  # itself, not its target.
  param([Parameter(Mandatory)] [string] $Path, [switch] $Link)
  $descriptor = [Security.AccessControl.RawSecurityDescriptor]::new([RtrSuite.Acl]::Dacl($Path, -not $Link))
  $mask = 0
  foreach ($ace in $descriptor.DiscretionaryAcl) {
    if ($ace -is [Security.AccessControl.CommonAce] -and $ace.AceQualifier -eq [Security.AccessControl.AceQualifier]::AccessDenied -and $ace.SecurityIdentifier.Value -ceq "S-1-1-0") { $mask = $mask -bor $ace.AccessMask }
  }
  return $mask
}

# ---------------------------------------------------------------------------- harness

function Invoke-TestCase {
  [CmdletBinding(PositionalBinding = $false)]
  param(
    [Parameter(Mandatory, Position = 0)] [string] $Name,
    [ValidateSet("both", "windows", "linux")] [string] $Platform = "both",
    [Parameter(Mandatory, Position = 1)] [scriptblock] $Body
  )

  if (-not [string]::IsNullOrEmpty($script:SuiteCaseFilter) -and $Name -cnotmatch $script:SuiteCaseFilter) {
    $script:SuiteFiltered++
    return
  }
  # Linux removal is held in v1: on Linux only the cases marked linux run (the up-front refusal).
  if ($Platform -ne "linux" -and -not $script:SuiteOnWindows) { $script:SuiteSkipped++; $script:SuiteSkips.Add("$Name :: Linux removal held in v1."); return }
  if ($Platform -eq "linux" -and -not $script:SuiteOnLinux) { $script:SuiteSkipped++; $script:SuiteSkips.Add("$Name :: Linux-only case."); return }
  $script:SuiteCaseIndex++
  $case = Join-Path $script:SuiteFixtureRoot ("{0:D3}" -f $script:SuiteCaseIndex)
  [void] [IO.Directory]::CreateDirectory($case)
  try {
    & $Body $case
    $script:SuitePassed++
  } catch {
    $script:SuiteFailed++
    $script:SuiteFailures.Add("$Name :: $($_.Exception.Message) [case $case]")
  } finally {
    Set-Location -LiteralPath $script:SuiteScratchBase
    [Environment]::CurrentDirectory = $script:SuiteScratchBase
  }
}

function Assert-TestTrue {
  param([Parameter(Mandatory)] [bool] $Condition, [Parameter(Mandatory)] [string] $Message)
  if (-not $Condition) { throw "assertion failed: $Message" }
}

function Assert-TestEqual {
  param([AllowNull()] $Actual, [AllowNull()] $Expected, [Parameter(Mandatory)] [string] $Message)
  if (-not [string]::Equals([string] $Actual, [string] $Expected, [StringComparison]::Ordinal)) {
    throw "assertion failed: $Message (expected '$Expected', got '$Actual')"
  }
}

function Join-TestPath {
  param([Parameter(Mandatory)] [string] $Base, [Parameter(Mandatory)] [string] $Rel)
  return Join-Path $Base $Rel.Replace("/", [IO.Path]::DirectorySeparatorChar)
}

function Write-TestFile {
  param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] [AllowEmptyString()] [string] $Text)
  [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
  [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function New-TestRoot {
  param(
    [Parameter(Mandatory)] [string] $Parent,
    [Parameter(Mandatory)] [string] $Name,
    [AllowNull()] [string] $MarkerJson = $script:SuiteMarker,
    [hashtable] $Files = @{}
  )
  $path = Join-Path $Parent $Name
  [void] [IO.Directory]::CreateDirectory($path)
  # A [string] parameter turns $null into "": no marker is written for either.
  if (-not [string]::IsNullOrEmpty($MarkerJson)) { Write-TestFile (Join-Path $path "owner.json") $MarkerJson }
  foreach ($rel in $Files.Keys) { Write-TestFile (Join-TestPath $path $rel) ([string] $Files[$rel]) }
  return $path
}

function New-TestMarker {
  param([hashtable] $Extra = @{}, [string[]] $Omit = @())
  $marker = [ordered]@{ session = "suite"; project = "agentic-design"; purpose = "remove-test-root suite fixture"; release = "when the case ends" }
  foreach ($key in $Omit) { $marker.Remove($key) }
  foreach ($key in $Extra.Keys) { $marker[$key] = $Extra[$key] }
  return ($marker | ConvertTo-Json -Compress -Depth 5)
}

function Test-TestPresent {
  param([Parameter(Mandatory)] [string] $Path)
  return Test-CleanupPathExists $Path
}

function New-TestDirectoryLink {
  # Windows: a junction (no privilege needed). Linux: a symbolic link.
  param([Parameter(Mandatory)] [string] $Link, [Parameter(Mandatory)] [string] $Target)
  if ($script:SuiteOnWindows) {
    [void] (New-Item -ItemType Junction -Path $Link -Target $Target)
  } else {
    [void] [IO.Directory]::CreateSymbolicLink($Link, $Target)
  }
}

function Get-TestSnapshot {
  # Every entry under Path, no-follow: kind, identity, attributes, link count, link text, and
  # for a file its SHA-256. Links are recorded, never entered.
  param([Parameter(Mandatory)] [string] $Path)
  $lines = [Collections.Generic.List[string]]::new()
  $stack = [Collections.Generic.Stack[object]]::new()
  $stack.Push(@($Path, ""))
  while ($stack.Count -gt 0) {
    $item = $stack.Pop()
    $meta = [Acf.WorktreeCleanup.Native]::GetEntryMetadata($item[0])
    $detail = "$($meta.Kind)|$($meta.VolumeSerial):$($meta.FileId)|$($meta.Attributes)|$($meta.LinkCount)"
    if ($meta.Kind -eq "file") {
      $stream = [IO.FileStream]::new($item[0], [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
      try { $detail += "|" + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) } finally { $stream.Dispose() }
    } elseif ($meta.Kind -eq "reparse" -or $meta.Kind -eq "symlink") {
      try { $detail += "|" + [Acf.WorktreeCleanup.Native]::GetReparseData($item[0]).Target } catch { $detail += "|?" }
    }
    $lines.Add("$($item[1])=$detail")
    if ($meta.Kind -eq "directory") {
      foreach ($child in (Get-CleanupDirectoryEntries $item[0])) {
        $stack.Push(@($child, ($item[1] + "/" + [IO.Path]::GetFileName($child))))
      }
    }
  }
  $lines.Sort([StringComparer]::Ordinal)
  return ($lines -join "`n")
}

function Invoke-TestSurvey {
  param([Parameter(Mandatory)] [string] $Path, [string] $PoolFile = $script:SuitePoolFile)
  return Invoke-RtrInternal -Root $Path -Mode "Survey" -PoolRootFile $PoolFile
}

function Invoke-TestRemove {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Digest,
    [string] $PoolFile = $script:SuitePoolFile,
    [AllowNull()] [scriptblock] $Each,
    [AllowNull()] [scriptblock] $Before
  )
  return Invoke-RtrInternal -Root $Path -Mode "Remove" -ExpectedInventory $Digest -Authority "suite: test-owned fixture" -Kept "none" -PoolRootFile $PoolFile -EachDeleteHook $Each -BeforeDeleteHook $Before
}

function Get-TestDigest {
  param([Parameter(Mandatory)] [string] $Path, [string] $PoolFile = $script:SuitePoolFile)
  $survey = Invoke-TestSurvey $Path $PoolFile
  Assert-TestEqual $survey["outcome"] "surveyed" "survey of $Path ($($survey["reason"]): $($survey["message"]))"
  return [string] $survey["inventory"]["digest"]
}

function Invoke-TestSurveyAndRemove {
  param([Parameter(Mandatory)] [string] $Path, [string] $PoolFile = $script:SuitePoolFile)
  return Invoke-TestRemove $Path (Get-TestDigest $Path $PoolFile) $PoolFile
}

function Assert-TestRefused {
  param([Parameter(Mandatory)] $Result, [Parameter(Mandatory)] [string] $Reason, [Parameter(Mandatory)] [string] $What)
  Assert-TestEqual $Result["outcome"] "refused" "$What outcome ($($Result["reason"]): $($Result["message"]))"
  Assert-TestEqual $Result["reason"] $Reason "$What reason ($($Result["message"]))"
}

function Assert-TestRemoved {
  param([Parameter(Mandatory)] $Result, [Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] [string] $What)
  Assert-TestEqual $Result["outcome"] "removed" "$What outcome ($($Result["reason"]): $($Result["message"]))"
  Assert-TestTrue (-not (Test-TestPresent $Path)) "$What is gone"
}

function Assert-TestRefusedAndIntact {
  # The survey and a removal attempt both refuse with Reason, and the tree (and any outside
  # material) is unchanged by identity and bytes.
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Reason,
    [string] $PoolFile = $script:SuitePoolFile,
    [string[]] $Outside = @(),
    # Liveness refusals come after the digest comparison: pass a digest surveyed before the
    # holder started so the removal attempt reaches them.
    [string] $Digest = $script:SuiteZeroDigest
  )
  $before = Get-TestSnapshot $Path
  $outsideBefore = @($Outside | ForEach-Object { Get-TestSnapshot $_ })
  Assert-TestRefused (Invoke-TestSurvey $Path $PoolFile) $Reason "survey"
  Assert-TestRefused (Invoke-TestRemove $Path $Digest $PoolFile) $Reason "removal"
  Assert-TestEqual (Get-TestSnapshot $Path) $before "the refused tree is unchanged"
  for ($index = 0; $index -lt $Outside.Count; $index++) {
    Assert-TestEqual (Get-TestSnapshot $Outside[$index]) $outsideBefore[$index] "outside material is unchanged: $($Outside[$index])"
  }
}

function Invoke-TestGit {
  param([Parameter(Mandatory)] [string[]] $Arguments)
  $run = Invoke-CleanupProcess -FileName $script:SuiteGit -Arguments (@("-c", "user.name=suite", "-c", "user.email=suite@example.invalid", "-c", "core.longpaths=true", "-c", "init.defaultBranch=main") + $Arguments) -GitEnvironment
  if ($run.ExitCode -ne 0) { throw "git $($Arguments -join ' ') failed: $($run.Stderr)" }
  return $run.Stdout
}

function New-TestRepository {
  param([Parameter(Mandatory)] [string] $Path, [hashtable] $Files = @{ "tracked.txt" = "tracked" })
  [void] [IO.Directory]::CreateDirectory($Path)
  [void] (Invoke-TestGit @("init", "-q", $Path))
  foreach ($rel in $Files.Keys) { Write-TestFile (Join-TestPath $Path $rel) ([string] $Files[$rel]) }
  [void] (Invoke-TestGit @("-C", $Path, "add", "-A"))
  [void] (Invoke-TestGit @("-C", $Path, "commit", "-q", "-m", "fixture"))
  return $Path
}

function Start-TestHolder {
  param(
    [Parameter(Mandatory)] [ValidateSet("share-delete", "no-delete-share", "cwd", "module", "mapped-ro", "mapped-rw")] [string] $Kind,
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Case
  )
  $ready = Join-Path $Case ("ready-" + [Guid]::NewGuid().ToString("N"))
  $file = $script:SuitePwsh
  $working = $script:SuiteScratchBase
  $arguments = switch ($Kind) {
    "share-delete" { @("-NoProfile", "-NonInteractive", "-File", $script:SuiteShareDeleteHolder, "-Path", $Path, "-ReadyPath", $ready) }
    "no-delete-share" { @("-NoProfile", "-NonInteractive", "-File", $script:SuiteNoDeleteShareHolder, "-Path", $Path, "-ReadyPath", $ready) }
    "cwd" { $working = $Path; @("-NoProfile", "-NonInteractive", "-Command", "[IO.File]::WriteAllText('$ready', 'ready'); [void] [Console]::In.ReadLine()") }
    "module" { @("-NoProfile", "-NonInteractive", "-File", $script:SuiteModuleHolder, $ready, $Path) }
    "mapped-ro" { @("-NoProfile", "-NonInteractive", "-File", $script:SuiteMappedHolder, "-Path", $Path, "-ReadyPath", $ready) }
    "mapped-rw" { @("-NoProfile", "-NonInteractive", "-File", $script:SuiteMappedHolder, "-Path", $Path, "-ReadyPath", $ready, "-Writable") }

  }
  $start = [Diagnostics.ProcessStartInfo]::new($file)
  foreach ($argument in $arguments) { $start.ArgumentList.Add($argument) }
  $start.WorkingDirectory = $working
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardInput = $true
  $process = [Diagnostics.Process]::Start($start)
  for ($index = 0; $index -lt 150 -and -not [IO.File]::Exists($ready); $index++) { Start-Sleep -Milliseconds 100 }
  if (-not [IO.File]::Exists($ready)) {
    try { $process.Kill($true) } catch { }
    throw "the $Kind holder did not become ready"
  }
  [IO.File]::Delete($ready)
  return $process
}

function Stop-TestHolder {
  param([AllowNull()] $Process)
  if ($null -eq $Process) { return }
  try { $Process.StandardInput.WriteLine("done") } catch { }
  if (-not $Process.WaitForExit(15000)) { try { $Process.Kill($true) } catch { } }
  $Process.Dispose()
}


function Remove-TestOwnedTree {
  # Fixture-only remover: the suite's own GUID fixture, no-follow, links unlinked by name,
  # bottom up. It may clear ReadOnly on its own fixture files; the program never does.
  param([Parameter(Mandatory)] [string] $Path)
  if (-not (Test-CleanupPathWithin $Path $script:SuiteFixtureRoot -AllowEqual) -or
      -not [IO.File]::Exists((Join-Path $script:SuiteFixtureRoot ".rtr-test-owner.json"))) {
    throw "refusing to remove a path outside the suite fixture: $Path"
  }
  Remove-TestOwnedEntry $Path
}

function Remove-TestOwnedEntry {
  param([Parameter(Mandatory)] [string] $Path)
  if (-not (Test-CleanupPathWithin $Path $script:SuiteFixtureRoot -AllowEqual)) { throw "refusing to remove a path outside the suite fixture: $Path" }
  $meta = [Acf.WorktreeCleanup.Native]::GetEntryMetadata($Path)
  if ($meta.Kind -eq "directory") {
    if (-not $script:SuiteOnWindows -and $meta.MountRoot) { throw "a mount remains in the fixture: $Path" }
    foreach ($child in (Get-CleanupDirectoryEntries $Path)) { Remove-TestOwnedEntry $child }
    $code = [Acf.WorktreeCleanup.Native]::DeleteExact($Path, $true)
  } else {
    if ($script:SuiteOnWindows -and ($meta.Attributes -band 1) -ne 0 -and $meta.Kind -eq "file") {
      [IO.File]::SetAttributes($Path, [IO.FileAttributes]::Normal)
    }
    $directory = $script:SuiteOnWindows -and $meta.Kind -eq "reparse" -and (($meta.Attributes -band 16) -ne 0)
    $code = [Acf.WorktreeCleanup.Native]::DeleteExact($Path, $directory)
  }
  if ($code -ne 0) { throw "fixture removal failed ($code): $Path" }
}

function Use-TestFunction {
  # Replaces a script-scope function for one block, then restores it.
  param([Parameter(Mandatory)] [string] $Name, [Parameter(Mandatory)] [scriptblock] $Replacement, [Parameter(Mandatory)] [scriptblock] $Block)
  $original = (Get-Item "function:$Name").ScriptBlock
  Set-Item "function:script:$Name" $Replacement
  try { & $Block } finally { Set-Item "function:script:$Name" $original }
}

# ---------------------------------------------------------------------------- root and marker

Invoke-TestCase "root: forms that name no removable root refuse before anything is read" {
  param($case)
  $filesystemRoot = if ($script:SuiteOnWindows) { [IO.Path]::GetPathRoot($case) } else { "/" }
  Assert-TestRefused (Invoke-TestSurvey $filesystemRoot) "root_filesystem_root" "a filesystem root"
  Assert-TestRefused (Invoke-TestSurvey (Join-Path $case "missing")) "root_missing" "a missing root"
  $file = Join-Path $case "file.txt"; Write-TestFile $file "x"
  Assert-TestRefused (Invoke-TestSurvey $file) "root_not_directory" "a file"
  Assert-TestRefused (Invoke-TestSurvey "relative-root") "path_not_absolute" "a relative path"
}

Invoke-TestCase "marker: an unmarked folder (a wrong or truncated path) refuses marker_missing and keeps its contents" {
  param($case)
  $folder = New-TestRoot $case "unmarked" -MarkerJson $null -Files @{ "a.txt" = "a"; "sub/b.txt" = "b" }
  Assert-TestRefusedAndIntact $folder "marker_missing"
  Write-TestFile (Join-Path $folder "owner.json") $script:SuiteMarker
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $folder) $folder "the same folder once marked"
}

Invoke-TestCase "marker: a marked container with a marked child refuses nested_marker; the child alone, then the container, remove" {
  param($case)
  $container = New-TestRoot $case "container" -Files @{ "loose.txt" = "loose" }
  $child = New-TestRoot $container "child" -MarkerJson (New-TestMarker @{ session = "another-session" }) -Files @{ "work.txt" = "child work" }
  Assert-TestRefusedAndIntact $container "nested_marker"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $child) $child "the marked child on its own"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $container) $container "the container once its child is gone"
}

Invoke-TestCase "marker: a recorded root that names another folder refuses marker_root_mismatch; a matching or absent root removes" {
  param($case)
  $original = New-TestRoot $case "original" -Files @{ "a.txt" = "a" }
  Write-TestFile (Join-Path $original "owner.json") (New-TestMarker @{ root = $original })
  $copy = New-TestRoot $case "copy" -MarkerJson $null -Files @{ "a.txt" = "a" }
  [IO.File]::Copy((Join-Path $original "owner.json"), (Join-Path $copy "owner.json"))
  Assert-TestRefusedAndIntact $copy "marker_root_mismatch" -Outside @($original)
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $original) $original "the root its marker names"
  $legacy = New-TestRoot $case "legacy" -Files @{ "a.txt" = "a" }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $legacy) $legacy "a marker without root"
}

Invoke-TestCase "marker: stop fields refuse (hold, credentials, release not passed); past and condition releases remove" {
  param($case)
  $today = [DateTime]::Now.ToString("yyyy-MM-dd")
  $tomorrow = [DateTime]::Now.AddDays(1).ToString("yyyy-MM-dd")
  $yesterday = [DateTime]::Now.AddDays(-1).ToString("yyyy-MM-dd")
  $refusals = @(
    @("hold-object", (New-TestMarker @{ hold = @{ reason = "keep for review" } }), "marker_hold"),
    @("hold-string", (New-TestMarker @{ hold = "Interlink hold" }), "marker_hold"),
    @("hold-expired", (New-TestMarker @{ hold = @{ reason = "keep"; until = "2020-01-01" } }), "marker_hold"),
    @("credentials", (New-TestMarker @{ credentials = $true }), "marker_credentials"),
    @("release-tomorrow", (New-TestMarker @{ release = $tomorrow }), "marker_release_not_reached"),
    @("release-today", (New-TestMarker @{ release = $today }), "marker_release_not_reached")
  )
  foreach ($row in $refusals) {
    $root = New-TestRoot $case $row[0] -MarkerJson $row[1] -Files @{ "a.txt" = "a" }
    Assert-TestRefusedAndIntact $root $row[2]
  }
  foreach ($row in @(@("release-yesterday", (New-TestMarker @{ release = $yesterday })), @("release-condition", (New-TestMarker @{ release = "after the run's report is committed" })), @("credentials-false", (New-TestMarker @{ credentials = $false })))) {
    $root = New-TestRoot $case $row[0] -MarkerJson $row[1] -Files @{ "a.txt" = "a" }
    Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root $row[0]
  }
}

Invoke-TestCase "marker: malformed markers refuse marker_malformed; a byte-order mark and unknown keys are tolerated" {
  param($case)
  $rows = @(
    @("no-purpose", (New-TestMarker -Omit @("purpose"))),
    @("blank-session", (New-TestMarker @{ session = "  " })),
    @("credentials-text", (New-TestMarker @{ credentials = "yes" })),
    @("impossible-date", (New-TestMarker @{ release = "2026-02-30" })),
    @("hold-null", '{"session":"s","project":"p","purpose":"q","release":"r","hold":null}'),
    @("hold-no-reason", (New-TestMarker @{ hold = @{ until = "2026-01-01" } })),
    @("hold-bad-until", (New-TestMarker @{ hold = @{ reason = "r"; until = "soon" } })),
    @("duplicate-key", '{"session":"s","session":"t","project":"p","purpose":"q","release":"r"}'),
    @("duplicate-hold-key", '{"session":"s","project":"p","purpose":"q","release":"r","hold":{"reason":"a","reason":"b"}}'),
    @("not-json", '{"session":'),
    @("array", '[]'),
    @("trailing-comma", '{"session":"s","project":"p","purpose":"q","release":"r",}'),
    @("relative-root", (New-TestMarker @{ root = "relative" })),
    @("oversize", (New-TestMarker @{ padding = ("x" * 70000) }))
  )
  foreach ($row in $rows) {
    $root = New-TestRoot $case $row[0] -MarkerJson $row[1] -Files @{ "a.txt" = "a" }
    Assert-TestRefusedAndIntact $root "marker_malformed"
  }
  $bom = New-TestRoot $case "bom" -MarkerJson $null -Files @{ "a.txt" = "a" }
  [IO.File]::WriteAllBytes((Join-Path $bom "owner.json"), [byte[]] (@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes((New-TestMarker @{ keep_reason = "note"; retention = "x" }))))
  $survey = Invoke-TestSurvey $bom
  Assert-TestEqual $survey["outcome"] "surveyed" "a BOM marker with unknown keys surveys"
  Assert-TestEqual (@($survey["marker"]["other_keys"]) -join ",") "keep_reason,retention" "unknown keys are named, not echoed"
  Assert-TestRemoved (Invoke-TestRemove $bom $survey["inventory"]["digest"]) $bom "the BOM marker root"
}

Invoke-TestCase "marker: two marker forms refuse marker_ambiguous; a marker that is a directory or a link is never read" {
  param($case)
  $both = New-TestRoot $case "both" -Files @{ "workspace-manifest.json" = "{}" }
  Assert-TestRefusedAndIntact $both "marker_ambiguous"
  $directory = New-TestRoot $case "dir-marker" -MarkerJson $null -Files @{ "owner.json/inner.txt" = "x" }
  Assert-TestRefusedAndIntact $directory "marker_malformed"
  $elsewhere = New-TestRoot $case "real-marker-dir" -MarkerJson $null
  $linked = New-TestRoot $case "linked-marker" -MarkerJson $null -Files @{ "a.txt" = "a" }
  New-TestDirectoryLink (Join-Path $linked "owner.json") $elsewhere
  Assert-TestRefusedAndIntact $linked "marker_malformed" -Outside @($elsewhere)
}

Invoke-TestCase "location: Artifacts_Data or Artifacts_User above or inside the root refuses; Artifacts_Agents removes" {
  param($case)
  $above = New-TestRoot (Join-Path $case "Artifacts_Data") "root" -Files @{ "a.txt" = "a" }
  Assert-TestRefusedAndIntact $above "protected_location"
  $inside = New-TestRoot $case "inside" -Files @{ "sub/Artifacts_User/note.txt" = "user note" }
  Assert-TestRefusedAndIntact $inside "protected_location"
  $control = New-TestRoot $case "control" -Files @{ "sub/Artifacts_Agents/report.md" = "agent report" }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $control) $control "a root holding Artifacts_Agents"
}

Invoke-TestCase "location: the caller's current directory inside the root refuses" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "sub/a.txt" = "a" }
  Set-Location -LiteralPath (Join-Path $root "sub")
  Assert-TestRefused (Invoke-TestSurvey $root) "current_directory_inside_target" "a survey run from inside the root"
  Set-Location -LiteralPath $script:SuiteScratchBase
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the same root from outside"
}

Invoke-TestCase "location: a root holding the pool root or this program refuses" {
  param($case)
  $root = New-TestRoot $case "holder" -Files @{ "pool/keep.txt" = "pool" }
  $config = Join-Path $case "config"
  [void] [IO.Directory]::CreateDirectory($config)
  $file = Join-Path $config "pool-root.json"
  [IO.File]::WriteAllText($file, ([ordered]@{ schema = 2; pool_root = (Join-Path $root "pool"); git = $script:SuiteGit } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
  Assert-TestRefusedAndIntact $root "root_contains_pool" -PoolFile $file
  $saved = $script:RtrProgramDirectory
  $script:RtrProgramDirectory = Join-Path $root "pool"
  try { Assert-TestRefused (Invoke-TestSurvey $root) "root_contains_program" "a root holding the program" } finally { $script:RtrProgramDirectory = $saved }
}

Invoke-TestCase "chain: a root reached through a link, or itself a link, refuses reparse_ancestor; the real path removes" {
  param($case)
  $real = Join-Path $case "real"
  $root = New-TestRoot $real "root" -Files @{ "a.txt" = "a" }
  New-TestDirectoryLink (Join-Path $case "via") $real
  Assert-TestRefusedAndIntact (Join-Path $case "via\root".Replace("\", [IO.Path]::DirectorySeparatorChar)) "reparse_ancestor" -Outside @($real)
  $target = New-TestRoot $case "target" -Files @{ "b.txt" = "b" }
  New-TestDirectoryLink (Join-Path $case "linked-root") $target
  Assert-TestRefused (Invoke-TestSurvey (Join-Path $case "linked-root")) "reparse_ancestor" "a root that is a link"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $target "b.txt"))) "the linked root's target is intact"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the root by its real path"
}

Invoke-TestCase "root: an alias spelling refuses root_alias (DOS coordinate seam)" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  Use-TestFunction "Get-CleanupDosPath" { param([string] $Path) return "C:\some\other\spelling" } {
    Assert-TestRefused (Invoke-TestSurvey $root) "root_alias" "an alias spelling"
  }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the canonical spelling"
}

# ---------------------------------------------------------------------------- links, kinds, attributes

Invoke-TestCase "links: a link to an outside folder is removed by name; the outside folder and a dangling link's absence are intact" {
  param($case)
  $outside = New-TestRoot $case "outside" -MarkerJson $null -Files @{ "sentinel.txt" = "outside bytes"; "deep/s2.txt" = "s2" }
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  New-TestDirectoryLink (Join-Path $root "to-outside") $outside
  $gone = New-TestRoot $case "gone" -MarkerJson $null
  New-TestDirectoryLink (Join-Path $root "dangling") $gone
  Remove-TestOwnedTree $gone
  $before = Get-TestSnapshot $outside
  $survey = Invoke-TestSurvey $root
  Assert-TestEqual $survey["outcome"] "surveyed" "survey ($($survey["reason"]): $($survey["message"]))"
  Assert-TestEqual $survey["inventory"]["links"] 2 "both links are inventoried, not entered"
  Assert-TestEqual $survey["inventory"]["entries"] ($survey["top_level_count"] + 1) "the inventory holds the root and its top-level entries only: nothing behind either link was listed"
  $result = Invoke-TestRemove $root $survey["inventory"]["digest"]
  Assert-TestEqual (Get-TestSnapshot $outside) $before "the link target is intact by identity and bytes"
  Assert-TestRemoved $result $root "the root with links"
}

Invoke-TestCase "links: a volume mount point inside the root refuses mount_point_inside_root (reparse-data seam)" -Platform windows {
  param($case)
  $outside = New-TestRoot $case "outside" -MarkerJson $null -Files @{ "s.txt" = "s" }
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  New-TestDirectoryLink (Join-Path $root "mounted") $outside
  Use-TestFunction "Get-RtrReparseData" { param([string] $Path) return [pscustomobject]@{ Tag = [uint32] 2684354563; Kind = "mount_point"; Target = "\??\Volume{00000000-0000-0000-0000-000000000000}\"; Relative = $false } } {
    Assert-TestRefusedAndIntact $root "mount_point_inside_root" -Outside @($outside)
  }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the same root with an ordinary junction"
}

Invoke-TestCase "links: a reparse point other than a junction refuses reparse_unsupported" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a"; "tagged.bin" = "t" }
  Assert-TestEqual ([RtrSuite.Tag]::Set((Join-Path $root "tagged.bin"), [uint32] 0x99)) 0 "a third-party tag is set"
  Assert-TestRefusedAndIntact $root "reparse_unsupported"
  $control = New-TestRoot $case "control" -Files @{ "a.txt" = "a"; "plain.bin" = "t" }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $control) $control "the same root without the tag"
}

Invoke-TestCase "junction ACL: a junction whose own ACL denies listing, its target inside the root, is surveyed and unlinked by name; the deny entry is on the junction, not its target" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a"; "cache/data.bin" = "cache" }
  $target = Join-Path $root "cache"
  $junction = Join-Path $root "compat"
  New-TestDirectoryLink $junction $target
  $targetDacl = [RtrSuite.Acl]::Dacl($target, $true)
  Invoke-TestIcacls @($junction, "/deny", "*S-1-1-0:(RD)", "/L")
  Assert-TestEqual (Get-TestEveryoneDenyMask $junction -Link) 1 "the junction's own ACL denies Everyone listing"
  Assert-TestEqual (Get-TestEveryoneDenyMask $target) 0 "its target's ACL denies Everyone nothing"
  Assert-TestEqual ([RtrSuite.Acl]::Dacl($target, $true)) $targetDacl "its target's ACL is unchanged"
  $survey = Invoke-TestSurvey $root
  Assert-TestEqual $survey["outcome"] "surveyed" "survey of a root holding a junction that denies listing ($($survey["reason"]): $($survey["message"]))"
  Assert-TestEqual $survey["inventory"]["links"] 1 "the junction is inventoried as a link"
  $result = Invoke-TestRemove $root $survey["inventory"]["digest"]
  Assert-TestRemoved $result $root "the root holding a junction that denies listing"
  Assert-TestEqual $result["deleted"]["links"] 1 "the junction was unlinked by name"
}

Invoke-TestCase "junction ACL: a junction whose own ACL denies listing, its target outside the root, is unlinked by name and the outside folder is intact" -Platform windows {
  param($case)
  $outside = New-TestRoot $case "outside" -MarkerJson $null -Files @{ "sentinel.txt" = "outside bytes"; "deep/s2.txt" = "s2" }
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  $junction = Join-Path $root "compat"
  New-TestDirectoryLink $junction $outside
  $outsideDacl = [RtrSuite.Acl]::Dacl($outside, $true)
  Invoke-TestIcacls @($junction, "/deny", "*S-1-1-0:(RD)", "/L")
  Assert-TestEqual (Get-TestEveryoneDenyMask $junction -Link) 1 "the junction's own ACL denies Everyone listing"
  Assert-TestEqual ([RtrSuite.Acl]::Dacl($outside, $true)) $outsideDacl "the outside folder's ACL is unchanged"
  $before = Get-TestSnapshot $outside
  $result = Invoke-TestSurveyAndRemove $root
  Assert-TestEqual (Get-TestSnapshot $outside) $before "the outside folder is intact by identity and bytes"
  Assert-TestRemoved $result $root "the root holding a junction to an outside folder"
  Assert-TestEqual $result["deleted"]["links"] 1 "the junction was unlinked by name"
}

Invoke-TestCase "junction ACL: a junction denied DELETE by its own ACL and delete-child by its parent's refuses entry_access_denied; denied DELETE by its own ACL alone it is removed, as its parent's delete-child right grants deletion" -Platform windows {
  param($case)
  $locked = New-TestRoot $case "locked" -Files @{ "a.txt" = "a"; "target/t.txt" = "t" }
  $parent = Join-Path $locked "holder"
  [void] [IO.Directory]::CreateDirectory($parent)
  $junction = Join-Path $parent "compat"
  New-TestDirectoryLink $junction (Join-Path $locked "target")
  $digest = Get-TestDigest $locked
  try {
    Invoke-TestIcacls @($junction, "/deny", "*S-1-1-0:(DE)", "/L")
    Invoke-TestIcacls @($parent, "/deny", "*S-1-1-0:(DC)")
    Assert-TestEqual (Get-TestEveryoneDenyMask $junction -Link) 65536 "the junction's own ACL denies Everyone DELETE"
    Assert-TestEqual (Get-TestEveryoneDenyMask $parent) 64 "its parent's ACL denies Everyone delete-child"
    Assert-TestRefusedAndIntact $locked "entry_access_denied" -Digest $digest
  } finally {
    Invoke-TestIcacls @($parent, "/remove:d", "*S-1-1-0")
    Invoke-TestIcacls @($junction, "/remove:d", "*S-1-1-0", "/L")
  }
  $open = New-TestRoot $case "open" -Files @{ "a.txt" = "a"; "target/t.txt" = "t" }
  $junction2 = Join-Path $open "compat"
  New-TestDirectoryLink $junction2 (Join-Path $open "target")
  Invoke-TestIcacls @($junction2, "/deny", "*S-1-1-0:(DE)", "/L")
  Assert-TestEqual (Get-TestEveryoneDenyMask $junction2 -Link) 65536 "the second junction's own ACL denies Everyone DELETE"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $open) $open "a root whose junction denies DELETE but whose parent grants delete-child"
}

Invoke-TestCase "junction ACL: the attribute-and-delete open is for junctions only: a directory that denies listing refuses, and one that denies adding files refuses entry_access_denied" -Platform windows {
  param($case)
  $listRoot = New-TestRoot $case "deny-list" -Files @{ "a.txt" = "a"; "sub/f.txt" = "f" }
  $addRoot = New-TestRoot $case "deny-add" -Files @{ "a.txt" = "a"; "sub/f.txt" = "f" }
  $listBefore = Get-TestSnapshot $listRoot
  $addDigest = Get-TestDigest $addRoot
  $listSub = Join-Path $listRoot "sub"
  $addSub = Join-Path $addRoot "sub"
  try {
    Invoke-TestIcacls @($listSub, "/deny", "*S-1-1-0:(RD)")
    Invoke-TestIcacls @($addSub, "/deny", "*S-1-1-0:(WD)")
    Assert-TestRefused (Invoke-TestSurvey $listRoot) "entry_unreadable" "survey of a root whose directory denies listing"
    Assert-TestRefused (Invoke-TestRemove $listRoot $script:SuiteZeroDigest) "entry_unreadable" "removal of a root whose directory denies listing"
    Assert-TestRefusedAndIntact $addRoot "entry_access_denied" -Digest $addDigest
  } finally {
    Invoke-TestIcacls @($listSub, "/remove:d", "*S-1-1-0")
    Invoke-TestIcacls @($addSub, "/remove:d", "*S-1-1-0")
  }
  Assert-TestEqual (Get-TestSnapshot $listRoot) $listBefore "the root whose directory denied listing is unchanged"
}

Invoke-TestCase "attributes: ReadOnly entries and a committed repository are deleted by name; an outside hard link keeps its bytes and ReadOnly" -Platform windows {
  param($case)
  $outside = Join-Path $case "outside"
  Write-TestFile (Join-Path $outside "shared.txt") "shared bytes"
  $root = New-TestRoot $case "root"
  [void] (New-Item -ItemType HardLink -Path (Join-Path $root "shared-link.txt") -Target (Join-Path $outside "shared.txt"))
  [IO.File]::SetAttributes((Join-Path $outside "shared.txt"), [IO.FileAttributes]::ReadOnly)
  Write-TestFile (Join-Path $root "ro-dir\f.txt") "f"
  [IO.File]::SetAttributes((Join-Path $root "ro-dir"), [IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReadOnly)
  [void] (New-TestRepository (Join-Path $root "repo"))
  $identity = [Acf.WorktreeCleanup.Native]::GetEntryMetadata((Join-Path $outside "shared.txt")).FileId
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "a root with ReadOnly entries"
  $after = [Acf.WorktreeCleanup.Native]::GetEntryMetadata((Join-Path $outside "shared.txt"))
  Assert-TestEqual $after.FileId $identity "the outside name is the same file"
  Assert-TestTrue (($after.Attributes -band 1) -ne 0) "the outside name keeps ReadOnly"
  Assert-TestEqual $after.LinkCount 1 "only the inside name was removed"
  Assert-TestEqual ([IO.File]::ReadAllText((Join-Path $outside "shared.txt"))) "shared bytes" "the outside bytes are intact"
}

Invoke-TestCase "long paths: entries beyond 260 characters are removed" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root"
  $deep = $root
  for ($index = 0; $index -lt 12; $index++) { $deep = Join-Path $deep ("segment-{0:D2}-abcdefghijklmnopqrstuvwxyz" -f $index) }
  Write-TestFile (Join-Path $deep "leaf.txt") "leaf"
  Assert-TestTrue ((Join-Path $deep "leaf.txt").Length -gt 300) "the fixture path exceeds 260 characters"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "a root with long paths"
}

# ---------------------------------------------------------------------------- repositories

Invoke-TestCase "repository: a root that is a repository, or inside a Git directory, refuses" {
  param($case)
  $repo = New-TestRoot $case "repo-root" -Files @{ "a.txt" = "a" }
  [void] (Invoke-TestGit @("init", "-q", $repo))
  Assert-TestRefusedAndIntact $repo "root_is_repository"
  $outer = New-TestRepository (Join-Path $case "outer")
  $inGit = New-TestRoot (Join-Path $outer ".git") "custom" -Files @{ "a.txt" = "a" }
  Assert-TestRefused (Invoke-TestSurvey $inGit) "root_in_git_directory" "a root inside .git"
}

Invoke-TestCase "repository: tracked content at or below the root refuses tracked_content; an untracked ignored root removes" {
  param($case)
  $repo = New-TestRepository (Join-Path $case "repo") @{ "venue/tracked.txt" = "tracked bytes"; ".gitignore" = "scratch-venue/`n" }
  Write-TestFile (Join-Path $repo "venue\owner.json".Replace("\", [IO.Path]::DirectorySeparatorChar)) $script:SuiteMarker
  Assert-TestRefusedAndIntact (Join-Path $repo "venue") "tracked_content"
  $control = New-TestRoot $repo "scratch-venue" -Files @{ "out.log" = "log" }
  $status = Invoke-TestGit @("-C", $repo, "status", "--porcelain")
  $survey = Invoke-TestSurvey $control
  Assert-TestEqual (@($survey["enclosing_repositories"] | ForEach-Object { $_["top"] }) -join "|") $repo "the enclosing repository is named"
  Assert-TestRemoved (Invoke-TestRemove $control $survey["inventory"]["digest"]) $control "an untracked, ignored root in a repository"
  Assert-TestEqual (Invoke-TestGit @("-C", $repo, "status", "--porcelain")) $status "the repository's status is unchanged"
  Assert-TestEqual ([IO.File]::ReadAllText((Join-TestPath $repo "venue/tracked.txt"))) "tracked bytes" "the tracked file is intact"
}

Invoke-TestCase "repository: the index is compared with the filesystem's case rule, not a pathspec (a case-only rename still refuses)" -Platform windows {
  param($case)
  $repo = New-TestRepository (Join-Path $case "repo") @{ "Venue/tracked.txt" = "tracked" }
  [IO.Directory]::Move((Join-Path $repo "Venue"), (Join-Path $repo "venue-tmp"))
  [IO.Directory]::Move((Join-Path $repo "venue-tmp"), (Join-Path $repo "venue"))
  Write-TestFile (Join-Path $repo "venue\owner.json") $script:SuiteMarker
  Assert-TestRefusedAndIntact (Join-Path $repo "venue") "tracked_content"
}

Invoke-TestCase "repository: a gitlink above the root and a skip-worktree entry at it refuse tracked_content" {
  param($case)
  $repo = New-TestRepository (Join-Path $case "repo") @{ "sparse/a.txt" = "a"; "keep.txt" = "k" }
  $head = (Invoke-TestGit @("-C", $repo, "rev-parse", "HEAD")).Trim()
  [void] (Invoke-TestGit @("-C", $repo, "update-index", "--add", "--cacheinfo", "160000,$head,gl"))
  $inner = New-TestRoot (Join-Path $repo "gl") "inner" -Files @{ "x.txt" = "x" }
  Assert-TestRefusedAndIntact $inner "tracked_content"
  [void] (Invoke-TestGit @("-C", $repo, "update-index", "--skip-worktree", "sparse/a.txt"))
  [IO.File]::Delete((Join-TestPath $repo "sparse/a.txt"))
  Write-TestFile (Join-TestPath $repo "sparse/owner.json") $script:SuiteMarker
  Assert-TestRefusedAndIntact (Join-TestPath $repo "sparse") "tracked_content"
}

Invoke-TestCase "repository: without the recorded Git a root inside a working tree refuses; one outside any removes" {
  param($case)
  $repo = New-TestRepository (Join-Path $case "repo") @{ ".gitignore" = "venue/`n" }
  $inside = New-TestRoot $repo "venue" -Files @{ "a.txt" = "a" }
  Assert-TestRefusedAndIntact $inside "repository_check_unavailable" -PoolFile $script:SuiteNoPoolFile
  $outside = New-TestRoot $case "plain" -Files @{ "a.txt" = "a" }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $outside $script:SuiteNoPoolFile) $outside "a root outside any repository without the recorded Git"
}

# ---------------------------------------------------------------------------- nested Git

Invoke-TestCase "nested Git: self-contained repositories (standalone, separate Git directory, internal linked worktree) remove" {
  param($case)
  $root = New-TestRoot $case "root"
  [void] (New-TestRepository (Join-Path $root "standalone"))
  [void] (Invoke-TestGit @("init", "-q", "--separate-git-dir", (Join-Path $root "store"), (Join-Path $root "checkout")))
  $withWorktree = New-TestRepository (Join-Path $root "main-repo")
  [void] (Invoke-TestGit @("-C", $withWorktree, "worktree", "add", "-q", (Join-Path $root "main-repo-wt")))
  # A submodule: super/sub/.git names super/.git/modules/sub, whose config sets core.worktree
  # to the submodule's checkout inside the root.
  $source = New-TestRepository (Join-Path $root "sub-source")
  $super = New-TestRepository (Join-Path $root "super")
  [void] (Invoke-TestGit @("-C", $super, "-c", "protocol.file.allow=always", "submodule", "add", "-q", $source.Replace("\", "/"), "sub"))
  Assert-TestTrue ([IO.File]::Exists((Join-Path $super "sub\.git"))) "the submodule checkout has a .git file"
  Assert-TestTrue ([IO.Directory]::Exists((Join-Path $super ".git\modules\sub"))) "its Git directory is under .git/modules"
  $survey = Invoke-TestSurvey $root
  Assert-TestEqual $survey["outcome"] "surveyed" "survey ($($survey["reason"]): $($survey["message"]))"
  Assert-TestTrue ([int] $survey["repositories_count"] -ge 4) "the repositories are reported"
  Assert-TestEqual @($survey["repositories"] | Where-Object { $_["kind"] -eq "gitfile" -and $_["git_directory"] -ceq "super/.git/modules/sub" }).Count 1 "the submodule's .git file is admitted as naming its Git directory"
  $module = @($survey["repositories"] | Where-Object { $_["kind"] -eq "git_directory" -and $_["path"] -ceq "super/.git/modules/sub" })
  Assert-TestEqual $module.Count 1 "the submodule's Git directory is reported"
  Assert-TestEqual $module[0]["worktree"] "super/sub" "its core.worktree (../../../sub, relative to the Git directory) resolves physically to the submodule's checkout"
  Assert-TestRemoved (Invoke-TestRemove $root $survey["inventory"]["digest"]) $root "a root of self-contained repositories"
}

Invoke-TestCase "nested Git: a checkout whose Git directory is outside refuses nested_checkout_external and the outside registration stays" {
  param($case)
  $outer = New-TestRepository (Join-Path $case "outer")
  $root = New-TestRoot $case "root"
  [void] (Invoke-TestGit @("-C", $outer, "worktree", "add", "-q", (Join-Path $root "wt")))
  $registrations = Invoke-TestGit @("-C", $outer, "worktree", "list", "--porcelain")
  Assert-TestRefusedAndIntact $root "nested_checkout_external" -Outside @((Join-Path $outer ".git"))
  Assert-TestEqual (Invoke-TestGit @("-C", $outer, "worktree", "list", "--porcelain")) $registrations "the outside registration is unchanged"
}

Invoke-TestCase "nested Git: a repository registering a checkout outside refuses nested_repository_worktrees" {
  param($case)
  $root = New-TestRoot $case "root"
  $repo = New-TestRepository (Join-Path $root "repo")
  $outsideCheckout = Join-Path $case "outside-wt"
  [void] (Invoke-TestGit @("-C", $repo, "worktree", "add", "-q", $outsideCheckout))
  Assert-TestRefusedAndIntact $root "nested_repository_worktrees" -Outside @($outsideCheckout)
}

Invoke-TestCase "nested Git: core.worktree or a commondir outside, or an unreadable .git file, refuse" {
  param($case)
  $outer = New-TestRepository (Join-Path $case "outer")
  $root = New-TestRoot $case "core-worktree"
  $repo = New-TestRepository (Join-Path $root "repo")
  # An existing outside folder: a missing endpoint refuses git_pointer_unresolved instead.
  $elsewhere = Join-Path $case "elsewhere"
  [void] [IO.Directory]::CreateDirectory($elsewhere)
  [void] (Invoke-TestGit @("-C", $repo, "config", "core.worktree", $elsewhere))
  Assert-TestRefusedAndIntact $root "nested_checkout_external" -Outside @($elsewhere)
  $common = New-TestRoot $case "commondir" -Files @{ "repo-git/worktrees/wt/HEAD" = "ref: refs/heads/main`n"; "repo-git/worktrees/wt/commondir" = ((Join-Path $outer ".git") + "`n"); "repo-git/worktrees/wt/gitdir" = ((Join-Path (Join-Path $case "commondir") "wt\.git").Replace("\", "/") + "`n") }
  Write-TestFile (Join-TestPath $common "wt/.git") ("gitdir: " + (Join-TestPath $common "repo-git/worktrees/wt") + "`n")
  Assert-TestRefusedAndIntact $common "nested_checkout_external" -Outside @((Join-Path $outer ".git"))
  $weird = New-TestRoot $case "weird" -Files @{ "sub/.git" = "not a pointer`n" }
  Assert-TestRefusedAndIntact $weird "nested_git_unsupported"
  # A commondir naming a file inside the root, not a directory.
  $commonFile = New-TestRoot $case "commondir-file"
  $repo3 = New-TestRepository (Join-Path $commonFile "repo")
  Write-TestFile (Join-Path $repo3 ".git\commondir") "../tracked.txt`n"
  Assert-TestRefusedAndIntact $commonFile "nested_git_unsupported"
}

Invoke-TestCase "nested Git: a Git path is taken exactly as Git names it: a core.worktree with a quoted leading space refuses git_pointer_unresolved, as does a drive-root-relative gitdir; the same name without the space is admitted" -Platform windows {
  param($case)
  $spaced = New-TestRoot $case "spaced"
  $repo = New-TestRepository (Join-Path $spaced "repo")
  foreach ($name in @("venue", " venue")) { [void] [IO.Directory]::CreateDirectory("\\?\" + (Join-Path $repo ".git") + "\" + $name) }
  Assert-TestTrue (@([IO.Directory]::GetDirectories((Join-Path $repo ".git")) | ForEach-Object { [IO.Path]::GetFileName($_) }) -ccontains " venue") "a directory whose name begins with a space exists beside venue"
  [void] (Invoke-TestGit @("-C", $repo, "config", "core.worktree", " venue"))
  Assert-TestTrue ([IO.File]::ReadAllText((Join-Path $repo ".git\config")).Contains('worktree = " venue"')) "Git wrote the value quoted, its space kept"
  Assert-TestRefusedAndIntact $spaced "git_pointer_unresolved"
  # "/store" is rooted at the current drive for Git; joined with the .git file's folder it would
  # name checkout\store, which exists here, so only the refusal keeps the two apart.
  $rooted = New-TestRoot $case "rooted" -Files @{ "checkout/file.txt" = "y" }
  [void] (Invoke-TestGit @("init", "-q", "--bare", (Join-Path $rooted "checkout\store")))
  Write-TestFile (Join-Path $rooted "checkout\.git") "gitdir: /store`n"
  Assert-TestRefusedAndIntact $rooted "git_pointer_unresolved"
  $plain = New-TestRoot $case "plain"
  $repo2 = New-TestRepository (Join-Path $plain "repo")
  [void] [IO.Directory]::CreateDirectory((Join-Path $repo2 ".git\venue"))
  [void] (Invoke-TestGit @("-C", $repo2, "config", "core.worktree", "venue"))
  $survey = Invoke-TestSurvey $plain
  Assert-TestEqual $survey["outcome"] "surveyed" "survey of the unspaced name ($($survey["reason"]): $($survey["message"]))"
  $gitDirectory = @($survey["repositories"] | Where-Object { $_["kind"] -eq "git_directory" -and $_["path"] -ceq "repo/.git" })
  Assert-TestEqual $gitDirectory[0]["worktree"] "repo/.git/venue" "core.worktree venue resolves, relative to the Git directory, to that directory"
  Assert-TestRemoved (Invoke-TestRemove $plain $survey["inventory"]["digest"]) $plain "the root whose core.worktree names venue"
}

# ---------------------------------------------------------------------------- inventory binding

Invoke-TestCase "binding: a change after the survey refuses inventory_changed; an unchanged tree removes" {
  param($case)
  $changes = [ordered]@{
    "append" = { param($root) [IO.File]::AppendAllText((Join-Path $root "a.txt"), "more") }
    "add" = { param($root) Write-TestFile (Join-Path $root "new.txt") "new" }
    "delete" = { param($root) [IO.File]::Delete((Join-Path $root "b.txt")) }
    "recreate-root" = { param($root) Remove-TestOwnedTree $root; [void] (New-TestRoot ([IO.Path]::GetDirectoryName($root)) ([IO.Path]::GetFileName($root)) -Files @{ "a.txt" = "a"; "b.txt" = "b"; "sub/c.txt" = "c" }) }
  }
  foreach ($name in $changes.Keys) {
    $root = New-TestRoot $case $name -Files @{ "a.txt" = "a"; "b.txt" = "b"; "sub/c.txt" = "c" }
    $digest = Get-TestDigest $root
    & $changes[$name] $root
    $before = Get-TestSnapshot $root
    Assert-TestRefused (Invoke-TestRemove $root $digest) "inventory_changed" "removal after '$name'"
    Assert-TestEqual (Get-TestSnapshot $root) $before "the changed tree is untouched after '$name'"
  }
  $control = New-TestRoot $case "unchanged" -Files @{ "a.txt" = "a"; "b.txt" = "b" }
  Assert-TestEqual (Get-TestDigest $control) (Get-TestDigest $control) "two surveys of an unchanged tree agree"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $control) $control "an unchanged tree"
}

Invoke-TestCase "binding: a same-size rewrite with its write time restored is outside the digest's claim (documented limit)" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "aaaa" }
  $file = Join-Path $root "a.txt"
  $digest = Get-TestDigest $root
  $time = [IO.File]::GetLastWriteTimeUtc($file)
  [IO.File]::WriteAllText($file, "bbbb")
  [IO.File]::SetLastWriteTimeUtc($file, $time)
  Assert-TestRemoved (Invoke-TestRemove $root $digest) $root "a metadata-preserving rewrite (not detected, as documented)"
}

# ---------------------------------------------------------------------------- liveness, Windows

foreach ($holderKind in @("share-delete", "no-delete-share", "cwd", "module")) {
  Invoke-TestCase "liveness: a $holderKind holder refuses entry_in_use before any deletion; released, the root removes" -Platform windows {
    param($case)
    $root = New-TestRoot $case "root" -Files @{ "a-first.txt" = "first"; "deep/dir/z-held.txt" = "held bytes" }
    New-TestDirectoryLink (Join-Path $root "b-link") $case
    $target = switch ($holderKind) {
      "cwd" { Join-Path $root "deep\dir" }
      "module" { $dll = Join-Path $root "deep\dir\z-held.dll"; [IO.File]::Copy("C:\Windows\System32\version.dll", $dll); $dll }
      default { Join-Path $root "deep\dir\z-held.txt" }
    }
    $digest = Get-TestDigest $root
    $holder = Start-TestHolder $holderKind $target $case
    try {
      $before = Get-TestSnapshot $root
      $survey = Invoke-TestSurvey $root
      Assert-TestRefused $survey "entry_in_use" "survey with a $holderKind holder"
      $removal = Invoke-TestRemove $root $digest
      Assert-TestRefused $removal "entry_in_use" "removal with a $holderKind holder"
      Assert-TestEqual $removal["deleted"]["entries"] 0 "nothing was deleted"
      Assert-TestEqual (Get-TestSnapshot $root) $before "the held tree is unchanged"
    } finally {
      Stop-TestHolder $holder
    }
    Assert-TestRemoved (Invoke-TestRemove $root $digest) $root "the root once released"
  }
}

Invoke-TestCase "liveness: data views mapped with their handle closed: a writable view refuses at the survey; a read-only view stops the deletion with the file intact" -Platform windows {
  param($case)
  $rw = New-TestRoot $case "rw" -Files @{ "a-first.txt" = "first" }
  [IO.File]::WriteAllBytes((Join-Path $rw "z-mapped.bin"), [byte[]]::new(4096))
  $rwDigest = Get-TestDigest $rw
  $holder = Start-TestHolder "mapped-rw" (Join-Path $rw "z-mapped.bin") $case
  try { Assert-TestRefusedAndIntact $rw "entry_in_use" -Digest $rwDigest } finally { Stop-TestHolder $holder }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $rw) $rw "the writable-view root once released"

  $ro = New-TestRoot $case "ro" -Files @{ "a-first.txt" = "first" }
  [IO.File]::WriteAllBytes((Join-Path $ro "z-mapped.bin"), [byte[]] (1..64 | ForEach-Object { [byte] $_ }))
  $holder = Start-TestHolder "mapped-ro" (Join-Path $ro "z-mapped.bin") $case
  try {
    $result = Invoke-TestSurveyAndRemove $ro
    Assert-TestEqual $result["outcome"] "review" "a read-only view ends in review ($($result["reason"]): $($result["message"]))"
    Assert-TestEqual $result["failed_entry"] "z-mapped.bin" "the mapped file is where deletion stopped"
    Assert-TestEqual ([Convert]::ToHexString([IO.File]::ReadAllBytes((Join-Path $ro "z-mapped.bin")))) ([Convert]::ToHexString([byte[]] (1..64 | ForEach-Object { [byte] $_ }))) "the mapped file is intact"
  } finally {
    Stop-TestHolder $holder
  }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $ro) $ro "the read-only-view root once released"
}

Invoke-TestCase "liveness: a module loaded from a ReadOnly file ends in review with the file intact" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a-first.txt" = "first" }
  $dll = Join-Path $root "z-ro-module.dll"
  [IO.File]::Copy("C:\Windows\System32\version.dll", $dll)
  $bytes = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($dll)))
  [IO.File]::SetAttributes($dll, [IO.FileAttributes]::ReadOnly)
  $holder = Start-TestHolder "module" $dll $case
  try {
    $result = Invoke-TestSurveyAndRemove $root
    Assert-TestEqual $result["outcome"] "review" "a loaded ReadOnly module ends in review ($($result["reason"]): $($result["message"]))"
    Assert-TestEqual $result["failed_entry"] "z-ro-module.dll" "deletion stopped at the module"
    Assert-TestEqual ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($dll)))) $bytes "the module file is intact"
  } finally {
    Stop-TestHolder $holder
  }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the root once the module is unloaded"
}

Invoke-TestCase "liveness: a holder that arrives after the survey stops deletion at that file (review), and the held file stays" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a"; "b.txt" = "b"; "c.txt" = "late holder bytes" }
  $digest = Get-TestDigest $root
  $script:SuiteLateHolder = $null
  $script:SuiteHook = @{ Root = $root; Case = $case }
  $hook = { param($index, $entry) if ($index -eq 0) { $script:SuiteLateHolder = Start-TestHolder "share-delete" (Join-Path $script:SuiteHook.Root "c.txt") $script:SuiteHook.Case } }
  try {
    $result = Invoke-TestRemove $root $digest -Each $hook
    Assert-TestEqual $result["outcome"] "review" "a late holder ends in review ($($result["reason"]): $($result["message"]))"
    Assert-TestEqual $result["reason"] "entry_in_use" "the late holder is the reason"
    Assert-TestEqual $result["failed_entry"] "c.txt" "deletion stopped at the held file"
    Assert-TestEqual ([IO.File]::ReadAllText((Join-Path $root "c.txt"))) "late holder bytes" "the held file is intact"
  } finally {
    Stop-TestHolder $script:SuiteLateHolder
  }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the rest once released"
}

Invoke-TestCase "confinement: an ancestor swapped for a junction after the checks cannot redirect a delete, even to a hard link of the same file" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "sub/a.txt" = "inventoried bytes" }
  $sentinel = Join-Path $case "sentinel"
  [void] [IO.Directory]::CreateDirectory($sentinel)
  [void] (New-Item -ItemType HardLink -Path (Join-Path $sentinel "a.txt") -Target (Join-Path $root "sub\a.txt"))
  $digest = Get-TestDigest $root
  $script:SuiteHook = @{ Root = $root; Case = $case; Sentinel = $sentinel }
  $hook = { param($index, $entry) if ($index -eq 0) { [IO.Directory]::Move((Join-Path $script:SuiteHook.Root "sub"), (Join-Path $script:SuiteHook.Case "moved-sub")); New-TestDirectoryLink (Join-Path $script:SuiteHook.Root "sub") $script:SuiteHook.Sentinel } }
  $result = Invoke-TestRemove $root $digest -Each $hook
  Assert-TestTrue ([IO.File]::Exists((Join-Path $sentinel "a.txt"))) "the sentinel name outside the root still exists"
  Assert-TestEqual ([IO.File]::ReadAllText((Join-Path $sentinel "a.txt"))) "inventoried bytes" "the sentinel name outside the root is intact"
  Assert-TestEqual ([IO.File]::ReadAllText((Join-Path $case "moved-sub\a.txt"))) "inventoried bytes" "the moved original is intact"
  Assert-TestRefused $result "inventory_changed" "a redirected delete"
  Assert-TestEqual $result["deleted"]["entries"] 0 "nothing was deleted"
}

# ---------------------------------------------------------------------------- liveness, Linux

# ---------------------------------------------------------------------------- envelopes

Invoke-TestCase "envelope: a closed envelope removes only once its worktree and registration are gone" {
  param($case)
  $canonical = New-TestRepository (Join-Path $case "canonical")
  $envelope = Join-Path $case "envelope"
  [void] [IO.Directory]::CreateDirectory($envelope)
  $worktree = Join-Path $envelope "worktree"
  [void] (Invoke-TestGit @("-C", $canonical, "worktree", "add", "-q", $worktree))
  $manifest = [ordered]@{
    schema_version = 1; project = "suite"; repository = "canonical"; canonical_repo = $canonical; worktree = $worktree
    branch = "DETACHED"; base_commit = ("0" * 40); owner_agent = "suite"; owner_session = "suite"; owner_note = $null
    purpose = "suite envelope"; created_at = "2026-12-05T00:00-06:00"; updated_at = "2026-12-05T00:00-06:00"; status = "closed"
    runtime = $null; hold = $null; disposition = [ordered]@{ kind = "abandoned"; reference = "suite"; authority = "suite fixture"; rationale = "test" }
  }
  Write-TestFile (Join-Path $envelope "workspace-manifest.json") ($manifest | ConvertTo-Json -Depth 5)
  Write-TestFile (Join-Path $envelope "notes.txt") "envelope notes"
  Assert-TestRefused (Invoke-TestSurvey $envelope) "marker_worktree_present" "a live worktree"
  Remove-TestOwnedTree $worktree
  Assert-TestRefusedAndIntact $envelope "envelope_registration_present"
  Assert-TestRefusedAndIntact $envelope "envelope_registration_unverified" -PoolFile $script:SuiteNoPoolFile
  [void] (Invoke-TestGit @("-C", $canonical, "worktree", "prune"))
  foreach ($variant in @(@("hold", @{ hold = [ordered]@{ reason = "x" } }, "marker_hold"), @("open", @{ disposition = $null }, "marker_not_disposed"), @("moved", @{ worktree = (Join-Path $case "other\worktree") }, "marker_root_mismatch"), @("live", @{ status = "live" }, "marker_not_closed"))) {
    $copy = [ordered]@{}; foreach ($key in $manifest.Keys) { $copy[$key] = $manifest[$key] }
    foreach ($key in $variant[1].Keys) { $copy[$key] = $variant[1][$key] }
    $other = Join-Path $case ("envelope-" + $variant[0])
    [void] [IO.Directory]::CreateDirectory($other)
    if ($variant[0] -ne "moved") { $copy["worktree"] = Join-Path $other "worktree" }
    Write-TestFile (Join-Path $other "workspace-manifest.json") ($copy | ConvertTo-Json -Depth 5)
    Assert-TestRefusedAndIntact $other $variant[2]
  }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $envelope) $envelope "the closed envelope"
}

# ---------------------------------------------------------------------------- audit of 75c1a5a

Invoke-TestCase "platform: on Linux the program refuses platform_unsupported, the survey included (Linux removal held in v1)" -Platform linux {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  Assert-TestRefused (Invoke-TestSurvey $root) "platform_unsupported" "a Linux survey"
  Assert-TestRefused (Invoke-TestRemove $root $script:SuiteZeroDigest) "platform_unsupported" "a Linux removal"
  Assert-TestTrue ([IO.File]::Exists((Join-Path $root "a.txt"))) "nothing was removed"
}

Invoke-TestCase "platform: a process holding an older native layer refuses platform_layer_stale; the current layer passes" {
  param($case)
  Assert-RtrPlatformLayer
  $reason = $null
  try { Assert-RtrPlatformLayer -Type ([Acf.WorktreeCleanup.RefusalException]) } catch [Acf.WorktreeCleanup.RefusalException] { $reason = $_.Exception.ReasonCode }
  Assert-TestEqual $reason "platform_layer_stale" "a layer without the needed natives"
}

Invoke-TestCase "root: a spelling that is not the root's full path refuses root_not_canonical; the full path, with or without one trailing separator, removes" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  [void] [IO.Directory]::CreateDirectory((Join-Path $case "x"))
  foreach ($spelling in @((Join-Path $case "x\..\root"), (Join-Path $case ".\root"), $root.Replace("\", "/"), ($root + "\\"))) {
    Assert-TestRefused (Invoke-TestSurvey $spelling) "root_not_canonical" "the spelling $spelling"
  }
  Assert-TestTrue ([IO.File]::Exists((Join-Path $root "a.txt"))) "nothing was removed"
  Assert-TestRemoved (Invoke-TestRemove $root (Get-TestDigest ($root + "\"))) $root "the full path"
}

Invoke-TestCase "names: an owner.json root equal to this folder only under a case folding NTFS does not share (U+023F, U+2C7E) refuses name_equivalence_unproven; an ASCII case difference is accepted" -Platform windows {
  param($case)
  $name = "r" + [char] 0x023F
  $recorded = Join-Path $case ("r" + [char] 0x2C7E)
  $root = New-TestRoot $case $name -MarkerJson (New-TestMarker @{ root = $recorded }) -Files @{ "a.txt" = "a" }
  Assert-TestRefusedAndIntact $root "name_equivalence_unproven"
  $ascii = New-TestRoot $case "asciiroot" -MarkerJson (New-TestMarker @{ root = (Join-Path $case "AsciiRoot") }) -Files @{ "a.txt" = "a" }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $ascii) $ascii "an ASCII case difference in the recorded root"
}

Invoke-TestCase "confinement: an ancestor swapped for a junction to a twin whose name differs only by a case folding NTFS does not share cannot redirect a delete (final path compared ordinally)" -Platform windows {
  param($case)
  $root = New-TestRoot $case ("r" + [char] 0x023F) -Files @{ "d/a.txt" = "inventoried bytes" }
  $twin = Join-Path $case ("r" + [char] 0x2C7E)
  [void] [IO.Directory]::CreateDirectory((Join-Path $twin "d"))
  [void] (New-Item -ItemType HardLink -Path (Join-Path $twin "d\a.txt") -Target (Join-Path $root "d\a.txt"))
  Assert-TestTrue (Test-TestPresent $twin) "NTFS keeps the twin distinct from the root"
  $digest = Get-TestDigest $root
  $script:SuiteHook = @{ Root = $root; Case = $case; Twin = $twin }
  $hook = { param($index, $entry) if ($index -eq 0) { [IO.Directory]::Move((Join-Path $script:SuiteHook.Root "d"), (Join-Path $script:SuiteHook.Case "moved-d")); New-TestDirectoryLink (Join-Path $script:SuiteHook.Root "d") (Join-Path $script:SuiteHook.Twin "d") } }
  $result = Invoke-TestRemove $root $digest -Each $hook
  Assert-TestTrue ([IO.File]::Exists((Join-Path $twin "d\a.txt"))) "the twin's name outside the root still exists"
  Assert-TestEqual ([IO.File]::ReadAllText((Join-Path $twin "d\a.txt"))) "inventoried bytes" "the twin's file is intact"
  Assert-TestRefused $result "inventory_changed" "a delete redirected to the twin"
  Assert-TestEqual $result["deleted"]["entries"] 0 "nothing was deleted"
}

Invoke-TestCase "confinement: an entry whose kind or reparse tag changed in place after the checks is not deleted (a directory turned into a third-party reparse point)" -Platform windows {
  param($case)
  $root = New-TestRoot $case "root"
  $d = Join-Path $root "d"
  [void] [IO.Directory]::CreateDirectory($d)
  $digest = Get-TestDigest $root
  $script:SuiteHook = @{ Dir = $d }
  $hook = { param($index, $entry) if ($index -eq 0) { $code = [RtrSuite.Tag]::Set($script:SuiteHook.Dir, [uint32] 0x99); if ($code -ne 0) { throw "tag set failed: $code" } } }
  $result = Invoke-TestRemove $root $digest -Each $hook
  Assert-TestTrue (Test-TestPresent $d) "the re-tagged entry still exists"
  Assert-TestTrue (([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -ne 0) "it is the re-tagged reparse point"
  Assert-TestRefused $result "inventory_changed" "a changed kind and tag at the delete"
  Assert-TestEqual $result["deleted"]["entries"] 0 "nothing was deleted"
}

Invoke-TestCase "binding: a hold added to the top marker after the in-use check stops the removal before the first deletion" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  $digest = Get-TestDigest $root
  $script:SuiteHook = @{ Marker = (Join-Path $root "owner.json") }
  $before = { [IO.File]::WriteAllText($script:SuiteHook.Marker, (New-TestMarker @{ hold = [ordered]@{ reason = "owner hold added late" } }), [Text.UTF8Encoding]::new($false)) }
  $result = Invoke-TestRemove $root $digest -Before $before
  Assert-TestTrue ([IO.File]::Exists((Join-Path $root "a.txt"))) "the tree is untouched"
  Assert-TestRefused $result "inventory_changed" "a late hold"
  Assert-TestEqual $result["deleted"]["entries"] 0 "nothing was deleted"
  Write-TestFile (Join-Path $root "owner.json") $script:SuiteMarker
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $root) $root "the root once its marker is ordinary again"
}

Invoke-TestCase "marker: a directory named owner.json below the top refuses nested_marker" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "sub/owner.json/inner.txt" = "x"; "a.txt" = "a" }
  Assert-TestRefusedAndIntact $root "nested_marker"
}

Invoke-TestCase "repository: every enclosing index is read: an outer checkout tracking a file inside an ignored nested repository refuses; an ignored venue tracking nothing removes" {
  param($case)
  $outer = New-TestRepository (Join-Path $case "outer") @{ ".gitignore" = "venue/`n" }
  Write-TestFile (Join-TestPath $outer "venue/root/tracked.txt") "outer tracked bytes"
  Write-TestFile (Join-TestPath $outer "venue/root/owner.json") $script:SuiteMarker
  [void] (Invoke-TestGit @("-C", $outer, "add", "-f", "venue/root/tracked.txt"))
  [void] (Invoke-TestGit @("-C", $outer, "commit", "-q", "-m", "force-tracked"))
  [void] (Invoke-TestGit @("init", "-q", (Join-TestPath $outer "venue")))
  $root = Join-TestPath $outer "venue/root"
  Assert-TestRefusedAndIntact $root "tracked_content"
  $control = New-TestRoot (Join-TestPath $outer "venue") "root2" -Files @{ "out.log" = "log" }
  $survey = Invoke-TestSurvey $control
  Assert-TestEqual (@($survey["enclosing_repositories"] | ForEach-Object { $_["top"] }) -join "|") ((Join-TestPath $outer "venue") + "|" + $outer) "both enclosing repositories are read"
  Assert-TestRemoved (Invoke-TestRemove $control $survey["inventory"]["digest"]) $control "an ignored venue that tracks nothing"
  Assert-TestEqual ([IO.File]::ReadAllText((Join-TestPath $outer "venue/root/tracked.txt"))) "outer tracked bytes" "the tracked file is intact"
}

Invoke-TestCase "nested Git: a .git file naming a directory that is neither a Git directory nor a linked checkout's record refuses nested_git_unsupported; HEAD, objects and refs without a config also refuse, and with one it removes" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "plain/readme.txt" = "x"; "checkout/file.txt" = "y"; "checkout/.git" = "gitdir: ../plain`n" }
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  $shapes = @{ "store/HEAD" = "ref: refs/heads/main`n"; "store/objects/info/keep" = ""; "store/refs/heads/keep" = ""; "checkout/file.txt" = "y"; "checkout/.git" = "gitdir: ../store`n" }
  $noConfig = New-TestRoot $case "no-config" -Files $shapes
  Assert-TestRefusedAndIntact $noConfig "nested_git_unsupported"
  $withConfig = New-TestRoot $case "with-config" -Files ($shapes + @{ "store/config" = "[core]`n`tbare = false`n" })
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $withConfig) $withConfig "the same layout with a config file"
}

Invoke-TestCase "nested Git: core.worktree is read by Git's parser (on its section's header line too), and a configuration with an include refuses" {
  param($case)
  $outside = Join-Path $case "outside-tree"
  [void] [IO.Directory]::CreateDirectory($outside)
  $header = New-TestRoot $case "header-line"
  $repo = New-TestRepository (Join-Path $header "repo")
  [IO.File]::AppendAllText((Join-Path $repo ".git\config"), "[core] worktree = " + $outside.Replace("\", "/") + "`n")
  Assert-TestRefusedAndIntact $header "nested_checkout_external"
  $include = New-TestRoot $case "include"
  $repo2 = New-TestRepository (Join-Path $include "repo")
  Write-TestFile (Join-Path $repo2 ".git\extra.config") ("[core]`n`tworktree = " + $outside.Replace("\", "/") + "`n")
  [IO.File]::AppendAllText((Join-Path $repo2 ".git\config"), "[include]`n`tpath = extra.config`n")
  Assert-TestRefusedAndIntact $include "nested_git_unsupported"
  $plain = New-TestRoot $case "plain"
  [void] (New-TestRepository (Join-Path $plain "repo"))
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $plain) $plain "a repository whose configuration has no worktree or include"
}

Invoke-TestCase "nested Git: a Git path is placed by its physical location: core.worktree through an in-root junction to an outside folder refuses" -Platform windows {
  param($case)
  $outsideTree = New-TestRoot $case "outside-tree" -MarkerJson $null -Files @{ "work.txt" = "outside work" }
  $root = New-TestRoot $case "root"
  New-TestDirectoryLink (Join-Path $root "link") $outsideTree
  $repo = New-TestRepository (Join-Path $root "repo")
  [void] (Invoke-TestGit @("-C", $repo, "config", "core.worktree", (Join-Path $root "link").Replace("\", "/")))
  Assert-TestRefusedAndIntact $root "nested_checkout_external" -Outside @($outsideTree)
}

Invoke-TestCase "nested Git: a Git path is placed by its physical location: a .git file naming a Git directory in an outside folder whose name differs only by a case folding NTFS does not share refuses" -Platform windows {
  param($case)
  $root = New-TestRoot $case ("t" + [char] 0x023F) -Files @{ "checkout/file.txt" = "y" }
  $twin = Join-Path $case ("t" + [char] 0x2C7E)
  [void] [IO.Directory]::CreateDirectory($twin)
  Assert-TestTrue (Test-TestPresent $twin) "NTFS keeps the twin distinct from the root"
  [void] (Invoke-TestGit @("init", "-q", "--bare", (Join-Path $root "store")))
  [void] (Invoke-TestGit @("init", "-q", "--bare", (Join-Path $twin "store")))
  Write-TestFile (Join-Path $root "checkout\.git") ("gitdir: " + (Join-Path $twin "store").Replace("\", "/") + "`n")
  Assert-TestRefusedAndIntact $root "nested_checkout_external" -Outside @($twin)
}

Invoke-TestCase "nested Git: a Git path whose endpoint does not exist refuses git_pointer_unresolved (a linked checkout's record whose checkout is gone)" {
  param($case)
  $root = New-TestRoot $case "root"
  $main = New-TestRepository (Join-Path $root "main")
  [void] (Invoke-TestGit @("-C", $main, "worktree", "add", "-q", (Join-Path $root "wt")))
  [IO.Directory]::Delete((Join-Path $root "wt"), $true)
  Assert-TestRefusedAndIntact $root "git_pointer_unresolved"
}

Invoke-TestCase "nested Git: a linked checkout's record is admitted only in its own repository's worktrees, naming the .git file that names it; per-worktree configuration refuses" {
  param($case)
  $roots = @{}
  foreach ($name in @("valid", "misplaced", "backpointer", "config-worktree", "worktree-config", "ambiguous", "orphan", "stray")) {
    $root = New-TestRoot $case $name
    $main = New-TestRepository (Join-Path $root "main")
    [void] (Invoke-TestGit @("-C", $main, "worktree", "add", "-q", (Join-Path $root "wt")))
    $roots[$name] = $root
  }
  # A record outside its common directory's worktrees, its commondir and gitdir otherwise sound.
  $root = $roots["misplaced"]
  $record = Join-Path $root "elsewhere\worktrees\wt"
  [void] [IO.Directory]::CreateDirectory($record)
  Copy-Item -LiteralPath (Join-Path $root "main\.git\worktrees\wt\HEAD") -Destination (Join-Path $record "HEAD")
  Write-TestFile (Join-Path $record "commondir") ((Join-Path $root "main\.git").Replace("\", "/") + "`n")
  Write-TestFile (Join-Path $record "gitdir") ((Join-Path $root "wt\.git").Replace("\", "/") + "`n")
  # Git for Windows marks a checkout's .git file hidden, which .NET will not overwrite.
  [IO.File]::SetAttributes((Join-Path $root "wt\.git"), [IO.FileAttributes]::Normal)
  Write-TestFile (Join-Path $root "wt\.git") ("gitdir: " + $record.Replace("\", "/") + "`n")
  # The original record goes, so only the placement check stands in the way.
  [IO.Directory]::Delete((Join-Path $root "main\.git\worktrees"), $true)
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  # A record in place whose gitdir names another .git file, one that does name the record back:
  # only the check that the record names the .git file reaching it stands in the way.
  $root = $roots["backpointer"]
  $record = Join-Path $root "main\.git\worktrees\wt"
  Write-TestFile (Join-Path $root "other\.git") ("gitdir: " + $record.Replace("\", "/") + "`n")
  Write-TestFile (Join-Path $record "gitdir") ((Join-Path $root "other\.git").Replace("\", "/") + "`n")
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  # A misplaced record that also has a direct Git directory's shape (HEAD, objects, refs,
  # config): its record files make it a record, so its placement is checked.
  $root = $roots["ambiguous"]
  $odd = Join-Path $root "odd\store"
  [void] (Invoke-TestGit @("init", "-q", "--bare", $odd))
  Write-TestFile (Join-Path $odd "commondir") ((Join-Path $root "main\.git").Replace("\", "/") + "`n")
  Write-TestFile (Join-Path $odd "gitdir") ((Join-Path $root "ck\.git").Replace("\", "/") + "`n")
  Write-TestFile (Join-Path $root "ck\.git") ("gitdir: " + $odd.Replace("\", "/") + "`n")
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  # A record reached only by enumerating worktrees: its gitdir names a .git file that names
  # another Git directory, not the record.
  $root = $roots["orphan"]
  $record = Join-Path $root "main\.git\worktrees\wt"
  [IO.Directory]::Delete((Join-Path $root "wt"), $true)
  Write-TestFile (Join-Path $root "other\.git") ("gitdir: " + (Join-Path $root "main\.git").Replace("\", "/") + "`n")
  Write-TestFile (Join-Path $record "gitdir") ((Join-Path $root "other\.git").Replace("\", "/") + "`n")
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  # A Git directory with a record's files that nothing names and that is in no worktrees folder.
  $root = $roots["stray"]
  $stray = Join-Path $root "stray-store"
  [void] (Invoke-TestGit @("init", "-q", "--bare", $stray))
  Write-TestFile (Join-Path $stray "commondir") ((Join-Path $root "main\.git").Replace("\", "/") + "`n")
  Write-TestFile (Join-Path $stray "gitdir") ((Join-Path $root "wt\.git").Replace("\", "/") + "`n")
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  # Per-worktree configuration: a record's config.worktree, or extensions.worktreeConfig.
  $root = $roots["config-worktree"]
  Write-TestFile (Join-Path $root "main\.git\worktrees\wt\config.worktree") "[core]`n`tsparseCheckout = true`n"
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  $root = $roots["worktree-config"]
  [void] (Invoke-TestGit @("-C", (Join-Path $root "main"), "config", "extensions.worktreeConfig", "true"))
  Assert-TestRefusedAndIntact $root "nested_git_unsupported"
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $roots["valid"]) $roots["valid"] "a linked checkout whose record is in place"
}

Invoke-TestCase "setup: a recorded pool reached through a junction that leads into the root refuses pool_location_unverified; recorded where it stands, it refuses root_contains_pool" -Platform windows {
  param($case)
  $config = Join-Path $case "config"
  [void] [IO.Directory]::CreateDirectory($config)
  $root = New-TestRoot $case "root" -Files @{ "real-pool/keep.txt" = "pool" }
  $alias = Join-Path $case "pool-alias"
  New-TestDirectoryLink $alias (Join-Path $root "real-pool")
  $aliasFile = Join-Path $config "alias-pool.json"
  [IO.File]::WriteAllText($aliasFile, ([ordered]@{ schema = 2; pool_root = $alias; git = $script:SuiteGit } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
  Assert-TestRefusedAndIntact $root "pool_location_unverified" -PoolFile $aliasFile
  $directFile = Join-Path $config "direct-pool.json"
  [IO.File]::WriteAllText($directFile, ([ordered]@{ schema = 2; pool_root = (Join-Path $root "real-pool"); git = $script:SuiteGit } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
  Assert-TestRefusedAndIntact $root "root_contains_pool" -PoolFile $directFile
}

Invoke-TestCase "postcondition: a root directly under a volume root confirms its absence there (the parent's physical path is compared as one routine reports it)" -Platform windows {
  param($case)
  $volume = [IO.Path]::GetPathRoot($case)
  $missing = Join-Path $volume ("rtr-absent-" + [guid]::NewGuid().ToString("N"))
  Assert-TestTrue (-not (Test-TestPresent $missing)) "the probe name does not exist"
  $parentPhysical = Get-CleanupPhysicalPath $volume
  $state = [pscustomobject]@{
    Path = $missing
    Physical = $parentPhysical + "\" + [IO.Path]::GetFileName($missing)
    Parent = $volume
    ParentMeta = [Acf.WorktreeCleanup.Native]::GetEntryMetadata($volume)
    ParentPhysical = $parentPhysical
  }
  Assert-TestTrue (Test-RtrRootAbsentAtParent $state) "absence is confirmed under a volume-root parent"
}

Invoke-TestCase "envelope: a duplicate key inside the disposition refuses marker_malformed" {
  param($case)
  $envelope = New-TestRoot $case "envelope" -MarkerJson $null
  $worktree = (Join-Path $envelope "worktree").Replace("\", "/")
  Write-TestFile (Join-Path $envelope "workspace-manifest.json") ('{"schema_version":1,"canonical_repo":"' + (Join-Path $case "canonical").Replace("\", "/") + '","worktree":"' + $worktree + '","status":"closed","hold":null,"disposition":{"kind":"commit","kind":"abandoned","reference":"r","authority":"a"}}')
  Assert-TestRefusedAndIntact $envelope "marker_malformed"
}

Invoke-TestCase "setup: a pool-root file whose Git fails its checks still protects its pool, and a root outside every repository removes; an unreadable file refuses setup_unreadable" {
  param($case)
  $config = Join-Path $case "config"
  [void] [IO.Directory]::CreateDirectory($config)
  $holder = New-TestRoot $case "holder" -Files @{ "pool/keep.txt" = "pool" }
  $brokenGit = Join-Path $config "broken-git.json"
  [IO.File]::WriteAllText($brokenGit, ([ordered]@{ schema = 2; pool_root = (Join-Path $holder "pool"); git = "C:\Windows\no-such-git.exe" } | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
  Assert-TestRefusedAndIntact $holder "root_contains_pool" -PoolFile $brokenGit
  $plain = New-TestRoot $case "plain" -Files @{ "a.txt" = "a" }
  Assert-TestRemoved (Invoke-TestSurveyAndRemove $plain $brokenGit) $plain "a root outside every repository with Git unavailable"
  $unreadable = Join-Path $config "unreadable.json"
  [IO.File]::WriteAllText($unreadable, '{"schema":2,', [Text.UTF8Encoding]::new($false))
  $other = New-TestRoot $case "other" -Files @{ "a.txt" = "a" }
  Assert-TestRefusedAndIntact $other "setup_unreadable" -PoolFile $unreadable
}

Invoke-TestCase "contract: a result that cannot be written exits 40, never the outcome's own code" {
  param($case)
  $script:SuiteResult = $null
  Use-TestFunction "Write-RtrResult" { param([Collections.IDictionary] $Result) throw "stdout closed" } { $script:SuiteResult = Invoke-RtrReport ([ordered]@{ outcome = "removed"; message = "m"; exit_code = 0 }) }
  Assert-TestEqual $script:SuiteResult 40 "a lost receipt exit code"
  Assert-TestEqual (Invoke-RtrReport ([ordered]@{ outcome = "surveyed"; message = "m"; exit_code = 0 })) 0 "a written receipt keeps its outcome's code"
}
# ---------------------------------------------------------------------------- parameters, receipt, contract

Invoke-TestCase "parameters: a malformed digest or blank authority refuses invalid_parameter" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  $digest = Get-TestDigest $root
  Assert-TestRefused (Invoke-TestRemove $root "abc") "invalid_parameter" "a short digest"
  Assert-TestRefused (Invoke-TestRemove $root $digest.ToUpperInvariant()) "invalid_parameter" "an uppercase digest"
  Assert-TestRefused (Invoke-RtrInternal -Root $root -Mode "Remove" -ExpectedInventory $digest -Authority " " -Kept "none" -PoolRootFile $script:SuitePoolFile) "invalid_parameter" "a blank authority"
  Assert-TestTrue (Test-TestPresent (Join-Path $root "a.txt")) "nothing was deleted"
}

Invoke-TestCase "receipt: counts, bytes, digest, authority and machine-offset times are recorded" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "12345"; "sub/b.txt" = "67" }
  $survey = Invoke-TestSurvey $root
  $markerBytes = ([IO.File]::ReadAllBytes((Join-Path $root "owner.json"))).Length
  Assert-TestEqual $survey["inventory"]["files"] 3 "three files"
  Assert-TestEqual $survey["inventory"]["directories"] 2 "two directories"
  Assert-TestEqual $survey["inventory"]["bytes"] (7 + $markerBytes) "byte total"
  Assert-TestTrue ([string] $survey["started_at"] -match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$') "times carry the machine's offset"
  Assert-TestTrue ([string] $survey["program"]["sha256"] -match '^[0-9a-f]{64}$') "the program's hash is recorded"
  $removed = Invoke-TestRemove $root $survey["inventory"]["digest"]
  Assert-TestEqual $removed["deleted"]["entries"] $survey["inventory"]["entries"] "every inventoried entry was deleted"
  Assert-TestEqual $removed["authority"] "suite: test-owned fixture" "the authority text is recorded as given"
  Assert-TestEqual $removed["inventory"]["digest"] $survey["inventory"]["digest"] "the removal records the bound digest"
}

Invoke-TestCase "postcondition: a root whose absence cannot be confirmed ends in review (presence seam)" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  $digest = Get-TestDigest $root
  $original = (Get-Item "function:Test-RtrEntryPresent").ScriptBlock
  Set-Item "function:script:Test-RtrEntryPresent" { param([string] $Path) if ($script:RtrDeletionStarted) { return $true } return Test-CleanupPathExists $Path }
  try {
    $result = Invoke-TestRemove $root $digest
  } finally {
    Set-Item "function:script:Test-RtrEntryPresent" $original
  }
  Assert-TestEqual $result["outcome"] "review" "unconfirmed absence"
  Assert-TestEqual $result["reason"] "absence_unconfirmed" "the reason names it"
  foreach ($variant in @("other-parent", "unreadable-parent")) {
    $other = New-TestRoot $case $variant -Files @{ "a.txt" = "a" }
    $otherDigest = Get-TestDigest $other
    $replacement = if ($variant -eq "other-parent") {
      { param([psobject] $RootState) [pscustomobject]@{ VolumeSerial = $RootState.ParentMeta.VolumeSerial; FileId = ("F" * 32); Physical = $RootState.ParentPhysical } }
    } else {
      { param([psobject] $RootState) throw "parent unavailable" }
    }
    $script:SuiteHook = @{ Root = $other; Digest = $otherDigest }
    $script:SuiteResult = $null
    Use-TestFunction "Get-RtrParentObservation" $replacement { $script:SuiteResult = Invoke-TestRemove $script:SuiteHook.Root $script:SuiteHook.Digest }
    Assert-TestEqual $script:SuiteResult["outcome"] "review" "absence at $variant"
    Assert-TestEqual $script:SuiteResult["reason"] "absence_unconfirmed" "the reason at $variant"
  }
}

Invoke-TestCase "contract: the command line writes one JSON object and exits 0, 20 or 20 for survey, refusal and bad input" {
  param($case)
  $root = New-TestRoot $case "root" -Files @{ "a.txt" = "a" }
  $unmarked = New-TestRoot $case "unmarked" -MarkerJson $null
  $runs = @(
    @(@("-Root", $root, "-Survey"), 0, "surveyed"),
    @(@("-Root", $unmarked, "-Survey"), 20, "refused"),
    @(@("-Root", $root, "-ExpectedInventory", "abc", "-Authority", "x", "-Kept", "y"), 20, "refused")
  )
  foreach ($run in $runs) {
    $arguments = @("-NoProfile", "-NonInteractive", "-File", $script:SuiteProgram) + $run[0]
    $result = Invoke-CleanupProcess -FileName $script:SuitePwsh -Arguments $arguments
    Assert-TestEqual $result.ExitCode $run[1] "exit code for $($run[0] -join ' ')"
    $lines = @($result.Stdout.Split("`n") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    Assert-TestEqual $lines.Count 1 "one stdout line"
    Assert-TestEqual (($lines[0] | ConvertFrom-Json).outcome) $run[2] "outcome"
    Assert-TestTrue ($result.Stderr -match "remove-test-root: $($run[2])") "a stderr summary"
  }
  $survey = (Invoke-CleanupProcess -FileName $script:SuitePwsh -Arguments @("-NoProfile", "-NonInteractive", "-File", $script:SuiteProgram, "-Root", $root, "-Survey")).Stdout | ConvertFrom-Json
  $removal = Invoke-CleanupProcess -FileName $script:SuitePwsh -Arguments @("-NoProfile", "-NonInteractive", "-File", $script:SuiteProgram, "-Root", $root, "-ExpectedInventory", $survey.inventory.digest, "-Authority", "suite fixture", "-Kept", "none")
  Assert-TestEqual $removal.ExitCode 0 "removal exit code"
  Assert-TestEqual (($removal.Stdout | ConvertFrom-Json).outcome) "removed" "removal outcome"
  Assert-TestTrue (-not (Test-TestPresent $root)) "the root is gone"
}

# ---------------------------------------------------------------------------- summary

try {
  Set-Location -LiteralPath $script:SuiteOriginalLocation.ProviderPath
} catch { }

if ($script:SuiteFailed -eq 0) {
  try {
    Remove-TestOwnedTree $script:SuiteFixtureRoot
  } catch {
    $script:SuiteFailed++
    $script:SuiteFailures.Add("success-fixture-cleanup :: $($_.Exception.Message)")
  }
}

$summary = [ordered]@{
  outcome = if ($script:SuiteFailed -eq 0) { "passed" } else { "failed" }
  passed = $script:SuitePassed
  failed = $script:SuiteFailed
  skipped = $script:SuiteSkipped
  case_filter = if ([string]::IsNullOrEmpty($script:SuiteCaseFilter)) { $null } else { $script:SuiteCaseFilter }
  filtered = $script:SuiteFiltered
  retained_fixture_root = if ($script:SuiteFailed -eq 0) { $null } else { $script:SuiteFixtureRoot }
  failures = @($script:SuiteFailures)
  skips = @($script:SuiteSkips)
}
[Console]::Out.WriteLine(($summary | ConvertTo-Json -Compress -Depth 4))
if ($script:SuiteFailed -gt 0) { exit 1 }
exit 0
