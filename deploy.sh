#!/usr/bin/env bash
# Deploy the backend to futileassistant.
#
# Run from your DEV machine (never on the server itself). Syncs backend/ to the
# server's app directory, rebuilds the Docker container, and verifies /health.
#
# Usage: ./deploy.sh [-y]     (-y skips the confirmation prompt)
set -euo pipefail

REMOTE_USER_HOST="dremon@futileassistant"
REMOTE_DIR="/home/dremon/album_catalog"
SERVER_HOSTNAME="futileassistant"

# Never sync: the server's .env holds the real album_catalog credentials (TCP),
# which differ from the local dev .env (unix socket).
RSYNC_OPTS=(-ac --exclude=__pycache__ --exclude=.venv --exclude=.env --exclude=tests)

ASSUME_YES=false
[[ "${1:-}" == "-y" ]] && ASSUME_YES=true

remote() { ssh "$REMOTE_USER_HOST" "cd $REMOTE_DIR && $*"; }

# --- Guard: refuse to run on the server --------------------------------------
if [[ "$(hostname)" == "$SERVER_HOSTNAME" ]]; then
    echo "ERROR: you are on $SERVER_HOSTNAME. Run deploy.sh from your dev machine." >&2
    echo "       (On the server, just: cd $REMOTE_DIR && docker-compose up -d --build)" >&2
    exit 1
fi

cd "$(dirname "$0")"
[[ -d backend/app ]] || { echo "ERROR: backend/app not found next to deploy.sh" >&2; exit 1; }

# --- Warn about uncommitted backend changes ----------------------------------
if [[ -n "$(git status --porcelain -- backend)" ]]; then
    echo "WARNING: backend/ has uncommitted changes; they WILL be deployed:"
    git status --short -- backend
    echo
fi

# --- Dry run -----------------------------------------------------------------
echo "==> Changes to deploy ($(git rev-parse --short HEAD)):"
CHANGES="$(rsync -n "${RSYNC_OPTS[@]}" --out-format='%n' backend/ "$REMOTE_USER_HOST:$REMOTE_DIR/" | grep -v '^\./$' || true)"
if [[ -z "$CHANGES" ]]; then
    echo "    (none, server already matches backend/)"
    exit 0
fi
sed 's/^/    /' <<<"$CHANGES"

if ! $ASSUME_YES; then
    read -rp "Deploy these files and rebuild? [y/N] " ans || ans=""
    [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }
fi

# --- Sync + rebuild ----------------------------------------------------------
echo "==> Syncing..."
rsync "${RSYNC_OPTS[@]}" backend/ "$REMOTE_USER_HOST:$REMOTE_DIR/"

echo "==> Rebuilding container..."
remote "docker-compose up -d --build"

# --- Verify ------------------------------------------------------------------
echo "==> Waiting for /health..."
# Poll for ~20s: uvicorn needs a moment after the rebuild. -f makes curl fail
# on the 503 that /health returns when a database login fails.
for _ in {1..10}; do
    if body="$(remote "curl -sf localhost:8000/health" 2>/dev/null)"; then
        echo "    $body"
        break
    fi
    body=""
    sleep 2
done

if [[ -z "$body" ]]; then
    echo "ERROR: /health did not return OK after 20s." >&2
    echo "--- /health response ---" >&2
    remote "curl -s localhost:8000/health" >&2 || echo "(no response)" >&2
    echo >&2
    echo "--- last 30 log lines ---" >&2
    remote "docker-compose logs --tail=30" >&2 || true
    exit 1
fi

echo "==> Deployed $(git rev-parse --short HEAD) to $SERVER_HOSTNAME."
