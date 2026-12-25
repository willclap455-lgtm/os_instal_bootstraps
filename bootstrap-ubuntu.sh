#!/usr/bin/env bash
# bootstrap-ubuntu.sh — Ubuntu LTS bootstrap with a BBS-style ANSI/CP437 CLI.
# Single-file entrypoint. Source-safe for tests when BOOTSTRAP_TESTING=1.
#
# SPDX-License-Identifier: MIT

## === SECTION 00: CONFIG & GLOBALS ===

BOOTSTRAP_VERSION="1.3.0"
BOOTSTRAP_NAME="bootstrap-ubuntu"

# Production paths (override with BOOTSTRAP_* for tests and staged runs).
# Drop-ins live beside this script so the tool stays self-contained.
STATE_DIR="${BOOTSTRAP_STATE_DIR:-/var/lib/bootstrap-ubuntu}"
BACKUP_DIR="${BOOTSTRAP_BACKUP_DIR:-/var/backups/bootstrap-ubuntu}"
LOG_DIR="${BOOTSTRAP_LOG_DIR:-/var/log/bootstrap-ubuntu}"
SCRIPT_DIR=""
DROPIN_DIR="${BOOTSTRAP_DROPIN_DIR:-}"
LOCK_FILE="${BOOTSTRAP_LOCK_FILE:-/run/lock/bootstrap-ubuntu.lock}"

STATE_FILE=""
RUN_ID=""
RUN_BACKUP_DIR=""
LOG_FILE=""
DIFF_DIR=""

# CLI defaults
MODE_TUI="auto"
DRY_RUN=0
CHECK_UPDATES=0
REFRESH_APT=0
THEME="amber"
PROFILE=""
ROLLBACK_TS=""
ASSUME_YES=0
ASSUME_REPLACE_DB=0
SELECT_CSV=""
EXPORT_PROFILE_PATH=""
IMPORT_PROFILE_PATH=""
SHOW_HELP=0
APT_UPDATED=0
CURRENT_MODULE=""
TUI_ACTIVE=0
TUI_CURSOR=0
TUI_OFFSET=0
TUI_LOG_LINES=()
LIST_MODULES=0
LIST_PHP_EXT=0
LIST_PROFILES=0
LOCK_FD_OPEN=0
PRESET_NAME=""
INTERRUPT_MARKED=0
PHP_EXT_CSV=""
PHP_EXT_EXPLICIT=0
PHP_COMPOSER_SELECTED=0
PHP_CATALOG_READY=0
PHP_SERIES=""
PHP_INSTALLED_VER=""
PHP_AVAILABLE_VER=""
declare -gA PHP_EXT_PKG=()
declare -gA APT_CANDIDATE_CACHE=()
FAIL_COUNT=0
declare -ga FAIL_NOTES=()

# Resolved environment
OS_ID=""
OS_ID_LIKE=""
OS_CODENAME=""
OS_PRETTY=""
OS_ARCH=""
OS_VERSION_ID=""
TARGET_USER=""
TARGET_HOME=""
TARGET_GROUP=""
SSH_PORT="22"
HOST_NAME=""
HOST_IP=""
MEM_TOTAL_MB=0
DISK_FREE_MB=0
IS_ROOT=0
HAS_COLOR=0
HAS_UNICODE=0
TERM_COLS=80
TERM_ROWS=24
APT_KEYRING_DIR="${BOOTSTRAP_APT_KEYRING_DIR:-/etc/apt/keyrings}"
APT_SOURCES_DIR="${BOOTSTRAP_APT_SOURCES_DIR:-/etc/apt/sources.list.d}"

# Probe knobs (tests shorten these)
PROBE_TIMEOUT="${BOOTSTRAP_PROBE_TIMEOUT:-8}"
PROBE_RETRIES="${BOOTSTRAP_PROBE_RETRIES:-3}"

# Module registry
declare -ga MOD_ORDER=()
declare -gA MOD_TITLE=()
declare -gA MOD_DESC=()
declare -gA MOD_DEFAULT=()
declare -gA MOD_REPO_MODE=()
declare -gA MOD_PRESET=()
declare -gA MOD_STATUS=()
declare -gA MOD_SELECTED=()
declare -gA MOD_PROBE=()
declare -gA MOD_PLAN=()
declare -gA MOD_APPLY=()
declare -gA MOD_VERIFY=()
declare -gA MOD_REPO_EFFECTIVE=()
declare -gA MOD_CAT=()
declare -gA MOD_KIND=()
declare -gA MOD_PKGS=()
declare -gA MOD_SVCS=()

# Runtime Python version offers: newest stable minor, then the previous two.
declare -ga PY_VER_ORDER=()
declare -gA PY_VER_LATEST=()
declare -gA PY_VER_INSTALLED=()
PY_VERSIONS_READY=0

# PHP extension catalog. Package names are resolved at runtime from apt.
declare -ga PHP_EXT_ORDER=(
  mysql xml curl gd mbstring zip intl bcmath gmp apcu imagick redis
  ldap pgsql sqlite3 soap imap bz2 opcache xdebug yaml memcached
  mongodb ssh2 tidy uuid
)
declare -gA PHP_EXT_SELECTED=()
declare -gA PHP_EXT_DEFAULT=()
PHP_EXT_DEFAULT[mysql]=0
PHP_EXT_DEFAULT[xml]=0
PHP_EXT_DEFAULT[curl]=0
PHP_EXT_DEFAULT[gd]=0
PHP_EXT_DEFAULT[mbstring]=0
PHP_EXT_DEFAULT[zip]=0
PHP_EXT_DEFAULT[intl]=0

# Plan / review buffers
declare -ga PLAN_LINES=()
declare -gA POLICY_INSTALLED=()
declare -gA POLICY_CANDIDATE=()

# Theme palettes (ANSI SGR)
declare -gA THEME_ACCENT=()
declare -gA THEME_DIM=()
declare -gA THEME_OK=()
declare -gA THEME_WARN=()
declare -gA THEME_FAIL=()
THEME_ACCENT[amber]=$'\033[38;5;214m'
THEME_DIM[amber]=$'\033[38;5;136m'
THEME_OK[amber]=$'\033[38;5;148m'
THEME_WARN[amber]=$'\033[38;5;220m'
THEME_FAIL[amber]=$'\033[38;5;196m'
THEME_ACCENT[cyan]=$'\033[38;5;51m'
THEME_DIM[cyan]=$'\033[38;5;30m'
THEME_OK[cyan]=$'\033[38;5;48m'
THEME_WARN[cyan]=$'\033[38;5;87m'
THEME_FAIL[cyan]=$'\033[38;5;203m'
THEME_ACCENT[green]=$'\033[38;5;46m'
THEME_DIM[green]=$'\033[38;5;28m'
THEME_OK[green]=$'\033[38;5;82m'
THEME_WARN[green]=$'\033[38;5;118m'
THEME_FAIL[green]=$'\033[38;5;196m'
THEME_ACCENT[mono]=''
THEME_DIM[mono]=''
THEME_OK[mono]=''
THEME_WARN[mono]=''
THEME_FAIL[mono]=''

SGR_RESET=$'\033[0m'
SGR_BOLD=$'\033[1m'
SGR_REV=$'\033[7m'

# Box drawing (UTF-8 vs ASCII fallback filled by tui_probe_caps)
BOX_TL='+' BOX_TR='+' BOX_BL='+' BOX_BR='+' BOX_H='-' BOX_V='|'
BOX_ML='+' BOX_MR='+'

bootstrap_script_is_sourced() {
  [[ "${BASH_SOURCE[0]}" != "$0" ]]
}

resolve_script_dir() {
  local src="${BASH_SOURCE[0]}"
  local dir
  dir="$(cd "$(dirname "${src}")" && pwd)"
  printf '%s' "${dir}"
}

resolve_paths() {
  SCRIPT_DIR="$(resolve_script_dir)"
  if [[ -z "${BOOTSTRAP_DROPIN_DIR:-}" && -z "${DROPIN_DIR}" ]]; then
    DROPIN_DIR="${SCRIPT_DIR}/modules"
  elif [[ -n "${BOOTSTRAP_DROPIN_DIR:-}" ]]; then
    DROPIN_DIR="${BOOTSTRAP_DROPIN_DIR}"
  fi
}

bootstrap_init_runtime() {
  if [[ "${BOOTSTRAP_TESTING:-0}" != "1" ]]; then
    set -euo pipefail
  fi
  IFS=$'\n\t'
  export DEBIAN_FRONTEND=noninteractive
  umask 022
  resolve_paths
  STATE_FILE="${STATE_DIR}/state.json"
  php_ext_init_defaults
}

## === SECTION 10: GUARDRAILS & PREFLIGHT ===

join_args() {
  local out="" arg
  for arg in "$@"; do
    if [[ -n "${out}" ]]; then
      out+=" ${arg}"
    else
      out="${arg}"
    fi
  done
  printf '%s' "${out}"
}

log() {
  local level="$1"
  shift
  local ts msg line
  ts="$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
  msg="$(join_args "$@")"
  line="[${ts}] [${level}] ${msg}"
  if [[ -n "${LOG_FILE}" && "${DRY_RUN}" -eq 0 ]]; then
    mkdir -p "$(dirname "${LOG_FILE}")" 2>/dev/null || true
    printf '%s\n' "${line}" >>"${LOG_FILE}" 2>/dev/null || true
  elif [[ -n "${LOG_FILE}" && "${DRY_RUN}" -eq 1 && -d "$(dirname "${LOG_FILE}")" ]]; then
    printf '%s\n' "${line}" >>"${LOG_FILE}" 2>/dev/null || true
  fi
  if [[ "${TUI_ACTIVE}" -eq 1 ]]; then
    TUI_LOG_LINES+=("${level}: ${msg}")
    if ((${#TUI_LOG_LINES[@]} > 200)); then
      TUI_LOG_LINES=("${TUI_LOG_LINES[@]: -200}")
    fi
  else
    printf '%s\n' "${line}"
  fi
}

log_info() { log "INFO" "$@"; }
log_warn() { log "WARN" "$@"; }
log_error() { log "ERROR" "$@"; }

die() {
  log_error "$@"
  printf 'bootstrap-ubuntu: %s\n' "$(join_args "$@")" >&2
  exit 1
}

module_fail() {
  log_error "$@"
  return 1
}

record_module_failure() {
  local id="$1"
  local phase="$2"
  local rc="$3"
  FAIL_COUNT=$((FAIL_COUNT + 1))
  FAIL_NOTES+=("${id}: ${phase} failed (exit ${rc})")
  MOD_STATUS["${id}"]="FAIL"
  state_set_module "${id}" "FAIL" || true
  log_error "Module ${id} failed during ${phase}; continuing with the remaining modules"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

is_tty() {
  [[ -t 0 && -t 1 ]]
}

require_bash5() {
  if ((BASH_VERSINFO[0] < 5)); then
    die "Bash 5+ is required (found ${BASH_VERSION})"
  fi
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "${s}"
}

ensure_optional_tools() {
  local missing=()
  local tool
  for tool in jq curl tput; do
    if ! have_cmd "${tool}"; then
      missing+=("${tool}")
    fi
  done
  if ((${#missing[@]} == 0)); then
    return 0
  fi
  log_warn "Missing optional tools: ${missing[*]}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: would install ${missing[*]} if privileges allow"
    return 0
  fi
  if [[ "${IS_ROOT}" -eq 1 ]] && have_cmd apt-get; then
    log_info "Installing missing tools: ${missing[*]}"
    apt-get update -y >/dev/null
    apt-get install -y --no-install-recommends "${missing[@]}" >/dev/null || {
      log_warn "Could not install all optional tools; continuing in degraded mode"
    }
  else
    log_warn "Continuing without: ${missing[*]}"
  fi
}

detect_os() {
  OS_ID=""
  OS_ID_LIKE=""
  OS_CODENAME=""
  OS_PRETTY=""
  OS_VERSION_ID=""
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-}"
    OS_ID_LIKE="${ID_LIKE:-}"
    OS_PRETTY="${PRETTY_NAME:-}"
    OS_VERSION_ID="${VERSION_ID:-unknown}"
    if [[ -n "${UBUNTU_CODENAME:-}" ]]; then
      OS_CODENAME="${UBUNTU_CODENAME}"
    else
      OS_CODENAME="${VERSION_CODENAME:-}"
    fi
  fi
  if [[ -z "${OS_CODENAME}" ]] && have_cmd lsb_release; then
    OS_CODENAME="$(lsb_release -cs 2>/dev/null || true)"
  fi
  if [[ -z "${OS_CODENAME}" ]]; then
    die "Unable to detect OS codename from /etc/os-release or lsb_release"
  fi
  local like=" ${OS_ID} ${OS_ID_LIKE} "
  if [[ "${like}" != *" ubuntu "* && "${OS_ID}" != "ubuntu" ]]; then
    if [[ "${like}" == *" debian "* ]]; then
      log_warn "Non-Ubuntu derivative detected (${OS_PRETTY:-unknown}); continuing with Ubuntu codename ${OS_CODENAME}"
    else
      die "This script targets Ubuntu LTS and derivatives (detected ID=${OS_ID:-unknown})"
    fi
  fi
  case "${OS_CODENAME}" in
    noble | resolute)
      log_info "Detected supported LTS ${OS_VERSION_ID} (${OS_CODENAME})"
      ;;
    *)
      log_warn "Codename '${OS_CODENAME}' is not noble/resolute; vendor repos will be probed and may fall back to distro packages"
      ;;
  esac
}

detect_arch() {
  if have_cmd dpkg; then
    OS_ARCH="$(dpkg --print-architecture)"
  else
    OS_ARCH="$(uname -m)"
    case "${OS_ARCH}" in
      x86_64) OS_ARCH="amd64" ;;
      aarch64) OS_ARCH="arm64" ;;
    esac
  fi
  log_info "Architecture: ${OS_ARCH}"
}

detect_resources() {
  local mem_kb disk_kb
  mem_kb="$(awk '/MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)"
  MEM_TOTAL_MB=$((mem_kb / 1024))
  disk_kb="$(df -Pk / | awk 'NR==2 {print $4}')"
  DISK_FREE_MB=$((disk_kb / 1024))
  HOST_NAME="$(hostname -f 2>/dev/null || hostname 2>/dev/null || echo unknown)"
  HOST_IP="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  if [[ -z "${HOST_IP}" ]]; then
    HOST_IP="n/a"
  fi
  log_info "RAM: ${MEM_TOTAL_MB} MiB  disk free on /: ${DISK_FREE_MB} MiB  ip: ${HOST_IP}"
  if ((MEM_TOTAL_MB > 0 && MEM_TOTAL_MB < 512)); then
    log_warn "Less than 512 MiB RAM; MySQL and Docker modules may be unstable"
  fi
  if ((DISK_FREE_MB < 1024)); then
    die "Less than 1 GiB free on / (${DISK_FREE_MB} MiB); aborting"
  fi
}

resolve_target_user() {
  IS_ROOT=0
  if [[ "$(id -u)" -eq 0 ]]; then
    IS_ROOT=1
  fi
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    TARGET_USER="${SUDO_USER}"
  elif [[ "${IS_ROOT}" -eq 1 ]]; then
    TARGET_USER="${BOOTSTRAP_TARGET_USER:-root}"
    if [[ "${TARGET_USER}" == "root" ]]; then
      log_warn "Running as root with empty SUDO_USER; user-scoped Python tooling will target /root"
    fi
  else
    TARGET_USER="$(id -un)"
    log_warn "Not running as root; TARGET_USER=${TARGET_USER}. System mutations require sudo/root unless --dry-run"
  fi
  TARGET_HOME="$(getent passwd "${TARGET_USER}" | awk -F: '{print $6}')"
  TARGET_GROUP="$(id -gn "${TARGET_USER}" 2>/dev/null || echo "${TARGET_USER}")"
  if [[ -z "${TARGET_HOME}" ]]; then
    TARGET_HOME="/home/${TARGET_USER}"
  fi
  log_info "Target user: ${TARGET_USER} home=${TARGET_HOME}"
}

resolve_sshd_bin() {
  if have_cmd sshd; then
    command -v sshd
    return 0
  fi
  local candidate
  for candidate in /usr/sbin/sshd /usr/bin/sshd; do
    if [[ -x "${candidate}" ]]; then
      printf '%s' "${candidate}"
      return 0
    fi
  done
  return 1
}

ssh_port_from_text() {
  awk 'tolower($1)=="port" && $2 ~ /^[0-9]+$/ { print $2; exit }'
}

detect_ssh_port() {
  local port="" sshd_bin="" dump=""
  # sshd -T commonly fails on desktops with missing host keys. Never abort preflight for that.
  sshd_bin="$(resolve_sshd_bin || true)"
  if [[ -n "${sshd_bin}" ]]; then
    dump="$("${sshd_bin}" -T 2>/dev/null || true)"
    if [[ -n "${dump}" ]]; then
      port="$(printf '%s\n' "${dump}" | ssh_port_from_text || true)"
    fi
  fi
  if [[ -z "${port}" && -r /etc/ssh/sshd_config ]]; then
    port="$(ssh_port_from_text </etc/ssh/sshd_config || true)"
  fi
  if [[ ! "${port}" =~ ^[0-9]+$ ]]; then
    port="22"
  fi
  SSH_PORT="${port}"
  log_info "Detected SSH port: ${SSH_PORT}"
}

acquire_lock() {
  local lockdir
  lockdir="$(dirname "${LOCK_FILE}")"
  if [[ "${DRY_RUN}" -eq 1 && "${IS_ROOT}" -eq 0 ]]; then
    LOCK_FILE="${BOOTSTRAP_LOCK_FILE:-${TMPDIR:-/tmp}/bootstrap-ubuntu.lock}"
    lockdir="$(dirname "${LOCK_FILE}")"
  fi
  mkdir -p "${lockdir}" 2>/dev/null || true
  if [[ ! -d "${lockdir}" || ! -w "${lockdir}" ]]; then
    LOCK_FILE="${TMPDIR:-/tmp}/bootstrap-ubuntu.lock"
  fi
  exec 9>"${LOCK_FILE}"
  LOCK_FD_OPEN=1
  if ! flock -n 9; then
    die "Another ${BOOTSTRAP_NAME} process holds ${LOCK_FILE}"
  fi
  log_info "Acquired lock ${LOCK_FILE}"
}

release_lock() {
  if [[ "${LOCK_FD_OPEN}" -eq 1 ]]; then
    flock -u 9 2>/dev/null || true
    exec 9>&- || true
    LOCK_FD_OPEN=0
  fi
}

require_root_for_mutation() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  if [[ "${IS_ROOT}" -ne 1 ]]; then
    die "Root privileges are required for system changes (re-run with sudo, or use --dry-run)"
  fi
}

preflight() {
  log_info "Phase PREFLIGHT"
  require_bash5
  detect_os
  detect_arch
  detect_resources
  resolve_target_user
  detect_ssh_port
  ensure_optional_tools
  tui_probe_caps
  if [[ "${DRY_RUN}" -eq 0 && "${IS_ROOT}" -eq 0 && -z "${ROLLBACK_TS}" && -z "${EXPORT_PROFILE_PATH}" ]]; then
    if [[ -z "${SHOW_HELP}" || "${SHOW_HELP}" -eq 0 ]]; then
      log_warn "Preflight: not root; apply/verify will refuse unless --dry-run"
    fi
  fi
}

## === SECTION 20: BBS / ANSI TUI ENGINE ===

tui_probe_caps() {
  HAS_COLOR=0
  HAS_UNICODE=0
  TERM_COLS=80
  TERM_ROWS=24
  if [[ -n "${NO_COLOR:-}" || "${THEME}" == "mono" || "${TERM:-dumb}" == "dumb" ]]; then
    HAS_COLOR=0
  elif [[ -t 1 ]]; then
    HAS_COLOR=1
  fi
  if have_cmd tput && [[ -t 1 ]]; then
    TERM_COLS="$(tput cols 2>/dev/null || echo 80)"
    TERM_ROWS="$(tput lines 2>/dev/null || echo 24)"
  fi
  local charmap=""
  if have_cmd locale; then
    charmap="$(locale charmap 2>/dev/null || true)"
  fi
  if [[ "${charmap}" == "UTF-8" || "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" == *"UTF-8"* || "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" == *"utf8"* ]]; then
    HAS_UNICODE=1
    BOX_TL='┌' BOX_TR='┐' BOX_BL='└' BOX_BR='┘' BOX_H='─' BOX_V='│'
    BOX_ML='├' BOX_MR='┤'
  else
    HAS_UNICODE=0
    log_info "UTF-8 box drawing unavailable; using ASCII fallback"
    BOX_TL='+' BOX_TR='+' BOX_BL='+' BOX_BR='+' BOX_H='-' BOX_V='|'
    BOX_ML='+' BOX_MR='+'
  fi
}

tui_color() {
  local kind="$1"
  if [[ "${HAS_COLOR}" -eq 0 ]]; then
    printf ''
    return 0
  fi
  case "${kind}" in
    accent) printf '%s' "${THEME_ACCENT[${THEME}]:-}" ;;
    dim) printf '%s' "${THEME_DIM[${THEME}]:-}" ;;
    ok) printf '%s' "${THEME_OK[${THEME}]:-}" ;;
    warn) printf '%s' "${THEME_WARN[${THEME}]:-}" ;;
    fail) printf '%s' "${THEME_FAIL[${THEME}]:-}" ;;
    reset) printf '%s' "${SGR_RESET}" ;;
    bold) printf '%s' "${SGR_BOLD}" ;;
    rev) printf '%s' "${SGR_REV}" ;;
    *) printf '' ;;
  esac
}

tui_restore() {
  if [[ "${TUI_ACTIVE}" -eq 1 ]]; then
    if have_cmd tput; then
      tput cnorm 2>/dev/null || true
      tput rmcup 2>/dev/null || true
    else
      printf '\033[?25h\033[?1049l'
    fi
    if have_cmd stty && [[ -t 0 ]]; then
      stty sane 2>/dev/null || true
    fi
    TUI_ACTIVE=0
  fi
}

tui_enter() {
  if [[ ! -t 0 || ! -t 1 ]]; then
    die "TUI requires a terminal on stdin and stdout"
  fi
  if have_cmd tput && [[ "${TERM:-dumb}" != "dumb" ]]; then
    tput smcup 2>/dev/null || printf '\033[?1049h'
    tput civis 2>/dev/null || printf '\033[?25l'
  else
    printf '\033[?1049h\033[?25l'
  fi
  if have_cmd stty; then
    stty -echo -icanon min 1 time 0 2>/dev/null || true
  fi
  TUI_ACTIVE=1
}

tui_hline() {
  local width="$1"
  local i
  local out=""
  for ((i = 0; i < width; i++)); do
    out+="${BOX_H}"
  done
  printf '%s' "${out}"
}

tui_pad() {
  local text="$1"
  local width="$2"
  local len=${#text}
  if ((len >= width)); then
    printf '%s' "${text:0:width}"
    return 0
  fi
  printf '%s' "${text}"
  local i
  for ((i = len; i < width; i++)); do
    printf ' '
  done
}

tui_status_badge() {
  local st="${1:-WAIT}"
  printf '%-4s' "${st}"
}

tui_draw_header() {
  local width=$((TERM_COLS - 1))
  ((width < 60)) && width=60
  local inner=$((width - 2))
  local accent dim reset
  accent="$(tui_color accent)"
  dim="$(tui_color dim)"
  reset="$(tui_color reset)"
  local mode_badge="TUI"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    mode_badge="DRY-RUN"
  fi
  printf '%s%s%s%s%s\n' "${accent}" "${BOX_TL}" "$(tui_hline "${inner}")" "${BOX_TR}" "${reset}"
  local title charset="ascii"
  if [[ "${HAS_UNICODE}" -eq 1 ]]; then
    charset="utf8"
  fi
  title="$(printf ' %s %s  host=%s  %s  ip=%s  ram=%sM  mode=%s  theme=%s  %s' \
    "${BOOTSTRAP_NAME}" "${BOOTSTRAP_VERSION}" "${HOST_NAME}" "${OS_CODENAME}" \
    "${HOST_IP}" "${MEM_TOTAL_MB}" "${mode_badge}" "${THEME}" "${charset}")"
  printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
  tui_pad "${title}" "${inner}"
  printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
  printf '%s%s%s%s%s\n' "${dim}" "${BOX_ML}" "$(tui_hline "${inner}")" "${BOX_MR}" "${reset}"
}

tui_id_width() {
  local id max=10
  for id in "${MOD_ORDER[@]}"; do
    if ((${#id} > max)); then
      max=${#id}
    fi
  done
  printf '%s' "${max}"
}

tui_module_rows() {
  local rows=$((TERM_ROWS - 12))
  if ((rows < 6)); then
    rows=6
  fi
  printf '%s' "${rows}"
}

tui_ensure_cursor_visible() {
  local rows
  rows="$(tui_module_rows)"
  if ((TUI_CURSOR < TUI_OFFSET)); then
    TUI_OFFSET="${TUI_CURSOR}"
  fi
  if ((TUI_CURSOR >= TUI_OFFSET + rows)); then
    TUI_OFFSET=$((TUI_CURSOR - rows + 1))
  fi
  if ((TUI_OFFSET < 0)); then
    TUI_OFFSET=0
  fi
}

tui_draw_modules() {
  local width=$((TERM_COLS - 1))
  ((width < 60)) && width=60
  local inner=$((width - 2))
  local accent dim reset ok
  accent="$(tui_color accent)"
  dim="$(tui_color dim)"
  reset="$(tui_color reset)"
  ok="$(tui_color ok)"
  tui_ensure_cursor_visible
  local rows idx id mark repo status line badge cat
  rows="$(tui_module_rows)"
  local last=$((TUI_OFFSET + rows))
  if ((last > ${#MOD_ORDER[@]})); then
    last=${#MOD_ORDER[@]}
  fi
  for ((idx = TUI_OFFSET; idx < last; idx++)); do
    id="${MOD_ORDER[${idx}]}"
    mark='[ ]'
    if [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]; then
      mark='[X]'
    fi
    repo="${MOD_REPO_MODE[${id}]:-AUTO}"
    status="${MOD_STATUS[${id}]:-WAIT}"
    badge="$(tui_status_badge "${status}")"
    cat="${MOD_CAT[${id}]:-custom}"
    line="$(printf ' %s %-*s %-18s %-22s %s  %-6s  %s' \
      "${mark}" "$(tui_id_width)" "${id}" "${cat}" "${MOD_TITLE[${id}]:-}" "${badge}" "${repo}" "${MOD_DESC[${id}]:-}")"
    printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
    if [[ "${idx}" -eq "${TUI_CURSOR}" ]]; then
      printf '%s' "$(tui_color rev)"
      tui_pad "${line}" "${inner}"
      printf '%s' "${reset}"
    else
      if [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]; then
        printf '%s' "${ok}"
      else
        printf '%s' "${dim}"
      fi
      tui_pad "${line}" "${inner}"
      printf '%s' "${reset}"
    fi
    printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
  done
  local drawn=$((last - TUI_OFFSET))
  local blank
  for ((blank = drawn; blank < rows; blank++)); do
    printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
    tui_pad "" "${inner}"
    printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
  done
}

tui_draw_log() {
  local width=$((TERM_COLS - 1))
  ((width < 60)) && width=60
  local inner=$((width - 2))
  local accent dim reset
  accent="$(tui_color accent)"
  dim="$(tui_color dim)"
  reset="$(tui_color reset)"
  printf '%s%s%s%s%s\n' "${dim}" "${BOX_ML}" "$(tui_hline "${inner}")" "${BOX_MR}" "${reset}"
  local max_log=4
  local start=0
  if ((${#TUI_LOG_LINES[@]} > max_log)); then
    start=$((${#TUI_LOG_LINES[@]} - max_log))
  fi
  local i line
  for ((i = start; i < start + max_log; i++)); do
    line=""
    if ((i < ${#TUI_LOG_LINES[@]})); then
      line=" ${TUI_LOG_LINES[${i}]}"
    fi
    printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
    tui_pad "${line}" "${inner}"
    printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
  done
  printf '%s%s%s%s%s\n' "${accent}" "${BOX_BL}" "$(tui_hline "${inner}")" "${BOX_BR}" "${reset}"
  printf '%s %s/%s  up/down j/k  pgup/pgdn  space toggle  php space opens extensions  m repo  p preset  a all  n none  d preview  enter confirm  q quit%s\n' \
    "${dim}" "$((TUI_CURSOR + 1))" "${#MOD_ORDER[@]}" "${reset}"
}

tui_redraw() {
  if have_cmd tput; then
    tput cup 0 0 2>/dev/null || printf '\033[H'
  else
    printf '\033[H'
  fi
  tui_draw_header
  tui_draw_modules
  tui_draw_log
}

tui_read_key() {
  local key="" seq=""
  local old_ifs="${IFS}"
  IFS=
  if ! read -rsn1 key </dev/tty; then
    IFS="${old_ifs}"
    printf 'q'
    return 0
  fi
  if [[ "${key}" == $'\x1b' ]]; then
    read -rsn1 -t 0.08 seq </dev/tty || true
    key="${key}${seq}"
    if [[ "${seq}" == "[" ]]; then
      read -rsn1 -t 0.08 seq </dev/tty || true
      key="${key}${seq}"
      if [[ "${seq}" =~ ^[0-9]$ ]]; then
        read -rsn1 -t 0.08 seq </dev/tty || true
        key="${key}${seq}"
      fi
    fi
  fi
  IFS="${old_ifs}"
  printf '%s' "${key}"
}

resolve_module_id() {
  local want="$1"
  local id
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${id}" == "${want}" ]]; then
      printf '%s' "${id}"
      return 0
    fi
  done
  local want_lc="${want,,}"
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${id,,}" == "${want_lc}" ]]; then
      printf '%s' "${id}"
      return 0
    fi
  done
  return 1
}

mod_index_of() {
  local want="$1"
  local i=0
  local id
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${id}" == "${want}" ]]; then
      printf '%s' "${i}"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

mod_id_at() {
  local idx="$1"
  printf '%s' "${MOD_ORDER[${idx}]}"
}

mod_toggle() {
  local id="$1"
  if [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]; then
    MOD_SELECTED["${id}"]=0
  else
    MOD_SELECTED["${id}"]=1
  fi
}

mod_select_all() {
  local id
  for id in "${MOD_ORDER[@]}"; do
    MOD_SELECTED["${id}"]=1
  done
}

mod_select_none() {
  local id
  for id in "${MOD_ORDER[@]}"; do
    MOD_SELECTED["${id}"]=0
  done
}

mod_cycle_repo() {
  local id="$1"
  local cur="${MOD_REPO_MODE[${id}]:-AUTO}"
  case "${cur}" in
    AUTO) MOD_REPO_MODE["${id}"]="DISTRO" ;;
    DISTRO) MOD_REPO_MODE["${id}"]="VENDOR" ;;
    *) MOD_REPO_MODE["${id}"]="AUTO" ;;
  esac
}

mod_select_ids() {
  local want id
  for want in "$@"; do
    if id="$(resolve_module_id "${want}")"; then
      MOD_SELECTED["${id}"]=1
    fi
  done
}

apply_preset() {
  local name="$1"
  PRESET_NAME="${name}"
  mod_select_none
  case "${name}" in
    dev)
      mod_select_ids base cli python node golang rust docker awscli origin ops
      ;;
    edge)
      mod_select_ids base cli nginx certbot haproxy ops
      ;;
    db)
      mod_select_ids base cli postgres mysql mariadb redis sqlite ops
      ;;
    directory)
      mod_select_ids base cli ldap samba kerberos sssd winbind ops
      ;;
    mail)
      mod_select_ids base cli postfix dovecot rspamd opendkim ops
      ;;
    media)
      mod_select_ids base cli ffmpeg audio sox imagemagick mpd icecast Jellyfin Plex ops
      ;;
    *)
      PRESET_NAME=""
      ;;
  esac
  local id
  for id in "${MOD_ORDER[@]}"; do
    MOD_PRESET["${id}"]="${PRESET_NAME}"
  done
}

mod_cycle_preset() {
  case "${PRESET_NAME}" in
    "") apply_preset "dev" ;;
    dev) apply_preset "edge" ;;
    edge) apply_preset "db" ;;
    db) apply_preset "directory" ;;
    directory) apply_preset "mail" ;;
    mail) apply_preset "media" ;;
    *)
      PRESET_NAME=""
      apply_profile_defaults
      ;;
  esac
}

apply_profile_defaults() {
  prepare_empty_checklist
}

list_profiles() {
  printf '%-18s %s\n' "PROFILE" "MODULES"
  printf '%-18s %s\n' "workstation" "base,cli,python,audio,ffmpeg,ops"
  printf '%-18s %s\n' "dev-workstation" "base,cli,python,node,golang,rust,docker,awscli,origin,ops"
  printf '%-18s %s\n' "edge-proxy" "base,cli,nginx,certbot,haproxy,ops"
  printf '%-18s %s\n' "db-node" "base,cli,postgres,mysql,mariadb,redis,sqlite,ops"
  printf '%-18s %s\n' "homelab" "base,cli,python,nginx,docker,postgres,samba,nextcloud,cockpit,ops"
  printf '%-18s %s\n' "directory" "base,cli,ldap,samba,kerberos,sssd,winbind,ops"
  printf '%-18s %s\n' "mail-node" "base,cli,postfix,dovecot,rspamd,opendkim,ops"
  printf '%-18s %s\n' "media-node" "base,cli,ffmpeg,audio,sox,imagemagick,mpd,icecast,Jellyfin,Plex,ops"
}

apply_named_profile() {
  local name="$1"
  PROFILE="${name}"
  case "${name}" in
    dev-workstation) apply_preset "dev" ;;
    edge-proxy) apply_preset "edge" ;;
    db-node) apply_preset "db" ;;
    homelab)
      PRESET_NAME="homelab"
      mod_select_none
      mod_select_ids base cli python nginx docker postgres samba nextcloud cockpit ops
      ;;
    directory) apply_preset "directory" ;;
    mail-node) apply_preset "mail" ;;
    media-node) apply_preset "media" ;;
    workstation)
      PRESET_NAME="workstation"
      mod_select_none
      mod_select_ids base cli python audio ffmpeg ops
      ;;
    *)
      die "Unknown profile '${name}' (dev-workstation|edge-proxy|db-node|homelab|directory|mail-node|media-node|workstation)"
      ;;
  esac
}

apply_select_csv() {
  local csv="$1"
  local -a parts=()
  local part id
  mod_select_none
  IFS=',' read -r -a parts <<<"${csv}"
  for part in "${parts[@]}"; do
    part="${part#"${part%%[![:space:]]*}"}"
    part="${part%"${part##*[![:space:]]}"}"
    [[ -z "${part}" ]] && continue
    if id="$(resolve_module_id "${part}")"; then
      MOD_SELECTED["${id}"]=1
    else
      die "Unknown module in --select: ${part}"
    fi
  done
}

selected_modules() {
  local id
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]; then
      printf '%s\n' "${id}"
    fi
  done
}

tui_preview_plan() {
  PLAN_LINES=()
  build_plan
  TUI_LOG_LINES+=("---- planned actions ----")
  local line
  for line in "${PLAN_LINES[@]}"; do
    TUI_LOG_LINES+=("${line}")
  done
}

tui_select_loop() {
  local key id
  tui_enter
  tui_redraw
  while true; do
    key="$(tui_read_key)"
    id="$(mod_id_at "${TUI_CURSOR}")"
    TUI_CURSOR="$(mod_index_of "${id}")"
    case "${key}" in
      $'\x1b[A' | k | K)
        if ((TUI_CURSOR > 0)); then
          TUI_CURSOR=$((TUI_CURSOR - 1))
        fi
        ;;
      $'\x1b[B' | j | J)
        if ((TUI_CURSOR < ${#MOD_ORDER[@]} - 1)); then
          TUI_CURSOR=$((TUI_CURSOR + 1))
        fi
        ;;
      $'\x1b[5~')
        TUI_CURSOR=$((TUI_CURSOR - $(tui_module_rows)))
        if ((TUI_CURSOR < 0)); then
          TUI_CURSOR=0
        fi
        ;;
      $'\x1b[6~')
        TUI_CURSOR=$((TUI_CURSOR + $(tui_module_rows)))
        if ((TUI_CURSOR >= ${#MOD_ORDER[@]})); then
          TUI_CURSOR=$((${#MOD_ORDER[@]} - 1))
        fi
        ;;
      ' ')
        mod_toggle "${id}"
        if [[ "${id}" == "php" && "${MOD_SELECTED[php]:-0}" -eq 1 ]]; then
          tui_php_ext_loop
          php_refresh_menu_desc
        fi
        ;;
      m | M)
        mod_cycle_repo "${id}"
        TUI_LOG_LINES+=("repo ${id} -> ${MOD_REPO_MODE[${id}]}")
        ;;
      e | E)
        if [[ "${id}" == "php" ]]; then
          tui_php_ext_loop
          php_refresh_menu_desc
        else
          TUI_LOG_LINES+=("php extensions: select php to open the extension submenu")
        fi
        ;;
      p | P)
        mod_cycle_preset
        TUI_LOG_LINES+=("preset -> ${PRESET_NAME:-defaults}")
        ;;
      a | A)
        mod_select_all
        ;;
      n | N)
        mod_select_none
        ;;
      d | D)
        tui_preview_plan
        ;;
      '' | $'\n' | $'\r')
        tui_restore
        return 0
        ;;
      q | Q)
        tui_restore
        die "Aborted by operator"
        ;;
    esac
    tui_redraw
  done
}

want_tui() {
  case "${MODE_TUI}" in
    yes) return 0 ;;
    no) return 1 ;;
    *)
      if is_tty && [[ "${TERM:-dumb}" != "dumb" ]]; then
        return 0
      fi
      return 1
      ;;
  esac
}

## === SECTION 30: STATE, BACKUP & ROLLBACK LEDGER ===

state_init() {
  RUN_ID="${BOOTSTRAP_RUN_ID:-$(date -u +'%Y%m%dT%H%M%SZ')}"
  RUN_BACKUP_DIR="${BACKUP_DIR}/${RUN_ID}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    DIFF_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bootstrap-ubuntu-diff.XXXXXX")"
    LOG_FILE="${DIFF_DIR}/run.log"
    log_info "DRY-RUN: state/backup writes disabled (diff dir ${DIFF_DIR})"
    return 0
  fi
  if ! mkdir -p "${STATE_DIR}" "${BACKUP_DIR}" "${LOG_DIR}" "${RUN_BACKUP_DIR}/files" "${RUN_BACKUP_DIR}/diffs"; then
    die "Cannot create state/backup/log directories (need root or BOOTSTRAP_* overrides)"
  fi
  LOG_FILE="${LOG_DIR}/${RUN_ID}.log"
  : >>"${LOG_FILE}"
  if [[ ! -f "${STATE_FILE}" ]]; then
    printf '%s\n' '{"schema":1,"runs":[],"modules":{},"files":[]}' >"${STATE_FILE}"
  fi
  log_info "State ledger ${STATE_FILE} run_id=${RUN_ID}"
}

state_write_raw() {
  local content="$1"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  local tmp
  tmp="$(mktemp "${STATE_DIR}/state.XXXXXX")"
  printf '%s\n' "${content}" >"${tmp}"
  mv -f "${tmp}" "${STATE_FILE}"
}

state_read_raw() {
  if [[ -f "${STATE_FILE}" ]]; then
    cat "${STATE_FILE}"
  else
    printf '%s\n' '{"schema":1,"runs":[],"modules":{},"files":[]}'
  fi
}

state_set_module() {
  local id="$1"
  local status="$2"
  MOD_STATUS["${id}"]="${status}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  if have_cmd jq; then
    local tmp now
    now="$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
    tmp="$(mktemp "${STATE_DIR}/state.XXXXXX")"
    jq --arg id "${id}" --arg st "${status}" --arg run "${RUN_ID}" --arg now "${now}" \
      '.modules[$id] = {status:$st, run_id:$run, updated:$now}' \
      "${STATE_FILE}" >"${tmp}"
    mv -f "${tmp}" "${STATE_FILE}"
  else
    local raw
    raw="$(state_read_raw)"
    state_write_raw "${raw}"
    printf '%s=%s\n' "$(json_escape "${id}")" "$(json_escape "${status}")" >>"${STATE_DIR}/modules.env"
    log_warn "jq unavailable; wrote ${id}=${status} to modules.env"
  fi
}

state_get_module() {
  local id="$1"
  if [[ -n "${MOD_STATUS[${id}]:-}" ]]; then
    printf '%s' "${MOD_STATUS[${id}]}"
    return 0
  fi
  if [[ -f "${STATE_FILE}" ]] && have_cmd jq; then
    jq -r --arg id "${id}" '.modules[$id].status // "WAIT"' "${STATE_FILE}"
    return 0
  fi
  printf 'WAIT'
}

state_record_file() {
  local path="$1"
  local backup="$2"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  if have_cmd jq && [[ -f "${STATE_FILE}" ]]; then
    local tmp
    tmp="$(mktemp "${STATE_DIR}/state.XXXXXX")"
    jq --arg path "${path}" --arg backup "${backup}" --arg run "${RUN_ID}" \
      '.files += [{path:$path, backup:$backup, run_id:$run}]' \
      "${STATE_FILE}" >"${tmp}"
    mv -f "${tmp}" "${STATE_FILE}"
  fi
}

backup_file() {
  local path="$1"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: backup ${path}"
    return 0
  fi
  if [[ ! -e "${path}" ]]; then
    return 0
  fi
  mkdir -p "${RUN_BACKUP_DIR}/files"
  local dest="${RUN_BACKUP_DIR}/files${path}"
  mkdir -p "$(dirname "${dest}")"
  cp -a "${path}" "${dest}"
  state_record_file "${path}" "${dest}"
  log_info "Backed up ${path} -> ${dest}"
}

write_file_atomic() {
  local path="$1"
  local mode="$2"
  local tmp_new
  tmp_new="$(mktemp "${TMPDIR:-/tmp}/bootstrap-ubuntu-new.XXXXXX")"
  cat >"${tmp_new}"
  if [[ -f "${path}" ]] && cmp -s "${path}" "${tmp_new}"; then
    log_info "Unchanged ${path} (idempotent skip)"
    rm -f "${tmp_new}"
    return 0
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: write ${path} mode ${mode}"
    if [[ -f "${path}" ]]; then
      diff -u "${path}" "${tmp_new}" || true
    else
      printf 'DRY-RUN: new file %s\n' "${path}"
      cat "${tmp_new}"
    fi
    if [[ -n "${DIFF_DIR}" ]]; then
      local diff_name
      diff_name="$(printf '%s' "${path}" | tr '/' '_')"
      if [[ -f "${path}" ]]; then
        diff -u "${path}" "${tmp_new}" >"${DIFF_DIR}/${diff_name}.diff" || true
      else
        cp "${tmp_new}" "${DIFF_DIR}/${diff_name}.new"
      fi
    fi
    rm -f "${tmp_new}"
    return 0
  fi
  backup_file "${path}"
  mkdir -p "$(dirname "${path}")"
  local tmp_dest
  tmp_dest="$(mktemp "$(dirname "${path}")/.bootstrap-ubuntu.XXXXXX")"
  cat "${tmp_new}" >"${tmp_dest}"
  chmod "${mode}" "${tmp_dest}"
  if [[ -f "${path}" ]]; then
    mkdir -p "${RUN_BACKUP_DIR}/diffs"
    local diff_name
    diff_name="$(printf '%s' "${path}" | tr '/' '_')"
    diff -u "${path}" "${tmp_new}" >"${RUN_BACKUP_DIR}/diffs/${diff_name}.diff" || true
  fi
  mv -f "${tmp_dest}" "${path}"
  rm -f "${tmp_new}"
  log_info "Wrote ${path} mode ${mode}"
}

rollback_run() {
  local ts="$1"
  local src="${BACKUP_DIR}/${ts}/files"
  if [[ ! -d "${src}" ]]; then
    die "No backup tree for timestamp ${ts} under ${BACKUP_DIR}"
  fi
  log_info "Phase ROLLBACK ${ts}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: would restore files from ${src}"
    find "${src}" -type f -print
    return 0
  fi
  require_root_for_mutation
  local file rel dest
  while IFS= read -r file; do
    rel="${file#"${src}"}"
    dest="${rel}"
    mkdir -p "$(dirname "${dest}")"
    if [[ -e "${dest}" ]]; then
      backup_file "${dest}"
    fi
    cp -a "${file}" "${dest}"
    log_info "Restored ${dest}"
  done < <(find "${src}" -type f)
  log_info "Rollback ${ts} complete"
}

export_profile() {
  local path="$1"
  local id selected=""
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]; then
      if [[ -n "${selected}" ]]; then
        selected+=","
      fi
      selected+="${id}"
    fi
  done
  {
    printf 'PROFILE=%s\n' "${PROFILE}"
    printf 'THEME=%s\n' "${THEME}"
    printf 'SELECT=%s\n' "${selected}"
    printf 'PHP_EXT=%s\n' "$(php_ext_selected_csv)"
    printf 'PRESET=%s\n' "${PRESET_NAME}"
    for id in "${MOD_ORDER[@]}"; do
      printf 'REPO_MODE_%s=%s\n' "${id}" "${MOD_REPO_MODE[${id}]:-AUTO}"
    done
  } >"${path}"
  log_info "Exported profile to ${path}"
}

import_profile() {
  local path="$1"
  if [[ ! -f "${path}" ]]; then
    die "Profile not found: ${path}"
  fi
  local line key val resolved
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ -z "${line}" || "${line}" == \#* ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    case "${key}" in
      PROFILE)
        if [[ -n "${val}" ]]; then
          apply_named_profile "${val}"
        fi
        ;;
      THEME)
        THEME="${val}"
        ;;
      SELECT)
        if [[ -n "${val}" ]]; then
          apply_select_csv "${val}"
        fi
        ;;
      PHP_EXT)
        if [[ -n "${val}" ]]; then
          apply_php_ext_csv "${val}"
        fi
        ;;
      PRESET)
        PRESET_NAME="${val}"
        ;;
      REPO_MODE_*)
        local mid="${key#REPO_MODE_}"
        if resolved="$(resolve_module_id "${mid}")"; then
          mid="${resolved}"
        fi
        MOD_REPO_MODE["${mid}"]="${val}"
        ;;
    esac
  done <"${path}"
  log_info "Imported profile from ${path}"
}

## === SECTION 40: REPOSITORY INTELLIGENCE ENGINE ===

mark_apt_dirty() {
  APT_UPDATED=0
}

repo_apt_update() {
  if [[ "${APT_UPDATED}" -eq 1 && "${REFRESH_APT}" -eq 0 ]]; then
    return 0
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: apt-get update"
    APT_UPDATED=1
    return 0
  fi
  log_info "Running apt-get update"
  if ! apt-get update -y; then
    log_error "apt-get update failed"
    return 1
  fi
  APT_UPDATED=1
}

repo_policy_info() {
  local pkg="$1"
  local out installed candidate
  out="$(apt-cache policy "${pkg}" 2>/dev/null || true)"
  installed="$(printf '%s\n' "${out}" | awk '/Installed:/ {print $2; exit}' || true)"
  candidate="$(printf '%s\n' "${out}" | awk '/Candidate:/ {print $2; exit}' || true)"
  [[ -z "${installed}" ]] && installed="(none)"
  [[ -z "${candidate}" ]] && candidate="(none)"
  POLICY_INSTALLED["${pkg}"]="${installed}"
  POLICY_CANDIDATE["${pkg}"]="${candidate}"
  printf 'installed=%s candidate=%s\n' "${POLICY_INSTALLED[${pkg}]}" "${POLICY_CANDIDATE[${pkg}]}"
}

repo_probe_url() {
  local url="$1"
  local timeout="${2:-${PROBE_TIMEOUT}}"
  local attempt
  if [[ "${BOOTSTRAP_FORCE_PROBE_FAIL:-0}" == "1" ]]; then
    return 1
  fi
  if ! have_cmd curl; then
    log_warn "curl missing; cannot probe ${url}"
    return 1
  fi
  for ((attempt = 1; attempt <= PROBE_RETRIES; attempt++)); do
    if curl -fsSIL --max-time "${timeout}" -o /dev/null "${url}"; then
      return 0
    fi
    if curl -fsSL --max-time "${timeout}" -r 0-0 -o /dev/null "${url}"; then
      return 0
    fi
    if ((attempt < PROBE_RETRIES)); then
      sleep 1
    fi
  done
  return 1
}

repo_install_keyring() {
  local name="$1"
  local key_src="$2"
  local dest="${APT_KEYRING_DIR}/${name}.gpg"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: install keyring ${dest} from ${key_src}"
    return 0
  fi
  mkdir -p "${APT_KEYRING_DIR}"
  local tmp raw
  tmp="$(mktemp "${TMPDIR:-/tmp}/bootstrap-key.XXXXXX")"
  raw="$(mktemp "${TMPDIR:-/tmp}/bootstrap-keyraw.XXXXXX")"
  if [[ -f "${key_src}" ]]; then
    cat "${key_src}" >"${raw}"
  else
    curl -fsSL --max-time 20 "${key_src}" -o "${raw}"
  fi
  if grep -q "BEGIN PGP" "${raw}"; then
    gpg --dearmor --yes -o "${tmp}" "${raw}"
  else
    cat "${raw}" >"${tmp}"
  fi
  if have_cmd gpg; then
    gpg --show-keys "${tmp}" >/dev/null 2>&1 || gpg --list-packets "${tmp}" >/dev/null
  fi
  if [[ -f "${dest}" ]] && cmp -s "${tmp}" "${dest}"; then
    log_info "Keyring ${dest} already current"
    rm -f "${tmp}" "${raw}"
    return 0
  fi
  backup_file "${dest}"
  install -m 0644 "${tmp}" "${dest}"
  rm -f "${tmp}" "${raw}"
  log_info "Installed keyring ${dest}"
}

repo_detect_conflict() {
  local name="$1"
  local uris="$2"
  local file
  if [[ ! -d "${APT_SOURCES_DIR}" ]]; then
    return 0
  fi
  for file in "${APT_SOURCES_DIR}"/*; do
    [[ -e "${file}" ]] || continue
    if [[ "$(basename "${file}")" == "${name}.sources" ]]; then
      continue
    fi
    if grep -Fq "${uris}" "${file}" 2>/dev/null; then
      log_warn "Possible repo conflict: ${file} already references ${uris}"
    fi
  done
}

repo_ensure_deb822() {
  local name="$1"
  local uris="$2"
  local suites="$3"
  local components="$4"
  local keyring_url_or_path="$5"
  local arch="$6"
  local sources_path="${APT_SOURCES_DIR}/${name}.sources"
  local release_url="${uris%/}/dists/${suites}/Release"
  local content

  repo_detect_conflict "${name}" "${uris}"

  if have_cmd apt-mark; then
    local held
    held="$(apt-mark showhold 2>/dev/null || true)"
    if [[ -n "${held}" ]]; then
      log_info "Held packages: ${held//$'\n'/ }"
    fi
  fi

  if ! repo_probe_url "${release_url}" "${PROBE_TIMEOUT}"; then
    log_warn "Vendor suite ${suites} not available at ${release_url}; falling back to distro packages"
    MOD_REPO_EFFECTIVE["${name}"]="DISTRO"
    return 2
  fi

  content="$(cat <<EOF
# Managed by bootstrap-ubuntu (${RUN_ID:-pending}). Do not duplicate.
Types: deb
URIs: ${uris}
Suites: ${suites}
Components: ${components}
Architectures: ${arch}
Signed-By: ${APT_KEYRING_DIR}/${name}.gpg
EOF
)"
  repo_install_keyring "${name}" "${keyring_url_or_path}"
  printf '%s\n' "${content}" | write_file_atomic "${sources_path}" "0644"
  mark_apt_dirty
  MOD_REPO_EFFECTIVE["${name}"]="VENDOR"
  return 0
}

port_in_use() {
  local port="$1"
  if have_cmd ss; then
    ss -lnt "( sport = :${port} )" 2>/dev/null | awk 'NR>1 {found=1} END {exit found?0:1}'
    return $?
  fi
  local hex file
  hex="$(printf '%04X' "${port}")"
  for file in /proc/net/tcp /proc/net/tcp6; do
    [[ -r "${file}" ]] || continue
    if awk -v h="${hex}" 'NR>1 {split($2,a,":"); if (toupper(a[2])==h && $4=="0A") found=1} END {exit found?0:1}' "${file}"; then
      return 0
    fi
  done
  return 1
}

pkg_install() {
  repo_apt_update || return 1
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: apt-get install -y --no-install-recommends $(join_args "$@")"
    return 0
  fi
  apt-get install -y --no-install-recommends "$@" || return 1
}

unit_file_exists() {
  local unit="$1"
  local path
  for path in \
    "/etc/systemd/system/${unit}.service" \
    "/lib/systemd/system/${unit}.service" \
    "/usr/lib/systemd/system/${unit}.service"; do
    if [[ -f "${path}" ]]; then
      return 0
    fi
  done
  return 1
}

enable_unit() {
  local unit="$1"
  if [[ "${unit}" == "plexmediaserver" ]] && ! unit_file_exists plexmediaserver \
    && [[ -f /usr/lib/plexmediaserver/lib/plexmediaserver.service ]]; then
    install -m 0644 /usr/lib/plexmediaserver/lib/plexmediaserver.service \
      /etc/systemd/system/plexmediaserver.service
  fi
  if have_cmd systemctl; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  if ! unit_file_exists "${unit}"; then
    module_fail "systemd unit ${unit}.service does not exist after package install"
    return 1
  fi
  if ! systemctl enable --now "${unit}"; then
    module_fail "failed to enable or start ${unit}.service"
    return 1
  fi
}

run_cmd() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: $(join_args "$@")"
    return 0
  fi
  log_info "+ $(join_args "$@")"
  "$@"
}

run_as_target() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN as ${TARGET_USER}: $(join_args "$@")"
    return 0
  fi
  if [[ "$(id -un)" == "${TARGET_USER}" ]]; then
    "$@"
  else
    sudo -u "${TARGET_USER}" -H -- "$@"
  fi
}

## === SECTION 50: MODULE REGISTRY & DISPATCHER ===

register_module() {
  local id="$1"
  local title="$2"
  local desc="$3"
  local default_on="$4"
  local probe_fn="$5"
  local plan_fn="$6"
  local apply_fn="$7"
  local verify_fn="$8"
  local category="${9:-custom}"
  local existing=0
  local cur
  for cur in "${MOD_ORDER[@]}"; do
    if [[ "${cur}" == "${id}" ]]; then
      existing=1
      break
    fi
  done
  if [[ "${existing}" -eq 0 ]]; then
    MOD_ORDER+=("${id}")
  fi
  MOD_TITLE["${id}"]="${title}"
  MOD_DESC["${id}"]="${desc}"
  MOD_DEFAULT["${id}"]="${default_on}"
  MOD_SELECTED["${id}"]="${default_on}"
  MOD_REPO_MODE["${id}"]="${MOD_REPO_MODE[${id}]:-AUTO}"
  MOD_PRESET["${id}"]="${MOD_PRESET[${id}]:-}"
  MOD_STATUS["${id}"]="WAIT"
  MOD_PROBE["${id}"]="${probe_fn}"
  MOD_PLAN["${id}"]="${plan_fn}"
  MOD_APPLY["${id}"]="${apply_fn}"
  MOD_VERIFY["${id}"]="${verify_fn}"
  MOD_REPO_EFFECTIVE["${id}"]="AUTO"
  MOD_CAT["${id}"]="${category}"
  MOD_KIND["${id}"]="custom"
}

split_words() {
  local text="$1"
  local -a words=()
  local old_ifs="${IFS}"
  IFS=' '
  # shellcheck disable=SC2206
  words=(${text})
  IFS="${old_ifs}"
  printf '%s\n' "${words[@]}"
}

probe_pkg_module() {
  local id="$1"
  local pkg info
  MOD_STATUS["${id}"]="PROBE"
  while IFS= read -r pkg; do
    [[ -z "${pkg}" ]] && continue
    info="$(repo_policy_info "${pkg}")"
    log_info "${id} ${pkg}: ${info}"
  done < <(split_words "${MOD_PKGS[${id}]:-}")
}

plan_pkg_module() {
  local id="$1"
  plan_add "${id}: install ${MOD_PKGS[${id}]:-}"
  if [[ -n "${MOD_SVCS[${id}]:-}" ]]; then
    plan_add "${id}: enable services ${MOD_SVCS[${id}]}"
  fi
}

apply_pkg_module() {
  local id="$1"
  local -a pkgs=()
  local -a svcs=()
  local item
  while IFS= read -r item; do
    [[ -z "${item}" ]] && continue
    pkgs+=("${item}")
  done < <(split_words "${MOD_PKGS[${id}]:-}")
  if ((${#pkgs[@]} > 0)); then
    preseed_pkg_module "${pkgs[@]}"
    pkg_install "${pkgs[@]}"
  fi
  while IFS= read -r item; do
    [[ -z "${item}" ]] && continue
    svcs+=("${item}")
  done < <(split_words "${MOD_SVCS[${id}]:-}")
  for item in "${svcs[@]}"; do
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log_info "DRY-RUN: systemctl enable --now ${item}"
    else
      systemctl enable --now "${item}" || log_warn "Could not enable ${item}"
    fi
  done
}

verify_pkg_module() {
  local id="$1"
  local pkg
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify ${id}"
    return 0
  fi
  while IFS= read -r pkg; do
    [[ -z "${pkg}" ]] && continue
    dpkg -s "${pkg}" >/dev/null 2>&1
    return $?
  done < <(split_words "${MOD_PKGS[${id}]:-}")
  return 0
}

preseed_pkg_module() {
  local pkg
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  if ! have_cmd debconf-set-selections; then
    return 0
  fi
  for pkg in "$@"; do
    case "${pkg}" in
      postfix)
        printf '%s\n' \
          "postfix postfix/main_mailer_type select Internet Site" \
          "postfix postfix/mailname string ${HOST_NAME:-localhost}" \
          | debconf-set-selections
        ;;
      slapd)
        printf '%s\n' \
          "slapd slapd/no_configuration boolean false" \
          "slapd slapd/domain string ${HOST_NAME:-localdomain}" \
          "slapd shared/organization string bootstrap-ubuntu" \
          "slapd slapd/password1 password bootstrap-ubuntu" \
          "slapd slapd/password2 password bootstrap-ubuntu" \
          | debconf-set-selections
        ;;
    esac
  done
}

register_pkg_module() {
  local id="$1"
  local title="$2"
  local desc="$3"
  local default_on="$4"
  local category="$5"
  local packages="$6"
  local services="${7:-}"
  register_module "${id}" "${title}" "${desc}" "${default_on}" \
    probe_pkg_module plan_pkg_module apply_pkg_module verify_pkg_module "${category}"
  MOD_KIND["${id}"]="pkg"
  MOD_PKGS["${id}"]="${packages}"
  MOD_SVCS["${id}"]="${services}"
}

module_invoke() {
  local id="$1"
  local phase="$2"
  local fn=""
  if [[ "${MOD_KIND[${id}]:-custom}" == "pkg" ]]; then
    case "${phase}" in
      probe) probe_pkg_module "${id}" ;;
      plan) plan_pkg_module "${id}" ;;
      apply) apply_pkg_module "${id}" ;;
      verify) verify_pkg_module "${id}" ;;
      *) die "Unknown dispatch phase ${phase}" ;;
    esac
    return $?
  fi
  case "${phase}" in
    probe) fn="${MOD_PROBE[${id}]}" ;;
    plan) fn="${MOD_PLAN[${id}]}" ;;
    apply) fn="${MOD_APPLY[${id}]}" ;;
    verify) fn="${MOD_VERIFY[${id}]}" ;;
    *) die "Unknown dispatch phase ${phase}" ;;
  esac
  CURRENT_MODULE="${id}"
  "${fn}"
}

plan_add() {
  PLAN_LINES+=("$*")
}

# --- base ---

probe_base() {
  MOD_STATUS[base]="PROBE"
  repo_policy_info "ufw" >/dev/null || true
  repo_policy_info "fail2ban" >/dev/null || true
  if port_in_use "${SSH_PORT}"; then
    log_info "SSH port ${SSH_PORT} is listening"
  else
    log_warn "SSH port ${SSH_PORT} does not appear to be listening"
  fi
}

plan_base() {
  plan_add "base: install ca-certificates curl gnupg jq unzip ufw fail2ban unattended-upgrades"
  plan_add "base: ufw allow ${SSH_PORT}/tcp then enable ufw"
  plan_add "base: enable fail2ban sshd jail and unattended-upgrades"
}

apply_base() {
  pkg_install ca-certificates curl gnupg jq unzip ufw fail2ban unattended-upgrades
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: ufw allow ${SSH_PORT}/tcp"
    log_info "DRY-RUN: verify SSH allow before ufw --force enable"
    log_info "DRY-RUN: write fail2ban jail and unattended-upgrades periodic config"
    return 0
  fi
  ufw allow "${SSH_PORT}/tcp" comment "bootstrap-ubuntu ssh" || true
  if ! ufw status | grep -Eq "(${SSH_PORT}/tcp|${SSH_PORT}).*ALLOW" && ! ufw show added | grep -q "${SSH_PORT}"; then
    module_fail "Refusing to enable ufw: SSH port ${SSH_PORT} is not allowed"
    return 1
  fi
  if ! ufw --force enable; then
    module_fail "ufw --force enable failed"
    return 1
  fi
  if ! ufw status | grep -q "Status: active"; then
    module_fail "ufw failed to become active"
    return 1
  fi
  printf '%s\n' "[sshd]
enabled = true
port = ${SSH_PORT}
" | write_file_atomic "/etc/fail2ban/jail.d/bootstrap-sshd.local" "0644"
  printf '%s\n' 'APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
' | write_file_atomic "/etc/apt/apt.conf.d/20auto-upgrades" "0644"
  run_cmd systemctl enable --now fail2ban
  run_cmd systemctl enable --now unattended-upgrades || true
}

verify_base() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify base"
    return 0
  fi
  have_cmd ufw
  have_cmd fail2ban-client
  ufw status | grep -q "Status: active"
}

# --- python ---

python_version_from_bin() {
  local bin="$1"
  local out=""
  [[ -n "${bin}" && -x "${bin}" ]] || return 1
  out="$("${bin}" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null || true)"
  [[ "${out}" =~ ^3\.[0-9]+\.[0-9]+$ ]] || return 1
  printf '%s' "${out}"
}

python_system_bin() {
  if [[ -x /usr/bin/python3 ]]; then
    printf '%s' /usr/bin/python3
    return 0
  fi
  if have_cmd python3; then
    command -v python3
    return 0
  fi
  if have_cmd python; then
    command -v python
    return 0
  fi
  return 1
}

python_system_version() {
  local bin=""
  bin="$(python_system_bin || true)"
  [[ -n "${bin}" ]] || return 1
  python_version_from_bin "${bin}"
}

python_minor_of() {
  local full="$1"
  if [[ "${full}" =~ ^(3\.[0-9]+) ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

python_version_bin() {
  local minor="$1"
  local cand=""
  local sys=""
  if [[ -x "/usr/bin/python${minor}" ]]; then
    printf '%s' "/usr/bin/python${minor}"
    return 0
  fi
  if have_cmd "python${minor}"; then
    command -v "python${minor}"
    return 0
  fi
  if [[ -n "${TARGET_HOME}" && -x "${TARGET_HOME}/.local/bin/python${minor}" ]]; then
    printf '%s' "${TARGET_HOME}/.local/bin/python${minor}"
    return 0
  fi
  if [[ -n "${TARGET_HOME}" && -d "${TARGET_HOME}/.pyenv/versions" ]]; then
    for cand in "${TARGET_HOME}/.pyenv/versions/${minor}."*/bin/python; do
      [[ -x "${cand}" ]] || continue
      printf '%s' "${cand}"
      return 0
    done
  fi
  sys="$(python_system_version || true)"
  if [[ -n "${sys}" && "$(python_minor_of "${sys}")" == "${minor}" ]]; then
    python_system_bin
    return 0
  fi
  return 1
}

python_refresh_installed_versions() {
  local minor=""
  local bin=""
  local ver=""
  PY_VER_INSTALLED=()
  for minor in "${PY_VER_ORDER[@]}"; do
    bin="$(python_version_bin "${minor}" || true)"
    if [[ -n "${bin}" ]]; then
      ver="$(python_version_from_bin "${bin}" || true)"
      if [[ -n "${ver}" ]]; then
        PY_VER_INSTALLED["${minor}"]="${ver}"
      fi
    fi
  done
}

python_apt_has_pkg() {
  local pkg="$1"
  local cand=""
  cand="$(apt-cache policy "${pkg}" 2>/dev/null | awk '/Candidate:/ {print $2; exit}' || true)"
  [[ -n "${cand}" && "${cand}" != "(none)" ]]
}

python_discover_releases() {
  local html=""
  local token=""
  local minor=""
  local patch=""
  local -a found=()
  local item=""
  PY_VER_ORDER=()
  PY_VER_LATEST=()
  if have_cmd curl; then
    html="$(curl -fsSL --max-time 20 https://www.python.org/downloads/ 2>/dev/null || true)"
  fi
  if [[ -n "${html}" ]]; then
    while IFS= read -r token; do
      [[ -z "${token}" ]] && continue
      minor="${token#python}"
      if [[ "${html}" == *"development versions of Python ${minor}"* ]]; then
        continue
      fi
      if [[ "${html}" == *"${minor}</span>"*"pre-release"* ]]; then
        continue
      fi
      for item in "${found[@]}"; do
        [[ "${item}" == "${minor}" ]] && continue 2
      done
      found+=("${minor}")
    done < <(printf '%s\n' "${html}" | grep -oE 'downloads/latest/python3\.[0-9]+' | sed 's#.*/##')
  fi
  for minor in "${found[@]}"; do
    PY_VER_ORDER+=("${minor}")
    patch="$(printf '%s\n' "${html}" | grep -oE "Python ${minor}\.[0-9]+" | head -n 1 | awk '{print $2}' || true)"
    if [[ -n "${patch}" ]]; then
      PY_VER_LATEST["${minor}"]="${patch}"
    else
      PY_VER_LATEST["${minor}"]="${minor}"
    fi
    if ((${#PY_VER_ORDER[@]} == 3)); then
      break
    fi
  done
  if ((${#PY_VER_ORDER[@]} == 0)); then
    log_warn "Could not read current Python releases from python.org"
  fi
}

python_add_installed_minors() {
  local sys=""
  local minor=""
  local bin=""
  sys="$(python_system_version || true)"
  if [[ -n "${sys}" ]]; then
    minor="$(python_minor_of "${sys}")"
    python_ensure_minor_listed "${minor}" "${sys}"
  fi
  for bin in /usr/bin/python3.[0-9] /usr/bin/python3.[0-9][0-9]; do
    [[ -x "${bin}" ]] || continue
    minor="${bin##*/python}"
    python_ensure_minor_listed "${minor}" "$(python_version_from_bin "${bin}" || true)"
  done
}

python_ensure_minor_listed() {
  local minor="$1"
  local ver="${2:-}"
  local item=""
  [[ "${minor}" =~ ^3\.[0-9]+$ ]] || return 0
  for item in "${PY_VER_ORDER[@]}"; do
    if [[ "${item}" == "${minor}" ]]; then
      if [[ -n "${ver}" && -z "${PY_VER_LATEST[${minor}]:-}" ]]; then
        PY_VER_LATEST["${minor}"]="${ver}"
      fi
      return 0
    fi
  done
  PY_VER_ORDER+=("${minor}")
  if [[ -n "${ver}" ]]; then
    PY_VER_LATEST["${minor}"]="${ver}"
  else
    PY_VER_LATEST["${minor}"]="${minor}"
  fi
}

python_version_desc() {
  local minor="$1"
  local installed="${PY_VER_INSTALLED[${minor}]:-}"
  local latest="${PY_VER_LATEST[${minor}]:-${minor}}"
  if [[ -n "${installed}" ]]; then
    printf 'installed Python %s' "${installed}"
  else
    printf 'available Python %s' "${latest}"
  fi
}

probe_python_version() {
  local id="${CURRENT_MODULE}"
  local minor="${id#python}"
  MOD_STATUS["${id}"]="PROBE"
  log_info "${id}: $(python_version_desc "${minor}")"
  if python_apt_has_pkg "python${minor}"; then
    repo_policy_info "python${minor}" >/dev/null || true
  else
    log_info "${id}: distro package python${minor} is unavailable; install will use uv"
  fi
}

plan_python_version() {
  local id="${CURRENT_MODULE}"
  local minor="${id#python}"
  local latest="${PY_VER_LATEST[${minor}]:-${minor}}"
  if python_apt_has_pkg "python${minor}"; then
    plan_add "${id}: install distro python${minor} ${latest}"
  else
    plan_add "${id}: install Python ${latest} with uv for ${TARGET_USER}"
  fi
  if [[ -n "${PY_VER_INSTALLED[${minor}]:-}" ]]; then
    plan_add "${id}: already installed Python ${PY_VER_INSTALLED[${minor}]}"
  fi
}

python_ensure_uv() {
  local uv_bin=""
  if [[ -x "${TARGET_HOME}/.local/bin/uv" ]]; then
    printf '%s' "${TARGET_HOME}/.local/bin/uv"
    return 0
  fi
  if have_cmd uv; then
    command -v uv
    return 0
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: install uv for ${TARGET_USER} before Python version install"
    printf '%s' "${TARGET_HOME}/.local/bin/uv"
    return 0
  fi
  local installer
  installer="$(mktemp "${TMPDIR:-/tmp}/uv-install.XXXXXX")"
  curl -fsSL "https://astral.sh/uv/install.sh" -o "${installer}"
  chmod 0755 "${installer}"
  chown "${TARGET_USER}:${TARGET_GROUP}" "${installer}" || true
  run_as_target env UV_INSTALL_DIR="${TARGET_HOME}/.local/bin" sh "${installer}"
  rm -f "${installer}"
  uv_bin="${TARGET_HOME}/.local/bin/uv"
  [[ -x "${uv_bin}" ]]
  printf '%s' "${uv_bin}"
}

apply_python_version() {
  local id="${CURRENT_MODULE}"
  local minor="${id#python}"
  local latest="${PY_VER_LATEST[${minor}]:-${minor}}"
  local sys=""
  local uv_bin=""
  local -a pkgs=()
  if python_apt_has_pkg "python${minor}"; then
    pkgs=("python${minor}")
    if python_apt_has_pkg "python${minor}-venv"; then
      pkgs+=("python${minor}-venv")
    fi
    if python_apt_has_pkg "python${minor}-dev"; then
      pkgs+=("python${minor}-dev")
    fi
    sys="$(python_system_version || true)"
    if [[ -n "${sys}" && "$(python_minor_of "${sys}")" == "${minor}" ]] && python_apt_has_pkg python-is-python3; then
      pkgs+=(python-is-python3)
    fi
    pkg_install "${pkgs[@]}"
  else
    uv_bin="$(python_ensure_uv)"
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log_info "DRY-RUN: ${uv_bin} python install ${latest}"
      return 0
    fi
    run_as_target "${uv_bin}" python install "${latest}"
  fi
}

verify_python_version() {
  local id="${CURRENT_MODULE}"
  local minor="${id#python}"
  local bin=""
  local ver=""
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify ${id}"
    return 0
  fi
  bin="$(python_version_bin "${minor}")"
  ver="$(python_version_from_bin "${bin}")"
  [[ "$(python_minor_of "${ver}")" == "${minor}" ]]
}

python_place_version_rows() {
  local id=""
  local -a rebuilt=()
  local placed=0
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${id}" == python3.* ]]; then
      continue
    fi
    rebuilt+=("${id}")
    if [[ "${id}" == "python" ]]; then
      for ver in "${PY_VER_ORDER[@]}"; do
        rebuilt+=("python${ver}")
      done
      placed=1
    fi
  done
  if [[ "${placed}" -eq 1 ]]; then
    MOD_ORDER=("${rebuilt[@]}")
  fi
}

python_register_versions() {
  local minor=""
  local id=""
  local sys=""
  if [[ "${PY_VERSIONS_READY}" -eq 1 ]]; then
    python_refresh_installed_versions
    return 0
  fi
  python_discover_releases
  python_add_installed_minors
  python_refresh_installed_versions
  for minor in "${PY_VER_ORDER[@]}"; do
    id="python${minor}"
    register_module "${id}" "Python ${minor}" "$(python_version_desc "${minor}")" 0 \
      probe_python_version plan_python_version apply_python_version verify_python_version "languages"
  done
  python_place_version_rows
  sys="$(python_system_version || true)"
  if [[ -n "${sys}" ]]; then
    MOD_DESC[python]="toolchain; system Python ${sys}"
    if ! have_cmd python; then
      MOD_DESC[python]="toolchain; system Python ${sys}; python command missing"
    fi
  else
    MOD_DESC[python]="toolchain; system Python not installed"
  fi
  PY_VERSIONS_READY=1
  local offered=""
  for minor in "${PY_VER_ORDER[@]}"; do
    if [[ -n "${offered}" ]]; then
      offered+=","
    fi
    offered+="${minor}"
  done
  log_info "Python versions offered: ${offered}"
}

probe_python() {
  local sys=""
  MOD_STATUS[python]="PROBE"
  repo_policy_info "python3-venv" >/dev/null || true
  repo_policy_info "python3-dev" >/dev/null || true
  if sys="$(python_system_version || true)" && [[ -n "${sys}" ]]; then
    log_info "python: system interpreter ${sys}"
  else
    log_warn "python: no system python or python3 interpreter found"
  fi
}

plan_python() {
  plan_add "python: install build-essential python3-venv python3-dev pkg-config git"
  plan_add "python: install uv and pyenv into ${TARGET_HOME} owned by ${TARGET_USER} (never sudo pip)"
}

apply_python() {
  pkg_install build-essential python3-venv python3-dev pkg-config git curl ca-certificates
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: install or update uv for ${TARGET_USER} via official installer into ${TARGET_HOME}"
    log_info "DRY-RUN: clone or fast-forward pyenv in ${TARGET_HOME}/.pyenv"
    return 0
  fi
  local installer
  installer="$(mktemp "${TMPDIR:-/tmp}/uv-install.XXXXXX")"
  curl -fsSL "https://astral.sh/uv/install.sh" -o "${installer}"
  chmod 0755 "${installer}"
  chown "${TARGET_USER}:${TARGET_GROUP}" "${installer}" || true
  run_as_target env UV_INSTALL_DIR="${TARGET_HOME}/.local/bin" sh "${installer}"
  rm -f "${installer}"
  if [[ ! -d "${TARGET_HOME}/.pyenv" ]]; then
    run_as_target git clone --depth 1 https://github.com/pyenv/pyenv.git "${TARGET_HOME}/.pyenv"
  else
    run_as_target git -C "${TARGET_HOME}/.pyenv" pull --ff-only || \
      log_warn "pyenv update skipped; existing checkout kept"
  fi
  local bashrc="${TARGET_HOME}/.bashrc"
  if [[ -f "${bashrc}" ]] && ! grep -q 'bootstrap-ubuntu pyenv' "${bashrc}"; then
    backup_file "${bashrc}"
    {
      cat "${bashrc}"
      printf '\n# bootstrap-ubuntu pyenv\n'
      printf 'export PYENV_ROOT="%s/.pyenv"\n' "${TARGET_HOME}"
      # Literal PATH snippet written into the target user's bashrc.
      # shellcheck disable=SC2016
      printf 'command -v pyenv >/dev/null || export PATH="%s"\n' '$PYENV_ROOT/bin:$PATH'
    } | write_file_atomic "${bashrc}" "0644"
    chown "${TARGET_USER}:${TARGET_GROUP}" "${bashrc}" || true
  fi
}

verify_python() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify python"
    return 0
  fi
  have_cmd python3
  python3 -m venv --help >/dev/null
  [[ -x "${TARGET_HOME}/.local/bin/uv" || -d "${TARGET_HOME}/.pyenv" ]]
}

# --- nginx ---

nginx_vendor_or_distro() {
  local mode="${MOD_REPO_MODE[nginx]:-AUTO}"
  if [[ "${mode}" == "DISTRO" ]]; then
    MOD_REPO_EFFECTIVE[nginx]="DISTRO"
    return 0
  fi
  local rc=0
  repo_ensure_deb822 "nginx" "https://nginx.org/packages/ubuntu" "${OS_CODENAME}" "nginx" \
    "https://nginx.org/keys/nginx_signing.key" "${OS_ARCH}" || rc=$?
  if [[ "${rc}" -eq 2 ]]; then
    if [[ "${mode}" == "VENDOR" ]]; then
      module_fail "nginx vendor repo requested but suite ${OS_CODENAME} is unavailable"
      return 1
    fi
    log_warn "nginx: using distro package"
    MOD_REPO_EFFECTIVE[nginx]="DISTRO"
  elif [[ "${rc}" -ne 0 ]]; then
    return "${rc}"
  fi
}

probe_nginx() {
  MOD_STATUS[nginx]="PROBE"
  local mode="${MOD_REPO_MODE[nginx]:-AUTO}"
  if [[ "${mode}" == "DISTRO" ]]; then
    log_info "nginx repo mode DISTRO"
    MOD_REPO_EFFECTIVE[nginx]="DISTRO"
  else
    local release="https://nginx.org/packages/ubuntu/dists/${OS_CODENAME}/Release"
    if repo_probe_url "${release}" "${PROBE_TIMEOUT}"; then
      log_info "nginx vendor suite ${OS_CODENAME} is reachable"
      MOD_REPO_EFFECTIVE[nginx]="VENDOR"
    else
      log_warn "nginx vendor suite ${OS_CODENAME} missing; AUTO will fall back to distro"
      MOD_REPO_EFFECTIVE[nginx]="DISTRO"
      if [[ "${mode}" == "VENDOR" ]]; then
        log_error "VENDOR mode set but nginx suite is unavailable"
      fi
    fi
  fi
  if port_in_use 80; then
    log_warn "Port 80 already in use"
  fi
  repo_policy_info "nginx" >/dev/null || true
}

plan_nginx() {
  plan_add "nginx: repo mode ${MOD_REPO_MODE[nginx]:-AUTO} effective ${MOD_REPO_EFFECTIVE[nginx]:-AUTO}"
  plan_add "nginx: install nginx, drop /etc/nginx/conf.d/bootstrap-hardening.conf, nginx -t then reload"
}

apply_nginx() {
  nginx_vendor_or_distro
  repo_apt_update
  pkg_install nginx
  printf '%s\n' '# Managed by bootstrap-ubuntu
server_tokens off;
add_header X-Frame-Options SAMEORIGIN always;
add_header X-Content-Type-Options nosniff always;
add_header Referrer-Policy no-referrer-when-downgrade always;
' | write_file_atomic "/etc/nginx/conf.d/bootstrap-hardening.conf" "0644"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: nginx -t && systemctl reload nginx"
    return 0
  fi
  nginx -t
  systemctl enable nginx
  systemctl reload nginx || systemctl restart nginx
}

verify_nginx() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify nginx"
    return 0
  fi
  nginx -t
  systemctl is-active --quiet nginx
}

# --- mysql / mariadb replacement ---

declare -gA PKG_INSTALLED=()
PKG_CACHE_READY=0

load_installed_pkg_cache() {
  local pkg status
  PKG_INSTALLED=()
  while IFS=$'\t' read -r pkg status; do
    [[ -z "${pkg}" ]] && continue
    if [[ "${status}" == "install ok installed" ]]; then
      PKG_INSTALLED["${pkg}"]=1
    fi
  done < <(dpkg-query -W -f='${Package}\t${Status}\n' 2>/dev/null || true)
  PKG_CACHE_READY=1
}

pkg_is_installed() {
  local status
  if [[ "${PKG_CACHE_READY}" -eq 1 ]]; then
    [[ "${PKG_INSTALLED[$1]:-0}" -eq 1 ]]
    return $?
  fi
  status="$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null || true)"
  [[ "${status}" == "install ok installed" ]]
}

mysql_server_installed() {
  pkg_is_installed mysql-server \
    || pkg_is_installed mysql-server-8.0 \
    || pkg_is_installed mysql-server-8.4 \
    || pkg_is_installed mysql-server-core \
    || pkg_is_installed mysql-server-core-8.0
}

mariadb_server_installed() {
  pkg_is_installed mariadb-server || pkg_is_installed mariadb-server-core
}

prepare_empty_checklist() {
  local minor=""
  load_installed_pkg_cache
  python_register_versions
  python_refresh_installed_versions
  for minor in "${PY_VER_ORDER[@]}"; do
    MOD_DESC["python${minor}"]="$(python_version_desc "${minor}")"
  done
  mod_select_none
  php_ext_init_defaults
  php_ensure_catalog
  php_refresh_menu_desc
  log_info "Checklist starts empty; use --profile or Space to select modules"
  log_info "Unchecked modules are left installed"
}

module_selected() {
  local id="$1"
  [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]
}

db_replacement_warning() {
  local want_mysql=0
  local want_mariadb=0
  DB_REPLACE_REASON=""
  if module_selected mysql; then
    want_mysql=1
  fi
  if module_selected mariadb || module_selected nextcloud; then
    want_mariadb=1
  fi
  if [[ "${want_mysql}" -eq 1 && "${want_mariadb}" -eq 1 ]]; then
    DB_REPLACE_REASON="MySQL and MariaDB are both selected. On Ubuntu 24.04 and 26.04 those packages replace each other, and the later install wins."
    return 0
  fi
  if [[ "${want_mysql}" -eq 1 ]] && mariadb_server_installed; then
    DB_REPLACE_REASON="MariaDB is installed. Selecting MySQL removes the MariaDB server packages and switches mysql.service / mysqld.service to MySQL."
    return 0
  fi
  if [[ "${want_mariadb}" -eq 1 ]] && mysql_server_installed; then
    DB_REPLACE_REASON="MySQL is installed. Selecting MariaDB or Nextcloud removes the MySQL server packages and switches mysql.service / mysqld.service to MariaDB."
    return 0
  fi
  return 1
}

db_replace_color() {
  DB_REPLACE_RED=""
  DB_REPLACE_RESET=""
  if [[ -z "${NO_COLOR:-}" && "${THEME}" != "mono" && ( "${HAS_COLOR}" -eq 1 || -t 1 ) ]]; then
    DB_REPLACE_RED=$'\033[1;31m'
    DB_REPLACE_RESET=$'\033[0m'
  fi
}

print_db_replacement_warning() {
  db_replace_color
  printf '\n%sWARNING: %s%s\n' "${DB_REPLACE_RED}" "${DB_REPLACE_REASON}" "${DB_REPLACE_RESET}"
  printf '%sThis replacement can take the current database offline. Back up data before continuing.%s\n' "${DB_REPLACE_RED}" "${DB_REPLACE_RESET}"
}

confirm_db_replacement() {
  if ! db_replacement_warning; then
    return 0
  fi
  print_db_replacement_warning
  log_warn "${DB_REPLACE_REASON}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: replacement warning only; no packages will be changed"
    return 0
  fi
  if [[ "${ASSUME_REPLACE_DB}" -eq 1 ]]; then
    log_warn "Database replacement confirmed with --replace-db"
    return 0
  fi
  if is_tty; then
    local ans=""
    db_replace_color
    printf '%sType REPLACE to remove the other database server and continue: %s' "${DB_REPLACE_RED}" "${DB_REPLACE_RESET}"
    read -r ans || true
    if [[ "${ans}" == "REPLACE" ]]; then
      return 0
    fi
    die "Aborted: database replacement was not confirmed"
  fi
  die "Database replacement requires confirmation: re-run with --replace-db, or type REPLACE on a TTY"
}

# --- mysql ---

mysql_buffer_pool_mb() {
  local pool
  pool=$((MEM_TOTAL_MB / 4))
  if ((pool < 128)); then
    pool=128
  fi
  if ((pool > 2048)); then
    pool=2048
  fi
  printf '%s' "${pool}"
}

probe_mysql() {
  MOD_STATUS[mysql]="PROBE"
  repo_policy_info "mysql-server" >/dev/null || true
  if port_in_use 3306; then
    log_warn "Port 3306 already in use"
  fi
}

plan_mysql() {
  local pool
  pool="$(mysql_buffer_pool_mb)"
  plan_add "mysql: install mysql-server"
  plan_add "mysql: write /etc/mysql/conf.d/z-bootstrap.cnf utf8mb4 innodb_buffer_pool_size=${pool}M"
}

apply_mysql() {
  pkg_install mysql-server
  local pool
  pool="$(mysql_buffer_pool_mb)"
  printf '%s\n' "# Managed by bootstrap-ubuntu
[mysqld]
character-set-server = utf8mb4
collation-server = utf8mb4_unicode_ci
innodb_buffer_pool_size = ${pool}M
innodb_log_file_size = 128M
max_connections = 100
skip_name_resolve = ON
" | write_file_atomic "/etc/mysql/conf.d/z-bootstrap.cnf" "0644"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: systemctl enable --now mysql && mysqladmin ping"
    return 0
  fi
  systemctl enable --now mysql
}

verify_mysql() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify mysql"
    return 0
  fi
  systemctl is-active --quiet mysql
  mysqladmin ping --silent
}

# --- docker ---

docker_vendor_or_distro() {
  local mode="${MOD_REPO_MODE[docker]:-AUTO}"
  if [[ "${mode}" == "DISTRO" ]]; then
    MOD_REPO_EFFECTIVE[docker]="DISTRO"
    return 0
  fi
  local rc=0
  repo_ensure_deb822 "docker" "https://download.docker.com/linux/ubuntu" "${OS_CODENAME}" "stable" \
    "https://download.docker.com/linux/ubuntu/gpg" "${OS_ARCH}" || rc=$?
  if [[ "${rc}" -eq 2 ]]; then
    if [[ "${mode}" == "VENDOR" ]]; then
      module_fail "docker vendor repo requested but suite ${OS_CODENAME} is unavailable"
      return 1
    fi
    log_warn "docker: using distro packages docker.io"
    MOD_REPO_EFFECTIVE[docker]="DISTRO"
  elif [[ "${rc}" -ne 0 ]]; then
    return "${rc}"
  fi
}

probe_docker() {
  MOD_STATUS[docker]="PROBE"
  local mode="${MOD_REPO_MODE[docker]:-AUTO}"
  if [[ "${mode}" == "DISTRO" ]]; then
    MOD_REPO_EFFECTIVE[docker]="DISTRO"
    log_info "docker repo mode DISTRO"
  else
    local release="https://download.docker.com/linux/ubuntu/dists/${OS_CODENAME}/Release"
    if repo_probe_url "${release}" "${PROBE_TIMEOUT}"; then
      log_info "docker vendor suite ${OS_CODENAME} is reachable"
      MOD_REPO_EFFECTIVE[docker]="VENDOR"
    else
      log_warn "docker vendor suite ${OS_CODENAME} missing; AUTO will fall back to distro"
      MOD_REPO_EFFECTIVE[docker]="DISTRO"
    fi
  fi
  repo_policy_info "docker-ce" >/dev/null || true
}

plan_docker() {
  plan_add "docker: repo mode ${MOD_REPO_MODE[docker]:-AUTO} effective ${MOD_REPO_EFFECTIVE[docker]:-AUTO}"
  plan_add "docker: install engine + compose, add ${TARGET_USER} to docker group, daemon log rotation"
}

apply_docker() {
  docker_vendor_or_distro
  repo_apt_update
  if [[ "${MOD_REPO_EFFECTIVE[docker]}" == "DISTRO" ]]; then
    pkg_install docker.io docker-compose-v2 || return 1
  else
    pkg_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || return 1
  fi
  local daemon_json="/etc/docker/daemon.json"
  local desired
  desired="$(cat <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
EOF
)"
  if [[ -f "${daemon_json}" ]] && have_cmd jq; then
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log_info "DRY-RUN: merge docker log rotation into ${daemon_json}"
    else
      local merged
      merged="$(jq '. + {"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}' "${daemon_json}")"
      printf '%s\n' "${merged}" | write_file_atomic "${daemon_json}" "0644"
    fi
  else
    printf '%s\n' "${desired}" | write_file_atomic "${daemon_json}" "0644"
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: usermod -aG docker ${TARGET_USER}"
    log_info "DRY-RUN: systemctl enable --now docker"
    return 0
  fi
  if [[ "${TARGET_USER}" != "root" ]]; then
    if ! id -nG "${TARGET_USER}" | grep -qw docker; then
      usermod -aG docker "${TARGET_USER}"
    fi
  fi
  enable_unit docker || return 1
}

verify_docker() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify docker"
    return 0
  fi
  systemctl is-active --quiet docker
  docker info >/dev/null
}

# --- ops ---

probe_ops() {
  MOD_STATUS[ops]="PROBE"
  if [[ -d /etc/logrotate.d ]]; then
    log_info "logrotate.d present"
  else
    log_warn "logrotate.d missing"
  fi
}

plan_ops() {
  plan_add "ops: write /etc/systemd/journald.conf.d/bootstrap.conf SystemMaxUse=200M"
  plan_add "ops: verify logrotate and emit post-run summary"
}

apply_ops() {
  printf '%s\n' "# Managed by bootstrap-ubuntu
[Journal]
SystemMaxUse=200M
RuntimeMaxUse=100M
" | write_file_atomic "/etc/systemd/journald.conf.d/bootstrap.conf" "0644"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: systemctl restart systemd-journald"
    log_info "DRY-RUN: logrotate -d /etc/logrotate.conf"
    return 0
  fi
  systemctl restart systemd-journald || true
  if have_cmd logrotate; then
    logrotate -d /etc/logrotate.conf >/dev/null 2>&1 || log_warn "logrotate debug check reported issues"
  fi
}

verify_ops() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify ops"
    return 0
  fi
  [[ -f /etc/systemd/journald.conf.d/bootstrap.conf ]]
}

# --- postgres / samba / nextcloud / ldap-aware extras ---

probe_postgres() {
  MOD_STATUS[postgres]="PROBE"
  repo_policy_info "postgresql" >/dev/null || true
  if port_in_use 5432; then
    log_warn "Port 5432 already in use"
  fi
}

plan_postgres() {
  plan_add "postgres: install postgresql postgresql-contrib"
  plan_add "postgres: write conservative shared_buffers drop-in"
}

apply_postgres() {
  pkg_install postgresql postgresql-contrib
  local shared_mb=$((MEM_TOTAL_MB / 8))
  ((shared_mb < 128)) && shared_mb=128
  ((shared_mb > 1024)) && shared_mb=1024
  printf '%s\n' "# Managed by bootstrap-ubuntu
listen_addresses = 'localhost'
shared_buffers = ${shared_mb}MB
max_connections = 100
" | write_file_atomic "/etc/postgresql/bootstrap-ubuntu.conf" "0644"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: enable postgresql and include bootstrap-ubuntu.conf"
    return 0
  fi
  local conf
  conf="$(find /etc/postgresql -name postgresql.conf -print -quit 2>/dev/null || true)"
  if [[ -n "${conf}" ]] && ! grep -q "bootstrap-ubuntu.conf" "${conf}"; then
    backup_file "${conf}"
    printf "\ninclude = '/etc/postgresql/bootstrap-ubuntu.conf'\n" >>"${conf}"
  fi
  systemctl enable --now postgresql
}

verify_postgres() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify postgres"
    return 0
  fi
  systemctl is-active --quiet postgresql
}

probe_samba() {
  MOD_STATUS[samba]="PROBE"
  repo_policy_info "samba" >/dev/null || true
}

plan_samba() {
  plan_add "samba: install samba smbclient cifs-utils"
  plan_add "samba: create /srv/samba/share and bootstrap share drop-in"
}

apply_samba() {
  pkg_install samba smbclient cifs-utils
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: mkdir /srv/samba/share and write /etc/samba/smb-bootstrap.conf"
    return 0
  fi
  mkdir -p /srv/samba/share
  chmod 2775 /srv/samba/share
  printf '%s\n' "# Managed by bootstrap-ubuntu
[bootstrap]
path = /srv/samba/share
browseable = yes
read only = yes
guest ok = no
" | write_file_atomic "/etc/samba/smb-bootstrap.conf" "0644"
  if [[ -f /etc/samba/smb.conf ]] && ! grep -q "smb-bootstrap.conf" /etc/samba/smb.conf; then
    backup_file /etc/samba/smb.conf
    printf '\ninclude = /etc/samba/smb-bootstrap.conf\n' >>/etc/samba/smb.conf
  fi
  systemctl enable --now smbd nmbd || true
}

verify_samba() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify samba"
    return 0
  fi
  dpkg -s samba >/dev/null
}

detect_php_fpm_sock() {
  local sock
  for sock in /run/php/php*-fpm.sock /run/php/php-fpm.sock; do
    if [[ -S "${sock}" ]]; then
      printf '%s' "${sock}"
      return 0
    fi
  done
  printf '%s' "/run/php/php-fpm.sock"
}

detect_php_fpm_service() {
  local unit
  unit="$(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1; exit}')"
  unit="${unit%.service}"
  if [[ -n "${unit}" ]]; then
    printf '%s' "${unit}"
    return 0
  fi
  printf '%s' "php-fpm"
}

probe_nextcloud() {
  MOD_STATUS[nextcloud]="PROBE"
  repo_policy_info "nginx" >/dev/null || true
  repo_policy_info "php-fpm" >/dev/null || true
}

plan_nextcloud() {
  plan_add "nextcloud: install nginx php-fpm mariadb-server redis-server and Nextcloud PHP modules"
  plan_add "nextcloud: PHP packages come from Ondřej Surý packages.sury.org unless php repo mode is DISTRO"
  plan_add "nextcloud: download Nextcloud into /var/www/nextcloud and write nginx site config"
}

apply_nextcloud() {
  nginx_vendor_or_distro
  php_sury_repo || return 1
  repo_apt_update
  pkg_install nginx mariadb-server redis-server unzip php-fpm php-cli
  pkg_install php-mysql php-xml php-gd php-curl php-zip php-mbstring php-intl php-bcmath php-gmp php-apcu php-imagick
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: enable Nextcloud PHP modules for php-cli and php-fpm"
    log_info "DRY-RUN: download Nextcloud archive to /var/www/nextcloud"
    log_info "DRY-RUN: write /etc/nginx/conf.d/bootstrap-nextcloud.conf and nginx -t"
    return 0
  fi
  php_enable_ext_ids mysql xml gd curl zip mbstring intl bcmath gmp apcu imagick
  local tmp sock fpm
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/nextcloud.XXXXXX")"
  curl -fsSL "https://download.nextcloud.com/server/releases/latest.zip" -o "${tmp}/nextcloud.zip"
  unzip -q "${tmp}/nextcloud.zip" -d "${tmp}"
  mkdir -p /var/www
  if [[ -d /var/www/nextcloud ]]; then
    backup_file /var/www/nextcloud
  fi
  rm -rf /var/www/nextcloud
  mv "${tmp}/nextcloud" /var/www/nextcloud
  chown -R www-data:www-data /var/www/nextcloud
  rm -rf "${tmp}"
  fpm="$(detect_php_fpm_service)"
  systemctl enable --now "${fpm}" mariadb redis-server nginx
  sock="$(detect_php_fpm_sock)"
  cat <<EOF | write_file_atomic "/etc/nginx/conf.d/bootstrap-nextcloud.conf" "0644"
# Managed by bootstrap-ubuntu
upstream bootstrap_nextcloud_php {
    server unix:${sock};
}
server {
    listen 80;
    listen [::]:80;
    server_name _;
    root /var/www/nextcloud;
    index index.php index.html;
    client_max_body_size 512M;
    location / {
        try_files \$uri \$uri/ /index.php\$is_args\$args;
    }
    location ~ \.php(?:\$|/) {
        include snippets/fastcgi-php.conf;
        fastcgi_pass bootstrap_nextcloud_php;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param PATH_INFO \$fastcgi_path_info;
    }
    location ~ /\.(?!well-known).* {
        deny all;
    }
}
EOF
  nginx -t
  systemctl reload nginx || systemctl restart nginx
}

verify_nextcloud() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify nextcloud"
    return 0
  fi
  [[ -f /var/www/nextcloud/index.php ]]
}

# --- jellyfin / plex ---

vendor_media_repo() {
  local id="$1"
  local uris="$2"
  local suites="$3"
  local components="$4"
  local key="$5"
  local pkg="$6"
  local source_name="${id,,}"
  local mode="${MOD_REPO_MODE[${id}]:-AUTO}"
  local rc=0
  local candidate=""

  if [[ "${mode}" == "DISTRO" ]]; then
    MOD_REPO_EFFECTIVE["${id}"]="DISTRO"
    return 0
  fi

  repo_ensure_deb822 "${source_name}" "${uris}" "${suites}" "${components}" "${key}" "${OS_ARCH}" || rc=$?
  MOD_REPO_EFFECTIVE["${id}"]="${MOD_REPO_EFFECTIVE[${source_name}]:-AUTO}"
  if [[ "${rc}" -eq 0 ]]; then
    return 0
  fi
  if [[ "${rc}" -ne 2 ]]; then
    return "${rc}"
  fi
  if [[ "${mode}" == "VENDOR" ]]; then
    module_fail "${id} vendor repo requested but suite ${suites} is unavailable"
    return 1
  fi
  candidate="$(apt-cache policy "${pkg}" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')"
  if [[ -z "${candidate}" || "${candidate}" == "(none)" ]]; then
    module_fail "${id}: vendor repo unavailable and ${pkg} is not in the distro archive"
    return 1
  fi
  log_warn "${id}: using distro package ${pkg}"
  MOD_REPO_EFFECTIVE["${id}"]="DISTRO"
}

probe_vendor_media() {
  local id="$1"
  local uris="$2"
  local suites="$3"
  local pkg="$4"
  local port="$5"
  local mode="${MOD_REPO_MODE[${id}]:-AUTO}"
  local release="${uris%/}/dists/${suites}/Release"

  MOD_STATUS["${id}"]="PROBE"
  if [[ "${mode}" == "DISTRO" ]]; then
    log_info "${id} repo mode DISTRO"
    MOD_REPO_EFFECTIVE["${id}"]="DISTRO"
  elif repo_probe_url "${release}" "${PROBE_TIMEOUT}"; then
    log_info "${id} vendor suite ${suites} is reachable"
    MOD_REPO_EFFECTIVE["${id}"]="VENDOR"
  else
    log_warn "${id} vendor suite ${suites} missing; AUTO will try distro packages"
    MOD_REPO_EFFECTIVE["${id}"]="DISTRO"
  fi
  if port_in_use "${port}"; then
    log_warn "Port ${port} already in use"
  fi
  repo_policy_info "${pkg}" >/dev/null || true
}

probe_jellyfin() {
  probe_vendor_media "Jellyfin" "https://repo.jellyfin.org/ubuntu" "${OS_CODENAME}" "jellyfin" "8096"
}

plan_jellyfin() {
  plan_add "Jellyfin: repo mode ${MOD_REPO_MODE[Jellyfin]:-AUTO} effective ${MOD_REPO_EFFECTIVE[Jellyfin]:-AUTO}"
  plan_add "Jellyfin: install jellyfin from the vendor deb822 repo and enable jellyfin.service"
}

apply_jellyfin() {
  vendor_media_repo "Jellyfin" "https://repo.jellyfin.org/ubuntu" "${OS_CODENAME}" "main" \
    "https://repo.jellyfin.org/jellyfin_team.gpg.key" "jellyfin"
  repo_apt_update
  pkg_install jellyfin || return 1
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: systemctl enable --now jellyfin"
    return 0
  fi
  enable_unit jellyfin || return 1
}

verify_jellyfin() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify jellyfin"
    return 0
  fi
  systemctl is-active --quiet jellyfin
}

probe_plex() {
  probe_vendor_media "Plex" "https://repo.plex.tv/deb" "public" "plexmediaserver" "32400"
}

plan_plex() {
  plan_add "Plex: repo mode ${MOD_REPO_MODE[Plex]:-AUTO} effective ${MOD_REPO_EFFECTIVE[Plex]:-AUTO}"
  plan_add "Plex: install plexmediaserver from the vendor deb822 repo and enable plexmediaserver.service"
}

apply_plex() {
  vendor_media_repo "Plex" "https://repo.plex.tv/deb" "public" "main" \
    "https://downloads.plex.tv/plex-keys/PlexSign.v2.key" "plexmediaserver"
  repo_apt_update
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    if ! gpg --show-keys --with-subkey-fingerprints "${APT_KEYRING_DIR}/plex.gpg" 2>/dev/null \
      | grep -q "B406F0897A39A570804260540A05F1E6E7AFD573"; then
      module_fail "Plex keyring is missing signing subkey B406F0897A39A570804260540A05F1E6E7AFD573"
      return 1
    fi
  fi
  pkg_install plexmediaserver || return 1
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: systemctl enable --now plexmediaserver"
    return 0
  fi
  enable_unit plexmediaserver || return 1
}

verify_plex() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify plex"
    return 0
  fi
  systemctl is-active --quiet plexmediaserver
}

# --- php extensions / aws cli / origin cli ---

php_ext_init_defaults() {
  local ext
  if [[ "${PHP_EXT_EXPLICIT}" -eq 1 ]]; then
    return 0
  fi
  for ext in "${PHP_EXT_ORDER[@]}"; do
    PHP_EXT_SELECTED["${ext}"]=0
  done
  PHP_COMPOSER_SELECTED=0
}

apt_policy_cache_pkgs() {
  local pkg="" line
  [[ $# -gt 0 ]] || return 0
  while IFS= read -r line; do
    if [[ "${line}" =~ ^([^[:space:]]+):$ ]]; then
      pkg="${BASH_REMATCH[1]}"
    elif [[ -n "${pkg}" && "${line}" =~ ^[[:space:]]*Candidate:[[:space:]]*(.*)$ ]]; then
      APT_CANDIDATE_CACHE["${pkg}"]="${BASH_REMATCH[1]}"
    fi
  done < <(apt-cache policy "$@" 2>/dev/null || true)
  for pkg in "$@"; do
    if [[ -z "${APT_CANDIDATE_CACHE[${pkg}]+x}" ]]; then
      APT_CANDIDATE_CACHE["${pkg}"]="(none)"
    fi
  done
}

php_pkg_candidate() {
  local pkg="$1"
  local cand
  if [[ -n "${APT_CANDIDATE_CACHE[${pkg}]+x}" ]]; then
    cand="${APT_CANDIDATE_CACHE[${pkg}]}"
  else
    cand="$(apt-cache policy "${pkg}" 2>/dev/null | awk '/Candidate:/ {print $2; exit}' || true)"
    [[ -z "${cand}" ]] && cand="(none)"
    APT_CANDIDATE_CACHE["${pkg}"]="${cand}"
  fi
  [[ -z "${cand}" ]] && cand="(none)"
  printf '%s' "${cand}"
}

php_pkg_has_candidate() {
  local cand
  cand="$(php_pkg_candidate "$1")"
  [[ -n "${cand}" && "${cand}" != "(none)" ]]
}

detect_php_series() {
  local cand
  if [[ -n "${PHP_SERIES}" ]]; then
    printf '%s' "${PHP_SERIES}"
    return 0
  fi
  cand="$(php_pkg_candidate "php-cli")"
  if [[ "${cand}" =~ ([0-9]+\.[0-9]+) ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
    return 0
  fi
  if have_cmd php; then
    php -r 'echo PHP_MAJOR_VERSION,".",PHP_MINOR_VERSION;'
    return 0
  fi
  printf '%s' ""
}

php_version_label() {
  if [[ -n "${PHP_INSTALLED_VER}" ]]; then
    printf 'installed PHP %s' "${PHP_INSTALLED_VER}"
  elif [[ -n "${PHP_AVAILABLE_VER}" ]]; then
    printf 'available PHP %s' "${PHP_AVAILABLE_VER}"
  elif [[ -n "${PHP_SERIES}" ]]; then
    printf 'available PHP %s' "${PHP_SERIES}"
  else
    printf 'PHP version unavailable'
  fi
}

php_ensure_catalog() {
  local ext pkg series cand ver
  local -a pkgs=()
  local -a missing=()
  if [[ "${PHP_CATALOG_READY}" -eq 1 ]]; then
    return 0
  fi
  pkgs=(php-cli php-fpm composer)
  for ext in "${PHP_EXT_ORDER[@]}"; do
    pkgs+=("php-${ext}")
  done
  apt_policy_cache_pkgs "${pkgs[@]}"
  series="$(detect_php_series)"
  PHP_SERIES="${series}"
  if [[ -n "${series}" ]]; then
    missing=("php${series}-cli" "php${series}-fpm")
    for ext in "${PHP_EXT_ORDER[@]}"; do
      if ! php_pkg_has_candidate "php-${ext}"; then
        missing+=("php${series}-${ext}")
      fi
    done
    apt_policy_cache_pkgs "${missing[@]}"
  fi
  for ext in "${PHP_EXT_ORDER[@]}"; do
    pkg=""
    if php_pkg_has_candidate "php-${ext}"; then
      pkg="php-${ext}"
    elif [[ -n "${series}" ]] && php_pkg_has_candidate "php${series}-${ext}"; then
      pkg="php${series}-${ext}"
    fi
    PHP_EXT_PKG["${ext}"]="${pkg}"
  done
  if have_cmd php; then
    PHP_INSTALLED_VER="$(php -r 'echo PHP_VERSION;' 2>/dev/null || true)"
  fi
  if [[ -n "${series}" ]]; then
    cand="$(php_pkg_candidate "php${series}-cli")"
    if [[ "${cand}" != "(none)" ]]; then
      ver="${cand%%-*}"
      PHP_AVAILABLE_VER="${ver}"
    fi
  fi
  if [[ -n "${series}" && -n "${MOD_TITLE[php]+x}" ]]; then
    MOD_TITLE[php]="PHP ${series}"
  fi
  PHP_CATALOG_READY=1
}

php_ext_resolve_pkg() {
  local ext="$1"
  php_ensure_catalog
  if [[ -n "${PHP_EXT_PKG[${ext}]:-}" ]]; then
    printf '%s' "${PHP_EXT_PKG[${ext}]}"
    return 0
  fi
  return 1
}

php_refresh_menu_desc() {
  local csv label
  if [[ -z "${MOD_TITLE[php]+x}" ]]; then
    return 0
  fi
  php_ensure_catalog
  label="$(php_version_label)"
  csv="$(php_ext_selected_csv)"
  if [[ -n "${csv}" ]]; then
    MOD_DESC[php]="${label}; ${csv}; space opens submenu"
  else
    MOD_DESC[php]="${label}; space opens extension submenu"
  fi
}

php_ext_selected_csv() {
  local ext selected=""
  if [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]; then
    selected="composer"
  fi
  for ext in "${PHP_EXT_ORDER[@]}"; do
    if [[ "${PHP_EXT_SELECTED[${ext}]:-0}" -eq 1 ]]; then
      if [[ -n "${selected}" ]]; then
        selected+=","
      fi
      selected+="${ext}"
    fi
  done
  printf '%s' "${selected}"
}

php_ext_selected_pkgs() {
  local ext pkg
  for ext in "${PHP_EXT_ORDER[@]}"; do
    [[ "${PHP_EXT_SELECTED[${ext}]:-0}" -eq 1 ]] || continue
    if pkg="$(php_ext_resolve_pkg "${ext}")"; then
      printf '%s\n' "${pkg}"
    else
      log_warn "PHP extension ${ext} has no apt candidate on this release"
    fi
  done
}

php_ext_mod_names() {
  local ext="$1"
  local pkg="" series=""
  php_ensure_catalog
  series="${PHP_SERIES}"
  pkg="$(php_ext_resolve_pkg "${ext}" || true)"
  {
    if [[ -n "${pkg}" ]]; then
      dpkg-query -L "${pkg}" 2>/dev/null || true
    fi
    if [[ -n "${series}" ]]; then
      dpkg-query -L "php${series}-${ext}" 2>/dev/null || true
    fi
    if [[ -n "${series}" && -d "/usr/share/php${series}-${ext}" ]]; then
      find "/usr/share/php${series}-${ext}" -type f -name '*.ini' 2>/dev/null || true
    fi
    if [[ -n "${series}" && -f "/etc/php/${series}/mods-available/${ext}.ini" ]]; then
      printf '%s\n' "/etc/php/${series}/mods-available/${ext}.ini"
    fi
  } | awk -F/ '/\.ini$/ {
    name=$NF
    sub(/\.ini$/, "", name)
    if (name != "") print name
  }' | sort -u
}

php_enable_mod_for_sapis() {
  local mod="$1"
  local series="$2"
  local sapi
  local rc=0
  for sapi in cli fpm; do
    if have_cmd phpenmod; then
      if ! phpenmod -v "${series}" -s "${sapi}" "${mod}"; then
        log_warn "php: failed to enable ${mod} for ${sapi}"
        rc=1
      fi
    else
      log_warn "php: phpenmod is missing; cannot enable ${mod} for ${sapi}"
      rc=1
    fi
  done
  return "${rc}"
}

php_enable_selected_exts() {
  local ext mod series
  php_ensure_catalog
  series="${PHP_SERIES}"
  if [[ -z "${series}" ]]; then
    log_warn "php: cannot enable extensions; PHP series is unknown"
    return 0
  fi
  for ext in "${PHP_EXT_ORDER[@]}"; do
    [[ "${PHP_EXT_SELECTED[${ext}]:-0}" -eq 1 ]] || continue
    while IFS= read -r mod; do
      [[ -z "${mod}" ]] && continue
      if php_enable_mod_for_sapis "${mod}" "${series}"; then
        log_info "php: enabled ${mod} for cli and fpm"
      fi
    done < <(php_ext_mod_names "${ext}")
  done
}

php_enable_ext_ids() {
  local ext mod series
  php_ensure_catalog
  series="${PHP_SERIES}"
  if [[ -z "${series}" ]]; then
    log_warn "php: cannot enable extensions; PHP series is unknown"
    return 0
  fi
  for ext in "$@"; do
    while IFS= read -r mod; do
      [[ -z "${mod}" ]] && continue
      if php_enable_mod_for_sapis "${mod}" "${series}"; then
        log_info "php: enabled ${mod} for cli and fpm"
      fi
    done < <(php_ext_mod_names "${ext}")
  done
}

php_fpm_bin() {
  local series
  series="$(detect_php_series)"
  if [[ -n "${series}" && -x "/usr/sbin/php-fpm${series}" ]]; then
    printf '%s' "/usr/sbin/php-fpm${series}"
    return 0
  fi
  if have_cmd php-fpm; then
    command -v php-fpm
    return 0
  fi
  return 1
}

php_restart_fpm() {
  local svc
  svc="$(detect_php_fpm_service)"
  svc="${svc%.service}"
  enable_unit "${svc}" || return 1
  if ! systemctl restart "${svc}"; then
    module_fail "failed to restart ${svc}.service after enabling PHP modules"
    return 1
  fi
}

php_sapi_has_mod() {
  local sapi="$1"
  local mod="$2"
  local series="$3"
  local match
  for match in /etc/php/"${series}"/"${sapi}"/conf.d/*"${mod}".ini; do
    if [[ -e "${match}" ]]; then
      return 0
    fi
  done
  return 1
}

apply_php_ext_csv() {
  local csv="$1"
  local -a parts=()
  local part ext found
  PHP_EXT_EXPLICIT=1
  PHP_EXT_CSV="${csv}"
  PHP_COMPOSER_SELECTED=0
  for ext in "${PHP_EXT_ORDER[@]}"; do
    PHP_EXT_SELECTED["${ext}"]=0
  done
  IFS=',' read -r -a parts <<<"${csv}"
  for part in "${parts[@]}"; do
    part="${part#"${part%%[![:space:]]*}"}"
    part="${part%"${part##*[![:space:]]}"}"
    [[ -z "${part}" ]] && continue
    if [[ "${part}" == "composer" ]]; then
      PHP_COMPOSER_SELECTED=1
      continue
    fi
    found=0
    for ext in "${PHP_EXT_ORDER[@]}"; do
      if [[ "${ext}" == "${part}" ]]; then
        PHP_EXT_SELECTED["${ext}"]=1
        found=1
        break
      fi
    done
    if [[ "${found}" -eq 0 ]]; then
      die "Unknown PHP extension '${part}' (see --list-php-ext)"
    fi
  done
  MOD_SELECTED[php]=1
  php_refresh_menu_desc
}

list_php_ext() {
  local ext pkg cand def
  php_ensure_catalog
  printf '%s\n' "$(php_version_label)"
  printf '%-12s %-18s %-8s %s\n' "EXT" "PACKAGE" "DEFAULT" "CANDIDATE"
  printf '%-12s %-18s %-8s %s\n' "composer" "getcomposer.org" "0" "latest"
  for ext in "${PHP_EXT_ORDER[@]}"; do
    pkg="$(php_ext_resolve_pkg "${ext}" || printf '%s' "php-${ext}")"
    cand="$(php_pkg_candidate "${pkg}")"
    def=0
    if [[ "${PHP_EXT_DEFAULT[${ext}]:-0}" -eq 1 ]]; then
      def=1
    fi
    printf '%-12s %-18s %-8s %s\n' "${ext}" "${pkg}" "${def}" "${cand}"
  done
}

php_menu_count() {
  printf '%s' "$(( ${#PHP_EXT_ORDER[@]} + 1 ))"
}

php_menu_id_at() {
  local idx="$1"
  if [[ "${idx}" -eq 0 ]]; then
    printf '%s' "composer"
    return 0
  fi
  printf '%s' "${PHP_EXT_ORDER[$((idx - 1))]}"
}

php_menu_selected() {
  local id="$1"
  if [[ "${id}" == "composer" ]]; then
    [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]
    return $?
  fi
  [[ "${PHP_EXT_SELECTED[${id}]:-0}" -eq 1 ]]
}

php_menu_toggle() {
  local id="$1"
  if [[ "${id}" == "composer" ]]; then
    if [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]; then
      PHP_COMPOSER_SELECTED=0
    else
      PHP_COMPOSER_SELECTED=1
    fi
  elif [[ "${PHP_EXT_SELECTED[${id}]:-0}" -eq 1 ]]; then
    PHP_EXT_SELECTED["${id}"]=0
  else
    PHP_EXT_SELECTED["${id}"]=1
  fi
  PHP_EXT_EXPLICIT=1
}

php_menu_detail() {
  local id="$1"
  if [[ "${id}" == "composer" ]]; then
    printf '%s' "latest from getcomposer.org"
    return 0
  fi
  if [[ -n "${PHP_EXT_PKG[${id}]:-}" ]]; then
    printf '%s' "${PHP_EXT_PKG[${id}]}"
  else
    printf '%s' "unavailable"
  fi
}

tui_php_ext_loop() {
  local key ext idx=0 offset=0 mark line selected
  local rows width inner accent dim reset ok
  local visible last drawn blank i count
  php_ensure_catalog
  count="$(php_menu_count)"
  while true; do
    width=$((TERM_COLS - 1))
    ((width < 60)) && width=60
    inner=$((width - 2))
    accent="$(tui_color accent)"
    dim="$(tui_color dim)"
    reset="$(tui_color reset)"
    ok="$(tui_color ok)"
    if have_cmd tput; then
      tput cup 0 0 2>/dev/null || printf '\033[H'
    else
      printf '\033[H'
    fi
    tui_draw_header
    rows="$(tui_module_rows)"
    visible=$((rows - 1))
    if ((visible < 4)); then
      visible=4
    fi
    if ((idx < offset)); then
      offset="${idx}"
    fi
    if ((idx >= offset + visible)); then
      offset=$((idx - visible + 1))
    fi
    printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
    tui_pad " $(php_version_label)  space toggle  enter save  q cancel" "${inner}"
    printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
    drawn=0
    last=$((offset + visible))
    if ((last > count)); then
      last="${count}"
    fi
    for ((drawn = 0, i = offset; i < last; i++, drawn++)); do
      ext="$(php_menu_id_at "${i}")"
      mark='[ ]'
      selected=0
      if php_menu_selected "${ext}"; then
        mark='[X]'
        selected=1
      fi
      line="$(printf ' %s %-12s %s' "${mark}" "${ext}" "$(php_menu_detail "${ext}")")"
      printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
      if [[ "${i}" -eq "${idx}" ]]; then
        printf '%s' "$(tui_color rev)"
        tui_pad "${line}" "${inner}"
        printf '%s' "${reset}"
      else
        if [[ "${selected}" -eq 1 ]]; then
          printf '%s' "${ok}"
        else
          printf '%s' "${dim}"
        fi
        tui_pad "${line}" "${inner}"
        printf '%s' "${reset}"
      fi
      printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
    done
    for ((blank = drawn + 1; blank < rows; blank++)); do
      printf '%s%s%s' "${accent}" "${BOX_V}" "${reset}"
      tui_pad "" "${inner}"
      printf '%s%s%s\n' "${accent}" "${BOX_V}" "${reset}"
    done
    tui_draw_log
    key="$(tui_read_key)"
    case "${key}" in
      $'\x1b[A' | k | K)
        if ((idx > 0)); then
          idx=$((idx - 1))
        fi
        ;;
      $'\x1b[B' | j | J)
        if ((idx < count - 1)); then
          idx=$((idx + 1))
        fi
        ;;
      ' ')
        ext="$(php_menu_id_at "${idx}")"
        php_menu_toggle "${ext}"
        ;;
      '' | $'\n' | $'\r')
        MOD_SELECTED[php]=1
        php_refresh_menu_desc
        TUI_LOG_LINES+=("php extensions: $(php_ext_selected_csv)")
        return 0
        ;;
      q | Q | $'\x1b')
        php_refresh_menu_desc
        return 0
        ;;
    esac
  done
}

php_invalidate_catalog() {
  PHP_CATALOG_READY=0
  PHP_SERIES=""
  PHP_AVAILABLE_VER=""
  APT_CANDIDATE_CACHE=()
  PHP_EXT_PKG=()
}

php_sury_repo() {
  local mode="${MOD_REPO_MODE[php]:-AUTO}"
  local rc=0
  local keyring="${APT_KEYRING_DIR}/php.gpg"
  if [[ "${mode}" == "DISTRO" ]]; then
    MOD_REPO_EFFECTIVE[php]="DISTRO"
    log_info "php repo mode DISTRO"
    return 0
  fi
  repo_ensure_deb822 "php" "https://packages.sury.org/php" "${OS_CODENAME}" "main" \
    "https://packages.sury.org/php/apt.gpg" "${OS_ARCH}" || rc=$?
  if [[ "${rc}" -eq 2 ]]; then
    if [[ "${mode}" == "VENDOR" ]]; then
      module_fail "php vendor repo requested but suite ${OS_CODENAME} is unavailable"
      return 1
    fi
    log_warn "php: packages.sury.org suite ${OS_CODENAME} missing; using distro PHP"
    MOD_REPO_EFFECTIVE[php]="DISTRO"
    return 0
  fi
  if [[ "${rc}" -ne 0 ]]; then
    return "${rc}"
  fi
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    if ! gpg --show-keys --with-fingerprint "${keyring}" 2>/dev/null \
      | grep -q "1505 8500 A023 5D97 F5D1  0063 B188 E2B6 95BD 4743"; then
      module_fail "PHP keyring is missing DEB.SURY.ORG signing key 15058500A0235D97F5D10063B188E2B695BD4743"
      return 1
    fi
  fi
  repo_apt_update || return 1
  php_invalidate_catalog
  php_ensure_catalog
  MOD_REPO_EFFECTIVE[php]="VENDOR"
  log_info "php: using Ondřej Surý packages from https://packages.sury.org/php (${OS_CODENAME})"
}

probe_php() {
  local pkg info
  MOD_STATUS[php]="PROBE"
  php_sury_repo || return 1
  php_ensure_catalog
  log_info "php repo mode ${MOD_REPO_MODE[php]:-AUTO} effective ${MOD_REPO_EFFECTIVE[php]:-AUTO}"
  log_info "php $(php_version_label)"
  info="$(repo_policy_info "php-cli")"
  log_info "php php-cli: ${info}"
  info="$(repo_policy_info "php-fpm")"
  log_info "php php-fpm: ${info}"
  while IFS= read -r pkg; do
    [[ -z "${pkg}" ]] && continue
    info="$(repo_policy_info "${pkg}")"
    log_info "php ${pkg}: ${info}"
  done < <(php_ext_selected_pkgs)
  if [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]; then
    if have_cmd composer; then
      log_info "php composer installed: $(composer --version 2>/dev/null | head -n1)"
    else
      log_info "php composer will be installed from getcomposer.org"
    fi
  fi
}

plan_php() {
  local pkgs
  php_ensure_catalog
  pkgs="$(php_ext_selected_pkgs | tr '\n' ' ')"
  plan_add "php: repo mode ${MOD_REPO_MODE[php]:-AUTO} effective ${MOD_REPO_EFFECTIVE[php]:-packages.sury.org}"
  plan_add "php: install PHP from Ondřej Surý packages.sury.org unless repo mode is DISTRO"
  plan_add "php: $(php_version_label)"
  plan_add "php: install php-cli php-fpm ${pkgs}"
  plan_add "php: extensions $(php_ext_selected_csv)"
  plan_add "php: enable selected extensions for php-cli and php-fpm"
  plan_add "php: restart php-fpm so FPM loads the enabled modules"
  if [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]; then
    plan_add "php: install or update Composer from getcomposer.org"
  fi
}

apply_php_composer() {
  local tmp expected actual
  pkg_install php-cli curl ca-certificates
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: download the current Composer installer from getcomposer.org and install /usr/local/bin/composer"
    return 0
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/composer.XXXXXX")"
  curl -fsSL "https://getcomposer.org/installer" -o "${tmp}/composer-setup.php"
  expected="$(curl -fsSL "https://composer.github.io/installer.sig" | tr -d '[:space:]')"
  # $argv is a PHP variable, not a shell expansion.
  # shellcheck disable=SC2016
  actual="$(php -r 'echo hash_file("sha384", $argv[1]);' "${tmp}/composer-setup.php")"
  if [[ -z "${expected}" || "${actual}" != "${expected}" ]]; then
    rm -rf "${tmp}"
    module_fail "Composer installer signature check failed"
    return 1
  fi
  php "${tmp}/composer-setup.php" --install-dir=/usr/local/bin --filename=composer --quiet
  rm -rf "${tmp}"
}

apply_php() {
  local -a ext_pkgs=()
  local pkg
  php_sury_repo || return 1
  pkg_install php-cli php-fpm
  while IFS= read -r pkg; do
    [[ -z "${pkg}" ]] && continue
    ext_pkgs+=("${pkg}")
  done < <(php_ext_selected_pkgs)
  if ((${#ext_pkgs[@]} > 0)); then
    pkg_install "${ext_pkgs[@]}"
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: enable selected PHP extensions for php-cli and php-fpm"
    log_info "DRY-RUN: restart php-fpm after enabling modules"
    log_info "DRY-RUN: php -m and php-fpm -m after installing selected extensions"
  else
    php_enable_selected_exts
    php_restart_fpm || return 1
  fi
  if [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]; then
    apply_php_composer || return 1
  fi
}

verify_php() {
  local ext mod series fpm_bin
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify php"
    return 0
  fi
  have_cmd php
  php -v >/dev/null
  php_ensure_catalog
  series="${PHP_SERIES}"
  fpm_bin="$(php_fpm_bin || true)"
  if [[ -z "${fpm_bin}" ]]; then
    module_fail "php-fpm binary is missing after install"
    return 1
  fi
  "${fpm_bin}" -m >/dev/null
  for ext in "${PHP_EXT_ORDER[@]}"; do
    [[ "${PHP_EXT_SELECTED[${ext}]:-0}" -eq 1 ]] || continue
    while IFS= read -r mod; do
      [[ -z "${mod}" ]] && continue
      if ! php_sapi_has_mod cli "${mod}" "${series}"; then
        module_fail "PHP module ${mod} is not enabled for cli"
        return 1
      fi
      if ! php_sapi_has_mod fpm "${mod}" "${series}"; then
        module_fail "PHP module ${mod} is not enabled for fpm"
        return 1
      fi
    done < <(php_ext_mod_names "${ext}")
  done
  if [[ "${PHP_COMPOSER_SELECTED}" -eq 1 ]]; then
    have_cmd composer
    composer --version >/dev/null
  fi
}

aws_cli_arch() {
  case "$(uname -m)" in
    x86_64 | amd64) printf '%s' "x86_64" ;;
    aarch64 | arm64) printf '%s' "aarch64" ;;
    *)
      module_fail "AWS CLI v2 does not support architecture $(uname -m)"
      return 1
      ;;
  esac
}

probe_awscli() {
  local arch url
  MOD_STATUS[awscli]="PROBE"
  arch="$(aws_cli_arch)" || return 1
  url="https://awscli.amazonaws.com/awscli-exe-linux-${arch}.zip"
  if repo_probe_url "${url}" "${PROBE_TIMEOUT}"; then
    log_info "awscli latest installer is reachable at ${url}"
  else
    log_warn "awscli latest installer probe failed for ${url}"
  fi
  if have_cmd aws; then
    log_info "awscli installed: $(aws --version 2>&1 | head -n1)"
  fi
}

plan_awscli() {
  local arch
  arch="$(aws_cli_arch || printf '%s' "unsupported")"
  plan_add "awscli: download the current AWS CLI v2 zip for ${arch} and install or update /usr/local/aws-cli"
}

apply_awscli() {
  local arch url tmp
  pkg_install curl unzip ca-certificates
  arch="$(aws_cli_arch)" || return 1
  url="https://awscli.amazonaws.com/awscli-exe-linux-${arch}.zip"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: download latest AWS CLI v2 from ${url}"
    log_info "DRY-RUN: install or update AWS CLI v2 under /usr/local"
    return 0
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/awscliv2.XXXXXX")"
  curl -fsSL "${url}" -o "${tmp}/awscliv2.zip"
  unzip -q "${tmp}/awscliv2.zip" -d "${tmp}"
  if have_cmd aws; then
    "${tmp}/aws/install" --update
  else
    "${tmp}/aws/install"
  fi
  rm -rf "${tmp}"
}

verify_awscli() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify awscli"
    return 0
  fi
  have_cmd aws
  aws --version >/dev/null
}

ensure_target_local_bin() {
  local bashrc="${TARGET_HOME}/.bashrc"
  if [[ -f "${bashrc}" ]] && ! grep -q 'bootstrap-ubuntu local bin' "${bashrc}"; then
    backup_file "${bashrc}"
    {
      cat "${bashrc}"
      printf '\n# bootstrap-ubuntu local bin\n'
      # Literal PATH snippet written into the target user's bashrc.
      # shellcheck disable=SC2016
      printf 'export PATH="%s"\n' '$HOME/.local/bin:$PATH'
    } | write_file_atomic "${bashrc}" "0644"
    chown "${TARGET_USER}:${TARGET_GROUP}" "${bashrc}" || true
  fi
}

probe_origin() {
  MOD_STATUS[origin]="PROBE"
  if repo_probe_url "https://downloads.cursor.com/origin/install.sh" "${PROBE_TIMEOUT}"; then
    log_info "origin latest installer is reachable"
  else
    log_warn "origin installer probe failed"
  fi
  if [[ -x "${TARGET_HOME}/.local/bin/origin" ]]; then
    log_info "origin installed: $("${TARGET_HOME}/.local/bin/origin" --version 2>/dev/null || true)"
  fi
}

plan_origin() {
  plan_add "origin: install or update the Origin CLI for ${TARGET_USER} from the current latest channel"
}

apply_origin() {
  pkg_install curl ca-certificates
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: install Origin CLI for ${TARGET_USER} via https://downloads.cursor.com/origin/install.sh channel latest"
    return 0
  fi
  local installer
  installer="$(mktemp "${TMPDIR:-/tmp}/origin-install.XXXXXX")"
  curl -fsSL "https://downloads.cursor.com/origin/install.sh" -o "${installer}"
  chmod 0755 "${installer}"
  chown "${TARGET_USER}:${TARGET_GROUP}" "${installer}" || true
  if [[ -x "${TARGET_HOME}/.local/bin/origin" ]]; then
    run_as_target "${TARGET_HOME}/.local/bin/origin" update || \
      run_as_target env ORIGIN_INSTALL_CHANNEL=latest sh "${installer}"
  else
    run_as_target env ORIGIN_INSTALL_CHANNEL=latest sh "${installer}"
  fi
  rm -f "${installer}"
  ensure_target_local_bin
}

verify_origin() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify origin"
    return 0
  fi
  [[ -x "${TARGET_HOME}/.local/bin/origin" ]]
  "${TARGET_HOME}/.local/bin/origin" --version >/dev/null
}

ensure_runtime_indexes() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: candidate versions come from the current apt indexes"
    return 0
  fi
  log_info "Refreshing apt indexes so candidate versions are current"
  if ! repo_apt_update; then
    log_error "Initial apt-get update failed; continuing so later modules can still run"
  fi
}

report_runtime_candidates() {
  log_info "Runtime candidate versions for selected modules"
  check_updates_report
}

# --- nagios core / xi ---

preseed_nagios_core() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  if ! have_cmd debconf-set-selections; then
    return 0
  fi
  printf '%s\n' \
    "nagios4-cgi nagios4/adminpassword password bootstrap-ubuntu" \
    "nagios4-cgi nagios4/adminpassword-repeat password bootstrap-ubuntu" \
    | debconf-set-selections
}

probe_nagioscore() {
  MOD_STATUS[nagioscore]="PROBE"
  repo_policy_info "nagios4" >/dev/null || true
  log_info "nagioscore nagios4: $(repo_policy_info nagios4)"
}

plan_nagioscore() {
  if [[ "${MOD_SELECTED[nagiosxi]:-0}" -eq 1 ]]; then
    plan_add "nagioscore: skipped because nagiosxi is also selected; XI ships its own Core engine"
    return 0
  fi
  plan_add "nagioscore: install current nagios4 monitoring-plugins nagios-nrpe-plugin"
  plan_add "nagioscore: enable nagios4 and the CGI web UI that the distro package provides"
}

apply_nagioscore() {
  if [[ "${MOD_SELECTED[nagiosxi]:-0}" -eq 1 ]]; then
    log_warn "nagioscore: skipped because nagiosxi is selected"
    return 0
  fi
  preseed_nagios_core
  pkg_install nagios4 nagios4-cgi monitoring-plugins nagios-nrpe-plugin
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: enable CGI and nagios4"
    return 0
  fi
  if have_cmd a2enmod; then
    a2enmod cgi >/dev/null || true
  fi
  systemctl enable --now nagios4
  if systemctl list-unit-files apache2.service >/dev/null 2>&1; then
    systemctl enable --now apache2 || true
    systemctl reload apache2 || systemctl restart apache2 || true
  fi
}

verify_nagioscore() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify nagioscore"
    return 0
  fi
  if [[ "${MOD_SELECTED[nagiosxi]:-0}" -eq 1 ]]; then
    return 0
  fi
  systemctl is-active --quiet nagios4
}

nagiosxi_os_supported() {
  case "${OS_VERSION_ID}" in
    22.04 | 24.04) return 0 ;;
    *) return 1 ;;
  esac
}

probe_nagiosxi() {
  MOD_STATUS[nagiosxi]="PROBE"
  if repo_probe_url "https://assets.nagios.com/downloads/nagiosxi/xi-latest.tar.gz" "${PROBE_TIMEOUT}"; then
    log_info "nagiosxi latest tarball is reachable"
  else
    log_warn "nagiosxi latest tarball probe failed"
  fi
  if ! nagiosxi_os_supported; then
    log_warn "Nagios XI current installer supports Ubuntu 22.04 and 24.04; this host is ${OS_VERSION_ID}"
  fi
}

plan_nagiosxi() {
  plan_add "nagiosxi: download https://assets.nagios.com/downloads/nagiosxi/xi-latest.tar.gz and run fullinstall --non-interactive"
  if ! nagiosxi_os_supported; then
    plan_add "nagiosxi: current XI installer does not list Ubuntu ${OS_VERSION_ID}; apply will record a failure and continue"
  fi
}

apply_nagiosxi() {
  local tmp
  if ! nagiosxi_os_supported; then
    module_fail "Nagios XI current installer does not support Ubuntu ${OS_VERSION_ID}"
    return 1
  fi
  if dpkg -s nagios4 >/dev/null 2>&1; then
    module_fail "Nagios XI requires a clean host and cannot be installed beside nagios4"
    return 1
  fi
  pkg_install curl tar ca-certificates
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: download latest Nagios XI tarball and run ./fullinstall --non-interactive"
    return 0
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/nagiosxi.XXXXXX")"
  curl -fsSL "https://assets.nagios.com/downloads/nagiosxi/xi-latest.tar.gz" -o "${tmp}/xi-latest.tar.gz"
  tar -xzf "${tmp}/xi-latest.tar.gz" -C "${tmp}"
  (
    cd "${tmp}/nagiosxi"
    ./fullinstall --non-interactive
  )
  rm -rf "${tmp}"
}

verify_nagiosxi() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skip verify nagiosxi"
    return 0
  fi
  [[ -d /usr/local/nagiosxi ]]
}

init_builtin_modules() {
  MOD_ORDER=()

  register_module "base" "Base hardening" "certs curl gnupg ufw fail2ban unattended" 0 \
    probe_base plan_base apply_base verify_base "hardening"
  register_pkg_module "cli" "Core CLI" "tmux htop git vim rsync dnsutils" 0 "core" \
    "tmux htop btop tree rsync git vim nano wget net-tools dnsutils traceroute mtr-tiny lsof strace ncdu zip p7zip-full" ""
  register_pkg_module "sshd" "OpenSSH server" "openssh-server" 0 "core" "openssh-server" "ssh"
  register_pkg_module "chrony" "Time sync" "chrony NTP" 0 "core" "chrony" "chrony"
  register_pkg_module "sysstat" "Sysstat" "sar iostat pidstat" 0 "core" "sysstat" "sysstat"
  register_module "awscli" "AWS CLI" "current AWS CLI v2 from awscli.amazonaws.com" 0 \
    probe_awscli plan_awscli apply_awscli verify_awscli "core"
  register_module "origin" "Origin CLI" "Grok Origin git forge CLI, latest channel" 0 \
    probe_origin plan_origin apply_origin verify_origin "core"

  register_pkg_module "audit" "Auditd" "Linux audit framework" 0 "hardening" "auditd audispd-plugins" "auditd"
  register_pkg_module "apparmor" "AppArmor utils" "apparmor profiles and tools" 0 "hardening" "apparmor-utils apparmor-profiles" "apparmor"
  register_pkg_module "aide" "AIDE" "file integrity monitor" 0 "hardening" "aide aide-common" ""
  register_pkg_module "lynis" "Lynis" "host auditing" 0 "hardening" "lynis" ""
  register_pkg_module "rkhunter" "rkhunter" "rootkit hunter" 0 "hardening" "rkhunter" ""

  register_module "python" "Python toolchain" "venv headers uv pyenv for target user" 0 \
    probe_python plan_python apply_python verify_python "languages"
  register_pkg_module "node" "Node.js" "nodejs npm" 0 "languages" "nodejs npm" ""
  register_pkg_module "golang" "Go" "golang-go" 0 "languages" "golang-go" ""
  register_pkg_module "rust" "Rust" "rustc cargo" 0 "languages" "rustc cargo" ""
  register_pkg_module "java" "Java JDK" "default-jdk" 0 "languages" "default-jdk" ""
  register_pkg_module "ruby" "Ruby" "ruby ruby-dev" 0 "languages" "ruby ruby-dev" ""
  register_module "php" "PHP" "Ondřej Surý packages; space opens extension submenu" 0 \
    probe_php plan_php apply_php verify_php "languages"
  register_pkg_module "perl" "Perl" "perl" 0 "languages" "perl" ""

  register_module "nginx" "Nginx" "deb822 vendor repo with distro fallback" 0 \
    probe_nginx plan_nginx apply_nginx verify_nginx "web"
  register_pkg_module "haproxy" "HAProxy" "haproxy load balancer" 0 "web" "haproxy" "haproxy"
  register_pkg_module "certbot" "Certbot" "Let's Encrypt nginx client" 0 "web" "certbot python3-certbot-nginx" ""
  register_pkg_module "varnish" "Varnish" "HTTP accelerator" 0 "web" "varnish" "varnish"

  register_module "mysql" "MySQL" "mysql-server conservative InnoDB tuning" 0 \
    probe_mysql plan_mysql apply_mysql verify_mysql "databases"
  register_module "postgres" "PostgreSQL" "postgresql plus conservative shared_buffers" 0 \
    probe_postgres plan_postgres apply_postgres verify_postgres "databases"
  register_pkg_module "mariadb" "MariaDB" "mariadb-server client" 0 "databases" "mariadb-server mariadb-client" "mariadb"
  register_pkg_module "sqlite" "SQLite" "sqlite3 CLI" 0 "databases" "sqlite3" ""
  register_pkg_module "redis" "Redis" "redis-server" 0 "databases" "redis-server" "redis-server"
  register_pkg_module "memcached" "Memcached" "memcached" 0 "databases" "memcached" "memcached"

  register_pkg_module "ldap" "OpenLDAP" "slapd ldap-utils" 0 "directory" "slapd ldap-utils" "slapd"
  register_module "samba" "Samba" "SMB/CIFS file sharing" 0 \
    probe_samba plan_samba apply_samba verify_samba "directory"
  register_pkg_module "kerberos" "Kerberos" "krb5 user KDC admin" 0 "directory" "krb5-user krb5-kdc krb5-admin-server" ""
  register_pkg_module "sssd" "SSSD / realmd" "AD and LDAP identity client" 0 "directory" \
    "sssd sssd-ad sssd-ldap realmd adcli packagekit" "sssd"
  register_pkg_module "winbind" "Winbind" "NSS/PAM winbind" 0 "directory" "libnss-winbind libpam-winbind winbind" "winbind"

  register_pkg_module "postfix" "Postfix" "SMTP server" 0 "mail" "postfix mailutils" "postfix"
  register_pkg_module "dovecot" "Dovecot" "IMAP POP3 LMTP" 0 "mail" "dovecot-imapd dovecot-pop3d dovecot-lmtpd" "dovecot"
  register_pkg_module "rspamd" "Rspamd" "spam filtering" 0 "mail" "rspamd" "rspamd"
  register_pkg_module "opendkim" "OpenDKIM" "DKIM signing" 0 "mail" "opendkim opendkim-tools" "opendkim"
  register_pkg_module "spamassassin" "SpamAssassin" "spamassassin" 0 "mail" "spamassassin" "spamassassin"

  register_module "nextcloud" "Nextcloud" "Nginx PHP-FPM MariaDB Redis plus Nextcloud" 0 \
    probe_nextcloud plan_nextcloud apply_nextcloud verify_nextcloud "collab"

  register_module "docker" "Docker CE" "deb822 vendor repo with distro fallback" 0 \
    probe_docker plan_docker apply_docker verify_docker "containers"
  register_pkg_module "podman" "Podman" "daemonless containers" 0 "containers" "podman" ""
  register_pkg_module "lxc" "LXC" "linux containers" 0 "containers" "lxc" ""
  register_pkg_module "libvirt" "Libvirt/KVM" "qemu-kvm libvirt virtinst" 0 "containers" \
    "qemu-kvm libvirt-daemon-system virtinst" "libvirtd"

  register_pkg_module "wireguard" "WireGuard" "wireguard tools" 0 "network" "wireguard wireguard-tools" ""
  register_pkg_module "openvpn" "OpenVPN" "openvpn" 0 "network" "openvpn" "openvpn"
  register_pkg_module "strongswan" "strongSwan" "IPsec VPN" 0 "network" "strongswan" "strongswan-starter"
  register_pkg_module "bind9" "BIND9" "authoritative/recursive DNS" 0 "network" "bind9 bind9-utils" "named"
  register_pkg_module "unbound" "Unbound" "validating resolver" 0 "network" "unbound" "unbound"
  register_pkg_module "dnsmasq" "dnsmasq" "DNS/DHCP helper" 0 "network" "dnsmasq" "dnsmasq"
  register_pkg_module "kea" "Kea DHCP" "kea-dhcp4-server" 0 "network" "kea-dhcp4-server" "kea-dhcp4-server"
  register_pkg_module "nfs" "NFS server" "nfs-kernel-server" 0 "network" "nfs-kernel-server" "nfs-server"
  register_pkg_module "avahi" "Avahi" "mDNS/DNS-SD" 0 "network" "avahi-daemon" "avahi-daemon"
  register_pkg_module "snmp" "SNMP" "snmpd snmp" 0 "network" "snmpd snmp" "snmpd"
  register_pkg_module "keepalived" "Keepalived" "VRRP failover" 0 "network" "keepalived" "keepalived"
  register_pkg_module "frr" "FRR" "BGP OSPF routing" 0 "network" "frr" "frr"
  register_pkg_module "bird" "BIRD" "bird2 routing daemon" 0 "network" "bird2" "bird"
  register_pkg_module "nmap" "Nmap" "network mapper" 0 "network" "nmap" ""
  register_pkg_module "tcpdump" "Packet tools" "tcpdump wireshark-common" 0 "network" "tcpdump wireshark-common" ""

  register_pkg_module "ffmpeg" "FFmpeg" "audio/video toolkit" 0 "media" "ffmpeg" ""
  register_pkg_module "audio" "Audio stack" "ALSA PipeWire WirePlumber" 0 "media" \
    "alsa-utils pipewire pipewire-pulse wireplumber pulseaudio-utils" ""
  register_pkg_module "sox" "SoX" "swiss army knife of sound" 0 "media" "sox libsox-fmt-all" ""
  register_pkg_module "imagemagick" "ImageMagick" "image conversion" 0 "media" "imagemagick" ""
  register_pkg_module "mediainfo" "MediaInfo" "media metadata" 0 "media" "mediainfo" ""
  register_pkg_module "ytdlp" "yt-dlp" "media downloader" 0 "media" "yt-dlp" ""
  register_pkg_module "mpd" "MPD" "music player daemon" 0 "media" "mpd mpc" "mpd"
  register_pkg_module "icecast" "Icecast" "streaming media server" 0 "media" "icecast2" "icecast2"
  register_pkg_module "vlc" "VLC" "media player" 0 "media" "vlc" ""
  register_pkg_module "obs" "OBS Studio" "recording and streaming" 0 "media" "obs-studio" ""
  register_module "Jellyfin" "Jellyfin" "vendor deb822 media server on port 8096" 0 \
    probe_jellyfin plan_jellyfin apply_jellyfin verify_jellyfin "media"
  register_module "Plex" "Plex" "vendor deb822 media server on port 32400" 0 \
    probe_plex plan_plex apply_plex verify_plex "media"

  register_pkg_module "cockpit" "Cockpit" "web admin console" 0 "monitor" "cockpit" "cockpit"
  register_pkg_module "netdata" "Netdata" "real-time monitoring" 0 "monitor" "netdata" "netdata"
  register_pkg_module "prometheus" "Prometheus node" "prometheus-node-exporter" 0 "monitor" "prometheus-node-exporter" "prometheus-node-exporter"
  register_pkg_module "zabbix" "Zabbix agent" "zabbix-agent" 0 "monitor" "zabbix-agent" "zabbix-agent"
  register_pkg_module "glances" "Glances" "system monitor" 0 "monitor" "glances" ""
  register_module "nagioscore" "Nagios Core" "distro nagios4 monitoring server" 0 \
    probe_nagioscore plan_nagioscore apply_nagioscore verify_nagioscore "monitor"
  register_module "nagiosxi" "Nagios XI" "latest Nagios XI tarball installer" 0 \
    probe_nagiosxi plan_nagiosxi apply_nagiosxi verify_nagiosxi "monitor"

  register_module "ops" "Ops hygiene" "journald limits logrotate summary" 0 \
    probe_ops plan_ops apply_ops verify_ops "ops"
}

list_modules() {
  local id
  printf '%-12s %-12s %-4s %s\n' "ID" "CATEGORY" "DEF" "TITLE"
  for id in "${MOD_ORDER[@]}"; do
    printf '%-12s %-12s %-4s %s\n' \
      "${id}" "${MOD_CAT[${id}]:-custom}" "${MOD_DEFAULT[${id}]:-0}" "${MOD_TITLE[${id}]:-}"
  done
}

dispatch_modules() {
  local phase="$1"
  local id rc
  for id in "${MOD_ORDER[@]}"; do
    [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]] || continue
    if [[ "${phase}" == "verify" ]] && [[ "${MOD_STATUS[${id}]:-}" == "FAIL" ]]; then
      log_warn "Skipping verify for ${id}; apply already failed"
      continue
    fi
    if [[ "${phase}" == "apply" ]] && [[ "${MOD_STATUS[${id}]:-}" == "FAIL" ]]; then
      log_warn "Probe failed for ${id}; still attempting apply"
      MOD_STATUS["${id}"]="WAIT"
    fi
    CURRENT_MODULE="${id}"
    MOD_STATUS["${id}"]="$(printf '%s' "${phase}" | tr '[:lower:]' '[:upper:]')"
    if [[ "${phase}" == "probe" ]]; then
      MOD_STATUS["${id}"]="PROBE"
    elif [[ "${phase}" == "apply" ]]; then
      MOD_STATUS["${id}"]="RUN"
    fi
    log_info "Module ${id} phase ${phase}"
    rc=0
    module_invoke "${id}" "${phase}" || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
      record_module_failure "${id}" "${phase}" "${rc}"
      CURRENT_MODULE=""
      continue
    fi
    if [[ "${phase}" == "verify" ]]; then
      MOD_STATUS["${id}"]="OK"
      state_set_module "${id}" "OK"
    elif [[ "${phase}" == "apply" && "${DRY_RUN}" -eq 1 ]]; then
      MOD_STATUS["${id}"]="OK"
    elif [[ "${phase}" == "probe" ]]; then
      MOD_STATUS["${id}"]="WAIT"
    fi
  done
  CURRENT_MODULE=""
}

## === SECTION 60: OPTIONAL DROP-IN LOADER ===

load_dropins() {
  if [[ -z "${DROPIN_DIR}" ]]; then
    resolve_paths
  fi
  if [[ ! -d "${DROPIN_DIR}" ]]; then
    log_info "No drop-in directory at ${DROPIN_DIR}"
    return 0
  fi
  local file mode owner
  local found=0
  for file in "${DROPIN_DIR}"/*.sh; do
    [[ -e "${file}" ]] || continue
    found=1
    mode="$(stat -c '%a' "${file}" 2>/dev/null || echo 000)"
    owner="$(stat -c '%U' "${file}" 2>/dev/null || echo unknown)"
    if [[ "${mode}" =~ [2367]$ ]]; then
      log_warn "Skipping world-writable drop-in ${file} (mode ${mode})"
      continue
    fi
    if [[ "${owner}" != "root" && "${IS_ROOT}" -eq 1 ]]; then
      log_warn "Drop-in ${file} is owned by ${owner}; loading anyway after permission check"
    fi
    log_info "Loading drop-in ${file}"
    # shellcheck disable=SC1090
    . "${file}"
  done
  if [[ "${found}" -eq 0 ]]; then
    log_info "Drop-in directory ${DROPIN_DIR} has no *.sh modules"
  fi
}

## === SECTION 70: CLI PARSER & ORCHESTRATOR ===

usage() {
  cat <<EOF
${BOOTSTRAP_NAME} ${BOOTSTRAP_VERSION} — Ubuntu LTS bootstrap (BBS/ANSI CLI)

Usage: sudo ./bootstrap-ubuntu.sh [options]

Selection:
  --tui                      Force interactive BBS checklist
  --no-tui                   Disable TUI (CI/SSH without TTY)
  --select <m1,m2,...>       Comma-separated module ids (see --list-modules)
  --list-modules             Print the built-in and drop-in catalog
  --list-profiles            Print named profiles and the modules each one selects
  --list-php-ext             Print PHP extensions, Composer, and current candidates
  --php-ext <e1,e2,...>      PHP extensions to install with the php module; include composer to install Composer
  --profile <name>           workstation | dev-workstation | edge-proxy | db-node | homelab | directory | mail-node | media-node
  --theme <name>             amber | cyan | green | mono
  --yes                      Confirm apply without a prompt (required with --no-tui)
  --replace-db               Confirm MySQL/MariaDB replacement in non-interactive mode

Safety:
  --dry-run                  Print planned actions; no system mutations
  --check-updates            Show installed vs candidate versions
  --refresh                  Force apt-get update even if already cached this run
  --rollback <timestamp>     Restore files from /var/backups/bootstrap-ubuntu/<timestamp>
  --export-profile <path>    Write KEY=VALUE profile
  --import-profile <path>    Read KEY=VALUE profile

Paths:
  --dropin-dir <path>        Override ./modules beside this script
  --log-dir <path>           Override /var/log/bootstrap-ubuntu
  -h, --help                 Show this help

TUI keys: Up/Down j/k, PgUp/PgDn, Space toggle, m repo AUTO/DISTRO/VENDOR,
          Space on php opens the extension submenu, e reopens that submenu,
          p preset dev/edge/db/directory/mail/media,
          a all, n none, d preview, Enter confirm, q quit
EOF
}

parse_cli() {
  while (($# > 0)); do
    case "$1" in
      --tui)
        MODE_TUI="yes"
        ;;
      --no-tui)
        MODE_TUI="no"
        ;;
      --select)
        shift
        [[ $# -gt 0 ]] || die "--select requires a value"
        SELECT_CSV="$1"
        ;;
      --list-modules)
        LIST_MODULES=1
        ;;
      --list-php-ext)
        LIST_PHP_EXT=1
        ;;
      --list-profiles)
        LIST_PROFILES=1
        ;;
      --php-ext)
        shift
        [[ $# -gt 0 ]] || die "--php-ext requires a value"
        PHP_EXT_CSV="$1"
        ;;
      --profile)
        shift
        [[ $# -gt 0 ]] || die "--profile requires a value"
        PROFILE="$1"
        ;;
      --theme)
        shift
        [[ $# -gt 0 ]] || die "--theme requires a value"
        THEME="$1"
        case "${THEME}" in
          amber | cyan | green | mono) ;;
          *) die "Unknown theme '${THEME}'" ;;
        esac
        ;;
      --dry-run)
        DRY_RUN=1
        ;;
      --check-updates)
        CHECK_UPDATES=1
        ;;
      --refresh)
        REFRESH_APT=1
        ;;
      --export-profile)
        shift
        [[ $# -gt 0 ]] || die "--export-profile requires a path"
        EXPORT_PROFILE_PATH="$1"
        ;;
      --import-profile)
        shift
        [[ $# -gt 0 ]] || die "--import-profile requires a path"
        IMPORT_PROFILE_PATH="$1"
        ;;
      --rollback)
        shift
        [[ $# -gt 0 ]] || die "--rollback requires a timestamp"
        ROLLBACK_TS="$1"
        ;;
      --dropin-dir)
        shift
        [[ $# -gt 0 ]] || die "--dropin-dir requires a path"
        DROPIN_DIR="$1"
        ;;
      --log-dir)
        shift
        [[ $# -gt 0 ]] || die "--log-dir requires a path"
        LOG_DIR="$1"
        ;;
      --yes)
        ASSUME_YES=1
        ;;
      --replace-db)
        ASSUME_REPLACE_DB=1
        ;;
      -h | --help)
        SHOW_HELP=1
        ;;
      *)
        die "Unknown argument: $1"
        ;;
    esac
    shift
  done
}

cleanup() {
  local rc=$?
  tui_restore
  release_lock
  if [[ -n "${DIFF_DIR}" && -d "${DIFF_DIR}" && "${BOOTSTRAP_KEEP_DIFF:-0}" != "1" ]]; then
    rm -rf "${DIFF_DIR}"
  fi
  return "${rc}"
}

on_interrupt() {
  local sig="$1"
  if [[ "${INTERRUPT_MARKED}" -eq 0 ]]; then
    INTERRUPT_MARKED=1
    log_error "Interrupted by ${sig}"
    if [[ -n "${CURRENT_MODULE}" ]]; then
      MOD_STATUS["${CURRENT_MODULE}"]="FAIL"
      state_set_module "${CURRENT_MODULE}" "FAIL" || true
    fi
    if [[ -n "${LOG_FILE}" ]]; then
      printf 'Interrupted. Log: %s\n' "${LOG_FILE}" >&2
    fi
  fi
  tui_restore
  release_lock
  exit 130
}

install_traps() {
  trap 'cleanup' EXIT
  trap 'on_interrupt SIGINT' INT
  trap 'on_interrupt SIGTERM' TERM
}

build_plan() {
  PLAN_LINES=()
  local id
  for id in "${MOD_ORDER[@]}"; do
    if [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]]; then
      module_invoke "${id}" plan
    else
      MOD_STATUS["${id}"]="SKIP"
    fi
  done
}

print_plan() {
  local line
  printf 'Planned actions (%s):\n' "$([[ ${DRY_RUN} -eq 1 ]] && echo dry-run || echo apply)"
  for line in "${PLAN_LINES[@]}"; do
    printf '  - %s\n' "${line}"
  done
}

check_updates_report() {
  log_info "Phase CHECK-UPDATES"
  local id pkg
  local -a pkgs=()
  for id in "${MOD_ORDER[@]}"; do
    [[ "${MOD_SELECTED[${id}]:-0}" -eq 1 ]] || continue
    if [[ -n "${MOD_PKGS[${id}]:-}" ]]; then
      pkgs=()
      while IFS= read -r pkg; do
        [[ -z "${pkg}" ]] && continue
        pkgs+=("${pkg}")
      done < <(split_words "${MOD_PKGS[${id}]}")
    else
      case "${id}" in
        base) pkgs=(ca-certificates curl gnupg jq unzip ufw fail2ban unattended-upgrades) ;;
        python) pkgs=(build-essential python3-venv python3-dev pkg-config) ;;
        python3.*) pkgs=("python${id#python}") ;;
        nginx) pkgs=(nginx) ;;
        mysql) pkgs=(mysql-server) ;;
        postgres) pkgs=(postgresql postgresql-contrib) ;;
        samba) pkgs=(samba smbclient cifs-utils) ;;
        nextcloud) pkgs=(nginx php-fpm mariadb-server redis-server) ;;
        php)
          pkgs=(php-cli php-fpm)
          while IFS= read -r pkg; do
            [[ -z "${pkg}" ]] && continue
            pkgs+=("${pkg}")
          done < <(php_ext_selected_pkgs)
          ;;
        awscli) pkgs=(curl unzip) ;;
        origin) pkgs=(curl) ;;
        Jellyfin|jellyfin) pkgs=(jellyfin) ;;
        Plex|plex) pkgs=(plexmediaserver) ;;
        nagioscore) pkgs=(nagios4 nagios4-cgi monitoring-plugins) ;;
        nagiosxi) pkgs=(curl tar) ;;
        docker) pkgs=(docker-ce docker.io) ;;
        ops) pkgs=(logrotate) ;;
        *) pkgs=() ;;
      esac
    fi
    for pkg in "${pkgs[@]}"; do
      printf '%s %s: %s\n' "${id}" "${pkg}" "$(repo_policy_info "${pkg}")"
    done
  done
}

confirm_review() {
  print_plan
  confirm_db_replacement
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_info "DRY-RUN: skipping confirmation"
    return 0
  fi
  if [[ "${ASSUME_YES}" -eq 1 ]]; then
    return 0
  fi
  if want_tui; then
    printf 'Apply these changes? [y/N] '
    local ans=""
    read -r ans || true
    case "${ans}" in
      y | Y | yes | YES) return 0 ;;
      *) die "Aborted at review" ;;
    esac
  fi
  die "Confirmation required: re-run with --yes (non-interactive) or use the TUI"
}

select_phase() {
  log_info "Phase SELECT"
  prepare_empty_checklist
  if [[ -n "${IMPORT_PROFILE_PATH}" ]]; then
    import_profile "${IMPORT_PROFILE_PATH}"
  fi
  if [[ -n "${PROFILE}" && -z "${IMPORT_PROFILE_PATH}" ]]; then
    apply_named_profile "${PROFILE}"
  fi
  if [[ -n "${SELECT_CSV}" ]]; then
    apply_select_csv "${SELECT_CSV}"
  fi
  if [[ -n "${PHP_EXT_CSV}" ]]; then
    apply_php_ext_csv "${PHP_EXT_CSV}"
  fi
  if want_tui; then
    if ! is_tty; then
      die "--tui requires a TTY"
    fi
    tui_select_loop
  else
    if [[ -z "${SELECT_CSV}" && -z "${PROFILE}" && -z "${IMPORT_PROFILE_PATH}" && -z "${PHP_EXT_CSV}" ]]; then
      die "Non-interactive mode requires --select or --profile (or --import-profile)"
    fi
  fi
  local selected
  selected="$(selected_modules || true)"
  if [[ -z "${selected}" ]]; then
    die "No modules selected"
  fi
  log_info "Selected modules: ${selected//$'\n'/,}"
  log_info "Unchecked modules are left installed"
}

report_phase() {
  log_info "Phase REPORT"
  local id note
  printf '\n=== bootstrap-ubuntu summary run_id=%s ===\n' "${RUN_ID}"
  for id in "${MOD_ORDER[@]}"; do
    printf '  %-8s selected=%s status=%s repo=%s\n' \
      "${id}" "${MOD_SELECTED[${id}]:-0}" "$(state_get_module "${id}")" "${MOD_REPO_MODE[${id}]:-AUTO}"
  done
  if ((FAIL_COUNT > 0)); then
    printf '\nFailures (%s). Remaining selected modules were still attempted.\n' "${FAIL_COUNT}"
    for note in "${FAIL_NOTES[@]}"; do
      printf '  - %s\n' "${note}"
    done
  else
    printf '\nNo module failures recorded.\n'
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf 'Dry-run complete. No system files were modified.\n'
    printf 'Rollback note: a real run stores file backups under /var/backups/bootstrap-ubuntu/<RUN_ID>/.\n'
    printf 'Restore them with: sudo ./bootstrap-ubuntu.sh --rollback <RUN_ID>\n'
  else
    printf 'Log: %s\n' "${LOG_FILE}"
    printf 'Backups: %s\n' "${RUN_BACKUP_DIR}"
    printf 'State: %s\n' "${STATE_FILE}"
    printf 'Rollback note: restore files from this run with:\n'
    printf '  sudo ./bootstrap-ubuntu.sh --rollback %s\n' "${RUN_ID}"
  fi
}

main() {
  bootstrap_init_runtime
  parse_cli "$@"
  if [[ "${SHOW_HELP}" -eq 1 ]]; then
    usage
    return 0
  fi
  install_traps
  init_builtin_modules
  if [[ "${LIST_MODULES}" -eq 1 ]]; then
    load_dropins
    python_register_versions
    list_modules
    return 0
  fi
  if [[ "${LIST_PHP_EXT}" -eq 1 ]]; then
    list_php_ext
    return 0
  fi
  if [[ "${LIST_PROFILES}" -eq 1 ]]; then
    list_profiles
    return 0
  fi
  if [[ -n "${ROLLBACK_TS}" ]]; then
    resolve_target_user
    require_root_for_mutation
    acquire_lock
    state_init
    rollback_run "${ROLLBACK_TS}"
    return 0
  fi
  preflight
  log_info "Preflight complete"
  require_root_for_mutation
  acquire_lock
  state_init
  load_dropins
  python_register_versions
  select_phase
  if [[ -n "${EXPORT_PROFILE_PATH}" ]]; then
    export_profile "${EXPORT_PROFILE_PATH}"
    if [[ "${DRY_RUN}" -eq 1 && -z "${SELECT_CSV}" && -z "${PROFILE}" ]]; then
      return 0
    fi
  fi
  log_info "Phase PROBE"
  ensure_runtime_indexes
  dispatch_modules probe
  report_runtime_candidates
  if [[ "${CHECK_UPDATES}" -eq 1 ]]; then
    log_info "Phase CHECK-UPDATES already included in the runtime candidate report"
  fi
  log_info "Phase REVIEW"
  build_plan
  confirm_review
  require_root_for_mutation
  log_info "Phase APPLY"
  dispatch_modules apply
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    log_info "Phase VERIFY"
    dispatch_modules verify
  fi
  report_phase
  if ((FAIL_COUNT > 0)); then
    return 1
  fi
}

if ! bootstrap_script_is_sourced; then
  bootstrap_init_runtime
  main "$@"
fi
