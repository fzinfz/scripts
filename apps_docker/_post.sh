. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

n=$1

run "docker ps | grep -P '^CONTAINER|$n'"

run "docker stats --no-stream | grep -P '^CONTAINER|$n'"

run "free -h"

[ ! -z "${n##*\|*}" ] && run "docker logs -f $n"
