# Copy to jellyfin-local.sh to enable this drop-in.
# Shows a custom module that reuses the built-in vendor-repo helpers.

probe_jellyfin_local() {
  probe_vendor_media "jellyfin" "https://repo.jellyfin.org/ubuntu" "${OS_CODENAME}" "jellyfin" "8096"
}
plan_jellyfin_local() {
  plan_add "jellyfin-local: install jellyfin from repo.jellyfin.org"
}
apply_jellyfin_local() {
  apply_jellyfin
}
verify_jellyfin_local() {
  verify_jellyfin
}

register_module "Jellyfin" "Jellyfin" "Jellyfin Media Streaming" 0 \
  probe_jellyfin_local plan_jellyfin_local apply_jellyfin_local verify_jellyfin_local "media"
