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

Or register a package bundle:

```bash
register_pkg_module "hello-pkgs" "Hello packages" "example apt bundle" 0 "custom" \
  "hello" ""
```

Keep files not world-writable. Override the folder with `--dropin-dir PATH`.
