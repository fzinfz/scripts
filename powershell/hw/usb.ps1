#Requires -Version 5.1
<#
.SYNOPSIS
    Lists negotiated speed and maximum descriptor power for connected USB devices.
.DESCRIPTION
    Enumerates every present USB hub and port using Windows USB hub IOCTLs.
    Speed is the current negotiated link speed. MaxPowerMA is calculated from
    the active USB configuration descriptor; it is not real-time power usage.
.EXAMPLE
    .\usb.ps1
.EXAMPLE
    .\usb.ps1 -AsObject | Export-Csv .\usb-inventory.csv -NoTypeInformation
#>
[CmdletBinding()]
param(
    # Return objects for further processing instead of printing a table.
    [switch]$AsObject,
    # Show the Vendor column (Manufacturer from PnP) in the table output.
    [switch]$v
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
using System.Text;

public sealed class __CONNECTION_TYPE__
{
    public string HubPath;
    public string HubInstanceId;
    public uint Port;
    public string DriverKeyName;
    public ushort Vid;
    public ushort Pid;
    public ushort BcdUsb;
    public byte SpeedCode;
    public byte LegacySpeedCode;
    public bool HasSpeedV2;
    public uint SupportedProtocols;
    public uint SpeedFlags;
    public bool HasSspInfo;
    public uint RxSpeedAttribute;
    public uint TxSpeedAttribute;
    public uint RxLaneCount;
    public uint TxLaneCount;
    public byte ConnectionStatus;
    public byte CurrentConfigurationValue;
    public int MaxPowerRaw;
    public byte ConfigurationAttributes;
    public string Error;
}

public static class __NATIVE_TYPE__
{
    // Windows USB hub IOCTLs from usbiodef.h / usbioctl.h.
    const uint IOCTL_USB_GET_HUB_INFORMATION_EX = 0x00220454;
    const uint IOCTL_USB_GET_NODE_INFORMATION = 0x00220408;
    const uint IOCTL_USB_GET_DESCRIPTOR_FROM_NODE_CONNECTION = 0x00220410;
    const uint IOCTL_USB_GET_NODE_CONNECTION_DRIVERKEY_NAME = 0x00220420;
    const uint IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX = 0x00220448;
    const uint IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2 = 0x0022045C;
    const uint IOCTL_USB_GET_NODE_CONNECTION_SUPERSPEEDPLUS_INFORMATION = 0x00220484;
    const int DeviceConnected = 1;

    [StructLayout(LayoutKind.Sequential)]
    struct SP_DEVICE_INTERFACE_DATA
    {
        public int cbSize;
        public Guid InterfaceClassGuid;
        public int Flags;
        public IntPtr Reserved;
    }

    [DllImport("setupapi.dll", SetLastError = true)]
    static extern IntPtr SetupDiGetClassDevs(
        ref Guid ClassGuid, IntPtr Enumerator, IntPtr hwndParent, uint Flags);

    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiEnumDeviceInterfaces(
        IntPtr DeviceInfoSet, IntPtr DeviceInfoData, ref Guid InterfaceClassGuid,
        uint MemberIndex, ref SP_DEVICE_INTERFACE_DATA DeviceInterfaceData);

    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool SetupDiGetDeviceInterfaceDetail(
        IntPtr DeviceInfoSet, ref SP_DEVICE_INTERFACE_DATA DeviceInterfaceData,
        IntPtr DeviceInterfaceDetailData, uint DeviceInterfaceDetailDataSize,
        out uint RequiredSize, IntPtr DeviceInfoData);

    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiDestroyDeviceInfoList(IntPtr DeviceInfoSet);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFile(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition,
        uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(
        IntPtr hDevice, uint dwIoControlCode, byte[] lpInBuffer,
        uint nInBufferSize, byte[] lpOutBuffer, uint nOutBufferSize,
        out uint lpBytesReturned, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    static ushort ReadUInt16(byte[] buffer, int offset)
    {
        return (ushort)(buffer[offset] | (buffer[offset + 1] << 8));
    }

    static void WriteUInt16(byte[] buffer, int offset, ushort value)
    {
        buffer[offset] = (byte)value;
        buffer[offset + 1] = (byte)(value >> 8);
    }

    static string HubInstanceIdFromPath(string path)
    {
        string value = path.StartsWith(@"\\?\") ? path.Substring(4) : path;
        int guidStart = value.IndexOf("#{", StringComparison.Ordinal);
        if (guidStart >= 0) value = value.Substring(0, guidStart);
        return value.Replace('#', '\\');
    }

    static int GetHighestPortNumber(IntPtr hub)
    {
        byte[] output = new byte[256];
        uint returned;
        if (DeviceIoControl(hub, IOCTL_USB_GET_HUB_INFORMATION_EX,
                null, 0, output, (uint)output.Length, out returned, IntPtr.Zero))
        {
            return ReadUInt16(output, 4);
        }

        // Compatibility fallback for hub drivers without HUB_INFORMATION_EX.
        if (DeviceIoControl(hub, IOCTL_USB_GET_NODE_INFORMATION,
                null, 0, output, (uint)output.Length, out returned, IntPtr.Zero))
        {
            return output[6];
        }
        return 0;
    }

    static string GetDeviceDriverKeyName(IntPtr hub, uint port)
    {
        byte[] input = new byte[4096];
        byte[] output = new byte[4096];
        BitConverter.GetBytes(port).CopyTo(input, 0);
        uint returned;
        if (!DeviceIoControl(hub, IOCTL_USB_GET_NODE_CONNECTION_DRIVERKEY_NAME,
                input, (uint)input.Length, output, (uint)output.Length,
                out returned, IntPtr.Zero))
        {
            return null;
        }

        int actualLength = BitConverter.ToInt32(output, 4);
        int textBytes = Math.Min(Math.Max(actualLength - 8, 0), output.Length - 8);
        if (textBytes <= 0) return null;
        return Encoding.Unicode.GetString(output, 8, textBytes).TrimEnd('\0');
    }

    static void ReadModernSpeed(IntPtr hub, __CONNECTION_TYPE__ connection)
    {
        connection.LegacySpeedCode = connection.SpeedCode;

        // The legacy EX request reports at most HighSpeed. V2 supplies the
        // SuperSpeed/SuperSpeedPlus operating flags.
        byte[] input = new byte[16];
        byte[] output = new byte[16];
        BitConverter.GetBytes(connection.Port).CopyTo(input, 0);
        BitConverter.GetBytes(16u).CopyTo(input, 4);
        BitConverter.GetBytes(4u).CopyTo(input, 8); // SupportedUsbProtocols.Usb300.
        uint returned;
        if (!DeviceIoControl(hub, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2,
                input, 16, output, 16, out returned, IntPtr.Zero))
        {
            return;
        }

        connection.HasSpeedV2 = true;
        connection.SupportedProtocols = BitConverter.ToUInt32(output, 8);
        connection.SpeedFlags = BitConverter.ToUInt32(output, 12);

        // Bit 0: operating at SuperSpeed or higher.
        // Bit 2: operating at SuperSpeedPlus or higher.
        if ((connection.SpeedFlags & 0x5) != 0)
            connection.SpeedCode = 3;
        if ((connection.SpeedFlags & 0x4) == 0) return;

        // Windows 11 24H2+: query per-direction speed attributes and lanes.
        byte[] sspInput = new byte[24];
        byte[] sspOutput = new byte[24];
        BitConverter.GetBytes(connection.Port).CopyTo(sspInput, 0);
        BitConverter.GetBytes(24u).CopyTo(sspInput, 4);
        if (!DeviceIoControl(hub, IOCTL_USB_GET_NODE_CONNECTION_SUPERSPEEDPLUS_INFORMATION,
                sspInput, 24, sspOutput, 24, out returned, IntPtr.Zero) || returned < 24)
        {
            return;
        }

        connection.HasSspInfo = true;
        connection.RxSpeedAttribute = BitConverter.ToUInt32(sspOutput, 8);
        connection.RxLaneCount = BitConverter.ToUInt32(sspOutput, 12) + 1;
        connection.TxSpeedAttribute = BitConverter.ToUInt32(sspOutput, 16);
        connection.TxLaneCount = BitConverter.ToUInt32(sspOutput, 20) + 1;
    }

    static void ReadConfigurationPower(IntPtr hub, __CONNECTION_TYPE__ connection,
        byte configurationCount)
    {
        connection.MaxPowerRaw = -1;
        for (byte index = 0; index < configurationCount; index++)
        {
            byte[] input = new byte[524];
            byte[] output = new byte[524];
            BitConverter.GetBytes(connection.Port).CopyTo(input, 0);
            input[4] = 0x80; // Device-to-host, standard, device recipient.
            input[5] = 0x06; // GET_DESCRIPTOR.
            WriteUInt16(input, 6, (ushort)(0x0200 | index));
            WriteUInt16(input, 8, 0);
            WriteUInt16(input, 10, 512);

            uint returned;
            if (!DeviceIoControl(hub, IOCTL_USB_GET_DESCRIPTOR_FROM_NODE_CONNECTION,
                    input, (uint)input.Length, output, (uint)output.Length,
                    out returned, IntPtr.Zero))
            {
                connection.Error = "Configuration descriptor: Windows error " +
                    Marshal.GetLastWin32Error();
                continue;
            }

            // 12-byte request header, then USB_CONFIGURATION_DESCRIPTOR.
            if (returned < 21 || output[13] != 2) continue;
            byte configurationValue = output[17];
            if (connection.CurrentConfigurationValue != 0 &&
                configurationValue != connection.CurrentConfigurationValue)
            {
                continue;
            }

            connection.ConfigurationAttributes = output[19];
            connection.MaxPowerRaw = output[20];
            connection.Error = null;
            return;
        }

        if (connection.Error == null)
            connection.Error = "Active configuration descriptor was not returned.";
    }

    public static List<__CONNECTION_TYPE__> GetConnections()
    {
        var connections = new List<__CONNECTION_TYPE__>();
        Guid hubGuid = new Guid("F18A0E88-C30C-11D0-8815-00A0C906BED8");
        IntPtr set = SetupDiGetClassDevs(ref hubGuid, IntPtr.Zero, IntPtr.Zero, 0x12);
        if (set == new IntPtr(-1))
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());

        try
        {
            for (uint interfaceIndex = 0; ; interfaceIndex++)
            {
                var interfaceData = new SP_DEVICE_INTERFACE_DATA();
                interfaceData.cbSize = Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));
                if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref hubGuid,
                        interfaceIndex, ref interfaceData))
                {
                    break;
                }

                uint requiredSize = 0;
                SetupDiGetDeviceInterfaceDetail(set, ref interfaceData, IntPtr.Zero,
                    0, out requiredSize, IntPtr.Zero);
                if (requiredSize == 0) continue;

                IntPtr detail = Marshal.AllocHGlobal((int)requiredSize);
                try
                {
                    Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
                    if (!SetupDiGetDeviceInterfaceDetail(set, ref interfaceData,
                            detail, requiredSize, out requiredSize, IntPtr.Zero))
                    {
                        continue;
                    }

                    string hubPath = Marshal.PtrToStringUni(IntPtr.Add(detail, 4));
                    IntPtr hub = CreateFile(hubPath, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
                    if (hub == new IntPtr(-1)) continue;

                    try
                    {
                        int highestPort = GetHighestPortNumber(hub);
                        for (uint port = 1; port <= (uint)highestPort; port++)
                        {
                            byte[] input = new byte[1024];
                            byte[] output = new byte[1024];
                            BitConverter.GetBytes(port).CopyTo(input, 0);
                            uint returned;
                            if (!DeviceIoControl(hub,
                                    IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX,
                                    input, (uint)input.Length, output, (uint)output.Length,
                                    out returned, IntPtr.Zero))
                            {
                                continue;
                            }

                            int status = BitConverter.ToInt32(output, 31);
                            ushort vid = ReadUInt16(output, 12);
                            ushort pid = ReadUInt16(output, 14);
                            if (status != DeviceConnected || (vid == 0 && pid == 0)) continue;

                            var connection = new __CONNECTION_TYPE__();
                            connection.HubPath = hubPath;
                            connection.HubInstanceId = HubInstanceIdFromPath(hubPath);
                            connection.Port = port;
                            connection.Vid = vid;
                            connection.Pid = pid;
                            connection.BcdUsb = ReadUInt16(output, 6);
                            connection.CurrentConfigurationValue = output[22];
                            connection.SpeedCode = output[23];
                            connection.ConnectionStatus = (byte)status;
                            connection.DriverKeyName = GetDeviceDriverKeyName(hub, port);
                            ReadModernSpeed(hub, connection);
                            ReadConfigurationPower(hub, connection, output[21]);
                            connections.Add(connection);
                        }
                    }
                    finally
                    {
                        CloseHandle(hub);
                    }
                }
                finally
                {
                    Marshal.FreeHGlobal(detail);
                }
            }
        }
        finally
        {
            SetupDiDestroyDeviceInfoList(set);
        }
        return connections;
    }
}
'@

# Hash the source so an older compiled copy loaded in the same PowerShell
# session is never mistaken for the current one.
$sourceHash = [BitConverter]::ToString(
    [Security.Cryptography.SHA256]::Create().ComputeHash(
        [Text.Encoding]::UTF8.GetBytes($nativeSourceTemplate))).Replace('-', '').Substring(0, 12)
$nativeTypeName = "UsbInventoryNative_$sourceHash"
$connectionTypeName = "UsbConnectionInfo_$sourceHash"
$nativeSource = $nativeSourceTemplate.
    Replace('__NATIVE_TYPE__', $nativeTypeName).
    Replace('__CONNECTION_TYPE__', $connectionTypeName)

if (-not ($nativeTypeName -as [type])) {
    Add-Type -TypeDefinition $nativeSource
}
$nativeType = $nativeTypeName -as [type]

$pnpCache = @{}
function Get-CachedPnpDevice {
    param([string]$InstanceId)

    if ([string]::IsNullOrWhiteSpace($InstanceId)) { return $null }
    $key = $InstanceId.ToUpperInvariant()
    if (-not $pnpCache.ContainsKey($key)) {
        $pnpCache[$key] = Get-PnpDevice -InstanceId $InstanceId -ErrorAction SilentlyContinue
    }
    return $pnpCache[$key]
}

function Get-SspLaneMbps {
    param([uint32]$Attribute)

    $mantissa = ($Attribute -shr 16) -band 0xFFFF
    $exponent = ($Attribute -shr 4) -band 0x3
    switch ($exponent) {
        0 { return $mantissa / 1000000.0 } # b/s to Mb/s
        1 { return $mantissa / 1000.0 }    # Kb/s to Mb/s
        2 { return [double]$mantissa }     # Mb/s
        3 { return $mantissa * 1000.0 }    # Gb/s to Mb/s
    }
}

function Get-UsbSpeed {
    param($Connection)

    if ($Connection.HasSspInfo) {
        $rxMbps = Get-SspLaneMbps -Attribute $Connection.RxSpeedAttribute
        $txMbps = Get-SspLaneMbps -Attribute $Connection.TxSpeedAttribute
        $rxTotal = $rxMbps * $Connection.RxLaneCount
        $txTotal = $txMbps * $Connection.TxLaneCount
        return @{
            Mbps        = [Math]::Min($rxTotal, $txTotal)
            Mode        = 'SuperSpeedPlus'
            PowerUnitMA = 8
        }
    }

    if ($Connection.HasSpeedV2 -and ($Connection.SpeedFlags -band 0x4)) {
        return @{ Mbps = $null; Mode = 'SuperSpeedPlus'; PowerUnitMA = 8 }
    }
    if ($Connection.SpeedCode -eq 3 -or
        ($Connection.HasSpeedV2 -and ($Connection.SpeedFlags -band 0x1))) {
        return @{ Mbps = 5000; Mode = 'SuperSpeed'; PowerUnitMA = 8 }
    }

    switch ($Connection.SpeedCode) {
        0 { return @{ Mbps = 1.5; Mode = 'Low Speed';  PowerUnitMA = 2 } }
        1 { return @{ Mbps = 12;  Mode = 'Full Speed'; PowerUnitMA = 2 } }
        2 { return @{ Mbps = 480; Mode = 'High Speed'; PowerUnitMA = 2 } }
        default {
            return @{
                Mbps = $null
                Mode = "Unknown ($($Connection.SpeedCode))"
                PowerUnitMA = $null
            }
        }
    }
}

function Get-UsbLocationKey {
    param(
        [string]$VidPid,
        [string]$HubInstanceId,
        [uint32]$Port
    )
    return "$VidPid|$HubInstanceId|$Port".ToUpperInvariant()
}

# Index present USB devices by their physical hub/port location.
$usbDeviceByLocation = @{}
Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
    Where-Object { $_.InstanceId -match '^USB\\VID_([0-9A-F]{4})&PID_([0-9A-F]{4})' } |
    ForEach-Object {
        $pnpDevice = $_
        $null = $pnpDevice.InstanceId -match '^USB\\VID_([0-9A-F]{4})&PID_([0-9A-F]{4})'
        $vidPid = '{0}:{1}' -f $Matches[1], $Matches[2]
        $properties = Get-PnpDeviceProperty -InstanceId $pnpDevice.InstanceId -ErrorAction SilentlyContinue
        $parentProperty = $properties | Where-Object KeyName -eq 'DEVPKEY_Device_Parent' | Select-Object -First 1
        $addressProperty = $properties | Where-Object KeyName -eq 'DEVPKEY_Device_Address' | Select-Object -First 1
        $busDescProperty = $properties | Where-Object KeyName -eq 'DEVPKEY_Device_BusReportedDeviceDesc' | Select-Object -First 1
        $busReportedDesc = ''
        if ($null -ne $busDescProperty -and $busDescProperty.PSObject.Properties['Data'] -and
            -not [string]::IsNullOrWhiteSpace($busDescProperty.Data)) {
            $busReportedDesc = $busDescProperty.Data
        }

        if ($null -ne $parentProperty -and $parentProperty.PSObject.Properties['Data'] -and
            $null -ne $addressProperty -and $addressProperty.PSObject.Properties['Data']) {
            $key = Get-UsbLocationKey -VidPid $vidPid -HubInstanceId $parentProperty.Data `
                -Port ([uint32]$addressProperty.Data)
            if (-not $usbDeviceByLocation.ContainsKey($key)) {
                $usbDeviceByLocation[$key] = [pscustomobject]@{
                    Device              = $pnpDevice
                    InstanceId          = $pnpDevice.InstanceId
                    BusReportedDeviceDesc = $busReportedDesc
                }
            }
        }
    }

# Build a USB-device-to-drive-letter map by walking each disk's PnP parents.
$driveLettersByUsbId = @{}
$diskModelByUsbId = @{}
Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | ForEach-Object {
    $disk = $_
    $currentId = $disk.PNPDeviceID
    for ($depth = 0; $depth -lt 8 -and -not [string]::IsNullOrWhiteSpace($currentId); $depth++) {
        if ($currentId -like 'USB\*') {
            $key = $currentId.ToUpperInvariant()
            if (-not $driveLettersByUsbId.ContainsKey($key)) {
                $letters = @(
                    Get-Partition -DiskNumber $disk.Index -ErrorAction SilentlyContinue |
                        Get-Volume -ErrorAction SilentlyContinue |
                        Where-Object { $_.DriveLetter } |
                        ForEach-Object { "$($_.DriveLetter):" }
                )
                $driveLettersByUsbId[$key] = $letters
            }
            if (-not $diskModelByUsbId.ContainsKey($key) -and
                -not [string]::IsNullOrWhiteSpace($disk.Model)) {
                $diskModelByUsbId[$key] = $disk.Model
            }
            break
        }
        $parentProperty = Get-PnpDeviceProperty -InstanceId $currentId `
            -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue
        $currentId = if ($null -ne $parentProperty -and $parentProperty.PSObject.Properties['Data']) {
            $parentProperty.Data
        } else {
            $null
        }
    }
}

$inventory = @(
    foreach ($connection in $nativeType::GetConnections()) {
        $vidPid = '{0:X4}:{1:X4}' -f $connection.Vid, $connection.Pid
        $locationKey = Get-UsbLocationKey -VidPid $vidPid `
            -HubInstanceId $connection.HubInstanceId -Port $connection.Port
        $mappedDevice = $usbDeviceByLocation[$locationKey]
        $device = $null
        $deviceInstanceId = $null
        if ($null -ne $mappedDevice) {
            $device = $mappedDevice.Device
            $deviceInstanceId = $mappedDevice.InstanceId
        }

        $hub = Get-CachedPnpDevice -InstanceId $connection.HubInstanceId
        $speed = Get-UsbSpeed -Connection $connection

        # Resolve the best available name for Desc: disk model > USB product string > PnP FriendlyName.
        $resolvedName = $null
        if ($deviceInstanceId) {
            $upperId = $deviceInstanceId.ToUpperInvariant()
            if ($diskModelByUsbId.ContainsKey($upperId)) {
                $resolvedName = $diskModelByUsbId[$upperId]
            }
        }
        if ($null -eq $resolvedName -and
            $null -ne $mappedDevice -and
            -not [string]::IsNullOrWhiteSpace($mappedDevice.BusReportedDeviceDesc)) {
            $resolvedName = $mappedDevice.BusReportedDeviceDesc
        }
        if ($null -eq $resolvedName -and
            $null -ne $device -and -not [string]::IsNullOrWhiteSpace($device.FriendlyName)) {
            $resolvedName = $device.FriendlyName
        }

        $deviceName = "USB Device ($vidPid)"
        if ($null -ne $device -and -not [string]::IsNullOrWhiteSpace($device.FriendlyName)) {
            $deviceName = $device.FriendlyName
        }

        $hubName = $connection.HubInstanceId
        if ($null -ne $hub -and -not [string]::IsNullOrWhiteSpace($hub.FriendlyName)) {
            $hubName = $hub.FriendlyName
        }

        $desc = ''
        if ($null -ne $resolvedName) {
            $nameWords = @($resolvedName.Trim() -split '\s+' |
                Where-Object { $_ } | Select-Object -First 2)
            $desc = ($nameWords -join ' ').Trim()
        }

        $vendorName = ''
        if ($null -ne $device -and -not [string]::IsNullOrWhiteSpace($device.Manufacturer)) {
            $vendorName = $device.Manufacturer
        }

        $maxPowerMA = $null
        if ($connection.MaxPowerRaw -ge 0 -and $null -ne $speed.PowerUnitMA) {
            $maxPowerMA = $connection.MaxPowerRaw * $speed.PowerUnitMA
        }

        $driveLetters = ''
        if ($deviceInstanceId) {
            $key = $deviceInstanceId.ToUpperInvariant()
            if ($driveLettersByUsbId.ContainsKey($key)) {
                $driveLetters = $driveLettersByUsbId[$key] -join ', '
            }
        }

        [pscustomobject]@{
            Device              = $deviceName
            Desc                = $desc
            Vendor              = $vendorName
            Vol                 = $driveLetters
            SpeedMbps           = $speed.Mbps
            MaxPowerMA          = $maxPowerMA
            LinkMode            = $speed.Mode
            RxSpeedMbps         = if ($connection.HasSspInfo) {
                (Get-SspLaneMbps -Attribute $connection.RxSpeedAttribute) * $connection.RxLaneCount
            } else { $null }
            TxSpeedMbps         = if ($connection.HasSspInfo) {
                (Get-SspLaneMbps -Attribute $connection.TxSpeedAttribute) * $connection.TxLaneCount
            } else { $null }
            RxLanes             = if ($connection.HasSspInfo) { $connection.RxLaneCount } else { $null }
            TxLanes             = if ($connection.HasSspInfo) { $connection.TxLaneCount } else { $null }
            SpeedFlags          = '0x{0:X8}' -f $connection.SpeedFlags
            LegacySpeedCode     = $connection.LegacySpeedCode
            VidPid              = $vidPid
            UsbVersionBCD       = '{0:X4}' -f $connection.BcdUsb
            Hub                 = $hubName
            Port                = $connection.Port
            HubInstanceId       = $connection.HubInstanceId
            InstanceId          = $deviceInstanceId
            DriverKeyName       = $connection.DriverKeyName
            MaxPowerRaw         = $connection.MaxPowerRaw
            ConfigurationFlags  = if ($connection.MaxPowerRaw -ge 0) {
                '0x{0:X2}' -f $connection.ConfigurationAttributes
            } else { '' }
            Error               = $connection.Error
        }
    }
)
$inventory = @($inventory | Sort-Object HubInstanceId, Port, InstanceId)

if ($AsObject) {
    $inventory
} else {
    $tableColumns = @('Device', 'Desc', 'Vol', 'SpeedMbps', 'MaxPowerMA', 'LinkMode', 'VidPid', 'Port', 'Hub')
    if ($v) {
        $tableColumns = @('Device', 'Desc', 'Vendor', 'Vol', 'SpeedMbps', 'MaxPowerMA', 'LinkMode', 'VidPid', 'Port', 'Hub')
    }
    $inventory | Format-Table -Property $tableColumns -AutoSize

    $failed = @($inventory | Where-Object { $_.Error })
    foreach ($item in $failed) {
        Write-Warning "$($item.VidPid) on $($item.HubInstanceId) port $($item.Port): $($item.Error)"
    }

    if ($inventory.Count -eq 0) {
        Write-Warning 'No connected USB devices were found through the USB hub interfaces.'
    }
}
