# Local drop-in modules

Put extra `*.sh` files in this folder, next to `bootstrap-ubuntu.sh`. The script loads them at startup. Nothing is installed into `/etc/bootstrap-ubuntu`.

A drop-in registers a module with the same helpers the built-in catalog uses:

```bash
probe_hello()  { MOD_STATUS[hello]="PROBE"; }
plan_hello()   { plan_add "hello: write a marker file"; }
apply_hello()  {
  printf '%s\n' "hello from drop-in" | write_file_atomic "/tmp/hello-bootstrap.conf" "0644"
}
verify_hello() { [[ -f /tmp/hello-bootstrap.conf ]]; }

register_module "hello" "Hello drop-in" "example custom module" 0 \
  probe_hello plan_hello apply_hello verify_hello "custom"
```

The checklist starts unchecked, then marks `[X]` on modules already installed. A package drop-in is treated as installed when its first package is present. A custom drop-in can add `installed_hello()` and return success when that module is already on the host.

Jellyfin and Plex in the built-in catalog are fuller examples: they probe a vendor Release file, write a deb822 `.sources` entry plus keyring, then install and enable the service. The live drop-ins in this folder reuse those helpers and register the same ids, so the menu shows one `Jellyfin` row and one `Plex` row:

```bash
probe_jellyfin_local() { probe_vendor_media Jellyfin https://repo.jellyfin.org/ubuntu "${OS_CODENAME}" jellyfin 8096; }
plan_jellyfin_local()  { plan_add "Jellyfin: install jellyfin"; }
apply_jellyfin_local() { apply_jellyfin; }
verify_jellyfin_local(){ verify_jellyfin; }
register_module "Jellyfin" "Jellyfin" "drop-in wrapper around the vendor repo helper" 0 \
  probe_jellyfin_local plan_jellyfin_local apply_jellyfin_local verify_jellyfin_local "media"
```

AWS CLI and Origin CLI are vendor-installer examples: they download the current release at apply time, then install or update. PHP is a selectable-extension example: `--php-ext mysql,redis` or TUI key `e` on the `php` row.

Or register a package bundle:

```bash
register_pkg_module "hello-pkgs" "Hello packages" "example apt bundle" 0 "custom" \
  "hello" ""
```

Keep files not world-writable. Override the folder with `--dropin-dir PATH`.
