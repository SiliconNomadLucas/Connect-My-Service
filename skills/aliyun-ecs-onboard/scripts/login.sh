#!/usr/bin/env bash
# login.sh - POSIX entry point for the OAuth QR flow. Logic lives in ecs_ops.py.
# Emits exactly one line of JSON (same contract as login.ps1).
#
# Usage:
#   ./login.sh --action status
#   ./login.sh --action start [--profile NAME] [--no-open]
#   ./login.sh --action check
#   ./login.sh --action cancel
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PY=${PYTHON:-}
if [ -z "$PY" ]; then
  PY=$(command -v python3 2>/dev/null || command -v python 2>/dev/null || true)
fi
if [ -z "$PY" ]; then
  printf '%s\n' '{"ok":false,"action":"status","state":"missing-cli","error":"需要 python3","hint":"安装 python3 后重试；Windows 上直接用 login.ps1"}'
  exit 0
fi

exec "$PY" "$here/ecs_ops.py" login "$@"
