# bootstrap-ubuntu

Self-contained Ubuntu LTS bootstrap for **24.04 Noble** and **26.04 Resolute**, with graceful handling for Ubuntu derivatives. The operator UI is a BBS-style ANSI/CP437 checklist. Built-in modules live in `bootstrap-ubuntu.sh`. Optional extra modules live in the local `modules/` folder beside the script.

## Usage

```bash
sudo ./bootstrap-ubuntu.sh --help
sudo ./bootstrap-ubuntu.sh --list-modules
sudo ./bootstrap-ubuntu.sh --list-profiles
sudo ./bootstrap-ubuntu.sh                  # interactive TUI on a TTY
sudo ./bootstrap-ubuntu.sh --no-tui --profile dev-workstation --yes
sudo ./bootstrap-ubuntu.sh --dry-run --no-tui --select base,cli,python,ops
```

### Common flags

| Flag | Purpose |
| --- | --- |
| `--tui` / `--no-tui` | Force or disable the checklist UI |
| `--list-modules` | Print module ids, categories, and defaults |
| `--list-profiles` | Print named profiles and the modules each one selects |
| `--list-php-ext` | Print the PHP version, Composer, and extension candidates |
| `--php-ext e1,e2` | PHP extensions installed with the `php` module; include `composer` to install Composer |
| `--select m1,m2` | Comma-separated module ids |
| `--profile NAME` | `workstation`, `dev-workstation`, `edge-proxy`, `db-node`, `homelab`, `directory`, `mail-node`, `media-node` |
| `--theme NAME` | `amber`, `cyan`, `green`, `mono` |
| `--dry-run` | Print planned actions; no system mutations |
| `--yes` | Confirm apply in non-interactive mode |
| `--replace-db` | Confirm that MySQL or MariaDB may replace the other server |
| `--check-updates` | Show installed vs candidate versions |
| `--refresh` | Force `apt-get update` this run |
| `--rollback TIMESTAMP` | Restore files from a previous run |
| `--export-profile PATH` / `--import-profile PATH` | `KEY=VALUE` profiles |
| `--dropin-dir PATH` / `--log-dir PATH` | Override drop-in and log locations |

Non-interactive runs (`--no-tui` or no TTY) require `--select`, `--profile`, or `--import-profile`. Apply without a TTY also requires `--yes`. `--dry-run` never needs `--yes`.

TUI keys: `Up`/`Down` or `j`/`k`, `PgUp`/`PgDn`, `Space` toggle, `m` cycle repo mode (`AUTO`/`DISTRO`/`VENDOR`), `Space` on `php` opens the extension submenu, `e` reopens that submenu, `p` cycle preset (`dev`/`edge`/`db`/`directory`/`mail`/`media`), `a` all, `n` none, `d` preview, `Enter` confirm, `q` quit.

The checklist starts with every box empty unless `--profile` or another explicit selection (`--select`, `--import-profile`) is given. Space toggles a row. `--profile` loads a grouped setup. Unchecked modules are left installed. Installed Python versions still show the patch version in the description.

Python is listed as the toolchain plus the newest three stable releases from python.org, newest first. A version already on the host stays unchecked and shows the installed patch version, including the system `python3` even when the `python` command is absent.

Each run refreshes apt indexes on apply, then installs the current candidate for every selected package. Vendor tools resolve the current release at runtime: Nextcloud `latest.zip`, the uv installer, AWS CLI v2 from `awscli.amazonaws.com`, and the Origin CLI `latest` channel. `--dry-run` reports candidates from the existing apt indexes and does not refresh them.

PHP is installed from Ondřej Surý’s current Ubuntu repository at `https://packages.sury.org/php`. The older Launchpad `ppa:ondrej/php` archive is frozen, and that project now publishes Jammy, Noble, and Resolute packages on packages.sury.org. Press `m` on the `php` row to switch repo mode to `DISTRO` if the Ubuntu packages are wanted instead. The PHP row shows the installed or available PHP version, the same way Python rows show theirs. PHP extensions and Composer start unchecked. Selecting `php` in the TUI opens a submenu for extensions and Composer. `--php-ext mysql,composer` sets those from the command line, and `e` reopens the submenu on the `php` row. Selected extensions are installed and enabled for both `php-cli` and `php-fpm`, then PHP-FPM is restarted. Leaving an extension or Composer unchecked leaves any existing install in place.

### Catalog categories

- **hardening** — UFW, fail2ban, unattended-upgrades, auditd, AppArmor, AIDE, Lynis, rkhunter
- **core** — CLI tools, OpenSSH server, chrony, sysstat, AWS CLI v2, Origin CLI
- **languages** — Python (`uv`/`pyenv` in the target home, never `sudo pip`), Node, Go, Rust, Java, Ruby, PHP with selectable extensions, Perl
- **web** — Nginx, HAProxy, Certbot, Varnish
- **databases** — MySQL, PostgreSQL, MariaDB, SQLite, Redis, Memcached
- **directory** — OpenLDAP, Samba, Kerberos, SSSD/realmd/adcli, Winbind
- **mail** — Postfix, Dovecot, Rspamd, OpenDKIM, SpamAssassin
- **collab** — Nextcloud on Nginx/PHP-FPM/MariaDB/Redis
- **containers** — Docker CE, Podman, LXC, Libvirt/KVM
- **network** — WireGuard, OpenVPN, strongSwan, BIND9, Unbound, dnsmasq, Kea DHCP, NFS, Avahi, SNMP, Keepalived, FRR, BIRD, Nmap, tcpdump
- **media** — FFmpeg, PipeWire/ALSA, SoX, ImageMagick, MediaInfo, yt-dlp, MPD, Icecast, VLC, OBS Studio, Jellyfin, Plex
- **monitor** — Cockpit, Netdata, Prometheus node exporter, Zabbix agent, Glances, Nagios Core, Nagios XI
- **ops** — journald limits and logrotate

Target user is `SUDO_USER` when set; otherwise the current user (with a warning if that user is root).

## Safety and rollback

- Exclusive lock: `/run/lock/bootstrap-ubuntu.lock`
- Every config write backs up the previous file under `/var/backups/bootstrap-ubuntu/<RUN_ID>/`
- Ledger: `/var/lib/bootstrap-ubuntu/state.json`
- Logs: `/var/log/bootstrap-ubuntu/<RUN_ID>.log`
- Repos use `/etc/apt/keyrings/*.gpg` and `/etc/apt/sources.list.d/*.sources` (no `apt-key`)
- `--dry-run` skips system writes; planned file diffs go to a temporary directory
- Interrupted runs restore the terminal, release the lock, and mark the active module `FAIL`
- UFW allows the detected SSH port before enable

A module failure is recorded and the installer continues with the remaining selected modules. The end summary lists every failure and the rollback command for that run. After a vendor repo is written, apt indexes are refreshed again so the new packages are visible before install.

On Ubuntu 24.04 and 26.04, `mysql-server` and `mariadb-server` replace each other. Selecting MySQL while MariaDB is installed, selecting MariaDB or Nextcloud while MySQL is installed, or selecting both in one run prints a red warning. Interactive runs must type `REPLACE`. Non-interactive runs must pass `--replace-db` in addition to `--yes`.

Rollback a run:

```bash
sudo ./bootstrap-ubuntu.sh --rollback 20261223T060300Z
```

The timestamp is the `RUN_ID` printed in the summary and used as the backup directory name. The same command is repeated in the end-of-run summary.

Nagios Core installs the current distro `nagios4` packages. Nagios XI downloads the current `xi-latest.tar.gz` and runs the vendor installer non-interactively. The current XI installer supports Ubuntu 22.04 and 24.04; on other releases the XI module is recorded as a failure and the rest of the run continues. Selecting both skips Core because XI ships its own Core engine.

Environment overrides for staged or test runs: `BOOTSTRAP_STATE_DIR`, `BOOTSTRAP_BACKUP_DIR`, `BOOTSTRAP_LOG_DIR`, `BOOTSTRAP_DROPIN_DIR`, `BOOTSTRAP_LOCK_FILE`, `BOOTSTRAP_APT_KEYRING_DIR`, `BOOTSTRAP_APT_SOURCES_DIR`.

## Drop-in modules

Place `*.sh` files in `./modules` next to `bootstrap-ubuntu.sh`, or pass `--dropin-dir PATH`. See `modules/README.md`. The loader skips world-writable files.

## Tests

```bash
bash -n bootstrap-ubuntu.sh
shellcheck -x -S style bootstrap-ubuntu.sh
bats tests/bootstrap_ubuntu.bats
```
