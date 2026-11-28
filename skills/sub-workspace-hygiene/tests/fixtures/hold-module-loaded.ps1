#requires -Version 7.4

<#
Disposable Change 5 fixture. It loads one or more named native modules and
holds them until its parent test process writes one line to standard input.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory, Position = 0)] [string] $ReadyPath,
  [Parameter(Mandatory, Position = 1, ValueFromRemainingArguments)] [string[]] $ModulePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$handles = [Collections.Generic.List[IntPtr]]::new()
try {
  foreach ($item in $ModulePath) {
    $handles.Add([Runtime.InteropServices.NativeLibrary]::Load($item))
  }
  [IO.File]::WriteAllText($ReadyPath, 'ready', [Text.UTF8Encoding]::new($false))
  [void] [Console]::In.ReadLine()
} finally {
  for ($index = $handles.Count - 1; $index -ge 0; $index--) {
    [Runtime.InteropServices.NativeLibrary]::Free($handles[$index])
  }
}
