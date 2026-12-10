#!/usr/bin/env bash
# doctor.sh - POSIX entry point for the environment probe. Logic lives in ecs_ops.py.
# Emits exactly one line of JSON (same contract as doctor.ps1).
#
# Usage: ./doctor.sh [--workspace DIR] [--region cn-shenzhen] [--no-probe]
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PY=${PYTHON:-}
if [ -z "$PY" ]; then
  PY=$(command -v python3 2>/dev/null || command -v python 2>/dev/null || true)
fi
if [ -z "$PY" ]; then
  printf '%s\n' '{"ok":false,"platform":{"impl":"posix"},"error":"需要 python3","hint":"安装 python3 后重试；Windows 上直接用 doctor.ps1"}'
  exit 0
fi

exec "$PY" "$here/ecs_ops.py" doctor "$@"
