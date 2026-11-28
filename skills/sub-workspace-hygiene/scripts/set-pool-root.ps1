#requires -Version 7.4

<#
.SYNOPSIS
Writes the installation's pool-root file, which names the one folder whose linked
checkouts cleanup-worktree.ps1 and unlink-root-link.ps1 may reach and the Git they run.

.NOTES
The root, the Git path and the file's placement are checked by cleanup-worktree.ps1's own
functions, loaded below, so this script and the programs that read the file apply one set of
checks. It writes only the file and its folder; it never creates the pool root. It is the
only place a Git is looked for or a candidate Git is run: the programs run only the Git
recorded here.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory)]
  [AllowEmptyString()]
  [string] $PoolRoot,

  [string] $Git,

  [switch] $Replace
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$poolRootWasDotSourced = $MyInvocation.InvocationName -eq "."
$poolRootSubmitted = $PoolRoot
$poolRootSubmittedGit = $Git
$poolRootReplace = [bool] $Replace
$poolRootCleanupProgram = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "cleanup-worktree.ps1"))
. $poolRootCleanupProgram

# Git 2.36 added `git worktree list --porcelain -z`, the registration list cleanup reads.
$script:PoolRootGitMinimum = [version] "2.36"

function New-PoolRootSetupResult {
  param(
    [Parameter(Mandatory)] [ValidateSet("written", "refused", "error")] [string] $Outcome,
    [AllowNull()] [string] $File,
    [AllowNull()] [string] $Root,
    [Parameter(Mandatory)] [string] $Message,
    [Parameter(Mandatory)] [ValidateSet(0, 20, 40)] [int] $ExitCode,
    [string[]] $Warnings = @(),
    [AllowNull()] [string] $PreviousRoot = $null,
    [AllowNull()] [psobject] $GitRecord = $null
  )

  return [pscustomobject]@{
    Outcome = $Outcome
    File = if ([string]::IsNullOrEmpty($File)) { $null } else { $File }
    Root = if ([string]::IsNullOrEmpty($Root)) { $null } else { $Root }
    Git = if ($null -eq $GitRecord) { $null } else { [string] $GitRecord.Path }
    GitVersion = if ($null -eq $GitRecord) { $null } else { [string] $GitRecord.Version }
    GitSource = if ($null -eq $GitRecord) { $null } else { [string] $GitRecord.Source }
    PreviousRoot = if ([string]::IsNullOrEmpty($PreviousRoot)) { $null } else { $PreviousRoot }
    Message = Limit-CleanupMessage $Message
    ExitCode = $ExitCode
    Warnings = @($Warnings | ForEach-Object { Limit-CleanupMessage $_ })
  }
}

function Write-PoolRootSetupResult {
  param([Parameter(Mandatory)] [psobject] $Result)

  $stream = [IO.MemoryStream]::new()
  try {
    $options = [Text.Json.JsonWriterOptions]::new()
    $options.Indented = $false
    $writer = [Text.Json.Utf8JsonWriter]::new($stream, $options)
    try {
      $writer.WriteStartObject()
      $writer.WriteString("outcome", [string] $Result.Outcome)
      foreach ($field in @(
          @("pool_root_file", $Result.File), @("pool_root", $Result.Root), @("git", $Result.Git),
          @("git_version", $Result.GitVersion), @("git_source", $Result.GitSource), @("previous_pool_root", $Result.PreviousRoot))) {
        if ($null -eq $field[1]) { $writer.WriteNull([string] $field[0]) } else { $writer.WriteString([string] $field[0], [string] $field[1]) }
      }
      $writer.WriteString("message", [string] $Result.Message)
      $writer.WriteStartArray("warnings")
      foreach ($warning in $Result.Warnings) { $writer.WriteStringValue([string] $warning) }
      $writer.WriteEndArray()
      $writer.WriteEndObject()
      $writer.Flush()
    } finally {
      $writer.Dispose()
    }
    [Console]::Out.WriteLine($script:CleanupUtf8.GetString($stream.ToArray()))
    [Console]::Out.Flush()
    foreach ($warning in $Result.Warnings) {
      [Console]::Error.WriteLine("set-pool-root: warning: $warning")
    }
    [Console]::Error.WriteLine(("set-pool-root: {0}: {1}" -f @($Result.Outcome, $Result.Message)))
    [Console]::Error.Flush()
  } finally {
    $stream.Dispose()
  }
}

function Get-PoolRootSetupBytes {
  param(
    [Parameter(Mandatory)] [string] $Root,
    [Parameter(Mandatory)] [string] $GitPath
  )

  $stream = [IO.MemoryStream]::new()
  try {
    $writer = [Text.Json.Utf8JsonWriter]::new($stream)
    try {
      $writer.WriteStartObject()
      $writer.WriteNumber("schema", 2)
      $writer.WriteString("pool_root", $Root)
      $writer.WriteString("git", $GitPath)
      $writer.WriteEndObject()
      $writer.Flush()
    } finally {
      $writer.Dispose()
    }
    $stream.WriteByte(10)
    return ,$stream.ToArray()
  } finally {
    $stream.Dispose()
  }
}

function Assert-PoolRootSetupNoDotDot {
  # Linux resolves a ".." step physically, after any symbolic link before it, so the text
  # read lexically can name a different folder than the kernel would; Windows resolves ".."
  # lexically, so there it is a harmless spelling.
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Path,
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Subject
  )

  if ($script:CleanupIsWindows) { return }
  foreach ($component in $Path.Split("/")) {
    if ([string]::Equals($component, "..", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal $ReasonCode "$Subject holds a '..' step, which Linux resolves after any symbolic link before it, so it may name another folder than its text; write it without '..': $Path"
    }
  }
}

function ConvertTo-PoolRootSetupSpelling {
  # Setup's one normalization of a submitted root: separator direction (Windows), trailing and
  # doubled separators, "." steps, and on Windows ".." steps, short-name components and a
  # trailing dot or space name the same folder, so setup writes their canonical form. A form the canonical spelling cannot carry
  # (relative, UNC, device) is passed on unchanged for the shared checks to refuse by name.
  param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Path)

  if ([string]::IsNullOrWhiteSpace($Path) -or $Path.IndexOf([char] 0) -ge 0) { return $Path }
  Assert-PoolRootSetupNoDotDot $Path "pool_root_not_canonical" "The pool root"
  try {
    return Get-CanonicalCleanupPath $Path -RequireAbsolute
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return $Path
  }
}

function Get-PoolRootRegistryGitCandidates {
  # Windows: the Git for Windows installer's InstallPath, machine-wide (64-bit, then 32-bit
  # registry view), then per user; each names <InstallPath>\cmd\git.exe. Read only.
  $found = [Collections.Generic.List[object]]::new()
  if (-not $script:CleanupIsWindows) { return ,$found.ToArray() }
  $sources = @(
    @("HKLM\SOFTWARE\GitForWindows", [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64),
    @("HKLM\SOFTWARE\WOW6432Node\GitForWindows", [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry32),
    @("HKCU\SOFTWARE\GitForWindows", [Microsoft.Win32.RegistryHive]::CurrentUser, [Microsoft.Win32.RegistryView]::Default)
  )
  foreach ($source in $sources) {
    try {
      $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($source[1], $source[2])
      try {
        $key = $base.OpenSubKey("SOFTWARE\GitForWindows")
        if ($null -eq $key) { continue }
        try {
          $install = $key.GetValue("InstallPath", $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        } finally {
          $key.Dispose()
        }
        if ($install -is [string] -and $install.Length -gt 0) {
          $found.Add([pscustomobject]@{ Source = "registry $($source[0]) InstallPath"; Path = $install.TrimEnd("\") + "\cmd\git.exe" })
        }
      } finally {
        $base.Dispose()
      }
    } catch {
      # An unreadable registry view is not a candidate; PATH is still searched.
    }
  }
  return ,$found.ToArray()
}

function Find-PoolRootSetupGit {
  # The Git setup records, before its checks: -Git when given; else on Windows the first Git
  # for Windows registry entry whose git.exe exists; else the first git on PATH. Relative PATH
  # entries are skipped: they name a folder only relative to the current directory.
  param(
    [AllowNull()] [AllowEmptyString()] [string] $Explicit,
    [AllowNull()] [object[]] $RegistryCandidates,
    [AllowNull()] [string] $PathValue,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [Collections.Generic.List[string]] $Warnings
  )

  if (-not [string]::IsNullOrEmpty($Explicit)) {
    return [pscustomobject]@{ Source = "-Git"; Path = $Explicit }
  }
  $registry = if ($null -eq $RegistryCandidates) { Get-PoolRootRegistryGitCandidates } else { $RegistryCandidates }
  foreach ($candidate in $registry) {
    $path = [string] $candidate.Path
    if ([IO.Path]::IsPathFullyQualified($path) -and [IO.File]::Exists($path)) { return $candidate }
    $Warnings.Add("$($candidate.Source) names $path, which is not an existing absolute file; looking on PATH.")
  }
  # A [string] parameter is never $null in PowerShell (unbound or $null, it is ""), so only
  # binding says whether a PATH text was supplied.
  $pathText = if ($PSBoundParameters.ContainsKey("PathValue")) { $PathValue } else { [Environment]::GetEnvironmentVariable("PATH") }
  $name = if ($script:CleanupIsWindows) { "git.exe" } else { "git" }
  foreach ($entry in ([string] $pathText).Split([IO.Path]::PathSeparator)) {
    $folder = $entry.Trim().Trim('"')
    if ($folder.Length -eq 0) { continue }
    $absolute = if ($script:CleanupIsWindows) { [IO.Path]::IsPathFullyQualified($folder) } else { $folder.StartsWith("/", [StringComparison]::Ordinal) }
    if (-not $absolute) { continue }
    $file = [IO.Path]::Join($folder, $name)
    if ([IO.File]::Exists($file)) {
      return [pscustomobject]@{ Source = "PATH"; Path = $file }
    }
  }
  Throw-CleanupPoolRootRefusal "git_not_found" "No Git was found$(if ($script:CleanupIsWindows) { ' in the Git for Windows registry entries or' }) on PATH. Pass -Git with the absolute path of the git executable."
}

function Invoke-PoolRootGitProbe {
  # Runs a candidate Git once, with Git's environment cleared as for every program Git call.
  # This is the only place a candidate runs; the programs run only the recorded Git.
  param(
    [Parameter(Mandatory)] [string] $Candidate,
    [Parameter(Mandatory)] [string[]] $Arguments
  )

  try {
    return Invoke-CleanupProcess -FileName $Candidate -Arguments $Arguments -GitEnvironment -ReadOnlyGit
  } catch {
    Throw-CleanupPoolRootRefusal "git_not_runnable" ("$Candidate could not be run, or its output read: " + (Limit-CleanupMessage $_.Exception.Message))
  }
}

function Resolve-PoolRootSetupGit {
  # Turns a candidate into the path setup records: its final path with every link followed,
  # then the programs' own per-call checks, then Git 2.36 or later, then not a shim.
  param(
    [Parameter(Mandatory)] [psobject] $Candidate,
    [Parameter(Mandatory)] [string] $PoolRoot
  )

  $raw = [string] $Candidate.Path
  Assert-PoolRootSetupNoDotDot $raw "git_not_canonical" "The Git path"
  $spelled = ConvertTo-CleanupGitForm $raw
  try {
    $resolved = Get-CanonicalCleanupPath ([string] [Acf.WorktreeCleanup.Native]::GetFinalPathFollowingLinks($spelled)) -RequireAbsolute
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-CleanupPoolRootRefusal "git_unsupported_form" ("The Git path's final path is not a supported local path: " + $_.Exception.Message)
  } catch {
    $code = Get-CleanupNativeErrorCode $_.Exception
    if ($code -in @(2, 3)) {
      Throw-CleanupPoolRootRefusal "git_missing" "No file exists at the Git path ($($Candidate.Source)): $raw"
    }
    if ($null -eq $code) {
      Throw-CleanupPoolRootRefusal "git_not_local" ("The Git path does not resolve to a local file: " + (Limit-CleanupMessage $_.Exception.Message))
    }
    Throw-CleanupPoolRootRefusal "git_unreadable" ("The Git path could not be resolved: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  $resolved = Assert-CleanupGitExecutable -Path $resolved -PoolRoot $PoolRoot

  $versionRun = Invoke-PoolRootGitProbe $resolved @("--version")
  $firstLine = @(([string] $versionRun.Stdout) -split "\r?\n")[0]
  $match = [Text.RegularExpressions.Regex]::Match($firstLine, '^git version (\d+)\.(\d+)')
  if ($versionRun.ExitCode -ne 0 -or -not $match.Success) {
    Throw-CleanupPoolRootRefusal "git_not_git" ("$resolved is not Git: '--version' exited {0} and printed '{1}'." -f @($versionRun.ExitCode, (Limit-CleanupMessage $firstLine)))
  }
  $version = [version]::new([int] $match.Groups[1].Value, [int] $match.Groups[2].Value)
  if ($version -lt $script:PoolRootGitMinimum) {
    Throw-CleanupPoolRootRefusal "git_too_old" "$resolved is Git $version; cleanup needs Git $($script:PoolRootGitMinimum) or later, which added 'git worktree list --porcelain -z', the registration list it reads."
  }

  # A shim or wrapper kept outside the installation it starts (a package manager's shims
  # folder) chooses its Git each time it runs, from its own configuration; Git reports the
  # installation it runs from as its exec path, so the recorded path must lie inside it.
  $execRun = Invoke-PoolRootGitProbe $resolved @("--exec-path")
  $execText = @(([string] $execRun.Stdout) -split "\r?\n")[0]
  $installation = $null
  try {
    if ($execRun.ExitCode -ne 0) { throw "exit $($execRun.ExitCode)" }
    $installation = ConvertTo-CleanupGitForm $execText
    # Git's exec path is <prefix>/libexec/git-core or <prefix>/lib/git-core; Git for Windows
    # adds its MSYS2 environment folder (mingw64) between the installation and the prefix.
    $levels = if ($script:CleanupIsWindows) { 3 } else { 2 }
    for ($level = 0; $level -lt $levels -and $null -ne $installation; $level++) {
      $installation = [IO.Path]::GetDirectoryName($installation)
    }
    if ([string]::IsNullOrEmpty($installation)) { throw "too short" }
    $installation = Get-CanonicalCleanupPath ([string] [Acf.WorktreeCleanup.Native]::GetFinalPathFollowingLinks($installation)) -RequireAbsolute
  } catch {
    Throw-CleanupPoolRootRefusal "git_exec_path_unusable" ("$resolved reports its exec path as '{0}', which does not name a local installation folder, so setup cannot tell whether it is a shim; pass a Git built for this platform." -f (Limit-CleanupMessage $execText))
  }
  if (-not (Test-CleanupPathWithin $resolved $installation)) {
    $names = if ($script:CleanupIsWindows) { @("cmd\git.exe", "bin\git.exe") } else { @("bin/git") }
    $suggestion = $null
    foreach ($name in $names) {
      $probe = Join-Path $installation $name
      if ([IO.File]::Exists($probe)) { $suggestion = $probe; break }
    }
    $pass = if ($null -eq $suggestion) { "the git executable inside $installation" } else { $suggestion }
    Throw-CleanupPoolRootRefusal "git_shim" "$resolved is not inside the Git installation it starts ($installation): it is a shim or wrapper that chooses its Git each time it runs. Pass the Git itself as -Git: $pass"
  }
  return [pscustomobject]@{ Path = $resolved; Version = $firstLine.Substring("git version ".Length).Trim(); Source = [string] $Candidate.Source }
}

function Invoke-PoolRootSetupInternal {
  <# Internal test seam: tests pass a fixture file location and, for discovery, fixture registry
     candidates and a PATH value; the public call passes the fixed file, the registry and PATH. #>
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $PoolRoot,
    [Parameter(Mandatory)] [string] $File,
    [AllowNull()] [AllowEmptyString()] [string] $Git,
    [switch] $Replace,
    [AllowNull()] [scriptblock] $BeforeMoveTestHook,
    [AllowNull()] [object[]] $RegistryCandidates,
    [AllowNull()] [string] $PathValue
  )

  $warnings = [Collections.Generic.List[string]]::new()
  $temporary = $null
  try {
    $exists = Assert-CleanupPoolRootFilePlacement $File
    $spelledRoot = ConvertTo-PoolRootSetupSpelling $PoolRoot
    $root = Assert-CleanupPoolRoot -PoolRoot $spelledRoot -File $File
    if ($exists -and -not $Replace) {
      Throw-CleanupPoolRootRefusal "pool_root_file_exists" "A pool-root file already exists at $File; pass -Replace to overwrite it."
    }
    # For the report only: the root the file named before this write, as written there,
    # whether or not it would still pass the reader's checks; null if it cannot be read.
    $previousRoot = $null
    if ($exists) {
      try {
        if ((Get-Item -LiteralPath $File -Force).Length -le 4096) {
          $previousJson = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($File, $script:CleanupUtf8)) -AsHashtable
          if ($previousJson -is [Collections.IDictionary] -and $previousJson["pool_root"] -is [string]) { $previousRoot = $previousJson["pool_root"] }
        }
      } catch { $previousRoot = $null }
    }
    if ($script:CleanupIsWindows -and $root.Length -gt $script:CleanupPoolRootLengthAdvice) {
      $warnings.Add("The pool root is $($root.Length) characters long. Git for Windows refuses a worktree path longer than about 215 characters, so a root over $($script:CleanupPoolRootLengthAdvice) leaves little room for <project>\<repository>\<task>\worktree beneath it.")
    }
    $find = @{ Explicit = $Git; RegistryCandidates = $RegistryCandidates; Warnings = $warnings }
    if ($PSBoundParameters.ContainsKey("PathValue")) { $find["PathValue"] = $PathValue }
    $candidate = Find-PoolRootSetupGit @find
    $gitRecord = Resolve-PoolRootSetupGit -Candidate $candidate -PoolRoot $root

    $folder = [IO.Path]::GetDirectoryName($File)
    if (-not (Test-CleanupPathExists $folder)) {
      [void] [IO.Directory]::CreateDirectory($folder)
    }
    # The folder now exists in full: its placement and its physical separation from the root are checked again.
    [void] (Assert-CleanupPoolRootFilePlacement $File)
    $root = Assert-CleanupPoolRoot -PoolRoot $root -File $File

    $temporary = Join-Path $folder (".pool-root.{0}.tmp" -f [Guid]::NewGuid().ToString("N"))
    $bytes = Get-PoolRootSetupBytes $root $gitRecord.Path
    $stream = [IO.File]::Open($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $stream.Write($bytes, 0, $bytes.Length)
      $stream.Flush($true)
    } finally {
      $stream.Dispose()
    }
    if ($null -ne $BeforeMoveTestHook) { [void] (& $BeforeMoveTestHook $temporary) }
    try {
      # Without -Replace the move refuses an existing destination, so a file that appeared
      # since the check above is never overwritten; with -Replace it replaces it whole.
      [IO.File]::Move($temporary, $File, [bool] $Replace)
    } catch [IO.IOException] {
      if (-not $Replace -and (Test-CleanupPathExists $File)) {
        Throw-CleanupPoolRootRefusal "pool_root_file_exists" "A pool-root file appeared at $File while this one was written; nothing was overwritten."
      }
      throw
    }
    $temporary = $null

    # Read back through the same reader the programs use.
    $layout = Get-CleanupConfiguredLayout -PoolRootFile $File
    $writtenMessage = "The pool-root file names $($layout.PoolRoot) and Git $($layout.GitPath) (Git $($gitRecord.Version), from $($gitRecord.Source))."
    if ($exists) {
      $writtenMessage += if ($null -eq $previousRoot) { " It replaced a file whose root could not be read." } else { " It replaced $previousRoot." }
    }
    return New-PoolRootSetupResult "written" $File $layout.PoolRoot $writtenMessage 0 $warnings.ToArray() -PreviousRoot $previousRoot -GitRecord $gitRecord
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return New-PoolRootSetupResult "refused" $File $null $_.Exception.Message 20 $warnings.ToArray()
  } catch {
    return New-PoolRootSetupResult "error" $File $null ("The pool-root file could not be written: " + (Limit-CleanupMessage $_.Exception.Message)) 40 $warnings.ToArray()
  } finally {
    if ($null -ne $temporary -and [IO.File]::Exists($temporary)) {
      try { [IO.File]::Delete($temporary) } catch { }
    }
  }
}

if (-not $poolRootWasDotSourced) {
  $poolRootFile = $null
  try {
    Assert-CleanupSupportedPlatform
    $poolRootFile = Get-CleanupPoolRootFileLocation
    $poolRootResult = Invoke-PoolRootSetupInternal -PoolRoot $poolRootSubmitted -File $poolRootFile -Git $poolRootSubmittedGit -Replace:$poolRootReplace
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $poolRootResult = New-PoolRootSetupResult "refused" $poolRootFile $null $_.Exception.Message 20
  } catch {
    $poolRootResult = New-PoolRootSetupResult "error" $poolRootFile $null ("The pool-root file could not be located: " + (Limit-CleanupMessage $_.Exception.Message)) 40
  }
  try { Write-PoolRootSetupResult $poolRootResult } catch { }
  exit $poolRootResult.ExitCode
}
