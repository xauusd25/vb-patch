#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
#  vb-patch installer  ·  Termux · Linux · macOS
#
#  Install:    curl -fsSL https://raw.githubusercontent.com/xauusd25/vb-patch/main/installer.sh | bash
#  Update:     run the same command again
#  Uninstall:  curl -fsSL https://raw.githubusercontent.com/xauusd25/vb-patch/main/installer.sh | bash -s -- --uninstall
#
#  Options:
#    --with-fastboot   also install fastboot (needed for `vb-patch patch --flash`)
#    --update          update vb-patch
#    --uninstall       remove vb-patch
#    -h, --help        show this help
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail

REPO="xauusd25/vb-patch"
BRANCH="${VB_PATCH_BRANCH:-main}"
TARBALL_URL="https://github.com/${REPO}/archive/refs/heads/${BRANCH}.tar.gz"

ACTION="install"
WITH_FASTBOOT=0

# ── plain output ──────────────────────────────────────────────────────────────
TOTAL=5
STEP=0

banner() {
  if [ -t 1 ]; then
    printf '\033[3J\033[2J\033[H'
  fi
  cat <<'LOGO'
██╗   ██╗██████╗       ██████╗  █████╗ ████████╗ ██████╗██╗  ██╗
██║   ██║██╔══██╗      ██╔══██╗██╔══██╗╚══██╔══╝██╔════╝██║  ██║
██║   ██║██████╔╝█████╗██████╔╝███████║   ██║   ██║     ███████║
╚██╗ ██╔╝██╔══██╗╚════╝██╔═══╝ ██╔══██║   ██║   ██║     ██╔══██║
 ╚████╔╝ ██████╔╝      ██║     ██║  ██║   ██║   ╚██████╗██║  ██║
  ╚═══╝  ╚═════╝       ╚═╝     ╚═╝  ╚═╝   ╚═╝    ╚═════╝╚═╝  ╚═╝
LOGO
  printf 'vb-patch installer\n\n'
}

info() { printf '%s\n' "$1"; }
warn() { printf 'Warning: %s\n' "$1" >&2; }
fail() { printf 'Error: %s\n' "$1" >&2; exit 1; }

render_progress() {
  local percent="$1" msg="$2" width=20 filled bar='' i
  filled=$((percent * width / 100))
  for ((i = 0; i < width; i++)); do
    if [ "$i" -lt "$filled" ]; then bar+='#'; else bar+='-'; fi
  done
  printf '\r\033[K[%s] %3d%%  %s' "$bar" "$percent" "$msg"
}

run_step() { # run_step "message" command args...
  local msg="$1" rc=0
  shift
  if [ -t 1 ]; then
    render_progress "$((STEP * 100 / TOTAL))" "$msg"
  else
    printf '%s... ' "$msg"
  fi

  if "$@" >/dev/null; then
    STEP=$((STEP + 1))
    if [ -t 1 ]; then
      render_progress "$((STEP * 100 / TOTAL))" "$msg"
    else
      printf 'done\n'
    fi
  else
    rc=$?
    if [ -t 1 ]; then printf '\n' >&2; fi
    printf '%s (failed)\n' "$msg" >&2
    return "$rc"
  fi
}

usage() {
  sed -n '2,13p' "${BASH_SOURCE[0]:-$0}" 2>/dev/null | sed 's/^# \{0,1\}//' || true
}

# ── platform ──────────────────────────────────────────────────────────────────
PLATFORM=""; PM=""; SUDO=""; INSTALL_DIR=""; BIN_DIR=""; SCRIPT_DIR=""

detect_platform() {
  local uname_s
  uname_s="$(uname -s)"
  if [ -n "${PREFIX:-}" ] && [[ "$PREFIX" == *com.termux* ]]; then
    PLATFORM="termux"; PM="pkg"
    BIN_DIR="$PREFIX/bin"
  elif [ "$uname_s" = "Darwin" ]; then
    PLATFORM="macos"; PM="brew"
    BIN_DIR="$HOME/.local/bin"
  elif [ "$uname_s" = "Linux" ]; then
    PLATFORM="linux"
    BIN_DIR="$HOME/.local/bin"
    local p
    for p in apt-get dnf pacman zypper apk; do
      if command -v "$p" >/dev/null 2>&1; then PM="$p"; break; fi
    done
  else
    fail "Unsupported OS: $uname_s"
  fi
  INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/vb-patch"

  if [ "$PLATFORM" != "termux" ] && [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  fi

  if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  fi
}

ask_action() {
  [ "$ACTION" = "install" ] || return 0
  detect_platform
  [ -x "$BIN_DIR/vb-patch" ] || return 0

  if [ -t 1 ] && [ -r /dev/tty ]; then
    printf 'vb-patch is already installed.\n'
    printf 'Choose an action: [1] Update  [2] Uninstall  [3] Exit: '
    local choice="1"
    read -r choice < /dev/tty || choice="1"
    case "$choice" in
      2) ACTION="uninstall" ;;
      3) exit 0 ;;
      *) ACTION="update" ;;
    esac
  else
    ACTION="update"
  fi
}

pkg_name() { # generic name -> package name for $PM
  case "$1:$PM" in
    python3:pkg | python3:pacman | python3:brew) echo "python" ;;
    *) echo "$1" ;;
  esac
}

# shellcheck disable=SC2086  # $SUDO is intentionally unquoted (may be empty)
pm_install() {
  case "$PM" in
    pkg)     pkg install -y "$@" ;;
    apt-get) $SUDO apt-get update -y && $SUDO apt-get install -y "$@" ;;
    dnf)     $SUDO dnf install -y "$@" ;;
    pacman)  $SUDO pacman -S --noconfirm --needed "$@" ;;
    zypper)  $SUDO zypper --non-interactive install "$@" ;;
    apk)     $SUDO apk add "$@" ;;
    brew)    brew install "$@" ;;
    *)       return 1 ;;
  esac
}

# shellcheck disable=SC2086
install_fastboot() {
  case "$PM" in
    pkg)     pkg install -y android-tools ;;
    apt-get) $SUDO apt-get install -y fastboot ;;
    dnf | pacman | zypper | apk) pm_install android-tools ;;
    brew)    brew install --cask android-platform-tools ;;
    *)       return 1 ;;
  esac
}

# ── steps ─────────────────────────────────────────────────────────────────────
check_system() {
  detect_platform
}

ensure_deps() {
  local missing=() need
  for need in python3 curl tar; do
    command -v "$need" >/dev/null 2>&1 || missing+=("$(pkg_name "$need")")
  done
  if [ "$WITH_FASTBOOT" -eq 1 ] && ! command -v fastboot >/dev/null 2>&1; then
    NEED_FASTBOOT=1
  fi

  if [ "${#missing[@]}" -eq 0 ] && [ "${NEED_FASTBOOT:-0}" -eq 0 ]; then
    return
  fi

  [ -n "$PM" ] || fail "No supported package manager found. Install manually: ${missing[*]:-fastboot}"

  if [ -n "$SUDO" ]; then
    printf 'Administrator access is needed to install packages.\n' >&2
    sudo -v || fail "sudo authentication failed"
  elif [ "$PLATFORM" = "linux" ] && [ "$(id -u)" -ne 0 ]; then
    fail "Need root or sudo to install: ${missing[*]:-fastboot}"
  fi

  if [ "${#missing[@]}" -gt 0 ]; then
    pm_install "${missing[@]}" >/dev/null || return $?
  fi
  if [ "${NEED_FASTBOOT:-0}" -eq 1 ]; then
    install_fastboot >/dev/null || return $?
  fi
}
NEED_FASTBOOT=0

fetch_source() {
  local tmp
  tmp="$(mktemp -d)"
  if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/vb_patch/__init__.py" ]; then
    cp -R "$SCRIPT_DIR/vb_patch" "$tmp/"
  else
    curl -fsSL "$TARBALL_URL" | tar -xz -C "$tmp" --strip-components=1
  fi
  [ -f "$tmp/vb_patch/__init__.py" ] || { echo "downloaded archive has an unexpected layout"; return 1; }
  rm -rf "$INSTALL_DIR"
  mkdir -p "$INSTALL_DIR"
  cp -R "$tmp/vb_patch" "$INSTALL_DIR/"
  find "$INSTALL_DIR" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
  rm -rf "$tmp"
}

write_launchers() {
  mkdir -p "$BIN_DIR"
  cat >"$BIN_DIR/vb-patch" <<LAUNCHER
#!/usr/bin/env sh
# vb-patch launcher (generated by installer.sh)
PYTHONPATH="$INSTALL_DIR\${PYTHONPATH:+:\$PYTHONPATH}"
export PYTHONPATH
exec python3 -m vb_patch "\$@"
LAUNCHER
  chmod +x "$BIN_DIR/vb-patch"
  ln -sf "$BIN_DIR/vb-patch" "$BIN_DIR/vbp"
}

verify() {
  "$BIN_DIR/vb-patch" --version
}

path_hint() {
  case ":$PATH:" in
    *":$BIN_DIR:"*) return ;;
  esac
  echo
  warn "$BIN_DIR is not in your PATH. Add this line to ~/.bashrc or ~/.zshrc:"
  printf '  export PATH="%s:$PATH"\n' "$BIN_DIR"
}

do_install() {
  banner
  run_step "Checking system" check_system
  run_step "Checking dependencies" ensure_deps
  run_step "Downloading vb-patch" fetch_source
  run_step "Installing launchers" write_launchers
  run_step "Verifying" verify
  if [ -t 1 ]; then printf '\n'; fi

  printf 'Platform: %s%s\n' "$PLATFORM" "${PM:+ ($PM)}"
  printf 'Install directory: %s\n' "$INSTALL_DIR"
  printf 'Command directory: %s\n' "$BIN_DIR"
  printf 'vb-patch installed (%s)\n' "$("$BIN_DIR/vb-patch" --version)"
  path_hint
  if ! command -v fastboot >/dev/null 2>&1; then
    echo
    warn "fastboot not found - only needed for vb-patch patch --flash."
    info "re-run with --with-fastboot to install it."
  fi
  echo
  printf 'Usage:\n'
  printf '  vb-patch vbmeta.img            # patch -> vbmeta_patched.img\n'
  printf '  vb-patch info vbmeta.img       # show header + flags\n'
  printf '  vb-patch patch -f vbmeta.img   # patch and flash with fastboot\n'
  printf '  vb-patch --help\n\n'
}

do_uninstall() {
  banner
  detect_platform
  printf 'Removing vb-patch...\n'
  rm -rf "$INSTALL_DIR"
  rm -f "$BIN_DIR/vb-patch" "$BIN_DIR/vbp"
  printf 'vb-patch removed.\n'
}

# ── main ──────────────────────────────────────────────────────────────────────
for arg in "$@"; do
  case "$arg" in
    --update)        ACTION="update" ;;
    --uninstall)     ACTION="uninstall" ;;
    --with-fastboot) WITH_FASTBOOT=1 ;;
    -h | --help)     usage; exit 0 ;;
    *)               fail "Unknown option: $arg (try --help)" ;;
  esac
done

ask_action
if [ "$ACTION" = "uninstall" ]; then do_uninstall; else do_install; fi

