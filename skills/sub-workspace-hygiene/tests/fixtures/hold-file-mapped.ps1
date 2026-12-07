#requires -Version 7.4

<#
Disposable remove-test-root fixture: maps an exact file as a data view (read-only, or writable
with -Writable), closes its file handle so only the mapping remains, and holds the mapping until
its parent test process writes one line to standard input.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory)] [string] $Path,
  [Parameter(Mandatory)] [string] $ReadyPath,
  [switch] $Writable
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not ("RtrFixture.DataMapping" -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace RtrFixture
{
    public static class DataMapping
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileMappingW(IntPtr file, IntPtr security, uint protect, uint high, uint low, string name);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr MapViewOfFile(IntPtr mapping, uint access, uint high, uint low, UIntPtr bytes);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool UnmapViewOfFile(IntPtr view);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr handle);

        // Returns the mapping and view; the file handle is already closed.
        public static IntPtr[] Map(string path, bool writable)
        {
            uint access = writable ? 0xC0000000u : 0x80000000u;
            IntPtr file = CreateFileW(@"\\?\" + path, access, 0x7, IntPtr.Zero, 3, 0, IntPtr.Zero);
            if (file == new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
            IntPtr mapping = CreateFileMappingW(file, IntPtr.Zero, writable ? 0x04u : 0x02u, 0, 0, null);
            int error = Marshal.GetLastWin32Error();
            CloseHandle(file);
            if (mapping == IntPtr.Zero) throw new Win32Exception(error);
            IntPtr view = MapViewOfFile(mapping, writable ? 0x0002u : 0x0004u, 0, 0, UIntPtr.Zero);
            if (view == IntPtr.Zero) { error = Marshal.GetLastWin32Error(); CloseHandle(mapping); throw new Win32Exception(error); }
            return new[] { mapping, view };
        }

        public static void Release(IntPtr[] handles)
        {
            UnmapViewOfFile(handles[1]);
            CloseHandle(handles[0]);
        }
    }
}
'@
}

$handles = [RtrFixture.DataMapping]::Map($Path, [bool] $Writable)
try {
  [IO.File]::WriteAllText($ReadyPath, "ready", [Text.UTF8Encoding]::new($false))
  [void] [Console]::In.ReadLine()
} finally {
  [RtrFixture.DataMapping]::Release($handles)
}
