# Termux 上的 Arch Linux ARM 常驻环境

在 Termux 里用 `proot-distro` 安装一个干净的 Arch Linux ARM 容器，并把
`sshd`、`magpie`、`agent2api`（Agent2API）作为常驻服务托管。每个服务直接作为
独立 detached proot 会话的主命令；`arch-services` 负责启动、停止和状态，不依赖 systemd。

每次执行安装器都会**删除并重建容器**，确保 rootfs 干净；旧的数据目录会先备份，
安装完成后自动恢复。适合反复调试同一套服务。

## 前置

- Termux（建议 GitHub / F-Droid 的 debug 版，`run-as` 可用）。
- Termux:Boot（开机自启脚本放在 `~/.termux/boot/`）。
- Termux 内已安装 `proot-distro`、`curl`、`tar`、`openssh`（安装器会补装缺失项）。
- Android 设置里给 Termux 和 Termux:Boot 关闭电池优化、允许自启动（小米/澎湃
  还需要在“后台弹出界面”“锁屏显示”等权限里放行）。这是系统限制，脚本不做修改。
- 首次安装需要网络下载 `magpie` / `Agent2API` 的 arm64 产物；容器根文件系统会优先
  复用 `proot-distro` 的 OCI 缓存。

## 快速开始

### 在手机 Termux 里执行

把本目录复制到 Termux 后：

```bash
bash init_arch.sh
```

或从主机推送后执行：

```bash
adb push init_arch.sh /data/local/tmp/init_arch.sh
adb shell run-as com.termux sh -c \
  'cat /data/local/tmp/init_arch.sh > files/home/init_arch.sh'
adb shell run-as com.termux /data/data/com.termux/files/usr/bin/bash \
  /data/data/com.termux/files/home/init_arch.sh
```

### 在 Arch Linux 主机上通过 ADB 执行

```bash
bash install_arch.sh
# 指定设备
bash install_arch.sh --serial 10.42.0.141:5555
```

主机没有外网、或想固定版本时，先在主机下载好素材再推送：

```bash
mkdir -p assets
curl -fL -o assets/magpie-cli-linux-arm64 \
  https://github.com/yetone/magpie/releases/latest/download/magpie-cli-linux-arm64
curl -fL -o assets/SHA256SUMS \
  https://github.com/yetone/magpie/releases/latest/download/SHA256SUMS
curl -fL -o assets/agent2api-server-linux-arm64.tar.gz \
  https://github.com/aimod-cc/Agent2API/releases/latest/download/agent2api-server-linux-arm64.tar.gz
curl -fL -o assets/agent2api-server-linux-arm64.tar.gz.sha256 \
  https://github.com/aimod-cc/Agent2API/releases/latest/download/agent2api-server-linux-arm64.tar.gz.sha256

bash install_arch.sh --assets-dir "$PWD/assets"
```

手机侧下载慢时，也可以直接给 Termux 一个代理：

```bash
bash init_arch.sh --proxy http://10.0.0.2:7890
```

## 每次执行做了什么

1. 停止旧的服务会话。
2. 备份旧容器中的状态到：
   `~/.local/share/quick-shell/arch-backups/<时间戳>/`
   - `var/lib/agent2api`（账号、SQLite、日志）
   - `etc/agent2api`（环境变量）
   - `root/.config/magpie`、`root/.local/share/magpie`
   - `root/.config/magpie-web.key`
   - `root/.ssh`、`etc/ssh/ssh_host_*`
   - `etc/shadow` 的 root 行
3. `proot-distro remove archlinuxarm`，再从 OCI 缓存安装
   `arfshl/archlinuxarm`。
4. 安装服务启动脚本，恢复第 2 步的数据。
5. 写入 Termux 命令和 Termux:Boot 自启脚本。
6. 启动服务并打印访问地址。

默认保留最近 10 份备份。备份目录不参与容器重建，可随时手动回滚。

## 服务

| 服务 | 监听 | 说明 |
| --- | --- | --- |
| `sshd` | `0.0.0.0:2222` | 容器 root 的 SSH。22 是特权端口，Termux UID 不能绑定，所以用 2222 |
| `magpie` | `127.0.0.1:3070` | magpie web UI；gateway 默认 `127.0.0.1:3425` |

> 每个服务一个 detached PRoot 会话。单个 PRoot 同时追踪多个常驻进程时，
> 手机上容易出现负载升高或 adbd 卡死；分开后单个服务退出只影响自己。
| `agent2api` | `127.0.0.1:3065` | Agent2API 面板 + `/v1` 网关 |

> 安装的是 `magpie-cli-linux-arm64`（无 GUI 的 CLI 构建）。`magpie-linux-arm64`
> 是桌面版，依赖 Wayland/GTK，在 PRoot 中会报 `libwayland-client.so.0` 找不到。

除 SSH 外都只绑本机。从电脑访问时走 SSH 隧道：

```bash
ssh -p 2222 \
  -L 3070:127.0.0.1:3070 \
  -L 3065:127.0.0.1:3065 \
  root@<手机局域网 IP>
```

然后浏览器打开 `http://127.0.0.1:3070/` 和 `http://127.0.0.1:3065/`。

### root 登录

- 默认恢复旧容器的 root 密码哈希；首次安装若没有旧哈希，会生成随机密码并打印，
  同时保存到容器内 `/root/.config/arch-root-password`（权限 `0600`）。
- 也可显式指定：

  ```bash
  bash init_arch.sh --root-password 'your-password'
  ```

- 安装器会确保 Termux 的 `~/.ssh/id_ed25519` 存在，并把公钥追加到容器
  `/root/.ssh/authorized_keys`。从 Termux 本机可直接：

  ```bash
  ssh -p 2222 root@127.0.0.1
  ```

## 日常命令

安装后在 Termux 中可用：

```bash
arch                       # 进入 Arch 容器
arch-services start        # 启动全部服务
arch-services stop         # 停止全部服务
arch-services restart      # 重启全部服务
arch-services status       # 查看状态
arch-services start magpie # 只启动 magpie
arch-services stop magpie  # 只停止 magpie（不会再被自动拉起）
arch-services logs all     # 查看各服务日志
arch-services url          # 打印本地访问地址和 magpie key
```

`arch-services status` 只反映进程状态；服务进程存活但端口未就绪时，稍等几秒再访问。

### 开机自启

安装器写入 `~/.termux/boot/20-arch-services`：

```sh
termux-wake-lock
arch-services start
```

Termux:Boot 每次开机执行该目录下的可执行脚本。旧的
`~/.termux/boot/10-services` 如果引用了 `archlinuxarm`，会被改名为
`10-services.bak.<时间戳>`，避免和新的服务抢端口。

如果开机后服务没有起来，按顺序检查：

1. Termux:Boot 是否安装并至少打开过一次。
2. 小米/澎湃的“自启动”“后台运行”是否放行 Termux 和 Termux:Boot。
3. `~/.termux/boot/arch-services.log` 的内容。
4. `arch-services logs all`。

## 目录

```text
arch/
├── init_arch.sh    # Termux 内执行：重建容器、安装/恢复服务
├── install_arch.sh # 主机执行：ADB 推送并调用 init_arch.sh
└── README.md
```

容器内布局：

```text
/usr/local/lib/arch-services/           # 服务启动脚本（每个服务一个 PRoot 会话）
├── services                            # sshd / agent2api / magpie
├── sshd
├── agent2api
└── magpie
/etc/ssh/sshd_config.d/00-termux.conf   # Port 2222、UsePAM no
/etc/agent2api/agent2api.env             # Agent2API 环境变量
/opt/agent2api/                          # Agent2API 程序与 ui
/root/.local/bin/magpie                 # magpie
/root/.config/magpie/                   # magpie 数据
/var/lib/agent2api/                      # Agent2API 数据
/var/log/arch/                          # 服务日志
/run/arch/<service>.pid                 # 服务 PID
```

## 选项

`init_arch.sh`：

| 选项 | 作用 |
| --- | --- |
| `--assets-dir DIR` | 使用本地素材，不联网下载二进制 |
| `--proxy URL` | 下载素材时使用 HTTP(S) 代理 |
| `--refresh` | 忽略素材缓存，强制重新下载 |
| `--purge-data` | 不恢复旧数据（仍会备份） |
| `--root-password PASS` | 设置 root 密码 |
| `--no-start` | 安装完成不启动服务 |

`install_arch.sh` 额外支持 `--serial SERIAL`；其余选项原样传给
`init_arch.sh`。

## 卸载

```bash
arch-services stop
proot-distro remove archlinuxarm
rm -f ~/.termux/boot/20-arch-services
rm -f "$PREFIX/bin/arch" "$PREFIX/bin/arch-services"
```

备份和素材缓存默认保留：

```text
~/.local/share/quick-shell/arch-backups/
~/.cache/quick-shell/arch/
```

## 排错

**容器里 DNS 不工作**

`proot-distro` 安装时会从 Android 取 DNS。换网络后可在容器里检查：

```bash
arch
cat /etc/resolv.conf
```

必要时写入当前网络可用的 DNS（例如 `223.5.5.5`、`119.29.29.29`）。

**magpie 首次启动很慢**

`magpie` 会下载/初始化 Bun 和插件宿主，首次启动可能需要几十秒。看日志：

```bash
arch-services logs magpie
```

**Agent2API 启动后立刻退出**

先看日志，再确认数据目录权限：

```bash
arch-services logs agent2api
arch
ls -ld /var/lib/agent2api /opt/agent2api
```

如果旧数据 schema 比当前程序新，程序会拒绝启动。安装器总是下载最新 arm64
包；仍不匹配时从备份恢复或使用 `--purge-data` 重建。

**端口被占用**

旧服务进程没退干净时，`arch-services stop` 会回退到
`proot-distro kill archlinuxarm`。仍失败就手动：

```bash
proot-distro ps
proot-distro kill archlinuxarm
```

**不要用 systemd**

PRoot 里没有真正的 PID 1/systemd。这个方案每个服务一个 detached PRoot 会话，
服务退出后执行 `arch-services start` 重新拉起；不要把多个常驻进程塞进同一个 PRoot。
