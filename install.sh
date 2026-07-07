#!/usr/bin/env bash
#
# netwatch-agent installer
# ------------------------
# Cross-distro installer for the NetWatch agent (a whitelabeled Zabbix agent).
# Detects the OS distro/version, downloads the matching binary, installs it,
# configures /etc/netwatch/netwatch_agent.conf, then enables and starts the
# service. Anything that goes wrong is recorded in
# /var/log/netwatch_install/errors.log.
#
# Usage:
#   sudo ./install.sh [--server <host>] [--hostname <name>] [--proxy <host>]
#
# Options:
#   --server    <host>   NetWatch server the agent reports to (default below)
#   --proxy     <host>   NetWatch proxy to route through instead of the server
#   --hostname  <name>   Identity for this host (default: system hostname)
#   -h | --help          Show this help and exit
#
set -o pipefail

# ---------------------------------------------------------------------------
# Defaults — edit these to match your NetWatch deployment
# ---------------------------------------------------------------------------
DEFAULT_SERVER="netwatch.example.com"      # <-- default server, override with --server
DEFAULT_PROXY=""                           # <-- default proxy (empty = talk to server directly)

CONF_FILE="/etc/netwatch/netwatch_agent.conf"
SERVICE_NAME="netwatch-agent"
LOG_DIR="/var/log/netwatch_install"
LOG_FILE="${LOG_DIR}/errors.log"

# ---------------------------------------------------------------------------
# Presentation helpers
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
    BOLD="$(printf '\033[1m')"; DIM="$(printf '\033[2m')"; RESET="$(printf '\033[0m')"
    RED="$(printf '\033[31m')"; GREEN="$(printf '\033[32m')"
    YELLOW="$(printf '\033[33m')"; BLUE="$(printf '\033[34m')"; CYAN="$(printf '\033[36m')"
else
    BOLD=""; DIM=""; RESET=""; RED=""; GREEN=""; YELLOW=""; BLUE=""; CYAN=""
fi

banner() {
    printf '%s\n' "${CYAN}${BOLD}"
    cat <<'ART'
    ________
   /  ____  \       _   _      _                 _       _          _    ___
  /  /    \  \     | \ | | ___| |___      ____ _| |_ ___| |__      / \  |_ _|
 |  |      |  |    |  \| |/ _ \ __\ \ /\ / / _` | __/ __| '_ \    / _ \  | |
  \  \____/  /     | |\  |  __/ |_ \ V  V / (_| | || (__| | | |_ / ___ \ | |
   \________/      |_| \_|\___|\__| \_/\_/ \__,_|\__\___|_| |_(_)_/   \_\___|
ART
    printf '%s' "${RESET}"
    printf '  %sAgent Installer%s\n\n' "${DIM}" "${RESET}"
}

step()  { printf '%s\n%s▶ %s%s\n' "" "${BLUE}${BOLD}" "$*" "${RESET}"; }
info()  { printf '   %s•%s %s\n' "${CYAN}" "${RESET}" "$*"; }
ok()    { printf '   %s✔%s %s\n' "${GREEN}" "${RESET}" "$*"; }
warn()  { printf '   %s!%s %s\n' "${YELLOW}" "${RESET}" "$*"; }

# ---------------------------------------------------------------------------
# Error handling — log to errors.log and abort
# ---------------------------------------------------------------------------
log_error() {
    # Ensure the log dir exists before writing (best effort).
    mkdir -p "${LOG_DIR}" 2>/dev/null
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "${LOG_FILE}" 2>/dev/null
}

die() {
    printf '   %s✖%s %s%s%s\n' "${RED}" "${RESET}" "${RED}" "$*" "${RESET}" >&2
    log_error "$*"
    printf '\n%s✗ Installation failed.%s See %s for details.\n' \
        "${RED}${BOLD}" "${RESET}" "${LOG_FILE}"
    exit 1
}

# Trap unexpected failures so they always land in the log.
trap 'rc=$?; [[ $rc -ne 0 ]] && log_error "Unexpected exit (code ${rc}) at line ${LINENO}: ${BASH_COMMAND}"' ERR

usage() {
    sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

# ---------------------------------------------------------------------------
# 1. Parse optional arguments
# ---------------------------------------------------------------------------
SERVER="${DEFAULT_SERVER}"
PROXY="${DEFAULT_PROXY}"
HOSTNAME_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --server)   SERVER="${2:?--server requires a value}";   shift 2 ;;
        --proxy)    PROXY="${2:?--proxy requires a value}";      shift 2 ;;
        --hostname) HOSTNAME_OVERRIDE="${2:?--hostname requires a value}"; shift 2 ;;
        --server=*)   SERVER="${1#*=}";   shift ;;
        --proxy=*)    PROXY="${1#*=}";    shift ;;
        --hostname=*) HOSTNAME_OVERRIDE="${1#*=}"; shift ;;
        -h|--help)  usage 0 ;;
        *) printf 'Unknown option: %s\n\n' "$1" >&2; usage 1 ;;
    esac
done

# Hostname defaults to the machine's own hostname when not supplied.
AGENT_HOSTNAME="${HOSTNAME_OVERRIDE:-$(hostname -f 2>/dev/null || hostname)}"

# The agent connects to the proxy if one is set, otherwise to the server.
if [[ -n "${PROXY}" ]]; then
    TARGET="${PROXY}"
    TARGET_KIND="proxy"
else
    TARGET="${SERVER}"
    TARGET_KIND="server"
fi

banner

# ---------------------------------------------------------------------------
# Preflight: must run as root
# ---------------------------------------------------------------------------
if [[ "${EUID}" -ne 0 ]]; then
    die "This installer must be run as root. Try: sudo $0 $*"
fi

# ---------------------------------------------------------------------------
# 2. Detect OS distro and version
# ---------------------------------------------------------------------------
step "Detecting operating system"

if [[ ! -r /etc/os-release ]]; then
    die "Cannot read /etc/os-release — unable to detect the distribution."
fi

# shellcheck disable=SC1091
. /etc/os-release
OS_ID="${ID:-unknown}"
OS_LIKE="${ID_LIKE:-}"
OS_VERSION="${VERSION_ID:-}"
OS_MAJOR="${OS_VERSION%%.*}"          # 9.4 -> 9, 22.04 -> 22
ARCH="$(uname -m)"

info "Distribution : ${BOLD}${PRETTY_NAME:-${OS_ID} ${OS_VERSION}}${RESET}"
info "Version      : ${OS_VERSION:-unknown} (major ${OS_MAJOR:-?})"
info "Architecture : ${ARCH}"

# Normalise the distro into a "family" that shares a package manager.
family=""
case "${OS_ID}" in
    rhel|rocky|almalinux|centos|ol|oracle|fedora|amzn) family="rhel" ;;
    debian|ubuntu|linuxmint|raspbian)                  family="debian" ;;
    sles|sled|opensuse*|suse)                          family="suse" ;;
    *)
        # Fall back to ID_LIKE for derivatives we didn't name explicitly.
        case " ${OS_LIKE} " in
            *" rhel "*|*" fedora "*|*" centos "*) family="rhel" ;;
            *" debian "*|*" ubuntu "*)            family="debian" ;;
            *" suse "*)                           family="suse" ;;
        esac
        ;;
esac

[[ -n "${family}" ]] || die "Unsupported distribution: ${OS_ID} ${OS_VERSION}"
ok "Matched package family: ${family}"

# ---------------------------------------------------------------------------
# 3. Resolve the download URL for this distro/version
# ---------------------------------------------------------------------------
# ===========================================================================
# TODO: Fill in the download URLs for each supported distro/version below.
#       The RHEL family entries are pre-filled from the provided links.
#       Keep the "el<N>" / "<distro><ver>" path scheme consistent.
# ===========================================================================
resolve_url() {
    case "${family}" in
        rhel)
            PKG_TYPE="rpm"
            case "${OS_MAJOR}" in
                8)  URL="https://download.netwatch.ai/agent/latest/linux/rhel8/netwatch-agent-7.0.27-1.el8.x86_64.rpm" ;;
                9)  URL="https://download.netwatch.ai/agent/latest/linux/rhel9/netwatch-agent-7.0.27-1.el9.x86_64.rpm" ;;
                10) URL="https://download.netwatch.ai/agent/latest/linux/rhel10/netwatch-agent-7.0.27-1.el10.x86_64.rpm" ;;
                *)  URL="" ;;
            esac
            ;;
        debian)
            PKG_TYPE="deb"
            case "${OS_ID}-${OS_MAJOR}" in
                # ---- Debian ----
                debian-11) URL="__PLACEHOLDER_DEBIAN_11_URL__" ;;
                debian-12) URL="__PLACEHOLDER_DEBIAN_12_URL__" ;;
                # ---- Ubuntu ----
                ubuntu-20) URL="__PLACEHOLDER_UBUNTU_2004_URL__" ;;
                ubuntu-22) URL="__PLACEHOLDER_UBUNTU_2204_URL__" ;;
                ubuntu-24) URL="__PLACEHOLDER_UBUNTU_2404_URL__" ;;
                *)         URL="" ;;
            esac
            ;;
        suse)
            PKG_TYPE="rpm"
            case "${OS_MAJOR}" in
                15) URL="__PLACEHOLDER_SLES_15_URL__" ;;
                *)  URL="" ;;
            esac
            ;;
    esac
}

step "Selecting the agent package"
URL=""; PKG_TYPE=""
resolve_url

if [[ -z "${URL}" || "${URL}" == __PLACEHOLDER_* ]]; then
    die "No download URL configured for ${OS_ID} ${OS_VERSION} (${ARCH})."
fi

PKG_FILE="$(basename "${URL}")"
info "Package : ${BOLD}${PKG_FILE}${RESET}"
info "Source  : ${DIM}${URL}${RESET}"

# ---------------------------------------------------------------------------
# 4. Download the binary into the current working directory
# ---------------------------------------------------------------------------
step "Downloading the agent"

DOWNLOAD_PATH="$(pwd)/${PKG_FILE}"

if command -v curl >/dev/null 2>&1; then
    info "Using curl"
    curl -fL --progress-bar -o "${DOWNLOAD_PATH}" "${URL}" \
        || die "Download failed (curl) from ${URL}"
elif command -v wget >/dev/null 2>&1; then
    info "Using wget"
    wget -q --show-progress -O "${DOWNLOAD_PATH}" "${URL}" \
        || die "Download failed (wget) from ${URL}"
else
    die "Neither curl nor wget is installed — cannot download the agent."
fi

[[ -s "${DOWNLOAD_PATH}" ]] || die "Downloaded file is missing or empty: ${DOWNLOAD_PATH}"
ok "Saved to ${DOWNLOAD_PATH}"

# ---------------------------------------------------------------------------
# 5. Install the package with the native package manager
# ---------------------------------------------------------------------------
step "Installing the package"

case "${family}" in
    rhel)
        if command -v dnf >/dev/null 2>&1; then
            info "dnf install -y ./${PKG_FILE}"
            dnf install -y "${DOWNLOAD_PATH}" || die "dnf failed to install ${PKG_FILE}"
        else
            info "yum install -y ./${PKG_FILE}"
            yum install -y "${DOWNLOAD_PATH}" || die "yum failed to install ${PKG_FILE}"
        fi
        ;;
    debian)
        info "apt-get install -y ./${PKG_FILE}"
        export DEBIAN_FRONTEND=noninteractive
        if ! apt-get install -y "${DOWNLOAD_PATH}"; then
            # Older apt can't install a local file path — fall back to dpkg + fix-deps.
            warn "apt-get direct install failed, falling back to dpkg"
            dpkg -i "${DOWNLOAD_PATH}" || apt-get -y -f install \
                || die "apt/dpkg failed to install ${PKG_FILE}"
        fi
        ;;
    suse)
        info "zypper install -y ./${PKG_FILE}"
        zypper --non-interactive install --allow-unsigned-rpm "${DOWNLOAD_PATH}" \
            || die "zypper failed to install ${PKG_FILE}"
        ;;
esac
ok "Package installed"

# ---------------------------------------------------------------------------
# 6. Configure /etc/netwatch/netwatch_agent.conf
# ---------------------------------------------------------------------------
step "Configuring the agent"

[[ -f "${CONF_FILE}" ]] || die "Config file not found after install: ${CONF_FILE}"

# Set a key to a single active value in the conf file.
#
# Only *active* (uncommented) assignments are touched: every existing
# uncommented "key=..." line is removed, then one clean line is appended.
# Commented documentation and examples (e.g. "# ServerActive=127.0.0.1")
# are left untouched, and the result always has exactly one active entry —
# so re-running the installer is idempotent and won't create duplicates.
set_conf() {
    local key="$1" value="$2"
    # Delete any existing active assignment(s); leading whitespace is allowed,
    # but a leading '#' is not, so commented examples are preserved.
    sed -i -E "/^[[:space:]]*${key}=/d" "${CONF_FILE}"
    printf '%s=%s\n' "${key}" "${value}" >> "${CONF_FILE}"
}

set_conf "Server"       "${TARGET}"
set_conf "ServerActive" "${TARGET}"
set_conf "Hostname"     "${AGENT_HOSTNAME}"

info "Connecting to ${TARGET_KIND} : ${BOLD}${TARGET}${RESET}"
info "Reporting hostname   : ${BOLD}${AGENT_HOSTNAME}${RESET}"
ok "Wrote ${CONF_FILE}"

# ---------------------------------------------------------------------------
# 7. Enable and start the service
# ---------------------------------------------------------------------------
step "Enabling and starting the service"

command -v systemctl >/dev/null 2>&1 || die "systemctl not found — cannot manage the service."

systemctl enable "${SERVICE_NAME}"  || die "Failed to enable ${SERVICE_NAME}"
systemctl restart "${SERVICE_NAME}" || die "Failed to start ${SERVICE_NAME}"

if ! systemctl is-active --quiet "${SERVICE_NAME}"; then
    # Capture status into the log before bailing out.
    log_error "$(systemctl status "${SERVICE_NAME}" --no-pager 2>&1)"
    die "${SERVICE_NAME} did not reach an active state."
fi

systemctl status "${SERVICE_NAME}" --no-pager || true
ok "${SERVICE_NAME} is enabled and running"

# ---------------------------------------------------------------------------
# 8. Cleanup — remove the downloaded package on success
# ---------------------------------------------------------------------------
step "Cleaning up"
if rm -f "${DOWNLOAD_PATH}"; then
    ok "Removed ${PKG_FILE}"
else
    warn "Could not remove ${DOWNLOAD_PATH} (leaving it in place)"
fi

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
printf '\n%s✔ NetWatch agent installed successfully.%s\n' "${GREEN}${BOLD}" "${RESET}"
printf '   %sHost%s     %s\n' "${DIM}" "${RESET}" "${AGENT_HOSTNAME}"
printf '   %s%s%s   %s\n' "${DIM}" "${TARGET_KIND^}" "${RESET}" "${TARGET}"
printf '   %sConfig%s   %s\n\n' "${DIM}" "${RESET}" "${CONF_FILE}"
exit 0
