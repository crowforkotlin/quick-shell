# Quick Shell

用于 Termux、ADB 和 Shizuku 以及 zsh/vim 的 Shell 工具，按平台分目录：

- `windows/`：Git Bash + zsh 终端初始化。
- `unix/`：Linux、macOS、Termux 的 zsh 与 vim 初始化。
- `shizuku/`：Termux、ADB、Shizuku 命令与部署脚本。

Arch Linux 主机需要先安装 Android platform-tools:

```bash
sudo pacman -S android-tools
```

## 功能

- `adb-connect`：连接本机上的无线调试端口。
- `shizuku`：连接无线调试、切换到 `localhost:5555`，并启动 Shizuku。
- `rish`：使用 Shizuku 执行 Shell 命令。
- `light`：设置和查看屏幕息屏时间。
- `wf`：打开开发者选项中的无线调试页面。
- `arch` / `arch-services`：在 Termux 中重建 Arch Linux ARM 容器，托管
  `sshd`、`magpie` 和 `Agent2API`，并支持 Termux:Boot 开机自启。

## 目录

```text
.
├── starship.toml
├── scripts
│   ├── adbfetch.sh
│   └── install_zshrc.sh
├── windows
│   ├── init_windows_zsh.sh
│   ├── psmux.conf
│   └── zshrc.template
├── unix
│   ├── init_zsh.sh
│   ├── init_zsh_root.sh
│   ├── init_vim.sh
│   └── zshrc.template
└── shizuku
    ├── init_shizuku.sh
    ├── init_light.sh
    ├── termux-init
    │   ├── arch
    │   │   ├── init_arch.sh
    │   │   ├── install_arch.sh
    │   │   └── README.md
    │   ├── bin
    │   │   ├── adb-connect
    │   │   ├── light
    │   │   ├── shizuku
    │   │   └── wf
    │   ├── init_termux.sh
    │   ├── install_termux.bat
    │   ├── install_termux.sh
    │   └── termux.sh
    └── termux-py
```

`unix/zshrc.template` 和 `windows/zshrc.template` 提供各平台的公共配置。安装脚本通过 `scripts/install_zshrc.sh` 写入 `~/.zshrc`，Unix 还会把 `__QS_TARGET_DIR__` 替换为实际的脚本目录。两份模板最后都会加载可选的 `~/.zshrc.local`。

`starship.toml` 是两端共用的 Starship 配置，结构沿用 `crowforkotlin/crowforkotlin.config.starship` 的 `mac` 分支，只替换配色：各段沿用终端 half-dark 主题的色相并保持原生饱和度，压暗到 `#dcdfe4` 文字对比度不低于 4.6:1（用户名 `#804e8f`、目录 `#96494f`、git `#705e3c`、语言 `#38658a`、docker `#326970`、时间 `#436482`）。初始化脚本直接复制它到 `~/.config/starship.toml`，不再从远端仓库下载。

仓库不再保存 `rish_shizuku.dex`。安装时会优先从设备中已安装的 Shizuku APK 提取 `assets/rish` 和 `assets/rish_shizuku.dex`，并将运行时 dex 安装到 Termux 的 `$PREFIX/bin`，权限设置为 `0400`。这样可以避免仓库中的 dex 与设备上的 Shizuku 版本不一致。

## 主机部署（Android）

先在设备上安装 Termux 和 Shizuku，打开 Termux 完成首次初始化，并通过 USB ADB 授权设备。Arch Linux 上执行:

```bash
bash shizuku/termux-init/install_termux.sh
```

脚本默认部署到现有 Termux，不卸载应用。若需要下载并安装最新版 Termux GitHub debug APK:

```bash
bash shizuku/termux-init/install_termux.sh --install-app
```

设备上有多个 ADB 目标时指定序列号:

```bash
bash shizuku/termux-init/install_termux.sh --serial SERIAL
```

如果 Termux 尚未完成初始化，可以先使用 `--no-run` 完成文件部署，打开 Termux 后再次执行提示中的命令。

## Arch Linux 容器（Termux）

`shizuku/termux-init/arch/` 提供一个可重复执行的安装器：每次执行都会删除并重建
`archlinuxarm` 容器，备份并恢复 `magpie`、`Agent2API` 和 SSH 状态，然后用
独立的 detached PRoot 会话托管 `sshd`、`magpie`、`agent2api`，并写入
Termux:Boot 自启脚本。

在主机上通过 ADB 执行：

```bash
bash shizuku/termux-init/arch/install_arch.sh
```

在 Termux 内执行：

```bash
bash init_arch.sh
```

安装后可用 `arch` 进入容器，用 `arch-services start|stop|status|logs` 管理服务。
完整说明见 [`shizuku/termux-init/arch/README.md`](shizuku/termux-init/arch/README.md)。

主机端部署使用 `run-as com.termux` 写入 Termux 私有目录。使用非 debug 版 Termux 时，如果 `run-as` 被系统拒绝，请在 Termux 内手动执行初始化脚本，或安装 GitHub debug 版 Termux。

## Termux 内手动安装

在 Termux 中进入本仓库目录后执行:

```bash
bash shizuku/termux-init/init_termux.sh
```

也可以分别执行:

```bash
bash shizuku/init_shizuku.sh
bash shizuku/init_light.sh
```

默认来源是设备中已安装的 Shizuku APK。如果 APK 路径无法读取，可以指定本地 APK 或下载最新版:

```bash
bash shizuku/init_shizuku.sh --apk /sdcard/Download/shizuku.apk
bash shizuku/init_shizuku.sh --source latest
```

## Termux 命令

在开发者选项中打开无线调试后，使用无线调试端口:

```bash
wf
adb-connect 37123
```

首次使用无线调试配对功能时:

```bash
adb-connect pair 37891 123456
```

连接并启动 Shizuku:

```bash
shizuku 37123
```

启动成功后，需要在 Shizuku 中授权 Termux。随后可以使用:

```bash
rish
rish -c 'settings get system screen_off_timeout'
```

屏幕息屏时间命令:

```bash
light 10
light seconds 30
light never
light status
```

`light 10` 表示十分钟，`light never` 使用 Android 支持的最大超时值。输入值超过 Android `screen_off_timeout` 的范围时脚本会拒绝执行。

## `termux-init` 的作用

`shizuku/termux-init/init_termux.sh` 是 Termux 部署入口。它可以从 `adb shell` 环境通过 `run-as` 进入 Termux 用户，也可以直接在 Termux 内执行；随后复制脚本到 `$HOME/.local/share/quick-shell`，安装 `rish`、ADB 快捷命令和 `light`。

`shizuku/termux-init/termux.sh` 是独立的 Termux Shell 入口，用于从 `adb shell` 进入 Termux 用户环境。无参数时优先进入 Zsh，未安装 Zsh 时回退到 Bash；使用 `--command` 可以执行指定命令:

```bash
adb push shizuku/termux-init/termux.sh /data/local/tmp/termux.sh
adb shell sh /data/local/tmp/termux.sh
adb shell "sh /data/local/tmp/termux.sh --command 'exec zsh -il'"
```

Windows 主机可以执行 `shizuku/termux-init/install_termux.bat`。该脚本与 Linux/macOS 部署器使用相同的 Termux 私有目录流程，不负责下载 Termux APK。

`rish` 的提取和安装流程参考了 [rish_installer](https://github.com/merbah3266/rish_installer)，但本项目只使用已安装 Shizuku APK 或官方 Release，不把 dex 文件提交到仓库。

## 同步 zshrc，保留本机配置

只在 `~/.zshrc.local` 里写这台机器特有的路径、代理、环境变量、别名和函数。没有本机配置时可以不建这个文件。安装和同步都不会改写它。

第一次从旧版迁移时，对照当前平台的 `zshrc.template`，把旧 `~/.zshrc` 中自己添加或修改的部分复制到 `~/.zshrc.local`。不要整份复制，否则会再次初始化插件和提示符。比如：

```zsh
# ~/.zshrc.local
export ANDROID_HOME="$HOME/Android/Sdk"
path=("$ANDROID_HOME/platform-tools" "$HOME/bin" "${path[@]}")
alias work='cd ~/work'
```

`path` 是 Zsh 中与 `PATH` 同步的数组。把本机目录放在 `"${path[@]}"` 前面可以优先使用本机工具，放在后面则优先使用已有工具。两份模板都按首次出现的位置去重。需要在插件初始化前就能找到的命令，不能只靠末尾的本机配置提供。

已安装 Zsh 的机器在仓库根目录拉取更新后，按平台执行一条命令：

```bash
bash unix/init_zsh.sh --sync-zshrc             # Linux、macOS、Termux
bash windows/init_windows_zsh.sh --sync-zshrc  # Windows Git Bash
```

如果旧配置改过 Unix 的脚本自动加载目录 `QS_DIR`，请在同步时指定，例如 `QUICK_SHELL_TARGET_DIR="$HOME/scripts" bash unix/init_zsh.sh --sync-zshrc`。它和 `PATH` 不同，加载 `~/.zshrc.local` 时脚本别名已经生成。

`--sync-zshrc` 只刷新 `~/.zshrc`，不会安装软件、更新插件、更改默认 Shell 或覆盖 Starship 等其他配置。内容变化时，脚本先检查新模板的 Zsh 语法，再将旧文件备份为 `~/.zshrc.bak.<时间戳>.<随机后缀>` 并打印路径。内容相同时跳过写入和备份。若 `~/.zshrc` 是符号链接，脚本会停止。同步后打开新终端生效。

## Windows 主机（Git Bash + zsh）

用 Git Bash 作为主终端时执行:

```bash
bash windows/init_windows_zsh.sh
```

运行前需要准备：Git Bash（提供 `bash`、`git`、`curl`）、已把 `C:\msys64\usr\bin` 和 `C:\msys64\ucrt64\bin` 加入 `PATH` 的 MSYS2 pacman、以及 Chocolatey（pacman 没有的包用它兜底）。脚本启动时打印这些前提并检查现有工具，已安装的直接复用，不会再用 pacman 重复安装 `git`/`curl`；仅在缺失时用 pacman 安装 zsh，结束时安装 lsd 和 fzf（pacman 优先，choco 兜底），用 choco 安装 starship（失败则下载 GitHub Release 到 `~/.local/bin`），部署 `~/.config/starship.toml`，从 `windows/zshrc.template` 安装 `~/.zshrc`，并在 `~/.bashrc` 末尾追加 `exec zsh`。脚本同时把 `windows/psmux.conf` 安装为 `~/.psmux.conf`，并把其中的 `__QS_ZSH__` 替换为本机 zsh 路径；已安装 psmux 时新会话直接使用 Catppuccin Mocha 状态栏和 zsh 面板。

zsh 模板使用 vi 键位（`bindkey -v`，`KEYTIMEOUT=1`）；`ls`/`ll`/`la` 使用 `lsd --icon-theme unicode`，图标走终端的 emoji 回退，安装 Nerd Font 后可去掉该参数改用 fancy 图标。安装了 fastfetch 时会提供 `ff` 别名（`fastfetch --logo none`）。psmux 的 `Alt+1..9` 直接切换窗口，`Alt+r`（兼容 `Alt+Shift+r`）重命名当前窗口，`Alt+Shift+[` / `Alt+Shift+]` 左右调整窗口顺序，`Ctrl+w` 关闭当前窗口（连同其中的分屏）；`Alt+t` 新建窗口，`Alt+\`/`Alt+-` 分屏。`Ctrl+w` 是 psmux 的 root 绑定，会先于 zsh 截获按键，因此 shell 内不能再使用 Ctrl+w 删除前一个单词。

## Unix 主机（Linux、macOS、Termux）

交互式执行:

```bash
bash unix/init_zsh.sh
```

脚本先显示系统、包管理器和脚本目录，再选择安装方式：

- `1` 重新安装：按模板刷新 `.zshrc`，移除旧的 `.p10k.zsh` 和 Zinit 目录，重新下载插件。
- `2` 更新插件（默认）：保留 `.zshrc`，更新已有插件并安装缺失的插件。
- `3` 重装插件：保留 `.zshrc`，重新下载插件。

三种方式都保留 `~/.zshrc.local`，只安装缺失的命令。Starship 配置有变化时，先备份为 `~/.config/starship.toml.bak` 再更新。默认 Shell 已指向目标 Zsh 时，不再运行 `chsh`。只想同步 `.zshrc` 时，使用 `bash unix/init_zsh.sh --sync-zshrc`。

脚本会列出复用的命令路径、配置备份和每个插件的处理结果。设置 `NO_COLOR=1` 或将输出重定向到文件时，脚本自身的提示不带颜色。

以 root 为当前目录部署时:

```bash
sudo sh unix/init_zsh_root.sh
```

两者的 zsh 配置都来自 `unix/zshrc.template`；`init_zsh_root.sh` 会调用同目录的 `init_zsh.sh`，并复用该目录作为自动加载目录。Vim 配置单独执行:

```bash
bash unix/init_vim.sh
```

## 检查脚本

Arch Linux 或其他 Bash 环境可以执行:

```bash
bash -n shizuku/init_shizuku.sh shizuku/init_light.sh
bash -n shizuku/termux-init/init_termux.sh shizuku/termux-init/install_termux.sh
for file in shizuku/termux-init/bin/* shizuku/termux-init/termux.sh; do sh -n "$file"; done
for file in scripts/install_zshrc.sh windows/init_windows_zsh.sh unix/init_zsh.sh unix/init_zsh_root.sh unix/init_vim.sh; do bash -n "$file" || break; done
for file in windows/zshrc.template unix/zshrc.template; do zsh -fn "$file" || break; done
TERM=xterm-256color STARSHIP_CONFIG=starship.toml starship prompt >/dev/null
```

主机端依赖 Bash 和 `adb`；`--install-app` 额外需要 `curl`。`awk`、`tr` 和 `mktemp` 使用系统提供的标准 Unix 工具。Android 侧命令由 Termux 的 `android-tools`、`curl` 和 `unzip` 提供。
