. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

# map: listening pid -> ports
declare -A pid_ports
while read -r line; do
    port=$(awk '{print $4}' <<<"$line" | grep -oP '\d+$')
    for p in $(grep -oP 'pid=\K\d+' <<<"$line"); do
        pid_ports[$p]="${pid_ports[$p]} $port"
    done
done < <(ss -tlnpH)

# print pid and all descendant pids (pm2 pid is usually an npm wrapper, real listener is a child/grandchild)
pid_tree(){
    local p=$1 c
    echo $p
    for c in $(ps -o pid= --ppid $p 2>/dev/null); do pid_tree $c; done
}

fmt_uptime(){ # ms epoch -> pm2 style (s/m/h/D)
    local d=$(( $(date +%s) - $1/1000 ))
    if   (( d < 60 ));    then echo "${d}s"
    elif (( d < 3600 ));  then echo "$((d/60))m"
    elif (( d < 86400 )); then echo "$((d/3600))h"
    else echo "$((d/86400))D"; fi
}

pm2 jlist | jq -r '.[] | [
    .pm_id, .name,
    (.pm2_env.namespace // "default"),
    (.pm2_env.version // "N/A"),
    (.pm2_env.exec_mode // "" | sub("_mode$";"")),
    .pid,
    (.pm2_env.pm_uptime // 0),
    (.pm2_env.restart_time // 0),
    (.pm2_env.status // ""),
    (.monit.cpu // 0),
    ((.monit.memory // 0) / 1048576 * 10 | round / 10 | tostring + "mb"),
    (.pm2_env.username // ""),
    (if (.pm2_env.watch | tostring) == "true" then "enabled" else "disabled" end)
] | @tsv' | {
    cols="id|name|namespace|version|mode|pid|uptime|↺|status|cpu|mem|user|watching|ports"
    echo "| ${cols//|/ | } |"
    echo '|---|---|---|---|---|---|---|---|---|---|---|---|---|---|'
    while IFS=$'\t' read -r id name ns ver mode pid uptime restarts status cpu mem user watch; do
        ports=$(for p in $(pid_tree $pid); do echo ${pid_ports[$p]}; done | tr ' ' '\n' | grep -v '^$' | sort -un | paste -sd, -)
        echo "| $id | $name | $ns | $ver | $mode | $pid | $(fmt_uptime $uptime) | $restarts | $status | ${cpu}% | $mem | $user | $watch | ${ports:--} |"
    done
} | awk -F '|' '{print "|", $(NF-1), "|", $3, "|"}' 