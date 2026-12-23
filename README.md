# bootstrap-ubuntu

Single-file Ubuntu LTS bootstrap for **24.04 Noble** and **26.04 Resolute**, with graceful handling for Ubuntu derivatives. The operator UI is a BBS-style ANSI/CP437 checklist; internals stay modular (registry, deb822 repos, state/backup ledger, optional drop-ins).

## Usage

```bash
sudo ./bootstrap-ubuntu.sh --help
sudo ./bootstrap-ubuntu.sh                  # interactive TUI on a TTY
sudo ./bootstrap-ubuntu.sh --no-tui --profile dev-workstation --yes
sudo ./bootstrap-ubuntu.sh --dry-run --no-tui --select base,python,ops
```

### Common flags

| Flag | Purpose |
| --- | --- |
| `--tui` / `--no-tui` | Force or disable the checklist UI |
| `--select m1,m2` | `base`, `python`, `nginx`, `mysql`, `docker`, `ops` |
| `--profile NAME` | `dev-workstation`, `edge-proxy`, `db-node`, `homelab` |
| `--theme NAME` | `amber`, `cyan`, `green`, `mono` |
| `--dry-run` | Print planned actions; no system mutations |
| `--yes` | Confirm apply in non-interactive mode |
| `--check-updates` | Show installed vs candidate versions |
| `--refresh` | Force `apt-get update` this run |
| `--rollback TIMESTAMP` | Restore files from a previous run |
| `--export-profile PATH` / `--import-profile PATH` | `KEY=VALUE` profiles |
| `--dropin-dir PATH` / `--log-dir PATH` | Override drop-in and log locations |

Non-interactive runs (`--no-tui` or no TTY) require `--select`, `--profile`, or `--import-profile`. Apply without a TTY also requires `--yes`. `--dry-run` never needs `--yes`.

TUI keys: `Up`/`Down` or `j`/`k`, `Space` toggle, `m` cycle repo mode (`AUTO`/`DISTRO`/`VENDOR`), `p` cycle preset (`dev`/`edge`/`db`), `a` all, `n` none, `d` preview, `Enter` confirm, `q` quit.

### Built-in modules

- **base** — CA certs, curl, GnuPG, jq, unzip, UFW (SSH allowed before enable), fail2ban, unattended-upgrades
- **python** — build headers, `python3-venv`, plus `uv` and `pyenv` in the target user's home (never `sudo pip`)
- **nginx** — vendor deb822 repo with distro fallback, hardening drop-in, `nginx -t` before reload
- **mysql** — `mysql-server` and RAM-scaled InnoDB settings
- **docker** — Docker CE deb822 repo with distro fallback, Compose plugin, target user in `docker` group, log rotation
- **ops** — journald size limits and logrotate check

Target user is `SUDO_USER` when set; otherwise the current user (with a warning if that user is root).

## Safety and rollback

- Exclusive lock: `/run/lock/bootstrap-ubuntu.lock`
- Every config write backs up the previous file under `/var/backups/bootstrap-ubuntu/<RUN_ID>/`
- Ledger: `/var/lib/bootstrap-ubuntu/state.json`
- Logs: `/var/log/bootstrap-ubuntu/<RUN_ID>.log`
- Repos use `/etc/apt/keyrings/*.gpg` and `/etc/apt/sources.list.d/*.sources` (no `apt-key`)
- `--dry-run` skips system writes; planned file diffs go to a temporary directory
- Interrupted runs restore the terminal, release the lock, and mark the active module `FAIL`

Rollback a run:

```bash
sudo ./bootstrap-ubuntu.sh --rollback 20261223T060300Z
```

The timestamp is the `RUN_ID` printed in the summary and used as the backup directory name.

Environment overrides for staged or test runs: `BOOTSTRAP_STATE_DIR`, `BOOTSTRAP_BACKUP_DIR`, `BOOTSTRAP_LOG_DIR`, `BOOTSTRAP_DROPIN_DIR`, `BOOTSTRAP_LOCK_FILE`, `BOOTSTRAP_APT_KEYRING_DIR`, `BOOTSTRAP_APT_SOURCES_DIR`.

## Drop-in modules

Place `*.sh` files in `/etc/bootstrap-ubuntu/modules.d/` (or `--dropin-dir`). The loader skips world-writable files. A drop-in registers a module with the same helper the built-ins use:

```bash
# /etc/bootstrap-ubuntu/modules.d/hello.sh
probe_hello()  { MOD_STATUS[hello]="PROBE"; }
plan_hello()   { plan_add "hello: write /etc/hello-bootstrap.conf"; }
apply_hello()  {
  printf '%s\n' "hello from drop-in" | write_file_atomic "/etc/hello-bootstrap.conf" "0644"
}
verify_hello() { [[ -f /etc/hello-bootstrap.conf ]]; }

register_module "hello" "Hello drop-in" "example custom module" 0 \
  probe_hello plan_hello apply_hello verify_hello
```

Keep drop-ins root-owned and not world-writable (`0644` or `0755`).

## Tests

```bash
bash -n bootstrap-ubuntu.sh
shellcheck -x -S style bootstrap-ubuntu.sh
bats tests/bootstrap_ubuntu.bats
```
