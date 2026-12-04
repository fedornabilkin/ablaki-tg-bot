#!/usr/bin/env bash
# Run the production shell entry point without contacting Docker, Telegram or the VPS.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
repo=$(cd "$(dirname "$0")/../.." && pwd)
root="$tmp/deployment"
sha=$(printf 'a%.0s' {1..40}); previous=$(printf 'b%.0s' {1..40})
digest="sha256:$(printf 'c%.0s' {1..64})"
old_digest="sha256:$(printf 'd%.0s' {1..64})"
export sha previous digest old_digest
export LOG="$tmp/commands" PATH="$tmp/bin:$PATH"
mkdir -p "$tmp/bin" "$root/releases/$sha" "$root/releases/$previous"
cp "$repo/docker/compose.deploy.yaml" "$root/releases/$sha/"
cp "$repo/docker/compose.deploy.yaml" "$root/releases/$previous/"
touch "$root/.env"
chmod 600 "$root/.env"
sed "s|/opt/ablaki-tg-bot|$root|g" "$repo/docker/server-release.sh" > "$tmp/release.sh"
cat > "$tmp/bin/id" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == -un ]]; then echo deploy; else /usr/bin/id "$@"; fi
STUB
cat > "$tmp/bin/docker" <<'STUB'
#!/usr/bin/env bash
set -eu
printf '%s %s\n' "${IMAGE_TAG:-}" "$*" >> "$LOG"
case "$*" in
  'compose version --short') echo 2.30.0 ;;
  'login '*) cat >/dev/null ;;
  'image inspect '*org.opencontainers.image.revision*) echo "$sha" ;;
  'image inspect '*RepoDigests*) echo "ghcr.io/fedornabilkin/ablaki-tg-bot@$old_digest" ;;
  'image inspect '*) echo new-image ;;
  'inspect '*Config.Image*) echo "ghcr.io/fedornabilkin/ablaki-tg-bot:$previous" ;;
  'inspect '*old-container*) echo old-image ;;
  'inspect '*new-container*) echo new-image ;;
  'compose '*'ps -a -q telegram-bot') echo old-container ;;
  'compose '*'ps --status running -q telegram-bot')
    echo new-container
    if [[ "${FAULT:-}" == duplicate ]]; then echo duplicate; fi ;;
esac
STUB
chmod +x "$tmp/bin/"*
for fault in none duplicate; do
  export FAULT=$fault
  : > "$LOG"
  echo "$previous" > "$root/.current"
  if echo fixture | bash "$tmp/release.sh" "$sha" deploy fixture "$digest"; then
    [[ "$fault" == none && "$(cat "$root/.current")" == "$sha" && "$(cat "$root/releases/$sha/image.digest")" == "$digest" ]]
  else
    [[ "$fault" == duplicate && "$(cat "$root/.current")" == "$previous" ]]
    grep -F "$previous@$old_digest compose" "$LOG" | grep -q 'up -d'
  fi
  grep -F "$sha@$digest compose" "$LOG" | grep -q ' pull'
done
if echo fixture | bash "$tmp/release.sh" "$sha" deploy fixture latest; then exit 1; fi
echo 'PASS exact digest, one healthy container, duplicate rejection and pinned rollback'
