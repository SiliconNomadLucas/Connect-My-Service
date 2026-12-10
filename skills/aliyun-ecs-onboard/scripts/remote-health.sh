#!/bin/sh
# remote-health.sh - read-only inventory of a Linux ECS instance.
# Invoked through: workbench exec -i <id> -c "$(cat remote-health.sh)"
# Nothing here writes to the instance.

echo "HOST=$(hostname 2>/dev/null)"
echo "USER=$(id -un 2>/dev/null)"
echo "KERNEL=$(uname -sr 2>/dev/null)"

if [ -r /etc/os-release ]; then
  . /etc/os-release 2>/dev/null
  echo "OS=${PRETTY_NAME:-unknown}"
fi

echo "CPU=$(nproc 2>/dev/null || echo unknown)"

if command -v free >/dev/null 2>&1; then
  free -m | awk 'NR==2{print "MEM_USED_MB="$3}'
  free -m | awk 'NR==2{print "MEM_TOTAL_MB="$2}'
fi

df -h / 2>/dev/null | awk 'NR==2{printf "DISK_ROOT=%s/%s (%s)\n", $3, $2, $5}'

if command -v uptime >/dev/null 2>&1; then
  echo "UPTIME=$(uptime -p 2>/dev/null || uptime 2>/dev/null | sed 's/^ *//')"
fi

if [ -r /proc/loadavg ]; then
  echo "LOADAVG=$(cut -d' ' -f1-3 /proc/loadavg)"
fi

PORTS=$( (ss -lntH 2>/dev/null || netstat -lnt 2>/dev/null) | awk '{print $4}' | sed 's/.*://' | grep -E '^[0-9]+$' | sort -n | uniq | tr '\n' ',' )
echo "LISTEN_PORTS=${PORTS%,}"

if command -v docker >/dev/null 2>&1; then
  echo "DOCKER_RUNNING=$(docker ps -q 2>/dev/null | wc -l | tr -d ' ')"
  echo "DOCKER_TOTAL=$(docker ps -aq 2>/dev/null | wc -l | tr -d ' ')"
else
  echo "DOCKER_RUNNING=none"
fi
