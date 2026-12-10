#!/usr/bin/env bash
# connect.sh - POSIX entry point: discover, anchor, health check. Logic lives in ecs_ops.py.
# Emits exactly one line of JSON (same contract as connect.ps1).
#
# Usage:
#   ./connect.sh --region cn-shenzhen --health
#   ./connect.sh --instance i-xxx --region cn-shenzhen --alias prod --health
#   ./connect.sh --transport ssh --ssh-host 1.2.3.4 --health
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PY=${PYTHON:-}
if [ -z "$PY" ]; then
  PY=$(command -v python3 2>/dev/null || command -v python 2>/dev/null || true)
fi
if [ -z "$PY" ]; then
  printf '%s\n' '{"ok":false,"platform":{"impl":"posix"},"error":"需要 python3","hint":"安装 python3 后重试；Windows 上直接用 connect.ps1"}'
  exit 0
fi

exec "$PY" "$here/ecs_ops.py" connect "$@"
