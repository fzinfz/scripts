. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

host_ports(){
    "$(dirname "${BASH_SOURCE[0]}")"/../linux/ports.sh
}

host_python(){
    "$(dirname "${BASH_SOURCE[0]}")"/../python/env.sh
}

pct_docker(){
    (! command -v /usr/sbin/pct >/dev/null 2>&1) && return 1

    VMID=$(pct list | grep docker | awk '{print $1}')
    pct exec $VMID -- bash -lc "docker ps"

}

pct_nodejs(){
    (! command -v /usr/sbin/pct >/dev/null 2>&1) && return 1

    VMID=$(pct list | grep app | awk '{print $1}')
    pct exec $VMID -- bash -lc "pm2 list" ; echo
    pct exec $VMID -- bash -lc "/data/scripts/nodejs/ports.sh"
    
}

run_if_shell