# Drop-in example: reuse the built-in Jellyfin helpers.
# Registering the same id replaces the built-in catalog row.

probe_jellyfin_local() {
  probe_vendor_media "Jellyfin" "https://repo.jellyfin.org/ubuntu" "${OS_CODENAME}" "jellyfin" "8096"
}
plan_jellyfin_local() {
  plan_add "Jellyfin: install jellyfin from repo.jellyfin.org"
}
apply_jellyfin_local() {
  apply_jellyfin
}
verify_jellyfin_local() {
  verify_jellyfin
}

register_module "Jellyfin" "Jellyfin" "Jellyfin Media Streaming" 0 \
  probe_jellyfin_local plan_jellyfin_local apply_jellyfin_local verify_jellyfin_local "media"
