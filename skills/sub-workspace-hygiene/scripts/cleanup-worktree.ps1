#requires -Version 7.4

<#
.SYNOPSIS
Removes one explicitly submitted, clean linked Git worktree or drains requests that
this program previously queued after a Windows sharing/access block.

.NOTES
The command deliberately has no target discovery, force, history,
process-control, or caller-selectable layout surface: it accepts no per-call or
environment override; the pool root and the Git it runs are read from the
installation's pool-root file. On Linux the same validation runs over a libc
native layer; the pending queue and drain are Windows-only.
#>

[CmdletBinding(DefaultParameterSetName = "Direct")]
param(
  [Parameter(ParameterSetName = "Direct")]
  [string] $WorktreePath,

  [Parameter(ParameterSetName = "Direct")]
  [string] $ExpectedHead,

  [Parameter(ParameterSetName = "Direct")]
  [AllowEmptyCollection()]
  [string[]] $GeneratedRoot = @(),

  [Parameter(Mandatory, ParameterSetName = "Drain")]
  [switch] $Drain
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:CleanupQueueLimit = 64KB
# Platform layer. The pool root and Git are installation settings: both are read from the
# pool-root file at one fixed location per platform (Get-CleanupPoolRootFileLocation), and no
# parameter or environment variable can supply or move them. Git has no compiled default:
# Initialize-CleanupLayout sets it from the checked layout, and no Git runs before that.
$script:CleanupIsWindows = [bool] $IsWindows
$script:CleanupIsLinux = [bool] $IsLinux
$script:CleanupPoolRootFileLimit = 4096
$script:CleanupPoolRootLengthAdvice = 100
$script:CleanupGitPath = $null
if ($script:CleanupIsWindows) {
$script:CleanupSeparator = "\"
$script:CleanupComparison = [System.StringComparison]::OrdinalIgnoreCase
$script:CleanupComparer = [System.StringComparer]::OrdinalIgnoreCase
} else {
$script:CleanupSeparator = "/"
$script:CleanupComparison = [System.StringComparison]::Ordinal
$script:CleanupComparer = [System.StringComparer]::Ordinal
}
$script:CleanupUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
$script:CleanupInventoryVersion = 3
$script:CleanupProgressState = $null
$script:CleanupConsoleProgressWriter = {
  param([Parameter(Mandatory)] [string] $Line)
  [Console]::Error.WriteLine($Line)
  [Console]::Error.Flush()
}

if (-not ("Acf.WorktreeCleanup.Native" -as [type])) {
  # One shared type set, then exactly one platform Native class with the same interface.
  $cleanupCommonSource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace Acf.WorktreeCleanup
{
    public sealed class RefusalException : Exception
    {
        public string ReasonCode { get; }
        public RefusalException(string reasonCode, string message) : base(message)
        {
            ReasonCode = reasonCode;
        }
    }

    public sealed class QueueFormatException : Exception
    {
        public string ReasonCode { get; }
        public QueueFormatException(string reasonCode, string message) : base(message)
        {
            ReasonCode = reasonCode;
        }
    }

    public sealed class NativeIdentity
    {
        public string VolumeSerial { get; set; }
        public string FileId { get; set; }
    }

    public sealed class ReparseData
    {
        public uint Tag { get; set; }
        public string Kind { get; set; }
        public string Target { get; set; }
        public bool Relative { get; set; }
    }

    public sealed class NoFollowTagInfo
    {
        public uint Attributes { get; set; }
        public uint Tag { get; set; }
        public bool NameSurrogate { get; set; }
    }

    public sealed class GeneratedRootSpec
    {
        public string Relative { get; set; }
        public string Path { get; set; }
    }

    public sealed class GeneratedRootState
    {
        public string Path { get; set; }
        public bool Present { get; set; }
        public uint? Attributes { get; set; }
        public NativeIdentity Identity { get; set; }
        public string PhysicalPath { get; set; }
        public string DosPath { get; set; }
    }

    public sealed class DanglingPrefixProofNode
    {
        public string Path { get; set; }
        public string WorktreeRelative { get; set; }
        public uint Attributes { get; set; }
        public NativeIdentity Identity { get; set; }
        public string PhysicalPath { get; set; }
        public string DosPath { get; set; }
        public DanglingPrefixProofNode Parent { get; set; }
    }

    public sealed class DanglingTargetProof
    {
        public string TargetState { get; set; }
        public GeneratedRootState ContainingRoot { get; set; }
        public DanglingPrefixProofNode DeepestExistingPrefix { get; set; }
        public string FirstMissingPath { get; set; }
        public string FirstMissingRelative { get; set; }
        public string FirstMissingComponent { get; set; }
    }

    public sealed class DeletePlanEntry
    {
        public string Path { get; set; }
        public string RootPath { get; set; }
        public string RootRelative { get; set; }
        public int Depth { get; set; }
        public bool Directory { get; set; }
        public bool Reparse { get; set; }
        public string Kind { get; set; }
        public uint Attributes { get; set; }
        public NativeIdentity Identity { get; set; }
        public DeletePlanEntry Parent { get; set; }
        public string WorktreeRelative { get; set; }
        public string EntryRelative { get; set; }
        public uint? ReparseTag { get; set; }
        public string ReparseKind { get; set; }
        public string ReparseTarget { get; set; }
        public string ReparseTargetClass { get; set; }
        public string ReparseContainingRoot { get; set; }
        public string ReparseTargetKind { get; set; }
        public uint? ReparseTargetAttributes { get; set; }
        public NativeIdentity ReparseTargetIdentity { get; set; }
        public string ReparseTargetPhysical { get; set; }
        public string ReparseFollowedTargetPhysical { get; set; }
        public string ReparseExpectedHeadMode { get; set; }
        public string ReparseExpectedHeadType { get; set; }
        public string ReparseExpectedHeadTreeOid { get; set; }
        public string ReparseExpectedHeadPath { get; set; }
        public DanglingTargetProof ReparseDanglingProof { get; set; }
    }

    public sealed class GeneratedRootComparer : System.Collections.Generic.IComparer<GeneratedRootSpec>
    {
        public int Compare(GeneratedRootSpec left, GeneratedRootSpec right)
        {
            int folded = StringComparer.OrdinalIgnoreCase.Compare(left.Relative, right.Relative);
            return folded != 0 ? folded : StringComparer.Ordinal.Compare(left.Relative, right.Relative);
        }
    }

    public sealed class DeletePlanInventoryComparer : System.Collections.Generic.IComparer<DeletePlanEntry>
    {
        public int Compare(DeletePlanEntry left, DeletePlanEntry right)
        {
            return StringComparer.Ordinal.Compare(left.WorktreeRelative, right.WorktreeRelative);
        }
    }

    public sealed class DeletePlanExecutionComparer : System.Collections.Generic.IComparer<DeletePlanEntry>
    {
        public int Compare(DeletePlanEntry left, DeletePlanEntry right)
        {
            if (left.Reparse != right.Reparse)
                return left.Reparse ? -1 : 1;
            int depth = right.Depth.CompareTo(left.Depth);
            return depth != 0 ? depth : StringComparer.Ordinal.Compare(right.Path, left.Path);
        }
    }

    public sealed class LinuxMountInfo
    {
        public ulong MountId { get; set; }
        public bool MountRoot { get; set; }
    }

    // One no-follow observation of an entry, for remove-test-root.ps1. Kind is "directory",
    // "file" or "reparse" on Windows; "directory", "file", "symlink" or "other" on Linux.
    // WriteTime is FILETIME ticks on Windows and nanoseconds since the epoch on Linux.
    public sealed class EntryMetadata
    {
        public string Kind { get; set; }
        public uint Attributes { get; set; }
        public uint Tag { get; set; }
        public long Size { get; set; }
        public long WriteTime { get; set; }
        public uint LinkCount { get; set; }
        public string VolumeSerial { get; set; }
        public string FileId { get; set; }
        public ulong MountId { get; set; }
        public bool MountRoot { get; set; }
    }
}
'@
  $cleanupWindowsSource = @'
namespace Acf.WorktreeCleanup
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_ID_128
    {
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 16)]
        public byte[] Identifier;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_ID_INFO
    {
        public ulong VolumeSerialNumber;
        public FILE_ID_128 FileId;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_CASE_SENSITIVE_INFO
    {
        public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_BASIC_INFO
    {
        public long CreationTime;
        public long LastAccessTime;
        public long LastWriteTime;
        public long ChangeTime;
        public uint FileAttributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_ATTRIBUTE_TAG_INFO
    {
        public uint FileAttributes;
        public uint ReparseTag;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_STANDARD_INFO
    {
        public long AllocationSize;
        public long EndOfFile;
        public uint NumberOfLinks;
        public byte DeletePending;
        public byte Directory;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_DISPOSITION_INFO
    {
        public byte DeleteFile;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FILE_DISPOSITION_INFO_EX
    {
        public uint Flags;
    }

    public static class Native
    {
        public const uint FILE_ATTRIBUTE_DIRECTORY = 0x00000010;
        public const uint FILE_ATTRIBUTE_REPARSE_POINT = 0x00000400;
        private const uint FILE_READ_ATTRIBUTES = 0x00000080;
        private const uint DELETE = 0x00010000;
        private const uint FILE_SHARE_READ = 0x00000001;
        private const uint FILE_SHARE_WRITE = 0x00000002;
        private const uint FILE_SHARE_DELETE = 0x00000004;
        private const uint OPEN_EXISTING = 3;
        private const uint FILE_FLAG_BACKUP_SEMANTICS = 0x02000000;
        private const uint FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;
        private const int FILE_BASIC_INFO_CLASS = 0;
        private const int FILE_ATTRIBUTE_TAG_INFO_CLASS = 9;
        private const int FILE_ID_INFO_CLASS = 18;
        private const int FILE_CASE_SENSITIVE_INFO_CLASS = 23;
        private const uint FILE_CS_FLAG_CASE_SENSITIVE_DIR = 0x00000001;
        private const uint FSCTL_GET_REPARSE_POINT = 0x000900A8;
        private const uint IO_REPARSE_TAG_MOUNT_POINT = 0xA0000003;
        private const uint IO_REPARSE_TAG_SYMLINK = 0xA000000C;
        private const uint MOVEFILE_REPLACE_EXISTING = 0x00000001;
        private const uint MOVEFILE_WRITE_THROUGH = 0x00000008;
        private const uint VOLUME_NAME_DOS = 0x00000000;
        private const uint VOLUME_NAME_GUID = 0x00000001;

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(
            string fileName,
            uint desiredAccess,
            uint shareMode,
            IntPtr securityAttributes,
            uint creationDisposition,
            uint flagsAndAttributes,
            IntPtr templateFile);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandleEx(
            SafeFileHandle file,
            int informationClass,
            ref FILE_ID_INFO information,
            uint bufferSize);

        [DllImport("kernel32.dll", EntryPoint = "GetFileInformationByHandleEx", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileCaseSensitiveInformationByHandleEx(
            SafeFileHandle file,
            int informationClass,
            ref FILE_CASE_SENSITIVE_INFO information,
            uint bufferSize);

        [DllImport("kernel32.dll", EntryPoint = "GetFileInformationByHandleEx", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileBasicInformationByHandleEx(
            SafeFileHandle file,
            int informationClass,
            ref FILE_BASIC_INFO information,
            uint bufferSize);

        [DllImport("kernel32.dll", EntryPoint = "GetFileInformationByHandleEx", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileAttributeTagInformationByHandleEx(
            SafeFileHandle file,
            int informationClass,
            ref FILE_ATTRIBUTE_TAG_INFO information,
            uint bufferSize);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DeleteFileW(string fileName);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool RemoveDirectoryW(string pathName);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool MoveFileExW(string existingFileName, string newFileName, uint flags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandleW(
            SafeFileHandle file,
            StringBuilder path,
            uint pathLength,
            uint flags);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DeviceIoControl(
            SafeFileHandle device,
            uint controlCode,
            IntPtr inputBuffer,
            uint inputBufferSize,
            byte[] outputBuffer,
            uint outputBufferSize,
            out uint bytesReturned,
            IntPtr overlapped);

        private static string ToExtendedLocalPath(string path)
        {
            if (string.IsNullOrWhiteSpace(path))
                throw new ArgumentException("Native paths must be non-empty absolute local drive paths.", nameof(path));
            if (path.Length < 3 ||
                !((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) ||
                path[1] != ':' ||
                path[2] != '\\' ||
                path.IndexOf('/') >= 0 ||
                path.IndexOf('\0') >= 0 ||
                path.IndexOf(':', 2) >= 0)
                throw new ArgumentException("Native paths must use ordinary absolute local drive syntax.", nameof(path));

            string remainder = path.Substring(3);
            if (remainder.Length > 0)
            {
                foreach (string component in remainder.Split('\\'))
                {
                    if (component.Length == 0 ||
                        component == "." ||
                        component == ".." ||
                        component.EndsWith(" ", StringComparison.Ordinal) ||
                        component.EndsWith(".", StringComparison.Ordinal))
                        throw new ArgumentException("Native paths must already be canonical ordinary local paths.", nameof(path));
                }
            }

            string extended = @"\\?\" + path;
            if (extended.Length >= 32767)
                throw new PathTooLongException("The validated local path exceeds the Win32 extended-length limit.");
            return extended;
        }

        private static SafeFileHandle OpenNoFollow(string path)
        {
            SafeFileHandle handle = CreateFileW(
                ToExtendedLocalPath(path),
                FILE_READ_ATTRIBUTES,
                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
                IntPtr.Zero);

            if (handle.IsInvalid)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to open path without following it: " + path);
            return handle;
        }

        private static SafeFileHandle OpenFollowingReparse(string path)
        {
            SafeFileHandle handle = CreateFileW(
                ToExtendedLocalPath(path),
                FILE_READ_ATTRIBUTES,
                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_BACKUP_SEMANTICS,
                IntPtr.Zero);
            if (handle.IsInvalid)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to open path while resolving its target: " + path);
            return handle;
        }

        public static uint GetAttributes(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
            {
                FILE_BASIC_INFO information = new FILE_BASIC_INFO();
                uint size = (uint)Marshal.SizeOf<FILE_BASIC_INFO>();
                if (!GetFileBasicInformationByHandleEx(handle, FILE_BASIC_INFO_CLASS, ref information, size))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read no-follow path attributes: " + path);
                return information.FileAttributes;
            }
        }

        public static NoFollowTagInfo GetNoFollowAttributeTag(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
            {
                FILE_ATTRIBUTE_TAG_INFO information = new FILE_ATTRIBUTE_TAG_INFO();
                uint size = (uint)Marshal.SizeOf<FILE_ATTRIBUTE_TAG_INFO>();
                if (!GetFileAttributeTagInformationByHandleEx(handle, FILE_ATTRIBUTE_TAG_INFO_CLASS, ref information, size))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read no-follow path attributes and tag: " + path);
                return new NoFollowTagInfo
                {
                    Attributes = information.FileAttributes,
                    Tag = information.ReparseTag,
                    NameSurrogate = (information.ReparseTag & 0x20000000U) != 0
                };
            }
        }

        public static NativeIdentity GetIdentity(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
            {
                FILE_ID_INFO information = new FILE_ID_INFO
                {
                    FileId = new FILE_ID_128 { Identifier = new byte[16] }
                };
                uint size = (uint)Marshal.SizeOf<FILE_ID_INFO>();
                if (!GetFileInformationByHandleEx(handle, FILE_ID_INFO_CLASS, ref information, size))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read path identity: " + path);

                return new NativeIdentity
                {
                    VolumeSerial = information.VolumeSerialNumber.ToString("X16"),
                    FileId = Convert.ToHexString(information.FileId.Identifier)
                };
            }
        }

        public static ReparseData GetReparseData(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
            {
                byte[] buffer = new byte[16 * 1024];
                uint returned;
                if (!DeviceIoControl(handle, FSCTL_GET_REPARSE_POINT, IntPtr.Zero, 0, buffer, (uint)buffer.Length, out returned, IntPtr.Zero))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read reparse metadata: " + path);

                if (returned < 8)
                    throw new InvalidDataException("Truncated reparse metadata: " + path);

                uint tag = BitConverter.ToUInt32(buffer, 0);
                int baseOffset;
                ushort substituteOffset;
                ushort substituteLength;
                bool relative = false;
                string kind;

                if (tag == IO_REPARSE_TAG_MOUNT_POINT)
                {
                    if (returned < 16)
                        throw new InvalidDataException("Truncated mount-point metadata: " + path);
                    substituteOffset = BitConverter.ToUInt16(buffer, 8);
                    substituteLength = BitConverter.ToUInt16(buffer, 10);
                    baseOffset = 16;
                    kind = "mount_point";
                }
                else if (tag == IO_REPARSE_TAG_SYMLINK)
                {
                    if (returned < 20)
                        throw new InvalidDataException("Truncated symbolic-link metadata: " + path);
                    substituteOffset = BitConverter.ToUInt16(buffer, 8);
                    substituteLength = BitConverter.ToUInt16(buffer, 10);
                    uint flags = BitConverter.ToUInt32(buffer, 16);
                    relative = (flags & 1) == 1;
                    baseOffset = 20;
                    kind = "symbolic_link";
                }
                else
                {
                    return new ReparseData { Tag = tag, Kind = "unknown", Target = null, Relative = false };
                }

                int start = baseOffset + substituteOffset;
                int end = start + substituteLength;
                if (substituteLength == 0 || start < baseOffset || end > returned)
                    throw new InvalidDataException("Invalid reparse target metadata: " + path);

                return new ReparseData
                {
                    Tag = tag,
                    Kind = kind,
                    Target = Encoding.Unicode.GetString(buffer, start, substituteLength),
                    Relative = relative
                };
            }
        }

        public static bool IsCaseSensitiveDirectory(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
            {
                FILE_CASE_SENSITIVE_INFO information = new FILE_CASE_SENSITIVE_INFO();
                uint size = (uint)Marshal.SizeOf<FILE_CASE_SENSITIVE_INFO>();
                if (!GetFileCaseSensitiveInformationByHandleEx(handle, FILE_CASE_SENSITIVE_INFO_CLASS, ref information, size))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read directory case-sensitivity: " + path);
                return (information.Flags & FILE_CS_FLAG_CASE_SENSITIVE_DIR) != 0;
            }
        }

        public static string GetFinalPhysicalPath(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
            {
                return ReadFinalPhysicalPath(handle, path);
            }
        }

        public static string GetFinalPhysicalPathFollowingReparse(string path)
        {
            using (SafeFileHandle handle = OpenFollowingReparse(path))
                return ReadFinalPhysicalPath(handle, path);
        }

        public static string GetFinalDosPath(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
                return ReadOrdinaryDosPath(handle, path);
        }

        // set-pool-root.ps1 only: the final DOS path of what a path names once every link,
        // junction or other reparse point on it is followed. The programs never call it.
        public static string GetFinalPathFollowingLinks(string path)
        {
            using (SafeFileHandle handle = OpenFollowingReparse(path))
                return ReadOrdinaryDosPath(handle, path);
        }

        private static string ReadOrdinaryDosPath(SafeFileHandle handle, string path)
        {
            string value = ReadFinalPath(handle, path, VOLUME_NAME_DOS, "DOS");
            if (!value.StartsWith(@"\\?\", StringComparison.Ordinal) ||
                value.Length < 7 ||
                !((value[4] >= 'A' && value[4] <= 'Z') || (value[4] >= 'a' && value[4] <= 'z')) ||
                value[5] != ':' || value[6] != '\\')
                throw new InvalidDataException("Final path did not use local DOS-drive syntax: " + path);
            string ordinary = value.Substring(4);
            return ordinary.Length > 3 ? ordinary.TrimEnd('\\') : ordinary;
        }

        private static string ReadFinalPhysicalPath(SafeFileHandle handle, string path)
        {
            string result = ReadFinalPath(handle, path, VOLUME_NAME_GUID, "volume-GUID");
            if (!result.StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Final path did not use volume-GUID syntax: " + path);
            return result.Length > 49 ? result.TrimEnd('\\') : result;
        }

        private static string ReadFinalPath(SafeFileHandle handle, string path, uint flags, string coordinate)
        {
            StringBuilder buffer = new StringBuilder(512);
            uint length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, flags);
            if (length == 0)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to resolve final " + coordinate + " path: " + path);
            if (length >= buffer.Capacity)
            {
                buffer = new StringBuilder((int)length + 1);
                length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, flags);
                if (length == 0 || length >= buffer.Capacity)
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to resolve bounded final " + coordinate + " path: " + path);
            }
            return buffer.ToString();
        }

        public static int ProbeDeleteAccess(string path)
        {
            SafeFileHandle handle = CreateFileW(
                ToExtendedLocalPath(path),
                DELETE,
                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
                IntPtr.Zero);
            if (handle.IsInvalid)
            {
                int error = Marshal.GetLastWin32Error();
                handle.Dispose();
                return error;
            }
            handle.Dispose();
            return 0;
        }

        public static int DeleteExact(string path, bool directory)
        {
            string nativePath = ToExtendedLocalPath(path);
            bool ok = directory ? RemoveDirectoryW(nativePath) : DeleteFileW(nativePath);
            return ok ? 0 : Marshal.GetLastWin32Error();
        }

        // ---- remove-test-root.ps1 only. Cleanup and the root-link command never call these.
        private const uint GENERIC_READ = 0x80000000;
        private const uint GENERIC_WRITE = 0x40000000;
        private const int FILE_STANDARD_INFO_CLASS = 1;
        private const int FILE_DISPOSITION_INFO_CLASS = 4;
        private const int FILE_DISPOSITION_INFO_EX_CLASS = 21;
        private const uint FILE_DISPOSITION_FLAG_DELETE = 0x00000001;
        private const uint FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE = 0x00000010;
        private const uint FILE_ATTRIBUTE_READONLY = 0x00000001;
        public const int ObservedEntryChanged = 0x30000000;

        [DllImport("kernel32.dll", EntryPoint = "SetFileInformationByHandle", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetFileDispositionInformationExByHandle(
            SafeFileHandle file,
            int informationClass,
            ref FILE_DISPOSITION_INFO_EX information,
            uint bufferSize);

        [DllImport("kernel32.dll", EntryPoint = "GetFileInformationByHandleEx", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileStandardInformationByHandleEx(
            SafeFileHandle file,
            int informationClass,
            ref FILE_STANDARD_INFO information,
            uint bufferSize);

        [DllImport("kernel32.dll", EntryPoint = "SetFileInformationByHandle", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetFileDispositionInformationByHandle(
            SafeFileHandle file,
            int informationClass,
            ref FILE_DISPOSITION_INFO information,
            uint bufferSize);

        // The exclusive open: read, write and delete access with no sharing, on the entry itself
        // (a link is opened, never followed). It reads and writes nothing. It fails with a sharing
        // violation (32) while another process holds the entry open in any sharing mode, has it as
        // its working directory, or has it mapped as a loaded module. A ReadOnly entry cannot be
        // opened for write, so it is opened for read and delete only; that open still conflicts
        // with any open handle and working directory, but not with a loaded module.
        private static SafeFileHandle OpenExclusive(string path, bool readOnly, out int error)
        {
            SafeFileHandle handle = CreateFileW(
                ToExtendedLocalPath(path),
                readOnly ? GENERIC_READ | DELETE : GENERIC_READ | GENERIC_WRITE | DELETE,
                0,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
                IntPtr.Zero);
            if (handle.IsInvalid)
            {
                error = Marshal.GetLastWin32Error();
                handle.Dispose();
                return null;
            }
            error = 0;
            return handle;
        }

        // The exclusive open of a junction: attribute and delete access with no sharing, on the
        // junction itself, never followed. A junction is never read into: its checks (attributes,
        // tag, identity, final path, reparse data) need attribute access only and its deletion
        // needs DELETE, so a junction whose ACL denies listing, as Windows' and Edge's
        // compatibility junctions do, still opens. Sharing nothing, it conflicts with exactly the
        // handles the full open conflicts with: any handle with read, write, execute or delete
        // access, in any sharing mode. Handles with only attribute or control access conflict
        // with neither.
        private const uint SYNCHRONIZE = 0x00100000;
        private static SafeFileHandle OpenJunctionExclusive(string path, out int error)
        {
            SafeFileHandle handle = CreateFileW(
                ToExtendedLocalPath(path),
                FILE_READ_ATTRIBUTES | DELETE | SYNCHRONIZE,
                0,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
                IntPtr.Zero);
            if (handle.IsInvalid)
            {
                error = Marshal.GetLastWin32Error();
                handle.Dispose();
                return null;
            }
            error = 0;
            return handle;
        }

        private static EntryMetadata ReadMetadata(SafeFileHandle handle, string path)
        {
            FILE_BASIC_INFO basic = new FILE_BASIC_INFO();
            if (!GetFileBasicInformationByHandleEx(handle, FILE_BASIC_INFO_CLASS, ref basic, (uint)Marshal.SizeOf<FILE_BASIC_INFO>()))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read entry times and attributes: " + path);
            FILE_ATTRIBUTE_TAG_INFO tag = new FILE_ATTRIBUTE_TAG_INFO();
            if (!GetFileAttributeTagInformationByHandleEx(handle, FILE_ATTRIBUTE_TAG_INFO_CLASS, ref tag, (uint)Marshal.SizeOf<FILE_ATTRIBUTE_TAG_INFO>()))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read entry reparse tag: " + path);
            FILE_STANDARD_INFO standard = new FILE_STANDARD_INFO();
            if (!GetFileStandardInformationByHandleEx(handle, FILE_STANDARD_INFO_CLASS, ref standard, (uint)Marshal.SizeOf<FILE_STANDARD_INFO>()))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read entry size and link count: " + path);
            FILE_ID_INFO id = new FILE_ID_INFO { FileId = new FILE_ID_128 { Identifier = new byte[16] } };
            if (!GetFileInformationByHandleEx(handle, FILE_ID_INFO_CLASS, ref id, (uint)Marshal.SizeOf<FILE_ID_INFO>()))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read entry identity: " + path);
            uint attributes = basic.FileAttributes;
            bool reparse = (attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
            string kind = reparse ? "reparse" : (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0 ? "directory" : "file";
            return new EntryMetadata
            {
                Kind = kind,
                Attributes = attributes,
                Tag = reparse ? tag.ReparseTag : 0,
                Size = kind == "file" ? standard.EndOfFile : 0,
                WriteTime = basic.LastWriteTime,
                LinkCount = standard.NumberOfLinks,
                VolumeSerial = id.VolumeSerialNumber.ToString("X16"),
                FileId = Convert.ToHexString(id.FileId.Identifier),
                MountId = 0,
                MountRoot = false
            };
        }

        public static EntryMetadata GetEntryMetadata(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
                return ReadMetadata(handle, path);
        }

        // 0 when the exclusive open succeeds (the handle is closed at once), else its Win32 error.
        public static int ProbeExclusiveAccess(string path, bool readOnly)
        {
            int error;
            SafeFileHandle handle = OpenExclusive(path, readOnly, out error);
            if (handle != null) handle.Dispose();
            return error;
        }

        // The same for a junction, through its attribute-and-delete open.
        public static int ProbeJunctionExclusiveAccess(string path)
        {
            int error;
            SafeFileHandle handle = OpenJunctionExclusive(path, out error);
            if (handle != null) handle.Dispose();
            return error;
        }

        // Reads at most maxBytes + 1 bytes of an ordinary file through one no-follow handle whose
        // kind and identity are checked first. Throws on any other kind, a changed identity, or
        // an open failure.
        public static byte[] ReadControlFile(string path, int maxBytes, string expectedVolumeSerial, string expectedFileId, ulong expectedMountId)
        {
            SafeFileHandle handle = CreateFileW(
                ToExtendedLocalPath(path),
                GENERIC_READ,
                FILE_SHARE_READ,
                IntPtr.Zero,
                OPEN_EXISTING,
                FILE_FLAG_OPEN_REPARSE_POINT,
                IntPtr.Zero);
            if (handle.IsInvalid)
            {
                int error = Marshal.GetLastWin32Error();
                handle.Dispose();
                throw new Win32Exception(error, "Unable to open a control file without following it: " + path);
            }
            using (FileStream stream = new FileStream(handle, FileAccess.Read, 1, false))
            {
                EntryMetadata observed = ReadMetadata(handle, path);
                if (observed.Kind != "file")
                    throw new InvalidDataException("A control file is not an ordinary file: " + path);
                if (!string.Equals(observed.VolumeSerial, expectedVolumeSerial, StringComparison.Ordinal) ||
                    !string.Equals(observed.FileId, expectedFileId, StringComparison.Ordinal))
                    throw new InvalidDataException("A control file is not the entry the inventory observed: " + path);
                byte[] buffer = new byte[maxBytes + 1];
                int count = 0;
                while (count < buffer.Length)
                {
                    int read = stream.Read(buffer, count, buffer.Length - count);
                    if (read == 0) break;
                    count += read;
                }
                byte[] result = new byte[count];
                Array.Copy(buffer, result, count);
                return result;
            }
        }

        // The reparse buffer exactly as FSCTL_GET_REPARSE_POINT returns it on this handle: tag,
        // and for a junction its substitute and print names.
        private static byte[] ReadReparseRaw(SafeFileHandle handle, string path)
        {
            byte[] buffer = new byte[16 * 1024];
            uint returned;
            if (!DeviceIoControl(handle, FSCTL_GET_REPARSE_POINT, IntPtr.Zero, 0, buffer, (uint)buffer.Length, out returned, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Unable to read reparse metadata: " + path);
            byte[] result = new byte[returned];
            Array.Copy(buffer, result, (int)returned);
            return result;
        }

        public static byte[] GetReparseRaw(string path)
        {
            using (SafeFileHandle handle = OpenNoFollow(path))
                return ReadReparseRaw(handle, path);
        }

        // Deletes one inventoried entry through its own exclusive handle (for an entry inventoried
        // as a junction, the attribute-and-delete open; for any other, the full one). On that handle, before
        // marking it for deletion: the kind and reparse tag must be as inventoried, and for a
        // reparse point its reparse data byte for byte; the identity must match; the final
        // volume-GUID path must equal expectedPhysicalPath ordinally (no junction, move or swap
        // has redirected the name); the ReadOnly attribute must be as observed; and for a file the
        // size and last write time must match. A ReadOnly entry is marked with
        // FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE: its name goes without the attribute
        // ever being cleared, so other hard links to it keep it. The name goes when the handle
        // closes; no other handle can exist while it is held. Returns 0, ObservedEntryChanged, or
        // a Win32 error.
        public static int DeleteObservedExclusive(string path, string expectedVolumeSerial, string expectedFileId, string expectedPhysicalPath, bool readOnly, bool compareFileFields, long expectedSize, long expectedWriteTime, string expectedKind, uint expectedTag, byte[] expectedReparse)
        {
            int error;
            bool junction = string.Equals(expectedKind, "reparse", StringComparison.Ordinal) && expectedTag == IO_REPARSE_TAG_MOUNT_POINT;
            SafeFileHandle handle = junction ? OpenJunctionExclusive(path, out error) : OpenExclusive(path, readOnly, out error);
            if (handle == null) return error;
            using (handle)
            {
                EntryMetadata observed;
                string physical;
                byte[] reparse = null;
                try
                {
                    observed = ReadMetadata(handle, path);
                    physical = ReadFinalPhysicalPath(handle, path);
                    if (observed.Tag != 0) reparse = ReadReparseRaw(handle, path);
                }
                catch (Win32Exception failure) { return failure.NativeErrorCode; }
                catch (InvalidDataException) { return ObservedEntryChanged; }
                if (!string.Equals(observed.Kind, expectedKind, StringComparison.Ordinal) || observed.Tag != expectedTag)
                    return ObservedEntryChanged;
                if ((reparse == null) != (expectedReparse == null) ||
                    (reparse != null && !((ReadOnlySpan<byte>)reparse).SequenceEqual(expectedReparse)))
                    return ObservedEntryChanged;
                if (!string.Equals(observed.VolumeSerial, expectedVolumeSerial, StringComparison.Ordinal) ||
                    !string.Equals(observed.FileId, expectedFileId, StringComparison.Ordinal) ||
                    !string.Equals(physical, expectedPhysicalPath, StringComparison.Ordinal))
                    return ObservedEntryChanged;
                if (compareFileFields && (observed.Size != expectedSize || observed.WriteTime != expectedWriteTime))
                    return ObservedEntryChanged;
                if (((observed.Attributes & FILE_ATTRIBUTE_READONLY) != 0) != readOnly)
                    return ObservedEntryChanged;
                if (readOnly)
                {
                    FILE_DISPOSITION_INFO_EX dispositionEx = new FILE_DISPOSITION_INFO_EX { Flags = FILE_DISPOSITION_FLAG_DELETE | FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE };
                    if (!SetFileDispositionInformationExByHandle(handle, FILE_DISPOSITION_INFO_EX_CLASS, ref dispositionEx, (uint)Marshal.SizeOf<FILE_DISPOSITION_INFO_EX>()))
                        return Marshal.GetLastWin32Error();
                    return 0;
                }
                FILE_DISPOSITION_INFO disposition = new FILE_DISPOSITION_INFO { DeleteFile = 1 };
                if (!SetFileDispositionInformationByHandle(handle, FILE_DISPOSITION_INFO_CLASS, ref disposition, (uint)Marshal.SizeOf<FILE_DISPOSITION_INFO>()))
                    return Marshal.GetLastWin32Error();
                return 0;
            }
        }

        public static int MoveNoReplace(string source, string destination)
        {
            string nativeSource = ToExtendedLocalPath(source);
            string nativeDestination = ToExtendedLocalPath(destination);
            return MoveFileExW(nativeSource, nativeDestination, MOVEFILE_WRITE_THROUGH) ? 0 : Marshal.GetLastWin32Error();
        }

        public static int Replace(string source, string destination)
        {
            string nativeSource = ToExtendedLocalPath(source);
            string nativeDestination = ToExtendedLocalPath(destination);
            return MoveFileExW(nativeSource, nativeDestination, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) ? 0 : Marshal.GetLastWin32Error();
        }
    }
}
'@
  # Linux (x86-64, glibc). Every path component is opened with O_NOFOLLOW from "/", so
  # no call follows a symbolic link anywhere in a path, except the one explicitly
  # following open (OpenFollowing): the physical-path call, and set-pool-root.ps1's
  # resolution of Git to its final path. Results keep the Windows interface: synthesized
  # attribute bits, Win32-shaped absence codes 2/3, and every other errno offset by
  # LinuxErrorBase so it can never equal a Win32 code such as 5 or 32.
  $cleanupLinuxSource = @'
namespace Acf.WorktreeCleanup
{
    public sealed class LinuxExclusiveLock : IDisposable
    {
        private int descriptor;
        internal LinuxExclusiveLock(int fd) { descriptor = fd; }
        public void Dispose()
        {
            int fd = Interlocked.Exchange(ref descriptor, -1);
            if (fd >= 0) Native.CloseDescriptor(fd);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct LinuxPasswd
    {
        public IntPtr Name;
        public IntPtr Password;
        public uint Uid;
        public uint Gid;
        public IntPtr Gecos;
        public IntPtr Directory;
        public IntPtr Shell;
    }

    public sealed class LinuxMountRecord
    {
        public ulong MountId { get; set; }
        public bool MountRoot { get; set; }
        public string Root { get; set; }
        public string FilesystemType { get; set; }
    }

    internal struct LinuxStat
    {
        public uint Mask;
        public ulong Attributes;
        public ulong AttributesMask;
        public uint Uid;
        public int Mode;
        public ulong Inode;
        public long BirthSeconds;
        public uint BirthNanoseconds;
        public uint DeviceMajor;
        public uint DeviceMinor;
        public ulong MountId;
    }

    public static class Native
    {
        public const uint FILE_ATTRIBUTE_READONLY = 0x00000001;
        public const uint FILE_ATTRIBUTE_DIRECTORY = 0x00000010;
        public const uint FILE_ATTRIBUTE_REPARSE_POINT = 0x00000400;
        public const int LinuxErrorBase = 0x20000000;
        public const int LinuxEntryChanged = 0x30000000;
        public const uint LinuxSymlinkTag = 0xA000000C;

        private const int AT_FDCWD = -100;
        private const int AT_SYMLINK_NOFOLLOW = 0x100;
        private const int AT_REMOVEDIR = 0x200;
        private const int AT_EACCESS = 0x200;
        private const int AT_EMPTY_PATH = 0x1000;
        private const int O_RDONLY = 0x0;
        private const int O_RDWR = 0x2;
        private const int O_CREAT = 0x40;
        private const int O_DIRECTORY = 0x10000;
        private const int O_NOFOLLOW = 0x20000;
        private const int O_CLOEXEC = 0x80000;
        private const int O_PATH = 0x200000;
        private const uint STATX_TYPE = 0x1;
        private const uint STATX_MODE = 0x2;
        private const uint STATX_INO = 0x100;
        private const uint STATX_BASIC_STATS = 0x7FF;
        private const uint STATX_BTIME = 0x800;
        private const uint STATX_MNT_ID = 0x1000;
        private const ulong STATX_ATTR_IMMUTABLE = 0x10;
        private const ulong STATX_ATTR_APPEND = 0x20;
        private const ulong STATX_ATTR_MOUNT_ROOT = 0x2000;
        private const int S_IFMT = 0xF000;
        private const int S_IFDIR = 0x4000;
        private const int S_IFREG = 0x8000;
        private const int S_IFLNK = 0xA000;
        private const int S_ISVTX = 0x200;
        private const int X_OK = 1;
        private const int W_OK = 2;
        private const int LOCK_EX = 2;
        private const int LOCK_NB = 4;
        private const int EPERM = 1;
        private const int ENOENT = 2;
        private const int EINTR = 4;
        private const int EAGAIN = 11;
        private const int ENOTDIR = 20;
        private const int ERANGE = 34;
        private const int ELOOP = 40;
        private const ulong FS_IOC_GETFLAGS = 0x80086601;
        private const long FS_CASEFOLD_FL = 0x40000000;
        private static readonly UTF8Encoding StrictUtf8 = new UTF8Encoding(false, true);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int openat(int dirfd, [MarshalAs(UnmanagedType.LPUTF8Str)] string pathName, int flags, uint mode);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int close(int fd);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int statx(int dirfd, [MarshalAs(UnmanagedType.LPUTF8Str)] string pathName, int flags, uint mask, byte[] buffer);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern IntPtr readlinkat(int dirfd, [MarshalAs(UnmanagedType.LPUTF8Str)] string pathName, byte[] buffer, UIntPtr size);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int unlinkat(int dirfd, [MarshalAs(UnmanagedType.LPUTF8Str)] string pathName, int flags);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int faccessat(int dirfd, [MarshalAs(UnmanagedType.LPUTF8Str)] string pathName, int mode, int flags);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int ioctl(int fd, UIntPtr request, ref long argument);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int flock(int fd, int operation);

        [DllImport("libc.so.6")]
        private static extern uint geteuid();

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern int getpwuid_r(uint uid, IntPtr passwd, IntPtr buffer, UIntPtr size, out IntPtr result);

        [DllImport("libc.so.6", SetLastError = true)]
        private static extern IntPtr getdents64(int fd, byte[] buffer, UIntPtr size);

        private static void EnsurePlatform()
        {
            if (!RuntimeInformation.IsOSPlatform(OSPlatform.Linux))
                throw new PlatformNotSupportedException("The Linux cleanup native layer runs only on Linux.");
            if (RuntimeInformation.ProcessArchitecture != Architecture.X64)
                throw new PlatformNotSupportedException("The Linux cleanup native layer supports only x86-64; its open-flag constants are architecture-specific.");
        }

        private static int LastError() { return Marshal.GetLastWin32Error(); }

        private static int MapError(int errno, bool finalComponent)
        {
            if (errno == ENOENT) return finalComponent ? 2 : 3;
            if (errno == ENOTDIR && !finalComponent) return 3;
            return LinuxErrorBase + errno;
        }

        private static Win32Exception Fail(int errno, bool finalComponent, string what, string path)
        {
            return new Win32Exception(MapError(errno, finalComponent), what + ": " + path + " (Linux errno " + errno.ToString(CultureInfo.InvariantCulture) + ")");
        }

        internal static void CloseDescriptor(int fd) { close(fd); }

        private static string[] Components(string path)
        {
            EnsurePlatform();
            if (string.IsNullOrEmpty(path) || path[0] != '/' || path.IndexOf('\0') >= 0 || path.IndexOf('\\') >= 0)
                throw new ArgumentException("Native paths must be absolute Linux paths without NUL or backslash.", nameof(path));
            if (StrictUtf8.GetByteCount(path) >= 4096)
                throw new PathTooLongException("The validated Linux path exceeds PATH_MAX.");
            if (path == "/") return new string[0];
            string[] parts = path.Substring(1).Split('/');
            foreach (string part in parts)
            {
                if (part.Length == 0 || part == "." || part == "..")
                    throw new ArgumentException("Native paths must already be canonical Linux paths.", nameof(path));
            }
            return parts;
        }

        private static LinuxStat Parse(byte[] buffer)
        {
            LinuxStat value = new LinuxStat();
            value.Mask = BitConverter.ToUInt32(buffer, 0);
            value.Attributes = BitConverter.ToUInt64(buffer, 8);
            value.Uid = BitConverter.ToUInt32(buffer, 20);
            value.Mode = BitConverter.ToUInt16(buffer, 28);
            value.Inode = BitConverter.ToUInt64(buffer, 32);
            value.AttributesMask = BitConverter.ToUInt64(buffer, 56);
            value.BirthSeconds = BitConverter.ToInt64(buffer, 80);
            value.BirthNanoseconds = BitConverter.ToUInt32(buffer, 88);
            value.DeviceMajor = BitConverter.ToUInt32(buffer, 136);
            value.DeviceMinor = BitConverter.ToUInt32(buffer, 140);
            value.MountId = BitConverter.ToUInt64(buffer, 144);
            uint required = STATX_TYPE | STATX_MODE | STATX_INO | STATX_MNT_ID;
            if ((value.Mask & required) != required)
                throw new InvalidDataException("statx did not report type, mode, inode, and mount ID.");
            return value;
        }

        private static LinuxStat StatAt(int dirfd, string name, int flags, string path, bool finalComponent)
        {
            byte[] buffer = new byte[256];
            if (statx(dirfd, name, flags, STATX_BASIC_STATS | STATX_BTIME | STATX_MNT_ID, buffer) != 0)
                throw Fail(LastError(), finalComponent, "Unable to read no-follow Linux metadata", path);
            return Parse(buffer);
        }

        private static LinuxStat StatDescriptor(int fd, string path)
        {
            return StatAt(fd, "", AT_EMPTY_PATH | AT_SYMLINK_NOFOLLOW, path, true);
        }

        // Opens the directory holding the final component. Every ancestor is opened with
        // O_PATH|O_NOFOLLOW and must then prove to be a directory; a symbolic-link ancestor
        // is ELOOP (never absence), a non-directory ancestor is Win32-shaped 3.
        private static int OpenParentNoFollow(string path, out string name)
        {
            string[] parts = Components(path);
            if (parts.Length == 0)
                throw new ArgumentException("The filesystem root has no parent directory.", nameof(path));
            int fd = openat(AT_FDCWD, "/", O_PATH | O_DIRECTORY | O_CLOEXEC, 0);
            if (fd < 0) throw Fail(LastError(), false, "Unable to open the filesystem root", path);
            try
            {
                for (int index = 0; index < parts.Length - 1; index++)
                {
                    int next = openat(fd, parts[index], O_PATH | O_NOFOLLOW | O_CLOEXEC, 0);
                    if (next < 0) throw Fail(LastError(), false, "Unable to open an ancestor without following it", path);
                    close(fd);
                    fd = next;
                    int type = StatDescriptor(fd, path).Mode & S_IFMT;
                    if (type == S_IFLNK) throw Fail(ELOOP, false, "An ancestor is a symbolic link", path);
                    if (type != S_IFDIR) throw Fail(ENOTDIR, false, "An ancestor is not a directory", path);
                }
                name = parts[parts.Length - 1];
                int result = fd;
                fd = -1;
                return result;
            }
            finally
            {
                if (fd >= 0) close(fd);
            }
        }

        private static LinuxStat StatNoFollow(string path)
        {
            string[] parts = Components(path);
            if (parts.Length == 0) return StatAt(AT_FDCWD, "/", AT_SYMLINK_NOFOLLOW, path, true);
            string name;
            int parent = OpenParentNoFollow(path, out name);
            try { return StatAt(parent, name, AT_SYMLINK_NOFOLLOW, path, true); }
            finally { close(parent); }
        }

        private static int OpenFinal(string path, int flags)
        {
            string[] parts = Components(path);
            if (parts.Length == 0)
            {
                int root = openat(AT_FDCWD, "/", flags | O_CLOEXEC, 0);
                if (root < 0) throw Fail(LastError(), true, "Unable to open the filesystem root", path);
                return root;
            }
            string name;
            int parent = OpenParentNoFollow(path, out name);
            try
            {
                int fd = openat(parent, name, flags | O_NOFOLLOW | O_CLOEXEC, 0);
                if (fd < 0) throw Fail(LastError(), true, "Unable to open a path without following it", path);
                return fd;
            }
            finally { close(parent); }
        }

        private static uint Synthesize(LinuxStat value)
        {
            int type = value.Mode & S_IFMT;
            uint attributes = 0;
            if (type == S_IFDIR) attributes |= FILE_ATTRIBUTE_DIRECTORY;
            if (type == S_IFLNK) attributes |= FILE_ATTRIBUTE_REPARSE_POINT;
            if ((value.Attributes & (STATX_ATTR_IMMUTABLE | STATX_ATTR_APPEND)) != 0) attributes |= FILE_ATTRIBUTE_READONLY;
            return attributes;
        }

        public static uint GetAttributes(string path)
        {
            return Synthesize(StatNoFollow(path));
        }

        public static NoFollowTagInfo GetNoFollowAttributeTag(string path)
        {
            LinuxStat value = StatNoFollow(path);
            bool link = (value.Mode & S_IFMT) == S_IFLNK;
            return new NoFollowTagInfo
            {
                Attributes = Synthesize(value),
                Tag = link ? LinuxSymlinkTag : 0,
                NameSurrogate = link
            };
        }

        private static string FileIdOf(LinuxStat value)
        {
            long birthSeconds = (value.Mask & STATX_BTIME) != 0 ? value.BirthSeconds : 0;
            uint birthNanoseconds = (value.Mask & STATX_BTIME) != 0 ? value.BirthNanoseconds : 0;
            return value.Inode.ToString("X16", CultureInfo.InvariantCulture) +
                ((ulong)birthSeconds).ToString("X16", CultureInfo.InvariantCulture) +
                birthNanoseconds.ToString("X8", CultureInfo.InvariantCulture);
        }

        public static NativeIdentity GetIdentity(string path)
        {
            LinuxStat value = StatNoFollow(path);
            return new NativeIdentity
            {
                VolumeSerial = (((ulong)value.DeviceMajor << 32) | value.DeviceMinor).ToString("X16", CultureInfo.InvariantCulture),
                FileId = FileIdOf(value)
            };
        }

        // The exact child names of one directory, read from its no-follow descriptor with
        // getdents64. A name that is not strict UTF-8, or that holds a backslash, has no
        // lossless spelling in this program's paths, so it refuses instead of being decoded
        // into a name another entry may also have.
        public static string[] ListDirectory(string path)
        {
            int fd = OpenFinal(path, O_RDONLY | O_DIRECTORY);
            try
            {
                List<string> names = new List<string>();
                HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
                byte[] buffer = new byte[65536];
                while (true)
                {
                    long count = (long)getdents64(fd, buffer, (UIntPtr)buffer.Length);
                    if (count < 0)
                    {
                        int error = LastError();
                        if (error == EINTR) continue;
                        throw Fail(error, true, "Unable to read directory entries", path);
                    }
                    if (count == 0) break;
                    int offset = 0;
                    while (offset < count)
                    {
                        int length = BitConverter.ToUInt16(buffer, offset + 16);
                        if (length < 20 || offset + length > count)
                            throw new InvalidDataException("A directory entry record is malformed: " + path);
                        int nameStart = offset + 19;
                        int nameEnd = Array.IndexOf<byte>(buffer, 0, nameStart, offset + length - nameStart);
                        if (nameEnd < 0) throw new InvalidDataException("A directory entry name is unterminated: " + path);
                        int nameLength = nameEnd - nameStart;
                        offset += length;
                        if (nameLength == 1 && buffer[nameStart] == (byte)'.') continue;
                        if (nameLength == 2 && buffer[nameStart] == (byte)'.' && buffer[nameStart + 1] == (byte)'.') continue;
                        string name;
                        try { name = StrictUtf8.GetString(buffer, nameStart, nameLength); }
                        catch (DecoderFallbackException)
                        {
                            throw new RefusalException("unrepresentable_entry_name", "An entry name in " + path + " is not valid UTF-8, so this program cannot name it exactly; rename or remove it before cleanup.");
                        }
                        if (nameLength == 0 || name.IndexOf('\\') >= 0)
                            throw new RefusalException("unrepresentable_entry_name", "An entry name in " + path + " contains a backslash, which this program does not accept on Linux; rename or remove it before cleanup.");
                        if (!seen.Add(name))
                            throw new RefusalException("unrepresentable_entry_name", "A directory listing returned one name twice: " + path);
                        names.Add(path == "/" ? "/" + name : path + "/" + name);
                    }
                }
                return names.ToArray();
            }
            finally { close(fd); }
        }

        public static LinuxMountInfo GetMountInfo(string path)
        {
            LinuxStat value = StatNoFollow(path);
            return new LinuxMountInfo
            {
                MountId = value.MountId,
                MountRoot = (value.AttributesMask & STATX_ATTR_MOUNT_ROOT) != 0 && (value.Attributes & STATX_ATTR_MOUNT_ROOT) != 0
            };
        }

        // The mount holding a path, observed without following it: the mount ID, whether the
        // path is that mount's root, the mount's root within its filesystem ("/" for a whole
        // filesystem; a bind mount of a subdirectory shows that subdirectory) and the
        // filesystem type, from /proc/self/mountinfo.
        public static LinuxMountRecord GetMountRecord(string path)
        {
            LinuxStat value = StatNoFollow(path);
            if ((value.AttributesMask & STATX_ATTR_MOUNT_ROOT) == 0)
                throw new InvalidDataException("The kernel does not report the mount-root attribute: " + path);
            bool mountRoot = (value.Attributes & STATX_ATTR_MOUNT_ROOT) != 0;
            foreach (string line in File.ReadAllLines("/proc/self/mountinfo"))
            {
                string[] fields = line.Split(' ');
                ulong id;
                if (fields.Length < 7 || !ulong.TryParse(fields[0], NumberStyles.None, CultureInfo.InvariantCulture, out id) || id != value.MountId) continue;
                int separator = Array.IndexOf(fields, "-", 6);
                if (separator < 0 || separator + 1 >= fields.Length)
                    throw new InvalidDataException("A mountinfo record has no filesystem type: " + path);
                return new LinuxMountRecord
                {
                    MountId = value.MountId,
                    MountRoot = mountRoot,
                    Root = UnescapeMountField(fields[3]),
                    FilesystemType = UnescapeMountField(fields[separator + 1])
                };
            }
            throw new InvalidDataException("The path's mount was not found in /proc/self/mountinfo: " + path);
        }

        public static ReparseData GetReparseData(string path)
        {
            string name;
            int parent = OpenParentNoFollow(path, out name);
            try
            {
                byte[] buffer = new byte[4097];
                long length = (long)readlinkat(parent, name, buffer, (UIntPtr)buffer.Length);
                if (length < 0) throw Fail(LastError(), true, "Unable to read symbolic-link metadata", path);
                if (length == 0 || length >= buffer.Length) throw new InvalidDataException("Invalid or truncated symbolic-link metadata: " + path);
                string target;
                try { target = StrictUtf8.GetString(buffer, 0, (int)length); }
                catch (DecoderFallbackException) { throw new InvalidDataException("Symbolic-link metadata is not valid UTF-8: " + path); }
                return new ReparseData { Tag = LinuxSymlinkTag, Kind = "symbolic_link", Target = target, Relative = target[0] != '/' };
            }
            finally { close(parent); }
        }

        // True unless the directory carries the ext4/f2fs/tmpfs casefold flag. Where the flag
        // cannot be read (for example drvfs, 9p, vfat), case semantics are unknown and this throws.
        public static bool IsCaseSensitiveDirectory(string path)
        {
            int fd = OpenFinal(path, O_RDONLY | O_DIRECTORY);
            try
            {
                long flags = 0;
                if (ioctl(fd, (UIntPtr)FS_IOC_GETFLAGS, ref flags) != 0)
                    throw Fail(LastError(), true, "Unable to read directory case-folding flags", path);
                return (flags & FS_CASEFOLD_FL) == 0;
            }
            finally { close(fd); }
        }

        private static string DescriptorPath(int fd, string path)
        {
            byte[] buffer = new byte[4097];
            string link = "/proc/self/fd/" + fd.ToString(CultureInfo.InvariantCulture);
            long length = (long)readlinkat(AT_FDCWD, link, buffer, (UIntPtr)buffer.Length);
            if (length < 0) throw Fail(LastError(), true, "Unable to read the descriptor's namespace path", path);
            if (length == 0 || length >= buffer.Length) throw new InvalidDataException("Invalid or truncated descriptor path: " + path);
            string value = StrictUtf8.GetString(buffer, 0, (int)length);
            if (value[0] != '/') throw new InvalidDataException("A descriptor did not resolve to an absolute namespace path: " + path);
            return value;
        }

        private static string UnescapeMountField(string value)
        {
            StringBuilder builder = new StringBuilder(value.Length);
            for (int index = 0; index < value.Length; index++)
            {
                if (value[index] == '\\' && IsOctal(value, index + 1))
                {
                    builder.Append((char)Convert.ToInt32(value.Substring(index + 1, 3), 8));
                    index += 3;
                }
                else builder.Append(value[index]);
            }
            return builder.ToString();
        }

        private static bool IsOctal(string value, int start)
        {
            if (start + 3 > value.Length) return false;
            for (int index = start; index < start + 3; index++)
                if (value[index] < '0' || value[index] > '7') return false;
            return true;
        }

        // A filesystem-absolute coordinate: "@<major>:<minor>" plus the path within that
        // filesystem, from /proc/self/mountinfo. Bind-mount aliases of one directory share it.
        private static string Physical(int fd, string path)
        {
            string namespacePath = DescriptorPath(fd, path);
            ulong mountId = StatDescriptor(fd, path).MountId;
            string[] lines = File.ReadAllLines("/proc/self/mountinfo");
            foreach (string line in lines)
            {
                string[] fields = line.Split(' ');
                if (fields.Length < 5) continue;
                ulong id;
                if (!ulong.TryParse(fields[0], NumberStyles.None, CultureInfo.InvariantCulture, out id) || id != mountId) continue;
                string device = fields[2];
                string root = UnescapeMountField(fields[3]);
                string mountPoint = UnescapeMountField(fields[4]);
                string within;
                if (mountPoint == "/") within = namespacePath == "/" ? "" : namespacePath;
                else if (namespacePath == mountPoint) within = "";
                else if (namespacePath.StartsWith(mountPoint + "/", StringComparison.Ordinal)) within = namespacePath.Substring(mountPoint.Length);
                else throw new InvalidDataException("A descriptor path lies outside its own mount point: " + path);
                string filesystemPath = root == "/" ? (within.Length == 0 ? "/" : within) : root + within;
                return "@" + device + filesystemPath;
            }
            throw new InvalidDataException("The descriptor's mount was not found in /proc/self/mountinfo: " + path);
        }

        public static string GetFinalPhysicalPath(string path)
        {
            int fd = OpenFinal(path, O_PATH);
            try { return Physical(fd, path); }
            finally { close(fd); }
        }

        // The one open that follows symbolic links, for the two accessors below.
        private static int OpenFollowing(string path)
        {
            Components(path);
            int fd = openat(AT_FDCWD, path, O_PATH | O_CLOEXEC, 0);
            if (fd < 0) throw Fail(LastError(), true, "Unable to open a path while resolving its target", path);
            return fd;
        }

        public static string GetFinalPhysicalPathFollowingReparse(string path)
        {
            int fd = OpenFollowing(path);
            try { return Physical(fd, path); }
            finally { close(fd); }
        }

        // set-pool-root.ps1 only: the namespace path of what a path names once every symbolic
        // link on it is followed. The programs never call it.
        public static string GetFinalPathFollowingLinks(string path)
        {
            int fd = OpenFollowing(path);
            try { return DescriptorPath(fd, path); }
            finally { close(fd); }
        }

        // The no-follow namespace coordinate of the object itself; for a symbolic link this is
        // the link's own path, never its target.
        public static string GetFinalDosPath(string path)
        {
            int fd = OpenFinal(path, O_PATH);
            try { return DescriptorPath(fd, path); }
            finally { close(fd); }
        }

        // Pre-mutation unlink-permission probe: write and search on the parent, no immutable or
        // append-only flag on the parent or the entry, and the sticky-directory owner rule.
        public static int ProbeDeleteAccess(string path)
        {
            string name;
            int parent;
            try { parent = OpenParentNoFollow(path, out name); }
            catch (Win32Exception error) { return error.NativeErrorCode; }
            try
            {
                if (faccessat(parent, ".", W_OK | X_OK, AT_EACCESS) != 0) return MapError(LastError(), false);
                LinuxStat directory = StatDescriptor(parent, path);
                if ((directory.Attributes & (STATX_ATTR_IMMUTABLE | STATX_ATTR_APPEND)) != 0) return LinuxErrorBase + EPERM;
                LinuxStat entry = StatAt(parent, name, AT_SYMLINK_NOFOLLOW, path, true);
                if ((entry.Attributes & (STATX_ATTR_IMMUTABLE | STATX_ATTR_APPEND)) != 0) return LinuxErrorBase + EPERM;
                if ((directory.Mode & S_ISVTX) != 0)
                {
                    uint user = geteuid();
                    if (user != 0 && user != entry.Uid && user != directory.Uid) return LinuxErrorBase + EPERM;
                }
                return 0;
            }
            catch (Win32Exception error) { return error.NativeErrorCode; }
            finally { close(parent); }
        }

        public static int DeleteExact(string path, bool directory)
        {
            string name;
            int parent;
            try { parent = OpenParentNoFollow(path, out name); }
            catch (Win32Exception error) { return error.NativeErrorCode; }
            try { return unlinkat(parent, name, directory ? AT_REMOVEDIR : 0) == 0 ? 0 : MapError(LastError(), true); }
            finally { close(parent); }
        }

        // Root-link unlink. Through the same no-follow parent descriptor that unlinkat then uses,
        // the name must still be the observed symbolic link (inode and birth time) on the
        // observed mount, and the parent must be on that mount; otherwise LinuxEntryChanged and
        // nothing is unlinked. The name can still change between this check and unlinkat.
        public static int UnlinkObservedSymlink(string path, string expectedFileId, ulong expectedMountId)
        {
            string name;
            int parent;
            try { parent = OpenParentNoFollow(path, out name); }
            catch (Win32Exception error) { return error.NativeErrorCode; }
            try
            {
                LinuxStat directory = StatDescriptor(parent, path);
                LinuxStat entry = StatAt(parent, name, AT_SYMLINK_NOFOLLOW, path, true);
                if ((entry.Mode & S_IFMT) != S_IFLNK || directory.MountId != expectedMountId ||
                    entry.MountId != expectedMountId || !string.Equals(FileIdOf(entry), expectedFileId, StringComparison.Ordinal))
                    return LinuxEntryChanged;
                return unlinkat(parent, name, 0) == 0 ? 0 : MapError(LastError(), true);
            }
            catch (Win32Exception error) { return error.NativeErrorCode; }
            finally { close(parent); }
        }

        public static int MoveNoReplace(string source, string destination)
        {
            throw new PlatformNotSupportedException("The cleanup queue is Windows-only.");
        }

        public static int Replace(string source, string destination)
        {
            throw new PlatformNotSupportedException("The cleanup queue is Windows-only.");
        }

        // Cross-process exclusion through flock(2) on a no-follow regular file. The .NET
        // share-mode lock is not used: DOTNET_SYSTEM_IO_DISABLEFILELOCKING silently disables it.
        // Returns null when another process holds the lock.
        public static LinuxExclusiveLock OpenExclusiveLock(string path)
        {
            string name;
            int parent = OpenParentNoFollow(path, out name);
            int fd;
            try
            {
                byte[] existing = new byte[256];
                if (statx(parent, name, AT_SYMLINK_NOFOLLOW, STATX_BASIC_STATS | STATX_MNT_ID, existing) == 0)
                {
                    if ((Parse(existing).Mode & S_IFMT) != S_IFREG) throw new InvalidDataException("The cleanup lock is not a regular file: " + path);
                }
                else if (LastError() != ENOENT) throw Fail(LastError(), true, "Unable to inspect the cleanup lock", path);
                fd = openat(parent, name, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0x180);
                if (fd < 0) throw Fail(LastError(), true, "Unable to open the cleanup lock without following it", path);
            }
            finally { close(parent); }
            try
            {
                if ((StatDescriptor(fd, path).Mode & S_IFMT) != S_IFREG) throw new InvalidDataException("The cleanup lock is not a regular file: " + path);
                while (true)
                {
                    if (flock(fd, LOCK_EX | LOCK_NB) == 0)
                    {
                        LinuxExclusiveLock acquired = new LinuxExclusiveLock(fd);
                        fd = -1;
                        return acquired;
                    }
                    int error = LastError();
                    if (error == EINTR) continue;
                    if (error == EAGAIN) return null;
                    throw Fail(error, true, "Unable to take the cleanup lock", path);
                }
            }
            finally { if (fd >= 0) close(fd); }
        }

        // The effective user's home from the passwd database, never from HOME; null when absent.
        public static string GetEffectiveUserHome()
        {
            EnsurePlatform();
            return GetUserHome(geteuid());
        }

        // getpwuid_r stores pw_dir inside the caller's buffer, so the struct and buffer are
        // unmanaged allocations that stay valid until pw_dir has been copied out. The entry
        // must be this UID's, and pw_dir must end with a NUL inside the buffer.
        public static string GetUserHome(uint user)
        {
            EnsurePlatform();
            int structSize = Marshal.SizeOf<LinuxPasswd>();
            for (int size = 16384; size <= 1048576; size *= 4)
            {
                IntPtr entry = Marshal.AllocHGlobal(structSize);
                IntPtr buffer = Marshal.AllocHGlobal(size);
                try
                {
                    IntPtr result;
                    int code = getpwuid_r(user, entry, buffer, (UIntPtr)size, out result);
                    if (code == ERANGE) continue;
                    if (code != 0 || result != entry) return null;
                    LinuxPasswd value = Marshal.PtrToStructure<LinuxPasswd>(entry);
                    if (value.Uid != user) return null;
                    long start = value.Directory.ToInt64() - buffer.ToInt64();
                    if (value.Directory == IntPtr.Zero || start < 0 || start >= size) return null;
                    int length = 0;
                    while (start + length < size && Marshal.ReadByte(value.Directory, length) != 0) length++;
                    if (start + length >= size) return null;
                    byte[] bytes = new byte[length];
                    Marshal.Copy(value.Directory, bytes, 0, length);
                    return ValidateHomeBytes(bytes);
                }
                finally
                {
                    Marshal.FreeHGlobal(buffer);
                    Marshal.FreeHGlobal(entry);
                }
            }
            return null;
        }

        // A usable home is absolute, canonical, strict UTF-8, and holds no backslash; else null.
        public static string ValidateHomeBytes(byte[] bytes)
        {
            if (bytes == null || bytes.Length == 0 || bytes[0] != (byte)'/') return null;
            string home;
            try { home = StrictUtf8.GetString(bytes); }
            catch (DecoderFallbackException) { return null; }
            if (home.IndexOf('\0') >= 0 || home.IndexOf('\\') >= 0) return null;
            string trimmed = home.Length > 1 ? home.TrimEnd('/') : home;
            if (trimmed == "/") return home;
            foreach (string part in trimmed.Substring(1).Split('/'))
                if (part.Length == 0 || part == "." || part == "..") return null;
            return home;
        }
    }
}
'@
  Add-Type -TypeDefinition ($cleanupCommonSource + "`n" + $(if ($script:CleanupIsWindows) { $cleanupWindowsSource } else { $cleanupLinuxSource }))
}

if (-not $script:CleanupIsWindows) {
  # The effective user's passwd home locates the Linux pool-root file; no environment
  # variable does. A missing passwd home refuses at layout time.
  $script:CleanupLinuxHome = $null
  if ($script:CleanupIsLinux) {
    try { $script:CleanupLinuxHome = [Acf.WorktreeCleanup.Native]::GetEffectiveUserHome() } catch { $script:CleanupLinuxHome = $null }
  }
}

function Throw-CleanupRefusal {
  param(
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Message
  )

  throw [Acf.WorktreeCleanup.RefusalException]::new($ReasonCode, $Message)
}

function Throw-QueueFormat {
  param(
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Message
  )

  throw [Acf.WorktreeCleanup.QueueFormatException]::new($ReasonCode, $Message)
}

function Get-CleanupTimestamp {
  return [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(-6)).ToString(
    "yyyy-MM-ddTHH:mm:ss.fffzzz",
    [Globalization.CultureInfo]::InvariantCulture
  )
}

function Limit-CleanupMessage {
  param([AllowNull()] [string] $Message)

  if ([string]::IsNullOrWhiteSpace($Message)) {
    return "No additional detail."
  }

  $single = [Text.RegularExpressions.Regex]::Replace($Message, "[\r\n\t]+", " ")
  $single = [Text.RegularExpressions.Regex]::Replace(
    $single,
    "[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF]",
    "?"
  ).Trim()
  if ($single.Length -le 512) {
    return $single
  }
  return $single.Substring(0, 509) + "..."
}

function Stop-CleanupProgress {
  $state = $script:CleanupProgressState
  $script:CleanupProgressState = $null
  if ($null -eq $state) { return }
  try {
    $state.Stopwatch.Stop()
  } catch {
    # Progress teardown is non-authoritative and cannot affect cleanup.
  }
}

function Write-CleanupProgress {
  param(
    [ValidateSet("planning", "probe", "delete", "revalidate", "git-remove")]
    [string] $Phase,
    [Nullable[long]] $Checkpoint,
    [Nullable[long]] $CheckpointTotal,
    [switch] $Force
  )

  $state = $script:CleanupProgressState
  if ($null -eq $state -or $state.Failed) { return }
  try {
    if ($PSBoundParameters.ContainsKey("Phase")) {
      $state.Phase = $Phase
    }

    $elapsed = [long] [Math]::Floor([double] (& $state.Clock))
    if ($elapsed -lt 0) { $elapsed = 0 }
    if ($elapsed -lt $state.LastObservedSeconds) {
      $elapsed = $state.LastObservedSeconds
    }
    $state.LastObservedSeconds = $elapsed

    if (-not $Force -and $null -ne $state.LastEmissionSeconds -and
        ($elapsed - $state.LastEmissionSeconds) -lt 60) {
      return
    }
    if ([string]::IsNullOrEmpty([string] $state.Phase)) {
      throw "Cleanup progress has no active phase."
    }

    $hasCheckpoint = $PSBoundParameters.ContainsKey("Checkpoint")
    $hasCheckpointTotal = $PSBoundParameters.ContainsKey("CheckpointTotal")
    if ($hasCheckpoint -ne $hasCheckpointTotal) {
      throw "Cleanup progress checkpoints require both current and total values."
    }

    $elapsedText = $elapsed.ToString([Globalization.CultureInfo]::InvariantCulture)
    $line = "cleanup-progress non-authoritative phase={0} elapsed={1}s" -f @($state.Phase, $elapsedText)
    if ($hasCheckpoint) {
      $current = [long] $Checkpoint
      $total = [long] $CheckpointTotal
      if ($current -lt 0 -or $total -lt 1 -or $current -gt $total) {
        throw "Cleanup progress received an invalid numeric checkpoint."
      }
      $line += " checkpoint={0}/{1}" -f @(
        $current.ToString([Globalization.CultureInfo]::InvariantCulture),
        $total.ToString([Globalization.CultureInfo]::InvariantCulture)
      )
    }

    [void] (& $state.Writer $line)
    $state.LastEmissionSeconds = $elapsed
  } catch {
    $state.Failed = $true
  }
}

function Start-CleanupProgress {
  param(
    [AllowNull()] [scriptblock] $Clock,
    [Parameter(Mandatory)] [scriptblock] $Writer
  )

  Stop-CleanupProgress
  try {
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $clockSource = if ($null -eq $Clock) {
      { $stopwatch.Elapsed.TotalSeconds }.GetNewClosure()
    } else {
      $Clock
    }
    $script:CleanupProgressState = [pscustomobject]@{
      Stopwatch = $stopwatch
      Clock = $clockSource
      Writer = $Writer
      Phase = "planning"
      LastObservedSeconds = [long] 0
      LastEmissionSeconds = $null
      Failed = $false
    }
    Write-CleanupProgress -Phase "planning" -Force
  } catch {
    Stop-CleanupProgress
  }
}

function New-CleanupResult {
  param(
    [Parameter(Mandatory)] [ValidateSet("removed", "queued", "refused", "review", "busy", "drain_complete", "error")] [string] $Outcome,
    [AllowNull()] [string] $Worktree,
    [AllowNull()] [string] $RequestId,
    [Parameter(Mandatory)] [string] $Message,
    [Parameter(Mandatory)] [ValidateSet(0, 10, 20, 30, 40)] [int] $ExitCode,
    [AllowNull()] [hashtable] $Counts
  )

  return [pscustomobject]@{
    PSTypeName = "Acf.WorktreeCleanup.Result"
    Outcome = $Outcome
    WorktreePath = if ([string]::IsNullOrEmpty($Worktree)) { $null } else { $Worktree }
    RequestId = if ([string]::IsNullOrEmpty($RequestId)) { $null } else { $RequestId }
    Message = Limit-CleanupMessage $Message
    ExitCode = $ExitCode
    Counts = $Counts
  }
}

function Write-CleanupResult {
  param([Parameter(Mandatory)] [psobject] $Result)

  $stream = [IO.MemoryStream]::new()
  try {
    $options = [Text.Json.JsonWriterOptions]::new()
    $options.Indented = $false
    $writer = [Text.Json.Utf8JsonWriter]::new($stream, $options)
    try {
      $writer.WriteStartObject()
      $writer.WriteString("outcome", [string] $Result.Outcome)
      if ($null -eq $Result.WorktreePath) { $writer.WriteNull("worktree_path") } else { $writer.WriteString("worktree_path", [string] $Result.WorktreePath) }
      if ($null -eq $Result.RequestId) { $writer.WriteNull("request_id") } else { $writer.WriteString("request_id", [string] $Result.RequestId) }
      $writer.WriteString("message", [string] $Result.Message)
      if ($null -ne $Result.Counts) {
        $writer.WriteNumber("completed", [int] $Result.Counts.completed)
        $writer.WriteNumber("pending", [int] $Result.Counts.pending)
        $writer.WriteNumber("review", [int] $Result.Counts.review)
        $writer.WriteNumber("error", [int] $Result.Counts.error)
      }
      $writer.WriteEndObject()
      $writer.Flush()
    } finally {
      $writer.Dispose()
    }
    [Console]::Out.WriteLine($script:CleanupUtf8.GetString($stream.ToArray()))
    [Console]::Out.Flush()
    $summary = "cleanup-worktree: {0}: {1}" -f @($Result.Outcome, $Result.Message)
    [Console]::Error.WriteLine($summary)
    [Console]::Error.Flush()
  } finally {
    $stream.Dispose()
  }
}

function Get-CanonicalCleanupPath {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [switch] $RequireAbsolute
  )

  if ([string]::IsNullOrWhiteSpace($Path) -or $Path.IndexOf([char]0) -ge 0) {
    Throw-CleanupRefusal "invalid_path" "A path was empty or contained a NUL character."
  }

  if (-not $script:CleanupIsWindows) {
    if ($Path.IndexOf("\") -ge 0) {
      Throw-CleanupRefusal "unsupported_path_form" "Linux paths containing a backslash are not accepted."
    }
    if ($RequireAbsolute -and -not $Path.StartsWith("/", [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "path_not_absolute" "The worktree path must be fully qualified."
    }
    $linuxFull = [IO.Path]::GetFullPath($Path)
    if (-not $linuxFull.StartsWith("/", [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "unsupported_path_form" "Only absolute Linux paths are accepted."
    }
    if ($linuxFull.Length -gt 4096) {
      Throw-CleanupRefusal "path_too_long" "A normalized path exceeds the bounded path length."
    }
    if ($linuxFull.Length -gt 1) {
      $linuxFull = $linuxFull.TrimEnd("/")
    }
    return $linuxFull
  }

  $candidate = $Path.Replace("/", "\")
  if ($candidate.StartsWith("\\", [StringComparison]::Ordinal) -or
      $candidate.StartsWith("\\?\", [StringComparison]::Ordinal) -or
      $candidate.StartsWith("\\.\", [StringComparison]::Ordinal) -or
      $candidate.StartsWith("\??\", [StringComparison]::Ordinal)) {
    Throw-CleanupRefusal "unsupported_path_form" "UNC and device paths are not accepted."
  }
  if ($RequireAbsolute -and -not [IO.Path]::IsPathFullyQualified($candidate)) {
    Throw-CleanupRefusal "path_not_absolute" "The worktree path must be fully qualified."
  }

  $full = [IO.Path]::GetFullPath($candidate)
  if ($full -notmatch "^[A-Za-z]:\\") {
    Throw-CleanupRefusal "unsupported_path_form" "Only local drive-qualified paths are accepted."
  }
  if ($full.Length -gt 4096) {
    Throw-CleanupRefusal "path_too_long" "A normalized path exceeds the bounded path length."
  }

  if ($full.Length -gt 3) {
    $full = $full.TrimEnd([char[]]@("\", "/"))
  }
  return $full
}

function Test-CleanupPathWithin {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Ancestor,
    [switch] $AllowEqual
  )

  $pathValue = Get-CanonicalCleanupPath $Path -RequireAbsolute
  $ancestorValue = Get-CanonicalCleanupPath $Ancestor -RequireAbsolute
  if ([string]::Equals($pathValue, $ancestorValue, $script:CleanupComparison)) {
    return [bool] $AllowEqual
  }
  return $pathValue.StartsWith($ancestorValue.TrimEnd($script:CleanupSeparator) + $script:CleanupSeparator, $script:CleanupComparison)
}

function Test-CleanupPathsOverlap {
  param(
    [Parameter(Mandatory)] [string] $Left,
    [Parameter(Mandatory)] [string] $Right
  )

  return (Test-CleanupPathWithin $Left $Right -AllowEqual) -or (Test-CleanupPathWithin $Right $Left -AllowEqual)
}

function Test-CleanupPathExists {
  param([Parameter(Mandatory)] [string] $Path)

  try {
    [void] [Acf.WorktreeCleanup.Native]::GetAttributes($Path)
    return $true
  } catch [ComponentModel.Win32Exception] {
    if ($_.Exception.NativeErrorCode -in @(2, 3)) {
      return $false
    }
    if (-not $script:CleanupIsWindows -and $_.Exception.NativeErrorCode -eq ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 40)) {
      # The Linux no-follow walk met a symbolic-link ancestor: that is a reparse ancestor, never absence.
      Throw-CleanupRefusal "reparse_ancestor" "A path is reached through a symbolic-link ancestor: $Path"
    }
    throw
  }
}

function Get-CleanupNativeErrorCode {
  param([Parameter(Mandatory)] [Exception] $Exception)

  $cursor = $Exception
  while ($null -ne $cursor) {
    if ($cursor -is [ComponentModel.Win32Exception]) {
      return [int] $cursor.NativeErrorCode
    }
    $cursor = $cursor.InnerException
  }
  return $null
}

function Get-CleanupDeleteBlockClass {
  param([Parameter(Mandatory)] [int] $ErrorCode)

  # Retry authority exists only for Win32 sharing/access blocks. Linux unlink succeeds on
  # open files, so on Linux no native code is a block: every failure ends in review.
  if (-not $script:CleanupIsWindows) { return $null }
  if ($ErrorCode -eq 32) { return "sharing_violation" }
  if ($ErrorCode -eq 5) { return "access_denied" }
  return $null
}

function Format-CleanupNativeCode {
  param([Parameter(Mandatory)] [int] $Code)

  if ($script:CleanupIsWindows) { return "Win32 $Code" }
  if ($Code -ge [Acf.WorktreeCleanup.Native]::LinuxErrorBase) {
    return "Linux errno $($Code - [Acf.WorktreeCleanup.Native]::LinuxErrorBase)"
  }
  return "Linux absence code $Code"
}

function Get-CleanupAttributes {
  param([Parameter(Mandatory)] [string] $Path)
  return [uint32] [Acf.WorktreeCleanup.Native]::GetAttributes($Path)
}

function Get-CleanupIdentity {
  param([Parameter(Mandatory)] [string] $Path)

  return [Acf.WorktreeCleanup.Native]::GetIdentity($Path)
}

function Test-CleanupIdentityEqual {
  param(
    [Parameter(Mandatory)] [psobject] $Left,
    [Parameter(Mandatory)] [psobject] $Right
  )

  return [string]::Equals([string] $Left.VolumeSerial, [string] $Right.VolumeSerial, [StringComparison]::Ordinal) -and
    [string]::Equals([string] $Left.FileId, [string] $Right.FileId, [StringComparison]::Ordinal)
}

function Get-CleanupPhysicalPath {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [switch] $FollowReparse
  )

  try {
    $value = if ($FollowReparse) {
      [string] [Acf.WorktreeCleanup.Native]::GetFinalPhysicalPathFollowingReparse($Path)
    } else {
      [string] [Acf.WorktreeCleanup.Native]::GetFinalPhysicalPath($Path)
    }
  } catch {
    Throw-CleanupRefusal "physical_path_unavailable" ("A protected path could not be resolved physically: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  if (-not $script:CleanupIsWindows) {
    if ($value -notmatch "^@\d+:\d+/") {
      Throw-CleanupRefusal "physical_path_invalid" "A protected path did not resolve to a device-qualified filesystem coordinate."
    }
    return $value.TrimEnd("/")
  }
  if (-not $value.StartsWith("\\?\Volume{", [StringComparison]::OrdinalIgnoreCase)) {
    Throw-CleanupRefusal "physical_path_invalid" "A protected path did not resolve to volume-GUID form."
  }
  return $value.Replace("/", "\").TrimEnd("\")
}

function Get-CleanupDosPath {
  param([Parameter(Mandatory)] [string] $Path)

  try {
    $value = [string] [Acf.WorktreeCleanup.Native]::GetFinalDosPath($Path)
  } catch {
    Throw-CleanupRefusal "dos_coordinate_unavailable" ("A submitted path could not be resolved to its no-follow DOS coordinate: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  return Get-CanonicalCleanupPath $value -RequireAbsolute
}

function Test-CleanupDosCoordinateEqual {
  param(
    [Parameter(Mandatory)] [string] $Submitted,
    [Parameter(Mandatory)] [string] $Observed
  )

  $submittedValue = Get-CanonicalCleanupPath $Submitted -RequireAbsolute
  $observedValue = Get-CanonicalCleanupPath $Observed -RequireAbsolute
  return [string]::Equals($submittedValue, $observedValue, $script:CleanupComparison)
}

function Test-CleanupRootCoordinateConflict {
  param(
    [Parameter(Mandatory)] [string] $LeftPhysical,
    [Parameter(Mandatory)] [psobject] $LeftIdentity,
    [Parameter(Mandatory)] [string] $RightPhysical,
    [Parameter(Mandatory)] [psobject] $RightIdentity
  )

  return (Test-CleanupPhysicalOverlap $LeftPhysical $RightPhysical) -or
    (Test-CleanupIdentityEqual $LeftIdentity $RightIdentity)
}

function Test-CleanupPhysicalWithin {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $Ancestor,
    [switch] $AllowEqual
  )

  $pathValue = $Path.TrimEnd($script:CleanupSeparator)
  $ancestorValue = $Ancestor.TrimEnd($script:CleanupSeparator)
  if ([string]::Equals($pathValue, $ancestorValue, $script:CleanupComparison)) { return [bool] $AllowEqual }
  return $pathValue.StartsWith($ancestorValue + $script:CleanupSeparator, $script:CleanupComparison)
}

function Test-CleanupPhysicalOverlap {
  param(
    [Parameter(Mandatory)] [string] $Left,
    [Parameter(Mandatory)] [string] $Right
  )
  return (Test-CleanupPhysicalWithin $Left $Right -AllowEqual) -or (Test-CleanupPhysicalWithin $Right $Left -AllowEqual)
}

function Assert-CleanupCaseInsensitiveDirectory {
  # Asserts the case semantics the platform's path comparison assumes: case-insensitive
  # on Windows (OrdinalIgnoreCase), case-sensitive on Linux (Ordinal; a casefold
  # directory refuses, and unreadable case flags refuse as unknown).
  param([Parameter(Mandatory)] [string] $Path)

  try {
    if (-not $script:CleanupIsWindows) {
      if (-not [Acf.WorktreeCleanup.Native]::IsCaseSensitiveDirectory($Path)) {
        Throw-CleanupRefusal "case_insensitive_directory" "A relevant Linux directory uses case-folding semantics."
      }
      return
    }
    if ([Acf.WorktreeCleanup.Native]::IsCaseSensitiveDirectory($Path)) {
      Throw-CleanupRefusal "case_sensitive_directory" "A relevant directory uses case-sensitive semantics."
    }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    throw
  } catch {
    Throw-CleanupRefusal "case_sensitivity_unknown" ("Directory case sensitivity could not be established: " + (Limit-CleanupMessage $_.Exception.Message))
  }
}

function Assert-CleanupOrdinaryDirectory {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $ReasonCode
  )

  $attributes = Get-CleanupAttributes $Path
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) {
    Throw-CleanupRefusal $ReasonCode "Expected an ordinary directory: $Path"
  }
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
    Throw-CleanupRefusal $ReasonCode "A protected directory is a reparse point: $Path"
  }
  Assert-CleanupCaseInsensitiveDirectory $Path
}

function Assert-CleanupPathChainNoReparse {
  param(
    [Parameter(Mandatory)] [string] $Ancestor,
    [Parameter(Mandatory)] [string] $Path
  )

  $root = Get-CanonicalCleanupPath $Ancestor -RequireAbsolute
  $target = Get-CanonicalCleanupPath $Path -RequireAbsolute
  if (-not (Test-CleanupPathWithin $target $root -AllowEqual)) {
    Throw-CleanupRefusal "path_outside_pool" "The path is not within its required ancestor."
  }

  $items = [Collections.Generic.List[string]]::new()
  $items.Add($root)
  if (-not [string]::Equals($root, $target, $script:CleanupComparison)) {
    $relative = $target.Substring($root.TrimEnd($script:CleanupSeparator).Length).TrimStart($script:CleanupSeparator)
    $cursor = $root
    foreach ($component in $relative.Split($script:CleanupSeparator, [StringSplitOptions]::RemoveEmptyEntries)) {
      $cursor = Join-Path $cursor $component
      $items.Add($cursor)
    }
  }

  foreach ($item in $items) {
    $attributes = Get-CleanupAttributes $item
    if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-CleanupRefusal "reparse_ancestor" "A target root or ancestor is a reparse point: $item"
    }
    if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0) {
      Assert-CleanupCaseInsensitiveDirectory $item
    }
  }
}

function Assert-CleanupDanglingTargetSyntax {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [string] $Target
  )

  if ($Target.IndexOf(":", 2, [StringComparison]::Ordinal) -ge 0) {
    Throw-CleanupRefusal "dangling_target_path_invalid" "A dangling reparse target uses ADS or nonlocal path syntax."
  }
  $relative = [IO.Path]::GetRelativePath($State.Target, $Target)
  if ($relative -eq "." -or $relative.StartsWith(".." + $script:CleanupSeparator, [StringComparison]::Ordinal) -or [IO.Path]::IsPathRooted($relative)) {
    Throw-CleanupRefusal "dangling_target_scope_invalid" "A dangling reparse target is not strictly beneath the exact worktree."
  }
  foreach ($component in $relative.Split($script:CleanupSeparator, [StringSplitOptions]::None)) {
    if ([string]::IsNullOrEmpty($component) -or $component -in @(".", "..") -or
        $component.EndsWith(" ", [StringComparison]::Ordinal) -or $component.EndsWith(".", [StringComparison]::Ordinal) -or
        $component.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
      Throw-CleanupRefusal "dangling_target_path_invalid" "A dangling reparse target does not use canonical ordinary local path components."
    }
    $stem = $component.Split(".", 2)[0]
    if ($stem -match "^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$") {
      Throw-CleanupRefusal "dangling_target_path_invalid" "A dangling reparse target contains a reserved Windows device component."
    }
    if ([string]::Equals($component, ".git", [StringComparison]::OrdinalIgnoreCase)) {
      Throw-CleanupRefusal "dangling_target_protected" "A dangling reparse target names a Git control component."
    }
  }
  foreach ($protected in @($State.GitDir, $State.CommonGitDir, $State.QueueRoot)) {
    if (Test-CleanupPathsOverlap $Target $protected) {
      Throw-CleanupRefusal "dangling_target_protected" "A dangling reparse target overlaps protected Git or queue state."
    }
  }
}

function Get-CleanupGeneratedRootState {
  param([Parameter(Mandatory)] [psobject] $Root)

  $state = [Acf.WorktreeCleanup.GeneratedRootState]::new()
  $state.Path = [string] $Root.Relative
  if (-not (Test-CleanupPathExists $Root.Path)) {
    $state.Present = $false
    return $state
  }

  $attributes = Get-CleanupAttributes $Root.Path
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
    Throw-CleanupRefusal "generated_root_reparse" "A submitted generated root cannot itself be a reparse point."
  }
  if (($attributes -band [uint32] [IO.FileAttributes]::ReadOnly) -ne 0) {
    Throw-CleanupRefusal "generated_entry_read_only" "A submitted generated root is read-only."
  }
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0) {
    Assert-CleanupCaseInsensitiveDirectory $Root.Path
  }
  $state.Present = $true
  $state.Attributes = [uint32] $attributes
  $state.Identity = Get-CleanupIdentity $Root.Path
  $state.PhysicalPath = Get-CleanupPhysicalPath $Root.Path
  $state.DosPath = Get-CleanupDosPath $Root.Path
  return $state
}

function Test-CleanupGeneratedRootStateExact {
  param(
    [Parameter(Mandatory)] [psobject] $Left,
    [Parameter(Mandatory)] [psobject] $Right
  )

  if ($Left.Path -cne $Right.Path -or [bool] $Left.Present -ne [bool] $Right.Present) { return $false }
  if (-not $Left.Present) {
    return $null -eq $Left.Attributes -and $null -eq $Left.Identity -and
      $null -eq $Left.PhysicalPath -and $null -eq $Left.DosPath -and
      $null -eq $Right.Attributes -and $null -eq $Right.Identity -and
      $null -eq $Right.PhysicalPath -and $null -eq $Right.DosPath
  }
  return [uint32] $Left.Attributes -eq [uint32] $Right.Attributes -and
    (Test-CleanupIdentityEqual $Left.Identity $Right.Identity) -and
    [string]::Equals([string] $Left.PhysicalPath, [string] $Right.PhysicalPath, [StringComparison]::Ordinal) -and
    [string]::Equals([string] $Left.DosPath, [string] $Right.DosPath, [StringComparison]::Ordinal)
}

function Test-CleanupDanglingPrefixNodeExact {
  param(
    [Parameter(Mandatory)] [psobject] $Left,
    [Parameter(Mandatory)] [psobject] $Right
  )

  return $Left.Path -ceq $Right.Path -and $Left.WorktreeRelative -ceq $Right.WorktreeRelative -and
    [uint32] $Left.Attributes -eq [uint32] $Right.Attributes -and
    (Test-CleanupIdentityEqual $Left.Identity $Right.Identity) -and
    [string]::Equals([string] $Left.PhysicalPath, [string] $Right.PhysicalPath, [StringComparison]::Ordinal) -and
    [string]::Equals([string] $Left.DosPath, [string] $Right.DosPath, [StringComparison]::Ordinal)
}

function Get-CleanupDanglingTargetProof {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $ContainingRoot,
    [Parameter(Mandatory)] [psobject] $ContainingRootState,
    [Parameter(Mandatory)] [string] $Target,
    [AllowNull()] [Collections.Generic.Dictionary[string, object]] $PrefixCache
  )

  if (-not $ContainingRootState.Present -or
      ([uint32] $ContainingRootState.Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) {
    Throw-CleanupRefusal "dangling_containing_root_absent" "A dangling target requires one already-submitted, present ordinary-directory containing root."
  }
  if (-not (Test-CleanupPathWithin $Target $ContainingRoot.Path)) {
    Throw-CleanupRefusal "dangling_target_scope_invalid" "A dangling target must be a strict descendant of its containing generated root."
  }

  $relative = [IO.Path]::GetRelativePath($ContainingRoot.Path, $Target)
  if ($relative -eq "." -or $relative.StartsWith(".." + $script:CleanupSeparator, [StringComparison]::Ordinal) -or [IO.Path]::IsPathRooted($relative)) {
    Throw-CleanupRefusal "dangling_target_scope_invalid" "A dangling target must be a strict descendant of its containing generated root."
  }

  $coordinates = [Collections.Generic.List[string]]::new()
  $coordinates.Add([string] $ContainingRoot.Path)
  $cursor = [string] $ContainingRoot.Path
  foreach ($component in $relative.Split($script:CleanupSeparator, [StringSplitOptions]::RemoveEmptyEntries)) {
    $cursor = Get-CanonicalCleanupPath (Join-Path $cursor $component) -RequireAbsolute
    $coordinates.Add($cursor)
  }

  $parent = $null
  foreach ($coordinate in $coordinates) {
    $exists = $false
    try {
      $exists = Test-CleanupPathExists $coordinate
    } catch [Acf.WorktreeCleanup.RefusalException] {
      throw
    } catch {
      Throw-CleanupRefusal "dangling_prefix_inaccessible" ("A dangling-target prefix coordinate could not be observed no-follow: " + (Limit-CleanupMessage $_.Exception.Message))
    }
    if (-not $exists) {
      if ($null -eq $parent) {
        Throw-CleanupRefusal "dangling_containing_root_absent" "The containing generated root became absent while proving a dangling target."
      }
      $proof = [Acf.WorktreeCleanup.DanglingTargetProof]::new()
      $proof.TargetState = "absent"
      $proof.ContainingRoot = $ContainingRootState
      $proof.DeepestExistingPrefix = $parent
      $proof.FirstMissingPath = $coordinate
      $proof.FirstMissingRelative = [IO.Path]::GetRelativePath($State.Target, $coordinate).Replace("\", "/")
      $proof.FirstMissingComponent = [IO.Path]::GetFileName($coordinate)
      return [pscustomobject]@{ TargetState = "absent"; Proof = $proof }
    }

    if ([string]::Equals($coordinate, $Target, [StringComparison]::OrdinalIgnoreCase)) {
      return [pscustomobject]@{ TargetState = "present"; Proof = $null }
    }

    $attributes = Get-CleanupAttributes $coordinate
    if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) {
      Throw-CleanupRefusal "dangling_prefix_not_directory" "An existing dangling-target prefix coordinate is not an ordinary directory."
    }
    if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-CleanupRefusal "dangling_prefix_reparse" "An existing dangling-target prefix coordinate is a reparse point."
    }
    Assert-CleanupCaseInsensitiveDirectory $coordinate
    $dosPath = Get-CleanupDosPath $coordinate
    if (-not (Test-CleanupDosCoordinateEqual $coordinate $dosPath)) {
      Throw-CleanupRefusal "dangling_prefix_dos_alias" "An existing dangling-target prefix uses a DOS/8.3 or alternate-spelling alias."
    }
    $physicalPath = Get-CleanupPhysicalPath $coordinate
    if (-not (Test-CleanupPhysicalWithin $physicalPath $State.PhysicalTarget) -or
        [string]::Equals($physicalPath, $State.PhysicalTarget, $script:CleanupComparison)) {
      Throw-CleanupRefusal "dangling_prefix_physical_escape" "An existing dangling-target prefix is not physically and strictly inside the exact worktree."
    }
    foreach ($protected in @($State.PhysicalGitDir, $State.PhysicalCommonGitDir, $State.PhysicalQueue)) {
      if (Test-CleanupPhysicalOverlap $physicalPath $protected) {
        Throw-CleanupRefusal "dangling_prefix_physical_protected" "An existing dangling-target prefix physically overlaps protected Git or queue state."
      }
    }

    $node = [Acf.WorktreeCleanup.DanglingPrefixProofNode]::new()
    $node.Path = $coordinate
    $node.WorktreeRelative = [IO.Path]::GetRelativePath($State.Target, $coordinate).Replace("\", "/")
    $node.Attributes = [uint32] $attributes
    $node.Identity = Get-CleanupIdentity $coordinate
    $node.PhysicalPath = $physicalPath
    $node.DosPath = $dosPath
    $node.Parent = $parent

    if ($null -ne $PrefixCache -and $PrefixCache.ContainsKey($coordinate)) {
      $cached = $PrefixCache[$coordinate]
      if (-not (Test-CleanupDanglingPrefixNodeExact $node $cached) -or
          -not [object]::ReferenceEquals($cached.Parent, $parent)) {
        Throw-CleanupRefusal "dangling_prefix_changed" "A shared dangling-target prefix changed during plan construction."
      }
      $node = $cached
    } elseif ($null -ne $PrefixCache) {
      $PrefixCache.Add($coordinate, $node)
    }
    $parent = $node

    if ([string]::Equals($coordinate, $ContainingRoot.Path, $script:CleanupComparison)) {
      $observedRoot = [Acf.WorktreeCleanup.GeneratedRootState]::new()
      $observedRoot.Path = [string] $ContainingRoot.Relative
      $observedRoot.Present = $true
      $observedRoot.Attributes = [uint32] $attributes
      $observedRoot.Identity = $node.Identity
      $observedRoot.PhysicalPath = $physicalPath
      $observedRoot.DosPath = $dosPath
      if (-not (Test-CleanupGeneratedRootStateExact $observedRoot $ContainingRootState)) {
        Throw-CleanupRefusal "dangling_containing_root_changed" "The containing generated-root proof changed during plan construction."
      }
    }
  }

  Throw-CleanupRefusal "dangling_observation_incomplete" "Component-wise target observation did not reach a present target or a proved first missing component."
}

function Test-CleanupDanglingTargetProofExact {
  param(
    [Parameter(Mandatory)] [psobject] $Left,
    [Parameter(Mandatory)] [psobject] $Right
  )

  if ($Left.TargetState -cne "absent" -or $Right.TargetState -cne "absent" -or
      -not (Test-CleanupGeneratedRootStateExact $Left.ContainingRoot $Right.ContainingRoot) -or
      $Left.FirstMissingPath -cne $Right.FirstMissingPath -or
      $Left.FirstMissingRelative -cne $Right.FirstMissingRelative -or
      $Left.FirstMissingComponent -cne $Right.FirstMissingComponent) {
    return $false
  }

  $leftNode = $Left.DeepestExistingPrefix
  $rightNode = $Right.DeepestExistingPrefix
  while ($null -ne $leftNode -and $null -ne $rightNode) {
    if (-not (Test-CleanupDanglingPrefixNodeExact $leftNode $rightNode)) { return $false }
    $leftNode = $leftNode.Parent
    $rightNode = $rightNode.Parent
  }
  return $null -eq $leftNode -and $null -eq $rightNode
}

function ConvertTo-CleanupGeneratedRoots {
  param(
    [Parameter(Mandatory)] [string] $Target,
    [AllowNull()] [string[]] $Roots
  )

  $result = [Collections.Generic.List[Acf.WorktreeCleanup.GeneratedRootSpec]]::new()
  $seen = [Collections.Generic.HashSet[string]]::new($script:CleanupComparer)
  foreach ($raw in @($Roots)) {
    if ([string]::IsNullOrWhiteSpace($raw) -or $raw.IndexOf([char]0) -ge 0) {
      Throw-CleanupRefusal "invalid_generated_root" "Generated roots cannot be empty or contain NUL."
    }
    if (-not $script:CleanupIsWindows -and $raw.IndexOf("\") -ge 0) {
      Throw-CleanupRefusal "invalid_generated_root" "Linux generated roots use / separators and cannot contain a backslash."
    }
    $value = if ($script:CleanupIsWindows) { $raw.Replace("/", "\") } else { $raw }
    if ([IO.Path]::IsPathRooted($value) -or $value.Contains(":")) {
      Throw-CleanupRefusal "invalid_generated_root" "Generated roots must be relative and cannot use drive, rooted, or ADS syntax."
    }
    if ($value.IndexOfAny([char[]]@("*", "?", '"', "<", ">", "|", "[", "]")) -ge 0) {
      Throw-CleanupRefusal "invalid_generated_root" "Generated roots cannot contain wildcard or reserved syntax."
    }

    $components = $value.Split($script:CleanupSeparator, [StringSplitOptions]::None)
    if ($components.Count -eq 0) {
      Throw-CleanupRefusal "invalid_generated_root" "Generated roots require at least one component."
    }
    foreach ($component in $components) {
      if ([string]::IsNullOrEmpty($component) -or $component -in @(".", "..") -or
          $component.EndsWith(" ", [StringComparison]::Ordinal) -or $component.EndsWith(".", [StringComparison]::Ordinal)) {
        Throw-CleanupRefusal "invalid_generated_root" "Generated roots cannot contain empty, dot, parent, trailing-dot, or trailing-space components."
      }
      if ($component.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
        Throw-CleanupRefusal "invalid_generated_root" "A generated-root component contains an invalid file-name character."
      }
      $stem = $component.Split(".", 2)[0]
      if ($stem -match "^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$") {
        Throw-CleanupRefusal "invalid_generated_root" "A generated-root component is a reserved Windows device name."
      }
      if ([string]::Equals($component, ".git", [StringComparison]::OrdinalIgnoreCase)) {
        Throw-CleanupRefusal "nested_repository" "A generated root cannot name a .git control path."
      }
    }

    $relative = [string]::Join("/", $components)
    if ($relative.Length -gt 1024) {
      Throw-CleanupRefusal "generated_root_too_long" "A generated root exceeds the bounded relative-path length."
    }
    if (-not $seen.Add($relative)) {
      Throw-CleanupRefusal "duplicate_generated_root" "Generated roots must be unique after normalization."
    }
    $path = Get-CanonicalCleanupPath (Join-Path $Target ([string]::Join($script:CleanupSeparator, $components))) -RequireAbsolute
    if (-not (Test-CleanupPathWithin $path $Target)) {
      Throw-CleanupRefusal "generated_root_escape" "A generated root escaped the submitted worktree."
    }
    $root = [Acf.WorktreeCleanup.GeneratedRootSpec]::new()
    $root.Relative = $relative
    $root.Path = $path
    $result.Add($root)
    if ($result.Count -gt 128) {
      Throw-CleanupRefusal "too_many_generated_roots" "No more than 128 generated roots may be submitted."
    }
  }

  [Acf.WorktreeCleanup.GeneratedRootSpec[]] $ordered = $result.ToArray()
  [Array]::Sort($ordered, [Acf.WorktreeCleanup.GeneratedRootComparer]::new())
  $rootBytes = 0
  foreach ($item in $ordered) { $rootBytes += $script:CleanupUtf8.GetByteCount([string] $item.Relative) }
  if ($rootBytes -gt 32768) {
    Throw-CleanupRefusal "generated_roots_too_large" "The canonical generated-root set exceeds its bounded queue budget."
  }
  for ($left = 0; $left -lt $ordered.Count; $left++) {
    for ($right = $left + 1; $right -lt $ordered.Count; $right++) {
      $a = [string] $ordered[$left].Relative
      $b = [string] $ordered[$right].Relative
      if ($b.StartsWith($a.TrimEnd("/") + "/", $script:CleanupComparison)) {
        Throw-CleanupRefusal "overlapping_generated_roots" "Generated roots cannot overlap."
      }
    }
  }
  return ,$ordered
}

function Assert-CleanupGeneratedRootCoordinates {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )

  $present = [Collections.Generic.List[object]]::new()
  foreach ($root in $Roots) {
    $relative = [IO.Path]::GetRelativePath($State.Target, $root.Path)
    if ($relative -eq "." -or $relative.StartsWith(".." + $script:CleanupSeparator, [StringComparison]::Ordinal) -or [IO.Path]::IsPathRooted($relative)) {
      Throw-CleanupRefusal "generated_root_escape" "A generated root escaped the exact worktree during DOS-coordinate validation."
    }

    $cursor = $State.Target
    $components = @($relative.Split($script:CleanupSeparator, [StringSplitOptions]::RemoveEmptyEntries))
    $coordinates = [Collections.Generic.List[string]]::new()
    $coordinates.Add($cursor)
    foreach ($component in $components) {
      $cursor = Get-CanonicalCleanupPath (Join-Path $cursor $component) -RequireAbsolute
      $coordinates.Add($cursor)
    }

    foreach ($coordinate in $coordinates) {
      if (-not (Test-CleanupPathExists $coordinate)) { break }
      $attributes = Get-CleanupAttributes $coordinate
      $isRootCoordinate = [string]::Equals($coordinate, $root.Path, $script:CleanupComparison)
      if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
        $coordinateRelative = [IO.Path]::GetRelativePath($State.Target, $coordinate).Replace("\", "/")
        Throw-CleanupRefusal "reparse_ancestor" "A submitted generated root or an existing ancestor is a reparse point: $coordinateRelative. Recursive generated-root deletion is refused here. If that entry is an immediate child of the worktree root and is an owner-created, disposable, reconstructible link you intend to destroy, unlink it alone with scripts/unlink-root-link.ps1 -LinkName <that component>, then resubmit cleanup without it."
      }
      if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -and -not $isRootCoordinate) {
        Throw-CleanupRefusal "generated_root_ancestor_not_directory" "An existing generated-root coordinate is not an ordinary directory."
      }
      if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0) {
        Assert-CleanupCaseInsensitiveDirectory $coordinate
      }
      $observed = Get-CleanupDosPath $coordinate
      if (-not (Test-CleanupDosCoordinateEqual $coordinate $observed)) {
        Throw-CleanupRefusal "generated_root_dos_alias" "A submitted generated root or existing ancestor uses a DOS/8.3 or alternate-spelling alias."
      }
    }

    if (-not (Test-CleanupPathExists $root.Path)) { continue }
    $rootAttributes = Get-CleanupAttributes $root.Path
    if (($rootAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-CleanupRefusal "generated_root_not_ordinary" "A present generated root is a reparse point: $($root.Relative). If it is an immediate child of the worktree root and is an owner-created, disposable, reconstructible link you intend to destroy, unlink it alone with scripts/unlink-root-link.ps1 -LinkName <that component>, then resubmit cleanup without it."
    }
    $present.Add([pscustomobject]@{
      Root = $root
      Physical = Get-CleanupPhysicalPath $root.Path
      Identity = Get-CleanupIdentity $root.Path
    })
  }

  for ($left = 0; $left -lt $present.Count; $left++) {
    for ($right = $left + 1; $right -lt $present.Count; $right++) {
      if (Test-CleanupRootCoordinateConflict $present[$left].Physical $present[$left].Identity $present[$right].Physical $present[$right].Identity) {
        Throw-CleanupRefusal "generated_root_physical_overlap" "Two submitted generated roots physically overlap or identify the same filesystem directory."
      }
    }
  }
}

function New-CleanupInternalLayout {
  <# Internal test seam. It is intentionally not reachable from the public param block.
     GitPath is the Git the layout's calls run; Initialize-CleanupLayout checks it. #>
  param(
    [Parameter(Mandatory)] [string] $PoolRoot,
    [Parameter(Mandatory)] [string] $QueueRoot,
    [Parameter(Mandatory)] [string] $LockPath,
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $GitPath
  )

  $pool = Get-CanonicalCleanupPath $PoolRoot -RequireAbsolute
  $queue = Get-CanonicalCleanupPath $QueueRoot -RequireAbsolute
  $lock = Get-CanonicalCleanupPath $LockPath -RequireAbsolute
  if (-not (Test-CleanupPathWithin $queue $pool) -or -not (Test-CleanupPathWithin $lock $queue)) {
    Throw-CleanupRefusal "invalid_layout" "Queue and lock paths must be strict descendants of the layout pool."
  }
  if (-not [string]::Equals([IO.Path]::GetDirectoryName($lock), $queue, $script:CleanupComparison)) {
    Throw-CleanupRefusal "invalid_layout" "The lock must be a direct child of the queue root."
  }

  return [pscustomobject]@{
    PSTypeName = "Acf.WorktreeCleanup.Layout"
    PoolRoot = $pool
    QueueRoot = $queue
    PendingRoot = Join-Path $queue "pending"
    CompletedRoot = Join-Path $queue "completed"
    ReviewRoot = Join-Path $queue "review"
    LockPath = $lock
    GitPath = $GitPath
  }
}

function Throw-CleanupPoolRootRefusal {
  param(
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Message
  )

  Throw-CleanupRefusal $ReasonCode ("{0}: {1}" -f @($ReasonCode, $Message))
}

function Assert-CleanupSupportedPlatform {
  if (-not $script:CleanupIsWindows -and -not $script:CleanupIsLinux) {
    Throw-CleanupRefusal "unsupported_platform" "This program supports Windows and Linux only."
  }
}

function Get-CleanupWindowsLocalAppData {
  # The user's local application-data folder, resolved as Windows resolves it but without
  # the process environment: the known-folder API expands %USERPROFILE% from the environment
  # a process was started with, so a child given another USERPROFILE gets another folder.
  # Here the profile comes from the registry entry for the token's SID, and the folder from
  # the user's own "User Shell Folders" value (default %USERPROFILE%\AppData\Local).
  $unavailable = "The local application-data folder could not be resolved from the registry, so the pool-root file cannot be located"
  try {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $profileKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid")
    $profilePath = if ($null -eq $profileKey) { $null } else { [string] $profileKey.GetValue("ProfileImagePath", $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
    $shellKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
    $local = if ($null -eq $shellKey) { $null } else { [string] $shellKey.GetValue("Local AppData", $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
  } catch {
    Throw-CleanupPoolRootRefusal "pool_root_location_unavailable" ("${unavailable}: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  if ([string]::IsNullOrEmpty($profilePath) -or $profilePath.Contains("%") -or -not [IO.Path]::IsPathFullyQualified($profilePath)) {
    Throw-CleanupPoolRootRefusal "pool_root_location_unavailable" "${unavailable}: the profile path for $sid is missing or not a literal absolute path."
  }
  if ([string]::IsNullOrEmpty($local)) { $local = "%USERPROFILE%\AppData\Local" }
  if ($local.StartsWith("%USERPROFILE%", [StringComparison]::OrdinalIgnoreCase)) {
    $local = $profilePath.TrimEnd("\") + $local.Substring("%USERPROFILE%".Length)
  }
  if ($local.Contains("%") -or -not [IO.Path]::IsPathFullyQualified($local)) {
    Throw-CleanupPoolRootRefusal "pool_root_location_unavailable" "${unavailable}: its value names a variable other than USERPROFILE or is not absolute: $local"
  }
  return $local
}

function Get-CleanupPoolRootFileLocation {
  # The installation's pool-root file, at one fixed location per platform: beneath the
  # user's local application-data folder (Windows) or the effective user's passwd home
  # (Linux), never located through an environment variable or a parameter.
  if ($script:CleanupIsWindows) {
    return Join-Path (Get-CleanupWindowsLocalAppData) "ACF\worktree-cleanup\pool-root.json"
  }
  if ([string]::IsNullOrEmpty($script:CleanupLinuxHome)) {
    Throw-CleanupPoolRootRefusal "linux_home_unavailable" "The effective user's passwd home could not be read, so the pool-root file cannot be located."
  }
  return $script:CleanupLinuxHome.TrimEnd("/") + "/.config/acf/worktree-cleanup/pool-root.json"
}

function Get-CleanupPathChain {
  # The path and each of its ancestors, from the volume or filesystem root down.
  param([Parameter(Mandatory)] [string] $Path)

  $items = [Collections.Generic.List[string]]::new()
  $cursor = $Path
  while (-not [string]::IsNullOrEmpty($cursor)) {
    $items.Insert(0, $cursor)
    $cursor = [IO.Path]::GetDirectoryName($cursor)
  }
  return ,$items.ToArray()
}

function Assert-CleanupLinuxChainMounts {
  # Linux: every mount on the chain from "/" down to the path presents a whole filesystem.
  # A bind mount of a subdirectory (its root within its filesystem is not "/") shows a
  # directory from elsewhere under this path, so it refuses. Returns the path's mount record.
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Subject
  )

  $record = $null
  foreach ($item in (Get-CleanupPathChain $Path)) {
    try {
      $record = [Acf.WorktreeCleanup.Native]::GetMountRecord($item)
    } catch {
      Throw-CleanupPoolRootRefusal $ReasonCode ("The mount state of $Subject could not be established at ${item}: " + (Limit-CleanupMessage $_.Exception.Message))
    }
    if (-not [string]::Equals([string] $record.Root, "/", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal $ReasonCode "$Subject is reached through a bind mount at $item, which shows $($record.Root) of its filesystem."
    }
  }
  return $record
}

function Test-CleanupGitDirectoryShape {
  # A directory holding HEAD, objects/ and refs/ is a Git directory, as a bare repository is.
  param([Parameter(Mandatory)] [string] $Path)

  foreach ($name in @("HEAD", "objects", "refs")) {
    $child = Join-Path $Path $name
    if (-not (Test-CleanupPathExists $child)) { return $false }
    $isDirectory = ((Get-CleanupAttributes $child) -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0
    if ($isDirectory -ne ($name -ne "HEAD")) { return $false }
  }
  return $true
}

function Assert-CleanupOutsideRepository {
  # Refuse at the first of the path and its ancestors that holds a .git entry (directory or
  # gitfile: a working tree) or is itself shaped as a Git directory.
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [string] $Subject
  )

  $chain = Get-CleanupPathChain $Path
  for ($index = $chain.Count - 1; $index -ge 0; $index--) {
    $item = $chain[$index]
    $dotGit = Join-Path $item ".git"
    if (Test-CleanupPathExists $dotGit) {
      Throw-CleanupPoolRootRefusal $ReasonCode "$Subject is inside a Git working tree or Git directory: $dotGit exists."
    }
    if ((Test-CleanupPathExists $item) -and (Test-CleanupGitDirectoryShape $item)) {
      Throw-CleanupPoolRootRefusal $ReasonCode "$Subject is inside a Git directory: $item holds HEAD, objects and refs."
    }
  }
}

function Assert-CleanupPoolRootFilePlacement {
  # The pool-root file's own placement, as far as it exists: no link, junction or other
  # reparse point from the volume root down to it, on Linux no bind mount on that chain, the
  # file itself an ordinary file, and its folder outside every Git working tree and Git
  # directory. Returns whether the file exists.
  param([Parameter(Mandatory)] [string] $File)

  $exists = $false
  $deepest = $null
  foreach ($item in (Get-CleanupPathChain $File)) {
    try {
      $present = Test-CleanupPathExists $item
    } catch [Acf.WorktreeCleanup.RefusalException] {
      if ($_.Exception.ReasonCode -eq "reparse_ancestor") {
        Throw-CleanupPoolRootRefusal "pool_root_file_link_in_path" "The pool-root file's path passes through a symbolic link: $item"
      }
      throw
    }
    if (-not $present) { break }
    $attributes = Get-CleanupAttributes $item
    $isFile = [string]::Equals($item, $File, [StringComparison]::Ordinal)
    if ($isFile) {
      if (($attributes -band ([Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY -bor [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT)) -ne 0) {
        Throw-CleanupPoolRootRefusal "pool_root_file_not_ordinary" "The pool-root file is a link, junction, directory or other non-ordinary entry: $File"
      }
      $exists = $true
    } elseif (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-CleanupPoolRootRefusal "pool_root_file_link_in_path" "The pool-root file's path passes through a link, junction or other reparse point: $item"
    } elseif (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) {
      break
    }
    $deepest = $item
  }
  if (-not $script:CleanupIsWindows -and $null -ne $deepest) {
    $record = Assert-CleanupLinuxChainMounts $deepest "pool_root_file_mount_in_path" "The pool-root file"
    if ($exists -and $record.MountRoot) {
      Throw-CleanupPoolRootRefusal "pool_root_file_mount_in_path" "The pool-root file is itself a mount: $File"
    }
  }
  Assert-CleanupOutsideRepository ([IO.Path]::GetDirectoryName($File)) "pool_root_file_in_repository" "The pool-root file"
  return $exists
}

function Read-CleanupPoolRootFile {
  # Reads the pool-root file once and parses it strictly: UTF-8 without a byte-order mark, at
  # most 4 KB, and exactly {"schema": 2, "pool_root": "<path>", "git": "<path>"}. Returns
  # the pool_root and git texts. A schema-1 file, written before Git was recorded, refuses
  # with the command that records it.
  param([Parameter(Mandatory)] [string] $File)

  if (-not (Assert-CleanupPoolRootFilePlacement $File)) {
    Throw-CleanupPoolRootRefusal "pool_root_unconfigured" "No pool-root file exists at $File. The pool root is an installation setting that scripts/set-pool-root.ps1 writes there; a cleanup call cannot supply it."
  }
  $before = Get-CleanupIdentity $File
  $buffer = [byte[]]::new($script:CleanupPoolRootFileLimit + 1)
  $count = 0
  try {
    $stream = [IO.File]::Open($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
      while ($count -lt $buffer.Length) {
        $read = $stream.Read($buffer, $count, $buffer.Length - $count)
        if ($read -eq 0) { break }
        $count += $read
      }
    } finally {
      $stream.Dispose()
    }
  } catch {
    Throw-CleanupPoolRootRefusal "pool_root_file_unreadable" ("The pool-root file could not be read: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  $afterAttributes = Get-CleanupAttributes $File
  $after = Get-CleanupIdentity $File
  if (($afterAttributes -band ([Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY -bor [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT)) -ne 0 -or
      -not (Test-CleanupIdentityEqual $before $after)) {
    Throw-CleanupPoolRootRefusal "pool_root_file_changed" "The pool-root file changed while it was read: $File"
  }
  if ($count -gt $script:CleanupPoolRootFileLimit) {
    Throw-CleanupPoolRootRefusal "pool_root_file_too_large" "The pool-root file is larger than $($script:CleanupPoolRootFileLimit) bytes: $File"
  }
  if ($count -ge 3 -and $buffer[0] -eq 0xEF -and $buffer[1] -eq 0xBB -and $buffer[2] -eq 0xBF) {
    Throw-CleanupPoolRootRefusal "pool_root_file_malformed" "The pool-root file begins with a byte-order mark; it must be UTF-8 without one: $File"
  }
  try {
    $text = $script:CleanupUtf8.GetString($buffer, 0, $count)
  } catch {
    Throw-CleanupPoolRootRefusal "pool_root_file_not_utf8" "The pool-root file is not valid UTF-8: $File"
  }
  $options = [Text.Json.JsonDocumentOptions]::new()
  $options.AllowTrailingCommas = $false
  $options.CommentHandling = [Text.Json.JsonCommentHandling]::Disallow
  $options.MaxDepth = 4
  try {
    $document = [Text.Json.JsonDocument]::Parse($text, $options)
  } catch {
    Throw-CleanupPoolRootRefusal "pool_root_file_malformed" ("The pool-root file is not strict JSON: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  try {
    $root = $document.RootElement
    if ($root.ValueKind -ne [Text.Json.JsonValueKind]::Object) {
      Throw-CleanupPoolRootRefusal "pool_root_file_malformed" "The pool-root file must hold one JSON object: $File"
    }
    $members = @{}
    foreach ($property in $root.EnumerateObject()) {
      if ($property.Name -cnotin @("schema", "pool_root", "git") -or $members.ContainsKey($property.Name)) {
        Throw-CleanupPoolRootRefusal "pool_root_file_members" "The pool-root file must hold exactly the members schema, pool_root and git, each once; it holds '$(Limit-CleanupMessage $property.Name)' unexpectedly."
      }
      $members[$property.Name] = $property.Value
    }
    if ($members.ContainsKey("schema") -and $members["schema"].ValueKind -eq [Text.Json.JsonValueKind]::Number -and
        [string]::Equals($members["schema"].GetRawText(), "1", [StringComparison]::Ordinal)) {
      $rerun = "scripts/set-pool-root.ps1 -PoolRoot <pool root> -Replace"
      if ($members.ContainsKey("pool_root") -and $members["pool_root"].ValueKind -eq [Text.Json.JsonValueKind]::String) {
        $rerun = 'scripts/set-pool-root.ps1 -PoolRoot "{0}" -Replace' -f (Limit-CleanupMessage $members["pool_root"].GetString())
      }
      Throw-CleanupPoolRootRefusal "pool_root_file_outdated" "The pool-root file at $File has schema 1, which does not record the Git this program runs. Run $rerun to record it."
    }
    if ($members.Count -ne 3) {
      Throw-CleanupPoolRootRefusal "pool_root_file_members" "The pool-root file must hold exactly the members schema, pool_root and git: $File"
    }
    $schema = $members["schema"]
    if ($schema.ValueKind -ne [Text.Json.JsonValueKind]::Number -or -not [string]::Equals($schema.GetRawText(), "2", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal "pool_root_file_schema" "The pool-root file's schema must be the number 2: $File"
    }
    foreach ($name in @("pool_root", "git")) {
      if ($members[$name].ValueKind -ne [Text.Json.JsonValueKind]::String) {
        Throw-CleanupPoolRootRefusal "pool_root_file_members" "The pool-root file's $name must be a string: $File"
      }
    }
    return [pscustomobject]@{
      PoolRoot = [string] $members["pool_root"].GetString()
      Git = [string] $members["git"].GetString()
    }
  } finally {
    $document.Dispose()
  }
}

function Assert-CleanupPoolRoot {
  # Every check the configured pool root must pass before it bounds what cleanup can reach.
  # cleanup and unlink apply it to the root they read; set-pool-root.ps1 applies the same
  # function before it writes one. It changes nothing. Returns the root.
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $PoolRoot,
    [Parameter(Mandatory)] [string] $File
  )

  # Form: an absolute local path, spelled canonically.
  if ([string]::IsNullOrWhiteSpace($PoolRoot) -or $PoolRoot.IndexOf([char] 0) -ge 0) {
    Throw-CleanupPoolRootRefusal "pool_root_unsupported_form" "The pool root is empty or holds a NUL character."
  }
  if ($script:CleanupIsWindows) {
    $slashed = $PoolRoot.Replace("/", "\")
    if ($slashed.StartsWith("\\", [StringComparison]::Ordinal) -or $slashed.StartsWith("\??\", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal "pool_root_unsupported_form" "The pool root is a UNC or device path; it must be a local drive-letter path: $PoolRoot"
    }
    if (-not [IO.Path]::IsPathFullyQualified($slashed)) {
      $form = if ($slashed -match '^[A-Za-z]:') { "drive-relative" } else { "relative" }
      Throw-CleanupPoolRootRefusal "pool_root_not_absolute" "The pool root is a $form path; it must be an absolute drive-letter path: $PoolRoot"
    }
  } else {
    if ($PoolRoot.IndexOf("\") -ge 0) {
      Throw-CleanupPoolRootRefusal "pool_root_unsupported_form" "The pool root holds a backslash, which Linux paths here do not accept: $PoolRoot"
    }
    if (-not $PoolRoot.StartsWith("/", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal "pool_root_not_absolute" "The pool root is a relative path; it must be absolute: $PoolRoot"
    }
  }
  try {
    $root = Get-CanonicalCleanupPath $PoolRoot -RequireAbsolute
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-CleanupPoolRootRefusal "pool_root_unsupported_form" ("The pool root is not a supported local path: " + $_.Exception.Message)
  }
  if (-not [string]::Equals($root, $PoolRoot, [StringComparison]::Ordinal)) {
    Throw-CleanupPoolRootRefusal "pool_root_not_canonical" "The pool root must be written in its canonical form, $root, not $PoolRoot."
  }
  if ([string]::Equals($root, [IO.Path]::GetPathRoot($root), $script:CleanupComparison)) {
    Throw-CleanupPoolRootRefusal "pool_root_filesystem_root" "The pool root is a drive or filesystem root: $root"
  }

  # The root itself: an existing directory, reached through no link or bind mount.
  try {
    $present = Test-CleanupPathExists $root
  } catch [Acf.WorktreeCleanup.RefusalException] {
    if ($_.Exception.ReasonCode -eq "reparse_ancestor") {
      Throw-CleanupPoolRootRefusal "pool_root_link_in_path" "The pool root is reached through a symbolic link: $root"
    }
    throw
  }
  if (-not $present) {
    Throw-CleanupPoolRootRefusal "pool_root_missing" "The pool root does not exist: $root. This program never creates it."
  }
  $attributes = Get-CleanupAttributes $root
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
    Throw-CleanupPoolRootRefusal "pool_root_link_in_path" "The pool root is itself a link, junction or other reparse point: $root"
  }
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0) {
    Throw-CleanupPoolRootRefusal "pool_root_not_directory" "The pool root is not a directory: $root"
  }
  try {
    Assert-CleanupPathChainNoReparse ([IO.Path]::GetPathRoot($root)) $root
  } catch [Acf.WorktreeCleanup.RefusalException] {
    if ($_.Exception.ReasonCode -eq "reparse_ancestor") {
      Throw-CleanupPoolRootRefusal "pool_root_link_in_path" ("The pool root is reached through a link, junction or other reparse point: " + $_.Exception.Message)
    }
    throw
  }
  if ($script:CleanupIsWindows) {
    try {
      [void] (Get-CleanupPhysicalPath $root)
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-CleanupPoolRootRefusal "pool_root_not_local" ("The pool root is not on a local volume: " + $_.Exception.Message)
    }
  } else {
    try {
      $mount = [Acf.WorktreeCleanup.Native]::GetMountRecord($root)
    } catch {
      Throw-CleanupPoolRootRefusal "pool_root_mount_in_path" ("The pool root's mount could not be established: " + (Limit-CleanupMessage $_.Exception.Message))
    }
    if ($mount.MountRoot) {
      Throw-CleanupPoolRootRefusal "pool_root_mount_root" "The pool root is a mount point: $root. Use a directory beneath it."
    }
    $mount = Assert-CleanupLinuxChainMounts $root "pool_root_mount_in_path" "The pool root"
    if (-not [string]::Equals([string] $mount.FilesystemType, "ext4", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal "pool_root_filesystem_unsupported" "The pool root is on a $($mount.FilesystemType) filesystem; on Linux this program supports ext4 only: $root"
    }
  }
  try {
    $observed = Get-CleanupDosPath $root
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-CleanupPoolRootRefusal "pool_root_alias" ("The pool root's own spelling could not be observed: " + $_.Exception.Message)
  }
  if (-not (Test-CleanupDosCoordinateEqual $root $observed)) {
    Throw-CleanupPoolRootRefusal "pool_root_alias" "The pool root is spelled through a short-name, substituted-drive or other alias; write it as $observed."
  }

  # Not inside a repository, and apart from the file that names it.
  Assert-CleanupOutsideRepository $root "pool_root_in_repository" "The pool root"
  $folder = [IO.Path]::GetDirectoryName($File)
  $overlap = Test-CleanupPathsOverlap $root $folder
  if (-not $overlap -and (Test-CleanupPathExists $folder)) {
    $overlap = Test-CleanupPhysicalOverlap (Get-CleanupPhysicalPath $root) (Get-CleanupPhysicalPath $folder)
  }
  if ($overlap) {
    Throw-CleanupPoolRootRefusal "pool_root_overlaps_file" "The pool root and the pool-root file's folder must be apart; one contains the other: $root, $folder"
  }
  return $root
}

function ConvertTo-CleanupGitForm {
  # A Git path's form: an absolute local path, not UNC or device; returns its canonical
  # spelling. The reader then requires the recorded text to equal it; setup records it.
  param([Parameter(Mandatory)] [AllowEmptyString()] [AllowNull()] [string] $Path)

  if ([string]::IsNullOrWhiteSpace($Path) -or $Path.IndexOf([char] 0) -ge 0) {
    Throw-CleanupPoolRootRefusal "git_unsupported_form" "The Git path is empty or holds a NUL character."
  }
  if ($script:CleanupIsWindows) {
    $slashed = $Path.Replace("/", "\")
    if ($slashed.StartsWith("\\", [StringComparison]::Ordinal) -or $slashed.StartsWith("\??\", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal "git_unsupported_form" "The Git path is a UNC or device path; it must be a local drive-letter path: $Path"
    }
    if (-not [IO.Path]::IsPathFullyQualified($slashed)) {
      Throw-CleanupPoolRootRefusal "git_not_absolute" "The Git path is relative; it must be absolute: $Path"
    }
  } else {
    if ($Path.IndexOf("\") -ge 0) {
      Throw-CleanupPoolRootRefusal "git_unsupported_form" "The Git path holds a backslash, which Linux paths here do not accept: $Path"
    }
    if (-not $Path.StartsWith("/", [StringComparison]::Ordinal)) {
      Throw-CleanupPoolRootRefusal "git_not_absolute" "The Git path is relative; it must be absolute: $Path"
    }
  }
  try {
    return Get-CanonicalCleanupPath $Path -RequireAbsolute
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-CleanupPoolRootRefusal "git_unsupported_form" ("The Git path is not a supported local path: " + $_.Exception.Message)
  }
}

function Assert-CleanupGitExecutable {
  # Every check the recorded Git must pass before any call runs it; the reader, layout
  # initialization and set-pool-root.ps1 apply this one function. It changes nothing and
  # runs nothing. Returns the path.
  # The failure it prevents: a program other than the installed Git, run with this program's
  # authority to delete. A Git chosen through PATH, the environment or a repository could be
  # one, and so could a recorded path whose meaning depends on a link that can be re-pointed
  # later; set-pool-root.ps1 records a link's final target instead. A Linux mount on the path
  # is not refused: a caller who can mount there can as well show the program another pool-root
  # file (a mount namespace), so the check would close nothing, and it would refuse NixOS.
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [AllowNull()] [string] $Path,
    [Parameter(Mandatory)] [string] $PoolRoot
  )

  # The complete command, as the schema-1 refusal gives it: -PoolRoot is mandatory.
  $rerun = 'Run scripts/set-pool-root.ps1 -PoolRoot "{0}" -Replace to record the Git installed now' -f $PoolRoot
  # Form: an absolute local path, spelled canonically.
  $git = ConvertTo-CleanupGitForm $Path
  if (-not [string]::Equals($git, $Path, [StringComparison]::Ordinal)) {
    Throw-CleanupPoolRootRefusal "git_not_canonical" "The recorded Git must be written in its canonical form, $git, not $Path."
  }
  # Cleanup could delete a Git inside the pool, or be asked to.
  if (Test-CleanupPathWithin $git $PoolRoot -AllowEqual) {
    Throw-CleanupPoolRootRefusal "git_inside_pool" "The recorded Git is inside the pool root, where cleanup could delete it: $git"
  }

  # The file: present, no link, junction or other reparse point from the volume or filesystem
  # root down to it, and not a directory.
  $attributes = $null
  foreach ($item in (Get-CleanupPathChain $git)) {
    try {
      $attributes = Get-CleanupAttributes $item
    } catch {
      $code = Get-CleanupNativeErrorCode $_.Exception
      if ($code -in @(2, 3)) {
        Throw-CleanupPoolRootRefusal "git_missing" "The recorded Git does not exist: $git. $rerun."
      }
      if (-not $script:CleanupIsWindows -and $code -eq ([Acf.WorktreeCleanup.Native]::LinuxErrorBase + 40)) {
        Throw-CleanupPoolRootRefusal "git_link_in_path" "The recorded Git's path passes through a symbolic link at or above $item. $rerun; setup records a link's final target."
      }
      Throw-CleanupPoolRootRefusal "git_unreadable" ("The recorded Git's path could not be read at ${item}: " + (Limit-CleanupMessage $_.Exception.Message))
    }
    if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-CleanupPoolRootRefusal "git_link_in_path" "The recorded Git's path passes through a link, junction or other reparse point: $item. $rerun; setup records a link's final target."
    }
  }
  if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0) {
    Throw-CleanupPoolRootRefusal "git_not_file" "The recorded Git is a directory, not an executable file: $git"
  }
  if ($script:CleanupIsWindows) {
    try {
      [void] (Get-CleanupPhysicalPath $git)
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-CleanupPoolRootRefusal "git_not_local" ("The recorded Git is not on a local volume: " + $_.Exception.Message)
    }
    try {
      $observed = Get-CleanupDosPath $git
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-CleanupPoolRootRefusal "git_alias" ("The recorded Git's own spelling could not be observed: " + $_.Exception.Message)
    }
    if (-not (Test-CleanupDosCoordinateEqual $git $observed)) {
      Throw-CleanupPoolRootRefusal "git_alias" "The recorded Git is spelled through a substituted drive or other alias, which can be re-pointed; it is $observed. $rerun."
    }
  }
  return $git
}

function Get-CleanupConfiguredLayout {
  <# Internal seam: production passes the fixed file location; tests pass a fixture file. #>
  param([Parameter(Mandatory)] [string] $PoolRootFile)

  $recorded = Read-CleanupPoolRootFile $PoolRootFile
  $root = Assert-CleanupPoolRoot -PoolRoot $recorded.PoolRoot -File $PoolRootFile
  $git = Assert-CleanupGitExecutable -Path $recorded.Git -PoolRoot $root
  $queue = Join-Path $root ".cleanup"
  return New-CleanupInternalLayout -PoolRoot $root -QueueRoot $queue -LockPath (Join-Path $queue "cleanup.lock") -GitPath $git
}

function Get-ProductionCleanupLayout {
  Assert-CleanupSupportedPlatform
  return Get-CleanupConfiguredLayout -PoolRootFile (Get-CleanupPoolRootFileLocation)
}

function Initialize-CleanupLayout {
  param([Parameter(Mandatory)] [psobject] $Layout)

  # The pool root is never created here: a missing one is a configuration error.
  if (-not (Test-CleanupPathExists $Layout.PoolRoot)) {
    Throw-CleanupPoolRootRefusal "pool_root_missing" "The pool root does not exist: $($Layout.PoolRoot). This program never creates it."
  }
  # Git is the layout's recorded executable, checked again here. This is the one place that
  # sets the Git every call runs; until it has, Invoke-CleanupGit runs nothing.
  $script:CleanupGitPath = Assert-CleanupGitExecutable -Path $Layout.GitPath -PoolRoot $Layout.PoolRoot
  Assert-CleanupOrdinaryDirectory $Layout.PoolRoot "invalid_layout"
  Assert-CleanupPathChainNoReparse ([IO.Path]::GetPathRoot($Layout.PoolRoot)) $Layout.PoolRoot

  # Linux keeps no retry queue: its runtime is the lock directory alone.
  $runtimeDirectories = if ($script:CleanupIsWindows) { @($Layout.QueueRoot, $Layout.PendingRoot, $Layout.CompletedRoot, $Layout.ReviewRoot) } else { @($Layout.QueueRoot) }
  foreach ($directory in $runtimeDirectories) {
    if (-not (Test-CleanupPathExists $directory)) {
      [void] [IO.Directory]::CreateDirectory($directory)
    }
    Assert-CleanupOrdinaryDirectory $directory "invalid_layout"
    Assert-CleanupPathChainNoReparse $Layout.PoolRoot $directory
  }
  if (Test-CleanupPathExists $Layout.LockPath) {
    $lockAttributes = Get-CleanupAttributes $Layout.LockPath
    if (($lockAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0 -or
        ($lockAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-CleanupRefusal "invalid_layout" "The cleanup lock path is not an ordinary file."
    }
  }
}

function Open-CleanupLock {
  param([Parameter(Mandatory)] [psobject] $Layout)

  if (-not $script:CleanupIsWindows) {
    $handle = [Acf.WorktreeCleanup.Native]::OpenExclusiveLock($Layout.LockPath)
    if ($null -eq $handle) {
      return [pscustomobject]@{ Acquired = $false; Stream = $null; Error = "Another process holds the flock(2) cleanup lock." }
    }
    return [pscustomobject]@{ Acquired = $true; Stream = $handle; Error = $null }
  }

  try {
    $stream = [IO.FileStream]::new(
      $Layout.LockPath,
      [IO.FileMode]::OpenOrCreate,
      [IO.FileAccess]::ReadWrite,
      [IO.FileShare]::None
    )
    return [pscustomobject]@{ Acquired = $true; Stream = $stream; Error = $null }
  } catch [IO.IOException] {
    return [pscustomobject]@{ Acquired = $false; Stream = $null; Error = $_.Exception.Message }
  }
}

function Invoke-CleanupProcess {
  param(
    [Parameter(Mandatory)] [string] $FileName,
    [Parameter(Mandatory)] [string[]] $Arguments,
    [switch] $GitEnvironment,
    [switch] $ReadOnlyGit
  )

  $start = [Diagnostics.ProcessStartInfo]::new()
  $start.FileName = $FileName
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $start.StandardOutputEncoding = $script:CleanupUtf8
  $start.StandardErrorEncoding = $script:CleanupUtf8
  foreach ($argument in $Arguments) {
    $start.ArgumentList.Add($argument)
  }
  if ($GitEnvironment) {
    foreach ($name in @($start.Environment.Keys)) {
      if ([string] $name -match "^(?i:GIT_)") {
        [void] $start.Environment.Remove([string] $name)
      }
    }
    if ($ReadOnlyGit) {
      $start.Environment["GIT_OPTIONAL_LOCKS"] = "0"
    }
    $start.Environment["GIT_NO_REPLACE_OBJECTS"] = "1"
  }

  $process = [Diagnostics.Process]::new()
  $process.StartInfo = $start
  try {
    if (-not $process.Start()) {
      throw "Process start returned false: $FileName"
    }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    return [pscustomobject]@{
      ExitCode = [int] $process.ExitCode
      Stdout = [string] $stdout
      Stderr = [string] $stderr
    }
  } finally {
    $process.Dispose()
  }
}

function Invoke-CleanupGit {
  param(
    [Parameter(Mandatory)] [string[]] $Arguments,
    [switch] $ReadOnly
  )

  $effective = @("-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false") + $Arguments
  if ($script:CleanupIsWindows) {
    # Without core.longpaths Git for Windows cannot remove a path over 260 characters, and
    # `git worktree remove` stops at the first one after it has already deleted the linked
    # admin directory and the registration. Read-only calls carry it too, so that status sees
    # the directories removal will reach. Git passes -c settings to its own children (removal's
    # status check) through GIT_CONFIG_PARAMETERS.
    $effective = @("-c", "core.longpaths=true") + $effective
  }
  if (-not $script:CleanupIsWindows) {
    # Linux compares paths ordinally and refuses case-folding directories, so Git must not
    # fold case either: with core.ignoreCase true (repository or global configuration),
    # `git worktree remove` takes the first registration whose path matches ignoring case.
    $effective = @("-c", "core.ignorecase=false") + $effective
  }
  if ([string]::IsNullOrEmpty($script:CleanupGitPath)) {
    Throw-CleanupRefusal "git_unconfigured" "No checked Git is set: Git runs only after layout initialization has checked the installation's recorded Git."
  }
  $result = Invoke-CleanupProcess -FileName $script:CleanupGitPath -Arguments $effective -GitEnvironment -ReadOnlyGit:$ReadOnly
  Write-CleanupProgress
  return $result
}

function ConvertFrom-CleanupWorktreeList {
  param([Parameter(Mandatory)] [string] $Text)

  $records = [Collections.Generic.List[object]]::new()
  $current = $null
  foreach ($token in $Text.Split([char]0)) {
    if ([string]::IsNullOrEmpty($token)) {
      if ($null -ne $current) {
        $records.Add($current)
        $current = $null
      }
      continue
    }
    if ($token.StartsWith("worktree ", [StringComparison]::Ordinal)) {
      if ($null -ne $current) {
        $records.Add($current)
      }
      $current = [pscustomobject]@{
        Path = $token.Substring(9)
        Head = $null
        Branch = $null
        Bare = $false
        Detached = $false
        Locked = $false
        Prunable = $false
      }
      continue
    }
    if ($null -eq $current) {
      Throw-CleanupRefusal "ambiguous_registration" "Git returned malformed worktree porcelain output."
    }
    if ($token.StartsWith("HEAD ", [StringComparison]::Ordinal)) { $current.Head = $token.Substring(5); continue }
    if ($token.StartsWith("branch ", [StringComparison]::Ordinal)) { $current.Branch = $token.Substring(7); continue }
    if ($token -eq "bare") { $current.Bare = $true; continue }
    if ($token -eq "detached") { $current.Detached = $true; continue }
    if ($token -eq "locked" -or $token.StartsWith("locked ", [StringComparison]::Ordinal)) { $current.Locked = $true; continue }
    if ($token -eq "prunable" -or $token.StartsWith("prunable ", [StringComparison]::Ordinal)) { $current.Prunable = $true; continue }
    Throw-CleanupRefusal "ambiguous_registration" "Git returned an unknown worktree porcelain field."
  }
  if ($null -ne $current) {
    $records.Add($current)
  }
  return ,$records.ToArray()
}

function Get-CleanupRegistrationSnapshot {
  param([Parameter(Mandatory)] [string] $CommonGitDir)

  $result = Invoke-CleanupGit -Arguments @("--git-dir", $CommonGitDir, "worktree", "list", "--porcelain", "-z") -ReadOnly
  if ($result.ExitCode -ne 0) {
    Throw-CleanupRefusal "registration_unavailable" ("Unable to read Git worktree registration: " + (Limit-CleanupMessage $result.Stderr))
  }
  return ConvertFrom-CleanupWorktreeList $result.Stdout
}

function Get-CleanupGitText {
  param(
    [Parameter(Mandatory)] [string] $Target,
    [Parameter(Mandatory)] [string[]] $Arguments,
    [Parameter(Mandatory)] [string] $ReasonCode
  )

  $result = Invoke-CleanupGit -Arguments (@("-C", $Target) + $Arguments) -ReadOnly
  if ($result.ExitCode -ne 0) {
    Throw-CleanupRefusal $ReasonCode (Limit-CleanupMessage $result.Stderr)
  }
  return $result.Stdout.TrimEnd("`r", "`n")
}

function Assert-CleanupCurrentDirectoryOutside {
  param(
    [Parameter(Mandatory)] [string] $Target,
    [Parameter(Mandatory)] [string] $PhysicalTarget
  )

  $candidates = [Collections.Generic.List[string]]::new()
  $candidates.Add([Environment]::CurrentDirectory)
  $location = Get-Location
  if ($location.Provider.Name -eq "FileSystem") {
    $candidates.Add($location.ProviderPath)
  }
  foreach ($candidate in $candidates) {
    $path = Get-CanonicalCleanupPath $candidate -RequireAbsolute
    if (Test-CleanupPathWithin $path $Target -AllowEqual) {
      Throw-CleanupRefusal "current_directory_inside_target" "Cleanup must run from a stable directory outside the submitted worktree."
    }
    $physical = Get-CleanupPhysicalPath $path -FollowReparse
    if (Test-CleanupPhysicalWithin $physical $PhysicalTarget -AllowEqual) {
      Throw-CleanupRefusal "current_directory_alias_inside_target" "A current-directory alias resolves inside the submitted worktree."
    }
  }
}

function Get-CleanupGitState {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $SubmittedPath,
    [Parameter(Mandatory)] [string] $ExpectedObjectId
  )

  return Get-CleanupCheckoutState -Layout $Layout -SubmittedPath $SubmittedPath -ExpectedObjectId $ExpectedObjectId -ForRemoval
}

function Get-CleanupCheckoutState {
  # The exact-checkout gate shared by cleanup and the root-link command: one live
  # registration of a linked (not primary) top-level checkout, physically beneath the pool,
  # and on Linux not itself a mount. -ForRemoval adds the conditions only removal needs:
  # the caller's current directory outside it, ExpectedHead, and an unlocked, unprunable
  # registration.
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $SubmittedPath,
    [AllowNull()] [string] $ExpectedObjectId,
    [switch] $ForRemoval
  )

  $target = Get-CanonicalCleanupPath $SubmittedPath -RequireAbsolute
  if (Test-CleanupPathsOverlap $target $Layout.QueueRoot) {
    Throw-CleanupRefusal "target_queue_overlap" "The submitted worktree and cleanup queue runtime must be disjoint."
  }
  if (-not (Test-CleanupPathWithin $target $Layout.PoolRoot)) {
    Throw-CleanupRefusal "path_outside_pool" "The submitted worktree is not a strict descendant of the configured pool."
  }
  if (-not (Test-CleanupPathExists $target)) {
    Throw-CleanupRefusal "target_missing" "The submitted worktree path does not exist."
  }
  Assert-CleanupPathChainNoReparse ([IO.Path]::GetPathRoot($target)) $target
  Assert-CleanupOrdinaryDirectory $target "invalid_worktree_path"
  $targetMountId = $null
  if (-not $script:CleanupIsWindows) {
    $targetMount = [Acf.WorktreeCleanup.Native]::GetMountInfo($target)
    if ($targetMount.MountRoot) {
      Throw-CleanupRefusal "worktree_mount_root" "The submitted worktree is itself a mount point."
    }
    $targetMountId = [uint64] $targetMount.MountId
  }
  $physicalTarget = Get-CleanupPhysicalPath $target
  $physicalPool = Get-CleanupPhysicalPath $Layout.PoolRoot
  if (-not (Test-CleanupPhysicalWithin $physicalTarget $physicalPool)) {
    Throw-CleanupRefusal "physical_path_outside_pool" "The submitted worktree is not physically beneath the configured pool."
  }
  if ($ForRemoval) {
    Assert-CleanupCurrentDirectoryOutside $target $physicalTarget
    if ($ExpectedObjectId -notmatch "^[0-9a-f]{40,128}$") {
      Throw-CleanupRefusal "invalid_expected_head" "ExpectedHead must be a lowercase full hexadecimal object ID."
    }
  }

  $top = Get-CleanupGitText $target @("rev-parse", "--show-toplevel") "not_a_worktree"
  $gitDir = Get-CleanupGitText $target @("rev-parse", "--path-format=absolute", "--git-dir") "git_dir_unavailable"
  $common = Get-CleanupGitText $target @("rev-parse", "--path-format=absolute", "--git-common-dir") "common_git_dir_unavailable"
  $head = Get-CleanupGitText $target @("rev-parse", "--verify", "HEAD^{commit}") "head_unavailable"
  $top = Get-CanonicalCleanupPath $top -RequireAbsolute
  $gitDir = Get-CanonicalCleanupPath $gitDir -RequireAbsolute
  $common = Get-CanonicalCleanupPath $common -RequireAbsolute

  if (-not [string]::Equals($top, $target, $script:CleanupComparison)) {
    Throw-CleanupRefusal "target_not_worktree_root" "The submitted path is not the exact worktree top level."
  }
  if ([string]::Equals($gitDir, $common, $script:CleanupComparison)) {
    Throw-CleanupRefusal "primary_worktree" "The submitted checkout is the repository primary worktree."
  }
  if ($ForRemoval -and -not [string]::Equals($head, $ExpectedObjectId, [StringComparison]::Ordinal)) {
    Throw-CleanupRefusal "head_changed" "The live HEAD does not equal ExpectedHead."
  }

  Assert-CleanupOrdinaryDirectory $gitDir "worktree_git_dir_invalid"
  Assert-CleanupOrdinaryDirectory $common "common_git_dir_invalid"
  Assert-CleanupPathChainNoReparse ([IO.Path]::GetPathRoot($gitDir)) $gitDir
  Assert-CleanupPathChainNoReparse ([IO.Path]::GetPathRoot($common)) $common
  $worktreesRoot = Get-CanonicalCleanupPath (Join-Path $common "worktrees") -RequireAbsolute
  Assert-CleanupOrdinaryDirectory $worktreesRoot "worktree_admin_root_invalid"
  Assert-CleanupPathChainNoReparse $common $worktreesRoot
  if (-not (Test-CleanupPathWithin $gitDir $worktreesRoot)) {
    Throw-CleanupRefusal "worktree_admin_outside_common" "The linked-worktree admin directory is not a strict descendant of the common Git worktrees directory."
  }
  Assert-CleanupPathChainNoReparse $worktreesRoot $gitDir
  foreach ($protected in @($target, $Layout.QueueRoot)) {
    if ((Test-CleanupPathsOverlap $common $protected) -or (Test-CleanupPathsOverlap $gitDir $protected)) {
      Throw-CleanupRefusal "protected_path_overlap" "The common Git directory, linked-worktree admin directory, target, and queue runtime must be disjoint."
    }
  }

  $physicalGitDir = Get-CleanupPhysicalPath $gitDir
  $physicalCommon = Get-CleanupPhysicalPath $common
  $physicalQueue = Get-CleanupPhysicalPath $Layout.QueueRoot
  if ((Test-CleanupPhysicalOverlap $physicalTarget $physicalGitDir) -or
      (Test-CleanupPhysicalOverlap $physicalTarget $physicalCommon) -or
      (Test-CleanupPhysicalOverlap $physicalTarget $physicalQueue) -or
      (Test-CleanupPhysicalOverlap $physicalQueue $physicalGitDir) -or
      (Test-CleanupPhysicalOverlap $physicalQueue $physicalCommon)) {
    Throw-CleanupRefusal "physical_protected_path_overlap" "Protected target, queue, and Git paths physically overlap through an alias."
  }

  $worktreeIdentity = Get-CleanupIdentity $target
  $gitDirIdentity = Get-CleanupIdentity $gitDir
  $commonIdentity = Get-CleanupIdentity $common
  if (Test-CleanupIdentityEqual $gitDirIdentity $commonIdentity) {
    Throw-CleanupRefusal "git_directory_identity_alias" "The linked-worktree admin and common Git directories have the same filesystem identity."
  }
  $registrations = Get-CleanupRegistrationSnapshot $common
  $matches = @($registrations | Where-Object {
    try {
      [string]::Equals((Get-CanonicalCleanupPath $_.Path -RequireAbsolute), $target, $script:CleanupComparison)
    } catch {
      $false
    }
  })
  if ($matches.Count -ne 1) {
    Throw-CleanupRefusal "ambiguous_registration" "The exact target did not have exactly one live worktree registration."
  }
  if (-not $script:CleanupIsWindows) {
    # Git selects a worktree by comparing paths with core.ignoreCase. The Git calls pin it
    # false; independently of that, no other registration may equal the target ignoring case.
    $foldedMatches = @($registrations | Where-Object {
      try {
        [string]::Equals((Get-CanonicalCleanupPath $_.Path -RequireAbsolute), $target, [StringComparison]::OrdinalIgnoreCase)
      } catch {
        $false
      }
    })
    if ($foldedMatches.Count -ne 1) {
      Throw-CleanupRefusal "ambiguous_registration" "Another worktree registration's path equals the target's ignoring case; Git could select it instead."
    }
  }
  $registration = $matches[0]
  if ($registration.Bare -or ($ForRemoval -and ($registration.Locked -or $registration.Prunable))) {
    Throw-CleanupRefusal "registration_not_removable" "The exact worktree registration is bare, locked, or prunable."
  }
  if (-not [string]::Equals([string] $registration.Head, $head, [StringComparison]::Ordinal)) {
    Throw-CleanupRefusal "registration_head_mismatch" "The registration HEAD and live HEAD differ."
  }

  $state = [pscustomobject]@{
    PSTypeName = "Acf.WorktreeCleanup.GitState"
    Target = $target
    Head = $head
    GitDir = $gitDir
    CommonGitDir = $common
    Registration = $registration
    WorktreeIdentity = $worktreeIdentity
    WorktreeGitDirIdentity = $gitDirIdentity
    CommonGitDirIdentity = $commonIdentity
    PhysicalTarget = $physicalTarget
    PhysicalPool = $physicalPool
    PhysicalGitDir = $physicalGitDir
    PhysicalCommonGitDir = $physicalCommon
    PhysicalQueue = $physicalQueue
    PoolRoot = $Layout.PoolRoot
    QueueRoot = $Layout.QueueRoot
    MountId = $targetMountId
  }
  Assert-CleanupAdminBinding $state
  return $state
}

function Assert-CleanupAdminBinding {
  # Git's worktree removal (and its pruning of stale metadata) deletes the linked admin
  # directory (<common>/worktrees/<id>) that Git selects by the worktree path its gitdir
  # file names.
  # The admin directory this program inspects is the one the checkout's .git names, so its
  # gitdir file must name this checkout's .git: then both are the same directory. Git writes
  # an absolute path (forward slashes on Windows) or, with worktree.useRelativePaths (Git
  # 2.48+), a path relative to the admin directory; a ".." after a name is not resolved
  # lexically and refuses.
  param([Parameter(Mandatory)] [psobject] $State)

  $admin = [string] $State.GitDir
  $gitdirFile = Join-Path $admin "gitdir"
  try {
    $gitdirAttributes = Get-CleanupAttributes $gitdirFile
    if (($gitdirAttributes -band ([Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY -bor [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT)) -ne 0) {
      Throw-CleanupRefusal "worktree_admin_unbound" "The linked admin directory's gitdir entry is not an ordinary file."
    }
    $named = $script:CleanupUtf8.GetString([IO.File]::ReadAllBytes($gitdirFile)).TrimEnd("`n")
  } catch [Acf.WorktreeCleanup.RefusalException] {
    throw
  } catch {
    Throw-CleanupRefusal "worktree_admin_unbound" ("The linked admin directory's gitdir file could not be read exactly: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  $unbound = "The linked admin directory's gitdir file does not name this worktree's .git, so Git could select a different admin directory to remove."
  $spelling = if ($script:CleanupIsWindows) { $named.Replace("/", "\") } else { $named }
  $nameSeen = $false
  foreach ($component in $spelling.Split($script:CleanupSeparator)) {
    if ($component.Length -eq 0 -or [string]::Equals($component, ".", [StringComparison]::Ordinal)) { continue }
    if ([string]::Equals($component, "..", [StringComparison]::Ordinal)) {
      if ($nameSeen) { Throw-CleanupRefusal "worktree_admin_unbound" $unbound }
      continue
    }
    $nameSeen = $true
  }
  $absolute = if ($script:CleanupIsWindows) { [IO.Path]::IsPathFullyQualified($spelling) } else { $spelling.StartsWith("/", [StringComparison]::Ordinal) }
  if ($absolute -and -not $script:CleanupIsWindows) {
    # Linux: Git writes the absolute path exactly, so any other spelling of it is a hand edit.
    if (-not [string]::Equals($spelling, $State.Target + "/.git", [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "worktree_admin_unbound" $unbound
    }
    return
  }
  $candidate = if ($absolute) { $spelling } else { $admin + $script:CleanupSeparator + $spelling }
  try {
    $resolved = Get-CanonicalCleanupPath $candidate -RequireAbsolute
  } catch {
    Throw-CleanupRefusal "worktree_admin_unbound" $unbound
  }
  if (-not [string]::Equals($resolved, (Join-Path $State.Target ".git"), $script:CleanupComparison)) {
    Throw-CleanupRefusal "worktree_admin_unbound" $unbound
  }
}

function Assert-CleanupMountBoundary {
  # Linux only: cleanup never crosses a mount. A same-filesystem bind mount keeps the
  # source's st_dev (and inode), so the mount ID and the mount-root attribute decide.
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [psobject] $State
  )

  if ($script:CleanupIsWindows) { return }
  try {
    $mount = [Acf.WorktreeCleanup.Native]::GetMountInfo($Path)
  } catch {
    Throw-CleanupRefusal "mount_state_unknown" ("Mount membership could not be established no-follow: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  if ($mount.MountRoot -or [uint64] $mount.MountId -ne [uint64] $State.MountId) {
    $relative = [IO.Path]::GetRelativePath($State.Target, $Path)
    Throw-CleanupRefusal "mount_point_inside_worktree" "A mount point exists inside the submitted worktree: $relative. Cleanup never crosses a mount boundary; unmount it first."
  }
}

function Assert-CleanupAdminTree {
  # `git worktree remove` also deletes the linked admin directory (<common>/worktrees/<id>)
  # recursively, and Git's recursive delete goes through a junction (Windows) or a mount
  # (Linux). The gitdir binding (Assert-CleanupAdminBinding, in the checkout gate) makes this
  # the directory Git selects. Walked no-follow, nothing in it may be a reparse point
  # (Windows), or a mount or a name without an exact spelling (Linux), and on Linux it is not
  # itself a mount. Its other contents are Git's metadata and are not judged.
  param([Parameter(Mandatory)] [psobject] $State)

  $admin = [string] $State.GitDir
  $adminMount = $null
  if (-not $script:CleanupIsWindows) {
    try {
      $adminMount = [Acf.WorktreeCleanup.Native]::GetMountInfo($admin)
      $parentMount = [Acf.WorktreeCleanup.Native]::GetMountInfo([IO.Path]::GetDirectoryName($admin))
    } catch {
      Throw-CleanupRefusal "mount_state_unknown" ("Mount membership of the linked admin directory could not be established no-follow: " + (Limit-CleanupMessage $_.Exception.Message))
    }
    if ($adminMount.MountRoot -or [uint64] $adminMount.MountId -ne [uint64] $parentMount.MountId) {
      Throw-CleanupRefusal "mount_point_in_worktree_admin" "The linked admin directory is itself a mount point; Git would remove it recursively. Unmount it first."
    }
  }

  $stack = [Collections.Generic.Stack[string]]::new()
  $stack.Push($admin)
  while ($stack.Count -gt 0) {
    $directory = $stack.Pop()
    try {
      $children = @(Get-CleanupDirectoryEntries $directory)
    } catch [Acf.WorktreeCleanup.RefusalException] {
      throw
    } catch {
      Throw-CleanupRefusal "worktree_admin_inventory_failed" "The linked admin directory inventory could not enumerate a directory."
    }
    foreach ($child in $children) {
      if ($script:CleanupIsWindows) {
        try {
          $attributes = Get-CleanupAttributes $child
        } catch {
          Throw-CleanupRefusal "worktree_admin_inventory_failed" ("An entry inside the linked admin directory could not be read no-follow: " + (Limit-CleanupMessage $_.Exception.Message))
        }
        if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
          $relative = [IO.Path]::GetRelativePath($admin, $child)
          Throw-CleanupRefusal "reparse_point_in_worktree_admin" "A reparse point (junction or link) exists inside the linked admin directory: $relative. Git would remove through it; remove it first."
        }
      } else {
        try {
          $attributes = Get-CleanupAttributes $child
          $mount = [Acf.WorktreeCleanup.Native]::GetMountInfo($child)
        } catch {
          Throw-CleanupRefusal "mount_state_unknown" ("Mount membership inside the linked admin directory could not be established no-follow: " + (Limit-CleanupMessage $_.Exception.Message))
        }
        if ($mount.MountRoot -or [uint64] $mount.MountId -ne [uint64] $adminMount.MountId) {
          $relative = [IO.Path]::GetRelativePath($admin, $child)
          Throw-CleanupRefusal "mount_point_in_worktree_admin" "A mount point exists inside the linked admin directory: $relative. Git would remove through it; unmount it first."
        }
      }
      if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0 -and
          ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -eq 0) {
        $stack.Push($child)
      }
    }
  }
  Write-CleanupProgress
}

function ConvertFrom-CleanupNulList {
  param([AllowNull()] [string] $Text)

  if ([string]::IsNullOrEmpty($Text)) {
    return @()
  }
  return @($Text.Split([char]0) | Where-Object { $_.Length -gt 0 })
}

function Test-CleanupGitRelativeWithinRoots {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )

  $value = $Path.Replace("\", "/").TrimEnd("/")
  foreach ($root in $Roots) {
    $relative = [string] $root.Relative
    if ([string]::Equals($value, $relative, $script:CleanupComparison) -or
        $value.StartsWith($relative.TrimEnd("/") + "/", $script:CleanupComparison)) {
      return $true
    }
  }
  return $false
}

function Assert-CleanupGitRelativePath {
  param([Parameter(Mandatory)] [string] $Path)

  if ([string]::IsNullOrEmpty($Path) -or $Path.StartsWith("/", [StringComparison]::Ordinal) -or
      $Path.Contains("\") -or $Path.IndexOf([char]0) -ge 0) {
    Throw-CleanupRefusal "tracked_path_invalid" "Git returned an invalid tracked path during filesystem inventory."
  }
  foreach ($component in $Path.Split("/", [StringSplitOptions]::None)) {
    if ([string]::IsNullOrEmpty($component) -or $component -in @(".", "..")) {
      Throw-CleanupRefusal "tracked_path_invalid" "Git returned an invalid tracked path component during filesystem inventory."
    }
  }
}

function Get-CleanupDirectoryEntries {
  # Windows: .NET enumeration. Linux: exact names from the no-follow directory descriptor; a
  # name with no lossless spelling refuses (unrepresentable_entry_name) instead of decoding to
  # a name another entry may share.
  param([Parameter(Mandatory)] [string] $Directory)

  if ($script:CleanupIsWindows) {
    return @([IO.Directory]::EnumerateFileSystemEntries($Directory) | Sort-Object -CaseSensitive)
  }
  try {
    return @([Acf.WorktreeCleanup.Native]::ListDirectory($Directory) | Sort-Object -CaseSensitive)
  } catch {
    # PowerShell wraps an exception from a .NET method; surface the native refusal itself.
    $inner = $_.Exception
    while ($null -ne $inner -and $inner -isnot [Acf.WorktreeCleanup.RefusalException]) { $inner = $inner.InnerException }
    if ($null -ne $inner) { Throw-CleanupRefusal $inner.ReasonCode $inner.Message }
    throw
  }
}

function Assert-CleanupFilesystemResiduals {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [string[]] $TrackedPaths
  )

  $tracked = [Collections.Generic.HashSet[string]]::new($script:CleanupComparer)
  $ancestors = [Collections.Generic.HashSet[string]]::new($script:CleanupComparer)
  $observedCount = 0
  foreach ($raw in $TrackedPaths) {
    $relative = $raw.Replace("\", "/").TrimEnd("/")
    Assert-CleanupGitRelativePath $relative
    [void] $tracked.Add($relative)
    $cursor = $relative
    while ($cursor.Contains("/")) {
      $cursor = $cursor.Substring(0, $cursor.LastIndexOf("/", [StringComparison]::Ordinal))
      [void] $ancestors.Add($cursor)
    }
  }

  $stack = [Collections.Generic.Stack[string]]::new()
  $stack.Push($State.Target)
  while ($stack.Count -gt 0) {
    $directory = $stack.Pop()
    Assert-CleanupCaseInsensitiveDirectory $directory
    try {
      $children = @(Get-CleanupDirectoryEntries $directory)
    } catch [Acf.WorktreeCleanup.RefusalException] {
      throw
    } catch {
      Throw-CleanupRefusal "filesystem_inventory_failed" "The worktree metadata inventory could not enumerate an ordinary directory."
    }
    foreach ($child in $children) {
      $path = Get-CanonicalCleanupPath $child -RequireAbsolute
      if (-not (Test-CleanupPathWithin $path $State.Target)) {
        Throw-CleanupRefusal "filesystem_inventory_escape" "A filesystem entry escaped the exact worktree during metadata inventory."
      }
      $relative = [IO.Path]::GetRelativePath($State.Target, $path).Replace("\", "/")
      $attributes = Get-CleanupAttributes $path
      $isDirectory = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0
      $isReparse = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0
      Assert-CleanupMountBoundary $path $State
      if ($isDirectory -and -not $isReparse) {
        Assert-CleanupCaseInsensitiveDirectory $path
      }
      $observedCount++
      if (($observedCount -band 255) -eq 0) { Write-CleanupProgress }

      if ([string]::Equals($relative, ".git", $script:CleanupComparison)) {
        if ($isDirectory -or $isReparse) {
          Throw-CleanupRefusal "git_control_path_invalid" "The linked worktree's exact top-level .git control path is not an ordinary file."
        }
        continue
      }

      $underRoot = Test-CleanupGitRelativeWithinRoots $relative $Roots
      $trackedPath = $tracked.Contains($relative)
      $trackedAncestor = $ancestors.Contains($relative)
      if (-not $underRoot -and -not $trackedPath -and -not $trackedAncestor) {
        Throw-CleanupRefusal "unknown_filesystem_residual" "Filesystem metadata revealed an unknown residual outside tracked paths and submitted generated roots: $relative. If it is an immediate child of the worktree root and is an owner-created, disposable, reconstructible link you intend to destroy, unlink it alone with scripts/unlink-root-link.ps1 -LinkName <that component>, then resubmit cleanup; otherwise resolve it before resubmitting."
      }

      if ($isReparse) {
        if ($trackedAncestor) {
          Throw-CleanupRefusal "tracked_ancestor_reparse" "A tracked-path ancestor is a reparse point."
        }
        continue
      }
      if ($isDirectory) {
        if ($trackedPath -and -not $trackedAncestor -and -not $underRoot) {
          Throw-CleanupRefusal "tracked_path_type_changed" "A tracked non-Gitlink path is unexpectedly a directory."
        }
        $stack.Push($path)
        continue
      }
      if ($trackedAncestor) {
        Throw-CleanupRefusal "tracked_ancestor_not_directory" "A tracked-path ancestor is not an ordinary directory."
      }
    }
  }
  Write-CleanupProgress
}

function Assert-CleanupWorktreeContent {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )

  $status = Invoke-CleanupGit -Arguments @(
    "-C", $State.Target, "status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=none"
  ) -ReadOnly
  if ($status.ExitCode -ne 0) {
    Throw-CleanupRefusal "status_unavailable" (Limit-CleanupMessage $status.Stderr)
  }
  if ($status.Stdout.Length -ne 0) {
    Throw-CleanupRefusal "worktree_dirty" "The worktree has modified, staged, conflicted, or ordinary-untracked content."
  }

  $flagResult = Invoke-CleanupGit -Arguments @("-C", $State.Target, "ls-files", "-v", "-z") -ReadOnly
  if ($flagResult.ExitCode -ne 0) {
    Throw-CleanupRefusal "tracked_flag_scan_failed" (Limit-CleanupMessage $flagResult.Stderr)
  }
  foreach ($entry in (ConvertFrom-CleanupNulList $flagResult.Stdout)) {
    if ($entry.Length -lt 3 -or $entry[1] -ne " ") {
      Throw-CleanupRefusal "tracked_flag_invalid" "Git returned malformed tracked-flag output."
    }
    $tag = [char] $entry[0]
    if ($tag -ceq "S") {
      Throw-CleanupRefusal "skip_worktree_present" "A tracked path is marked skip-worktree."
    }
    if ([char]::IsLower($tag)) {
      Throw-CleanupRefusal "assume_unchanged_present" "A tracked path is marked assume-unchanged."
    }
  }

  $trackedResult = Invoke-CleanupGit -Arguments @("-C", $State.Target, "ls-files", "-z") -ReadOnly
  if ($trackedResult.ExitCode -ne 0) {
    Throw-CleanupRefusal "tracked_scan_failed" (Limit-CleanupMessage $trackedResult.Stderr)
  }
  $trackedPaths = @(ConvertFrom-CleanupNulList $trackedResult.Stdout)
  foreach ($tracked in $trackedPaths) {
    if (Test-CleanupGitRelativeWithinRoots $tracked $Roots) {
      Throw-CleanupRefusal "tracked_under_generated_root" "A tracked path exists at or beneath a submitted generated root."
    }
  }

  $stageResult = Invoke-CleanupGit -Arguments @("-C", $State.Target, "ls-files", "-s", "-z") -ReadOnly
  if ($stageResult.ExitCode -ne 0) {
    Throw-CleanupRefusal "gitlink_scan_failed" (Limit-CleanupMessage $stageResult.Stderr)
  }
  foreach ($entry in (ConvertFrom-CleanupNulList $stageResult.Stdout)) {
    if ($entry.StartsWith("160000 ", [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "gitlink_present" "A Gitlink/submodule entry is present in the worktree."
    }
  }

  foreach ($root in $Roots) {
    $ignored = Invoke-CleanupGit -Arguments @("-C", $State.Target, "check-ignore", "-q", "--no-index", "--", $root.Relative) -ReadOnly
    if ($ignored.ExitCode -ne 0) {
      $directoryForm = Invoke-CleanupGit -Arguments @("-C", $State.Target, "check-ignore", "-q", "--no-index", "--", ($root.Relative + "/")) -ReadOnly
      if ($directoryForm.ExitCode -ne 0) {
        Throw-CleanupRefusal "generated_root_not_ignored" "A submitted generated root does not match the live ignore rules: $($root.Relative)"
      }
    }
  }

  $ignoredResult = Invoke-CleanupGit -Arguments @(
    "-C", $State.Target, "status", "--ignored=matching", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=none"
  ) -ReadOnly
  if ($ignoredResult.ExitCode -ne 0) {
    Throw-CleanupRefusal "ignored_scan_failed" (Limit-CleanupMessage $ignoredResult.Stderr)
  }
  foreach ($entry in (ConvertFrom-CleanupNulList $ignoredResult.Stdout)) {
    if ($entry.Length -lt 4 -or -not $entry.StartsWith("!! ", [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "worktree_dirty" "Unexpected ordinary status appeared during the ignored-residual scan."
    }
    $relative = $entry.Substring(3).TrimEnd("/")
    if (-not (Test-CleanupGitRelativeWithinRoots $relative $Roots)) {
      Throw-CleanupRefusal "unknown_ignored_residual" "Ignored residual content exists outside the submitted generated roots."
    }
  }

  Assert-CleanupFilesystemResiduals $State $Roots $trackedPaths
}

function Get-CleanupExpectedTreeProof {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [string] $TargetPath
  )

  $relative = [IO.Path]::GetRelativePath($State.Target, $TargetPath).Replace("\", "/")
  Assert-CleanupGitRelativePath $relative
  if ($relative -eq "." -or $relative.StartsWith("../", [StringComparison]::Ordinal) -or
      [string]::Equals($relative, ".git", [StringComparison]::OrdinalIgnoreCase) -or
      $relative.StartsWith(".git/", [StringComparison]::OrdinalIgnoreCase)) {
    Throw-CleanupRefusal "tracked_tree_target_control" "A tracked-tree target cannot be the worktree root or Git control path."
  }

  $headResult = Invoke-CleanupGit -Arguments @(
    "-C", $State.Target, "rev-parse", "--verify", "HEAD^{commit}"
  ) -ReadOnly
  if ($headResult.ExitCode -ne 0 -or
      -not [string]::Equals($headResult.Stdout.TrimEnd("`r", "`n"), $State.Head, [StringComparison]::Ordinal)) {
    Throw-CleanupRefusal "head_changed" "Live HEAD changed while proving a tracked-tree link target."
  }

  $result = Invoke-CleanupGit -Arguments @(
    "--literal-pathspecs", "-C", $State.Target,
    "ls-tree", "--full-tree", "-z", $State.Head, "--", $relative
  ) -ReadOnly
  if ($result.ExitCode -ne 0) {
    Throw-CleanupRefusal "tracked_tree_proof_failed" ("Git could not prove the tracked-tree link target: " + (Limit-CleanupMessage $result.Stderr))
  }
  $records = @(ConvertFrom-CleanupNulList $result.Stdout)
  if ($records.Count -ne 1) {
    Throw-CleanupRefusal "tracked_tree_not_exact" "A link target is not exactly one immutable-HEAD Git tree entry."
  }
  $record = [string] $records[0]
  $separator = $record.IndexOf([char]9)
  if ($separator -le 0) {
    Throw-CleanupRefusal "tracked_tree_proof_invalid" "Git returned malformed NUL-safe tree proof."
  }
  $header = $record.Substring(0, $separator).Split(" ", [StringSplitOptions]::RemoveEmptyEntries)
  $path = $record.Substring($separator + 1)
  if ($header.Count -ne 3 -or $header[0] -cne "040000" -or $header[1] -cne "tree" -or
      $header[2] -notmatch "^[0-9a-f]{40,128}$" -or $path -cne $relative) {
    Throw-CleanupRefusal "tracked_tree_not_exact" "A link target is not a path-identical 040000 tree at immutable ExpectedHead."
  }
  return [pscustomobject]@{
    Path = $path
    Mode = [string] $header[0]
    Type = [string] $header[1]
    ObjectId = [string] $header[2]
  }
}

function Assert-CleanupDanglingSourceSupported {
  param(
    [Parameter(Mandatory)] [uint32] $Attributes,
    [Parameter(Mandatory)] [string] $Kind
  )

  if (-not $script:CleanupIsWindows) {
    # A Linux symbolic link carries no directory bit of its own, and an absent target
    # cannot show one; unlinking it never touches the target.
    if ($Kind -cne "symbolic_link") {
      Throw-CleanupRefusal "dangling_source_unsupported" "Only a Linux symbolic-link source may use dangling generated-root classification."
    }
    return
  }
  if (($Attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -or $Kind -cne "mount_point") {
    Throw-CleanupRefusal "dangling_source_unsupported" "Only a directory mount-point/junction source may use dangling generated-root classification."
  }
}

function Assert-CleanupLinuxLinkTargetSpelling {
  # The kernel resolves a symbolic-link target byte for byte, one component at a time.
  # Lexical normalization from the link's proved no-follow parent matches that walk only
  # when every ".." comes before the first name (a ".." after a name would act on whatever
  # that name resolves to) and no character is reinterpreted (PowerShell paths treat "\" as
  # a separator; Linux does not). Any other target refuses rather than being classified.
  # Components compare ordinally: a linguistic comparison equates a name made only of
  # ignorable characters (U+200B, U+00AD) with "".
  param([Parameter(Mandatory)] [string] $Target)

  if ($Target.Contains("\")) {
    Throw-CleanupRefusal "link_target_spelling_unsupported" "A symbolic-link target contains a backslash, an ordinary character on Linux; it is not classified."
  }
  $nameSeen = $false
  foreach ($component in $Target.Split("/")) {
    if ($component.Length -eq 0 -or [string]::Equals($component, ".", [StringComparison]::Ordinal)) { continue }
    if ([string]::Equals($component, "..", [StringComparison]::Ordinal)) {
      if ($nameSeen) {
        Throw-CleanupRefusal "link_target_spelling_unsupported" "A symbolic-link target has '..' after a name, which the kernel applies to what that name resolves to; it is not classified lexically."
      }
      continue
    }
    $nameSeen = $true
  }
}

function Resolve-CleanupReparseTarget {
  param(
    [Parameter(Mandatory)] [string] $LinkPath,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [psobject] $State,
    [AllowNull()] [Collections.Generic.Dictionary[string, object]] $ExpectedTreeCache,
    [AllowNull()] [Collections.Generic.Dictionary[string, object]] $RootStateCache,
    [AllowNull()] [Collections.Generic.Dictionary[string, object]] $DanglingPrefixCache
  )

  $sourceContainers = @($Roots | Where-Object { Test-CleanupPathWithin $LinkPath $_.Path -AllowEqual })
  if ($sourceContainers.Count -ne 1 -or
      [string]::Equals($LinkPath, $sourceContainers[0].Path, $script:CleanupComparison)) {
    Throw-CleanupRefusal "reparse_source_scope_invalid" "A recognized link source must be strictly below exactly one submitted generated root."
  }
  $sourceAttributes = Get-CleanupAttributes $LinkPath
  if (($sourceAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -eq 0) {
    Throw-CleanupRefusal "reparse_source_changed" "A planned link source is no longer a reparse point."
  }

  try {
    $data = [Acf.WorktreeCleanup.Native]::GetReparseData($LinkPath)
  } catch {
    Throw-CleanupRefusal "reparse_metadata_invalid" ("Reparse metadata could not be read safely: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  if ($data.Kind -eq "unknown" -or [string]::IsNullOrEmpty($data.Target)) {
    Throw-CleanupRefusal "reparse_type_unknown" "An unknown reparse type exists beneath a submitted generated root."
  }

  $raw = [string] $data.Target
  if (-not $script:CleanupIsWindows) {
    Assert-CleanupLinuxLinkTargetSpelling $raw
  }
  if ($data.Relative) {
    $candidate = Join-Path ([IO.Path]::GetDirectoryName($LinkPath)) $raw
  } else {
    if ($raw.StartsWith("\??\UNC\", [StringComparison]::OrdinalIgnoreCase)) {
      Throw-CleanupRefusal "reparse_target_escape" "A reparse target uses UNC syntax."
    }
    if ($raw.StartsWith("\??\", [StringComparison]::Ordinal)) {
      $raw = $raw.Substring(4)
    }
    if ($raw.StartsWith("\\?\", [StringComparison]::Ordinal)) {
      $raw = $raw.Substring(4)
    }
    $candidate = $raw
  }

  try {
    $resolved = Get-CanonicalCleanupPath $candidate -RequireAbsolute
  } catch [Acf.WorktreeCleanup.RefusalException] {
    Throw-CleanupRefusal "reparse_target_unknown" "A reparse target could not be normalized as a local path."
  }
  if ([string]::Equals($resolved, $State.Target, $script:CleanupComparison)) {
    Throw-CleanupRefusal "tracked_tree_target_control" "A tracked-tree target cannot be the worktree root or Git control path."
  }
  if (-not (Test-CleanupPathWithin $resolved $State.Target)) {
    Throw-CleanupRefusal "reparse_target_escape" "A reparse target escapes the submitted worktree."
  }
  # Normalization drops a trailing "/" or "/.", but the kernel then resolves a Linux target
  # only to a directory: "file/" names nothing. A present generated-root target so spelled
  # must be an ordinary directory (the tracked-tree class requires one anyway; absence is
  # the dangling class).
  $lastComponent = $raw.Substring($raw.LastIndexOf("/") + 1)
  $directoryRequired = -not $script:CleanupIsWindows -and
    ($lastComponent.Length -eq 0 -or [string]::Equals($lastComponent, ".", [StringComparison]::Ordinal))

  $containers = @($Roots | Where-Object { Test-CleanupPathWithin $resolved $_.Path -AllowEqual })
  if ($containers.Count -gt 1) {
    Throw-CleanupRefusal "reparse_target_ambiguous_root" "A reparse target lies in more than one submitted generated root."
  }
  if ($containers.Count -eq 1) {
    $containingRoot = $containers[0]
    Assert-CleanupPathChainNoReparse $State.Target ([IO.Path]::GetDirectoryName($containingRoot.Path))
    $containingRootState = $null
    if ($null -ne $RootStateCache -and $RootStateCache.ContainsKey([string] $containingRoot.Relative)) {
      $containingRootState = $RootStateCache[[string] $containingRoot.Relative]
    } else {
      $containingRootState = Get-CleanupGeneratedRootState $containingRoot
    }

    if ([string]::Equals($resolved, $containingRoot.Path, $script:CleanupComparison)) {
      $currentRootState = Get-CleanupGeneratedRootState $containingRoot
      if (-not $currentRootState.Present) {
        Throw-CleanupRefusal "dangling_target_root_equal" "A dangling target cannot equal a submitted generated root."
      }
      if (-not (Test-CleanupGeneratedRootStateExact $currentRootState $containingRootState)) {
        Throw-CleanupRefusal "generated_root_changed" "A generated-root target changed during component-wise observation."
      }
    } else {
      if (-not $containingRootState.Present) {
        Throw-CleanupRefusal "dangling_containing_root_absent" "A target's containing generated root is absent."
      }
      Assert-CleanupDanglingTargetSyntax $State $resolved
      $observation = Get-CleanupDanglingTargetProof $State $containingRoot $containingRootState $resolved $DanglingPrefixCache
      if ($observation.TargetState -ceq "absent") {
        Assert-CleanupDanglingSourceSupported $sourceAttributes $data.Kind
        $finalObservation = Get-CleanupDanglingTargetProof $State $containingRoot $containingRootState $resolved $null
        if ($finalObservation.TargetState -cne "absent" -or
            -not (Test-CleanupDanglingTargetProofExact $observation.Proof $finalObservation.Proof)) {
          Throw-CleanupRefusal "dangling_target_appeared" "The dangling target's component-wise absence proof changed before classification completed."
        }
        return [pscustomobject]@{
          Tag = [uint32] $data.Tag
          Kind = [string] $data.Kind
          Target = $resolved
          TargetClass = "dangling_generated_root_target"
          ContainingRoot = [string] $containingRoot.Relative
          TargetKind = $null
          TargetAttributes = $null
          TargetIdentity = $null
          TargetPhysical = $null
          FollowedTargetPhysical = $null
          ExpectedHeadMode = $null
          ExpectedHeadType = $null
          ExpectedHeadTreeOid = $null
          ExpectedHeadPath = $null
          DanglingProof = $observation.Proof
        }
      }
      if ($observation.TargetState -cne "present") {
        Throw-CleanupRefusal "reparse_target_state_invalid" "Component-wise target observation returned an unsupported state."
      }
    }

    Assert-CleanupPathChainNoReparse $containingRoot.Path $resolved
    if ($directoryRequired) {
      $finalAttributes = Get-CleanupAttributes $resolved
      if (($finalAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -or
          ($finalAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
        Throw-CleanupRefusal "link_target_spelling_unsupported" "A symbolic-link target ends in a separator but does not name an ordinary directory, so the kernel cannot resolve it; it is not classified."
      }
    }
    return [pscustomobject]@{
      Tag = [uint32] $data.Tag
      Kind = [string] $data.Kind
      Target = $resolved
      TargetClass = "generated_root_target"
      ContainingRoot = [string] $containingRoot.Relative
      TargetKind = $null
      TargetAttributes = $null
      TargetIdentity = $null
      TargetPhysical = $null
      FollowedTargetPhysical = $null
      ExpectedHeadMode = $null
      ExpectedHeadType = $null
      ExpectedHeadTreeOid = $null
      ExpectedHeadPath = $null
      DanglingProof = $null
    }
  }

  if ($script:CleanupIsWindows) {
    if (($sourceAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -or
        $data.Kind -notin @("mount_point", "symbolic_link")) {
      Throw-CleanupRefusal "tracked_tree_link_not_directory" "Only a recognized directory symlink or junction may target a tracked tree."
    }
  } elseif ($data.Kind -cne "symbolic_link") {
    # A Linux symbolic link has no directory bit; the target below must still prove to be
    # an existing ordinary tracked directory.
    Throw-CleanupRefusal "tracked_tree_link_not_directory" "Only a recognized Linux symbolic link may target a tracked tree."
  }
  $relative = [IO.Path]::GetRelativePath($State.Target, $resolved).Replace("\", "/")
  if ($relative -eq "." -or [string]::Equals($relative, ".git", [StringComparison]::OrdinalIgnoreCase) -or
      $relative.StartsWith(".git/", [StringComparison]::OrdinalIgnoreCase)) {
    Throw-CleanupRefusal "tracked_tree_target_control" "A tracked-tree target cannot be the worktree root or Git control path."
  }
  foreach ($protected in @($State.GitDir, $State.CommonGitDir, $State.QueueRoot)) {
    if (Test-CleanupPathsOverlap $resolved $protected) {
      Throw-CleanupRefusal "tracked_tree_target_protected" "A tracked-tree target overlaps protected Git or queue state."
    }
  }
  $targetParent = [IO.Path]::GetDirectoryName($resolved)
  try {
    Assert-CleanupPathChainNoReparse $State.Target $targetParent
  } catch [Acf.WorktreeCleanup.RefusalException] {
    throw
  } catch {
    $nativeError = Get-CleanupNativeErrorCode $_.Exception
    if ($nativeError -in @(2, 3)) {
      Throw-CleanupRefusal "dangling_target_outside_roots" "A target outside submitted roots is absent and cannot receive dangling classification."
    }
    Throw-CleanupRefusal "tracked_tree_target_inaccessible" ("A tracked-tree target prefix could not be proved safely: " + (Limit-CleanupMessage $_.Exception.Message))
  }
  if (-not (Test-CleanupPathExists $resolved)) {
    Throw-CleanupRefusal "dangling_target_outside_roots" "A target outside submitted roots is absent and cannot receive dangling classification."
  }
  Assert-CleanupPathChainNoReparse $State.Target $resolved
  $targetAttributes = Get-CleanupAttributes $resolved
  if (($targetAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -or
      ($targetAttributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
    Throw-CleanupRefusal "tracked_tree_target_not_ordinary" "A tracked-tree target must be an existing ordinary directory."
  }
  $targetPhysical = Get-CleanupPhysicalPath $resolved
  $followedPhysical = Get-CleanupPhysicalPath $LinkPath -FollowReparse
  if (-not (Test-CleanupPhysicalWithin $targetPhysical $State.PhysicalTarget) -or
      [string]::Equals($targetPhysical, $State.PhysicalTarget, $script:CleanupComparison) -or
      [string]::Equals($targetPhysical, $State.PhysicalPool, $script:CleanupComparison)) {
    Throw-CleanupRefusal "tracked_tree_target_physical_escape" "A tracked-tree target is not physically and strictly beneath the exact worktree."
  }
  foreach ($protected in @($State.PhysicalGitDir, $State.PhysicalCommonGitDir, $State.PhysicalQueue)) {
    if (Test-CleanupPhysicalOverlap $targetPhysical $protected) {
      Throw-CleanupRefusal "tracked_tree_target_physical_protected" "A tracked-tree target physically aliases protected Git or queue state."
    }
  }
  if (-not [string]::Equals($followedPhysical, $targetPhysical, $script:CleanupComparison)) {
    Throw-CleanupRefusal "tracked_tree_target_physical_mismatch" "Following the source link did not resolve to the normalized target's exact physical directory."
  }

  $proof = $null
  if ($null -ne $ExpectedTreeCache -and $ExpectedTreeCache.ContainsKey($resolved)) {
    $proof = $ExpectedTreeCache[$resolved]
  } else {
    $proof = Get-CleanupExpectedTreeProof $State $resolved
    if ($null -ne $ExpectedTreeCache) {
      $ExpectedTreeCache.Add($resolved, $proof)
    }
  }
  return [pscustomobject]@{
    Tag = [uint32] $data.Tag
    Kind = [string] $data.Kind
    Target = $resolved
    TargetClass = "tracked_tree_target"
    ContainingRoot = $null
    TargetKind = "directory"
    TargetAttributes = [uint32] $targetAttributes
    TargetIdentity = Get-CleanupIdentity $resolved
    TargetPhysical = $targetPhysical
    FollowedTargetPhysical = $followedPhysical
    ExpectedHeadMode = $proof.Mode
    ExpectedHeadType = $proof.Type
    ExpectedHeadTreeOid = $proof.ObjectId
    ExpectedHeadPath = $proof.Path
    DanglingProof = $null
  }
}

function Get-CleanupInventorySha256 {
  param(
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $RootState,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Entries
  )

  $sha = [Security.Cryptography.SHA256]::Create()
  $stream = [Security.Cryptography.CryptoStream]::new(
    [IO.Stream]::Null,
    $sha,
    [Security.Cryptography.CryptoStreamMode]::Write,
    $true
  )
  try {
    $writer = [Text.Json.Utf8JsonWriter]::new($stream)
    try {
      $writer.WriteStartObject()
      $writer.WriteNumber("inventory_version", $script:CleanupInventoryVersion)
      $writer.WriteStartArray("roots")
      foreach ($root in $RootState) {
        $writer.WriteStartObject()
        $writer.WriteString("path", [string] $root.Path)
        $writer.WriteBoolean("present", [bool] $root.Present)
        if ($null -eq $root.Identity) {
          $writer.WriteNull("volume_serial")
          $writer.WriteNull("file_id")
          $writer.WriteNull("attributes")
          $writer.WriteNull("physical")
          $writer.WriteNull("dos")
        } else {
          $writer.WriteString("volume_serial", [string] $root.Identity.VolumeSerial)
          $writer.WriteString("file_id", [string] $root.Identity.FileId)
          $writer.WriteNumber("attributes", [uint32] $root.Attributes)
          $writer.WriteString("physical", [string] $root.PhysicalPath)
          $writer.WriteString("dos", [string] $root.DosPath)
        }
        $writer.WriteEndObject()
      }
      $writer.WriteEndArray()
      $writer.WriteStartArray("entries")
      foreach ($entry in $Entries) {
        $writer.WriteStartObject()
        $writer.WriteString("worktree_relative", [string] $entry.WorktreeRelative)
        $writer.WriteString("root", [string] $entry.RootRelative)
        $writer.WriteString("root_relative", [string] $entry.EntryRelative)
        $writer.WriteString("kind", [string] $entry.Kind)
        $writer.WriteString("volume_serial", [string] $entry.Identity.VolumeSerial)
        $writer.WriteString("file_id", [string] $entry.Identity.FileId)
        $writer.WriteNumber("attributes", [uint32] $entry.Attributes)
        if ($entry.Reparse) {
          $writer.WriteStartObject("reparse")
          $writer.WriteNumber("tag", [uint32] $entry.ReparseTag)
          $writer.WriteString("kind", [string] $entry.ReparseKind)
          $writer.WriteString("target", [string] $entry.ReparseTarget)
          $writer.WriteString("target_class", [string] $entry.ReparseTargetClass)
          switch -CaseSensitive ($entry.ReparseTargetClass) {
            "generated_root_target" {
              if ($null -ne $entry.ReparseDanglingProof) {
                Throw-CleanupRefusal "reparse_target_class_invalid" "A generated-root link carried dangling-target proof."
              }
              $writer.WriteString("containing_root", [string] $entry.ReparseContainingRoot)
              break
            }
            "dangling_generated_root_target" {
              $proof = $entry.ReparseDanglingProof
              if ($null -eq $proof -or $proof.TargetState -cne "absent" -or
                  $null -eq $proof.ContainingRoot -or -not $proof.ContainingRoot.Present -or
                  $null -eq $proof.DeepestExistingPrefix -or [string]::IsNullOrEmpty($proof.FirstMissingRelative)) {
                Throw-CleanupRefusal "dangling_proof_invalid" "A dangling generated-root link lacks its exact absent root/prefix proof."
              }
              if ($entry.ReparseContainingRoot -cne $proof.ContainingRoot.Path) {
                Throw-CleanupRefusal "dangling_proof_invalid" "A dangling generated-root link's containing-root fields disagree."
              }
              $writer.WriteString("target_state", "absent")
              $writer.WriteString("containing_root", [string] $entry.ReparseContainingRoot)
              $writer.WriteBoolean("containing_root_present", $true)
              $writer.WriteNumber("containing_root_attributes", [uint32] $proof.ContainingRoot.Attributes)
              $writer.WriteString("containing_root_volume_serial", [string] $proof.ContainingRoot.Identity.VolumeSerial)
              $writer.WriteString("containing_root_file_id", [string] $proof.ContainingRoot.Identity.FileId)
              $writer.WriteString("containing_root_physical", [string] $proof.ContainingRoot.PhysicalPath)
              $writer.WriteString("containing_root_dos", [string] $proof.ContainingRoot.DosPath)
              $writer.WriteString("deepest_existing_prefix", [string] $proof.DeepestExistingPrefix.WorktreeRelative)
              $writer.WriteString("first_missing", [string] $proof.FirstMissingRelative)
              $writer.WriteString("first_missing_component", [string] $proof.FirstMissingComponent)
              $writer.WriteStartArray("existing_prefix_deepest_first")
              $node = $proof.DeepestExistingPrefix
              while ($null -ne $node) {
                $writer.WriteStartObject()
                $writer.WriteString("path", [string] $node.WorktreeRelative)
                if ($null -eq $node.Parent) {
                  $writer.WriteNull("parent")
                } else {
                  $writer.WriteString("parent", [string] $node.Parent.WorktreeRelative)
                }
                $writer.WriteNumber("attributes", [uint32] $node.Attributes)
                $writer.WriteString("volume_serial", [string] $node.Identity.VolumeSerial)
                $writer.WriteString("file_id", [string] $node.Identity.FileId)
                $writer.WriteString("physical", [string] $node.PhysicalPath)
                $writer.WriteString("dos", [string] $node.DosPath)
                $writer.WriteEndObject()
                $node = $node.Parent
              }
              $writer.WriteEndArray()
              break
            }
            "tracked_tree_target" {
              if ($null -ne $entry.ReparseDanglingProof) {
                Throw-CleanupRefusal "reparse_target_class_invalid" "A tracked-tree link carried dangling-target proof."
              }
              $writer.WriteString("target_kind", [string] $entry.ReparseTargetKind)
              $writer.WriteNumber("target_attributes", [uint32] $entry.ReparseTargetAttributes)
              $writer.WriteString("target_volume_serial", [string] $entry.ReparseTargetIdentity.VolumeSerial)
              $writer.WriteString("target_file_id", [string] $entry.ReparseTargetIdentity.FileId)
              $writer.WriteString("target_physical", [string] $entry.ReparseTargetPhysical)
              $writer.WriteString("followed_target_physical", [string] $entry.ReparseFollowedTargetPhysical)
              $writer.WriteString("expected_head_mode", [string] $entry.ReparseExpectedHeadMode)
              $writer.WriteString("expected_head_type", [string] $entry.ReparseExpectedHeadType)
              $writer.WriteString("expected_head_tree_oid", [string] $entry.ReparseExpectedHeadTreeOid)
              $writer.WriteString("expected_head_path", [string] $entry.ReparseExpectedHeadPath)
              break
            }
            default {
              Throw-CleanupRefusal "reparse_target_class_invalid" "A planned reparse target class is unsupported."
            }
          }
          $writer.WriteEndObject()
        } else {
          $writer.WriteNull("reparse")
        }
        $writer.WriteEndObject()
      }
      $writer.WriteEndArray()
      $writer.WriteEndObject()
      $writer.Flush()
    } finally {
      $writer.Dispose()
    }
    $stream.FlushFinalBlock()
    return [Convert]::ToHexString($sha.Hash).ToLowerInvariant()
  } finally {
    $stream.Dispose()
    $sha.Dispose()
  }
}

function New-CleanupDeletionPlan {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )

  Assert-CleanupGeneratedRootCoordinates $State $Roots
  $entries = [Collections.Generic.List[Acf.WorktreeCleanup.DeletePlanEntry]]::new()
  $rootState = [Collections.Generic.List[Acf.WorktreeCleanup.GeneratedRootState]]::new()
  $treeProofCache = [Collections.Generic.Dictionary[string, object]]::new($script:CleanupComparer)
  $rootStateCache = [Collections.Generic.Dictionary[string, object]]::new($script:CleanupComparer)
  $danglingPrefixCache = [Collections.Generic.Dictionary[string, object]]::new($script:CleanupComparer)
  foreach ($root in $Roots) {
    $observedRoot = Get-CleanupGeneratedRootState $root
    $rootState.Add($observedRoot)
    $rootStateCache.Add([string] $root.Relative, $observedRoot)
    Write-CleanupProgress
  }

  foreach ($root in $Roots) {
    $observedRoot = $rootStateCache[[string] $root.Relative]
    if (-not $observedRoot.Present) { continue }
    Assert-CleanupPathChainNoReparse $State.Target ([IO.Path]::GetDirectoryName($root.Path))
    $stack = [Collections.Generic.Stack[object]]::new()
    $stack.Push([pscustomobject]@{
      Path = $root.Path
      RootPath = $root.Path
      RootRelative = $root.Relative
      Depth = 0
      Parent = $null
      IsRoot = $true
    })

    while ($stack.Count -gt 0) {
      $item = $stack.Pop()
      $attributes = Get-CleanupAttributes $item.Path
      $directory = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0
      $reparse = ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0
      if (($attributes -band [uint32] [IO.FileAttributes]::ReadOnly) -ne 0) {
        Throw-CleanupRefusal "generated_entry_read_only" "A submitted generated-root entry is read-only; no generated root was deleted."
      }
      Assert-CleanupMountBoundary $item.Path $State
      $identity = Get-CleanupIdentity $item.Path
      if ($directory) { Assert-CleanupCaseInsensitiveDirectory $item.Path }

      $reparseInfo = $null
      if ($reparse) {
        if ($item.IsRoot) {
          Throw-CleanupRefusal "generated_root_reparse" "A submitted generated root cannot itself be a reparse point."
        }
        $reparseInfo = Resolve-CleanupReparseTarget $item.Path $Roots $State $treeProofCache $rootStateCache $danglingPrefixCache
      }

      $worktreeRelative = [IO.Path]::GetRelativePath($State.Target, $item.Path).Replace("\", "/")
      $entryRelative = [IO.Path]::GetRelativePath($item.RootPath, $item.Path).Replace("\", "/")
      if ($entryRelative -eq ".") { $entryRelative = "" }
      $kind = if ($reparse -and $directory) { "reparse_directory" } elseif ($reparse) { "reparse_file" } elseif ($directory) { "directory" } else { "file" }

      $entry = [Acf.WorktreeCleanup.DeletePlanEntry]::new()
      $entry.Path = $item.Path
      $entry.RootPath = $item.RootPath
      $entry.RootRelative = $item.RootRelative
      $entry.Depth = [int] $item.Depth
      $entry.Directory = $directory
      $entry.Reparse = $reparse
      $entry.Kind = $kind
      $entry.Attributes = [uint32] $attributes
      $entry.Identity = $identity
      $entry.Parent = $item.Parent
      $entry.WorktreeRelative = $worktreeRelative
      $entry.EntryRelative = $entryRelative
      if ($null -ne $reparseInfo) {
        $entry.ReparseTag = [uint32] $reparseInfo.Tag
        $entry.ReparseKind = [string] $reparseInfo.Kind
        $entry.ReparseTarget = [string] $reparseInfo.Target
        $entry.ReparseTargetClass = [string] $reparseInfo.TargetClass
        switch -CaseSensitive ($reparseInfo.TargetClass) {
          "generated_root_target" {
            $entry.ReparseContainingRoot = $reparseInfo.ContainingRoot
            break
          }
          "dangling_generated_root_target" {
            $entry.ReparseContainingRoot = $reparseInfo.ContainingRoot
            $entry.ReparseDanglingProof = $reparseInfo.DanglingProof
            break
          }
          "tracked_tree_target" {
            $entry.ReparseTargetKind = $reparseInfo.TargetKind
            $entry.ReparseTargetAttributes = [uint32] $reparseInfo.TargetAttributes
            $entry.ReparseTargetIdentity = $reparseInfo.TargetIdentity
            $entry.ReparseTargetPhysical = $reparseInfo.TargetPhysical
            $entry.ReparseFollowedTargetPhysical = $reparseInfo.FollowedTargetPhysical
            $entry.ReparseExpectedHeadMode = $reparseInfo.ExpectedHeadMode
            $entry.ReparseExpectedHeadType = $reparseInfo.ExpectedHeadType
            $entry.ReparseExpectedHeadTreeOid = $reparseInfo.ExpectedHeadTreeOid
            $entry.ReparseExpectedHeadPath = $reparseInfo.ExpectedHeadPath
            break
          }
          default {
            Throw-CleanupRefusal "reparse_target_class_invalid" "A resolved reparse target class is unsupported."
          }
        }
      }
      $entries.Add($entry)

      if (-not $directory -or $reparse) {
        if (($entries.Count -band 255) -eq 0) { Write-CleanupProgress }
        continue
      }

      $children = @(Get-CleanupDirectoryEntries $item.Path)
      foreach ($child in $children) {
        if ([string]::Equals([IO.Path]::GetFileName($child), ".git", [StringComparison]::OrdinalIgnoreCase)) {
          Throw-CleanupRefusal "nested_repository" "A .git control path exists beneath a submitted generated root."
        }
        $childPath = Get-CanonicalCleanupPath $child -RequireAbsolute
        if (-not (Test-CleanupPathWithin $childPath $item.RootPath)) {
          Throw-CleanupRefusal "deletion_scope_escape" "A generated-root entry escaped its submitted root."
        }
        $stack.Push([pscustomobject]@{
          Path = $childPath
          RootPath = $item.RootPath
          RootRelative = $item.RootRelative
          Depth = [int] $item.Depth + 1
          Parent = $entry
          IsRoot = $false
        })
      }
      if (($entries.Count -band 255) -eq 0) { Write-CleanupProgress }
    }
  }
  Write-CleanupProgress

  $rootValues = $rootState.ToArray()
  $entryValues = $entries.ToArray()
  [Array]::Sort($entryValues, [Acf.WorktreeCleanup.DeletePlanInventoryComparer]::new())
  $inventorySha256 = Get-CleanupInventorySha256 $rootValues $entryValues
  [Array]::Sort($entryValues, [Acf.WorktreeCleanup.DeletePlanExecutionComparer]::new())
  return [pscustomobject]@{
    PSTypeName = "Acf.WorktreeCleanup.DeletionPlan"
    Roots = @($Roots)
    RootState = $rootValues
    Entries = $entryValues
    InventoryVersion = $script:CleanupInventoryVersion
    InventorySha256 = $inventorySha256
  }
}

function Assert-CleanupStateIdentities {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $ExpectedState
  )

  if (-not (Test-CleanupIdentityEqual (Get-CleanupIdentity $State.Target) $ExpectedState.WorktreeIdentity) -or
      -not (Test-CleanupIdentityEqual (Get-CleanupIdentity $State.GitDir) $ExpectedState.WorktreeGitDirIdentity) -or
      -not (Test-CleanupIdentityEqual (Get-CleanupIdentity $State.CommonGitDir) $ExpectedState.CommonGitDirIdentity)) {
    Throw-CleanupRefusal "directory_identity_changed" "A protected worktree, admin, or common-Git directory identity changed."
  }
}

function Assert-CleanupGitStateExact {
  param(
    [Parameter(Mandatory)] [psobject] $Current,
    [Parameter(Mandatory)] [psobject] $Expected
  )

  foreach ($name in @(
    "Target", "GitDir", "CommonGitDir", "Head", "PhysicalTarget", "PhysicalPool",
    "PhysicalGitDir", "PhysicalCommonGitDir", "PhysicalQueue", "PoolRoot", "QueueRoot"
  )) {
    if (-not [string]::Equals([string] $Current.$name, [string] $Expected.$name, [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "execution_block_state_changed" "Protected Git/path state changed after the first-entry execution block."
    }
  }
  Assert-CleanupStateIdentities $Current $Expected
  foreach ($name in @("Path", "Head", "Branch")) {
    if (-not [string]::Equals([string] $Current.Registration.$name, [string] $Expected.Registration.$name, [StringComparison]::Ordinal)) {
      Throw-CleanupRefusal "execution_block_registration_changed" "The exact worktree registration changed after the first-entry execution block."
    }
  }
  foreach ($name in @("Bare", "Detached", "Locked", "Prunable")) {
    if ([bool] $Current.Registration.$name -ne [bool] $Expected.Registration.$name) {
      Throw-CleanupRefusal "execution_block_registration_changed" "The exact worktree registration changed after the first-entry execution block."
    }
  }
}

function Test-CleanupRootSpecsExact {
  param(
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Left,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Right
  )

  if ($Left.Count -ne $Right.Count) { return $false }
  for ($index = 0; $index -lt $Left.Count; $index++) {
    if ($Left[$index].Relative -cne $Right[$index].Relative -or $Left[$index].Path -cne $Right[$index].Path) {
      return $false
    }
  }
  return $true
}

function Test-CleanupFullRootStateExact {
  param(
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Left,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Right
  )

  if ($Left.Count -ne $Right.Count) { return $false }
  for ($index = 0; $index -lt $Left.Count; $index++) {
    if (-not (Test-CleanupGeneratedRootStateExact $Left[$index] $Right[$index])) { return $false }
  }
  return $true
}

function Test-CleanupPlanEntryExact {
  param(
    [Parameter(Mandatory)] [psobject] $Left,
    [Parameter(Mandatory)] [psobject] $Right
  )

  foreach ($name in @("Path", "RootPath", "RootRelative", "WorktreeRelative", "EntryRelative", "Kind")) {
    if (-not [string]::Equals([string] $Left.$name, [string] $Right.$name, [StringComparison]::Ordinal)) { return $false }
  }
  if ([int] $Left.Depth -ne [int] $Right.Depth -or
      [bool] $Left.Directory -ne [bool] $Right.Directory -or
      [bool] $Left.Reparse -ne [bool] $Right.Reparse -or
      [uint32] $Left.Attributes -ne [uint32] $Right.Attributes -or
      -not (Test-CleanupIdentityEqual $Left.Identity $Right.Identity)) {
    return $false
  }
  if (-not $Left.Reparse) { return $true }
  foreach ($name in @(
    "ReparseKind", "ReparseTarget", "ReparseTargetClass", "ReparseContainingRoot", "ReparseTargetKind",
    "ReparseTargetPhysical", "ReparseFollowedTargetPhysical", "ReparseExpectedHeadMode", "ReparseExpectedHeadType",
    "ReparseExpectedHeadTreeOid", "ReparseExpectedHeadPath"
  )) {
    if (-not [string]::Equals([string] $Left.$name, [string] $Right.$name, [StringComparison]::Ordinal)) { return $false }
  }
  if ($Left.ReparseTag -ne $Right.ReparseTag -or $Left.ReparseTargetAttributes -ne $Right.ReparseTargetAttributes) { return $false }
  if (($null -eq $Left.ReparseTargetIdentity) -ne ($null -eq $Right.ReparseTargetIdentity)) { return $false }
  if ($null -ne $Left.ReparseTargetIdentity -and -not (Test-CleanupIdentityEqual $Left.ReparseTargetIdentity $Right.ReparseTargetIdentity)) { return $false }
  if (($null -eq $Left.ReparseDanglingProof) -ne ($null -eq $Right.ReparseDanglingProof)) { return $false }
  if ($null -ne $Left.ReparseDanglingProof -and -not (Test-CleanupDanglingTargetProofExact $Left.ReparseDanglingProof $Right.ReparseDanglingProof)) { return $false }
  return $true
}

function Test-CleanupPlanEntryCurrent {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $Plan,
    [Parameter(Mandatory)] [psobject] $Entry
  )

  Assert-CleanupStateIdentities $State $State
  $ancestor = $Entry.Parent
  while ($null -ne $ancestor) {
    $attributes = Get-CleanupAttributes $ancestor.Path
    if ($attributes -ne $ancestor.Attributes -or
        ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -eq 0 -or
        ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0 -or
        -not (Test-CleanupIdentityEqual (Get-CleanupIdentity $ancestor.Path) $ancestor.Identity)) {
      Throw-CleanupRefusal "plan_topology_changed" "Generated-root topology changed after preflight."
    }
    Assert-CleanupCaseInsensitiveDirectory $ancestor.Path
    Assert-CleanupMountBoundary $ancestor.Path $State
    $ancestor = $ancestor.Parent
  }
  $attributes = Get-CleanupAttributes $Entry.Path
  if ($attributes -ne $Entry.Attributes -or -not (Test-CleanupIdentityEqual (Get-CleanupIdentity $Entry.Path) $Entry.Identity)) {
    Throw-CleanupRefusal "plan_entry_changed" "A generated-root entry changed after preflight."
  }
  Assert-CleanupMountBoundary $Entry.Path $State
  if ($Entry.Directory) { Assert-CleanupCaseInsensitiveDirectory $Entry.Path }
  if ($Entry.Reparse) {
    $current = Resolve-CleanupReparseTarget $Entry.Path $Plan.Roots $State
    if ($current.Tag -ne $Entry.ReparseTag -or $current.Kind -cne $Entry.ReparseKind -or
        -not [string]::Equals($current.Target, $Entry.ReparseTarget, [StringComparison]::Ordinal) -or
        $current.TargetClass -cne $Entry.ReparseTargetClass) {
      Throw-CleanupRefusal "reparse_topology_changed" "A reparse link's live topology changed after preflight."
    }
    switch -CaseSensitive ($Entry.ReparseTargetClass) {
      "generated_root_target" {
        if ($current.ContainingRoot -cne $Entry.ReparseContainingRoot -or $null -ne $Entry.ReparseDanglingProof) {
          Throw-CleanupRefusal "reparse_topology_changed" "A generated-root link's containing-root proof changed after preflight."
        }
        break
      }
      "dangling_generated_root_target" {
        if ($current.ContainingRoot -cne $Entry.ReparseContainingRoot -or
            $null -eq $current.DanglingProof -or $null -eq $Entry.ReparseDanglingProof -or
            -not (Test-CleanupDanglingTargetProofExact $current.DanglingProof $Entry.ReparseDanglingProof)) {
          Throw-CleanupRefusal "dangling_topology_changed" "A dangling generated-root link's source/root/prefix/absence proof changed after preflight."
        }
        break
      }
      "tracked_tree_target" {
        if ($null -ne $Entry.ReparseDanglingProof -or
            $current.TargetKind -cne $Entry.ReparseTargetKind -or
            [uint32] $current.TargetAttributes -ne [uint32] $Entry.ReparseTargetAttributes -or
            -not (Test-CleanupIdentityEqual $current.TargetIdentity $Entry.ReparseTargetIdentity) -or
            -not [string]::Equals($current.TargetPhysical, $Entry.ReparseTargetPhysical, [StringComparison]::Ordinal) -or
            -not [string]::Equals($current.FollowedTargetPhysical, $Entry.ReparseFollowedTargetPhysical, [StringComparison]::Ordinal) -or
            $current.ExpectedHeadMode -cne $Entry.ReparseExpectedHeadMode -or
            $current.ExpectedHeadType -cne $Entry.ReparseExpectedHeadType -or
            $current.ExpectedHeadTreeOid -cne $Entry.ReparseExpectedHeadTreeOid -or
            $current.ExpectedHeadPath -cne $Entry.ReparseExpectedHeadPath) {
          Throw-CleanupRefusal "tracked_tree_topology_changed" "A tracked-tree link's immutable target proof changed after preflight."
        }
        break
      }
      default {
        Throw-CleanupRefusal "reparse_target_class_invalid" "A planned reparse target class is unsupported."
      }
    }
  }
}

function Invoke-CleanupDeleteAccessProbe {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $Plan
  )

  for ($index = 0; $index -lt $Plan.Entries.Count; $index++) {
    $entry = $Plan.Entries[$index]
    try {
      Test-CleanupPlanEntryCurrent $State $Plan $entry
      $errorCode = [Acf.WorktreeCleanup.Native]::ProbeDeleteAccess($entry.Path)
      $completed = $index + 1
      if ($errorCode -ne 0 -or ($completed -band 255) -eq 0 -or $completed -eq $Plan.Entries.Count) {
        Write-CleanupProgress -Checkpoint $completed -CheckpointTotal $Plan.Entries.Count
      }
      if ($errorCode -eq 0) { continue }
      $blockClass = Get-CleanupDeleteBlockClass $errorCode
      if ($null -ne $blockClass) {
        $message = if ($blockClass -eq "sharing_violation") { "Windows sharing denied pre-mutation delete access." } else { "Windows access denied pre-mutation delete access." }
        return [pscustomobject]@{ Status = "blocked"; Root = $entry.RootRelative; Class = $blockClass; Message = $message }
      }
      $probeMessage = if ($script:CleanupIsWindows) { "Delete-access preflight failed with Win32 error $errorCode." } else { "Delete-access preflight failed with $(Format-CleanupNativeCode $errorCode); nothing was deleted." }
      return [pscustomobject]@{ Status = "review"; Root = $entry.RootRelative; Class = $null; Message = $probeMessage }
    } catch {
      return [pscustomobject]@{ Status = "review"; Root = $entry.RootRelative; Class = $null; Message = Limit-CleanupMessage $_.Exception.Message }
    }
  }
  return [pscustomobject]@{ Status = "success"; Root = $null; Class = $null; Message = "Delete access is available for the complete plan." }
}

function Invoke-CleanupDeletionPlan {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $Plan,
    [Parameter(Mandatory)] [psobject] $Progress
  )

  for ($index = 0; $index -lt $Plan.Entries.Count; $index++) {
    $entry = $Plan.Entries[$index]
    try {
      Test-CleanupPlanEntryCurrent $State $Plan $entry
      $Progress.AttemptedCount++
      $errorCode = [Acf.WorktreeCleanup.Native]::DeleteExact($entry.Path, $entry.Directory)
      if ($errorCode -eq 0) {
        $Progress.DeletedCount++
        $completed = $index + 1
        if (($completed -band 255) -eq 0 -or $completed -eq $Plan.Entries.Count) {
          Write-CleanupProgress -Checkpoint $completed -CheckpointTotal $Plan.Entries.Count
        }
        continue
      }
      Write-CleanupProgress -Checkpoint ($index + 1) -CheckpointTotal $Plan.Entries.Count
      $blockClass = Get-CleanupDeleteBlockClass $errorCode
      $eligible = $index -eq 0 -and $Progress.AttemptedCount -eq 1 -and $Progress.DeletedCount -eq 0 -and $null -ne $blockClass
      return [pscustomobject]@{
        Status = if ($eligible) { "first_entry_blocked" } else { "review" }
        Origin = "delete_exact"
        Index = $index
        FailedEntry = $entry
        NativeCode = $errorCode
        BlockClass = $blockClass
        Root = $entry.RootRelative
        AttemptedCount = $Progress.AttemptedCount
        DeletedCount = $Progress.DeletedCount
        Message = if ($script:CleanupIsWindows) { "Exact deletion became uncertain after clean access preflight (Win32 $errorCode)." } else { "Exact deletion failed after clean access preflight ($(Format-CleanupNativeCode $errorCode)); Linux creates no pending request." }
      }
    } catch {
      return [pscustomobject]@{
        Status = "review"
        Origin = "revalidation_exception"
        Index = $index
        FailedEntry = $entry
        NativeCode = $null
        BlockClass = $null
        Root = $entry.RootRelative
        AttemptedCount = $Progress.AttemptedCount
        DeletedCount = $Progress.DeletedCount
        Message = Limit-CleanupMessage $_.Exception.Message
      }
    }
  }
  return [pscustomobject]@{
    Status = "success"
    Origin = "none"
    Index = $null
    FailedEntry = $null
    NativeCode = $null
    BlockClass = $null
    Root = $null
    AttemptedCount = $Progress.AttemptedCount
    DeletedCount = $Progress.DeletedCount
    Message = "All submitted generated roots are absent."
  }
}

function Test-CleanupTimestamp {
  param([Parameter(Mandatory)] [string] $Value)

  if ($Value -notmatch "^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}-06:00$") {
    return $false
  }
  $parsed = [DateTimeOffset]::MinValue
  return [DateTimeOffset]::TryParseExact(
    $Value,
    "yyyy-MM-ddTHH:mm:ss.fffzzz",
    [Globalization.CultureInfo]::InvariantCulture,
    [Globalization.DateTimeStyles]::None,
    [ref] $parsed
  ) -and $parsed.Offset -eq [TimeSpan]::FromHours(-6)
}

function Assert-CleanupJsonUniqueProperties {
  param([Parameter(Mandatory)] [Text.Json.JsonElement] $Element)

  if ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($property in $Element.EnumerateObject()) {
      if (-not $names.Add($property.Name)) {
        Throw-QueueFormat "duplicate_property" "A queue object contains a duplicate property."
      }
      Assert-CleanupJsonUniqueProperties $property.Value
    }
    return
  }
  if ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
    foreach ($item in $Element.EnumerateArray()) {
      Assert-CleanupJsonUniqueProperties $item
    }
  }
}

function Assert-CleanupJsonProperties {
  param(
    [Parameter(Mandatory)] [Text.Json.JsonElement] $Element,
    [Parameter(Mandatory)] [string[]] $Required,
    [AllowNull()] [string[]] $Optional = @()
  )

  if ($Element.ValueKind -ne [Text.Json.JsonValueKind]::Object) {
    Throw-QueueFormat "wrong_json_type" "A queue schema object has the wrong JSON type."
  }
  $actual = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($property in $Element.EnumerateObject()) {
    [void] $actual.Add($property.Name)
  }
  foreach ($name in $Required) {
    if (-not $actual.Contains($name)) {
      Throw-QueueFormat "missing_property" "A required queue property is missing."
    }
  }
  $allowed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($name in @($Required) + @($Optional)) { [void] $allowed.Add($name) }
  foreach ($name in $actual) {
    if (-not $allowed.Contains($name)) {
      Throw-QueueFormat "unknown_property" "A queue object contains an unknown property."
    }
  }
}

function Get-CleanupJsonString {
  param(
    [Parameter(Mandatory)] [Text.Json.JsonElement] $Object,
    [Parameter(Mandatory)] [string] $Name,
    [int] $MaximumLength = 4096
  )

  $value = $Object.GetProperty($Name)
  if ($value.ValueKind -ne [Text.Json.JsonValueKind]::String) {
    Throw-QueueFormat "wrong_json_type" "Queue property '$Name' must be a string."
  }
  $text = $value.GetString()
  if ([string]::IsNullOrEmpty($text) -or $text.Length -gt $MaximumLength -or $text.IndexOf([char]0) -ge 0) {
    Throw-QueueFormat "invalid_string" "Queue property '$Name' has an invalid string value."
  }
  return $text
}

function Get-CleanupJsonInt32 {
  param(
    [Parameter(Mandatory)] [Text.Json.JsonElement] $Object,
    [Parameter(Mandatory)] [string] $Name
  )

  $value = $Object.GetProperty($Name)
  $number = 0
  if ($value.ValueKind -ne [Text.Json.JsonValueKind]::Number -or -not $value.TryGetInt32([ref] $number)) {
    Throw-QueueFormat "wrong_json_type" "Queue property '$Name' must be a signed 32-bit integer."
  }
  return $number
}

function ConvertFrom-CleanupIdentityJson {
  param([Parameter(Mandatory)] [Text.Json.JsonElement] $Element)

  Assert-CleanupJsonProperties $Element @("volume_serial", "file_id")
  $volume = Get-CleanupJsonString $Element "volume_serial" 16
  $file = Get-CleanupJsonString $Element "file_id" 32
  if ($volume -notmatch "^[0-9A-F]{16}$" -or $file -notmatch "^[0-9A-F]{32}$") {
    Throw-QueueFormat "invalid_identity" "A queue identity is not fixed-format hexadecimal."
  }
  return [pscustomobject]@{ VolumeSerial = $volume; FileId = $file }
}

function ConvertFrom-CleanupQueueBytes {
  param(
    [Parameter(Mandatory)] [byte[]] $Bytes,
    [AllowNull()] [string] $ExpectedRequestId,
    [AllowNull()] [ValidateSet("pending", "completed", "review")] [string] $Disposition
  )

  if ($Bytes.Length -eq 0 -or $Bytes.Length -gt $script:CleanupQueueLimit) {
    Throw-QueueFormat "invalid_size" "A queue record is empty or exceeds 64 KiB."
  }
  if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
    Throw-QueueFormat "utf8_bom" "Queue records must use UTF-8 without a byte-order mark."
  }
  try {
    $text = $script:CleanupUtf8.GetString($Bytes)
  } catch {
    Throw-QueueFormat "invalid_utf8" "A queue record is not strict UTF-8."
  }

  $document = $null
  try {
    $options = [Text.Json.JsonDocumentOptions]::new()
    $options.AllowTrailingCommas = $false
    $options.CommentHandling = [Text.Json.JsonCommentHandling]::Disallow
    $options.MaxDepth = 16
    $document = [Text.Json.JsonDocument]::Parse($text, $options)
  } catch {
    Throw-QueueFormat "invalid_json" "A queue record is not valid bounded JSON."
  }

  try {
    $root = $document.RootElement
    Assert-CleanupJsonUniqueProperties $root
    $baseNames = @(
      "schema_version", "request_id", "created_at", "worktree_path", "common_git_dir", "worktree_git_dir",
      "expected_head", "generated_roots", "generated_root_state", "inventory_version", "inventory_sha256", "identity", "attempt_count", "last_attempt_at", "last_block"
    )
    $terminalNames = @("terminal_at", "terminal_outcome", "terminal_reason_code", "observed_postcondition")
    Assert-CleanupJsonProperties $root $baseNames $terminalNames

    $terminalCount = 0
    foreach ($name in $terminalNames) {
      $terminalProperty = [Text.Json.JsonElement]::new()
      if ($root.TryGetProperty($name, [ref] $terminalProperty)) { $terminalCount++ }
    }
    if ($terminalCount -notin @(0, 4)) {
      Throw-QueueFormat "partial_terminal_schema" "Terminal queue augmentation must be all-or-nothing."
    }
    if ($Disposition -eq "pending" -and $terminalCount -ne 0) {
      Throw-QueueFormat "terminal_in_pending" "Pending records cannot contain terminal augmentation."
    }

    if ((Get-CleanupJsonInt32 $root "schema_version") -ne 1) {
      Throw-QueueFormat "schema_version" "Unsupported queue schema version."
    }
    $requestId = Get-CleanupJsonString $root "request_id" 36
    $guid = [Guid]::Empty
    if (-not [Guid]::TryParseExact($requestId, "D", [ref] $guid) -or $guid.ToString("D") -cne $requestId) {
      Throw-QueueFormat "invalid_request_id" "The queue request ID is not a canonical lowercase GUID."
    }
    if ($null -ne $ExpectedRequestId -and $requestId -cne $ExpectedRequestId) {
      Throw-QueueFormat "filename_id_mismatch" "The queue filename and request ID differ."
    }

    $createdAt = Get-CleanupJsonString $root "created_at" 29
    $lastAttemptAt = Get-CleanupJsonString $root "last_attempt_at" 29
    if (-not (Test-CleanupTimestamp $createdAt) -or -not (Test-CleanupTimestamp $lastAttemptAt)) {
      Throw-QueueFormat "invalid_timestamp" "A queue timestamp does not use the queue schema's fixed -06:00 round-trip form."
    }
    $worktree = Get-CleanupJsonString $root "worktree_path"
    $common = Get-CleanupJsonString $root "common_git_dir"
    $gitDir = Get-CleanupJsonString $root "worktree_git_dir"
    try {
      if ((Get-CanonicalCleanupPath $worktree -RequireAbsolute) -cne $worktree -or
          (Get-CanonicalCleanupPath $common -RequireAbsolute) -cne $common -or
          (Get-CanonicalCleanupPath $gitDir -RequireAbsolute) -cne $gitDir) {
        Throw-QueueFormat "noncanonical_path" "A stored queue path is not canonical."
      }
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-QueueFormat "invalid_path" "A stored queue path is invalid."
    }

    $expectedHead = Get-CleanupJsonString $root "expected_head" 128
    if ($expectedHead -notmatch "^[0-9a-f]{40,128}$") {
      Throw-QueueFormat "invalid_expected_head" "A stored object ID is invalid."
    }

    $rootsElement = $root.GetProperty("generated_roots")
    if ($rootsElement.ValueKind -ne [Text.Json.JsonValueKind]::Array) {
      Throw-QueueFormat "wrong_json_type" "generated_roots must be an array."
    }
    $rootValues = [Collections.Generic.List[string]]::new()
    foreach ($element in $rootsElement.EnumerateArray()) {
      if ($element.ValueKind -ne [Text.Json.JsonValueKind]::String) {
        Throw-QueueFormat "wrong_json_type" "Each generated root must be a string."
      }
      $rootValues.Add($element.GetString())
      if ($rootValues.Count -gt 128) {
        Throw-QueueFormat "too_many_roots" "A queue record contains too many generated roots."
      }
    }
    try {
      $parsedRoots = ConvertTo-CleanupGeneratedRoots $worktree $rootValues.ToArray()
    } catch [Acf.WorktreeCleanup.RefusalException] {
      Throw-QueueFormat "invalid_generated_root" "A stored generated root is invalid."
    }
    if ($parsedRoots.Count -ne $rootValues.Count) {
      Throw-QueueFormat "invalid_generated_root" "Stored generated roots are not canonical."
    }
    for ($index = 0; $index -lt $parsedRoots.Count; $index++) {
      if ([string] $parsedRoots[$index].Relative -cne [string] $rootValues[$index]) {
        Throw-QueueFormat "noncanonical_root_set" "Stored generated roots are not in canonical order."
      }
    }
    $parsedRootNames = @($parsedRoots | ForEach-Object { $_.Relative })

    $rootStateElement = $root.GetProperty("generated_root_state")
    if ($rootStateElement.ValueKind -ne [Text.Json.JsonValueKind]::Array) {
      Throw-QueueFormat "wrong_json_type" "generated_root_state must be an array."
    }
    $rootStateValues = [Collections.Generic.List[object]]::new()
    foreach ($element in $rootStateElement.EnumerateArray()) {
      Assert-CleanupJsonProperties $element @("path", "present", "volume_serial", "file_id")
      $path = Get-CleanupJsonString $element "path" 1024
      $presentElement = $element.GetProperty("present")
      if ($presentElement.ValueKind -notin @([Text.Json.JsonValueKind]::True, [Text.Json.JsonValueKind]::False)) {
        Throw-QueueFormat "wrong_json_type" "generated_root_state.present must be boolean."
      }
      $present = $presentElement.GetBoolean()
      $volumeElement = $element.GetProperty("volume_serial")
      $fileElement = $element.GetProperty("file_id")
      $rootIdentity = $null
      if ($present) {
        if ($volumeElement.ValueKind -ne [Text.Json.JsonValueKind]::String -or $fileElement.ValueKind -ne [Text.Json.JsonValueKind]::String) {
          Throw-QueueFormat "invalid_root_state" "A present generated root requires both identity fields."
        }
        $volume = $volumeElement.GetString()
        $file = $fileElement.GetString()
        if ($volume -notmatch "^[0-9A-F]{16}$" -or $file -notmatch "^[0-9A-F]{32}$") {
          Throw-QueueFormat "invalid_root_state" "A generated-root identity is not fixed-format hexadecimal."
        }
        $rootIdentity = [pscustomobject]@{ VolumeSerial = $volume; FileId = $file }
      } elseif ($volumeElement.ValueKind -ne [Text.Json.JsonValueKind]::Null -or $fileElement.ValueKind -ne [Text.Json.JsonValueKind]::Null) {
        Throw-QueueFormat "invalid_root_state" "An absent generated root requires null identity fields."
      }
      $rootStateValues.Add([pscustomobject]@{ Path = $path; Present = $present; Identity = $rootIdentity })
    }
    if ($rootStateValues.Count -ne $parsedRootNames.Count) {
      Throw-QueueFormat "invalid_root_state" "generated_root_state must exactly parallel generated_roots."
    }
    for ($index = 0; $index -lt $rootStateValues.Count; $index++) {
      if ($rootStateValues[$index].Path -cne $parsedRootNames[$index]) {
        Throw-QueueFormat "invalid_root_state" "generated_root_state paths must exactly parallel generated_roots."
      }
    }
    $inventoryVersion = Get-CleanupJsonInt32 $root "inventory_version"
    if ($inventoryVersion -ne $script:CleanupInventoryVersion) {
      Throw-QueueFormat "inventory_version" "Unsupported inventory commitment version."
    }
    $inventorySha256 = Get-CleanupJsonString $root "inventory_sha256" 64
    if ($inventorySha256 -notmatch "^[0-9a-f]{64}$") {
      Throw-QueueFormat "invalid_inventory_sha256" "inventory_sha256 must be lowercase SHA-256 hexadecimal."
    }

    $identityElement = $root.GetProperty("identity")
    Assert-CleanupJsonProperties $identityElement @("worktree", "common_git_dir", "worktree_git_dir")
    $worktreeIdentity = ConvertFrom-CleanupIdentityJson $identityElement.GetProperty("worktree")
    $commonIdentity = ConvertFrom-CleanupIdentityJson $identityElement.GetProperty("common_git_dir")
    $gitDirIdentity = ConvertFrom-CleanupIdentityJson $identityElement.GetProperty("worktree_git_dir")

    $attemptCount = Get-CleanupJsonInt32 $root "attempt_count"
    if ($attemptCount -lt 1) {
      Throw-QueueFormat "invalid_attempt_count" "attempt_count must be positive."
    }
    $blockElement = $root.GetProperty("last_block")
    Assert-CleanupJsonProperties $blockElement @("generated_root", "class")
    $blockedRoot = Get-CleanupJsonString $blockElement "generated_root" 1024
    $blockClass = Get-CleanupJsonString $blockElement "class" 32
    if ($blockClass -notin @("sharing_violation", "access_denied") -or
        -not ($parsedRootNames -ccontains $blockedRoot)) {
      Throw-QueueFormat "invalid_last_block" "last_block does not name a submitted root and supported block class."
    }

    $terminal = $null
    if ($terminalCount -eq 4) {
      $terminalAt = Get-CleanupJsonString $root "terminal_at" 29
      $terminalOutcome = Get-CleanupJsonString $root "terminal_outcome" 16
      $reason = Get-CleanupJsonString $root "terminal_reason_code" 64
      if (-not (Test-CleanupTimestamp $terminalAt) -or $terminalOutcome -notin @("completed", "review") -or
          $reason -notmatch "^[a-z0-9_]{1,64}$") {
        Throw-QueueFormat "invalid_terminal" "Terminal augmentation is invalid."
      }
      if ($null -ne $Disposition -and $Disposition -in @("completed", "review") -and $terminalOutcome -ne $Disposition) {
        Throw-QueueFormat "terminal_disposition_mismatch" "Terminal outcome disagrees with its directory."
      }
      $post = $root.GetProperty("observed_postcondition")
      Assert-CleanupJsonProperties $post @("physical", "registration", "git_exit")
      $physical = Get-CleanupJsonString $post "physical" 16
      $registration = Get-CleanupJsonString $post "registration" 16
      if ($physical -notin @("present", "absent", "unknown") -or
          $registration -notin @("present", "absent", "ambiguous", "unknown")) {
        Throw-QueueFormat "invalid_postcondition" "Observed postcondition values are invalid."
      }
      $gitExitElement = $post.GetProperty("git_exit")
      $gitExit = $null
      if ($gitExitElement.ValueKind -eq [Text.Json.JsonValueKind]::Number) {
        $gitExitValue = 0
        if (-not $gitExitElement.TryGetInt32([ref] $gitExitValue)) {
          Throw-QueueFormat "invalid_postcondition" "git_exit must be a signed integer or null."
        }
        $gitExit = $gitExitValue
      } elseif ($gitExitElement.ValueKind -ne [Text.Json.JsonValueKind]::Null) {
        Throw-QueueFormat "invalid_postcondition" "git_exit must be a signed integer or null."
      }
      $terminal = [pscustomobject]@{
        At = $terminalAt
        Outcome = $terminalOutcome
        ReasonCode = $reason
        Physical = $physical
        Registration = $registration
        GitExit = $gitExit
      }
    }

    return [pscustomobject]@{
      PSTypeName = "Acf.WorktreeCleanup.QueueRecordV1"
      SchemaVersion = 1
      RequestId = $requestId
      CreatedAt = $createdAt
      WorktreePath = $worktree
      CommonGitDir = $common
      WorktreeGitDir = $gitDir
      ExpectedHead = $expectedHead
      GeneratedRoots = $parsedRootNames
      GeneratedRootState = $rootStateValues.ToArray()
      InventoryVersion = $inventoryVersion
      InventorySha256 = $inventorySha256
      WorktreeIdentity = $worktreeIdentity
      CommonGitDirIdentity = $commonIdentity
      WorktreeGitDirIdentity = $gitDirIdentity
      AttemptCount = $attemptCount
      LastAttemptAt = $lastAttemptAt
      LastBlockRoot = $blockedRoot
      LastBlockClass = $blockClass
      Terminal = $terminal
    }
  } finally {
    $document.Dispose()
  }
}

function ConvertTo-CleanupQueueBytes {
  param([Parameter(Mandatory)] [psobject] $Record)

  $stream = [IO.MemoryStream]::new()
  try {
    $options = [Text.Json.JsonWriterOptions]::new()
    $options.Indented = $false
    $writer = [Text.Json.Utf8JsonWriter]::new($stream, $options)
    try {
      $writer.WriteStartObject()
      $writer.WriteNumber("schema_version", 1)
      $writer.WriteString("request_id", [string] $Record.RequestId)
      $writer.WriteString("created_at", [string] $Record.CreatedAt)
      $writer.WriteString("worktree_path", [string] $Record.WorktreePath)
      $writer.WriteString("common_git_dir", [string] $Record.CommonGitDir)
      $writer.WriteString("worktree_git_dir", [string] $Record.WorktreeGitDir)
      $writer.WriteString("expected_head", [string] $Record.ExpectedHead)
      $writer.WriteStartArray("generated_roots")
      foreach ($root in $Record.GeneratedRoots) { $writer.WriteStringValue([string] $root) }
      $writer.WriteEndArray()
      $writer.WriteStartArray("generated_root_state")
      foreach ($root in $Record.GeneratedRootState) {
        $writer.WriteStartObject()
        $writer.WriteString("path", [string] $root.Path)
        $writer.WriteBoolean("present", [bool] $root.Present)
        if ($null -eq $root.Identity) {
          $writer.WriteNull("volume_serial")
          $writer.WriteNull("file_id")
        } else {
          $writer.WriteString("volume_serial", [string] $root.Identity.VolumeSerial)
          $writer.WriteString("file_id", [string] $root.Identity.FileId)
        }
        $writer.WriteEndObject()
      }
      $writer.WriteEndArray()
      $writer.WriteNumber("inventory_version", [int] $Record.InventoryVersion)
      $writer.WriteString("inventory_sha256", [string] $Record.InventorySha256)
      $writer.WriteStartObject("identity")
      foreach ($name in @("worktree", "common_git_dir", "worktree_git_dir")) {
        $identity = switch ($name) {
          "worktree" { $Record.WorktreeIdentity }
          "common_git_dir" { $Record.CommonGitDirIdentity }
          "worktree_git_dir" { $Record.WorktreeGitDirIdentity }
        }
        $writer.WriteStartObject($name)
        $writer.WriteString("volume_serial", [string] $identity.VolumeSerial)
        $writer.WriteString("file_id", [string] $identity.FileId)
        $writer.WriteEndObject()
      }
      $writer.WriteEndObject()
      $writer.WriteNumber("attempt_count", [int] $Record.AttemptCount)
      $writer.WriteString("last_attempt_at", [string] $Record.LastAttemptAt)
      $writer.WriteStartObject("last_block")
      $writer.WriteString("generated_root", [string] $Record.LastBlockRoot)
      $writer.WriteString("class", [string] $Record.LastBlockClass)
      $writer.WriteEndObject()
      if ($null -ne $Record.Terminal) {
        $writer.WriteString("terminal_at", [string] $Record.Terminal.At)
        $writer.WriteString("terminal_outcome", [string] $Record.Terminal.Outcome)
        $writer.WriteString("terminal_reason_code", [string] $Record.Terminal.ReasonCode)
        $writer.WriteStartObject("observed_postcondition")
        $writer.WriteString("physical", [string] $Record.Terminal.Physical)
        $writer.WriteString("registration", [string] $Record.Terminal.Registration)
        if ($null -eq $Record.Terminal.GitExit) { $writer.WriteNull("git_exit") } else { $writer.WriteNumber("git_exit", [int] $Record.Terminal.GitExit) }
        $writer.WriteEndObject()
      }
      $writer.WriteEndObject()
      $writer.Flush()
    } finally {
      $writer.Dispose()
    }
    $bytes = $stream.ToArray()
    if ($bytes.Length -gt $script:CleanupQueueLimit) {
      Throw-QueueFormat "invalid_size" "A serialized queue record exceeds 64 KiB."
    }
    [void] (ConvertFrom-CleanupQueueBytes -Bytes $bytes -ExpectedRequestId $Record.RequestId)
    return ,$bytes
  } finally {
    $stream.Dispose()
  }
}

function Write-CleanupQueueTemp {
  param(
    [Parameter(Mandatory)] [string] $Directory,
    [Parameter(Mandatory)] [psobject] $Record,
    [AllowNull()] [ValidateSet("pending", "completed", "review")] [string] $Disposition
  )

  $bytes = ConvertTo-CleanupQueueBytes $Record
  $path = Join-Path $Directory ("queue-{0}.part" -f [Guid]::NewGuid().ToString("D"))
  $stream = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
  try {
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush($true)
  } finally {
    $stream.Dispose()
  }

  try {
    $readback = [IO.File]::ReadAllBytes($path)
    [void] (ConvertFrom-CleanupQueueBytes -Bytes $readback -ExpectedRequestId $Record.RequestId -Disposition $Disposition)
    return $path
  } catch {
    [void] [Acf.WorktreeCleanup.Native]::DeleteExact($path, $false)
    throw
  }
}

function Move-CleanupEvidenceToReview {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $SourcePath,
    [Parameter(Mandatory)] [string] $Label
  )

  $safeLabel = [Text.RegularExpressions.Regex]::Replace($Label.ToLowerInvariant(), "[^a-z0-9_-]", "_")
  if ($safeLabel.Length -gt 48) { $safeLabel = $safeLabel.Substring(0, 48) }
  for ($attempt = 0; $attempt -lt 8; $attempt++) {
    $destination = Join-Path $Layout.ReviewRoot ("evidence-{0}-{1}.evidence" -f $safeLabel, [Guid]::NewGuid().ToString("D"))
    $errorCode = [Acf.WorktreeCleanup.Native]::MoveNoReplace($SourcePath, $destination)
    if ($errorCode -eq 0) {
      return $destination
    }
    if ($errorCode -notin @(80, 183)) {
      throw "Unable to preserve queue evidence (Win32 error $errorCode)."
    }
  }
  throw "Unable to select a collision-free queue evidence filename."
}

function Write-CleanupNewPending {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [psobject] $Record
  )

  $temporary = Write-CleanupQueueTemp $Layout.PendingRoot $Record "pending"
  $destination = Join-Path $Layout.PendingRoot ($Record.RequestId + ".json")
  $errorCode = [Acf.WorktreeCleanup.Native]::MoveNoReplace($temporary, $destination)
  if ($errorCode -eq 0) {
    return $destination
  }
  [void] (Move-CleanupEvidenceToReview $Layout $temporary "new_pending_collision")
  Throw-CleanupRefusal "queue_collision" "A pending queue destination collision was preserved for review."
}

function Update-CleanupPending {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $PendingPath,
    [Parameter(Mandatory)] [psobject] $Record
  )

  $temporary = Write-CleanupQueueTemp $Layout.PendingRoot $Record "pending"
  $errorCode = [Acf.WorktreeCleanup.Native]::Replace($temporary, $PendingPath)
  if ($errorCode -eq 0) {
    return
  }
  [void] (Move-CleanupEvidenceToReview $Layout $temporary "pending_update_failed")
  throw "Atomic pending update failed with Win32 error $errorCode; the prior record remains authoritative."
}

function Copy-CleanupQueueRecord {
  param([Parameter(Mandatory)] [psobject] $Record)

  return [pscustomobject]@{
    PSTypeName = "Acf.WorktreeCleanup.QueueRecordV1"
    SchemaVersion = 1
    RequestId = [string] $Record.RequestId
    CreatedAt = [string] $Record.CreatedAt
    WorktreePath = [string] $Record.WorktreePath
    CommonGitDir = [string] $Record.CommonGitDir
    WorktreeGitDir = [string] $Record.WorktreeGitDir
    ExpectedHead = [string] $Record.ExpectedHead
    GeneratedRoots = @($Record.GeneratedRoots)
    GeneratedRootState = @($Record.GeneratedRootState | ForEach-Object {
      [pscustomobject]@{ Path = [string] $_.Path; Present = [bool] $_.Present; Identity = $_.Identity }
    })
    InventoryVersion = [int] $Record.InventoryVersion
    InventorySha256 = [string] $Record.InventorySha256
    WorktreeIdentity = $Record.WorktreeIdentity
    CommonGitDirIdentity = $Record.CommonGitDirIdentity
    WorktreeGitDirIdentity = $Record.WorktreeGitDirIdentity
    AttemptCount = [int] $Record.AttemptCount
    LastAttemptAt = [string] $Record.LastAttemptAt
    LastBlockRoot = [string] $Record.LastBlockRoot
    LastBlockClass = [string] $Record.LastBlockClass
    Terminal = $Record.Terminal
  }
}

function Move-CleanupPendingToTerminal {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $PendingPath,
    [Parameter(Mandatory)] [psobject] $Record,
    [Parameter(Mandatory)] [ValidateSet("completed", "review")] [string] $Disposition,
    [Parameter(Mandatory)] [string] $ReasonCode,
    [Parameter(Mandatory)] [psobject] $Postcondition
  )

  $destinationRoot = if ($Disposition -eq "completed") { $Layout.CompletedRoot } else { $Layout.ReviewRoot }
  $destination = Join-Path $destinationRoot ($Record.RequestId + ".json")
  $errorCode = [Acf.WorktreeCleanup.Native]::MoveNoReplace($PendingPath, $destination)
  if ($errorCode -ne 0) {
    if ($errorCode -in @(80, 183)) {
      $evidence = Move-CleanupEvidenceToReview $Layout $PendingPath "terminal_collision"
      return [pscustomobject]@{ Moved = $false; Augmented = $false; Collision = $true; Path = $evidence; Error = "Terminal destination collision." }
    }
    return [pscustomobject]@{ Moved = $false; Augmented = $false; Collision = $false; Path = $PendingPath; Error = "Terminal move failed with Win32 error $errorCode." }
  }

  $terminalRecord = Copy-CleanupQueueRecord $Record
  $terminalRecord.Terminal = [pscustomobject]@{
    At = Get-CleanupTimestamp
    Outcome = $Disposition
    ReasonCode = $ReasonCode
    Physical = $Postcondition.Physical
    Registration = $Postcondition.Registration
    GitExit = $Postcondition.GitExit
  }
  try {
    $temporary = Write-CleanupQueueTemp $destinationRoot $terminalRecord $Disposition
    $replaceError = [Acf.WorktreeCleanup.Native]::Replace($temporary, $destination)
    if ($replaceError -ne 0) {
      [void] (Move-CleanupEvidenceToReview $Layout $temporary "terminal_augment_failed")
      return [pscustomobject]@{ Moved = $true; Augmented = $false; Collision = $false; Path = $destination; Error = "Terminal augmentation failed with Win32 error $replaceError." }
    }
    return [pscustomobject]@{ Moved = $true; Augmented = $true; Collision = $false; Path = $destination; Error = $null }
  } catch {
    return [pscustomobject]@{ Moved = $true; Augmented = $false; Collision = $false; Path = $destination; Error = Limit-CleanupMessage $_.Exception.Message }
  }
}

function Get-CleanupRequestIdFromPath {
  param([Parameter(Mandatory)] [string] $Path)

  $stem = [IO.Path]::GetFileNameWithoutExtension($Path)
  $guid = [Guid]::Empty
  if (-not [Guid]::TryParseExact($stem, "D", [ref] $guid) -or $guid.ToString("D") -cne $stem) {
    return $null
  }
  return $stem
}

function Read-CleanupQueueFile {
  param(
    [Parameter(Mandatory)] [string] $Path,
    [Parameter(Mandatory)] [ValidateSet("pending", "completed", "review")] [string] $Disposition
  )

  $requestId = Get-CleanupRequestIdFromPath $Path
  if ($null -eq $requestId) {
    Throw-QueueFormat "filename_id_mismatch" "The queue filename is not a canonical request GUID."
  }
  try {
    $attributes = Get-CleanupAttributes $Path
    if (($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_DIRECTORY) -ne 0 -or
        ($attributes -band [Acf.WorktreeCleanup.Native]::FILE_ATTRIBUTE_REPARSE_POINT) -ne 0) {
      Throw-QueueFormat "queue_file_not_ordinary" "A queue record must be an ordinary file, not a directory or reparse point."
    }
  } catch [Acf.WorktreeCleanup.QueueFormatException] {
    throw
  } catch {
    Throw-QueueFormat "queue_file_unavailable" "Queue record metadata could not be read safely."
  }
  $information = [IO.FileInfo]::new($Path)
  if ($information.Length -gt $script:CleanupQueueLimit) {
    Throw-QueueFormat "invalid_size" "A queue record exceeds 64 KiB."
  }
  $bytes = [IO.File]::ReadAllBytes($Path)
  return ConvertFrom-CleanupQueueBytes -Bytes $bytes -ExpectedRequestId $requestId -Disposition $Disposition
}

function Get-CleanupQueueFiles {
  param([Parameter(Mandatory)] [psobject] $Layout)

  $result = [Collections.Generic.List[object]]::new()
  foreach ($entry in @(
    [pscustomobject]@{ Name = "pending"; Path = $Layout.PendingRoot },
    [pscustomobject]@{ Name = "completed"; Path = $Layout.CompletedRoot },
    [pscustomobject]@{ Name = "review"; Path = $Layout.ReviewRoot }
  )) {
    foreach ($path in (Get-CleanupDirectJsonChildren $entry.Path -IgnoreReviewEvidence:($entry.Name -eq "review"))) {
      $result.Add([pscustomobject]@{ Disposition = $entry.Name; Path = $path })
    }
  }
  return ,@($result | Sort-Object -Property Disposition, Path -CaseSensitive)
}

function Get-CleanupDirectJsonChildren {
  param(
    [Parameter(Mandatory)] [string] $Directory,
    [switch] $IgnoreReviewEvidence
  )

  $result = [Collections.Generic.List[string]]::new()
  foreach ($path in [IO.Directory]::EnumerateFileSystemEntries($Directory, "*", [IO.SearchOption]::TopDirectoryOnly)) {
    $name = [IO.Path]::GetFileName($path)
    if (-not $name.EndsWith(".json", [StringComparison]::OrdinalIgnoreCase)) {
      continue
    }
    if ($IgnoreReviewEvidence -and $name.StartsWith("evidence-", [StringComparison]::Ordinal)) {
      continue
    }
    $result.Add($path)
  }
  return @($result | Sort-Object -CaseSensitive)
}

function Test-CleanupRootSetsEqual {
  param(
    [Parameter(Mandatory)] [AllowEmptyCollection()] [string[]] $Left,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [string[]] $Right
  )

  if ($Left.Count -ne $Right.Count) { return $false }
  for ($index = 0; $index -lt $Left.Count; $index++) {
    if (-not [string]::Equals($Left[$index], $Right[$index], [StringComparison]::OrdinalIgnoreCase)) { return $false }
  }
  return $true
}

function Test-CleanupRootStateEqual {
  param(
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Left,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Right
  )
  if ($Left.Count -ne $Right.Count) { return $false }
  for ($index = 0; $index -lt $Left.Count; $index++) {
    if ($Left[$index].Path -cne $Right[$index].Path -or [bool] $Left[$index].Present -ne [bool] $Right[$index].Present) { return $false }
    if ($Left[$index].Present -and -not (Test-CleanupIdentityEqual $Left[$index].Identity $Right[$index].Identity)) { return $false }
    if (-not $Left[$index].Present -and ($null -ne $Left[$index].Identity -or $null -ne $Right[$index].Identity)) { return $false }
  }
  return $true
}

function Test-CleanupQueueRecordExact {
  param(
    [Parameter(Mandatory)] [psobject] $Record,
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [psobject] $Plan
  )

  return [string]::Equals($Record.WorktreePath, $State.Target, $script:CleanupComparison) -and
    [string]::Equals($Record.CommonGitDir, $State.CommonGitDir, $script:CleanupComparison) -and
    [string]::Equals($Record.WorktreeGitDir, $State.GitDir, $script:CleanupComparison) -and
    [string]::Equals($Record.ExpectedHead, $State.Head, [StringComparison]::Ordinal) -and
    (Test-CleanupIdentityEqual $Record.WorktreeIdentity $State.WorktreeIdentity) -and
    (Test-CleanupIdentityEqual $Record.CommonGitDirIdentity $State.CommonGitDirIdentity) -and
    (Test-CleanupIdentityEqual $Record.WorktreeGitDirIdentity $State.WorktreeGitDirIdentity) -and
    (Test-CleanupRootSetsEqual @($Record.GeneratedRoots) @($Roots | ForEach-Object { $_.Relative })) -and
    (Test-CleanupRootStateEqual @($Record.GeneratedRootState) @($Plan.RootState)) -and
    $Record.InventoryVersion -eq $Plan.InventoryVersion -and
    $Record.InventorySha256 -ceq $Plan.InventorySha256
}

function Get-CleanupQueueBinding {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [psobject] $Plan
  )

  $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $matches = [Collections.Generic.List[object]]::new()
  $conflicts = [Collections.Generic.List[object]]::new()
  foreach ($file in (Get-CleanupQueueFiles $Layout)) {
    try {
      $record = Read-CleanupQueueFile $file.Path $file.Disposition
    } catch [Acf.WorktreeCleanup.QueueFormatException] {
      Throw-CleanupRefusal "queue_record_malformed" "An authoritative queue record is malformed; drain it to review before direct mutation."
    }
    if (-not $ids.Add($record.RequestId)) {
      Throw-CleanupRefusal "duplicate_request_id" "A request ID appears in more than one authoritative queue record."
    }
    $sameKey = [string]::Equals($record.WorktreePath, $State.Target, $script:CleanupComparison) -and
      (Test-CleanupIdentityEqual $record.WorktreeIdentity $State.WorktreeIdentity)
    if (-not $sameKey) { continue }
    if (-not (Test-CleanupQueueRecordExact $record $State $Roots $Plan)) {
      if (-not (Test-CleanupRootSetsEqual @($record.GeneratedRoots) @($Roots | ForEach-Object { $_.Relative }))) {
        Throw-CleanupRefusal "queue_binding_conflict" "An existing request for the same target identity has a conflicting submitted-root set."
      }
      if ($file.Disposition -eq "pending") {
        $conflicts.Add([pscustomobject]@{ Kind = "conflict"; Record = $record; Path = $file.Path; Disposition = $file.Disposition })
        continue
      }
      Throw-CleanupRefusal "queue_binding_conflict" "An existing terminal request has the same target identity but conflicting immutable facts."
    }
    $matches.Add([pscustomobject]@{ Record = $record; Path = $file.Path; Disposition = $file.Disposition })
  }

  if ($matches.Count + $conflicts.Count -gt 1) {
    Throw-CleanupRefusal "multiple_queue_matches" "Multiple queue records match the submitted target identity."
  }
  if ($matches.Count -eq 1 -and $matches[0].Disposition -ne "pending") {
    Throw-CleanupRefusal "terminal_queue_match" "A matching terminal queue record already exists."
  }
  if ($matches.Count -eq 1) {
    return [pscustomobject]@{ Kind = "pending"; Record = $matches[0].Record; Path = $matches[0].Path }
  }
  if ($conflicts.Count -eq 1) { return $conflicts[0] }
  return [pscustomobject]@{ Kind = "none"; Record = $null; Path = $null }
}

function Assert-CleanupQueueBindingContinuity {
  param(
    [Parameter(Mandatory)] [psobject] $Original,
    [Parameter(Mandatory)] [psobject] $Current
  )

  if ($Original.Kind -eq "none") {
    if ($Current.Kind -ne "none") {
      Throw-CleanupRefusal "execution_block_queue_changed" "Queue binding changed after the first-entry execution block."
    }
    return
  }
  if ($Original.Kind -ne "pending" -or $Current.Kind -ne "pending" -or
      $Original.Path -cne $Current.Path -or $Original.Record.RequestId -cne $Current.Record.RequestId) {
    Throw-CleanupRefusal "execution_block_queue_changed" "The exact pending request changed after the first-entry execution block."
  }
}

function Get-CleanupPendingReviewCandidate {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots
  )
  $matches = [Collections.Generic.List[object]]::new()
  foreach ($file in (Get-CleanupQueueFiles $Layout)) {
    try { $record = Read-CleanupQueueFile $file.Path $file.Disposition } catch { continue }
    if ($file.Disposition -ne "pending") { continue }
    if ([string]::Equals($record.WorktreePath, $State.Target, $script:CleanupComparison) -and
        (Test-CleanupIdentityEqual $record.WorktreeIdentity $State.WorktreeIdentity) -and
        (Test-CleanupRootSetsEqual @($record.GeneratedRoots) @($Roots | ForEach-Object { $_.Relative }))) {
      $matches.Add([pscustomobject]@{ Kind = "pending"; Record = $record; Path = $file.Path })
    }
  }
  if ($matches.Count -eq 1) { return $matches[0] }
  return $null
}

function New-CleanupQueueRecord {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [psobject] $Plan,
    [Parameter(Mandatory)] [string] $BlockedRoot,
    [Parameter(Mandatory)] [string] $BlockClass
  )

  if (-not $script:CleanupIsWindows) {
    throw "Pending retry authority is Windows-only; no Linux pending request can be created."
  }
  $timestamp = Get-CleanupTimestamp
  return [pscustomobject]@{
    PSTypeName = "Acf.WorktreeCleanup.QueueRecordV1"
    SchemaVersion = 1
    RequestId = [Guid]::NewGuid().ToString("D")
    CreatedAt = $timestamp
    WorktreePath = $State.Target
    CommonGitDir = $State.CommonGitDir
    WorktreeGitDir = $State.GitDir
    ExpectedHead = $State.Head
    GeneratedRoots = @($Roots | ForEach-Object { $_.Relative })
    GeneratedRootState = @($Plan.RootState)
    InventoryVersion = $script:CleanupInventoryVersion
    InventorySha256 = $Plan.InventorySha256
    WorktreeIdentity = $State.WorktreeIdentity
    CommonGitDirIdentity = $State.CommonGitDirIdentity
    WorktreeGitDirIdentity = $State.WorktreeGitDirIdentity
    AttemptCount = 1
    LastAttemptAt = $timestamp
    LastBlockRoot = $BlockedRoot
    LastBlockClass = $BlockClass
    Terminal = $null
  }
}

function Update-CleanupQueueRecordBlock {
  param(
    [Parameter(Mandatory)] [psobject] $Record,
    [Parameter(Mandatory)] [string] $BlockedRoot,
    [Parameter(Mandatory)] [string] $BlockClass
  )

  if (-not $script:CleanupIsWindows) {
    throw "Pending retry authority is Windows-only; no Linux pending request can be updated."
  }
  $updated = Copy-CleanupQueueRecord $Record
  if ($updated.AttemptCount -eq [int]::MaxValue) {
    Throw-CleanupRefusal "attempt_count_overflow" "The pending attempt count cannot be incremented safely."
  }
  $updated.AttemptCount++
  $updated.LastAttemptAt = Get-CleanupTimestamp
  $updated.LastBlockRoot = $BlockedRoot
  $updated.LastBlockClass = $BlockClass
  $updated.Terminal = $null
  return $updated
}

function Assert-CleanupBlockCanBePersisted {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [psobject] $Plan,
    [Parameter(Mandatory)] [psobject] $Binding
  )

  # Linux never persists a block, so there is no queue contract to fit.
  if (-not $script:CleanupIsWindows) { return }
  if ($Roots.Count -eq 0) { return }
  $ordered = @($Roots | Sort-Object -Property @{ Expression = { $script:CleanupUtf8.GetByteCount([string] $_.Relative) }; Descending = $true })
  $blockedRoot = [string] $ordered[0].Relative
  try {
    $probe = if ($Binding.Kind -eq "pending") {
      Update-CleanupQueueRecordBlock $Binding.Record $blockedRoot "sharing_violation"
    } else {
      New-CleanupQueueRecord $State $Roots $Plan $blockedRoot "sharing_violation"
    }
    [void] (ConvertTo-CleanupQueueBytes $probe)
  } catch {
    Throw-CleanupRefusal "queue_record_not_persistable" "A possible blocked request cannot fit the strict queue contract; no target mutation occurred."
  }
}

function ConvertTo-CleanupReasonCode {
  param([Parameter(Mandatory)] [string] $Value)

  $result = [Text.RegularExpressions.Regex]::Replace($Value.ToLowerInvariant(), "[^a-z0-9_]", "_").Trim("_")
  if ([string]::IsNullOrEmpty($result)) { $result = "review_required" }
  if ($result.Length -gt 64) { $result = $result.Substring(0, 64) }
  return $result
}

function Get-CleanupPostcondition {
  param(
    [Parameter(Mandatory)] [string] $Target,
    [Parameter(Mandatory)] [string] $CommonGitDir,
    [AllowNull()] [Nullable[int]] $GitExit
  )

  $physical = "unknown"
  try { $physical = if (Test-CleanupPathExists $Target) { "present" } else { "absent" } } catch { $physical = "unknown" }

  $registration = "unknown"
  try {
    if (Test-CleanupPathExists $CommonGitDir) {
      $records = Get-CleanupRegistrationSnapshot $CommonGitDir
      $matches = @($records | Where-Object {
        try { [string]::Equals((Get-CanonicalCleanupPath $_.Path -RequireAbsolute), $Target, $script:CleanupComparison) } catch { $false }
      })
      $registration = if ($matches.Count -eq 0) { "absent" } elseif ($matches.Count -eq 1) { "present" } else { "ambiguous" }
    }
  } catch {
    $registration = "unknown"
  }

  return [pscustomobject]@{ Physical = $physical; Registration = $registration; GitExit = $GitExit }
}

function Get-CleanupValidatedSubmission {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $SubmittedPath,
    [Parameter(Mandatory)] [string] $ExpectedObjectId,
    [AllowNull()] [string[]] $SubmittedRoots
  )

  $state = Get-CleanupGitState $Layout $SubmittedPath $ExpectedObjectId
  $roots = ConvertTo-CleanupGeneratedRoots $state.Target $SubmittedRoots
  Assert-CleanupGeneratedRootCoordinates $state $roots
  Assert-CleanupWorktreeContent $state $roots
  Assert-CleanupAdminTree $state
  return [pscustomobject]@{ State = $state; Roots = $roots }
}

function Confirm-CleanupFirstEntryExecutionBlock {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [psobject] $OriginalState,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $OriginalRoots,
    [Parameter(Mandatory)] [psobject] $OriginalPlan,
    [Parameter(Mandatory)] [psobject] $OriginalBinding,
    [Parameter(Mandatory)] [psobject] $Deletion,
    [AllowNull()] [scriptblock] $BeforeExecutionBlockRevalidationTestHook
  )

  foreach ($name in @("Status", "Origin", "Index", "FailedEntry", "NativeCode", "BlockClass", "AttemptedCount", "DeletedCount")) {
    if ($null -eq $Deletion.PSObject.Properties[$name]) {
      Throw-CleanupRefusal "execution_block_ineligible" "The execution failure is missing a required structured field."
    }
  }
  foreach ($name in @("Index", "NativeCode", "AttemptedCount", "DeletedCount")) {
    if ($Deletion.$name -isnot [int]) {
      Throw-CleanupRefusal "execution_block_ineligible" "The execution failure contains a non-integer structured field."
    }
  }
  $expectedClass = Get-CleanupDeleteBlockClass $Deletion.NativeCode
  if ($Deletion.Status -cne "first_entry_blocked" -or $Deletion.Origin -cne "delete_exact" -or
      $Deletion.Index -ne 0 -or $Deletion.AttemptedCount -ne 1 -or $Deletion.DeletedCount -ne 0 -or
      $null -eq $Deletion.FailedEntry -or $null -eq $expectedClass -or $Deletion.BlockClass -cne $expectedClass -or
      $OriginalPlan.Entries.Count -eq 0 -or -not (Test-CleanupPlanEntryExact $OriginalPlan.Entries[0] $Deletion.FailedEntry)) {
    Throw-CleanupRefusal "execution_block_ineligible" "The execution failure is not an exact first-entry zero-success Windows sharing/access block."
  }

  if ($null -ne $BeforeExecutionBlockRevalidationTestHook) {
    & $BeforeExecutionBlockRevalidationTestHook $OriginalState $OriginalRoots $OriginalPlan $OriginalBinding $Deletion
  }

  $rootNames = @($OriginalRoots | ForEach-Object { $_.Relative })
  $validated = Get-CleanupValidatedSubmission $Layout $OriginalState.Target $OriginalState.Head $rootNames
  Assert-CleanupGitStateExact $validated.State $OriginalState
  if (-not (Test-CleanupRootSpecsExact @($validated.Roots) @($OriginalRoots))) {
    Throw-CleanupRefusal "execution_block_roots_changed" "The exact submitted-root specifications changed after the first-entry execution block."
  }

  $plan = New-CleanupDeletionPlan $validated.State $validated.Roots
  if ($plan.InventoryVersion -ne $OriginalPlan.InventoryVersion -or
      $plan.InventorySha256 -cne $OriginalPlan.InventorySha256 -or
      $plan.Entries.Count -ne $OriginalPlan.Entries.Count -or
      $plan.Roots.Count -ne $OriginalPlan.Roots.Count -or
      $plan.RootState.Count -ne $OriginalPlan.RootState.Count -or
      -not (Test-CleanupFullRootStateExact @($plan.RootState) @($OriginalPlan.RootState)) -or
      $plan.Entries.Count -eq 0 -or
      -not (Test-CleanupPlanEntryExact $OriginalPlan.Entries[0] $plan.Entries[0]) -or
      -not (Test-CleanupPlanEntryExact $Deletion.FailedEntry $plan.Entries[0])) {
    Throw-CleanupRefusal "execution_block_plan_changed" "The complete inventory-v3 plan or failed first entry changed after the execution block."
  }

  $binding = Get-CleanupQueueBinding $Layout $validated.State $validated.Roots $plan
  Assert-CleanupQueueBindingContinuity $OriginalBinding $binding
  Assert-CleanupBlockCanBePersisted $validated.State $validated.Roots $plan $binding
  Test-CleanupPlanEntryCurrent $validated.State $plan $plan.Entries[0]
  return [pscustomobject]@{
    State = $validated.State
    Roots = $validated.Roots
    Plan = $plan
    FailedEntry = $plan.Entries[0]
    Binding = $binding
    BlockClass = $expectedClass
  }
}

function Assert-CleanupGeneratedRootsAbsentNoFollow {
  param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots)

  foreach ($root in $Roots) {
    if (Test-CleanupPathExists $root.Path) {
      Throw-CleanupRefusal "generated_root_recreated" "A submitted generated root exists after deletion; Git removal is refused."
    }
  }
}

function Get-CleanupPostDeleteValidatedState {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [psobject] $PriorState,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [AllowNull()] [scriptblock] $BeforeGitTestHook
  )

  $rescanned = Get-CleanupValidatedSubmission $Layout $PriorState.Target $PriorState.Head @($Roots | ForEach-Object { $_.Relative })
  Assert-CleanupStateIdentities $rescanned.State $PriorState
  Assert-CleanupGeneratedRootsAbsentNoFollow $rescanned.Roots

  if ($null -ne $BeforeGitTestHook) {
    & $BeforeGitTestHook $rescanned.State $rescanned.Roots
  }

  Assert-CleanupStateIdentities $rescanned.State $PriorState
  Assert-CleanupCurrentDirectoryOutside $rescanned.State.Target $rescanned.State.PhysicalTarget
  Assert-CleanupGeneratedRootsAbsentNoFollow $rescanned.Roots
  return $rescanned.State
}

function Assert-CleanupStateMatchesRecord {
  param(
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [psobject] $Record,
    [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Roots,
    [Parameter(Mandatory)] [psobject] $Plan
  )

  if (-not (Test-CleanupQueueRecordExact $Record $State $Roots $Plan)) {
    Throw-CleanupRefusal "queued_state_changed" "Live Git/path identity no longer matches the pending request."
  }
}

function Invoke-CleanupGitRemoval {
  param([Parameter(Mandatory)] [psobject] $State)

  $result = Invoke-CleanupGit -Arguments @("--git-dir", $State.CommonGitDir, "worktree", "remove", $State.Target)
  $post = Get-CleanupPostcondition $State.Target $State.CommonGitDir ([Nullable[int]] $result.ExitCode)
  return [pscustomobject]@{
    GitExit = $result.ExitCode
    Stderr = Limit-CleanupMessage $result.Stderr
    Postcondition = $post
    Success = $result.ExitCode -eq 0 -and $post.Physical -eq "absent" -and $post.Registration -eq "absent"
  }
}

function Move-CleanupBoundRequestToReview {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [AllowNull()] [psobject] $Binding,
    [Parameter(Mandatory)] [psobject] $State,
    [Parameter(Mandatory)] [string] $ReasonCode
  )

  if ($null -eq $Binding -or $Binding.Kind -ne "pending") {
    return $null
  }
  $post = Get-CleanupPostcondition $State.Target $State.CommonGitDir $null
  return Move-CleanupPendingToTerminal $Layout $Binding.Path $Binding.Record "review" (ConvertTo-CleanupReasonCode $ReasonCode) $post
}

function Invoke-CleanupDirectLocked {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $SubmittedPath,
    [Parameter(Mandatory)] [string] $ExpectedObjectId,
    [AllowNull()] [string[]] $SubmittedRoots,
    [AllowNull()] [scriptblock] $BeforeDeleteTestHook,
    [AllowNull()] [scriptblock] $BeforeExecutionBlockRevalidationTestHook,
    [AllowNull()] [scriptblock] $BeforeGitTestHook
  )

  $targetForResult = $null
  $binding = $null
  $state = $null
  $progress = [pscustomobject]@{ AttemptedCount = 0; DeletedCount = 0; GitAttempted = $false }
  try {
    $validated = Get-CleanupValidatedSubmission $Layout $SubmittedPath $ExpectedObjectId $SubmittedRoots
    $state = $validated.State
    $roots = $validated.Roots
    $targetForResult = $state.Target
    try {
      $plan = New-CleanupDeletionPlan $state $roots
    } catch [Acf.WorktreeCleanup.RefusalException] {
      if ($script:CleanupIsWindows) {
        $candidate = Get-CleanupPendingReviewCandidate $Layout $state $roots
        if ($null -ne $candidate) {
          $transition = Move-CleanupBoundRequestToReview $Layout $candidate $state $_.Exception.ReasonCode
          if ($transition.Moved) { return New-CleanupResult "review" $state.Target $candidate.Record.RequestId $_.Exception.Message 20 $null }
          return New-CleanupResult "error" $state.Target $candidate.Record.RequestId ("Plan changed and pending review transition failed: " + $transition.Error) 40 $null
        }
      }
      throw
    }
    # Linux reads no queue record: no Linux run creates one, and none may steer a direct run.
    $binding = if ($script:CleanupIsWindows) {
      Get-CleanupQueueBinding $Layout $state $roots $plan
    } else {
      [pscustomobject]@{ Kind = "none"; Record = $null; Path = $null }
    }
    if ($binding.Kind -eq "conflict") {
      $transition = Move-CleanupPendingToTerminal $Layout $binding.Path $binding.Record "review" "queued_inventory_changed" (Get-CleanupPostcondition $state.Target $state.CommonGitDir $null)
      if ($transition.Moved) { return New-CleanupResult "review" $state.Target $binding.Record.RequestId "Live generated-root state no longer matches the queued inventory commitment." 20 $null }
      return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Queued inventory changed and review transition failed: " + $transition.Error) 40 $null
    }
    Assert-CleanupBlockCanBePersisted $state $roots $plan $binding

    Write-CleanupProgress -Phase "probe"
    $access = Invoke-CleanupDeleteAccessProbe $state $plan
    if ($access.Status -eq "blocked") {
      if ($binding.Kind -eq "pending") {
        $record = Update-CleanupQueueRecordBlock $binding.Record $access.Root $access.Class
        Update-CleanupPending $Layout $binding.Path $record
      } else {
        $record = New-CleanupQueueRecord $state $roots $plan $access.Root $access.Class
        [void] (Write-CleanupNewPending $Layout $record)
      }
      return New-CleanupResult "queued" $state.Target $record.RequestId $access.Message 10 $null
    }
    if ($access.Status -ne "success") {
      if ($binding.Kind -eq "pending") {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state "delete_access_uncertain"
        if (-not $transition.Moved) {
          return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Delete-access preflight was uncertain, and the bound request could not move to review: " + $transition.Error) 40 $null
        }
      }
      return New-CleanupResult "review" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $access.Message 20 $null
    }

    if ($null -ne $BeforeDeleteTestHook) {
      & $BeforeDeleteTestHook $state $plan
    }
    Write-CleanupProgress -Phase "delete"
    $deletion = Invoke-CleanupDeletionPlan $state $plan $progress
    if ($deletion.Status -eq "first_entry_blocked") {
      try {
        Write-CleanupProgress -Phase "revalidate"
        $confirmed = Confirm-CleanupFirstEntryExecutionBlock $Layout $state $roots $plan $binding $deletion $BeforeExecutionBlockRevalidationTestHook
      } catch [Acf.WorktreeCleanup.RefusalException] {
        if ($binding.Kind -eq "pending") {
          $transition = Move-CleanupBoundRequestToReview $Layout $binding $state $_.Exception.ReasonCode
          if (-not $transition.Moved) {
            return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Execution-block equality failed, and the bound request could not move to review: " + $transition.Error) 40 $null
          }
        }
        return New-CleanupResult "review" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $_.Exception.Message 20 $null
      } catch {
        if ($binding.Kind -eq "pending") {
          $transition = Move-CleanupBoundRequestToReview $Layout $binding $state "execution_block_confirmation_error"
          if (-not $transition.Moved) {
            return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Execution-block confirmation errored, and the bound request could not move to review: " + $transition.Error) 40 $null
          }
        }
        return New-CleanupResult "error" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $_.Exception.Message 40 $null
      }

      Test-CleanupPlanEntryCurrent $confirmed.State $confirmed.Plan $confirmed.FailedEntry
      if ($confirmed.Binding.Kind -eq "pending") {
        $record = Update-CleanupQueueRecordBlock $confirmed.Binding.Record $confirmed.FailedEntry.RootRelative $confirmed.BlockClass
        Update-CleanupPending $Layout $confirmed.Binding.Path $record
      } else {
        $record = New-CleanupQueueRecord $confirmed.State $confirmed.Roots $confirmed.Plan $confirmed.FailedEntry.RootRelative $confirmed.BlockClass
        [void] (Write-CleanupNewPending $Layout $record)
      }
      $message = "The first planned exact deletion returned Windows $($confirmed.BlockClass) before any planned deletion succeeded; the unchanged plan is pending."
      return New-CleanupResult "queued" $confirmed.State.Target $record.RequestId $message 10 $null
    }
    if ($deletion.Status -ne "success") {
      if ($binding.Kind -eq "pending") {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state "post_probe_deletion_uncertain"
        if (-not $transition.Moved) {
          return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Post-probe deletion became uncertain, and the bound request could not move to review: " + $transition.Error) 40 $null
        }
      }
      return New-CleanupResult "review" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $deletion.Message 20 $null
    }

    try {
      Write-CleanupProgress -Phase "revalidate"
      $postDeleteState = Get-CleanupPostDeleteValidatedState $Layout $state $roots $BeforeGitTestHook
    } catch [Acf.WorktreeCleanup.RefusalException] {
      if ($binding.Kind -eq "pending") {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state $_.Exception.ReasonCode
        if (-not $transition.Moved) {
          return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Rescan failed, and the bound request could not move to review: " + $transition.Error) 40 $null
        }
      }
      return New-CleanupResult "review" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $_.Exception.Message 20 $null
    } catch {
      if ($binding.Kind -eq "pending") {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state "rescan_error"
        if (-not $transition.Moved) {
          return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Rescan errored, and the bound request could not move to review: " + $transition.Error) 40 $null
        }
      }
      return New-CleanupResult "error" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $_.Exception.Message 40 $null
    }
    Write-CleanupProgress -Phase "git-remove"
    $progress.GitAttempted = $true
    try {
      $removal = Invoke-CleanupGitRemoval $postDeleteState
    } catch {
      if ($binding.Kind -eq "pending") {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state "git_tool_error"
        if (-not $transition.Moved) {
          return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Git invocation errored, and the bound request could not move to review: " + $transition.Error) 40 $null
        }
      }
      return New-CleanupResult "error" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $_.Exception.Message 40 $null
    }
    if ($removal.Success) {
      if ($binding.Kind -eq "pending") {
        $transition = Move-CleanupPendingToTerminal $Layout $binding.Path $binding.Record "completed" "removed" $removal.Postcondition
        if (-not $transition.Moved -or -not $transition.Augmented) {
          return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Worktree removed, but terminal queue finalization failed: " + $transition.Error) 40 $null
        }
      }
      return New-CleanupResult "removed" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) "The exact linked worktree and registration were removed; branch/history were untouched." 0 $null
    }

    if ($binding.Kind -eq "pending") {
      $transition = Move-CleanupPendingToTerminal $Layout $binding.Path $binding.Record "review" "git_postcondition_uncertain" $removal.Postcondition
      if (-not $transition.Moved) {
        return New-CleanupResult "error" $state.Target $binding.Record.RequestId ("Git postcondition was uncertain, and the bound request could not move to review: " + $transition.Error) 40 $null
      }
    }
    return New-CleanupResult "review" $state.Target $(if ($binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) "Git removal or its physical/registration postcondition was uncertain; no fallback ran." 20 $null
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $transitionFailure = $null
    $executionStarted = $progress.AttemptedCount -gt 0 -or $progress.DeletedCount -gt 0 -or $progress.GitAttempted
    if ($executionStarted -and $null -ne $state -and $null -ne $binding -and $binding.Kind -eq "pending") {
      try {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state $_.Exception.ReasonCode
        if (-not $transition.Moved) { $transitionFailure = $transition.Error }
      } catch {
        $transitionFailure = $_.Exception.Message
      }
    }
    if ($null -ne $transitionFailure) {
      return New-CleanupResult "error" $targetForResult $binding.Record.RequestId ("The target changed after mutation, and its bound request could not move to review: " + $transitionFailure) 40 $null
    }
    $outcome = if ($executionStarted) { "review" } else { "refused" }
    return New-CleanupResult $outcome $targetForResult $(if ($null -ne $binding -and $binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $_.Exception.Message 20 $null
  } catch {
    $originalError = $_.Exception.Message
    $transitionFailure = $null
    $executionStarted = $progress.AttemptedCount -gt 0 -or $progress.DeletedCount -gt 0 -or $progress.GitAttempted
    if ($executionStarted -and $null -ne $state -and $null -ne $binding -and $binding.Kind -eq "pending") {
      try {
        $transition = Move-CleanupBoundRequestToReview $Layout $binding $state "unexpected_error"
        if (-not $transition.Moved) { $transitionFailure = $transition.Error }
      } catch {
        $transitionFailure = $_.Exception.Message
      }
    }
    if ($null -ne $transitionFailure) {
      $originalError = $originalError + " Bound-request review transition also failed: " + $transitionFailure
    }
    return New-CleanupResult "error" $targetForResult $(if ($null -ne $binding -and $binding.Kind -eq "pending") { $binding.Record.RequestId } else { $null }) $originalError 40 $null
  }
}

function Test-CleanupRequestIdElsewhere {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $RequestId,
    [Parameter(Mandatory)] [string] $PendingPath
  )

  foreach ($root in @($Layout.PendingRoot, $Layout.CompletedRoot, $Layout.ReviewRoot)) {
    $candidate = Join-Path $root ($RequestId + ".json")
    if ([string]::Equals($candidate, $PendingPath, $script:CleanupComparison)) { continue }
    if (Test-CleanupPathExists $candidate) { return $true }
  }
  return $false
}

function Invoke-CleanupDrainRecord {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [Parameter(Mandatory)] [string] $PendingPath,
    [AllowNull()] [scriptblock] $BeforeDeleteTestHook,
    [AllowNull()] [scriptblock] $BeforeExecutionBlockRevalidationTestHook,
    [AllowNull()] [scriptblock] $BeforeGitTestHook
  )

  $record = $null
  try {
    $record = Read-CleanupQueueFile $PendingPath "pending"
  } catch [Acf.WorktreeCleanup.QueueFormatException] {
    [void] (Move-CleanupEvidenceToReview $Layout $PendingPath $_.Exception.ReasonCode)
    return [pscustomobject]@{ Outcome = "review"; Message = $_.Exception.Message }
  }

  if (Test-CleanupRequestIdElsewhere $Layout $record.RequestId $PendingPath) {
    [void] (Move-CleanupEvidenceToReview $Layout $PendingPath "duplicate_request_id")
    return [pscustomobject]@{ Outcome = "review"; Message = "A duplicate request ID was preserved as review evidence." }
  }

  Write-CleanupProgress -Phase "planning"
  $state = $null
  try {
    $validated = Get-CleanupValidatedSubmission $Layout $record.WorktreePath $record.ExpectedHead $record.GeneratedRoots
    $state = $validated.State
    $roots = $validated.Roots
    $plan = New-CleanupDeletionPlan $state $roots
    Assert-CleanupStateMatchesRecord $state $record $roots $plan
    $binding = Get-CleanupQueueBinding $Layout $state $roots $plan
    if ($binding.Kind -ne "pending" -or $binding.Path -cne $PendingPath -or $binding.Record.RequestId -cne $record.RequestId) {
      Throw-CleanupRefusal "queued_binding_changed" "The drain record no longer has one exact pending queue binding."
    }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" (ConvertTo-CleanupReasonCode $_.Exception.ReasonCode) $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
  } catch {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "validation_error" $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
  }

  Write-CleanupProgress -Phase "probe"
  $access = Invoke-CleanupDeleteAccessProbe $state $plan
  if ($access.Status -eq "blocked") {
    try {
      $updated = Update-CleanupQueueRecordBlock $record $access.Root $access.Class
      Update-CleanupPending $Layout $PendingPath $updated
      return [pscustomobject]@{ Outcome = "pending"; Message = $access.Message }
    } catch {
      return [pscustomobject]@{ Outcome = "error"; Message = $_.Exception.Message }
    }
  }
  if ($access.Status -ne "success") {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "delete_access_uncertain" $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $access.Message }
  }

  if ($null -ne $BeforeDeleteTestHook) {
    & $BeforeDeleteTestHook $state $plan
  }
  $progress = [pscustomobject]@{ AttemptedCount = 0; DeletedCount = 0; GitAttempted = $false }
  Write-CleanupProgress -Phase "delete"
  $deletion = Invoke-CleanupDeletionPlan $state $plan $progress
  if ($deletion.Status -eq "first_entry_blocked") {
    try {
      Write-CleanupProgress -Phase "revalidate"
      $confirmed = Confirm-CleanupFirstEntryExecutionBlock $Layout $state $roots $plan $binding $deletion $BeforeExecutionBlockRevalidationTestHook
      if ($confirmed.Binding.Kind -ne "pending" -or $confirmed.Binding.Path -cne $PendingPath -or
          $confirmed.Binding.Record.RequestId -cne $record.RequestId) {
        Throw-CleanupRefusal "execution_block_queue_changed" "The drain request changed during execution-block confirmation."
      }
      Test-CleanupPlanEntryCurrent $confirmed.State $confirmed.Plan $confirmed.FailedEntry
      $updated = Update-CleanupQueueRecordBlock $confirmed.Binding.Record $confirmed.FailedEntry.RootRelative $confirmed.BlockClass
      Update-CleanupPending $Layout $confirmed.Binding.Path $updated
      return [pscustomobject]@{ Outcome = "pending"; Message = "The first planned exact deletion remains blocked before any planned deletion succeeded." }
    } catch [Acf.WorktreeCleanup.RefusalException] {
      $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
      $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" (ConvertTo-CleanupReasonCode $_.Exception.ReasonCode) $post
      return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
    } catch {
      $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
      $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "execution_block_confirmation_error" $post
      return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
    }
  }
  if ($deletion.Status -ne "success") {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "post_probe_deletion_uncertain" $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $deletion.Message }
  }

  try {
    Write-CleanupProgress -Phase "revalidate"
    $postDeleteState = Get-CleanupPostDeleteValidatedState $Layout $state $roots $BeforeGitTestHook
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" (ConvertTo-CleanupReasonCode $_.Exception.ReasonCode) $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
  } catch {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "rescan_error" $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
  }

  try {
    Write-CleanupProgress -Phase "git-remove"
    $progress.GitAttempted = $true
    $removal = Invoke-CleanupGitRemoval $postDeleteState
  } catch {
    $post = Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "git_tool_error" $post
    return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = $_.Exception.Message }
  }
  if ($removal.Success) {
    $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "completed" "removed" $removal.Postcondition
    if ($transition.Moved -and $transition.Augmented) {
      return [pscustomobject]@{ Outcome = "completed"; Message = "The pending exact worktree was removed." }
    }
    return [pscustomobject]@{ Outcome = "error"; Message = "Worktree removal succeeded but terminal queue finalization failed: $($transition.Error)" }
  }

  $transition = Move-CleanupPendingToTerminal $Layout $PendingPath $record "review" "git_postcondition_uncertain" $removal.Postcondition
  return [pscustomobject]@{ Outcome = if ($transition.Moved) { "review" } else { "error" }; Message = "Git removal or its postcondition was uncertain; no fallback ran." }
}

function Invoke-CleanupDrainLocked {
  param(
    [Parameter(Mandatory)] [psobject] $Layout,
    [AllowNull()] [scriptblock] $BeforeDeleteTestHook,
    [AllowNull()] [scriptblock] $BeforeExecutionBlockRevalidationTestHook,
    [AllowNull()] [scriptblock] $BeforeGitTestHook
  )

  $counts = @{ completed = 0; pending = 0; review = 0; error = 0 }
  $children = [Collections.Generic.List[object]]::new()
  foreach ($entry in @(
    [pscustomobject]@{ Disposition = "pending"; Root = $Layout.PendingRoot },
    [pscustomobject]@{ Disposition = "completed"; Root = $Layout.CompletedRoot },
    [pscustomobject]@{ Disposition = "review"; Root = $Layout.ReviewRoot }
  )) {
    foreach ($path in [IO.Directory]::EnumerateFileSystemEntries($entry.Root, "*", [IO.SearchOption]::TopDirectoryOnly)) {
      $name = [IO.Path]::GetFileName($path)
      if ($name.EndsWith(".json", [StringComparison]::OrdinalIgnoreCase) -or
          $name.EndsWith(".part", [StringComparison]::OrdinalIgnoreCase)) {
        $children.Add([pscustomobject]@{ Disposition = $entry.Disposition; Path = $path; Name = $name })
      }
    }
  }

  foreach ($child in @($children | Sort-Object -Property Disposition, Path -CaseSensitive)) {
    try {
      Write-CleanupProgress -Phase "planning"
      if ($child.Name.EndsWith(".part", [StringComparison]::OrdinalIgnoreCase)) {
        [void] (Move-CleanupEvidenceToReview $Layout $child.Path "orphan_part")
        $counts.review++
        continue
      }
      if ($child.Disposition -eq "pending") {
        $item = Invoke-CleanupDrainRecord $Layout $child.Path $BeforeDeleteTestHook $BeforeExecutionBlockRevalidationTestHook $BeforeGitTestHook
        $counts[$item.Outcome]++
        continue
      }

      try {
        $record = Read-CleanupQueueFile $child.Path $child.Disposition
      } catch [Acf.WorktreeCleanup.QueueFormatException] {
        [void] (Move-CleanupEvidenceToReview $Layout $child.Path $_.Exception.ReasonCode)
        $counts.review++
        continue
      }
      if ($null -eq $record.Terminal) {
        $record.Terminal = [pscustomobject]@{
          At = Get-CleanupTimestamp
          Outcome = $child.Disposition
          ReasonCode = "recovered_terminal_base"
          Physical = (Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null).Physical
          Registration = (Get-CleanupPostcondition $record.WorktreePath $record.CommonGitDir $null).Registration
          GitExit = $null
        }
        $temporary = Write-CleanupQueueTemp ([IO.Path]::GetDirectoryName($child.Path)) $record $child.Disposition
        $replaceError = [Acf.WorktreeCleanup.Native]::Replace($temporary, $child.Path)
        if ($replaceError -ne 0) {
          [void] (Move-CleanupEvidenceToReview $Layout $temporary "terminal_recovery_failed")
          $counts.error++
          continue
        }
        $counts[$child.Disposition]++
      }
    } catch {
      $counts.error++
    }
  }

  $exitCode = if ($counts.error -gt 0) { 40 } elseif ($counts.review -gt 0) { 20 } elseif ($counts.pending -gt 0) { 10 } else { 0 }
  $message = "Drain pass complete: completed=$($counts.completed), pending=$($counts.pending), review=$($counts.review), error=$($counts.error)."
  return New-CleanupResult "drain_complete" $null $null $message $exitCode $counts
}

function Invoke-CleanupInternal {
  <# Internal test seam: callers must dot-source this tracked file and supply an internal layout value. #>
  [CmdletBinding(DefaultParameterSetName = "Direct")]
  param(
    [Parameter(Mandatory)] [psobject] $Layout,

    [Parameter(Mandatory, ParameterSetName = "Direct")]
    [string] $WorktreePath,

    [Parameter(Mandatory, ParameterSetName = "Direct")]
    [string] $ExpectedHead,

    [Parameter(ParameterSetName = "Direct")]
    [AllowEmptyCollection()]
    [string[]] $GeneratedRoot = @(),

    [AllowNull()]
    [scriptblock] $BeforeDeleteTestHook,

    [AllowNull()]
    [scriptblock] $BeforeExecutionBlockRevalidationTestHook,

    [AllowNull()]
    [scriptblock] $BeforeGitTestHook,

    [AllowNull()]
    [scriptblock] $ProgressClock,

    [AllowNull()]
    [scriptblock] $ProgressWriter,

    [Parameter(Mandatory, ParameterSetName = "Drain")]
    [switch] $Drain
  )

  Stop-CleanupProgress
  try {
    if (-not $script:CleanupIsWindows -and -not $script:CleanupIsLinux) {
      return New-CleanupResult "refused" $(if ($Drain) { $null } else { $WorktreePath }) $null "This program supports Windows and Linux only." 20 $null
    }
    if ($Drain -and -not $script:CleanupIsWindows) {
      return New-CleanupResult "refused" $null $null "Drain is Windows-only: on Linux no deletion error creates a pending request, so there is nothing to drain." 20 $null
    }
    if (-not $Drain) {
      $submitted = Get-CanonicalCleanupPath $WorktreePath -RequireAbsolute
      if (Test-CleanupPathsOverlap $submitted $Layout.QueueRoot) {
        return New-CleanupResult "refused" $WorktreePath $null "The submitted worktree and cleanup queue runtime must be disjoint." 20 $null
      }
    }
    Initialize-CleanupLayout $Layout
    $lock = Open-CleanupLock $Layout
    if (-not $lock.Acquired) {
      return New-CleanupResult "busy" $(if ($Drain) { $null } else { $WorktreePath }) $null "Another cleanup invocation holds the exclusive lock." 30 $null
    }
    if ($PSBoundParameters.ContainsKey("ProgressWriter") -and $null -ne $ProgressWriter) {
      Start-CleanupProgress -Clock $ProgressClock -Writer $ProgressWriter
    }
    try {
      if ($Drain) {
        return Invoke-CleanupDrainLocked $Layout $BeforeDeleteTestHook $BeforeExecutionBlockRevalidationTestHook $BeforeGitTestHook
      }
      return Invoke-CleanupDirectLocked $Layout $WorktreePath $ExpectedHead $GeneratedRoot $BeforeDeleteTestHook $BeforeExecutionBlockRevalidationTestHook $BeforeGitTestHook
    } finally {
      try {
        $lock.Stream.Dispose()
      } catch {
        # Lock disposal is process-terminal cleanup; the OS releases the handle at exit.
        # It must never discard an established result or downgrade a proved outcome.
      } finally {
        Stop-CleanupProgress
      }
    }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    return New-CleanupResult "refused" $(if ($Drain) { $null } else { $WorktreePath }) $null $_.Exception.Message 20 $null
  } catch {
    return New-CleanupResult "error" $(if ($Drain) { $null } else { $WorktreePath }) $null $_.Exception.Message 40 $null
  }
}

if ($MyInvocation.InvocationName -ne ".") {
  try {
    $layout = Get-ProductionCleanupLayout
    if ($PSCmdlet.ParameterSetName -eq "Drain") {
      $result = Invoke-CleanupInternal -Layout $layout -Drain -ProgressWriter $script:CleanupConsoleProgressWriter
    } elseif ([string]::IsNullOrWhiteSpace($WorktreePath) -or [string]::IsNullOrWhiteSpace($ExpectedHead)) {
      $result = New-CleanupResult "error" $null $null "Direct mode requires both -WorktreePath and -ExpectedHead." 40 $null
    } else {
      $result = Invoke-CleanupInternal -Layout $layout -WorktreePath $WorktreePath -ExpectedHead $ExpectedHead -GeneratedRoot $GeneratedRoot -ProgressWriter $script:CleanupConsoleProgressWriter
    }
  } catch [Acf.WorktreeCleanup.RefusalException] {
    $result = New-CleanupResult "refused" $WorktreePath $null $_.Exception.Message 20 $null
  } catch {
    $result = New-CleanupResult "error" $WorktreePath $null $_.Exception.Message 40 $null
  }
  try { Write-CleanupResult $result } catch { }
  exit $result.ExitCode
}
