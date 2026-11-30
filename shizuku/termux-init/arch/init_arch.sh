#!/data/data/com.termux/files/usr/bin/bash
# 在 Termux 中重建 Arch Linux ARM (proot-distro) 并安装常驻服务。
#
# 每次执行都会删除并重新安装 archlinuxarm 容器，保证 rootfs 干净；
# 旧容器里的 agent2api、magpie、SSH 状态会先备份到 Termux home，安装后恢复。
#
# 用法: bash init_arch.sh [选项]

set -Eeuo pipefail

readonly TERMUX_PACKAGE=com.termux
readonly TERMUX_PREFIX_DEFAULT="/data/data/$TERMUX_PACKAGE/files/usr"
readonly TERMUX_HOME_DEFAULT="/data/data/$TERMUX_PACKAGE/files/home"
readonly DISTRO=archlinuxarm
readonly IMAGE=arfshl/archlinuxarm
readonly MAGPIE_URL="https://github.com/yetone/magpie/releases/latest/download/magpie-cli-linux-arm64"
readonly MAGPIE_SUMS_URL="https://github.com/yetone/magpie/releases/latest/download/SHA256SUMS"
readonly AGENT2API_URL="https://github.com/aimod-cc/Agent2API/releases/latest/download/agent2api-server-linux-arm64.tar.gz"
readonly AGENT2API_SHA_URL="https://github.com/aimod-cc/Agent2API/releases/latest/download/agent2api-server-linux-arm64.tar.gz.sha256"
readonly KEEP_BACKUPS=10

PREFIX="${PREFIX:-$TERMUX_PREFIX_DEFAULT}"
HOME="${HOME:-$TERMUX_HOME_DEFAULT}"

case "$PREFIX" in
  /data/data/*/files/usr|/data/user/*/*/files/usr) ;;
  *) PREFIX="$TERMUX_PREFIX_DEFAULT" ;;
esac
case "$HOME" in
  /data/data/*/files/home|/data/user/*/*/files/home) ;;
  *) HOME="$TERMUX_HOME_DEFAULT" ;;
esac
export PREFIX HOME
export PATH="$PREFIX/bin:$PREFIX/bin/applets:$PATH"

readonly ROOTFS="$PREFIX/var/lib/proot-distro/containers/$DISTRO/rootfs"
readonly BACKUP_ROOT="$HOME/.local/share/quick-shell/arch-backups"
readonly CACHE_DIR="$HOME/.cache/quick-shell/arch"
readonly COMMAND_DIR="$PREFIX/bin"
readonly BOOT_DIR="$HOME/.termux/boot"

ASSETS_DIR=""
START_SERVICES=1
PURGE_DATA=0
ROOT_PASSWORD=""
REFRESH=0
PROXY=""
WORK_DIR=""
BACKUP_DIR=""
MAGPIE_FILE=""
AGENT2API_FILE=""

info() { printf '[info] %s\n' "$*"; }
warn() { printf '[warn] %s\n' "$*" >&2; }
fail() { printf '[error] %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
用法:
  bash init_arch.sh [选项]

每次执行都会删除并重新安装 archlinuxarm 容器。旧数据会先备份到
~/.local/share/quick-shell/arch-backups，安装完成后自动恢复。

选项:
  --assets-dir DIR      离线素材目录，内含 magpie-cli-linux-arm64、
                        agent2api-server-linux-arm64.tar.gz 及其校验文件
  --proxy URL           下载素材时使用的 HTTP(S) 代理
  --refresh             忽略素材缓存，强制重新下载
  --purge-data          不恢复旧数据（仍然会备份）
  --root-password PASS  设置容器 root 密码；默认恢复旧密码或随机生成
  --no-start            安装完成后不启动服务
  -h, --help            显示帮助

运行后可用命令:
  arch                  进入 Arch 容器
  arch-services start   启动 sshd / magpie / agent2api
  arch-services stop    停止全部服务
  arch-services status  查看状态
USAGE
}

cleanup() {
  if [ -n "${WORK_DIR:-}" ] && [ -d "$WORK_DIR" ]; then
    rm -rf "$WORK_DIR"
  fi
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --assets-dir)
        [ $# -ge 2 ] || fail '--assets-dir 缺少参数。'
        ASSETS_DIR="$2"
        shift 2
        ;;
      --assets-dir=*)
        ASSETS_DIR="${1#*=}"
        shift
        ;;
      --proxy)
        [ $# -ge 2 ] || fail '--proxy 缺少参数。'
        PROXY="$2"
        shift 2
        ;;
      --proxy=*)
        PROXY="${1#*=}"
        shift
        ;;
      --root-password)
        [ $# -ge 2 ] || fail '--root-password 缺少参数。'
        ROOT_PASSWORD="$2"
        shift 2
        ;;
      --root-password=*)
        ROOT_PASSWORD="${1#*=}"
        shift
        ;;
      --refresh)
        REFRESH=1
        shift
        ;;
      --purge-data)
        PURGE_DATA=1
        shift
        ;;
      --no-start)
        START_SERVICES=0
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        fail "未知选项: $1"
        ;;
    esac
  done

  if [ -n "$ASSETS_DIR" ]; then
    [ -d "$ASSETS_DIR" ] || fail "素材目录不存在: $ASSETS_DIR"
    ASSETS_DIR="$(cd "$ASSETS_DIR" && pwd -P)"
  fi
  if [ -n "$PROXY" ]; then
    export http_proxy="$PROXY"
    export https_proxy="$PROXY"
    export all_proxy="$PROXY"
  fi
}

require_termux() {
  case "$PREFIX" in
    /data/data/*/files/usr|/data/user/*/*/files/usr) ;;
    *) fail '此脚本必须在 Termux 中执行。' ;;
  esac
  [ -x "$PREFIX/bin/bash" ] || fail 'Termux 尚未完成初始化。'
  [ "$(id -u)" -ne 0 ] || fail '请使用 Termux 普通用户执行，不要使用 root。'
}

ensure_dependencies() {
  local missing=()

  command -v curl >/dev/null 2>&1 || missing+=(curl)
  command -v tar >/dev/null 2>&1 || missing+=(tar)
  command -v sha256sum >/dev/null 2>&1 || missing+=(coreutils)
  command -v proot-distro >/dev/null 2>&1 || missing+=(proot-distro)

  [ "${#missing[@]}" -eq 0 ] && return 0

  command -v pkg >/dev/null 2>&1 \
    || fail "缺少依赖: ${missing[*]}，且找不到 pkg。"
  info "安装 Termux 依赖: ${missing[*]}"
  pkg install -y "${missing[@]}" || fail 'Termux 依赖安装失败。'
  hash -r
}

cache_cleanup_parts() {
  find "$CACHE_DIR" -maxdepth 1 -name '*.part' -delete 2>/dev/null || true
}

download_file() {
  local url="$1"
  local destination="$2"
  local temp="$destination.part"

  info "下载 $(basename "$destination")"
  if ! curl --fail --location --silent --show-error \
      --retry 3 --connect-timeout 20 --max-time 900 \
      --output "$temp" "$url"; then
    rm -f "$temp"
    return 1
  fi
  mv -f "$temp" "$destination"
}

sha256_of() { sha256sum "$1" | awk '{print $1}'; }

magpie_expected_sum() {
  awk '{ name=$2; sub(/^\*/, "", name); if (name == "magpie-cli-linux-arm64") { print $1; exit } }' "$1"
  awk 'NF == 1 { print $1; exit }' "$1"
}

verify_checksum() {
  local file="$1"
  local expected="$2"
  local actual

  [ -n "$expected" ] || return 0
  actual="$(sha256_of "$file")"
  [ "$actual" = "$expected" ] \
    || fail "校验失败: $(basename "$file") 期望 $expected，实际 $actual"
}

resolve_latest_tag() {
  local repo="$1"
  local url tag

  url="$(curl --fail --silent --show-error --location \
      --connect-timeout 15 --max-time 30 -o /dev/null \
      -w '%{url_effective}' "https://github.com/$repo/releases/latest")" \
    || return 1
  tag="${url##*/}"
  case "$tag" in
    v*) printf '%s\n' "$tag" ;;
    *) return 1 ;;
  esac
}

resolve_assets() {
  local sums expected sha_file
  local magpie_tag agent_tag
  local magpie_url magpie_sums_url agent_url agent_sha_url

  mkdir -p "$CACHE_DIR"
  cache_cleanup_parts

  if [ -n "$ASSETS_DIR" ]; then
    MAGPIE_FILE="$ASSETS_DIR/magpie-cli-linux-arm64"
    AGENT2API_FILE="$ASSETS_DIR/agent2api-server-linux-arm64.tar.gz"
    [ -s "$MAGPIE_FILE" ] || fail "素材目录缺少 magpie-cli-linux-arm64"
    [ -s "$AGENT2API_FILE" ] || fail "素材目录缺少 agent2api-server-linux-arm64.tar.gz"

    sums="$ASSETS_DIR/SHA256SUMS"
    [ -s "$sums" ] || sums="$ASSETS_DIR/magpie-cli-linux-arm64.sha256"
    if [ -s "$sums" ]; then
      expected="$(magpie_expected_sum "$sums" || true)"
      verify_checksum "$MAGPIE_FILE" "$expected"
    else
      warn '未找到 magpie 校验文件，跳过校验。'
    fi

    sha_file="$ASSETS_DIR/agent2api-server-linux-arm64.tar.gz.sha256"
    if [ -s "$sha_file" ]; then
      expected="$(awk '{print $1; exit}' "$sha_file")"
      verify_checksum "$AGENT2API_FILE" "$expected"
    else
      warn '未找到 agent2api 校验文件，跳过校验。'
    fi
    return 0
  fi

  MAGPIE_FILE="$CACHE_DIR/magpie-cli-linux-arm64"
  AGENT2API_FILE="$CACHE_DIR/agent2api-server-linux-arm64.tar.gz"
  sums="$CACHE_DIR/SHA256SUMS"
  sha_file="$CACHE_DIR/agent2api-server-linux-arm64.tar.gz.sha256"

  magpie_tag="$(resolve_latest_tag yetone/magpie || true)"
  if [ -n "$magpie_tag" ]; then
    magpie_url="https://github.com/yetone/magpie/releases/download/$magpie_tag/magpie-cli-linux-arm64"
    magpie_sums_url="https://github.com/yetone/magpie/releases/download/$magpie_tag/SHA256SUMS"
  else
    magpie_url="$MAGPIE_URL"
    magpie_sums_url="$MAGPIE_SUMS_URL"
  fi

  agent_tag="$(resolve_latest_tag aimod-cc/Agent2API || true)"
  if [ -n "$agent_tag" ]; then
    agent_url="https://github.com/aimod-cc/Agent2API/releases/download/$agent_tag/agent2api-server-linux-arm64.tar.gz"
    agent_sha_url="https://github.com/aimod-cc/Agent2API/releases/download/$agent_tag/agent2api-server-linux-arm64.tar.gz.sha256"
  else
    agent_url="$AGENT2API_URL"
    agent_sha_url="$AGENT2API_SHA_URL"
  fi

  if ! download_file "$magpie_sums_url" "$sums"; then
    [ -s "$sums" ] || fail '下载 magpie SHA256SUMS 失败。可稍后重试，或使用 --assets-dir。'
    warn '无法刷新 magpie 校验文件，使用缓存版本。'
  fi
  expected="$(magpie_expected_sum "$sums" || true)"
  [ -n "$expected" ] || fail '无法从 SHA256SUMS 解析 magpie-cli-linux-arm64。'

  if [ "$REFRESH" -eq 0 ] && [ -s "$MAGPIE_FILE" ] \
      && [ "$(sha256_of "$MAGPIE_FILE")" = "$expected" ]; then
    info '使用缓存的 magpie。'
  else
    download_file "$magpie_url" "$MAGPIE_FILE" \
      || fail '下载 magpie 失败。可稍后重试，或使用 --assets-dir。'
    verify_checksum "$MAGPIE_FILE" "$expected"
  fi

  if ! download_file "$agent_sha_url" "$sha_file"; then
    [ -s "$sha_file" ] || fail '下载 Agent2API 校验文件失败。可稍后重试，或使用 --assets-dir。'
    warn '无法刷新 Agent2API 校验文件，使用缓存版本。'
  fi
  expected="$(awk '{print $1; exit}' "$sha_file")"
  [ -n "$expected" ] || fail '无法解析 Agent2API 校验文件。'

  if [ "$REFRESH" -eq 0 ] && [ -s "$AGENT2API_FILE" ] \
      && [ "$(sha256_of "$AGENT2API_FILE")" = "$expected" ]; then
    info '使用缓存的 Agent2API。'
  else
    download_file "$agent_url" "$AGENT2API_FILE" \
      || fail '下载 Agent2API 失败。可稍后重试，或使用 --assets-dir。'
    verify_checksum "$AGENT2API_FILE" "$expected"
  fi
}

stop_existing() {
  info '停止旧的容器会话。'
  if [ -x "$COMMAND_DIR/arch-services" ]; then
    "$COMMAND_DIR/arch-services" stop >/dev/null 2>&1 || true
  fi
  proot-distro kill "$DISTRO" >/dev/null 2>&1 || true
  sleep 1
}

backup_state() {
  local timestamp

  timestamp="$(date +%Y%m%d-%H%M%S)"
  BACKUP_DIR="$BACKUP_ROOT/$timestamp"
  mkdir -p "$BACKUP_DIR"

  if [ -d "$ROOTFS/var/lib/agent2api" ]; then
    cp -a "$ROOTFS/var/lib/agent2api" "$BACKUP_DIR/agent2api-data"
  fi
  if [ -d "$ROOTFS/etc/agent2api" ]; then
    cp -a "$ROOTFS/etc/agent2api" "$BACKUP_DIR/agent2api-etc"
  fi
  if [ -d "$ROOTFS/root/.config/magpie" ]; then
    cp -a "$ROOTFS/root/.config/magpie" "$BACKUP_DIR/magpie-config"
  fi
  if [ -d "$ROOTFS/root/.local/share/magpie" ]; then
    cp -a "$ROOTFS/root/.local/share/magpie" "$BACKUP_DIR/magpie-share"
  fi
  if [ -f "$ROOTFS/root/.config/magpie-web.key" ]; then
    cp -a "$ROOTFS/root/.config/magpie-web.key" "$BACKUP_DIR/magpie-web.key"
  fi
  if [ -d "$ROOTFS/root/.ssh" ]; then
    cp -a "$ROOTFS/root/.ssh" "$BACKUP_DIR/root-ssh"
  fi
  if [ -d "$ROOTFS/etc/ssh" ]; then
    mkdir -p "$BACKUP_DIR/ssh"
    cp -a "$ROOTFS"/etc/ssh/ssh_host_* "$BACKUP_DIR/ssh/" 2>/dev/null || true
  fi
  if [ -f "$ROOTFS/etc/shadow" ]; then
    grep '^root:' "$ROOTFS/etc/shadow" > "$BACKUP_DIR/root-shadow-line" 2>/dev/null || true
  fi

  info "已备份旧状态到: $BACKUP_DIR"
  ls -1dt "$BACKUP_ROOT"/*/ 2>/dev/null | tail -n "+$((KEEP_BACKUPS + 1))" \
    | while IFS= read -r old; do
        [ -n "$old" ] && rm -rf "$old"
      done || true
}

remove_container() {
  info '删除 archlinuxarm 容器。'
  proot-distro remove "$DISTRO" >/dev/null 2>&1 || true
  rm -rf "$PREFIX/var/lib/proot-distro/containers/$DISTRO"
}

install_container() {
  info "从缓存/镜像安装 $IMAGE。"
  proot-distro install "$IMAGE" --name "$DISTRO" \
    || fail "安装 $DISTRO 失败。请检查 proot-distro 镜像缓存或网络。"
  [ -d "$ROOTFS" ] || fail "容器目录不存在: $ROOTFS"
}

write_rootfs_file() {
  local target="$1"
  local mode="$2"

  mkdir -p "$(dirname "$target")"
  cat > "$target"
  chmod "$mode" "$target"
}

copy_file() {
  local source="$1"
  local target="$2"
  local mode="$3"

  mkdir -p "$(dirname "$target")"
  cp -f "$source" "$target" || fail "无法复制文件: $source"
  chmod "$mode" "$target"
}

install_sshd_config() {
  local target="$ROOTFS/etc/ssh/sshd_config.d/00-termux.conf"

  mkdir -p "$(dirname "$target")"
  cat > "$target" <<'SSHD_EOF'
# Managed by quick-shell. 2222 is used because PRoot runs as the Termux UID,
# which cannot bind privileged port 22.
Port 2222
ListenAddress 0.0.0.0
PermitRootLogin yes
PasswordAuthentication yes
KbdInteractiveAuthentication no
UsePAM no
PrintMotd no
X11Forwarding no
AllowTcpForwarding yes
GatewayPorts no
SSHD_EOF
  chmod 644 "$target"
}

install_services() {
  local service_dir="$ROOTFS/usr/local/lib/arch-services"

  mkdir -p "$service_dir" "$ROOTFS/usr/local/bin" \
    "$ROOTFS/var/log/arch" "$ROOTFS/run/arch" "$ROOTFS/run/sshd"

  cat <<'LIST_EOF' | write_rootfs_file "$service_dir/services" 644
sshd
agent2api
magpie
LIST_EOF

  cat <<'SSHD_SERVICE_EOF' | write_rootfs_file "$service_dir/sshd" 755
#!/bin/bash
set -euo pipefail
mkdir -p /run/arch /run/sshd /var/log/arch
chmod 0755 /run/sshd
echo $$ > /run/arch/sshd.pid
exec >> /var/log/arch/sshd.log 2>&1
echo "=== $(date '+%F %T') starting sshd ==="
if [ ! -s /etc/ssh/ssh_host_ed25519_key ]; then
  ssh-keygen -A
fi
exec /usr/bin/sshd -D
SSHD_SERVICE_EOF

  cat <<'AGENT2API_SERVICE_EOF' | write_rootfs_file "$service_dir/agent2api" 755
#!/bin/bash
set -euo pipefail
export HOME=/root
if [ -f /etc/agent2api/agent2api.env ]; then
  set -a
  # shellcheck disable=SC1091
  . /etc/agent2api/agent2api.env
  set +a
fi
export AGENT2API_PROXY_HOME="${AGENT2API_PROXY_HOME:-/var/lib/agent2api}"
export AGENT2API_UI_DIR="${AGENT2API_UI_DIR:-/opt/agent2api/ui}"
export AGENT2API_HOST="${AGENT2API_HOST:-127.0.0.1}"
export AGENT2API_PROXY_PORT="${AGENT2API_PROXY_PORT:-3065}"
export AGENT2API_SELF_UPDATE=0
mkdir -p "$AGENT2API_PROXY_HOME" /run/arch /var/log/arch
echo $$ > /run/arch/agent2api.pid
exec >> /var/log/arch/agent2api.log 2>&1
echo "=== $(date '+%F %T') starting agent2api ==="
exec /opt/agent2api/agent2api-server
AGENT2API_SERVICE_EOF

  cat <<'MAGPIE_SERVICE_EOF' | write_rootfs_file "$service_dir/magpie" 755
#!/bin/bash
set -euo pipefail
export HOME=/root
export PATH=/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
key_file=/root/.config/magpie-web.key
[ -s "$key_file" ] || { echo "missing $key_file" >&2; exit 1; }
export MAGPIE_WEB_KEY
MAGPIE_WEB_KEY="$(cat "$key_file")"
mkdir -p /run/arch /var/log/arch
echo $$ > /run/arch/magpie.pid
exec >> /var/log/arch/magpie.log 2>&1
echo "=== $(date '+%F %T') starting magpie ==="
exec /root/.local/bin/magpie web --no-open --addr 127.0.0.1:3070
MAGPIE_SERVICE_EOF
}

install_magpie() {
  info '安装 magpie。'
  copy_file "$MAGPIE_FILE" "$ROOTFS/root/.local/bin/magpie" 755
  mkdir -p "$ROOTFS/root/.config"
  if [ ! -s "$ROOTFS/root/.config/magpie-web.key" ]; then
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
      | write_rootfs_file "$ROOTFS/root/.config/magpie-web.key" 600
  fi
}

install_agent2api() {
  local extract_dir package_dir binary ui_dir

  info '安装 Agent2API。'
  extract_dir="$WORK_DIR/agent2api"
  mkdir -p "$extract_dir"
  tar -xzf "$AGENT2API_FILE" -C "$extract_dir" \
    || fail '解压 Agent2API 失败。'

  binary="$(find "$extract_dir" -type f -name agent2api-server -perm -u+x 2>/dev/null | head -n 1 || true)"
  [ -n "$binary" ] || binary="$(find "$extract_dir" -type f -name agent2api-server 2>/dev/null | head -n 1 || true)"
  [ -n "$binary" ] || fail 'Agent2API 包中缺少 agent2api-server。'
  ui_dir="$(find "$extract_dir" -type d -name ui 2>/dev/null | head -n 1 || true)"
  [ -n "$ui_dir" ] || fail 'Agent2API 包中缺少 ui 目录。'

  copy_file "$binary" "$ROOTFS/opt/agent2api/agent2api-server" 755
  mkdir -p "$ROOTFS/opt/agent2api/ui"
  cp -a "$ui_dir/." "$ROOTFS/opt/agent2api/ui/"
  chmod -R u+rwX,go+rX "$ROOTFS/opt/agent2api/ui"

  mkdir -p "$ROOTFS/etc/agent2api" "$ROOTFS/var/lib/agent2api"
  if [ ! -f "$ROOTFS/etc/agent2api/agent2api.env" ]; then
    cat <<'AGENT2API_ENV_EOF' | write_rootfs_file "$ROOTFS/etc/agent2api/agent2api.env" 600
# Agent2API 服务端环境变量（由 quick-shell 生成）。
# 修改后执行: arch-services restart agent2api
AGENT2API_PROXY_HOME=/var/lib/agent2api
AGENT2API_UI_DIR=/opt/agent2api/ui
AGENT2API_HOST=127.0.0.1
AGENT2API_PROXY_PORT=3065
AGENT2API_SELF_UPDATE=0
AGENT2API_ENV_EOF
  fi
}

restore_state() {
  local hash

  if [ "$PURGE_DATA" -eq 1 ]; then
    warn '已指定 --purge-data，跳过旧数据恢复。'
    return 0
  fi
  [ -n "$BACKUP_DIR" ] && [ -d "$BACKUP_DIR" ] || return 0

  if [ -d "$BACKUP_DIR/agent2api-data" ]; then
    mkdir -p "$ROOTFS/var/lib/agent2api"
    cp -a "$BACKUP_DIR/agent2api-data/." "$ROOTFS/var/lib/agent2api/"
  fi
  if [ -d "$BACKUP_DIR/agent2api-etc" ]; then
    mkdir -p "$ROOTFS/etc/agent2api"
    cp -a "$BACKUP_DIR/agent2api-etc/." "$ROOTFS/etc/agent2api/"
  fi
  if [ -d "$BACKUP_DIR/magpie-config" ]; then
    mkdir -p "$ROOTFS/root/.config/magpie"
    cp -a "$BACKUP_DIR/magpie-config/." "$ROOTFS/root/.config/magpie/"
  fi
  if [ -d "$BACKUP_DIR/magpie-share" ]; then
    mkdir -p "$ROOTFS/root/.local/share/magpie"
    cp -a "$BACKUP_DIR/magpie-share/." "$ROOTFS/root/.local/share/magpie/"
  fi
  if [ -f "$BACKUP_DIR/magpie-web.key" ]; then
    copy_file "$BACKUP_DIR/magpie-web.key" "$ROOTFS/root/.config/magpie-web.key" 600
  fi
  if [ -d "$BACKUP_DIR/root-ssh" ]; then
    mkdir -p "$ROOTFS/root/.ssh"
    cp -a "$BACKUP_DIR/root-ssh/." "$ROOTFS/root/.ssh/"
  fi
  if [ -d "$BACKUP_DIR/ssh" ]; then
    mkdir -p "$ROOTFS/etc/ssh"
    cp -a "$BACKUP_DIR/ssh/." "$ROOTFS/etc/ssh/"
  fi
  if [ -s "$BACKUP_DIR/root-shadow-line" ]; then
    hash="$(cut -d: -f2 "$BACKUP_DIR/root-shadow-line")"
    if [ -n "$hash" ]; then
      awk -F: -v h="$hash" 'BEGIN{OFS=":"} $1=="root" {$2=h} {print}' \
        "$ROOTFS/etc/shadow" > "$ROOTFS/etc/shadow.qs"
      mv -f "$ROOTFS/etc/shadow.qs" "$ROOTFS/etc/shadow"
      chmod 600 "$ROOTFS/etc/shadow"
    fi
  fi
}

ensure_magpie_key() {
  if [ ! -s "$ROOTFS/root/.config/magpie-web.key" ]; then
    mkdir -p "$ROOTFS/root/.config"
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
      | write_rootfs_file "$ROOTFS/root/.config/magpie-web.key" 600
  fi
}

set_root_password() {
  local password="$1"

  printf 'root:%s\n' "$password" \
    | proot-distro login "$DISTRO" -- chpasswd >/dev/null 2>&1
}

configure_root_login() {
  local generated=0

  if [ -n "$ROOT_PASSWORD" ]; then
    set_root_password "$ROOT_PASSWORD" \
      || fail '设置 root 密码失败（容器内缺少 chpasswd）。'
    info '已设置 --root-password 指定的 root 密码。'
    return 0
  fi

  local hash
  hash="$(awk -F: '$1 == "root" {print $2; exit}' "$ROOTFS/etc/shadow" 2>/dev/null || true)"
  if [ -n "$hash" ] && [ "$hash" != "!" ] && [ "$hash" != "*" ]; then
    info '已恢复旧 root 密码。'
    return 0
  fi

  ROOT_PASSWORD="$(od -An -N15 -tx1 /dev/urandom | tr -d ' \n')"
  generated=1
  set_root_password "$ROOT_PASSWORD" \
    || fail '生成 root 密码失败（容器内缺少 chpasswd）。'
  printf '%s\n' "$ROOT_PASSWORD" \
    | write_rootfs_file "$ROOTFS/root/.config/arch-root-password" 600
  [ "$generated" -eq 1 ] || return 0
}

install_ssh_keys() {
  local key_file="$HOME/.ssh/id_ed25519"
  local pub_file="$HOME/.ssh/id_ed25519.pub"

  mkdir -p "$ROOTFS/root/.ssh"
  chmod 700 "$ROOTFS/root/.ssh"

  if command -v ssh-keygen >/dev/null 2>&1; then
    mkdir -p "$HOME/.ssh"
    chmod 700 "$HOME/.ssh"
    if [ ! -f "$key_file" ]; then
      ssh-keygen -q -t ed25519 -N '' -C "quick-shell@$TERMUX_PACKAGE" \
        -f "$key_file" >/dev/null 2>&1 || warn '生成 Termux SSH 密钥失败。'
    fi
    if [ -f "$key_file" ] && [ ! -f "$pub_file" ]; then
      ssh-keygen -y -f "$key_file" > "$pub_file" 2>/dev/null \
        || warn '导出 Termux SSH 公钥失败。'
    fi
    if [ -s "$pub_file" ]; then
      printf '\n' >> "$ROOTFS/root/.ssh/authorized_keys"
      cat "$pub_file" >> "$ROOTFS/root/.ssh/authorized_keys"
    fi
  else
    warn 'Termux 中没有 ssh-keygen，跳过自动生成 SSH 密钥。'
  fi

  touch "$ROOTFS/root/.ssh/authorized_keys"
  sort -u -o "$ROOTFS/root/.ssh/authorized_keys" \
    "$ROOTFS/root/.ssh/authorized_keys" 2>/dev/null || true
  chmod 600 "$ROOTFS/root/.ssh/authorized_keys"
}

configure_ssh() {
  install_sshd_config
  install_ssh_keys

  info '生成 SSH 主机密钥。'
  proot-distro login "$DISTRO" -- ssh-keygen -A >/dev/null 2>&1 \
    || warn 'ssh-keygen -A 失败，sshd 启动时会重试。'

  info '校验 sshd 配置。'
  proot-distro login "$DISTRO" -- /usr/bin/sshd -t \
    || fail 'sshd 配置校验失败。'
}

install_commands() {
  mkdir -p "$COMMAND_DIR" "$BOOT_DIR"

  cat <<'ARCH_EOF' | write_rootfs_file "$COMMAND_DIR/arch" 755
#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
export PATH="$PREFIX/bin:$PREFIX/bin/applets:$PATH"
if [ "$#" -eq 0 ]; then
  exec proot-distro login archlinuxarm
fi
exec proot-distro login archlinuxarm -- "$@"
ARCH_EOF

  cat <<'ARCHSERVICES_EOF' | write_rootfs_file "$COMMAND_DIR/arch-services" 755
#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
export PATH="$PREFIX/bin:$PREFIX/bin/applets:$PATH"

DISTRO=archlinuxarm
ROOTFS="$PREFIX/var/lib/proot-distro/containers/$DISTRO/rootfs"
BASE="$ROOTFS/run/arch"
SERVICES='sshd agent2api magpie'

fail() { printf '[error] %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
用法:
  arch-services start [服务]    启动全部或指定服务
  arch-services stop [服务]     停止全部或指定服务
  arch-services restart [服务]  重启全部或指定服务
  arch-services status          查看状态
  arch-services logs [服务|all] 查看日志
  arch-services url             查看本地访问地址

服务名: sshd agent2api magpie
USAGE
}

valid_service() {
  case " $SERVICES " in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

service_binary() {
  case "$1" in
    sshd) printf '/usr/bin/sshd\n' ;;
    agent2api) printf '/opt/agent2api/agent2api-server\n' ;;
    magpie) printf '/root/.local/bin/magpie\n' ;;
  esac
}

pidfile_of() { printf '%s/%s.pid' "$BASE" "$1"; }

service_pid() {
  local file
  file="$(pidfile_of "$1")"
  [ -s "$file" ] || return 1
  cat "$file"
}

process_alive() {
  local pid="$1"
  local state
  [ -n "$pid" ] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  if state="$(awk '{print $3}' "/proc/$pid/stat" 2>/dev/null)"; then
    [ "$state" != Z ]
  else
    return 0
  fi
}

service_running() {
  local name="$1"
  local pid binary
  pid="$(service_pid "$name" 2>/dev/null || true)"
  [ -n "$pid" ] || return 1
  process_alive "$pid" || return 1
  [ -r "/proc/$pid/cmdline" ] || return 1
  binary="$(service_binary "$name")"
  tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "$binary"
}

start_one() {
  local name="$1"
  local i=0

  valid_service "$name" || fail "未知服务: $name"
  if service_running "$name"; then
    echo "$name 已在运行"
    return 0
  fi

  rm -f "$(pidfile_of "$name")"
  if ! timeout 60 proot-distro login --detach "$DISTRO" \
      -- "/usr/local/lib/arch-services/$name"; then
    fail "启动 $name 失败。"
  fi
  while [ "$i" -lt 100 ]; do
    if service_running "$name"; then
      echo "$name 已启动"
      return 0
    fi
    sleep 0.1
    i=$((i + 1))
  done

  printf '%s\n' "$name 启动失败，日志:" >&2
  tail -n 30 "$ROOTFS/var/log/arch/$name.log" 2>/dev/null >&2 || true
  return 1
}

stop_one() {
  local name="$1"
  local pid
  local i=0

  valid_service "$name" || fail "未知服务: $name"
  if ! service_running "$name"; then
    rm -f "$(pidfile_of "$name")"
    echo "$name 未运行"
    return 0
  fi

  pid="$(service_pid "$name")"
  kill -TERM "$pid" 2>/dev/null || true
  while service_running "$name" && [ "$i" -lt 100 ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if service_running "$name"; then
    kill -KILL "$pid" 2>/dev/null || true
  fi
  rm -f "$(pidfile_of "$name")"
  echo "$name 已停止"
}

cmd_start() {
  local name="${1:-}"
  local service

  if [ -n "$name" ]; then
    start_one "$name"
    return
  fi
  for service in $SERVICES; do
    start_one "$service" || true
  done
}

cmd_stop() {
  local name="${1:-}"
  local service

  if [ -n "$name" ]; then
    stop_one "$name"
    return
  fi
  for service in $SERVICES; do
    stop_one "$service" || true
  done
  proot-distro kill "$DISTRO" >/dev/null 2>&1 || true
  echo '已停止全部服务。'
}

cmd_restart() {
  local name="${1:-}"

  if [ -n "$name" ]; then
    stop_one "$name"
    start_one "$name"
    return
  fi
  cmd_stop
  cmd_start
}

cmd_status() {
  local service
  local failed=0

  if [ ! -d "$ROOTFS" ]; then
    echo '容器尚未安装'
    return 3
  fi
  for service in $SERVICES; do
    if service_running "$service"; then
      printf '%-12s running pid %s\n' "$service" "$(service_pid "$service")"
    else
      printf '%-12s stopped\n' "$service"
      failed=1
    fi
  done
  return "$failed"
}

cmd_logs() {
  local name="${1:-all}"
  local service
  local file

  if [ "$name" = all ]; then
    for service in $SERVICES; do
      echo "=== $service ==="
      tail -n 30 "$ROOTFS/var/log/arch/$service.log" 2>/dev/null || true
    done
    return 0
  fi

  valid_service "$name" || fail "未知服务: $name"
  file="$ROOTFS/var/log/arch/$name.log"
  [ -f "$file" ] || fail "日志不存在: $file"
  tail -n 100 "$file"
}

cmd_url() {
  local key=""
  [ -s "$ROOTFS/root/.config/magpie-web.key" ] \
    && key="$(cat "$ROOTFS/root/.config/magpie-web.key")"

  cat <<URLS
SSH        ssh -p 2222 root@127.0.0.1
Magpie     http://127.0.0.1:3070/?k=$key
Agent2API  http://127.0.0.1:3065/
URLS
}

main() {
  local action="${1:-status}"
  local name="${2:-}"

  case "$action" in
    start) cmd_start "$name" ;;
    stop) cmd_stop "$name" ;;
    restart) cmd_restart "$name" ;;
    status) cmd_status ;;
    logs) cmd_logs "${2:-all}" ;;
    url) cmd_url ;;
    -h|--help|help) usage ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
}

main "$@"
ARCHSERVICES_EOF

  cat <<'BOOT_EOF' | write_rootfs_file "$BOOT_DIR/20-arch-services" 755
#!/data/data/com.termux/files/usr/bin/sh
set -u
export HOME=/data/data/com.termux/files/home
export PREFIX=/data/data/com.termux/files/usr
export PATH="$PREFIX/bin:$PREFIX/bin/applets:$PATH"
unset LD_PRELOAD

exec >> "$HOME/.termux/boot/arch-services.log" 2>&1
echo "=== $(date) ==="
if command -v termux-wake-lock >/dev/null 2>&1; then
  termux-wake-lock
fi
"$PREFIX/bin/arch-services" start
"$PREFIX/bin/arch-services" status
BOOT_EOF

  if [ -f "$BOOT_DIR/10-services" ] && grep -q 'archlinuxarm' "$BOOT_DIR/10-services"; then
    mv -f "$BOOT_DIR/10-services" "$BOOT_DIR/10-services.bak.$(date +%Y%m%d-%H%M%S)"
    warn '已停用旧的 ~/.termux/boot/10-services（已备份）。'
  fi

  if ! command -v termux-wake-lock >/dev/null 2>&1; then
    warn '未找到 termux-wake-lock；请确认已安装 Termux:API/termux-tools。'
  fi
}

start_and_report() {
  local key

  if [ "$START_SERVICES" -eq 0 ]; then
    info '已指定 --no-start，跳过服务启动。'
    return 0
  fi

  info '启动服务。'
  "$COMMAND_DIR/arch-services" start || warn '服务启动失败，请查看 arch-services logs。'
  "$COMMAND_DIR/arch-services" status || true

  key="$(cat "$ROOTFS/root/.config/magpie-web.key" 2>/dev/null || true)"
  printf '\n'
  info '安装完成。'
  printf '%s\n' \
    '  SSH        ssh -p 2222 root@127.0.0.1' \
    "  Magpie     http://127.0.0.1:3070/?k=$key" \
    '  Agent2API  http://127.0.0.1:3065/' \
    '' \
    '  arch                    进入 Arch 容器' \
    '  arch-services status    查看服务状态' \
    '  arch-services stop      停止全部服务' \
    '  arch-services start     启动全部服务' \
    '  arch-services logs all  查看全部日志' \
    '' \
    "  开机自启脚本: $BOOT_DIR/20-arch-services"
  if [ -n "$ROOT_PASSWORD" ]; then
    printf '  root 密码: %s\n' "$ROOT_PASSWORD"
  fi
}

main() {
  parse_args "$@"
  require_termux
  ensure_dependencies

  WORK_DIR="$(mktemp -d "${TMPDIR:-$HOME/tmp}/quick-shell-arch.XXXXXX")"
  trap cleanup EXIT
  trap 'exit 130' INT

  resolve_assets
  stop_existing
  backup_state
  remove_container
  install_container

  install_sshd_config
  install_services
  install_magpie
  install_agent2api
  restore_state
  ensure_magpie_key
  configure_root_login
  configure_ssh
  install_commands

  start_and_report
}

main "$@"
