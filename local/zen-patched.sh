#!/bin/bash
# Patched Zen for this computer, made from the installed Flathub Zen.
#   build    make the patched package (changes nothing that is installed)
#   install  back up the profile, then install the package for this user only
#   remove   uninstall the patched package; the Flathub Zen takes over again
# Run "build" and "install" again after Zen is updated from Flathub.
# Profile data in ~/.var/app/app.zen_browser.zen is never changed or removed.
set -euo pipefail
APP=app.zen_browser.zen
HERE=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
OUT=${XDG_DATA_HOME:-$HOME/.local/share}/zen-patched
REMOTE=zen-patched
DATA=$HOME/.var/app/$APP

build() {
  local src commit id omni
  src=$(flatpak info --system --show-location "$APP")
  commit=$(flatpak info --system --show-commit "$APP")
  id=$commit-$(cat "$HERE/select-newtab-url.patch" "$HERE/zen-patched.sh" | sha256sum | cut -c1-12)
  mkdir -p "$OUT"
  rm -rf "$OUT/build" "$OUT/omni"
  mkdir "$OUT/build" "$OUT/omni"
  cp -r --reflink=auto "$src/files" "$src/export" "$src/metadata" "$OUT/build/"
  # Flatpak rewrote the exported launchers when it installed Zen and rejects
  # rewritten ones, so export the originals kept inside the package.
  # export/bin is a wrapper Flatpak generates by itself.
  rm -rf "$OUT/build/export/bin"
  local f
  while IFS= read -r f; do
    [ -f "$OUT/build/files/$f" ] || { echo "No original for exported $f"; exit 1; }
    cp --remove-destination "$OUT/build/files/$f" "$OUT/build/export/$f"
  done < <(cd "$OUT/build/export" && find . -type f)
  omni=$OUT/build/files/zen/browser/omni.ja
  # unzip returns 1 or 2 for Mozilla's reordered archive, so compare file counts.
  unzip -qo "$omni" -d "$OUT/omni" 2>/dev/null || true
  local want got
  want=$( (unzip -Z1 "$omni" 2>/dev/null || true) | grep -vc '/$')
  got=$(find "$OUT/omni" -type f | wc -l)
  [ "$want" -gt 1000 ] && [ "$want" = "$got" ] || { echo "Unpacking failed ($got of $want files)"; exit 1; }
  # No fuzz: if Zen changed this code, stop instead of guessing.
  patch -d "$OUT/omni" -p1 --fuzz=0 --no-backup-if-mismatch < "$HERE/select-newtab-url.patch"
  rm "$omni"
  (cd "$OUT/omni" && zip -qrXD "$omni" .)
  echo "$id" > "$OUT/build/files/zen/patched-id"
  # Cached scripts are keyed on Zen's build id, which the patch does not change,
  # so clear that cache the first time each patched build starts.
  cat > "$OUT/build/files/bin/launch-script.sh" <<'L'
#!/bin/bash
export TMPDIR=$XDG_CACHE_HOME/tmp
if ! cmp -s /app/zen/patched-id "$XDG_CACHE_HOME/zen-patched-id"; then
  export MOZ_PURGE_CACHES=1
  # Mark it done only if this process (exec keeps its pid) is still running
  # later. A launch that just hands a link to a running Zen exits at once.
  (sleep 20; kill -0 $$ && cp /app/zen/patched-id "$XDG_CACHE_HOME/zen-patched-id") >/dev/null 2>&1 &
fi
exec /app/zen/zen --name app.zen_browser.zen "$@"
L
  rm -rf "$OUT/omni"
  flatpak build-export --disable-fsync --subject="Zen with new-tab address selection" "$OUT/repo" "$OUT/build" stable
  echo "Built $id"
}

install() {
  local backup
  [ -d "$OUT/repo" ] && [ -f "$OUT/build/files/zen/patched-id" ] || { echo "Run build first"; exit 1; }
  case "$(cat "$OUT/build/files/zen/patched-id")" in
    "$(flatpak info --system --show-commit "$APP")"-*) ;;
    *) echo "The build is for another Zen version. Run build again."; exit 1 ;;
  esac
  backup=$HOME/zen-profile-backups/$(date +%Y-%m-%d_%H%M%S)
  mkdir -p "$backup"
  chmod 700 "$HOME/zen-profile-backups"
  cp -a --reflink=auto "$DATA/.zen" "$backup/"
  echo "Profile backed up to $backup"
  flatpak --user remote-add --if-not-exists --no-gpg-verify --no-enumerate "$REMOTE" "file://$OUT/repo"
  flatpak --user install -y --noninteractive --or-update "$REMOTE" "$APP//stable"
  echo "Installed. Quit and reopen Zen to use it."
}

remove() {
  # No --delete-data: the profile stays.
  flatpak --user uninstall -y --noninteractive "$APP//stable"
  flatpak --user remote-delete "$REMOTE"
  echo "Removed. Quit and reopen Zen to use the Flathub version."
}

case "${1:-}" in
  build|install|remove) "$1" ;;
  *) sed -n '2,8p' "$0"; exit 1 ;;
esac
