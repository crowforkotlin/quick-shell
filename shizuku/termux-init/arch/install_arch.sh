#!/usr/bin/env bash
# 从 Arch Linux 主机通过 ADB 在手机 Termux 中重建 Arch Linux ARM 容器。
#
# 用法: bash install_arch.sh [选项]

set -Eeuo pipefail

readonly TERMUX_PACKAGE=com.termux
readonly TERMUX_PREFIX="/data/data/$TERMUX_PACKAGE/files/usr"
readonly TERMUX_HOME="/data/data/$TERMUX_PACKAGE/files/home"
readonly REMOTE_DIR="$TERMUX_HOME/.local/share/quick-shell"
readonly REMOTE_CACHE="$TERMUX_HOME/.cache/quick-shell/arch"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SERIAL="${ANDROID_SERIAL:-}"
ASSETS_DIR=""
INIT_ARGS=()
ADB=()

info() { printf '[info] %s\n' "$*"; }
warn() { printf '[warn] %s\n' "$*" >&2; }
fail() { printf '[error] %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
用法:
  bash install_arch.sh [选项] [-- 传给 init_arch.sh 的选项]

选项:
  --serial SERIAL       指定 adb 设备序列号
  --assets-dir DIR      主机上的离线素材目录，会推送到 Termux
  --proxy URL           手机下载素材时使用的 HTTP(S) 代理
  --refresh             忽略手机端素材缓存
  --purge-data          不恢复旧数据
  --root-password PASS  设置容器 root 密码
  --no-start            安装后不启动服务
  -h, --help            显示帮助

默认行为:
  推送并执行 init_arch.sh；每次都会重建 archlinuxarm 容器。
USAGE
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --serial)
        [ $# -ge 2 ] || fail '--serial 缺少参数。'
        SERIAL="$2"
        shift 2
        ;;
      --serial=*)
        SERIAL="${1#*=}"
        shift
        ;;
      --assets-dir)
        [ $# -ge 2 ] || fail '--assets-dir 缺少参数。'
        ASSETS_DIR="$2"
        shift 2
        ;;
      --assets-dir=*)
        ASSETS_DIR="${1#*=}"
        shift
        ;;
      --proxy|--root-password)
        [ $# -ge 2 ] || fail "$1 缺少参数。"
        INIT_ARGS+=("$1" "$2")
        shift 2
        ;;
      --proxy=*|--root-password=*)
        INIT_ARGS+=("$1")
        shift
        ;;
      --refresh|--purge-data|--no-start)
        INIT_ARGS+=("$1")
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      --)
        shift
        INIT_ARGS+=("$@")
        break
        ;;
      *)
        INIT_ARGS+=("$1")
        shift
        ;;
    esac
  done

  if [ -n "$ASSETS_DIR" ]; then
    [ -d "$ASSETS_DIR" ] || fail "素材目录不存在: $ASSETS_DIR"
    ASSETS_DIR="$(cd "$ASSETS_DIR" && pwd -P)"
  fi
}

select_device() {
  local device_id state extra
  local devices=()

  command -v adb >/dev/null 2>&1 \
    || fail '找不到 adb。请安装 Android platform-tools。'

  if [ -n "$SERIAL" ]; then
    state="$(adb -s "$SERIAL" get-state 2>/dev/null || true)"
    [ "$state" = device ] || fail "设备不可用: $SERIAL"
  else
    while read -r device_id state extra; do
      [ "$state" = device ] && devices+=("$device_id")
    done < <(adb devices)

    case "${#devices[@]}" in
      0) fail '未找到已授权的 adb 设备。' ;;
      1) SERIAL="${devices[0]}" ;;
      *) fail '检测到多个 adb 设备，请使用 --serial 指定目标设备。' ;;
    esac
  fi

  ADB=(adb -s "$SERIAL")
  info "使用设备: $SERIAL"
}

verify_termux() {
  local attempt=0

  while [ "$attempt" -lt 15 ]; do
    if printf '%s\n' 'test -x files/usr/bin/bash' \
        | "${ADB[@]}" shell "run-as $TERMUX_PACKAGE /system/bin/sh -s" \
        >/dev/null 2>&1; then
      return 0
    fi
    attempt=$((attempt + 1))
    sleep 1
  done

  fail '无法通过 run-as 访问 Termux。请确认 Termux 已完成初始化。'
}

remote_script() {
  local script="$1"
  printf '%s\n' "$script" \
    | "${ADB[@]}" shell "run-as $TERMUX_PACKAGE /system/bin/sh -s"
}

remote_mkdir() {
  local path="$1"
  remote_script "mkdir -p $path" || fail "无法创建目录: $path"
}

remote_write_file() {
  local source="$1"
  local destination="$2"
  local remote_tmp="/data/local/tmp/quick-shell-$(basename "$source")"

  [ -f "$source" ] || fail "文件不存在: $source"
  "${ADB[@]}" push "$source" "$remote_tmp" >/dev/null 2>&1 \
    || fail "无法推送到设备: $source"
  if ! remote_script "cat $remote_tmp > $destination"; then
    remote_script "rm -f $remote_tmp" >/dev/null 2>&1 || true
    fail "无法写入: $destination"
  fi
  remote_script "rm -f $remote_tmp" >/dev/null 2>&1 || true
}

remote_chmod() {
  local mode="$1"
  local path="$2"
  remote_script "chmod $mode $path" || fail "无法设置权限: $path"
}

deploy_init() {
  remote_mkdir "$REMOTE_DIR"
  remote_write_file "$SCRIPT_DIR/init_arch.sh" "$REMOTE_DIR/init_arch.sh"
  remote_chmod 755 "$REMOTE_DIR/init_arch.sh"
}

push_assets() {
  local file name

  [ -n "$ASSETS_DIR" ] || return 0
  remote_mkdir "$REMOTE_CACHE"

  for file in magpie-cli-linux-arm64 \
      agent2api-server-linux-arm64.tar.gz \
      SHA256SUMS \
      agent2api-server-linux-arm64.tar.gz.sha256 \
      magpie-cli-linux-arm64.sha256; do
    [ -f "$ASSETS_DIR/$file" ] || continue
    info "推送素材: $file"
    remote_write_file "$ASSETS_DIR/$file" "$REMOTE_CACHE/$file"
  done

  INIT_ARGS+=(--assets-dir "$REMOTE_CACHE")
}

run_init() {
  local command="$TERMUX_PREFIX/bin/bash '$REMOTE_DIR/init_arch.sh'"
  local argument

  for argument in "${INIT_ARGS[@]}"; do
    command+=" $(printf '%q' "$argument")"
  done

  info '在 Termux 中执行安装器。'
  printf '%s\n' "$command" \
    | "${ADB[@]}" shell "run-as $TERMUX_PACKAGE /system/bin/sh -s" \
    || fail "安装器执行失败。可重试:
  adb -s $SERIAL shell run-as $TERMUX_PACKAGE /system/bin/sh -c \"$command\""
}

main() {
  parse_args "$@"
  select_device
  verify_termux
  deploy_init
  push_assets
  run_init
  info '完成。'
}

main "$@"
