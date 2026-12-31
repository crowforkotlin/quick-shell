#!/bin/bash
# Quick Shell setup for Linux, macOS and Termux.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="$HOME/quick_shell"
case "$(uname -a | tr '[:upper:]' '[:lower:]')" in
  *android*)
    OS_TYPE="Android"
    if [ -d /sdcard ]; then TARGET_DIR="/sdcard/0.file/shell"; fi
    ;;
  *msys* | *mingw* | *cygwin*)
    printf '%s\n' '请在 Windows 上使用 windows/init_windows_zsh.sh。' >&2
    exit 1
    ;;
  *darwin*) OS_TYPE="macOS" ;;
  *) OS_TYPE="Linux" ;;
esac
TARGET_DIR="${QUICK_SHELL_TARGET_DIR:-$TARGET_DIR}"

sync_zshrc() {
  bash "$SCRIPT_DIR/../scripts/install_zshrc.sh" "$SCRIPT_DIR/zshrc.template" "$TARGET_DIR"
}

# A template refresh must not prompt, install packages or change the default shell.
if (( $# )); then
  if [[ $# != 1 || $1 != --sync-zshrc ]]; then
    printf '用法：bash %s [--sync-zshrc]\n' "$0" >&2
    exit 2
  fi
  sync_zshrc
  exit $?
fi

BOLD='' CYAN='' GREEN='' YELLOW='' RED='' RESET=''
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
  BOLD=$'\033[1m' CYAN=$'\033[36m' GREEN=$'\033[32m'
  YELLOW=$'\033[33m' RED=$'\033[31m' RESET=$'\033[0m'
fi
WARNINGS=0

step() {
  printf '\n%s[%s/5]%s %s%s%s\n' "$CYAN" "$1" "$RESET" "$BOLD" "$2" "$RESET"
}

# Two-character labels keep rows aligned without padding ANSI escapes or CJK text.
row() {
  local color='' text="$2"
  case "$1" in
    完成|新增|更新|重装) color=$GREEN ;;
    警告) color=$YELLOW ;;
    失败) color=$RED ;;
  esac
  if [[ $# == 3 ]]; then printf -v text '%-10s  %s' "$2" "$3"; fi
  printf '  %s%s%s  %s\n' "$color" "$1" "$RESET" "$text"
}

warn() { WARNINGS=$((WARNINGS + 1)); row 警告 "$1" >&2; }
die() { row 失败 "$1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

disable_root_local_proxy() {
  local proxy_var proxy_value
  if [[ $EUID != 0 || ${QUICK_SHELL_KEEP_PROXY:-0} == 1 ]]; then return; fi

  for proxy_var in http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY; do
    proxy_value="${!proxy_var}"
    case "$proxy_value" in
    http://127.0.0.1:* | https://127.0.0.1:* | socks5://127.0.0.1:* | http://localhost:* | https://localhost:* | socks5://localhost:*)
      row 提示 "检测到 $proxy_var 指向本机，已在本次 root 会话中停用代理。"
      unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY
      return
      ;;
    esac
  done
}

select_mode() {
  local choice manager
  step 1 '运行环境与安装方式'
  case "$OS_TYPE" in
    Android) PM=pkg ;;
    macOS) PM=brew ;;
    Linux)
      PM=''
      for manager in apt pacman dnf yum; do
        if have "$manager"; then PM=$manager; break; fi
      done
      ;;
  esac
  row 系统 "$OS_TYPE ($(uname -m))  ·  包管理器：${PM:-未检测到}"
  row 目录 "$TARGET_DIR（脚本自动加载）"
  disable_root_local_proxy

  printf '\n  [1] 重新安装  更新 .zshrc，移除 .p10k.zsh，重装 Zinit 和插件\n'
  printf '  [2] 更新插件  保留 .zshrc，更新插件并补装缺失项（默认）\n'
  printf '  [3] 重装插件  保留 .zshrc，重新下载插件\n\n'
  row 说明 '均保留 .zshrc.local，更新 Starship 配置并检查默认 Shell。'
  row 说明 '覆盖前只备份 .zshrc 和 starship.toml，本机改动需手动迁移。'
  row 提示 '只更新 .zshrc？按 Ctrl+C 退出，在原命令后加 --sync-zshrc。'
  while true; do
    read -r -p '  选择  [1-3，回车选 2]：' choice || die '未收到选择，已停止安装。'
    case "${choice:-2}" in
      1) MODE=clean; MODE_NAME=重新安装; break ;;
      2) MODE=update; MODE_NAME=更新插件; break ;;
      3) MODE=reinstall; MODE_NAME=重装插件; break ;;
      *) row 提示 '请输入 1、2 或 3。' ;;
    esac
  done
}

# Only contact the package manager if at least one command is missing.
prepare_packages() {
  local choice
  local -a prefix=() refresh=()
  if [[ -z $PM ]]; then
    read -r -p '  选择  包管理器 [1] apt  [2] pacman  [3] dnf  [4] yum：' choice || die '未选择包管理器。'
    case "$choice" in
      1) PM=apt ;;
      2) PM=pacman ;;
      3) PM=dnf ;;
      4) PM=yum ;;
      *) die '无法识别包管理器，请手动安装缺失的工具。' ;;
    esac
  fi
  if [[ $OS_TYPE == Linux && $EUID != 0 ]]; then prefix=(sudo); fi
  case "$PM" in
    apt|pkg)
      refresh=("${prefix[@]}" "$PM" update -y)
      INSTALL_CMD=("${prefix[@]}" "$PM" install -y)
      ;;
    # Don't refresh the Arch package database without a full system upgrade.
    pacman) INSTALL_CMD=("${prefix[@]}" pacman -S --needed --noconfirm) ;;
    dnf|yum) INSTALL_CMD=("${prefix[@]}" "$PM" install -y) ;;
    brew) refresh=(brew update); INSTALL_CMD=(brew install) ;;
  esac
  if (( ${#refresh[@]} )); then
    row 执行 "${refresh[*]}"
    "${refresh[@]}" >/dev/null || warn '软件源刷新失败，将尝试使用现有索引安装。'
  fi
}

# Debian and Ubuntu may install bat under the name batcat.
link_batcat() {
  if [[ $OS_TYPE == Linux ]] && ! have bat && have batcat; then
    local bin="$HOME/.local/bin"
    if [[ ! -x "$bin/bat" ]]; then
      mkdir -p "$bin" && ln -s "$(command -v batcat)" "$bin/bat" || return 1
      row 链接 "$bin/bat -> $(command -v batcat)"
    fi
    export PATH="$bin:$PATH"
  fi
}

install_starship() {
  local bin="$HOME/.local/bin"
  if [[ -d /usr/local/bin && -w /usr/local/bin ]]; then bin=/usr/local/bin; fi
  row 改用 "Starship 官方安装脚本，目标目录：$bin"
  mkdir -p "$bin" || return 1
  (set -o pipefail; curl -fsSL https://starship.rs/install.sh | BIN_DIR="$bin" sh -s -- -y) || return 1
  case ":$PATH:" in
    *":$bin:"*) ;;
    *) export PATH="$bin:$PATH" ;;
  esac
  have starship
}

install_pkgs() {
  local pkg binary
  local -a missing=()
  step 2 '命令行工具'
  link_batcat
  for pkg in zsh curl git lsd bat fzf starship; do
    if binary=$(command -v "$pkg"); then
      row 复用 "$pkg" "$binary"
    else
      missing+=("$pkg")
    fi
  done
  if (( ! ${#missing[@]} )); then
    row 跳过 '所有命令均可用，无需调用包管理器。'
    return
  fi

  row 缺少 "${missing[*]}"
  prepare_packages
  for pkg in "${missing[@]}"; do
    row 执行 "${INSTALL_CMD[*]} $pkg"
    # Keep stderr visible for sudo prompts and package manager diagnostics.
    if ! "${INSTALL_CMD[@]}" "$pkg" >/dev/null; then
      row 提示 "$PM 未能安装 $pkg。"
    fi
    if [[ $pkg == bat ]]; then link_batcat; fi
    if ! have "$pkg"; then
      case "$pkg" in
        starship) install_starship || die '无法安装 starship，请手动安装后重试。' ;;
        lsd|bat|fzf) warn "可选工具 $pkg 不可用，已跳过。"; continue ;;
        *) die "找不到必需命令 $pkg，请检查上面的安装输出和 PATH 后重试。" ;;
      esac
    fi
    row 新增 "$pkg" "$(command -v "$pkg")"
  done
}

config_zshrc() {
  local src="${QUICK_SHELL_STARSHIP_SOURCE:-$SCRIPT_DIR/../starship.toml}" dest="$HOME/.config/starship.toml"
  step 3 'Zsh 与 Starship 配置'
  if [[ $MODE == clean ]]; then
    sync_zshrc || die '未能更新 .zshrc，已停止安装，未清理插件。'
    row 重置 '移除旧的 .p10k.zsh 和 Zinit 目录。'
    rm -rf "$HOME/.p10k.zsh" "${XDG_DATA_HOME:-$HOME/.local/share}/zinit" || die '清理旧配置失败。'
    if [[ $OS_TYPE == Android ]]; then
      mkdir -p "$TARGET_DIR" || warn "无法创建脚本自动加载目录：$TARGET_DIR"
    fi
  elif [[ -f "$HOME/.zshrc" ]]; then
    row 保留 "$HOME/.zshrc"
  else
    warn '未找到 ~/.zshrc。当前模式不生成配置，可使用 --sync-zshrc 安装模板。'
  fi

  if [[ ! -f $src ]]; then
    warn "缺少模板 $src，未更新 Starship 配置。"
  elif cmp -s "$src" "$dest"; then
    row 跳过 "$dest（内容一致）"
  else
    if [[ -f $dest ]]; then
      if ! cp "$dest" "$dest.bak"; then
        warn "备份失败，未更新 $dest。"
        return
      fi
      row 备份 "$dest.bak"
    fi
    if mkdir -p "$HOME/.config" && cp "$src" "$dest"; then
      row 写入 "$dest"
    else
      warn "无法写入 $dest，请检查目录权限。"
    fi
  fi
}

git_clone_fallback() {
  local url="https://github.com/$1" dest="$2" archive branch
  rm -rf "$dest" || return 1
  if git clone --depth=1 -q "$url" "$dest"; then return 0; fi

  warn "$1 克隆失败，改用 GitHub 源码压缩包。"
  archive=$(mktemp "${TMPDIR:-/tmp}/qs_clone.XXXXXX") || return 1
  for branch in main master; do
    if curl -fsSL --connect-timeout 10 --max-time 60 "$url/archive/refs/heads/$branch.tar.gz" -o "$archive" 2>/dev/null; then
      if mkdir -p "$dest" && tar -xzf "$archive" -C "$dest" --strip-components=1; then
        rm -f "$archive"
        return 0
      fi
      rm -rf "$dest"
    fi
  done
  rm -f "$archive"
  return 1
}

install_plugins() {
  local base="${XDG_DATA_HOME:-$HOME/.local/share}/zinit"
  local repo dir before result index=0 failed=0
  local -a plugins=(zsh-users/zsh-syntax-highlighting zsh-users/zsh-autosuggestions
                    agkozak/zsh-z Aloxaf/fzf-tab junegunn/fzf)
  step 4 'Zinit 与插件'
  row 目录 "$base"
  if [[ -f $base/zinit.git/zinit.zsh ]]; then
    row 复用 'Zinit'
  else
    row 安装 'Zinit'
    mkdir -p "$base" && git_clone_fallback zdharma-continuum/zinit "$base/zinit.git" &&
      [[ -f $base/zinit.git/zinit.zsh ]] || die '未能安装 Zinit，请检查网络连接和安装目录。'
  fi

  mkdir -p "$base/plugins" || die "无法创建 $base/plugins。"
  for repo in "${plugins[@]}"; do
    index=$((index + 1))
    dir="$base/plugins/${repo/\//---}"
    if [[ $MODE == update && -d $dir ]]; then
      if [[ ! -e $dir/.git ]]; then
        warn "[$index/${#plugins[@]}] $repo 不是 Git 仓库，已保留现有文件。可选模式 3 重新下载。"
        continue
      fi
      before=$(git -C "$dir" rev-parse HEAD 2>/dev/null)
      if ! git -C "$dir" pull -q; then
        warn "[$index/${#plugins[@]}] $repo 更新失败，请检查上面的 Git 提示。"
        failed=$((failed + 1))
        continue
      fi
      result=更新
      if [[ -n $before && $before == "$(git -C "$dir" rev-parse HEAD)" ]]; then result=最新; fi
    else
      result=新增
      if [[ -d $dir ]]; then result=重装; fi
      if ! git_clone_fallback "$repo" "$dir"; then
        warn "[$index/${#plugins[@]}] $repo 下载失败，请检查网络和目录权限。"
        failed=$((failed + 1))
        continue
      fi
    fi
    row "$result" "[$index/${#plugins[@]}] $repo"
  done
  if (( failed )); then
    die "${#plugins[@]} 个插件中有 $failed 个失败，未切换默认 Shell 或启动 Zsh。"
  fi
}

# SHELL is inherited from the current session and may be stale after chsh.
login_shell() {
  local entry
  if [[ $OS_TYPE == Linux ]]; then
    if have getent && entry=$(getent passwd "$EUID"); then
      printf '%s\n' "${entry##*:}"
    else
      awk -F: -v uid="$EUID" '$3 == uid {print $7; exit}' /etc/passwd 2>/dev/null
    fi
  elif [[ $OS_TYPE == macOS ]]; then
    dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{print $2}'
  fi
}

set_default_shell() {
  local target current configured arg
  step 5 '默认 Shell'
  target=$(command -v zsh) || die '找不到 zsh，无法设置默认 Shell。'
  configured=$(login_shell)
  current=${configured:-${SHELL:-}}
  if [[ -n $current && ( $current == "$target" || $current -ef $target ) ]]; then
    if [[ -n $configured ]]; then
      row 跳过 "默认 Shell 已是 $current，无需运行 chsh。"
    else
      row 跳过 "当前环境的 SHELL 已指向 $current，未运行 chsh。"
    fi
    return
  fi

  arg=$target
  if [[ $OS_TYPE == Android ]]; then
    arg=zsh
  elif [[ $OS_TYPE == macOS ]] && ! grep -Fqx "$target" /etc/shells 2>/dev/null; then
    row 注册 "将 $target 添加到 /etc/shells，需要管理员权限。"
    if ! printf '%s\n' "$target" | sudo tee -a /etc/shells >/dev/null; then
      warn '无法写入 /etc/shells，未切换默认 Shell。'
      return
    fi
  fi

  row 切换 "${current:-未知} -> $target（chsh 可能要求输入账户密码）"
  if ! chsh -s "$arg"; then
    warn "切换失败，可手动运行：chsh -s $arg"
    return
  fi
  configured=$(login_shell)
  if [[ -z $configured ]]; then
    row 提示 'chsh 已执行，无法读取账户设置，请重新登录后确认默认 Shell。'
  elif [[ $configured == "$target" || $configured -ef $target ]]; then
    row 完成 "默认 Shell 已设为 $configured，重新登录后生效。"
  else
    warn "账户的默认 Shell 仍为 $configured，请重新登录后确认或运行 chsh -s $arg。"
  fi
}

main() {
  printf '%sQuick Shell%s  ·  Zsh 安装与更新\n' "$BOLD" "$RESET"
  select_mode
  install_pkgs
  config_zshrc
  install_plugins
  set_default_shell

  if (( WARNINGS )); then
    printf '\n%s%s结束%s  ·  %d 条警告  ·  耗时 %d 秒\n' "$YELLOW" "$MODE_NAME" "$RESET" "$WARNINGS" "$SECONDS"
  else
    printf '\n%s%s完成%s  ·  耗时 %d 秒\n' "$GREEN" "$MODE_NAME" "$RESET" "$SECONDS"
  fi
  row 启动 'zsh -l（首次启动时，Zinit 可能继续下载 OMZP::git 和 OMZP::extract）'
  exec zsh -l
}

main
