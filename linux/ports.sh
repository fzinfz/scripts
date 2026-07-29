echo "| port | cmd |"
echo "| ---  | --- |"
for port in $(ss -lntp | grep -v 127.0.0.1 | grep -vF "[::]" | awk '{print $4}' | grep -oP '(?<=:)\d+' | sort -un); do
    pid=$(ss -lntp | grep "0.0.0.0:$port " | grep -oP 'pid=\K[0-9]+' | head -1)
    if [ -n "$pid" ]; then
        cmd=$(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null)
        [ -z "$cmd" ] && cmd="(no cmdline)"
    else
        cmd="(unknown)"
    fi
    echo "| $port | $cmd |"
done
