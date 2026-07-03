#!/bin/sh
# OpenWrt PVE CT health check
# Usage: ./check.sh [CT_ID] [IP]

CT_ID="${1:-200}"
IP="${2:-192.168.212.244}"

echo "=== OpenWrt CT ${CT_ID} health check ==="
echo

# 1. Container status
printf "CT status: "
pct status "${CT_ID}" 2>/dev/null | awk '{print $2}'

# 2. Network reachability
printf "Ping ${IP}: "
if ping -c 1 -W 2 "${IP}" >/dev/null 2>&1; then
    echo "OK"
else
    echo "FAIL"
fi

# 3. uhttpd listening
printf "uhttpd port 80: "
if pct exec "${CT_ID}" -- netstat -lntup 2>/dev/null | grep -q ":80.*uhttpd"; then
    echo "OK"
else
    echo "FAIL (not listening)"
fi

# 4. Firewall allows port 80 from wan
printf "Firewall port 80: "
if pct exec "${CT_ID}" -- sh -c 'uci show firewall 2>/dev/null | grep -q "dest_port=.80"' 2>/dev/null; then
    echo "OK"
else
    echo "FAIL (no rule for TCP 80 in /etc/config/firewall)"
fi

# 5. HTTP response
printf "HTTP GET: "
CODE=$(curl -s -o /dev/null -w '%{http_code}' "http://${IP}/" 2>/dev/null)
if [ "${CODE}" = "200" ]; then
    echo "OK (${CODE})"
else
    echo "FAIL (${CODE:-no response})"
fi

echo
echo "Tip: if HTTP fails while ping/uhttpd are OK, add a firewall rule:"
echo "  uci add firewall rule"
echo "  uci set firewall.@rule[-1].name='Allow-HTTP-WAN'"
echo "  uci set firewall.@rule[-1].src='wan'"
echo "  uci set firewall.@rule[-1].proto='tcp'"
echo "  uci set firewall.@rule[-1].dest_port='80'"
echo "  uci set firewall.@rule[-1].target='ACCEPT'"
echo "  uci commit firewall"
echo "  /etc/init.d/firewall reload"
