#!/usr/bin/env bats
# Tests for bootstrap-ubuntu.sh: CLI flags, dry-run, repo fallback, toggles, idempotency.

setup() {
  ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
  SCRIPT="${ROOT}/bootstrap-ubuntu.sh"
  export BOOTSTRAP_TESTING=1
  export BOOTSTRAP_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  export BOOTSTRAP_BACKUP_DIR="${BATS_TEST_TMPDIR}/backups"
  export BOOTSTRAP_LOG_DIR="${BATS_TEST_TMPDIR}/logs"
  export BOOTSTRAP_DROPIN_DIR="${BATS_TEST_TMPDIR}/modules.d"
  export BOOTSTRAP_LOCK_FILE="${BATS_TEST_TMPDIR}/bootstrap.lock"
  export BOOTSTRAP_APT_KEYRING_DIR="${BATS_TEST_TMPDIR}/keyrings"
  export BOOTSTRAP_APT_SOURCES_DIR="${BATS_TEST_TMPDIR}/sources.list.d"
  export BOOTSTRAP_PROBE_TIMEOUT=2
  export BOOTSTRAP_PROBE_RETRIES=1
  mkdir -p "${BOOTSTRAP_STATE_DIR}" "${BOOTSTRAP_BACKUP_DIR}" "${BOOTSTRAP_LOG_DIR}" \
    "${BOOTSTRAP_DROPIN_DIR}" "${BOOTSTRAP_APT_KEYRING_DIR}" "${BOOTSTRAP_APT_SOURCES_DIR}"
}

teardown() {
  if [ -n "${BATS_TEST_TMPDIR:-}" ] && [ -d "${BATS_TEST_TMPDIR}" ]; then
    if [ "$(id -u)" -eq 0 ]; then
      rm -rf "${BATS_TEST_TMPDIR}/backups" "${BATS_TEST_TMPDIR}/state" "${BATS_TEST_TMPDIR}/logs" || true
    elif sudo -n true 2>/dev/null; then
      sudo -n rm -rf "${BATS_TEST_TMPDIR}/backups" "${BATS_TEST_TMPDIR}/state" "${BATS_TEST_TMPDIR}/logs" || true
    fi
  fi
}

load_script() {
  # shellcheck disable=SC1090
  . "${SCRIPT}"
  bootstrap_init_runtime
  init_builtin_modules
}

@test "script exists and is bash 5 compatible syntax" {
  [ -f "${SCRIPT}" ]
  run bash -n "${SCRIPT}"
  [ "${status}" -eq 0 ]
}

@test "--help exits 0 and lists core flags" {
  run bash "${SCRIPT}" --help
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"--dry-run"* ]]
  [[ "${output}" == *"--select"* ]]
  [[ "${output}" == *"--profile"* ]]
  [[ "${output}" == *"--rollback"* ]]
  [[ "${output}" == *"--theme"* ]]
  [[ "${output}" == *"--no-tui"* ]]
  [[ "${output}" == *"--list-modules"* ]]
  [[ "${output}" == *"--list-profiles"* ]]
  [[ "${output}" == *"--replace-db"* ]]
}

@test "unknown flag fails loudly" {
  run bash "${SCRIPT}" --definitely-not-a-flag
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Unknown argument"* ]]
}

@test "invalid theme is rejected" {
  run bash "${SCRIPT}" --theme neon --help
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Unknown theme"* ]]
}

@test "invalid profile is rejected" {
  run bash "${SCRIPT}" --no-tui --profile not-a-profile --dry-run
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Unknown profile"* ]]
}

@test "unknown module in --select is rejected" {
  run bash "${SCRIPT}" --no-tui --select base,nope --dry-run
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Unknown module"* ]]
}

@test "non-interactive apply without --yes fails confirmation" {
  if [ "$(id -u)" -eq 0 ]; then
    run bash "${SCRIPT}" --no-tui --select ops
  elif sudo -n true 2>/dev/null; then
    run sudo -n env \
      BOOTSTRAP_STATE_DIR="${BOOTSTRAP_STATE_DIR}" \
      BOOTSTRAP_BACKUP_DIR="${BOOTSTRAP_BACKUP_DIR}" \
      BOOTSTRAP_LOG_DIR="${BOOTSTRAP_LOG_DIR}" \
      BOOTSTRAP_DROPIN_DIR="${BOOTSTRAP_DROPIN_DIR}" \
      BOOTSTRAP_LOCK_FILE="${BOOTSTRAP_LOCK_FILE}" \
      bash "${SCRIPT}" --no-tui --select ops
  else
    skip "requires root or passwordless sudo to reach confirmation"
  fi
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Confirmation required"* ]]
}

@test "non-interactive mode without selection fails" {
  run bash "${SCRIPT}" --no-tui --dry-run
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"requires --select or --profile"* ]]
}

@test "--dry-run --no-tui --select base prints planned actions" {
  run bash "${SCRIPT}" --dry-run --no-tui --select base --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"DRY-RUN"* ]]
  [[ "${output}" == *"base: install"* ]]
  [[ "${output}" == *"Dry-run complete"* ]]
}

@test "--dry-run does not write production state or apt sources" {
  local marker="${BATS_TEST_TMPDIR}/marker"
  : >"${marker}"
  run bash "${SCRIPT}" --dry-run --no-tui --select base,ops
  [ "${status}" -eq 0 ]
  [ ! -f /var/lib/bootstrap-ubuntu/state.json ] || [ /var/lib/bootstrap-ubuntu/state.json -ot "${marker}" ]
  [ ! -f /etc/apt/sources.list.d/nginx.sources ] || [ /etc/apt/sources.list.d/nginx.sources -ot "${marker}" ]
}

@test "--profile dev-workstation selects expected modules in dry-run" {
  run bash "${SCRIPT}" --dry-run --no-tui --profile dev-workstation
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"python:"* ]]
  [[ "${output}" == *"docker:"* ]]
  [[ "${output}" == *"ops:"* ]]
}

@test "toggle state flips module selection" {
  load_script
  [ "${MOD_SELECTED[base]}" -eq 0 ]
  [ "${MOD_SELECTED[cli]}" -eq 0 ]
  [ "${MOD_SELECTED[python]}" -eq 0 ]
  [ "${MOD_SELECTED[ops]}" -eq 0 ]
  mod_toggle base
  [ "${MOD_SELECTED[base]}" -eq 1 ]
  mod_toggle base
  [ "${MOD_SELECTED[base]}" -eq 0 ]
}

@test "checklist starts empty even when modules are already installed" {
  load_script
  prepare_empty_checklist
  local id ext
  for id in "${MOD_ORDER[@]}"; do
    [ "${MOD_SELECTED[${id}]}" -eq 0 ]
  done
  for ext in "${PHP_EXT_ORDER[@]}"; do
    [ "${PHP_EXT_SELECTED[${ext}]:-0}" -eq 0 ]
  done
  [ "${PHP_COMPOSER_SELECTED}" -eq 0 ]
  [ "${MOD_DEFAULT[base]}" -eq 0 ]
  [ "${MOD_DEFAULT[ops]}" -eq 0 ]
}

@test "unchecked modules are left installed" {
  run bash "${SCRIPT}" --dry-run --no-tui --select base --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Unchecked modules are left installed"* ]]
  [[ "${output}" != *"apt-get remove"* ]]
  [[ "${output}" != *"apt-get purge"* ]]
  run grep -E 'apt-get (remove|purge)|pkg_remove' "${SCRIPT}"
  [ "${status}" -ne 0 ]
}

@test "python menu offers the newest three versions and leaves the system interpreter unchecked" {
  local sys minor
  sys="$(python3 -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])')"
  minor="$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
  run bash "${SCRIPT}" --list-modules
  [ "${status}" -eq 0 ]
  version_rows="$(printf '%s\n' "${output}" | grep -cE '^python3\.[0-9]+[[:space:]]')"
  [ "${version_rows}" -ge 3 ]
  [[ "${output}" == *"python${minor}"* ]]
  load_script
  resolve_target_user
  prepare_empty_checklist
  [ "${MOD_SELECTED[python${minor}]}" -eq 0 ]
  [[ "${MOD_DESC[python${minor}]}" == *"installed Python ${sys}"* ]]
  run bash "${SCRIPT}" --dry-run --no-tui --select "python${minor}" --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"python${minor}:"* ]]
  [[ "${output}" == *"installed Python ${sys}"* ]]
}

@test "--list-profiles prints grouped setups" {
  run bash "${SCRIPT}" --list-profiles
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"workstation"* ]]
  [[ "${output}" == *"dev-workstation"* ]]
  [[ "${output}" == *"homelab"* ]]
  [[ "${output}" == *"media-node"* ]]
}

@test "--profile still selects a grouped setup after the empty start" {
  load_script
  prepare_empty_checklist
  apply_named_profile "dev-workstation"
  [ "${MOD_SELECTED[python]}" -eq 1 ]
  [ "${MOD_SELECTED[docker]}" -eq 1 ]
  [ "${MOD_SELECTED[nginx]}" -eq 0 ]
}

@test "select all and select none update every module" {
  load_script
  mod_select_none
  local id
  for id in "${MOD_ORDER[@]}"; do
    [ "${MOD_SELECTED[${id}]}" -eq 0 ]
  done
  mod_select_all
  for id in "${MOD_ORDER[@]}"; do
    [ "${MOD_SELECTED[${id}]}" -eq 1 ]
  done
}

@test "repo mode cycles AUTO -> DISTRO -> VENDOR -> AUTO" {
  load_script
  [ "${MOD_REPO_MODE[nginx]}" = "AUTO" ]
  mod_cycle_repo nginx
  [ "${MOD_REPO_MODE[nginx]}" = "DISTRO" ]
  mod_cycle_repo nginx
  [ "${MOD_REPO_MODE[nginx]}" = "VENDOR" ]
  mod_cycle_repo nginx
  [ "${MOD_REPO_MODE[nginx]}" = "AUTO" ]
}

@test "preset cycle applies dev module set" {
  load_script
  apply_preset dev
  [ "${MOD_SELECTED[base]}" -eq 1 ]
  [ "${MOD_SELECTED[python]}" -eq 1 ]
  [ "${MOD_SELECTED[docker]}" -eq 1 ]
  [ "${MOD_SELECTED[nginx]}" -eq 0 ]
  [ "${MOD_SELECTED[mysql]}" -eq 0 ]
}

@test "repo_ensure_deb822 falls back when vendor probe fails" {
  load_script
  DRY_RUN=1
  OS_CODENAME="noble"
  OS_ARCH="amd64"
  RUN_ID="testfallback"
  export BOOTSTRAP_FORCE_PROBE_FAIL=1
  local rc=0
  repo_ensure_deb822 "nginx" "https://nginx.org/packages/ubuntu" "noble" "nginx" \
    "https://nginx.org/keys/nginx_signing.key" "amd64" || rc=$?
  [ "${rc}" -eq 2 ]
  [ "${MOD_REPO_EFFECTIVE[nginx]}" = "DISTRO" ]
  [ ! -f "${BOOTSTRAP_APT_SOURCES_DIR}/nginx.sources" ]
}

@test "repo fallback is reported during nginx probe" {
  load_script
  DRY_RUN=1
  OS_CODENAME="noble"
  OS_ARCH="amd64"
  SSH_PORT=22
  MEM_TOTAL_MB=2048
  MOD_REPO_MODE[nginx]="AUTO"
  export BOOTSTRAP_FORCE_PROBE_FAIL=1
  probe_nginx
  [ "${MOD_REPO_EFFECTIVE[nginx]}" = "DISTRO" ]
}

@test "write_file_atomic is idempotent for identical content" {
  load_script
  DRY_RUN=0
  IS_ROOT=1
  RUN_ID="idem1"
  STATE_DIR="${BOOTSTRAP_STATE_DIR}"
  BACKUP_DIR="${BOOTSTRAP_BACKUP_DIR}"
  STATE_FILE="${STATE_DIR}/state.json"
  RUN_BACKUP_DIR="${BACKUP_DIR}/${RUN_ID}"
  mkdir -p "${STATE_DIR}" "${RUN_BACKUP_DIR}/files" "${RUN_BACKUP_DIR}/diffs"
  printf '%s\n' '{"schema":1,"runs":[],"modules":{},"files":[]}' >"${STATE_FILE}"

  local target="${BATS_TEST_TMPDIR}/idem.conf"
  printf '%s\n' "alpha=1" | write_file_atomic "${target}" "0644"
  [ -f "${target}" ]
  local first
  first="$(cat "${target}")"
  printf '%s\n' "alpha=1" | write_file_atomic "${target}" "0644"
  [ "$(cat "${target}")" = "${first}" ]
  printf '%s\n' "alpha=2" | write_file_atomic "${target}" "0644"
  [ "$(cat "${target}")" = $'alpha=2' ]
  [ -d "${RUN_BACKUP_DIR}/files" ]
}

@test "deb822 sources write is idempotent across two identical runs" {
  load_script
  DRY_RUN=0
  RUN_ID="idem2"
  STATE_DIR="${BOOTSTRAP_STATE_DIR}"
  BACKUP_DIR="${BOOTSTRAP_BACKUP_DIR}"
  STATE_FILE="${STATE_DIR}/state.json"
  RUN_BACKUP_DIR="${BACKUP_DIR}/${RUN_ID}"
  APT_SOURCES_DIR="${BOOTSTRAP_APT_SOURCES_DIR}"
  APT_KEYRING_DIR="${BOOTSTRAP_APT_KEYRING_DIR}"
  mkdir -p "${STATE_DIR}" "${RUN_BACKUP_DIR}/files" "${RUN_BACKUP_DIR}/diffs"
  printf '%s\n' '{"schema":1,"runs":[],"modules":{},"files":[]}' >"${STATE_FILE}"

  local content
  content="$(cat <<'EOF'
Types: deb
URIs: https://example.invalid/ubuntu
Suites: noble
Components: main
Architectures: amd64
Signed-By: /tmp/example.gpg
EOF
)"
  printf '%s\n' "${content}" | write_file_atomic "${APT_SOURCES_DIR}/example.sources" "0644"
  printf '%s\n' "${content}" | write_file_atomic "${APT_SOURCES_DIR}/example.sources" "0644"
  local count
  count="$(grep -c '^Types: deb$' "${APT_SOURCES_DIR}/example.sources")"
  [ "${count}" -eq 1 ]
}

@test "--export-profile writes KEY=VALUE selection" {
  local profile="${BATS_TEST_TMPDIR}/profile.env"
  run bash "${SCRIPT}" --dry-run --no-tui --select base,ops --export-profile "${profile}"
  [ "${status}" -eq 0 ]
  [ -f "${profile}" ]
  grep -q '^SELECT=base,ops$' "${profile}"
  grep -q '^THEME=' "${profile}"
}

@test "failing sshd -T does not abort preflight" {
  local fakebin="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "${fakebin}"
  cat >"${fakebin}/sshd" <<'EOF'
#!/bin/sh
echo "sshd: no hostkeys available -- exiting." >&2
exit 1
EOF
  chmod +x "${fakebin}/sshd"
  run env PATH="${fakebin}:${PATH}" bash "${SCRIPT}" --dry-run --no-tui --select base --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Detected SSH port:"* ]]
  [[ "${output}" == *"Dry-run complete"* ]]
}

@test "--tui draws the checklist on a pty and accepts quit" {
  run python3 - "${SCRIPT}" <<'PY'
import os, pty, select, sys, time

script = sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp("bash", ["bash", script, "--tui", "--dry-run", "--theme", "mono"])

buf = b""
deadline = time.time() + 8
saw_ui = False
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.2)
    if fd in ready:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        if b"[ ]" in buf and b"bootstrap-ubuntu" in buf:
            saw_ui = True
            if b"[X]" in buf:
                sys.stderr.write("TUI started with a checked module\n")
                sys.exit(1)
            os.write(fd, b"q")
            break

# Drain remaining output after quit.
end = time.time() + 3
while time.time() < end:
    ready, _, _ = select.select([fd], [], [], 0.2)
    if fd not in ready:
        continue
    try:
        chunk = os.read(fd, 4096)
    except OSError:
        break
    if not chunk:
        break
    buf += chunk

try:
    os.close(fd)
except OSError:
    pass
_, status = os.waitpid(pid, 0)
sys.stdout.buffer.write(buf)
if not saw_ui:
    sys.stderr.write("TUI checklist was not rendered\n")
    sys.exit(1)
sys.exit(0 if os.WIFEXITED(status) else 1)
PY
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"[ ]"* ]]
  [[ "${output}" != *"[X]"* ]]
}

@test "--tui opens the PHP extension submenu when php is selected" {
  load_script
  python_register_versions
  php_idx="$(mod_index_of php)"
  run python3 - "${SCRIPT}" "${php_idx}" <<'PY'
import os, pty, select, sys, time, signal

script = sys.argv[1]
php_idx = int(sys.argv[2])
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp("bash", ["bash", script, "--tui", "--dry-run", "--theme", "mono"])

def read_until(pred, timeout):
    buf = b""
    deadline = time.time() + timeout
    while time.time() < deadline:
        ready, _, _ = select.select([fd], [], [], 0.2)
        if fd not in ready:
            continue
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        if pred(buf):
            return buf
    return buf

buf = read_until(lambda b: b"[ ]" in b and b"bootstrap-ubuntu" in b, 10)
if b"[ ]" not in buf:
    sys.stderr.write("TUI checklist was not rendered\n")
    os.kill(pid, signal.SIGKILL)
    sys.exit(1)

for _ in range(php_idx):
    os.write(fd, b"j")
    time.sleep(0.03)
os.write(fd, b" ")
buf += read_until(lambda b: b"composer" in b and b"space toggle" in b and b"PHP" in b, 8)
if b"composer" not in buf or b"PHP" not in buf:
    sys.stderr.write("PHP extension submenu was not rendered\n")
    os.kill(pid, signal.SIGKILL)
    sys.exit(1)

os.write(fd, b"\r")
time.sleep(0.2)
os.write(fd, b"q")
buf += read_until(lambda b: False, 2)

try:
    os.close(fd)
except OSError:
    pass
try:
    _, status = os.waitpid(pid, os.WNOHANG)
    if status == 0:
        time.sleep(0.5)
        waited, status = os.waitpid(pid, os.WNOHANG)
        if waited == 0:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
except ChildProcessError:
    status = 0
sys.stdout.buffer.write(buf)
sys.exit(0)
PY
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"composer"* ]]
  [[ "${output}" == *"PHP"* ]]
}

@test "--list-modules prints a rich catalog" {
  run bash "${SCRIPT}" --list-modules
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"postgres"* ]]
  [[ "${output}" == *"samba"* ]]
  [[ "${output}" == *"ldap"* ]]
  [[ "${output}" == *"nextcloud"* ]]
  [[ "${output}" == *"postfix"* ]]
  [[ "${output}" == *"ffmpeg"* ]]
  [[ "${output}" == *"wireguard"* ]]
  [[ "${output}" == *"nginx"* ]]
  [[ "${output}" == *"Jellyfin"* ]]
  [[ "${output}" == *"Plex"* ]]
  [[ "${output}" == *"awscli"* ]]
  [[ "${output}" == *"origin"* ]]
  [[ "${output}" == *"python3."* ]]
  [[ "${output}" == *"nagioscore"* ]]
  [[ "${output}" == *"nagiosxi"* ]]
  [[ "${output}" != *$'\napache '* ]]
  [[ "${output}" != *$'\ncaddy '* ]]
}

@test "module failure is summarized and later modules still run" {
  cat >"${BOOTSTRAP_DROPIN_DIR}/failer.sh" <<'EOF'
probe_failer() { MOD_STATUS[failer]="PROBE"; }
plan_failer() { plan_add "failer: planned failure"; }
apply_failer() { log_error "failer: intentional apply failure"; return 1; }
verify_failer() { return 0; }
register_module "failer" "Failer" "intentional failure" 0 probe_failer plan_failer apply_failer verify_failer
EOF
  chmod 0644 "${BOOTSTRAP_DROPIN_DIR}/failer.sh"
  run bash "${SCRIPT}" --dry-run --no-tui --select failer,ops --theme mono
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"failer: planned failure"* ]]
  [[ "${output}" == *"ops:"* ]]
  [[ "${output}" == *"Module failer failed during apply; continuing"* ]]
  [[ "${output}" == *"Failures ("* ]]
  [[ "${output}" == *"Rollback note:"* ]]
  [[ "${output}" == *"--rollback"* ]]
}

@test "nagios dry-run plans core and xi" {
  run bash "${SCRIPT}" --dry-run --no-tui --select nagioscore --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"nagioscore: install current nagios4"* ]]
  run bash "${SCRIPT}" --dry-run --no-tui --select nagiosxi --theme mono
  [[ "${output}" == *"nagiosxi: download"* ]]
  [[ "${output}" == *"Rollback note:"* ]]
  [[ "${output}" == *"--rollback"* ]]
}

@test "--list-php-ext prints current candidates" {
  run bash "${SCRIPT}" --list-php-ext
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"mysql"* ]]
  [[ "${output}" == *"redis"* ]]
  [[ "${output}" == *"composer"* ]]
  [[ "${output}" == *"CANDIDATE"* ]]
  [[ "${output}" == *"PHP "* ]]
}

@test "php catalog caches the distro PHP version and extension packages" {
  load_script
  php_ensure_catalog
  [ -n "${PHP_SERIES}" ]
  [[ "${MOD_TITLE[php]}" == "PHP ${PHP_SERIES}" ]]
  [[ "$(php_version_label)" == *"PHP "* ]]
  [ "$(php_ext_resolve_pkg mysql)" = "php-mysql" ] || [ "$(php_ext_resolve_pkg mysql)" = "php${PHP_SERIES}-mysql" ]
}

@test "unknown php extension is rejected" {
  run bash "${SCRIPT}" --dry-run --no-tui --select php --php-ext not-a-real-ext
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Unknown PHP extension"* ]]
}

@test "php dry-run installs selected extensions and reports candidates" {
  run bash "${SCRIPT}" --dry-run --no-tui --select php --php-ext mysql,redis --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"php: extensions mysql,redis"* ]]
  [[ "${output}" == *"php: enable selected extensions for php-cli and php-fpm"* ]]
  [[ "${output}" == *"packages.sury.org/php"* ]]
  [[ "${output}" == *"php-mysql"* || "${output}" == *"php8."* ]]
  [[ "${output}" == *"Runtime candidate versions"* ]]
  [[ "${output}" == *"Dry-run complete"* ]]
}

@test "php Sury repo falls back to distro packages when the suite probe fails" {
  load_script
  DRY_RUN=1
  OS_CODENAME="noble"
  OS_ARCH="amd64"
  RUN_ID="phpsuryfallback"
  MOD_REPO_MODE[php]="AUTO"
  export BOOTSTRAP_FORCE_PROBE_FAIL=1
  php_sury_repo
  [ "${MOD_REPO_EFFECTIVE[php]}" = "DISTRO" ]
}

@test "selecting php without --php-ext leaves extensions empty" {
  run bash "${SCRIPT}" --dry-run --no-tui --select php --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"php: extensions"* ]]
  [[ "${output}" != *"php: extensions mysql"* ]]
  [[ "${output}" != *"php: extensions redis"* ]]
  [[ "${output}" != *"install or update Composer"* ]]
}

@test "php dry-run can install composer with selected extensions" {
  run bash "${SCRIPT}" --dry-run --no-tui --select php --php-ext mysql,composer --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"php: extensions composer,mysql"* ]]
  [[ "${output}" == *"php: install or update Composer from getcomposer.org"* ]]
  [[ "${output}" == *"getcomposer.org"* ]]
}

@test "awscli and origin dry-run fetch current installers" {
  run bash "${SCRIPT}" --dry-run --no-tui --select awscli,origin --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"awscli: download the current AWS CLI v2"* ]]
  [[ "${output}" == *"origin: install or update the Origin CLI"* ]]
  [[ "${output}" == *"awscli.amazonaws.com"* ]]
  [[ "${output}" == *"downloads.cursor.com/origin/install.sh"* ]]
}

@test "script does not pin package versions" {
  run grep -E 'apt-get install .*=[0-9]|php-cli=[0-9]|nginx=[0-9]' "${SCRIPT}"
  [ "${status}" -ne 0 ]
}

@test "jellyfin and plex dry-run plan vendor repos" {
  run bash "${SCRIPT}" --dry-run --no-tui --select jellyfin,plex --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Jellyfin: repo mode"* ]]
  [[ "${output}" == *"Plex: repo mode"* ]]
  [[ "${output}" == *"DRY-RUN: install keyring"* ]]
  [[ "${output}" == *"jellyfin.sources"* || "${output}" == *"jellyfin"* ]]
  [[ "${output}" == *"Dry-run complete"* ]]
}

@test "TUI id column fits spamassassin" {
  load_script
  [ "$(tui_id_width)" -ge 12 ]
  [ "${#MOD_ORDER[@]}" -gt 0 ]
  local id
  for id in "${MOD_ORDER[@]}"; do
    [ "${#id}" -le "$(tui_id_width)" ]
  done
}

@test "default drop-in directory is beside the script" {
  unset BOOTSTRAP_DROPIN_DIR
  load_script
  [ "${DROPIN_DIR}" = "${ROOT}/modules" ]
}

@test "writing a vendor sources file forces the next apt update" {
  load_script
  APT_UPDATED=1
  DRY_RUN=1
  repo_ensure_deb822 "jellyfin" "https://repo.jellyfin.org/ubuntu" "noble" "main" \
    "https://repo.jellyfin.org/jellyfin_team.gpg.key" "amd64"
  [ "${APT_UPDATED}" -eq 0 ]
}

@test "repo custom modules plan jellyfin and plex drop-ins" {
  cp "${ROOT}/modules/jellyfin.sh" "${BOOTSTRAP_DROPIN_DIR}/jellyfin.sh"
  cp "${ROOT}/modules/plex.sh" "${BOOTSTRAP_DROPIN_DIR}/plex.sh"
  chmod 0644 "${BOOTSTRAP_DROPIN_DIR}/jellyfin.sh" "${BOOTSTRAP_DROPIN_DIR}/plex.sh"
  run bash "${SCRIPT}" --dry-run --no-tui --select Jellyfin,Plex --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Jellyfin: install jellyfin"* ]]
  [[ "${output}" == *"Plex: install plexmediaserver"* ]]
  [[ "${output}" == *"Jellyfin selected=1 status=OK"* ]]
  [[ "${output}" == *"Plex     selected=1 status=OK"* ]]
  [[ "${output}" != *"jellyfin-local"* ]]
  [[ "${output}" != *"plex-local"* ]]
}

@test "jellyfin and plex catalog ids are listed once" {
  cp "${ROOT}/modules/jellyfin.sh" "${BOOTSTRAP_DROPIN_DIR}/jellyfin.sh"
  cp "${ROOT}/modules/plex.sh" "${BOOTSTRAP_DROPIN_DIR}/plex.sh"
  chmod 0644 "${BOOTSTRAP_DROPIN_DIR}/jellyfin.sh" "${BOOTSTRAP_DROPIN_DIR}/plex.sh"
  run bash "${SCRIPT}" --list-modules
  [ "${status}" -eq 0 ]
  jellyfin_rows="$(printf '%s\n' "${output}" | grep -cE '^Jellyfin[[:space:]]')"
  plex_rows="$(printf '%s\n' "${output}" | grep -cE '^Plex[[:space:]]')"
  [ "${jellyfin_rows}" -eq 1 ]
  [ "${plex_rows}" -eq 1 ]
  [[ "${output}" != *$'\njellyfin '* ]]
  [[ "${output}" != *$'\nplex '* ]]
}

@test "selecting mysql and mariadb warns that they replace each other" {
  run bash "${SCRIPT}" --dry-run --no-tui --select mysql,mariadb --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"WARNING:"* ]]
  [[ "${output}" == *"replace each other"* ]]
  [[ "${output}" == *"DRY-RUN: replacement warning only"* ]]
}

@test "selecting mariadb warns when mysql is installed" {
  if ! dpkg-query -W -f='${Status}' mysql-server 2>/dev/null | grep -q 'install ok installed'; then
    skip "mysql-server is not installed on this host"
  fi
  run bash "${SCRIPT}" --dry-run --no-tui --select mariadb --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"WARNING:"* ]]
  [[ "${output}" == *"MySQL is installed"* ]]
  [[ "${output}" == *"MariaDB"* ]]
}

@test "selecting nextcloud warns when mysql is installed" {
  if ! dpkg-query -W -f='${Status}' mysql-server 2>/dev/null | grep -q 'install ok installed'; then
    skip "mysql-server is not installed on this host"
  fi
  run bash "${SCRIPT}" --dry-run --no-tui --select nextcloud --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"WARNING:"* ]]
  [[ "${output}" == *"MySQL is installed"* ]]
  [[ "${output}" == *"Nextcloud"* ]]
}

@test "db-node profile warns that mysql and mariadb replace each other" {
  run bash "${SCRIPT}" --dry-run --no-tui --profile db-node --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"WARNING:"* ]]
  [[ "${output}" == *"replace each other"* ]]
}

@test "selecting mysql alone does not warn when mariadb is absent" {
  if dpkg-query -W -f='${Status}' mariadb-server 2>/dev/null | grep -q 'install ok installed'; then
    skip "mariadb-server is installed on this host"
  fi
  run bash "${SCRIPT}" --dry-run --no-tui --select mysql --theme mono
  [ "${status}" -eq 0 ]
  [[ "${output}" != *"WARNING:"* ]]
  [[ "${output}" != *"replacement warning only"* ]]
}

@test "non-interactive database replacement requires --replace-db" {
  if [ "$(id -u)" -eq 0 ]; then
    run bash "${SCRIPT}" --no-tui --yes --select mysql,mariadb
  elif sudo -n true 2>/dev/null; then
    run sudo -n env \
      BOOTSTRAP_STATE_DIR="${BOOTSTRAP_STATE_DIR}" \
      BOOTSTRAP_BACKUP_DIR="${BOOTSTRAP_BACKUP_DIR}" \
      BOOTSTRAP_LOG_DIR="${BOOTSTRAP_LOG_DIR}" \
      BOOTSTRAP_DROPIN_DIR="${BOOTSTRAP_DROPIN_DIR}" \
      BOOTSTRAP_LOCK_FILE="${BOOTSTRAP_LOCK_FILE}" \
      bash "${SCRIPT}" --no-tui --yes --select mysql,mariadb
  else
    skip "requires root or passwordless sudo to reach confirmation"
  fi
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"WARNING:"* ]]
  [[ "${output}" == *"--replace-db"* ]]
}

@test "drop-in directory can register an extra module" {
  cat >"${BOOTSTRAP_DROPIN_DIR}/hello.sh" <<'EOF'
probe_hello() { MOD_STATUS[hello]="PROBE"; }
plan_hello() { plan_add "hello: drop-in planned"; }
apply_hello() { log_info "DRY-RUN: hello apply"; }
verify_hello() { return 0; }
register_module "hello" "Hello" "test drop-in" 0 probe_hello plan_hello apply_hello verify_hello
EOF
  chmod 0644 "${BOOTSTRAP_DROPIN_DIR}/hello.sh"
  run bash "${SCRIPT}" --dry-run --no-tui --select hello
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"hello: drop-in planned"* ]]
}
