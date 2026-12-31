#!/usr/bin/env bash
# Shared by the Unix and Windows installers. Only the Unix template needs a directory.
set -eu

template=${1:?expected zshrc.template [quick-shell directory]}
zshrc="${HOME:?HOME must be set}/.zshrc"
if [[ ! -f "$template" || ! -s "$template" ]]; then
  printf '  失败  模板不存在或为空：%s\n' "$template" >&2
  exit 1
fi
if [[ -L "$zshrc" || ( -e "$zshrc" && ! -f "$zshrc" ) ]]; then
  printf '  失败  %s 是符号链接或非普通文件，已停止更新。\n' "$zshrc" >&2
  exit 1
fi

if [[ -f "$zshrc.local" && -r "$zshrc.local" ]]; then
  printf '  保留  %s.local（模板最后加载）\n' "$zshrc"
elif [[ -e "$zshrc.local" || -L "$zshrc.local" ]]; then
  printf '  提示  %s.local 不是可读的普通文件，模板将跳过加载。\n' "$zshrc" >&2
else
  printf '  提示  未找到 ~/.zshrc.local，本机设置可写入此文件。\n'
fi

# Render beside the destination so a failed update leaves the current shell usable.
tmp=$(mktemp "$zshrc.tmp.XXXXXX")
trap 'rm -f "$tmp"' EXIT
if [[ $# -eq 2 ]]; then
  # Escape first for the double-quoted zsh assignment, then for sed's replacement.
  dir=$(printf '%s' "$2" | sed 's/[\\"$`]/\\&/g; s/[\\&|]/\\&/g')
  sed "s|__QS_TARGET_DIR__|$dir|g" "$template" >"$tmp"
else
  cp "$template" "$tmp"
fi

if cmp -s "$tmp" "$zshrc"; then
  printf '  跳过  %s（内容一致）\n' "$zshrc"
  exit 0
fi
if ! zsh -fn "$tmp"; then
  printf '  失败  无法通过 Zsh 语法检查，未更新 %s。\n' "$zshrc" >&2
  exit 1
fi
if [[ -f "$zshrc" ]]; then
  backup=$(mktemp "$zshrc.bak.$(date +%Y%m%d-%H%M%S).XXXXXX")
  if ! cp "$zshrc" "$backup"; then
    rm -f "$backup"
    exit 1
  fi
  printf '  备份  %s\n' "$backup"
fi
mv -f "$tmp" "$zshrc"
printf '  写入  %s（Zsh 语法检查通过）\n' "$zshrc"
