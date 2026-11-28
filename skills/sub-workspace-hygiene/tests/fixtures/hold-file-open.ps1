#requires -Version 7.4

<#
Disposable cleanup test fixture: holds an exact file without delete sharing until its
parent test process writes one line to standard input.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory)] [string] $Path,
  [Parameter(Mandatory)] [string] $ReadyPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$stream = [IO.FileStream]::new(
  $Path,
  [IO.FileMode]::Open,
  [IO.FileAccess]::Read,
  [IO.FileShare]::Read
)
try {
  [IO.File]::WriteAllText($ReadyPath, "ready", [Text.UTF8Encoding]::new($false))
  [void] [Console]::In.ReadLine()
} finally {
  $stream.Dispose()
}
