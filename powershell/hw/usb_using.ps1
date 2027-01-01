#Requires -Version 5.1
<#
.SYNOPSIS
    Finds the processes (PID / process name) that hold open handles on USB drives.
.DESCRIPTION
    Scans system-wide kernel handle tables (the same method tools like handle.exe
    use) and reports every process with an open file handle on a USB-backed
    volume. By default it scans all USB drives; use -DriveLetter to target
    specific drives. With -IncludeFiles each open path is listed.

    Note: an open handle means the process is "using" the drive (e.g. blocking
    safe removal); it does not necessarily mean data is actively transferring.
.EXAMPLE
    .\usb_using.ps1
.EXAMPLE
    .\usb_using.ps1 -DriveLetter F
.EXAMPLE
    .\usb_using.ps1 -DriveLetter F -IncludeFiles | Out-GridView
.EXAMPLE
    .\usb_using.ps1 -AsObject | Where-Object ProcessName -eq 'explorer'
#>
[CmdletBinding()]
param(
    # Target drive letters, e.g. 'F', 'F:' or 'F','H'. Default: all USB drives.
    [string[]]$DriveLetter,

    # List every open path instead of one summary row per process.
    [switch]$IncludeFiles,

    # Return objects to the pipeline instead of formatted tables.
    [switch]$AsObject,

    # Per-handle name query timeout in milliseconds (avoids hanging on pipes).
    [int]$QueryTimeoutMs = 250
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT') {
    throw 'This script requires Windows.'
}

# C# type names carry a source-hash suffix so a stale copy compiled in an
# earlier invocation of the same PowerShell session is never reused.
$nativeSourceTemplate = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

public sealed class __ENTRY__
{
    public int Pid;
    public long HandleValue;
    public string Name;
    public bool NameTimedOut;
}

public static class __NATIVE__
{
    const int SystemExtendedHandleInformation = 64;
    const int ObjectNameInformation = 1;
    const int ObjectTypeInformation = 2;
    const int ProcessDuplicateHandle = 0x0040;
    const int DuplicateSameAccess = 2;
    const int StatusInfoLengthMismatch = unchecked((int)0xC0000004);

    public static int LastAccessDeniedProcessCount;
    public static int LastTimedOutHandleCount;

    [DllImport("ntdll.dll")]
    static extern int NtQuerySystemInformation(int informationClass,
        IntPtr buffer, int length, out int returnLength);

    [DllImport("ntdll.dll")]
    static extern int NtQueryObject(IntPtr handle, int informationClass,
        IntPtr buffer, int length, out int returnLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(int desiredAccess,
        bool inheritHandle, int processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DuplicateHandle(IntPtr sourceProcessHandle,
        IntPtr sourceHandle, IntPtr targetProcessHandle,
        out IntPtr targetHandle, int desiredAccess,
        bool inheritHandle, int options);

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll")]
    static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint QueryDosDevice(string deviceName,
        char[] targetPath, int maxChars);

    public static string GetDevicePath(string driveWithColon)
    {
        if (driveWithColon == null) throw new ArgumentNullException("driveWithColon");
        string normalized = driveWithColon.Trim();
        if (!normalized.EndsWith(":")) normalized = normalized + ":";
        char[] buffer = new char[2048];
        uint length = QueryDosDevice(normalized, buffer, buffer.Length);
        if (length == 0) return null;
        return new string(buffer, 0, (int)length).TrimEnd('\0');
    }

    static string ReadUnicodeString(IntPtr queryBuffer)
    {
        int length = (ushort)Marshal.ReadInt16(queryBuffer, 0);
        IntPtr namePointer = Marshal.ReadIntPtr(queryBuffer,
            IntPtr.Size == 8 ? 8 : 4);
        if (namePointer == IntPtr.Zero || length == 0) return string.Empty;
        return Marshal.PtrToStringUni(namePointer, length / 2);
    }

    static IntPtr QueryObjectInformation(IntPtr handle, int informationClass,
        out int status)
    {
        int size = 1024;
        for (int attempt = 0; attempt < 6; attempt++)
        {
            IntPtr buffer = Marshal.AllocHGlobal(size);
            int returnedLength;
            int result = NtQueryObject(handle, informationClass,
                buffer, size, out returnedLength);
            if (result == 0)
            {
                status = 0;
                return buffer;
            }
            Marshal.FreeHGlobal(buffer);
            if (result != StatusInfoLengthMismatch)
            {
                status = result;
                return IntPtr.Zero;
            }
            size = size * 4;
        }
        status = StatusInfoLengthMismatch;
        return IntPtr.Zero;
    }

    static string QueryNameWithTimeout(IntPtr handle, int timeoutMs,
        out bool timedOut)
    {
        Task<string> task = Task.Factory.StartNew(() =>
        {
            int status;
            IntPtr buffer = QueryObjectInformation(handle,
                ObjectNameInformation, out status);
            if (buffer == IntPtr.Zero) return null;
            try
            {
                return ReadUnicodeString(buffer);
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }
        });

        try
        {
            if (task.Wait(timeoutMs))
            {
                timedOut = false;
                return task.Result;
            }
        }
        catch (AggregateException)
        {
            timedOut = false;
            return null;
        }

        timedOut = true;
        return null;
    }

    static bool MatchesPrefix(string name, string prefix)
    {
        if (name == null || prefix == null) return false;
        if (name.Length < prefix.Length) return false;
        if (string.Compare(name, 0, prefix, 0, prefix.Length,
                StringComparison.OrdinalIgnoreCase) != 0)
        {
            return false;
        }
        // Require a path boundary so HarddiskVolume3 does not match
        // HarddiskVolume30.
        return name.Length == prefix.Length || name[prefix.Length] == '\\';
    }

    public static List<__ENTRY__> ScanFileHandles(string[] volumeDevicePaths,
        int timeoutMs)
    {
        if (volumeDevicePaths == null || volumeDevicePaths.Length == 0)
            throw new ArgumentException("volumeDevicePaths");

        LastAccessDeniedProcessCount = 0;
        LastTimedOutHandleCount = 0;

        int returnedLength;
        int size = 1 << 20;
        IntPtr buffer = IntPtr.Zero;
        while (true)
        {
            buffer = Marshal.AllocHGlobal(size);
            int status = NtQuerySystemInformation(SystemExtendedHandleInformation,
                buffer, size, out returnedLength);
            if (status == 0) break;
            Marshal.FreeHGlobal(buffer);
            buffer = IntPtr.Zero;
            if (status != StatusInfoLengthMismatch)
            {
                throw new InvalidOperationException(
                    "NtQuerySystemInformation failed with status 0x" +
                    status.ToString("X8"));
            }
            size = returnedLength + (1 << 20);
        }

        var results = new List<__ENTRY__>();
        var typeNames = new Dictionary<ushort, string>();
        var processHandles = new Dictionary<int, IntPtr>();
        var failedProcesses = new HashSet<int>();
        int entrySize = 3 * IntPtr.Size + 16;
        long count = Marshal.ReadIntPtr(buffer, 0).ToInt64();
        IntPtr entries = IntPtr.Add(buffer, 2 * IntPtr.Size);

        try
        {
            for (long index = 0; index < count; index++)
            {
                IntPtr entry = IntPtr.Add(entries, (int)(index * entrySize));
                int pid = Marshal.ReadIntPtr(entry, IntPtr.Size).ToInt32();
                long handleValue =
                    Marshal.ReadIntPtr(entry, 2 * IntPtr.Size).ToInt64();
                ushort typeIndex =
                    (ushort)Marshal.ReadInt16(entry, 3 * IntPtr.Size + 6);

                if (failedProcesses.Contains(pid)) continue;

                IntPtr processHandle;
                if (!processHandles.TryGetValue(pid, out processHandle))
                {
                    processHandle = OpenProcess(ProcessDuplicateHandle,
                        false, pid);
                    if (processHandle == IntPtr.Zero)
                    {
                        failedProcesses.Add(pid);
                        continue;
                    }
                    processHandles[pid] = processHandle;
                }

                IntPtr duplicate = IntPtr.Zero;
                bool duplicated = false;

                string typeName;
                if (!typeNames.TryGetValue(typeIndex, out typeName))
                {
                    if (!DuplicateHandle(processHandle, new IntPtr(handleValue),
                            GetCurrentProcess(), out duplicate, 0, false,
                            DuplicateSameAccess))
                    {
                        continue;
                    }
                    duplicated = true;
                    int queryStatus;
                    IntPtr typeBuffer = QueryObjectInformation(duplicate,
                        ObjectTypeInformation, out queryStatus);
                    typeName = null;
                    if (typeBuffer != IntPtr.Zero)
                    {
                        try { typeName = ReadUnicodeString(typeBuffer); }
                        finally { Marshal.FreeHGlobal(typeBuffer); }
                    }
                    typeNames[typeIndex] = typeName;
                }

                if (typeName != "File")
                {
                    if (duplicated) CloseHandle(duplicate);
                    continue;
                }

                if (!duplicated)
                {
                    if (!DuplicateHandle(processHandle, new IntPtr(handleValue),
                            GetCurrentProcess(), out duplicate, 0, false,
                            DuplicateSameAccess))
                    {
                        continue;
                    }
                }

                bool timedOut;
                string name = QueryNameWithTimeout(duplicate, timeoutMs,
                    out timedOut);
                // On timeout the query thread may still be using the duplicate;
                // deliberately leak that one handle instead of closing it.
                if (!timedOut) CloseHandle(duplicate);

                if (name == null)
                {
                    if (timedOut) LastTimedOutHandleCount++;
                    continue;
                }

                for (int p = 0; p < volumeDevicePaths.Length; p++)
                {
                    if (!MatchesPrefix(name, volumeDevicePaths[p])) continue;
                    __ENTRY__ item = new __ENTRY__();
                    item.Pid = pid;
                    item.HandleValue = handleValue;
                    item.Name = name;
                    results.Add(item);
                    break;
                }
            }
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
            foreach (KeyValuePair<int, IntPtr> pair in processHandles)
            {
                CloseHandle(pair.Value);
            }
            LastAccessDeniedProcessCount = failedProcesses.Count;
        }
        return results;
    }
}
'@

$sourceHash = [BitConverter]::ToString(
    [Security.Cryptography.SHA256]::Create().ComputeHash(
        [Text.Encoding]::UTF8.GetBytes($nativeSourceTemplate))).Replace('-', '').Substring(0, 12)
$nativeTypeName = "UsbUsageNative_$sourceHash"
$entryTypeName = "UsbUsageHandleEntry_$sourceHash"
$nativeSource = $nativeSourceTemplate.
    Replace('__NATIVE__', $nativeTypeName).
    Replace('__ENTRY__', $entryTypeName)

if (-not ($nativeTypeName -as [type])) {
    Add-Type -TypeDefinition $nativeSource
}
$nativeType = $nativeTypeName -as [type]

# --- Resolve which volumes to scan -----------------------------------------

$targets = @()
if ($DriveLetter) {
    foreach ($requested in $DriveLetter) {
        $letter = $requested.Trim().TrimEnd(':').ToUpperInvariant()
        if ($letter.Length -ne 1 -or $letter -notmatch '^[A-Z]$') {
            throw "Invalid drive letter '$requested'."
        }
        $partition = Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue
        if (-not $partition) {
            throw "Drive ${letter}: was not found."
        }
        $disk = $partition | Get-Disk
        $targets += @{
            Letter  = "${letter}:"
            BusType = [string]$disk.BusType
        }
    }
} else {
    $usbDisks = Get-Disk -ErrorAction SilentlyContinue |
        Where-Object BusType -eq 'USB'
    foreach ($disk in $usbDisks) {
        $volumes = Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue |
            Get-Volume -ErrorAction SilentlyContinue |
            Where-Object DriveLetter
        foreach ($volume in $volumes) {
            $targets += @{
                Letter  = "$($volume.DriveLetter):"
                BusType = 'USB'
            }
        }
    }
    if (-not $targets) {
        throw 'No USB drives found. Connect a USB drive or use -DriveLetter to target specific drives.'
    }
}

# Deduplicate letters while preserving order.
$seen = @{}
$targets = @($targets | Where-Object { -not $seen[$_.Letter]++ })

$deviceMap = foreach ($target in $targets) {
    $devicePath = $nativeType::GetDevicePath($target.Letter)
    if (-not $devicePath) {
        Write-Warning "Could not resolve the device path for $($target.Letter); skipping."
        continue
    }
    [pscustomobject]@{
        Letter     = $target.Letter
        BusType    = $target.BusType
        DevicePath = $devicePath
    }
}
if (-not $deviceMap) {
    throw 'No scannable volumes resolved.'
}

# --- Scan open handles -----------------------------------------------------

$scanList = @($deviceMap | ForEach-Object { $_.DevicePath })
Write-Host "Scanning open handles on: $(($deviceMap | ForEach-Object { "$($_.Letter) ($($_.BusType))" }) -join ', ') ..."
$raw = @($nativeType::ScanFileHandles([string[]]$scanList, $QueryTimeoutMs))

$processNames = @{}
function Resolve-ProcessName {
    param([int]$Id)

    if (-not $processNames.ContainsKey($Id)) {
        $processNames[$Id] = try {
            (Get-Process -Id $Id -ErrorAction Stop).Name
        } catch {
            '<unknown>'
        }
    }
    return $processNames[$Id]
}

$detail = foreach ($item in $raw) {
    foreach ($map in $deviceMap) {
        $prefix = $map.DevicePath
        if (-not $item.Name.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        if ($item.Name.Length -ne $prefix.Length -and $item.Name[$prefix.Length] -ne '\') {
            continue
        }
        $path = if ($item.Name.Length -eq $prefix.Length) {
            "$($map.Letter)\"
        } else {
            $map.Letter + $item.Name.Substring($prefix.Length)
        }
        [pscustomobject]@{
            DriveLetter = $map.Letter
            Pid         = $item.Pid
            ProcessName = Resolve-ProcessName -Id $item.Pid
            Path        = $path
            HandleValue = $item.HandleValue
        }
        break
    }
}
$detail = @($detail)

$summary = @(
    $detail |
        Group-Object DriveLetter, Pid |
        ForEach-Object {
            $first = $_.Group[0]
            [pscustomobject]@{
                DriveLetter = $first.DriveLetter
                Pid         = $first.Pid
                ProcessName = $first.ProcessName
                OpenHandles = $_.Count
                SamplePath  = $first.Path
            }
        }
) | Sort-Object DriveLetter, Pid
$summary = @($summary)

# --- Report ----------------------------------------------------------------

if ($nativeType::LastAccessDeniedProcessCount -gt 0) {
    Write-Warning "$($nativeType::LastAccessDeniedProcessCount) process(es) could not be inspected (access denied). Run elevated for full coverage."
}
$timedOut = $nativeType::LastTimedOutHandleCount
if ($timedOut -gt 0) {
    Write-Warning "$timedOut handle name(s) could not be resolved within ${QueryTimeoutMs} ms and were skipped. Raise -QueryTimeoutMs if results look incomplete."
}

if ($AsObject) {
    if ($IncludeFiles) {
        $detail | Sort-Object DriveLetter, Pid, Path
    } else {
        $summary
    }
} else {
    if ($summary.Count -eq 0) {
        Write-Warning 'No processes are holding open handles on the scanned drives.'
    }
    $summary | Format-Table -AutoSize
    if ($IncludeFiles) {
        ''
        $detail | Sort-Object DriveLetter, Pid, Path |
            Format-Table DriveLetter, Pid, ProcessName, Path -AutoSize
    }
}
