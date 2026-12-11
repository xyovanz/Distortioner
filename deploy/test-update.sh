#!/usr/bin/env bash
# Offline host-updater smoke tests; Docker and Telegram are stubbed.
set -euo pipefail
if [[ -f /.dockerenv ]]; then echo 'Run the host updater smoke test outside Docker.' >&2; exit 77; fi
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp"/{bin,data,requests,repo}
cp "$(dirname "$0")/../update.sh" "$tmp/repo"
cd "$tmp/repo"
git init --quiet -b master
git add update.sh
git -c user.email=test@example.invalid -c user.name=Test commit -qm fixture
git remote add origin .
export TEST_HEAD="$(git rev-parse HEAD)"
export TEST_DIR="$tmp"
export PATH="$tmp/bin:$PATH"
export DISTORTIONER_UPDATE_LOCK="$tmp/lock"
export DISTORTIONER_DATA_DIR="$tmp/data"
export DISTORTIONER_HOST_REQUEST_DIR="$tmp/requests"
export DISTORTIONER_BOT_TOKEN=fixture DISTORTIONER_ADMIN_ID=1
export DISTORTIONER_CONTAINER_NAME=distortioner DISTORTIONER_UPDATE_BRANCH=master
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
exit 0
SH
cat > "$tmp/bin/docker" <<'SH'
#!/bin/bash
set -eu
printf '%s\n' "$*" >> "$TEST_DIR/log"
case "$1 ${2:-}" in
  'container inspect') test -f "$TEST_DIR/$3"; exit ;;
esac
case "$1" in
  info|build) ;;
  inspect)
    test -f "$TEST_DIR/$4" || exit 1
    kind="$(cat "$TEST_DIR/$4")"
    if [[ "$3" == *revision* ]]; then
      [[ "$kind" != healthy ]] || echo "$TEST_HEAD healthy"
    elif [[ "$kind" == failed ]]; then echo 'exited unhealthy'; else echo 'running healthy'; fi
    ;;
  stop) : ;;
  rename) mv -- "$TEST_DIR/$2" "$TEST_DIR/$3" ;;
  run)
    [[ "$*" != *docker.sock* && "$*" == *'--user 10001:10001'* ]]
    printf '%s' "$TEST_MODE" > "$TEST_DIR/distortioner"
    ;;
  start) test -f "$TEST_DIR/$2" ;;
  rm) rm -f -- "$TEST_DIR/${*: -1}" ;;
  *) exit 3 ;;
esac
SH
chmod +x "$tmp/bin/"*
echo old > "$tmp/distortioner"
: > "$tmp/requests/requested"
export TEST_MODE=failed
if bash ./update.sh --requested; then echo 'Expected a failed deployment' >&2; exit 1; fi
test "$(cat "$tmp/distortioner")" = old
grep -q '^start distortioner$' "$tmp/log"
test ! -e "$tmp/requests/requested"

# Data placed in the marker is ignored by the host.
echo untrusted-ref > "$tmp/requests/requested"
export TEST_MODE=healthy
bash ./update.sh --requested
test "$(cat "$tmp/distortioner")" = healthy
test ! -e "$tmp/distortioner-rollback"
test ! -e "$tmp/requests/requested"

before="$(grep -c '^build ' "$tmp/log")"
touch "$tmp/requests/requested"
bash ./update.sh --requested
test "$before" = "$(grep -c '^build ' "$tmp/log")"
echo 'Host updater: rollback, replacement and no-op passed.'
