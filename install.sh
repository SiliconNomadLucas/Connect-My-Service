#!/usr/bin/env bash
# install.sh - install the aliyun-ecs-onboard skill into every detected agent host.
# POSIX counterpart of install.ps1. Works on macOS and Linux.
#
# Usage:
#   bash install.sh                        # auto-detect hosts (claude, codex, ...)
#   bash install.sh --host claude,codex
#   bash install.sh --dest ~/.workbuddy/skills   # legacy: one destination
#   bash install.sh --from-url            # ignore the local checkout, download instead
set -u

DEST=""
HOSTS="auto"
FORCE=0
FROM_URL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dest) shift; [ $# -gt 0 ] && DEST="$1" ;;
    --host) shift; [ $# -gt 0 ] && HOSTS="$1" ;;
    --from-url) FROM_URL=1 ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
  esac
  shift
done

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
src="$here/skills/aliyun-ecs-onboard"
tmp=""

cleanup() { [ -n "$tmp" ] && rm -rf "$tmp"; }
trap cleanup EXIT

if [ "$FROM_URL" = "1" ] || [ ! -f "$src/SKILL.md" ]; then
  tmp=$(mktemp -d)
  url="https://codeload.github.com/SiliconNomadLucas/Connect-My-Service/zip/refs/heads/main"
  zip="$tmp/repo.zip"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$zip" || { printf '{"ok":false,"error":"download failed"}\n'; exit 1; }
  elif command -v wget >/dev/null 2>&1; then
    wget -q "$url" -O "$zip" || { printf '{"ok":false,"error":"download failed"}\n'; exit 1; }
  else
    printf '{"ok":false,"error":"need curl or wget"}\n'; exit 1
  fi
  # Never hardcode the inner folder name: it changes with branch, tag and repo name.
  if command -v unzip >/dev/null 2>&1; then
    unzip -q "$zip" -d "$tmp" || { printf '{"ok":false,"error":"unzip failed"}\n'; exit 1; }
  else
    python3 -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$zip" "$tmp" \
      || { printf '{"ok":false,"error":"need unzip or python3"}\n'; exit 1; }
  fi
  src=$(find "$tmp" -type d -name aliyun-ecs-onboard | head -1)
  if [ -z "$src" ]; then
    printf '{"ok":false,"error":"skill directory not found in the archive"}\n'; exit 1
  fi
fi

py=""
for c in python3 python; do
  if command -v "$c" >/dev/null 2>&1; then py="$c"; break; fi
done

if [ -n "$DEST" ]; then
  # Legacy path: copy into one directory the caller named.
  mkdir -p "$DEST"
  target="$DEST/aliyun-ecs-onboard"
  if [ -d "$target" ] && [ "$FORCE" != "1" ]; then
    printf '{"ok":true,"status":"skipped","path":"%s","note":"already present; use --force"}\n' "$target"
    exit 0
  fi
  [ -d "$target" ] && rm -rf "$target"
  cp -R "$src" "$target"
  printf '{"ok":true,"status":"installed","path":"%s"}\n' "$target"
  exit 0
fi

if [ -n "$py" ]; then
  exec "$py" "$src/scripts/ecs_ops.py" install-skill --host "$HOSTS" --source "$src"
fi

# No python: copy into the global skill roots we know about.
count=0
for dest in "$HOME/.claude/skills" "$HOME/.codex/skills" "$HOME/.workbuddy/skills"; do
  parent=$(dirname "$dest")
  [ -d "$parent" ] || continue
  mkdir -p "$dest"
  target="$dest/aliyun-ecs-onboard"
  [ -d "$target" ] && rm -rf "$target"
  cp -R "$src" "$target"
  chmod +x "$target/scripts/"*.sh 2>/dev/null
  printf 'installed %s\n' "$target"
  count=$((count + 1))
done

printf '{"ok":%s,"action":"install","targets":%d,"note":"python not found: copied files only"}\n' \
  "$([ "$count" -gt 0 ] && echo true || echo false)" "$count"
