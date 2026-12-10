#!/usr/bin/env bash
# install.sh - POSIX installer for the pieces this skill needs.
# Windows users: use install.ps1 instead (it also handles the Workbench CLI).
#
# Installs the Alibaba Cloud CLI only. Workbench CLI is a Windows client, so it
# is deliberately skipped here: the POSIX path talks to ECS through Cloud
# Assistant (aliyun ecs RunCommand), which needs nothing but this CLI.
#
# Emits exactly one line of JSON.
#
# Usage: ./install.sh [--dry-run] [--prefix DIR]
set -u

DRY=0
PREFIX="${HOME}/.local/bin"
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --prefix) shift; [ $# -gt 0 ] && PREFIX="$1" ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
  esac
  shift
done

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
steps=""
errors=""
add_step() { steps="${steps}${steps:+,}\"$(json_escape "$1")\""; }
add_error() { errors="${errors}${errors:+,}\"$(json_escape "$1")\""; }

aliyun_present() {
  command -v aliyun >/dev/null 2>&1 && return 0
  for p in "$HOME/.local/bin/aliyun" "/usr/local/bin/aliyun" "/opt/homebrew/bin/aliyun"; do
    [ -x "$p" ] && return 0
  done
  return 1
}

aliyun_path() {
  if command -v aliyun >/dev/null 2>&1; then command -v aliyun; return 0; fi
  for p in "$HOME/.local/bin/aliyun" "/usr/local/bin/aliyun" "/opt/homebrew/bin/aliyun"; do
    [ -x "$p" ] && { printf '%s' "$p"; return 0; }
  done
  return 1
}

if aliyun_present; then
  add_step "aliyun:present:$(aliyun_path)"
else
  os=$(uname -s)
  arch=$(uname -m)
  case "$arch" in
    x86_64|amd64) arch_tag=amd64 ;;
    aarch64|arm64) arch_tag=arm64 ;;
    *) arch_tag="" ;;
  esac
  if [ "$DRY" = "1" ]; then
    add_step "aliyun:would-install:$os/$arch_tag"
  elif [ "$os" = "Darwin" ] && command -v brew >/dev/null 2>&1; then
    if brew install aliyun-cli >/dev/null 2>&1; then
      add_step "aliyun:installed:brew"
    else
      add_error "brew install aliyun-cli 失败"
    fi
  elif [ -n "$arch_tag" ]; then
    url="https://aliyuncli.alicdn.com/aliyun-cli-linux-${arch_tag}.tgz"
    if curl -fsSL "$url" | tar -xz -C "$PREFIX" aliyun 2>/dev/null \
       || { curl -fsSL -o /tmp/aliyun-cli.tgz "$url" && mkdir -p "$PREFIX" \
            && tar -xzf /tmp/aliyun-cli.tgz -C "$PREFIX" aliyun; }; then
      chmod +x "$PREFIX/aliyun" 2>/dev/null
      add_step "aliyun:installed:$PREFIX/aliyun"
    else
      add_error "下载 aliyun CLI 失败：$url"
    fi
  else
    add_error "不支持的架构 $arch；请手动安装 aliyun CLI"
  fi
fi

if command -v python3 >/dev/null 2>&1; then
  add_step "python3:present:$(command -v python3)"
else
  add_error "缺少 python3：connect.sh / login.sh 依赖它解析 JSON"
fi

if command -v ssh >/dev/null 2>&1; then
  add_step "ssh:present:$(command -v ssh)"
fi

if [ -n "$errors" ]; then ok=false; else ok=true; fi
if [ "$DRY" = "1" ]; then dry=true; else dry=false; fi
printf '{"ok":%s,"platform":{"os":"%s","impl":"posix"},"dry_run":%s,"steps":[%s],"errors":[%s]}\n' \
  "$ok" "$(uname -s | tr 'A-Z' 'a-z')" "$dry" "$steps" "$errors"
