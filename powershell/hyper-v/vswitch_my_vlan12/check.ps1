#Requires -RunAsAdministrator
# Diagnostic: Why vEthernet (VLAN12) cannot get IP via DHCP
# Symptom: ipconfig /renew "vEthernet (VLAN12)" -> unable to contact DHCP server

$VlanId = 12
$VlanAdapterName = "VLAN12"
$VlanIfAlias = "vEthernet ($VlanAdapterName)"
$PhysicalNicDesc = "Realtek PCIe GbE Family Controller"
$vSwitchName = "vSwitch"

function Write-Section($num, $title) {
    Write-Host "`n=== [$num] $title ===" -ForegroundColor Cyan
}

function Write-OK($msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Write-WARN($msg) { Write-Host "  [WARN] $msg" -ForegroundColor Yellow }
function Write-FAIL($msg) { Write-Host "  [FAIL] $msg" -ForegroundColor Red }
function Write-INFO($msg) { Write-Host "  $msg" -ForegroundColor White }

$issues = @()

# ------------------------------------------------------------------
Write-Section 1 "Physical NIC Status"
# ------------------------------------------------------------------
$physNic = Get-NetAdapter | Where-Object { $_.InterfaceDescription -eq $PhysicalNicDesc }
if ($physNic) {
    Write-INFO "Name: $($physNic.Name), Status: $($physNic.Status), LinkSpeed: $($physNic.LinkSpeed)"
    if ($physNic.Status -ne 'Up') {
        Write-FAIL "Physical NIC is NOT up!"
        $issues += "Physical NIC link is down"
    } else {
        Write-OK "Physical NIC link is up"
    }
} else {
    Write-FAIL "Physical NIC '$PhysicalNicDesc' not found!"
    $issues += "Physical NIC not found"
    Get-NetAdapter -Physical | Select-Object Name, InterfaceDescription, Status | Format-Table -AutoSize
}

# ------------------------------------------------------------------
Write-Section 2 "Physical NIC Advanced VLAN Properties"
# ------------------------------------------------------------------
if ($physNic) {
    $advProps = Get-NetAdapterAdvancedProperty -Name $physNic.Name -ErrorAction SilentlyContinue |
        Where-Object { $_.RegistryKeyword -match 'Vlan' -or $_.DisplayName -match 'VLAN' -or $_.DisplayName -match 'Priority' }

    if ($advProps) {
        foreach ($prop in $advProps) {
            Write-INFO "$($prop.DisplayName): $($prop.DisplayValue) (Registry: $($prop.RegistryValue))"
        }

        # Check VLAN ID
        $vlanProp = $advProps | Where-Object { $_.RegistryKeyword -match 'VlanId' -or $_.DisplayName -eq 'VLAN ID' }
        if ($vlanProp -and $vlanProp.RegistryValue -ne '0' -and $vlanProp.RegistryValue -ne '{0}') {
            Write-FAIL "NIC VLAN ID is NOT 0! NIC-level VLAN tagging conflicts with Hyper-V"
            $issues += "Physical NIC VLAN ID = $($vlanProp.RegistryValue) (should be 0)"
        } else {
            Write-OK "NIC VLAN ID is 0 or disabled"
        }

        # Check Priority/VLAN mode
        $prioProp = $advProps | Where-Object { $_.DisplayName -match 'Priority' -and $_.DisplayName -match 'VLAN' }
        if ($prioProp) {
            $regVal = "$($prioProp.RegistryValue)" -replace '[{}]',''
            if ($regVal -eq '3') {
                Write-FAIL "Priority and VLAN = Enabled (value 3). NIC is doing VLAN processing!"
                Write-INFO "Should be: 1 (Priority Only) or 0 (Disabled)"
                $issues += "Priority/VLAN mode = 3 (should be 1 or 0)"
            } elseif ($regVal -eq '1') {
                Write-OK "Priority and VLAN = Priority Only (value 1)"
            } elseif ($regVal -eq '0') {
                Write-OK "Priority and VLAN = Disabled (value 0)"
            } else {
                Write-WARN "Priority and VLAN = unknown value: $regVal"
            }
        }
    } else {
        Write-INFO "No VLAN-related advanced properties found on physical NIC"
    }
}

# ------------------------------------------------------------------
Write-Section 3 "Hyper-V vSwitch Configuration"
# ------------------------------------------------------------------
$sw = Get-VMSwitch -Name $vSwitchName -ErrorAction SilentlyContinue
if ($sw) {
    Write-INFO "Switch: $($sw.Name), Type: $($sw.SwitchType), NIC: $($sw.NetAdapterInterfaceDescription)"
    Write-INFO "AllowManagementOS: $($sw.AllowManagementOS)"
    if ($sw.SwitchType -ne 'External') {
        Write-FAIL "vSwitch is NOT External type! VLAN traffic requires External switch"
        $issues += "vSwitch type is $($sw.SwitchType), not External"
    } else {
        Write-OK "vSwitch is External type"
    }
    if ($sw.NetAdapterInterfaceDescription -ne $PhysicalNicDesc) {
        Write-WARN "vSwitch bound to '$($sw.NetAdapterInterfaceDescription)', expected '$PhysicalNicDesc'"
    }
} else {
    Write-FAIL "vSwitch '$vSwitchName' not found!"
    $issues += "vSwitch not found"
    Get-VMSwitch | Select-Object Name, SwitchType | Format-Table -AutoSize
}

# ------------------------------------------------------------------
Write-Section 4 "VLAN $VlanId Management OS Adapter"
# ------------------------------------------------------------------
$vlanVmNic = Get-VMNetworkAdapter -ManagementOS -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -eq $VlanAdapterName }

if ($vlanVmNic) {
    $mode = $vlanVmNic.VlanSetting.OperationMode
    $vid = $vlanVmNic.VlanSetting.AccessVlanId
    Write-INFO "Adapter: $($vlanVmNic.Name), Switch: $($vlanVmNic.SwitchName)"
    Write-INFO "VLAN Mode: $mode, VLAN ID: $vid"

    if ($mode -ne 'Access') {
        Write-FAIL "VLAN mode is '$mode', should be 'Access'"
        $issues += "VLAN adapter mode is $mode (should be Access)"
    } elseif ($vid -ne $VlanId) {
        Write-FAIL "VLAN ID is $vid, should be $VlanId"
        $issues += "VLAN adapter tagged with $vid (should be $VlanId)"
    } else {
        Write-OK "Correctly configured: Access mode, VLAN $VlanId"
    }
} else {
    Write-FAIL "Management OS adapter '$VlanAdapterName' not found!"
    $issues += "No management OS adapter named $VlanAdapterName"
}

# ------------------------------------------------------------------
Write-Section 5 "vEthernet ($VlanAdapterName) NetAdapter Status"
# ------------------------------------------------------------------
$netAdapter = Get-NetAdapter -Name $VlanIfAlias -ErrorAction SilentlyContinue
if ($netAdapter) {
    Write-INFO "Status: $($netAdapter.Status), MAC: $($netAdapter.MacAddress), Speed: $($netAdapter.LinkSpeed)"
    if ($netAdapter.Status -ne 'Up') {
        Write-FAIL "Adapter status: $($netAdapter.Status) (not Up)"
        $issues += "$VlanIfAlias is not Up"
    } else {
        Write-OK "Adapter is Up"
    }
} else {
    Write-FAIL "'$VlanIfAlias' not found in NetAdapter!"
    $issues += "$VlanIfAlias not found"
}

# ------------------------------------------------------------------
Write-Section 6 "DHCP Client Configuration"
# ------------------------------------------------------------------
$dhcpIf = Get-NetIPInterface -InterfaceAlias $VlanIfAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue
if ($dhcpIf) {
    Write-INFO "DHCP: $($dhcpIf.Dhcp), ConnectionState: $($dhcpIf.ConnectionState)"
    if ($dhcpIf.Dhcp -ne 'Enabled') {
        Write-FAIL "DHCP is not enabled on this interface!"
        $issues += "DHCP disabled on $VlanIfAlias"
    } else {
        Write-OK "DHCP is enabled"
    }
    if ($dhcpIf.ConnectionState -ne 'Connected') {
        Write-WARN "ConnectionState: $($dhcpIf.ConnectionState)"
    }
} else {
    Write-WARN "Cannot get IP interface for $VlanIfAlias"
}

# Check DHCP client service
$dhcpSvc = Get-Service -Name Dhcp -ErrorAction SilentlyContinue
if ($dhcpSvc) {
    if ($dhcpSvc.Status -eq 'Running') {
        Write-OK "DHCP Client service is running"
    } else {
        Write-FAIL "DHCP Client service status: $($dhcpSvc.Status)"
        $issues += "DHCP Client service not running"
    }
}

# ------------------------------------------------------------------
Write-Section 7 "Current IP Address"
# ------------------------------------------------------------------
$ipAddr = Get-NetIPAddress -InterfaceAlias $VlanIfAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue
if ($ipAddr) {
    foreach ($a in $ipAddr) {
        Write-INFO "IP: $($a.IPAddress)/$($a.PrefixLength) (Origin: $($a.PrefixOrigin)/$($a.SuffixOrigin))"
        if ($a.IPAddress -match '^169\.254\.') {
            Write-WARN "APIPA address - DHCP failed, got link-local fallback"
            $issues += "APIPA address (169.254.x.x) - no DHCP response"
        } elseif ($a.IPAddress -match '^192\.168\.88\.') {
            Write-WARN "Got native VLAN subnet (192.168.88.x) - VLAN tagging not working"
            $issues += "IP from native VLAN (192.168.88.x) instead of VLAN $VlanId subnet"
        }
    }
} else {
    Write-WARN "No IPv4 address assigned"
    $issues += "No IP address on $VlanIfAlias"
}

# ------------------------------------------------------------------
Write-Section 8 "Windows Firewall - DHCP Rules"
# ------------------------------------------------------------------
Write-INFO "Checking firewall rules for DHCP (UDP 67/68)..."
$fwRules = Get-NetFirewallRule -Enabled True -Direction Outbound -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -match 'DHCP' -or $_.DisplayName -match 'Core Networking' }
$fwPortFilters = @()
foreach ($rule in $fwRules) {
    $portFilter = $rule | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
    if ($portFilter.LocalPort -match '67|68' -or $portFilter.RemotePort -match '67|68') {
        $fwPortFilters += [PSCustomObject]@{
            Name = $rule.DisplayName
            Action = $rule.Action
            Protocol = $portFilter.Protocol
            LocalPort = $portFilter.LocalPort
            RemotePort = $portFilter.RemotePort
        }
    }
}
if ($fwPortFilters) {
    Write-OK "Found DHCP-related firewall rules:"
    $fwPortFilters | Format-Table -AutoSize
} else {
    Write-INFO "No specific DHCP outbound rules found (relying on default allow)"
}

# Check if any block rules target the VLAN interface
$blockRules = Get-NetFirewallRule -Enabled True -Action Block -ErrorAction SilentlyContinue
$ifFilter = $null
foreach ($rule in $blockRules) {
    $ifFilter = $rule | Get-NetFirewallInterfaceFilter -ErrorAction SilentlyContinue
    if ($ifFilter -and $ifFilter.InterfaceAlias -eq $VlanIfAlias) {
        Write-FAIL "Block rule '$($rule.DisplayName)' targets $VlanIfAlias!"
        $issues += "Firewall block rule on $VlanIfAlias"
    }
}

# ------------------------------------------------------------------
Write-Section 9 "Interface Metric and Binding Order"
# ------------------------------------------------------------------
$ifMetric = Get-NetIPInterface -InterfaceAlias $VlanIfAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue
if ($ifMetric) {
    Write-INFO "Interface Metric: $($ifMetric.InterfaceMetric) (AutomaticMetric: $($ifMetric.AutomaticMetric))"
    if ($ifMetric.InterfaceMetric -gt 1000) {
        Write-WARN "High metric ($($ifMetric.InterfaceMetric)) may deprioritize this adapter"
    }
}

Write-INFO "All IPv4 interface metrics:"
Get-NetIPInterface -AddressFamily IPv4 |
    Where-Object { $_.InterfaceAlias -match 'vEthernet' } |
    Select-Object InterfaceAlias, InterfaceMetric, Dhcp, ConnectionState |
    Sort-Object InterfaceMetric | Format-Table -AutoSize

# ------------------------------------------------------------------
Write-Section 10 "Layer 2 Connectivity (ARP / Broadcast)"
# ------------------------------------------------------------------
Write-INFO "Checking if adapter can see any ARP entries..."
$arpEntries = Get-NetNeighbor -InterfaceAlias $VlanIfAlias -ErrorAction SilentlyContinue |
    Where-Object { $_.State -ne 'Permanent' -and $_.IPAddress -ne '255.255.255.255' }
if ($arpEntries) {
    Write-OK "Found $($arpEntries.Count) ARP entries (L2 is working)"
    $arpEntries | Select-Object IPAddress, LinkLayerAddress, State | Format-Table -AutoSize
} else {
    Write-WARN "No dynamic ARP entries - may indicate L2 isolation"
    Write-INFO "VLAN $VlanId traffic might not be reaching this adapter"
    $issues += "No ARP neighbors on VLAN $VlanId (L2 isolation?)"
}

# ------------------------------------------------------------------
Write-Section 11 "Packet Statistics"
# ------------------------------------------------------------------
if ($netAdapter) {
    $stats = $netAdapter | Get-NetAdapterStatistics -ErrorAction SilentlyContinue
    if ($stats) {
        Write-INFO "Sent Bytes: $($stats.SentBytes), Received Bytes: $($stats.ReceivedBytes)"
        Write-INFO "Sent Packets: $($stats.SentUnicastPackets), Received Packets: $($stats.ReceivedUnicastPackets)"
        if ($stats.ReceivedBytes -eq 0 -and $stats.ReceivedUnicastPackets -eq 0) {
            Write-FAIL "Zero received traffic! No VLAN $VlanId frames arriving"
            $issues += "Zero RX packets - VLAN $VlanId not reaching this host"
        } elseif ($stats.SentBytes -gt 0 -and $stats.ReceivedUnicastPackets -eq 0) {
            Write-WARN "Sending but not receiving - possible VLAN mismatch or blocked return path"
            $issues += "TX OK but RX zero - asymmetric VLAN problem"
        } else {
            Write-OK "Traffic flowing: TX=$($stats.SentBytes)B, RX=$($stats.ReceivedBytes)B"
        }
    }
}

# ------------------------------------------------------------------
Write-Section 12 "DHCP Discover Test (Event Log)"
# ------------------------------------------------------------------
Write-INFO "Checking DHCP client event log for recent failures..."
$dhcpEvents = Get-WinEvent -FilterHashtable @{
    LogName = 'Microsoft-Windows-Dhcp-Client/Admin'
    Level = 2,3  # Error, Warning
} -MaxEvents 10 -ErrorAction SilentlyContinue

if ($dhcpEvents) {
    $relevantEvents = $dhcpEvents | Where-Object { $_.Message -match $VlanAdapterName -or $_.Message -match 'VLAN12' }
    if ($relevantEvents) {
        Write-WARN "Recent DHCP errors for VLAN12:"
        $relevantEvents | Select-Object TimeCreated, Id, Message | Format-List
    } else {
        Write-INFO "Recent DHCP errors (not specific to VLAN12):"
        $dhcpEvents | Select-Object TimeCreated, Id, @{L="Msg";E={$_.Message.Substring(0, [Math]::Min(120, $_.Message.Length))}} |
            Format-Table -AutoSize
    }
} else {
    Write-OK "No recent DHCP client errors in event log"
}

# ------------------------------------------------------------------
Write-Section 13 "DHCP Renew Attempt"
# ------------------------------------------------------------------
Write-INFO "Attempting ipconfig /renew on $VlanIfAlias..."
$renewOutput = cmd /c "ipconfig /renew `"$VlanIfAlias`"" 2>&1
$renewStr = $renewOutput | Out-String
if ($renewStr -match 'unable to contact' -or $renewStr -match 'DHCP server') {
    Write-FAIL "DHCP renew failed: unable to contact DHCP server"
    $issues += "ipconfig /renew failed - no DHCP server response"
} elseif ($renewStr -match '\d+\.\d+\.\d+\.\d+') {
    $matched = [regex]::Match($renewStr, 'IP.+?:\s*(\d+\.\d+\.\d+\.\d+)')
    if ($matched.Success) {
        Write-OK "DHCP renew got IP: $($matched.Groups[1].Value)"
    } else {
        Write-INFO "DHCP renew output:"
        Write-INFO $renewStr.Trim()
    }
} else {
    Write-INFO "DHCP renew output:"
    Write-INFO $renewStr.Trim()
}

# ------------------------------------------------------------------
Write-Section 14 "MAC Address Comparison"
# ------------------------------------------------------------------
Write-INFO "Checking for MAC conflicts or mismatches..."
$allAdapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } |
    Select-Object Name, MacAddress, InterfaceDescription
$allAdapters | Format-Table -AutoSize

$vlanMac = ($allAdapters | Where-Object { $_.Name -eq $VlanIfAlias }).MacAddress
$physMac = ($allAdapters | Where-Object { $_.InterfaceDescription -eq $PhysicalNicDesc }).MacAddress
if ($vlanMac -and $physMac) {
    if ($vlanMac -eq $physMac) {
        Write-WARN "VLAN adapter uses same MAC as physical NIC (may cause issues on some switches)"
    } else {
        Write-OK "VLAN adapter has unique MAC: $vlanMac"
    }
}

# ------------------------------------------------------------------
Write-Section 15 "All Management OS Adapters (Conflict Check)"
# ------------------------------------------------------------------
Get-VMNetworkAdapter -ManagementOS | Select-Object Name, SwitchName, MacAddress, Status,
    @{L="VlanMode";E={$_.VlanSetting.OperationMode}},
    @{L="VlanId";E={$_.VlanSetting.AccessVlanId}} | Format-Table -AutoSize

# ------------------------------------------------------------------
Write-Section 16 "All IPv4 Addresses and Routes"
# ------------------------------------------------------------------
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -ne '127.0.0.1' } |
    Select-Object InterfaceAlias, IPAddress, PrefixLength, PrefixOrigin, SuffixOrigin |
    Format-Table -AutoSize

Write-INFO "Gateway routes:"
$routes = Get-NetRoute -AddressFamily IPv4 | Where-Object { $_.NextHop -ne '0.0.0.0' }
$routes | Select-Object InterfaceAlias, DestinationPrefix, NextHop, RouteMetric | Format-Table -AutoSize

# ------------------------------------------------------------------
Write-Section 17 "Connectivity Test - Ping Gateway"
# ------------------------------------------------------------------
foreach ($r in ($routes | Select-Object -Unique NextHop)) {
    $result = Test-Connection -ComputerName $r.NextHop -Count 1 -Quiet -ErrorAction SilentlyContinue
    $status = if ($result) { "OK" } else { "FAIL" }
    Write-Host "  Ping $($r.NextHop): $status" -ForegroundColor $(if($result){'Green'}else{'Red'})
}

# ==================================================================
Write-Host "`n" -NoNewline
Write-Host "=============================================" -ForegroundColor Magenta
Write-Host "  DIAGNOSIS SUMMARY" -ForegroundColor Magenta
Write-Host "=============================================" -ForegroundColor Magenta
# ==================================================================

if ($issues.Count -eq 0) {
    Write-Host "`n  No obvious issues found in Hyper-V/adapter config." -ForegroundColor Green
    Write-Host "  DHCP timeout suggests:" -ForegroundColor Yellow
    Write-Host "    - Physical switch port not trunking VLAN $VlanId" -ForegroundColor White
    Write-Host "    - No DHCP server/relay on VLAN $VlanId" -ForegroundColor White
    Write-Host "    - Firewall blocking DHCP (UDP 67/68)" -ForegroundColor White
} else {
    Write-Host "`n  Found $($issues.Count) issue(s):" -ForegroundColor Red
    $i = 1
    foreach ($issue in $issues) {
        Write-Host "    $i. $issue" -ForegroundColor Red
        $i++
    }
}

Write-Host "`n  Suggested next steps:" -ForegroundColor Yellow
Write-Host "    1. Verify physical switch: port must be trunk with VLAN $VlanId tagged" -ForegroundColor White
Write-Host "    2. If NIC VLAN props wrong: run fix.ps1" -ForegroundColor White
Write-Host "    3. Check DHCP server is serving VLAN $VlanId subnet" -ForegroundColor White
Write-Host "    4. Try: Restart-NetAdapter -Name '$VlanIfAlias' -Confirm:`$false" -ForegroundColor White
Write-Host "    5. If Realtek NIC, may need full reboot after changing VLAN props" -ForegroundColor White
Write-Host "    6. Packet capture: pktmon start -c --comp nics --type all" -ForegroundColor White
Write-Host "    7. Check upstream switch VLAN membership: show vlan brief" -ForegroundColor White
Write-Host ""
