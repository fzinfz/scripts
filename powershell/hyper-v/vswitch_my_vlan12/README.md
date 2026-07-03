# TODO
still not working

    Add-VMNetworkAdapter -ManagementOS -Name "VLAN12" -SwitchName "vSwitch"
    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName "VLAN12" -Access -VlanId 12

# Hyper-V vSwitch VLAN Diagnostics

Diagnose and fix VLAN connectivity issues when a Hyper-V management OS adapter (e.g. `vEthernet (VLAN12)`) cannot obtain an IP address via DHCP.

## Scripts

| Script | Purpose |
|--------|---------|
| `check.ps1` | Full diagnostic (17 checks) - run this first |
| `fix.ps1` | Auto-fix common issues (NIC VLAN props, adapter tagging, DHCP renew) |

## Quick Start

```powershell
# Run as Administrator
.\check.ps1

# If issues found, apply fixes
.\fix.ps1
```

## What check.ps1 Verifies

1. Physical NIC link status
2. Physical NIC advanced VLAN properties (driver-level VLAN ID, Priority/VLAN mode)
3. Hyper-V vSwitch type and binding
4. Management OS VLAN adapter (Access mode, correct VLAN ID)
5. `vEthernet (VLAN12)` NetAdapter up/down status
6. DHCP client enabled + service running
7. Current IP address (detects APIPA 169.254.x.x or wrong subnet)
8. Windows Firewall rules for DHCP (UDP 67/68)
9. Interface metric and binding order
10. Layer 2 connectivity (ARP neighbor table)
11. Packet statistics (TX/RX counters)
12. DHCP client event log errors
13. Live DHCP renew attempt
14. MAC address conflicts
15. All management OS adapters (conflict check)
16. All IPv4 addresses and routes
17. Gateway ping connectivity test

## Common Root Causes

| Symptom | Likely Cause |
|---------|--------------|
| APIPA (169.254.x.x) | No DHCP response - L2 isolation or no DHCP server on VLAN |
| Got 192.168.88.x | VLAN tagging not working - NIC driver doing VLAN processing |
| Zero RX packets | Physical switch port not trunking VLAN, or NIC driver conflict |
| Adapter not Up | Management OS adapter missing or misconfigured |

## Environment

- **Physical NIC**: Realtek PCIe GbE Family Controller
- **vSwitch**: External type, named `vSwitch`
- **VLAN ID**: 12
- **Adapter Name**: `VLAN12` (appears as `vEthernet (VLAN12)`)

## Deprecated

`check1.ps1` and `check2.ps1` are superseded by `check.ps1`.
