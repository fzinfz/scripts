. ./init.sh

columns=${1:-9}

process_sort_by_mem(){
    
    echo_tip "columns=$columns // all parameters: i<=NF"

    ps -eo pid,user,rss,args --sort=-rss | head -n 11 | \
    awk -v columns="$columns" 'NR==1 {print $0} NR>1 {
        mem=$3/1024;
        unit="MB";
        if (mem >= 1024) {mem=mem/1024; unit="GB"};
        printf "%-8s %-10s %7.2f%-4s ", $1, $2, mem, unit;
        for(i=4;i<=columns;i++) printf "%s ", $i;
        printf "\n"
    }'

}

run_if_shell

run free -h