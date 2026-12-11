#!/usr/bin/env bash
# Run only on the Docker host from a host-owned checkout. The bot only writes
# a fixed request marker. No file content or arguments supplied by the bot are used.
set -euo pipefail
umask 077
cd "$(dirname "$0")"

if [[ -f /.dockerenv ]]; then
  echo 'Run update.sh on the Docker host, not in a container.' >&2
  exit 1
fi

env_file="${DISTORTIONER_ENV_FILE:-distortioner.env}"
set -a
if [[ -f .env ]]; then source .env; fi
if [[ -f "$env_file" ]]; then source "$env_file"; fi
set +a

branch="${DISTORTIONER_UPDATE_BRANCH:-master}"
data_dir="${DISTORTIONER_DATA_DIR:-}"
request_dir="${DISTORTIONER_HOST_REQUEST_DIR:-/var/lib/distortioner-update/request}"
marker="$request_dir/requested"
image="${DISTORTIONER_IMAGE:-distortioner:local}"
container="${DISTORTIONER_CONTAINER_NAME:-distortioner}"
backup="${container}-rollback"

notify() {
  if [[ -n "${DISTORTIONER_BOT_TOKEN:-}" && -n "${DISTORTIONER_ADMIN_ID:-}" ]]; then
    curl -fsS --max-time 8 -X POST "https://api.telegram.org/bot${DISTORTIONER_BOT_TOKEN}/sendMessage" \
      --data-urlencode "chat_id=${DISTORTIONER_ADMIN_ID}" --data-urlencode "text=$1" >/dev/null 2>&1 || true
  fi
}

fail() {
  echo "$1" >&2
  notify "Distortioner: $1"
  exit 1
}

requested=false
case "${1:-}" in
  --requested) requested=true; [[ $# == 1 ]] || exit 2 ;;
  '') ;;
  *) [[ $# == 1 ]] || exit 2; branch="$1" ;;
esac

# The timer may fire independently of a manual run. The lock lives on the host,
# not in a directory writable by the bot. Keep the marker until the run ends.
if "$requested" && [[ ! -f "$marker" || -L "$marker" ]]; then exit 0; fi
exec 9>"${DISTORTIONER_UPDATE_LOCK:-/run/distortioner-update.lock}"
flock -n 9 || exit 0
if "$requested" && [[ ! -f "$marker" || -L "$marker" ]]; then exit 0; fi

tmp=''
cleanup() {
  if [[ -n "$tmp" ]]; then rm -rf -- "$tmp"; fi
  if "$requested"; then rm -f -- "$marker"; fi
}
trap cleanup EXIT

[[ -n "${DISTORTIONER_BOT_TOKEN:-}" && "${DISTORTIONER_ADMIN_ID:-}" =~ ^[1-9][0-9]*$ ]] ||
  fail 'Configure DISTORTIONER_BOT_TOKEN and DISTORTIONER_ADMIN_ID on the host first.'
for dir in "$data_dir" "$request_dir"; do
  [[ "$dir" == /* && -d "$dir" && "$dir" != *:* ]] || fail 'Use existing absolute, dedicated data and request directories.'
done
data_dir="$(realpath -- "$data_dir")"
request_real="$(realpath -- "$request_dir")"
repo_dir="$(pwd -P)"
for dir in "$data_dir" "$request_real"; do
  [[ "$dir" != / && "$repo_dir/" != "$dir/"* && "$dir/" != "$repo_dir/.git/"* ]] ||
    fail 'Do not mount the host root or checkout into the bot.'
done
[[ "$data_dir/" != "$request_real/"* && "$request_real/" != "$data_dir/"* ]] ||
  fail 'The update request directory must be separate from bot data.'
request_dir="$request_real"
[[ "$container" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || fail 'Invalid container name.'
git check-ref-format "refs/heads/$branch" || fail 'Invalid update branch.'
command -v docker >/dev/null || fail 'Docker CLI is missing on the host.'
docker info >/dev/null 2>&1 || fail 'Cannot reach Docker from the host updater.'
git fetch --no-tags origin "refs/heads/$branch:refs/remotes/origin/$branch" ||
  fail 'Could not fetch the configured branch. Check the host deploy key.'
sha="$(git rev-parse --verify "refs/remotes/origin/$branch^{commit}")"
current="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}} {{.State.Health.Status}}' "$container" 2>/dev/null || true)"
if [[ "$current" == "$sha healthy" ]]; then
  echo 'Already up to date.'
  notify "Distortioner is up to date (${sha:0:8})."
  exit 0
fi
if docker container inspect "$backup" >/dev/null 2>&1; then
  fail "Container $backup still exists from an earlier update. Inspect it before retrying."
fi

notify "Distortioner: building ${sha:0:8} on the host. The current bot stays online during the build."
tmp="$(mktemp -d)"
git archive "$sha" | tar -xf - -C "$tmp" || fail 'Could not prepare the build context.'
docker build --build-arg "DISTORTIONER_VERSION=${sha:0:8}" -t "$image" "$tmp" ||
  fail 'Image build failed; the current container was not stopped.'

had_old=false
if docker container inspect "$container" >/dev/null 2>&1; then
  had_old=true
  docker stop -t 35 "$container" >/dev/null || fail 'Could not stop the current container.'
  if ! docker rename "$container" "$backup"; then
    if docker start "$container" >/dev/null; then
      fail 'Could not save the previous container; it was restarted.'
    fi
    fail 'Could not save or restart the previous container. See the host logs.'
  fi
fi

rollback() {
  if docker container inspect "$container" >/dev/null 2>&1; then
    docker rm -f "$container" >/dev/null || fail 'Could not remove the failed container; rollback requires host attention.'
  fi
  if "$had_old"; then
    docker rename "$backup" "$container" && docker start "$container" >/dev/null ||
      fail 'Automatic rollback failed. See the host logs.'
    fail 'New container did not become ready; started the previous container again.'
  fi
  fail 'New container did not become ready. See the host logs.'
}

bot_env=(--env DISTORTIONER_BOT_TOKEN --env DISTORTIONER_ADMIN_ID)
for key in DISTORTIONER_CODEC DISTORTIONER_KEEP_FAILED DISTORTIONER_PRIORITY_CHATS DISTORTIONER_TMP_DIR; do
  if [[ -v "$key" ]]; then bot_env+=(--env "$key"); fi
done
docker run -d --restart unless-stopped --stop-timeout 35 --name "$container" \
  --user 10001:10001 --cap-drop ALL --security-opt no-new-privileges \
  --label "org.opencontainers.image.revision=$sha" "${bot_env[@]}" \
  --env "DISTORTIONER_UPDATE_BRANCH=$branch" --env DISTORTIONER_UPDATE_REQUEST_DIR=/app/update-request \
  -v "$data_dir:/app/data" -v "$request_dir:/app/update-request" "$image" >/dev/null || rollback

for ((i=0; i<35; i++)); do
  state="$(docker inspect --format '{{.State.Status}} {{.State.Health.Status}}' "$container" 2>/dev/null || true)"
  case "$state" in
    'running healthy')
      if "$had_old" && ! docker rm "$backup" >/dev/null; then
        notify "Distortioner: updated to ${sha:0:8}. Could not remove the old container $backup."
      else
        notify "Distortioner updated to ${sha:0:8} and startup checks passed."
      fi
      exit 0 ;;
    'exited '*|'dead '*) break ;;
  esac
  sleep 1
done
rollback
