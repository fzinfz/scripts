. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

check_supervisord(){
    supervisorctl status
    echo
    for pid in $(supervisorctl status | grep -oP '(?<=pid )\d+'); do
        ps -efHww | grep $pid | grep -v grep
    done
}

check_uv(){
    uv python list | grep -v "<download available>"
}

run_if_shell