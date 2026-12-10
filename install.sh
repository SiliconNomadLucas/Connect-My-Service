#!/usr/bin/env bash
# install.sh - copy every skill under ./skills into a skills directory.
# POSIX counterpart of install.ps1. Works on macOS and Linux.
#
# Usage:
#   bash install.sh                          # -> ~/.workbuddy/skills
#   bash install.sh --dest ~/.claude/skills  # -> any agent's skills dir
#   bash install.sh --dest "$HOME/Library/Application Support/Doubao/..." 
#   bash install.sh --force
set -u

DEST="${HOME}/.workbuddy/skills"
FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dest) shift; [ $# -gt 0 ] && DEST="$1" ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
  esac
  shift
done

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
src="$here/skills"
if [ ! -d "$src" ]; then
  echo "skills/ not found next to this script: $src" >&2
  exit 1
fi

mkdir -p "$DEST"
installed=0
for d in "$src"/*/; do
  [ -d "$d" ] || continue
  name=$(basename "$d")
  target="$DEST/$name"
  if [ -d "$target" ]; then
    if [ "$FORCE" = "1" ]; then
      rm -rf "$target"
    else
      printf 'skip %s (already exists; use --force to overwrite)\n' "$name"
      continue
    fi
  fi
  cp -R "$d" "$target"
  rm -rf "$target/scripts/__pycache__" 2>/dev/null
  printf 'installed %s -> %s\n' "$name" "$target"
  installed=$((installed + 1))
done

printf 'done. %d skill(s) installed into %s\n' "$installed" "$DEST"
printf 'start a new session so the host picks it up.\n'
