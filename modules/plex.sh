# Copy to plex-local.sh to enable this drop-in.
# Shows a custom module that reuses the built-in vendor-repo helpers.

probe_plex_local() {
  probe_vendor_media "plex" "https://repo.plex.tv/deb" "public" "plexmediaserver" "32400"
}
plan_plex_local() {
  plan_add "plex-local: install plexmediaserver from repo.plex.tv"
}
apply_plex_local() {
  apply_plex
}
verify_plex_local() {
  verify_plex
}

register_module "Plex" "Plex" "Plex Media Server" 0 \
  probe_plex_local plan_plex_local apply_plex_local verify_plex_local "media"
