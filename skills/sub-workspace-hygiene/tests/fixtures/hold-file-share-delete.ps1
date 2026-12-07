#requires -Version 7.4

<#
Disposable remove-test-root fixture: holds an exact file open with read, write and delete
sharing (the libuv default Bun and Node use) until its parent test process writes one line to
standard input.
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
  [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
)
try {
  [IO.File]::WriteAllText($ReadyPath, "ready", [Text.UTF8Encoding]::new($false))
  [void] [Console]::In.ReadLine()
} finally {
  $stream.Dispose()
}
