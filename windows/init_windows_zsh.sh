#!/usr/bin/env bash
# quick-shell: minimal zsh setup for Git Bash on Windows.
# Scope: zsh (pacman, only if missing), lsd and fzf (pacman first, choco
# fallback), starship (choco, then GitHub release), starship.toml, ~/.zshrc,
# ~/.psmux.conf.
# Prerequisites: Git Bash, MSYS2 pacman on PATH, Chocolatey for gaps.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ZSHRC="$HOME/.zshrc"
BASHRC="$HOME/.bashrc"
PSMUX_CONF="$HOME/.psmux.conf"
MSYS_UCRT_BIN="/c/msys64/ucrt64/bin"
STARSHIP_CONFIG_URL="https://raw.githubusercontent.com/crowforkotlin/crowforkotlin.config.starship/mac/starship.toml"

log() { printf '[quick-shell] %s\n' "$*"; }
die() { printf '[quick-shell] ERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Only run inside Git Bash; edits ~/.bashrc, ~/.zshrc and ~/.psmux.conf.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) ;;
  *) die "run this script inside Git Bash on Windows" ;;
esac

cat <<'EOF'
[quick-shell] Windows prerequisites (install once, before this script):
  - Git Bash          provides bash, git, curl, unzip
  - MSYS2 + pacman    add C:\msys64\usr\bin and C:\msys64\ucrt64\bin to PATH
  - Chocolatey        fallback for packages pacman does not provide
[quick-shell] checking what already exists; installed tools are not reinstalled.
EOF

# Existing tools are reused; only what is missing gets installed later.
if have git; then
  log "git: $(command -v git)"
else
  die "git is missing; Git for Windows (Git Bash) ships it"
fi
if have curl; then
  log "curl: $(command -v curl)"
else
  log "WARN curl is missing; starship.toml and the release fallback need it"
fi
if have pacman; then
  log "pacman: $(command -v pacman)"
else
  log "WARN pacman is missing; zsh is required up front and extras need chocolatey"
fi
if have choco; then
  log "choco: $(command -v choco)"
else
  log "WARN chocolatey is missing; it is only needed for packages pacman lacks"
fi

# Normalize a Windows-style HOME (C:\Users\...) so every path below is POSIX.
[[ $HOME == [A-Za-z]:* ]] && command -v cygpath >/dev/null 2>&1 && HOME=$(cygpath -u "$HOME")

# zsh: install with pacman only when missing.
if ! command -v zsh >/dev/null 2>&1; then
  command -v pacman >/dev/null 2>&1 || die "zsh is missing and pacman is not on PATH"
  log "installing zsh with pacman"
  pacman -S --needed --noconfirm zsh || die "pacman could not install zsh"
fi
zsh -c 'exit' >/dev/null 2>&1 || die "zsh cannot start: $(command -v zsh)"

# starship: chocolatey first, release archive as a non-admin fallback.
install_starship() {
  command -v starship >/dev/null 2>&1 && return 0
  # PATH here is the caller's; zsh adds ~/.local/bin only later.
  [[ -x "$HOME/.local/bin/starship.exe" ]] && return 0
  [[ -x "/c/Program Files/starship/starship.exe" ]] && return 0
  [[ -x "/c/ProgramData/chocolatey/lib/starship/tools/starship.exe" ]] && return 0
  if command -v choco >/dev/null 2>&1; then
    log "installing starship with chocolatey"
    choco install starship -y --no-progress
    # The shim can lag behind the install; check the executable directly.
    [[ -x "/c/Program Files/starship/starship.exe" ]] && return 0
    command -v starship >/dev/null 2>&1 && return 0
    log "chocolatey failed; downloading the release archive instead"
  fi
  local bin="$HOME/.local/bin" zip="${TMPDIR:-/tmp}/starship-$$.zip"
  local url="https://github.com/starship/starship/releases/latest/download/starship-x86_64-pc-windows-msvc.zip"
  mkdir -p "$bin" || return 1
  log "downloading starship from github"
  curl -fsSL --connect-timeout 10 --max-time 180 -o "$zip" "$url" || { rm -f "$zip"; return 1; }
  powershell -NoProfile -Command "Expand-Archive -LiteralPath '$(cygpath -w "$zip")' -DestinationPath '$(cygpath -w "$bin")' -Force" || { rm -f "$zip"; return 1; }
  rm -f "$zip"
  [[ -x "$bin/starship.exe" ]]
}
if install_starship; then
  log "starship is available"
else
  log "starship install failed; the prompt will fall back to zsh's default"
fi

# starship.toml: deploy the repository config and keep one backup.
if command -v curl >/dev/null 2>&1; then
  mkdir -p "$HOME/.config"
  [[ -f "$HOME/.config/starship.toml" ]] && cp "$HOME/.config/starship.toml" "$HOME/.config/starship.toml.bak"
  cfg_tmp="${TMPDIR:-/tmp}/starship-$$.toml"
  if curl -fsSL --connect-timeout 10 --max-time 60 -o "$cfg_tmp" "$STARSHIP_CONFIG_URL"; then
    mv "$cfg_tmp" "$HOME/.config/starship.toml"
    log "wrote $HOME/.config/starship.toml"
  else
    rm -f "$cfg_tmp"
    log "could not download starship.toml; keeping the existing config"
  fi
else
  log "curl is missing; starship.toml is not downloaded"
fi

# Install the zshrc from the sibling template; keep the previous file as .bak.
[[ -f "$SCRIPT_DIR/zshrc.template" ]] || die "template not found: $SCRIPT_DIR/zshrc.template"
[[ -f "$ZSHRC" ]] && cp "$ZSHRC" "$ZSHRC.bak"
cp "$SCRIPT_DIR/zshrc.template" "$ZSHRC" || die "could not write $ZSHRC"
log "installed $ZSHRC from $SCRIPT_DIR/zshrc.template"

# psmux reads ~/.psmux.conf for new sessions. Resolve the zsh path at install
# time because psmux's default-shell needs a Windows path, not a POSIX one.
[[ -f "$SCRIPT_DIR/psmux.conf" ]] || die "psmux config not found: $SCRIPT_DIR/psmux.conf"
zsh_win="$(cygpath -m "$(command -v zsh)")"
[[ "$zsh_win" == *.exe ]] || zsh_win="${zsh_win}.exe"
[[ -f "$PSMUX_CONF" ]] && cp "$PSMUX_CONF" "$PSMUX_CONF.bak"
sed "s|__QS_ZSH__|$zsh_win|g" "$SCRIPT_DIR/psmux.conf" >"$PSMUX_CONF" || die "could not write $PSMUX_CONF"
log "installed $PSMUX_CONF (default-shell: $zsh_win)"
if ! have psmux; then
  log "WARN psmux is not installed; $PSMUX_CONF is ready for when it is"
fi

# Start zsh from every interactive Git Bash; safe to re-run.
if grep -q 'quick-shell: start zsh' "$BASHRC" 2>/dev/null; then
  log "$BASHRC already starts zsh"
else
  printf '\n# quick-shell: start zsh\nif [ -t 1 ]; then exec zsh; fi\n' >>"$BASHRC"
  log "added zsh startup to $BASHRC"
fi

# Extras run after the zsh setup; the zshrc only needs them at shell start.
# pacman first (mingw-w64/ucrt64 build), chocolatey when pacman has no package.
install_extra() {
  local name=$1 pkg
  if have "$name" || [[ -x "$MSYS_UCRT_BIN/$name.exe" ]]; then
    log "$name: already available, skipping"
    return 0
  fi
  if have pacman; then
    pkg=$(pacman -Ssq "^mingw-w64-ucrt-x86_64-$name$" 2>/dev/null | head -n 1)
    if [[ -n "$pkg" ]]; then
      log "installing $name with pacman ($pkg)"
      if pacman -S --needed --noconfirm "$pkg"; then
        hash -r
        if have "$name" || [[ -x "$MSYS_UCRT_BIN/$name.exe" ]]; then
          log "$name: installed with pacman"
          return 0
        fi
      fi
      log "pacman did not provide $name; trying chocolatey"
    fi
  fi
  if have choco; then
    log "installing $name with chocolatey"
    choco install "$name" -y --no-progress
    hash -r
    if have "$name"; then
      log "$name: installed with chocolatey"
      return 0
    fi
  fi
  log "WARN $name could not be installed; the zshrc keeps its fallback"
  return 1
}

install_extra lsd
install_extra fzf

log "done; open a new Git Bash, the first zsh start downloads zinit and plugins"
