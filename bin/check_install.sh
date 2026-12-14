#!/usr/bin/env bash
#
# Check (and optionally install) required and optional system programs,
# native Qt libraries, and Python virtual environment dependencies for
# GMA Mapper (`gma_mapper`) and GMA Die Roller (`py_dieroller`) on Linux
# and macOS.
#
# Compatible with Bash 3.2+ (stock macOS and Linux).

set -uo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(dirname -- "$SCRIPT_DIR")"
VENV_DIR="${REPO_ROOT}/.venv"
VENV_PY="${VENV_DIR}/bin/python"

# CLI option flags
DO_INSTALL=0
AUTO_YES=0
CHECK_SFTP=0
CHECK_DEV=0
NO_COLOR_FLAG=0

usage() {
    cat <<'EOF'
Usage: bin/check_install.sh [OPTIONS]

Check required programs, native Qt libraries, and Python .venv dependencies
for GMA Mapper and GMA Die Roller on Linux and macOS.

By default this script is read-only and makes no changes to your system.

Options:
  --install     Offer to install missing OS packages, create .venv, install
                Python packages, and set launcher execute permissions
  -y, --yes     Auto-confirm prompts when combined with --install
  --sftp        Also check (and with --install, install) SFTP support (paramiko)
  --dev         Also check (and with --install, install) dev tools (pytest,
                pyinstaller, pylint)
  --all         Equivalent to --sftp --dev
  --no-color    Disable ANSI color output
  -h, --help    Show this help message and exit

Examples:
  ./bin/check_install.sh
  ./bin/check_install.sh --all
  ./bin/check_install.sh --install
  ./bin/check_install.sh --install --all -y
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --install)
            DO_INSTALL=1
            ;;
        -y|--yes)
            AUTO_YES=1
            ;;
        --sftp)
            CHECK_SFTP=1
            ;;
        --dev)
            CHECK_DEV=1
            ;;
        --all)
            CHECK_SFTP=1
            CHECK_DEV=1
            ;;
        --no-color)
            NO_COLOR_FLAG=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Unknown option: %s\n\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

# Color setup (disabled automatically if stdout is not a TTY or NO_COLOR is set)
if [ "$NO_COLOR_FLAG" -eq 0 ] && [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_RED=$'\033[31m'
    C_CYAN=$'\033[36m'
else
    C_RESET=""
    C_BOLD=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
    C_CYAN=""
fi

# State counters reset on each check pass
REQ_MISSING=0
OPT_WARNINGS=0
NEED_VENV_CREATE=0
NEED_PIP_INSTALL=0
NEED_CHMOD_LAUNCHERS=0

OS_NAME=""
DISTRO_NAME=""
PKG_MGR=""
DISPLAY_BACKEND="headless"
PYTHON_BIN=""
PYTHON_VER=""
LDCONFIG_CACHE=""

REQ_OS_PKGS=()
OPT_OS_PKGS=()

print_header() {
    printf '\n%s%s%s\n' "$C_BOLD$C_CYAN" "$1" "$C_RESET"
}

log_ok() {
    printf '  %s[OK]%s   %s\n' "$C_GREEN" "$C_RESET" "$1"
}

log_warn() {
    OPT_WARNINGS=$((OPT_WARNINGS + 1))
    printf '  %s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$1"
}

log_miss() {
    REQ_MISSING=$((REQ_MISSING + 1))
    printf '  %s[MISS]%s %s\n' "$C_RED" "$C_RESET" "$1"
}

log_info() {
    printf '  %s[INFO]%s %s\n' "$C_CYAN" "$C_RESET" "$1"
}

confirm() {
    local prompt="$1"
    if [ "$AUTO_YES" -eq 1 ]; then
        printf '%s [y/N]: y (auto-confirmed)\n' "$prompt"
        return 0
    fi
    local reply=""
    printf '%s [y/N]: ' "$prompt"
    if ! read -r reply; then
        [ -t 0 ] || printf '\n'
        return 1
    fi
    [ -t 0 ] || printf '\n'
    case "$reply" in
        [yY]|[yY][eE][sS])
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# Add a package name to REQ_OS_PKGS or OPT_OS_PKGS without duplicates (Bash 3.2 safe).
add_req_pkg() {
    local pkg="$1"
    [ -z "$pkg" ] && return 0
    local existing=""
    if [ "${#REQ_OS_PKGS[@]}" -gt 0 ]; then
        for existing in "${REQ_OS_PKGS[@]}"; do
            [ "$existing" = "$pkg" ] && return 0
        done
    fi
    REQ_OS_PKGS+=("$pkg")
}

add_opt_pkg() {
    local pkg="$1"
    [ -z "$pkg" ] && return 0
    local existing=""
    if [ "${#REQ_OS_PKGS[@]}" -gt 0 ]; then
        for existing in "${REQ_OS_PKGS[@]}"; do
            [ "$existing" = "$pkg" ] && return 0
        done
    fi
    if [ "${#OPT_OS_PKGS[@]}" -gt 0 ]; then
        for existing in "${OPT_OS_PKGS[@]}"; do
            [ "$existing" = "$pkg" ] && return 0
        done
    fi
    OPT_OS_PKGS+=("$pkg")
}

# Map a logical dependency key to a package name for the detected package manager.
pkg_for_key() {
    local key="$1"
    case "${PKG_MGR}:${key}" in
        apt:python3)        printf 'python3' ;;
        apt:python3-venv)   printf 'python3-venv' ;;
        apt:git)            printf 'git' ;;
        apt:egl)            printf 'libegl1' ;;
        apt:gl)             printf 'libgl1' ;;
        apt:xkbcommon)      printf 'libxkbcommon0' ;;
        apt:wayland)        printf 'libwayland-client0' ;;
        apt:xcb-cursor)     printf 'libxcb-cursor0' ;;
        apt:xkbcommon-x11)  printf 'libxkbcommon-x11-0' ;;
        apt:xcb-icccm)      printf 'libxcb-icccm4' ;;
        apt:xcb-keysyms)    printf 'libxcb-keysyms1' ;;
        apt:xcb-xkb)        printf 'libxcb-xkb1' ;;

        dnf:python3)        printf 'python3' ;;
        dnf:python3-venv)   printf 'python3' ;;
        dnf:git)            printf 'git' ;;
        dnf:egl)            printf 'mesa-libEGL' ;;
        dnf:gl)             printf 'mesa-libGL' ;;
        dnf:xkbcommon)      printf 'libxkbcommon' ;;
        dnf:wayland)        printf 'wayland-libs-client' ;;
        dnf:xcb-cursor)     printf 'xcb-util-cursor' ;;
        dnf:xkbcommon-x11)  printf 'libxkbcommon-x11' ;;
        dnf:xcb-icccm)      printf 'xcb-util-wm' ;;
        dnf:xcb-keysyms)    printf 'xcb-util-keysyms' ;;
        dnf:xcb-xkb)        printf 'libxcb' ;;

        pacman:python3)       printf 'python' ;;
        pacman:python3-venv)  printf 'python' ;;
        pacman:git)           printf 'git' ;;
        pacman:egl)           printf 'libglvnd' ;;
        pacman:gl)            printf 'libglvnd' ;;
        pacman:xkbcommon)     printf 'libxkbcommon' ;;
        pacman:wayland)       printf 'wayland' ;;
        pacman:xcb-cursor)    printf 'xcb-util-cursor' ;;
        pacman:xkbcommon-x11) printf 'libxkbcommon-x11' ;;
        pacman:xcb-icccm)     printf 'xcb-util-wm' ;;
        pacman:xcb-keysyms)   printf 'xcb-util-keysyms' ;;
        pacman:xcb-xkb)       printf 'libxcb' ;;

        zypper:python3)       printf 'python3' ;;
        zypper:python3-venv)  printf 'python3' ;;
        zypper:git)           printf 'git' ;;
        zypper:egl)           printf 'libEGL1' ;;
        zypper:gl)            printf 'libGL1' ;;
        zypper:xkbcommon)     printf 'libxkbcommon0' ;;
        zypper:wayland)       printf 'libwayland-client0' ;;
        zypper:xcb-cursor)    printf 'libxcb-cursor0' ;;
        zypper:xkbcommon-x11) printf 'libxkbcommon-x11-0' ;;
        zypper:xcb-icccm)     printf 'libxcb-icccm4' ;;
        zypper:xcb-keysyms)   printf 'libxcb-keysyms1' ;;
        zypper:xcb-xkb)       printf 'libxcb-xkb1' ;;

        brew:python3)       printf 'python' ;;
        brew:python3-venv)  printf 'python' ;;
        brew:git)           printf 'git' ;;
        *)                  printf '' ;;
    esac
}

detect_platform() {
    OS_NAME="$(uname -s 2>/dev/null || printf 'Unknown')"
    PKG_MGR=""
    DISTRO_NAME="$OS_NAME"

    if [ "$OS_NAME" = "Linux" ]; then
        if [ -r /etc/os-release ]; then
            # Read PRETTY_NAME without sourcing arbitrary shell code
            local line=""
            while IFS= read -r line; do
                case "$line" in
                    PRETTY_NAME=*)
                        DISTRO_NAME="${line#PRETTY_NAME=}"
                        DISTRO_NAME="${DISTRO_NAME#\"}"
                        DISTRO_NAME="${DISTRO_NAME%\"}"
                        break
                        ;;
                esac
            done < /etc/os-release
        fi

        if command -v apt-get >/dev/null 2>&1; then
            PKG_MGR="apt"
        elif command -v dnf >/dev/null 2>&1; then
            PKG_MGR="dnf"
        elif command -v pacman >/dev/null 2>&1; then
            PKG_MGR="pacman"
        elif command -v zypper >/dev/null 2>&1; then
            PKG_MGR="zypper"
        fi

        if [ -n "${WAYLAND_DISPLAY:-}" ] || [ "${XDG_SESSION_TYPE:-}" = "wayland" ]; then
            DISPLAY_BACKEND="wayland"
        elif [ -n "${DISPLAY:-}" ] || [ "${XDG_SESSION_TYPE:-}" = "x11" ]; then
            DISPLAY_BACKEND="x11"
        else
            DISPLAY_BACKEND="headless"
        fi

        if command -v ldconfig >/dev/null 2>&1; then
            LDCONFIG_CACHE="$(ldconfig -p 2>/dev/null || true)"
        elif [ -x /sbin/ldconfig ]; then
            LDCONFIG_CACHE="$(/sbin/ldconfig -p 2>/dev/null || true)"
        else
            LDCONFIG_CACHE=""
        fi
    elif [ "$OS_NAME" = "Darwin" ]; then
        local mac_ver=""
        mac_ver="$(sw_vers -productVersion 2>/dev/null || true)"
        DISTRO_NAME="macOS ${mac_ver}"
        DISPLAY_BACKEND="cocoa"
        if command -v brew >/dev/null 2>&1; then
            PKG_MGR="brew"
        fi
    fi
}

python_version_if_ok() {
    local candidate="$1"
    "$candidate" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3]); sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null
}

find_python3() {
    PYTHON_BIN=""
    PYTHON_VER=""
    local cand=""
    local resolved=""
    local ver=""

    for cand in python3 python3.14 python3.13 python3.12 python3.11 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
        if [ "${cand#/}" != "$cand" ]; then
            [ -x "$cand" ] || continue
            resolved="$cand"
        else
            resolved="$(command -v "$cand" 2>/dev/null || true)"
            [ -n "$resolved" ] || continue
        fi
        if ver="$(python_version_if_ok "$resolved")"; then
            PYTHON_BIN="$resolved"
            PYTHON_VER="$ver"
            return 0
        fi
    done

    # Record whatever python3 exists (even if < 3.11) for diagnostic output
    resolved="$(command -v python3 2>/dev/null || true)"
    if [ -n "$resolved" ]; then
        PYTHON_BIN="$resolved"
        PYTHON_VER="$("$resolved" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null || printf 'unknown')"
    fi
    return 1
}

has_linux_lib() {
    local soname="$1"
    if [ -n "$LDCONFIG_CACHE" ]; then
        if printf '%s\n' "$LDCONFIG_CACHE" | grep -Fq "${soname} "; then
            return 0
        fi
    fi
    local dir=""
    for dir in /lib /lib64 /usr/lib /usr/lib64 /usr/lib/x86_64-linux-gnu /usr/lib/aarch64-linux-gnu; do
        if [ -e "${dir}/${soname}" ]; then
            return 0
        fi
    done
    return 1
}

check_linux_lib() {
    local soname="$1"
    local pkg_key="$2"
    local required="$3"
    local desc="$4"
    local pkg=""
    pkg="$(pkg_for_key "$pkg_key")"

    if has_linux_lib "$soname"; then
        log_ok "${soname} (${desc})"
    else
        if [ "$required" = "yes" ]; then
            log_miss "${soname} missing (${desc})${pkg:+ — install: ${pkg}}"
            add_req_pkg "$pkg"
        else
            log_warn "${soname} missing (${desc}; optional fallback)${pkg:+ — install: ${pkg}}"
            add_opt_pkg "$pkg"
        fi
    fi
}

format_pkg_install_cmd() {
    local pkgs=("$@")
    case "$PKG_MGR" in
        apt)    printf 'sudo apt-get update && sudo apt-get install -y %s' "${pkgs[*]}" ;;
        dnf)    printf 'sudo dnf install -y %s' "${pkgs[*]}" ;;
        pacman) printf 'sudo pacman -S --needed %s' "${pkgs[*]}" ;;
        zypper) printf 'sudo zypper install -y %s' "${pkgs[*]}" ;;
        brew)   printf 'brew install %s' "${pkgs[*]}" ;;
        *)      printf '# Install using your OS package manager: %s' "${pkgs[*]}" ;;
    esac
}

run_pkg_install() {
    local pkgs=("$@")
    case "$PKG_MGR" in
        apt)
            sudo apt-get update && sudo apt-get install -y "${pkgs[@]}"
            ;;
        dnf)
            sudo dnf install -y "${pkgs[@]}"
            ;;
        pacman)
            sudo pacman -S --needed "${pkgs[@]}"
            ;;
        zypper)
            sudo zypper install -y "${pkgs[@]}"
            ;;
        brew)
            brew install "${pkgs[@]}"
            ;;
        *)
            printf '  No supported package manager detected; please install manually: %s\n' "${pkgs[*]}" >&2
            return 1
            ;;
    esac
}

run_checks() {
    REQ_MISSING=0
    OPT_WARNINGS=0
    NEED_VENV_CREATE=0
    NEED_PIP_INSTALL=0
    NEED_CHMOD_LAUNCHERS=0
    REQ_OS_PKGS=()
    OPT_OS_PKGS=()

    detect_platform

    print_header "1. Platform & Display Environment"
    log_info "Repository: ${REPO_ROOT}"
    log_info "OS: ${DISTRO_NAME} ($(uname -m 2>/dev/null || printf 'unknown'))"
    if [ -n "$PKG_MGR" ]; then
        log_info "Package manager: ${PKG_MGR}"
    else
        log_warn "No recognized system package manager (apt/dnf/pacman/zypper/brew) found"
    fi
    if [ "$OS_NAME" = "Linux" ]; then
        log_info "Display session: ${DISPLAY_BACKEND} (WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-unset}, DISPLAY=${DISPLAY:-unset})"
    elif [ "$OS_NAME" = "Darwin" ]; then
        log_info "Display session: Cocoa (macOS)"
        if xcode-select -p >/dev/null 2>&1; then
            log_ok "Xcode Command Line Tools installed"
        else
            log_warn "Xcode Command Line Tools not found (run: xcode-select --install)"
        fi
    else
        log_warn "Unsupported OS '${OS_NAME}' — this script is intended for Linux and macOS"
    fi

    print_header "2. Core Programs & Python Tooling"
    if find_python3; then
        log_ok "Python ${PYTHON_VER} (${PYTHON_BIN}) >= 3.11"
        if "$PYTHON_BIN" -c 'import venv, ensurepip' >/dev/null 2>&1; then
            log_ok "Python venv + ensurepip available"
        else
            local venv_pkg=""
            venv_pkg="$(pkg_for_key "python3-venv")"
            log_miss "Python venv/ensurepip missing${venv_pkg:+ — install: ${venv_pkg}}"
            add_req_pkg "$venv_pkg"
        fi
    else
        local py_pkg=""
        py_pkg="$(pkg_for_key "python3")"
        if [ -n "$PYTHON_BIN" ]; then
            log_miss "Python ${PYTHON_VER} (${PYTHON_BIN}) is older than required 3.11+${py_pkg:+ — install: ${py_pkg}}"
        else
            log_miss "python3 (>= 3.11) not found${py_pkg:+ — install: ${py_pkg}}"
        fi
        add_req_pkg "$py_pkg"
        add_req_pkg "$(pkg_for_key "python3-venv")"
    fi

    if command -v git >/dev/null 2>&1; then
        log_ok "git ($(git --version 2>/dev/null | head -n 1))"
    else
        local git_pkg=""
        git_pkg="$(pkg_for_key "git")"
        log_warn "git not found (recommended for repo updates)${git_pkg:+ — install: ${git_pkg}}"
        add_opt_pkg "$git_pkg"
    fi

    local upload_missing=()
    local tool=""
    for tool in ssh scp nc; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            upload_missing+=("$tool")
        fi
    done
    if [ "${#upload_missing[@]}" -eq 0 ]; then
        log_ok "Optional GM upload CLI tools present (ssh, scp, nc)"
    else
        log_info "Optional GM upload CLI tools not found: ${upload_missing[*]} (only needed if uploading maps without paramiko)"
    fi

    if [ "$OS_NAME" = "Linux" ]; then
        print_header "3. Linux Native Qt 6 Libraries"
        check_linux_lib "libEGL.so.1" "egl" "yes" "Qt OpenGL/EGL"
        check_linux_lib "libGL.so.1" "gl" "yes" "OpenGL runtime"
        check_linux_lib "libxkbcommon.so.0" "xkbcommon" "yes" "Qt keyboard handling"

        if [ "$DISPLAY_BACKEND" = "wayland" ]; then
            check_linux_lib "libwayland-client.so.0" "wayland" "yes" "Wayland client"
        else
            check_linux_lib "libwayland-client.so.0" "wayland" "no" "Wayland client"
        fi

        local xcb_required="no"
        if [ "$DISPLAY_BACKEND" = "x11" ] || [ -n "${DISPLAY:-}" ]; then
            xcb_required="yes"
        fi
        check_linux_lib "libxcb-cursor.so.0" "xcb-cursor" "$xcb_required" "Qt XCB cursor plugin"
        check_linux_lib "libxkbcommon-x11.so.0" "xkbcommon-x11" "$xcb_required" "Qt XCB keyboard"
        check_linux_lib "libxcb-icccm.so.4" "xcb-icccm" "$xcb_required" "Qt XCB ICCCM"
        check_linux_lib "libxcb-keysyms.so.1" "xcb-keysyms" "$xcb_required" "Qt XCB keysyms"
        check_linux_lib "libxcb-xkb.so.1" "xcb-xkb" "$xcb_required" "Qt XCB XKB"
    fi

    print_header "4. Virtual Environment & Python Packages (.venv)"
    if [ -x "$VENV_PY" ]; then
        local venv_ver=""
        if venv_ver="$(python_version_if_ok "$VENV_PY")"; then
            log_ok ".venv present (Python ${venv_ver})"
        else
            log_miss ".venv Python is older than 3.11 (${VENV_PY})"
            NEED_VENV_CREATE=1
        fi
    else
        log_miss ".venv not found at ${VENV_DIR}"
        NEED_VENV_CREATE=1
        NEED_PIP_INSTALL=1
    fi

    if [ -x "$VENV_PY" ] && [ "$NEED_VENV_CREATE" -eq 0 ]; then
        local pkg_report=""
        pkg_report="$("$VENV_PY" - "$CHECK_SFTP" "$CHECK_DEV" <<'PYEOF'
import importlib
import importlib.metadata as md
import re
import sys

check_sftp = sys.argv[1] == "1"
check_dev = sys.argv[2] == "1"

def parse_ver(v):
    nums = [int(x) for x in re.findall(r"\d+", v)[:3]]
    while len(nums) < 3:
        nums.append(0)
    return tuple(nums)

def check_dist(dist, min_ver, required=True):
    try:
        ver = md.version(dist)
    except md.PackageNotFoundError:
        tag = "MISS" if required else "WARN"
        print(f"{tag}|{dist} not installed (requires >= {min_ver})")
        return False
    if parse_ver(ver) < parse_ver(min_ver):
        tag = "MISS" if required else "WARN"
        print(f"{tag}|{dist} {ver} is older than required >= {min_ver}")
        return False
    print(f"OK|{dist} {ver} (>= {min_ver})")
    return True

def check_import(mod, label=None, required=True):
    name = label or mod
    try:
        importlib.import_module(mod)
        print(f"OK|import {name}")
        return True
    except Exception as exc:
        tag = "MISS" if required else "WARN"
        print(f"{tag}|failed to import {name}: {exc}")
        return False

check_dist("PySide6", "6.6.0", True)
check_import("PySide6.QtWidgets", "PySide6.QtWidgets", True)
check_import("PySide6.QtNetwork", "PySide6.QtNetwork", True)
check_import("PySide6.QtMultimedia", "PySide6.QtMultimedia", True)
check_dist("httpx", "0.27.0", True)
check_dist("cryptography", "42.0.0", True)
check_import("gma_mapper", "gma_mapper", True)
check_import("py_dieroller", "py_dieroller", True)

if check_sftp:
    check_dist("paramiko", "3.4.0", True)
else:
    try:
        print(f"OK|paramiko {md.version('paramiko')} (optional SFTP)")
    except md.PackageNotFoundError:
        print("INFO|paramiko not installed (optional; pass --sftp to require/install)")

if check_dev:
    check_dist("pytest", "8.0.0", True)
    check_dist("pyinstaller", "6.0.0", True)
    check_dist("pylint", "3.0.0", True)
PYEOF
)"
        local status=""
        local msg=""
        while IFS='|' read -r status msg; do
            [ -z "$status" ] && continue
            case "$status" in
                OK)
                    log_ok "$msg"
                    ;;
                WARN)
                    log_warn "$msg"
                    ;;
                INFO)
                    log_info "$msg"
                    ;;
                MISS)
                    log_miss "$msg"
                    NEED_PIP_INSTALL=1
                    ;;
            esac
        done <<EOF
$pkg_report
EOF

        # Verify console entry points in .venv/bin
        local ep=""
        for ep in gma-mapper py-dieroller py-roll; do
            if [ -x "${VENV_DIR}/bin/${ep}" ]; then
                log_ok "Entry point .venv/bin/${ep}"
            else
                log_miss "Entry point .venv/bin/${ep} missing (re-run pip install -e .)"
                NEED_PIP_INSTALL=1
            fi
        done

        # Verify PySide6 platform plugin shared libraries via ldd on Linux
        if [ "$OS_NAME" = "Linux" ] && command -v ldd >/dev/null 2>&1; then
            local qt_plat_dir=""
            qt_plat_dir="$("$VENV_PY" -c 'import os, PySide6; print(os.path.join(os.path.dirname(PySide6.__file__), "Qt", "plugins", "platforms"))' 2>/dev/null || true)"
            if [ -n "$qt_plat_dir" ] && [ -d "$qt_plat_dir" ]; then
                local plugin_so=""
                local missing_ldd=""
                for plugin_so in libqwayland.so libqxcb.so; do
                    [ -f "${qt_plat_dir}/${plugin_so}" ] || continue
                    missing_ldd="$(ldd "${qt_plat_dir}/${plugin_so}" 2>/dev/null | awk '/not found/ {print $1}' | sort -u | tr '\n' ' ' | sed 's/ $//')"
                    if [ -z "$missing_ldd" ]; then
                        log_ok "Qt plugin ${plugin_so}: all shared libraries resolved"
                    elif [ "$plugin_so" = "libqwayland.so" ] && [ "$DISPLAY_BACKEND" = "wayland" ]; then
                        log_miss "Qt plugin ${plugin_so} missing libs: ${missing_ldd}"
                    elif [ "$plugin_so" = "libqxcb.so" ] && [ "$DISPLAY_BACKEND" = "x11" ]; then
                        log_miss "Qt plugin ${plugin_so} missing libs: ${missing_ldd}"
                    else
                        log_warn "Qt plugin ${plugin_so} (inactive backend) missing libs: ${missing_ldd}"
                    fi
                done
            fi
        fi

        # Headless Qt smoke test
        if [ "$NEED_PIP_INSTALL" -eq 0 ]; then
            if QT_QPA_PLATFORM=offscreen "$VENV_PY" -c 'from PySide6.QtWidgets import QApplication; app = QApplication([]); app.quit()' >/dev/null 2>&1; then
                log_ok "Headless Qt smoke test (QT_QPA_PLATFORM=offscreen)"
            else
                log_miss "Headless Qt smoke test failed (PySide6 could not initialize QApplication)"
            fi
        fi
    fi

    print_header "5. Repository Launcher Permissions"
    local launcher=""
    for launcher in py_mapper py_mapper.py py_dieroller.py; do
        if [ ! -f "${REPO_ROOT}/bin/${launcher}" ]; then
            continue
        fi
        if [ -x "${REPO_ROOT}/bin/${launcher}" ]; then
            log_ok "bin/${launcher} is executable"
        else
            log_warn "bin/${launcher} is not executable (run: chmod +x bin/${launcher})"
            NEED_CHMOD_LAUNCHERS=1
        fi
    done
}

build_pip_target() {
    local extras=""
    if [ "$CHECK_DEV" -eq 1 ] && [ "$CHECK_SFTP" -eq 1 ]; then
        extras="[dev,sftp]"
    elif [ "$CHECK_DEV" -eq 1 ]; then
        extras="[dev]"
    elif [ "$CHECK_SFTP" -eq 1 ]; then
        extras="[sftp]"
    fi
    printf '%s%s' "$REPO_ROOT" "$extras"
}

perform_install() {
    print_header "Guided Installation"
    local did_anything=0

    if [ "${#REQ_OS_PKGS[@]}" -gt 0 ]; then
        local req_cmd=""
        req_cmd="$(format_pkg_install_cmd "${REQ_OS_PKGS[@]}")"
        printf '\nRequired OS packages to install:\n  %s\n' "$req_cmd"
        if confirm "Run this OS package install command now?"; then
            run_pkg_install "${REQ_OS_PKGS[@]}" || return 1
            did_anything=1
            # Re-detect Python after OS install
            find_python3 || true
        fi
    fi

    if [ "${#OPT_OS_PKGS[@]}" -gt 0 ]; then
        local opt_cmd=""
        opt_cmd="$(format_pkg_install_cmd "${OPT_OS_PKGS[@]}")"
        printf '\nOptional OS packages (e.g., X11/XWayland fallback or git):\n  %s\n' "$opt_cmd"
        if confirm "Install these optional OS packages too?"; then
            run_pkg_install "${OPT_OS_PKGS[@]}" || true
            did_anything=1
        fi
    fi

    if [ "$NEED_VENV_CREATE" -eq 1 ]; then
        if ! find_python3; then
            printf '\n%sCannot create .venv: Python 3.11+ is still not available.%s\n' "$C_RED" "$C_RESET" >&2
            return 1
        fi
        printf '\nCreate virtual environment:\n  %s -m venv %s\n' "$PYTHON_BIN" "$VENV_DIR"
        if confirm "Create .venv now?"; then
            "$PYTHON_BIN" -m venv "$VENV_DIR" || return 1
            did_anything=1
            NEED_PIP_INSTALL=1
        fi
    fi

    if [ "$NEED_PIP_INSTALL" -eq 1 ] && [ -x "$VENV_PY" ]; then
        local pip_target=""
        pip_target="$(build_pip_target)"
        local extra_pkgs=""
        if [ "$CHECK_DEV" -eq 1 ]; then
            extra_pkgs=" pylint"
        fi
        printf '\nInstall Python dependencies into .venv:\n  %s -m pip install --upgrade pip setuptools wheel\n  %s -m pip install -e "%s"%s\n' \
            "$VENV_PY" "$VENV_PY" "$pip_target" "$extra_pkgs"
        if confirm "Install Python packages into .venv now?"; then
            "$VENV_PY" -m pip install --upgrade pip setuptools wheel || return 1
            if [ "$CHECK_DEV" -eq 1 ]; then
                "$VENV_PY" -m pip install -e "$pip_target" pylint || return 1
            else
                "$VENV_PY" -m pip install -e "$pip_target" || return 1
            fi
            did_anything=1
        fi
    fi

    if [ "$NEED_CHMOD_LAUNCHERS" -eq 1 ]; then
        printf '\nMake launcher scripts executable:\n  chmod +x %s/bin/py_mapper %s/bin/py_mapper.py %s/bin/py_dieroller.py\n' \
            "$REPO_ROOT" "$REPO_ROOT" "$REPO_ROOT"
        if confirm "Apply execute permissions now?"; then
            chmod +x "${REPO_ROOT}/bin/py_mapper" "${REPO_ROOT}/bin/py_mapper.py" "${REPO_ROOT}/bin/py_dieroller.py"
            did_anything=1
        fi
    fi

    if [ "$did_anything" -eq 1 ]; then
        print_header "Re-verifying Environment After Installation"
        run_checks
    else
        log_info "No installation steps were executed."
    fi
}

print_summary() {
    print_header "Summary"
    if [ "$REQ_MISSING" -eq 0 ]; then
        printf '  %sAll required dependencies are satisfied%s' "$C_GREEN$C_BOLD" "$C_RESET"
        if [ "$OPT_WARNINGS" -gt 0 ]; then
            printf ' (%d optional warning(s)).\n' "$OPT_WARNINGS"
        else
            printf '.\n'
        fi
        printf '\n  Launch commands:\n'
        printf '    %s/bin/py_mapper\n' "$REPO_ROOT"
        printf '    %s/bin/py_dieroller.py\n' "$REPO_ROOT"
        printf '    %s/bin/py-roll --help\n' "$VENV_DIR"
    else
        printf '  %s%d required item(s) missing%s' "$C_RED$C_BOLD" "$REQ_MISSING" "$C_RESET"
        if [ "$OPT_WARNINGS" -gt 0 ]; then
            printf ', %d optional warning(s).\n' "$OPT_WARNINGS"
        else
            printf '.\n'
        fi

        if [ "$DO_INSTALL" -eq 0 ]; then
            printf '\n  Suggested remediation:\n'
            if [ "${#REQ_OS_PKGS[@]}" -gt 0 ]; then
                printf '    %s\n' "$(format_pkg_install_cmd "${REQ_OS_PKGS[@]}")"
            fi
            if [ "$NEED_VENV_CREATE" -eq 1 ]; then
                printf '    python3 -m venv %s\n' "$VENV_DIR"
            fi
            if [ "$NEED_PIP_INSTALL" -eq 1 ]; then
                local pip_target=""
                pip_target="$(build_pip_target)"
                if [ "$CHECK_DEV" -eq 1 ]; then
                    printf '    %s -m pip install -e "%s" pylint\n' "$VENV_PY" "$pip_target"
                else
                    printf '    %s -m pip install -e "%s"\n' "$VENV_PY" "$pip_target"
                fi
            fi
            printf '\n  Or run guided installation:\n'
            printf '    %s/bin/check_install.sh --install%s%s\n' \
                "$REPO_ROOT" \
                "$([ "$CHECK_SFTP" -eq 1 ] && printf ' --sftp' || true)" \
                "$([ "$CHECK_DEV" -eq 1 ] && printf ' --dev' || true)"
        fi
    fi

    if [ "$REQ_MISSING" -eq 0 ] && [ "${#OPT_OS_PKGS[@]}" -gt 0 ] && [ "$DO_INSTALL" -eq 0 ]; then
        printf '\n  Optional OS packages (e.g. X11/XWayland fallback):\n'
        printf '    %s\n' "$(format_pkg_install_cmd "${OPT_OS_PKGS[@]}")"
    fi
}

# Main execution
run_checks

if [ "$DO_INSTALL" -eq 1 ] && {
    [ "$REQ_MISSING" -gt 0 ] ||
    [ "${#OPT_OS_PKGS[@]}" -gt 0 ] ||
    [ "$NEED_CHMOD_LAUNCHERS" -eq 1 ]
}; then
    perform_install
fi

print_summary

if [ "$REQ_MISSING" -eq 0 ]; then
    exit 0
fi
exit 1
