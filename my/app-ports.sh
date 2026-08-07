. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

grep -i pve /etc/hostname || { echo_error run on PVE host && exit 1 ; }

host_ports(){
    "$(dirname "${BASH_SOURCE[0]}")"/../linux/ports.sh
}

host_python(){
    "$(dirname "${BASH_SOURCE[0]}")"/../python/env.sh
}

pct_docker(){

    VMID=$(pct list | grep docker | awk '{print $1}')
    run "pct exec $VMID -- bash -lc 'docker ps'"

}

pct_app_nodejs(){

    VMID=$(pct list | grep app | awk '{print $1}')
    run "pct exec $VMID -- bash -lc 'pm2 list'" ; echo
    run pct exec $VMID -- bash -lc "/data/scripts/nodejs/ports.sh"
    
}

pct_app_caddy(){

    VMID=$(pct list | grep app | awk '{print $1}')
    run pct exec $VMID -- bash -lc "/data/scripts/web/caddy_ports.sh"
    
}

run_if_shell