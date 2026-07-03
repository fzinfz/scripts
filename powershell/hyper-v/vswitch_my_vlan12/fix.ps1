#Requires -RunAsAdministrator
# Fix: VLAN 12 not getting VLAN subnet IP
# Root Cause: Physical NIC (Realtek) driver has VLAN ID=1 and VLAN filtering enabled,
#             which conflicts with Hyper-V VLAN tagging.

$PhysicalNicDesc = "Realtek PCIe GbE Family Controller"
$VlanId = 12
$vSwitchName = "vSwitch"
$VlanAdapterName = "VLAN12"

$PhysicalNic = (Get-NetAdapter | Where-Object { $_.InterfaceDescription -eq $PhysicalNicDesc }).Name
if (-not $PhysicalNic) {
    Write-Host "ERROR: Physical NIC '$PhysicalNicDesc' not found!" -ForegroundColor Red
    Write-Host "Available physical NICs:" -ForegroundColor Yellow
    Get-NetAdapter -Physical | Select-Object Name, InterfaceDescription | Format-Table -AutoSize
    exit 1
}

Write-Host "=== VLAN $VlanId Fix Script ===" -ForegroundColor Cyan
Write-Host "Physical NIC found: $PhysicalNic" -ForegroundColor Green
Write-Host ""

# --- Step 1: Disable VLAN processing on physical NIC driver ---
Write-Host "[Step 1] Checking physical NIC VLAN settings..." -ForegroundColor Yellow
$allAdvProps = Get-NetAdapterAdvancedProperty -Name $PhysicalNic -ErrorAction SilentlyContinue

# Match VLAN ID property specifically (RegistryKeyword contains 'VlanId')
$vlanProp = $allAdvProps | Where-Object {
    $_.RegistryKeyword -match 'VlanId' -or ($_.DisplayName -eq 'VLAN ID')
}
# Match Priority/VLAN property (contains both 'Priority' AND 'VLAN' in name)
$prioVlanProp = $allAdvProps | Where-Object {
    $_.DisplayName -match 'Priority' -and $_.DisplayName -match 'VLAN'
}

Write-Host "" -NoNewline
Write-Host "  [1a] VLAN ID property:" -ForegroundColor White
if ($vlanProp) {
    $regVal = "$($vlanProp.RegistryValue)" -replace '[{}]',''
    Write-Host "    Current: DisplayValue='$($vlanProp.DisplayValue)', Registry=$regVal" -ForegroundColor White
    if ($regVal -eq '0') {
        Write-Host "    OK - already disabled (0)" -ForegroundColor Green
    } else {
        Write-Host "    Setting VLAN ID to 0 (disabled)..." -ForegroundColor Yellow
        try {
            Set-NetAdapterAdvancedProperty -Name $PhysicalNic -RegistryKeyword $vlanProp.RegistryKeyword -RegistryValue 0
            Write-Host "    Done (via RegistryKeyword)." -ForegroundColor Green
        } catch {
            Write-Host "    RegistryKeyword method failed, trying DisplayName..." -ForegroundColor Yellow
            try {
                Set-NetAdapterAdvancedProperty -Name $PhysicalNic -DisplayName $vlanProp.DisplayName -DisplayValue "0"
                Write-Host "    Done (via DisplayValue)." -ForegroundColor Green
            } catch {
                Write-Host "    FAILED: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        # Verify
        Start-Sleep -Milliseconds 500
        $verify = Get-NetAdapterAdvancedProperty -Name $PhysicalNic -ErrorAction SilentlyContinue |
            Where-Object { $_.RegistryKeyword -match 'VlanId' -or ($_.DisplayName -eq 'VLAN ID') }
        $verifyVal = "$($verify.RegistryValue)" -replace '[{}]',''
        if ($verifyVal -eq '0') {
            Write-Host "    Verified: VLAN ID = 0" -ForegroundColor Green
        } else {
            Write-Host "    WARNING: VLAN ID still $verifyVal after set! May need reboot." -ForegroundColor Red
        }
    }
} else {
    Write-Host "    VLAN ID property not found on $PhysicalNic" -ForegroundColor Gray
}

Write-Host "" -NoNewline
Write-Host "  [1b] Priority/VLAN mode:" -ForegroundColor White
if ($prioVlanProp) {
    $regVal = "$($prioVlanProp.RegistryValue)" -replace '[{}]',''
    Write-Host "    Current: DisplayValue='$($prioVlanProp.DisplayValue)', Registry=$regVal" -ForegroundColor White
    # Values: 0=Disabled, 1=Priority Only, 2=VLAN Only, 3=Priority+VLAN
    # Target: 1 (Priority Only) - lets Hyper-V handle VLAN tagging
    if ($regVal -eq '1' -or $regVal -eq '0') {
        Write-Host "    OK - NIC-level VLAN tagging is disabled (value=$regVal)" -ForegroundColor Green
    } else {
        Write-Host "    Setting to Priority Only (value=1)..." -ForegroundColor Yellow
        try {
            Set-NetAdapterAdvancedProperty -Name $PhysicalNic -RegistryKeyword $prioVlanProp.RegistryKeyword -RegistryValue 1
            Write-Host "    Done (via RegistryKeyword)." -ForegroundColor Green
        } catch {
            try {
                Set-NetAdapterAdvancedProperty -Name $PhysicalNic -DisplayName $prioVlanProp.DisplayName -RegistryValue 1
                Write-Host "    Done (via DisplayName)." -ForegroundColor Green
            } catch {
                Write-Host "    FAILED: $($_.Exception.Message)" -ForegroundColor Red
                Write-Host "    Manually set in: Device Manager > $PhysicalNic > Advanced" -ForegroundColor Red
            }
        }
    }
} else {
    Write-Host "    Priority/VLAN property not found" -ForegroundColor Gray
}

# --- Step 2: Verify vSwitch default adapter VLAN config ---
Write-Host ""
Write-Host "[Step 2] Verifying vSwitch default adapter VLAN config..." -ForegroundColor Yellow
$defaultMgmt = Get-VMNetworkAdapter -ManagementOS | Where-Object {
    $_.Name -eq $vSwitchName -and $_.SwitchName -eq $vSwitchName
}
if ($defaultMgmt) {
    $currentVlan = $defaultMgmt.VlanSetting.AccessVlanId
    $mode = $defaultMgmt.VlanSetting.OperationMode
    Write-Host "  Default mgmt adapter '$($defaultMgmt.Name)': Mode=$mode, VlanId=$currentVlan" -ForegroundColor White
    if ($mode -eq 'Access' -and $currentVlan -eq 0) {
        Write-Host "  OK - default adapter is untagged (native VLAN)" -ForegroundColor Green
    }
}

# --- Step 3: Confirm VLAN12 adapter is correctly tagged ---
Write-Host ""
Write-Host "[Step 3] Verifying VLAN $VlanId adapter..." -ForegroundColor Yellow
$vlanAdapter = Get-VMNetworkAdapter -ManagementOS | Where-Object {
    $_.Name -eq $VlanAdapterName
}
if ($vlanAdapter) {
    $currentMode = $vlanAdapter.VlanSetting.OperationMode
    $currentId = $vlanAdapter.VlanSetting.AccessVlanId
    Write-Host "  Adapter '$VlanAdapterName': Mode=$currentMode, VlanId=$currentId" -ForegroundColor White
    if ($currentMode -ne 'Access' -or $currentId -ne $VlanId) {
        Write-Host "  Fixing: Setting to Access mode, VLAN $VlanId..." -ForegroundColor Green
        Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $VlanAdapterName -Access -VlanId $VlanId
        Write-Host "  Done." -ForegroundColor Green
    } else {
        Write-Host "  OK - correctly tagged" -ForegroundColor Green
    }
} else {
    Write-Host "  Adapter '$VlanAdapterName' not found! Creating..." -ForegroundColor Red
    Add-VMNetworkAdapter -ManagementOS -SwitchName $vSwitchName -Name $VlanAdapterName
    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $VlanAdapterName -Access -VlanId $VlanId
    Write-Host "  Created and tagged with VLAN $VlanId" -ForegroundColor Green
}

# --- Step 4: Restart the VLAN adapter to renew DHCP ---
Write-Host ""
Write-Host "[Step 4] Restarting vEthernet ($VlanAdapterName) to renew DHCP..." -ForegroundColor Yellow
$netAdapter = Get-NetAdapter | Where-Object { $_.Name -eq "vEthernet ($VlanAdapterName)" }
if ($netAdapter) {
    Restart-NetAdapter -Name $netAdapter.Name -Confirm:$false
    Write-Host "  Adapter restarted. Waiting 5s for DHCP..." -ForegroundColor White
    Start-Sleep -Seconds 5

    Write-Host "  Releasing DHCP..." -ForegroundColor White
    ipconfig /release "vEthernet ($VlanAdapterName)" | Out-Null
    Start-Sleep -Seconds 1
    Write-Host "  Renewing DHCP..." -ForegroundColor White
    ipconfig /renew "vEthernet ($VlanAdapterName)" | Out-Null
    Start-Sleep -Seconds 3
} else {
    Write-Host "  WARNING: vEthernet ($VlanAdapterName) not found in NetAdapter list" -ForegroundColor Red
}

# --- Step 5: Verify result ---
Write-Host ""
Write-Host "=== [Verification] ===" -ForegroundColor Cyan
Write-Host ""

Write-Host "Physical NIC VLAN settings (should be 0 / disabled):" -ForegroundColor Yellow
Get-NetAdapterAdvancedProperty -Name $PhysicalNic -ErrorAction SilentlyContinue |
    Where-Object { $_.RegistryKeyword -match 'Vlan' -or $_.DisplayName -match 'VLAN' } |
    Select-Object DisplayName, DisplayValue, RegistryValue | Format-Table -AutoSize

Write-Host "VLAN $VlanId adapter IP (should be VLAN $VlanId subnet, NOT 192.168.88.x):" -ForegroundColor Yellow
Get-NetIPAddress -InterfaceAlias "vEthernet ($VlanAdapterName)" -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Select-Object InterfaceAlias, IPAddress, PrefixLength, PrefixOrigin | Format-Table -AutoSize

$ip = (Get-NetIPAddress -InterfaceAlias "vEthernet ($VlanAdapterName)" -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress
if ($ip -and $ip -match '^192\.168\.88\.') {
    Write-Host "  PROBLEM PERSISTS: Still getting 192.168.88.x (native VLAN subnet)" -ForegroundColor Red
    Write-Host "  Possible remaining issues:" -ForegroundColor Red
    Write-Host "    - Physical NIC driver needs restart (disable/re-enable in Device Manager)" -ForegroundColor Red
    Write-Host "    - Reboot may be required for Realtek driver VLAN changes to take effect" -ForegroundColor Red
    Write-Host "    - Verify physical switch VLAN $VlanId config and DHCP scope" -ForegroundColor Red
} elseif ($ip) {
    Write-Host "  SUCCESS: Got IP $ip (different from native VLAN)" -ForegroundColor Green
} else {
    Write-Host "  No IP assigned yet. DHCP may still be negotiating or no DHCP on VLAN $VlanId." -ForegroundColor Yellow
    Write-Host "  If no DHCP, assign static IP:" -ForegroundColor Yellow
    Write-Host "    New-NetIPAddress -InterfaceAlias 'vEthernet ($VlanAdapterName)' -IPAddress '10.12.0.100' -PrefixLength 24 -DefaultGateway '10.12.0.1'" -ForegroundColor White
}

Write-Host ""
Write-Host "=== All adapters current state ===" -ForegroundColor Cyan
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -ne '127.0.0.1' } |
    Select-Object InterfaceAlias, IPAddress, PrefixLength, PrefixOrigin | Format-Table -AutoSize
