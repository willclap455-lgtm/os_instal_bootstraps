# Drop-in example: reuse the built-in Plex helpers.
# Registering the same id replaces the built-in catalog row.

probe_plex_local() {
  probe_vendor_media "Plex" "https://repo.plex.tv/deb" "public" "plexmediaserver" "32400"
}
plan_plex_local() {
  plan_add "Plex: install plexmediaserver from repo.plex.tv"
}
apply_plex_local() {
  apply_plex
}
verify_plex_local() {
  verify_plex
}

register_module "Plex" "Plex" "Plex Media Server" 0 \
  probe_plex_local plan_plex_local apply_plex_local verify_plex_local "media"
