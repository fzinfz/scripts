. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

run crontab  -l

run "ls /usr/local/qcloud/*"

run /usr/local/qcloud/stargate/admin/uninstall.sh

run crontab  -l
