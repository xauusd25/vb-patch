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
#    --uninstall       remove vb-patch
#    -h, --help        show this help
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail

REPO="xauusd25/vb-patch"
BRANCH="${VB_PATCH_BRANCH:-main}"
TARBALL_URL="https://github.com/${REPO}/archive/refs/heads/${BRANCH}.tar.gz"

ACTION="install"
WITH_FASTBOOT=0

# ── colors ────────────────────────────────────────────────────────────────────
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[0;33m'
  CYAN=$'\033[0;36m'; BOLD=$'\033[1m'; DIM=$'\033[2m'; RST=$'\033[0m'
else
  RED=""; GREEN=""; YELLOW=""; CYAN=""; BOLD=""; DIM=""; RST=""
fi

COLS="$(tput cols 2>/dev/null || echo 80)"
case "$COLS" in ''|*[!0-9]*) COLS=80 ;; esac

LOG="$(mktemp)"
cleanup() {
  [ -t 1 ] && printf '\033[?25h'
  rm -f "$LOG"
}
trap cleanup EXIT
[ -t 1 ] && printf '\033[?25l'

# ── ui helpers ────────────────────────────────────────────────────────────────
center() { # center "plain text" ["colored text"]
  local plain="$1" colored="${2:-$1}" pad
  pad=$(( (COLS - ${#plain}) / 2 ))
  if [ "$pad" -lt 0 ]; then pad=0; fi
  printf '%*s%s\n' "$pad" "" "$colored"
}

banner() {
  echo
  if [ "$COLS" -ge 66 ]; then
    local line
    while IFS= read -r line; do
      center "$line" "${CYAN}${BOLD}${line}${RST}"
    done <<'LOGO'
██╗   ██╗██████╗       ██████╗  █████╗ ████████╗ ██████╗██╗  ██╗
██║   ██║██╔══██╗      ██╔══██╗██╔══██╗╚══██╔══╝██╔════╝██║  ██║
██║   ██║██████╔╝█████╗██████╔╝███████║   ██║   ██║     ███████║
╚██╗ ██╔╝██╔══██╗╚════╝██╔═══╝ ██╔══██║   ██║   ██║     ██╔══██║
 ╚████╔╝ ██████╔╝      ██║     ██║  ██║   ██║   ╚██████╗██║  ██║
  ╚═══╝  ╚═════╝       ╚═╝     ╚═╝  ╚═╝   ╚═╝    ╚═════╝╚═╝  ╚═╝
LOGO
  else
    center "══ VB-PATCH ══" "${CYAN}${BOLD}══ VB-PATCH ══${RST}"
  fi
  echo
  center "vbmeta patcher · disable verity & verification" "${DIM}vbmeta patcher · disable verity & verification${RST}"
  center "github.com/${REPO}" "${DIM}github.com/${REPO}${RST}"
  echo
}

TOTAL=5
STEP=0
step() {
  STEP=$((STEP + 1))
  local width=20 filled=$((STEP * 20 / TOTAL)) bar="" i
  for ((i = 0; i < width; i++)); do
    if [ "$i" -lt "$filled" ]; then bar+="█"; else bar+="░"; fi
  done
  printf '\n%s[%s]%s %d/%d  %s%s%s\n' "$CYAN" "$bar" "$RST" "$STEP" "$TOTAL" "$BOLD" "$1" "$RST"
}

info() { printf '  %s•%s %s\n' "$CYAN" "$RST" "$1"; }
warn() { printf '  %s!%s %s\n' "$YELLOW" "$RST" "$1"; }
fail() { printf '\n  %s✘%s %s\n\n' "$RED" "$RST" "$1" >&2; exit 1; }

SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
run_step() { # run_step "message" command args...
  local msg="$1" pid i=0 rc=0
  shift
  "$@" >>"$LOG" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    printf '\r  %s%s%s %s' "$CYAN" "${SPIN[i % 10]}" "$RST" "$msg"
    i=$((i + 1))
    sleep 0.08
  done
  wait "$pid" || rc=$?
  if [ "$rc" -eq 0 ]; then
    printf '\r\033[K  %s✔%s %s\n' "$GREEN" "$RST" "$msg"
  else
    printf '\r\033[K  %s✘%s %s\n' "$RED" "$RST" "$msg"
    echo "${DIM}── last log lines ──${RST}" >&2
    tail -n 15 "$LOG" >&2 || true
    exit 1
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
  info "platform      : ${BOLD}${PLATFORM}${RST}${PM:+ (${PM})}"
  info "install dir   : ${INSTALL_DIR}"
  info "launcher dir  : ${BIN_DIR}"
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
    printf '  %s✔%s python3, curl, tar%s present\n' "$GREEN" "$RST" \
      "$([ "$WITH_FASTBOOT" -eq 1 ] && echo ', fastboot')"
    return
  fi

  [ -n "$PM" ] || fail "No supported package manager found. Install manually: ${missing[*]:-fastboot}"

  if [ -n "$SUDO" ]; then
    info "sudo is needed to install packages"
    sudo -v || fail "sudo authentication failed"
  elif [ "$PLATFORM" = "linux" ] && [ "$(id -u)" -ne 0 ]; then
    fail "Need root or sudo to install: ${missing[*]:-fastboot}"
  fi

  if [ "${#missing[@]}" -gt 0 ]; then
    run_step "Installing ${missing[*]}" pm_install "${missing[@]}"
  fi
  if [ "${NEED_FASTBOOT:-0}" -eq 1 ]; then
    run_step "Installing fastboot" install_fastboot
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
  warn "${BIN_DIR} is not in your PATH. Add it with:"
  printf '      %sexport PATH="%s:$PATH"%s\n' "$BOLD" "$BIN_DIR" "$RST"
  printf '    (put that line in ~/.bashrc or ~/.zshrc to make it permanent)\n'
}

do_install() {
  banner
  step "Checking system";       check_system
  step "Checking dependencies"; ensure_deps
  step "Downloading vb-patch";  run_step "Fetching source (${BRANCH})" fetch_source
  step "Installing launchers";  run_step "Creating vb-patch and vbp commands" write_launchers
  step "Verifying";             run_step "Running vb-patch --version" verify

  echo
  printf '  %s✔ vb-patch installed%s  (%s)\n' "$GREEN$BOLD" "$RST" "$("$BIN_DIR/vb-patch" --version)"
  path_hint
  if ! command -v fastboot >/dev/null 2>&1; then
    echo
    warn "fastboot not found - only needed for ${BOLD}vb-patch patch --flash${RST}."
    info "install it by re-running with ${BOLD}--with-fastboot${RST}"
  fi
  echo
  printf '  %sUsage%s\n' "$BOLD" "$RST"
  printf '    vb-patch vbmeta.img            %s# patch -> vbmeta_patched.img%s\n' "$DIM" "$RST"
  printf '    vb-patch info vbmeta.img       %s# show header + flags%s\n' "$DIM" "$RST"
  printf '    vb-patch patch -f vbmeta.img   %s# patch and flash with fastboot%s\n' "$DIM" "$RST"
  printf '    vb-patch --help\n\n'
}

do_uninstall() {
  banner
  detect_platform
  rm -rf "$INSTALL_DIR"
  rm -f "$BIN_DIR/vb-patch" "$BIN_DIR/vbp"
  printf '  %s✔ vb-patch removed%s\n\n' "$GREEN$BOLD" "$RST"
}

# ── main ──────────────────────────────────────────────────────────────────────
for arg in "$@"; do
  case "$arg" in
    --uninstall)     ACTION="uninstall" ;;
    --with-fastboot) WITH_FASTBOOT=1 ;;
    -h | --help)     usage; exit 0 ;;
    *)               fail "Unknown option: $arg (try --help)" ;;
  esac
done

if [ "$ACTION" = "uninstall" ]; then do_uninstall; else do_install; fi
